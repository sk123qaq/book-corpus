"""阅读工作台繁转简（OpenCC tw2sp）与外文分块 LLM 翻译全面测试。"""

from __future__ import annotations

import json
import threading
import time
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path
from typing import Any

import pytest

from bookcorpus.llm.lang import ZH_HANS_OUTPUT_RULE
from bookcorpus.reading import zh_hans
from bookcorpus.reading.library import Library
from bookcorpus.reading.model import ModelProviderError, ModelTruncatedError
from bookcorpus.reading.service import ReadingService, _assist_prompts


def _write_book(root: Path, uid: str, title: str, chapters: list[tuple[str, str]], subjects: list[str] | None = None):
    bdir = root / "books" / uid
    md_dir = bdir / "md"
    md_dir.mkdir(parents=True, exist_ok=True)
    for fname, content in chapters:
        (md_dir / fname).write_text(content, encoding="utf-8")
    (bdir / "book.json").write_text(
        json.dumps(
            {
                "uid": uid,
                "title": title,
                "author": "测试作者",
                "subjects": subjects or ["社科"],
                "retention": "keep",
                "sources": [{"format": "epub", "bytes": 100, "sha256": "0" * 64, "primary_src": 1}],
                "awards": [],
                "notes": "",
            },
            ensure_ascii=False,
            indent=1,
        ),
        encoding="utf-8",
    )


def _make_workspace(tmp_path: Path) -> Path:
    root = tmp_path / "ws"
    root.mkdir()
    (root / "books.toml").write_text("schema = 2\n", encoding="utf-8")
    return root


class _MockLLMClient:
    model = "mock-translator"
    effort = "low"

    def __init__(self, handler):
        self.handler = handler
        self.calls: list[dict[str, Any]] = []

    def available(self):
        return True

    def complete(self, messages, *, model=None, effort=None, json_mode=False, max_tokens=None, on_delta=None):
        user_content = messages[1]["content"]
        try:
            user_payload = json.loads(user_content) if json_mode else None
        except json.JSONDecodeError:
            user_payload = None
        call_info = {
            "messages": messages,
            "model": model,
            "effort": effort,
            "json_mode": json_mode,
            "payload": user_payload,
        }
        self.calls.append(call_info)
        return self.handler(call_info, len(self.calls))


def _start_inproc_server(service: ReadingService):
    import importlib.util

    server_py = Path(__file__).resolve().parents[1] / "apps" / "reading" / "server.py"
    spec = importlib.util.spec_from_file_location("_test_reading_zh_hans_server", server_py)
    assert spec is not None
    assert spec.loader is not None
    reading_server = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(reading_server)

    class _LocalHandler(reading_server.Handler):
        pass

    _LocalHandler.service = service
    _LocalHandler.quiet = True
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), _LocalHandler)
    port = httpd.server_address[1]
    thread = threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
    thread.start()

    def _cleanup():
        httpd.shutdown()
        httpd.server_close()
        thread.join(timeout=3)

    return f"http://127.0.0.1:{port}", _cleanup


def _http_req(base: str, path: str, method: str = "GET", body: dict[str, Any] | None = None):
    data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(base + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status, resp.read().decode("utf-8"), resp.headers.get("Content-Type", "")
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read().decode("utf-8"), exc.headers.get("Content-Type", "")


# ---- 1. 语种探测 -----------------------------------------------------
def test_detect_blocks_language_variants():
    zh_hans_blocks = [
        {
            "id": "B01",
            "kind": "paragraph",
            "text": (
                "现代社会中的互联网与软件工程发展迅速，计算机内存与数据库系统结构越来越清晰，"
                "读者可以通过阅读理解复杂技术问题。"
            ),
        }
    ]
    assert zh_hans.detect_blocks_language(zh_hans_blocks)["language"] == "zh-Hans"

    zh_hant_blocks = [
        {
            "id": "B01",
            "kind": "paragraph",
            "text": (
                "在21世紀的網際網路與軟體工程世界裡，人類正面臨資訊爆炸、記憶體架構變革與演算法治理的挑戰，"
                "這些問題牽動著整個社會與國家的未來發展。"
            ),
        }
    ]
    res_hant = zh_hans.detect_blocks_language(zh_hant_blocks)
    assert res_hant["language"] == "zh-Hant"
    assert res_hant["hant_diff_count"] >= 4
    assert res_hant["hant_diff_ratio"] >= 0.025

    english_blocks = [
        {
            "id": "B01",
            "kind": "paragraph",
            "text": (
                "Distributed systems must tolerate network partitions and machine failures while preserving "
                "predictable latency and durable state transitions across replicas in production clusters."
            ),
        }
    ]
    assert zh_hans.detect_blocks_language(english_blocks)["language"] == "foreign"

    mixed_tech_blocks = [
        {
            "id": "B01",
            "kind": "paragraph",
            "text": (
                "本章介绍 Rust 的所有权模型与 async 运行时调度策略，通过 zero-copy 缓冲和内存对齐减少跨线程复制开销。"
            ),
        },
        {
            "id": "B02",
            "kind": "code",
            "text": "pub async fn run_server(addr: SocketAddr) -> Result<()> { " + ("let x = 1;\n" * 20) + " }",
        },
    ]
    assert zh_hans.detect_blocks_language(mixed_tech_blocks)["language"] == "zh-Hans"


def test_detect_blocks_language_fallback_without_opencc(monkeypatch):
    monkeypatch.setattr(zh_hans, "opencc_available", lambda: False)
    trad = [
        {
            "id": "B01",
            "kind": "paragraph",
            "text": (
                "這些繁體中文書籍記錄了歷史變遷、哲學認識論與國家制度發展，透過系統閱讀可以理解現代社會結構與技術變革。"
            ),
        }
    ]
    res = zh_hans.detect_blocks_language(trad)
    assert res["language"] == "zh-Hant"
    assert res["detector"] == "charset"


def test_detect_book_language_skips_front_matter(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(
        root,
        "B8001",
        "Distributed Data",
        [
            ("01_封面.md", "# 封面\n\n简体版权页说明。\n"),
            (
                "02_Chapter_1.md",
                "# Chapter 1\n\n"
                + (
                    "Reliable systems continue to work correctly even when hardware faults or software bugs occur. " * 4
                ),
            ),
            (
                "03_Chapter_2.md",
                "# Chapter 2\n\n"
                + ("Scalability describes a system's ability to cope with increased load gracefully. " * 4),
            ),
        ],
    )
    lib = Library(str(root))
    assert zh_hans.detect_book_language(lib, "B8001") == "foreign"


# ---- 2. OpenCC tw2sp 与脚注偏移精确定位 ------------------------------
@pytest.mark.skipif(not zh_hans.opencc_available(), reason="opencc binary not installed")
def test_opencc_tw2sp_exact_offsets_and_previews():
    p1 = "網際網路改變了軟體開發與記憶體管理。"
    pos1 = p1.index("管理。") + len("管理。")
    p2 = "第一段談網際網路，第二段談軟體工程與記憶體最佳化。"
    pos_a = p2.index("網際網路，") + len("網際網路，")
    pos_b = p2.index("最佳化。") + len("最佳化。")
    blocks = [
        {"id": "B01", "kind": "heading", "text": "網際網路與軟體架構"},
        {
            "id": "B02",
            "kind": "paragraph",
            "text": p1,
            "fn_refs": [{"marker": "1", "pos": pos1, "preview": "參見軟體工程與記憶體管理資料。"}],
        },
        {
            "id": "B03",
            "kind": "paragraph",
            "text": p2,
            "fn_refs": [
                {"marker": "2", "pos": pos_a, "target_chapter": {"preview": "關於網際網路協定的說明。"}},
                {"marker": "3", "pos": pos_b, "preview": "關於記憶體最佳化的實測。"},
            ],
        },
        {
            "id": "B04",
            "kind": "list",
            "items": ["使用記憶體快取。", "部署網際網路閘道。"],
            "item_fn_refs": [
                [{"marker": "4", "pos": len("使用記憶體快取。"), "preview": "記憶體快取註釋。"}],
                [],
            ],
        },
        {"id": "B05", "kind": "table", "head": ["軟體", "記憶體"], "rows": [["網際網路", "資料庫"]]},
        {"id": "B06", "kind": "code", "text": "const 軟體 = 1;"},
        {"id": "B07", "kind": "hr"},
    ]

    doc = zh_hans.convert_chapter_opencc(
        {"uid": "B8002", "title": "軟體工程"},
        {"n": 1, "title": "網際網路與記憶體"},
        blocks,
        source_sha="abc",
    )
    assert doc["status"] == "ready"
    assert doc["method"] == "opencc"
    assert doc["profile"] == "tw2sp"
    assert "互联网" in doc["title"]
    assert "内存" in doc["title"]
    assert "B06" not in doc["blocks"]
    assert "B07" not in doc["blocks"]

    b02 = doc["blocks"]["B02"]
    assert "互联网" in b02["text"]
    assert "软件" in b02["text"]
    assert "内存" in b02["text"]
    assert len(b02["text"]) < len(p1)  # 词长确已缩短
    assert b02["fn_offsets"] == [len(b02["text"])]
    assert "软件工程" in b02["fn_previews"][0]
    assert "内存" in b02["fn_previews"][0]

    b03 = doc["blocks"]["B03"]
    off_a, off_b = b03["fn_offsets"]
    assert b03["text"][off_a - 1] == "，"
    assert b03["text"][off_b - 1] == "。"
    assert "互联网协定" in b03["fn_previews"][0]
    assert "内存" in b03["fn_previews"][1]

    b04 = doc["blocks"]["B04"]
    assert "内存" in b04["items"][0]
    assert "互联网" in b04["items"][1]
    assert b04["item_fn_offsets"] == [[len(b04["items"][0])], []]
    assert "内存" in b04["item_fn_previews"][0][0]

    b05 = doc["blocks"]["B05"]
    assert b05["head"] == ["软件", "内存"]
    assert b05["rows"] == [["互联网", "数据库"]]


# ---- 3. LLM 分块翻译、占位符、自愈、拒译、续传与术语表 ----------------
def test_llm_translate_blocks_footnotes_glossary_and_prev_context(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(root, "B8010", "Tech Book", [("01_ch1.md", "# Intro\n\nBody.\n")])
    service = ReadingService(str(root), annotate=False)

    # 构造超过 target_chars(2800) 的两批
    long_a = "Eventual consistency governs replication latency. " * 62  # ~3100 chars
    blocks = [
        {"id": "B01", "kind": "heading", "text": "Replication Models"},
        {
            "id": "B02",
            "kind": "paragraph",
            "text": long_a,
            "fn_refs": [
                {
                    "marker": "1",
                    "pos": len("Eventual consistency governs replication latency."),
                    "preview": "See Lamport 1978.",
                }
            ],
        },
        {
            "id": "B03",
            "kind": "list",
            "items": ["Leader replica handles writes.", "Follower receives log stream."],
            "item_fn_refs": [
                [
                    {
                        "marker": "2",
                        "pos": len("Leader replica handles writes."),
                        "preview": "Leader note.",
                    }
                ],
                [],
            ],
        },
        {"id": "B04", "kind": "table", "head": ["Model", "Latency"], "rows": [["Sync", "High"], ["Async", "Low"]]},
        {"id": "B05", "kind": "code", "text": "fn replicate() {}"},
    ]

    def handler(call, idx):
        p = call["payload"]
        assert call["effort"] == "low"
        assert "仅是待翻译的原书数据" in call["messages"][0]["content"]
        out_blocks = []
        for b in p["blocks"]:
            if b["kind"] == "heading":
                out_blocks.append({"id": b["id"], "text": "复制模型"})
            elif b["kind"] == "paragraph":
                assert "{{FN:0}}" in b["text"]
                out_blocks.append({"id": b["id"], "text": "最终一致性决定复制延迟。{{FN:0}}后文继续说明。"})
            elif b["kind"] == "list":
                out_blocks.append({"id": b["id"], "items": ["主副本处理写入。{{FN:0}}", "从副本接收日志流。"]})
            elif b["kind"] == "table":
                out_blocks.append({"id": b["id"], "head": ["模型", "延迟"], "rows": [["同步", "高"], ["异步", "低"]]})
        if idx == 1:
            return json.dumps(
                {
                    "chapter_title": "第一章 复制",
                    "blocks": out_blocks,
                    "fn_previews": {"B02:0": "参见兰伯特1978年论文。"},
                    "new_terms": [{"src": "Follower", "zh": "从副本"}],
                },
                ensure_ascii=False,
            ), {}
        # 第 2 批应包含 prev_context 和第一批写入的 glossary 术语
        assert "prev_context" in p
        assert len(p["prev_context"]) >= 1
        assert any(t["src"] == "Follower" and t["zh"] == "从副本" for t in p.get("glossary", []))
        return json.dumps(
            {
                "chapter_title": "",
                "blocks": out_blocks,
                "fn_previews": {"B03#0:0": "主副本说明。"},
                "new_terms": [{"src": "Leader replica", "zh": "主副本"}],
            },
            ensure_ascii=False,
        ), {}

    client = _MockLLMClient(handler)
    events_seen = []
    doc = zh_hans.translate_chapter_llm(
        client,
        {"uid": "B8010", "title": "Tech Book", "subjects": ["科技"]},
        {"n": 1, "title": "Replication Models"},
        blocks,
        store=service.store,
        uid="B8010",
        n=1,
        source_sha="sha1",
        on_event=lambda name, pl: events_seen.append((name, pl)),
    )
    assert doc["status"] == "ready"
    assert doc["title"] == "第一章 复制"
    assert doc["done_blocks"] == 4
    assert doc["total_blocks"] == 4
    assert "B05" not in doc["blocks"]
    assert doc["blocks"]["B02"]["text"] == "最终一致性决定复制延迟。后文继续说明。"
    assert doc["blocks"]["B02"]["fn_offsets"] == [len("最终一致性决定复制延迟。")]
    assert doc["blocks"]["B02"]["fn_previews"] == ["参见兰伯特1978年论文。"]
    assert doc["blocks"]["B03"]["item_fn_offsets"] == [[len("主副本处理写入。")], []]
    assert doc["blocks"]["B03"]["item_fn_previews"] == [["主副本说明。"], []]
    assert doc["blocks"]["B04"]["rows"] == [["同步", "高"], ["异步", "低"]]
    assert len(events_seen) == 2
    assert all(ev[0] == "chunk_done" for ev in events_seen)

    glossary = service.store.zh_hans_glossary("B8010")
    assert {t["src"] for t in glossary} == {"Follower", "Leader replica"}


def test_llm_truncation_splits_missing_block_repairs_and_refusal_isolated(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(root, "B8011", "Edge Book", [("01_ch1.md", "# Edge\n\nBody.\n")])
    service = ReadingService(str(root), annotate=False)

    blocks = [
        {"id": "B01", "kind": "paragraph", "text": "First paragraph to translate carefully."},
        {"id": "B02", "kind": "paragraph", "text": "Second paragraph that triggers refusal in text."},
        {"id": "B03", "kind": "paragraph", "text": "Third paragraph missing on first pass."},
        {"id": "B04", "kind": "paragraph", "text": "Fourth paragraph normal text."},
    ]

    state = {"split_done": False, "repair_seen": False}

    def handler(call, _idx):
        ids = [b["id"] for b in call["payload"]["blocks"]]
        if len(ids) == 4 and not state["split_done"]:
            state["split_done"] = True
            raise ModelTruncatedError("truncated")
        if ids == ["B01", "B02"]:
            return json.dumps(
                {
                    "blocks": [
                        {"id": "B01", "text": "第一段正常译文。"},
                        {"id": "B02", "text": "I'm sorry, I cannot translate this content due to policy."},
                    ]
                },
                ensure_ascii=False,
            ), {}
        if ids == ["B03", "B04"]:
            return json.dumps({"blocks": [{"id": "B04", "text": "第四段正常译文。"}]}, ensure_ascii=False), {}
        if ids == ["B03"]:
            state["repair_seen"] = True
            return json.dumps({"blocks": [{"id": "B03", "text": "第三段补译成功。"}]}, ensure_ascii=False), {}
        raise AssertionError(f"unexpected batch: {ids}")

    client = _MockLLMClient(handler)
    doc = zh_hans.translate_chapter_llm(
        client,
        {"uid": "B8011", "title": "Edge Book"},
        {"n": 1, "title": "Edge"},
        blocks,
        store=service.store,
        uid="B8011",
        n=1,
        source_sha="sha2",
    )
    assert state["split_done"] is True
    assert state["repair_seen"] is True
    assert doc["status"] == "partial"
    assert doc["blocks"]["B01"]["text"] == "第一段正常译文。"
    assert doc["blocks"]["B03"]["text"] == "第三段补译成功。"
    assert doc["blocks"]["B04"]["text"] == "第四段正常译文。"
    assert doc["refused_blocks"] == ["B02"]
    assert doc["blocks"]["B02"]["status"] == "refused"
    assert "cannot translate" not in json.dumps(doc["blocks"]["B02"], ensure_ascii=False)


def test_llm_api_refusal_isolates_single_block():
    blocks = [
        {"id": "B01", "kind": "paragraph", "text": "Normal sentence one."},
        {"id": "B02", "kind": "paragraph", "text": "Sensitive sentence two."},
    ]

    def handler(call, _idx):
        ids = [b["id"] for b in call["payload"]["blocks"]]
        if len(ids) == 2 or ids == ["B02"]:
            raise ModelProviderError("HTTP 400: content_filter safety policy triggered", kind="http_4xx", status=400)
        return json.dumps({"blocks": [{"id": "B01", "text": "普通第一句。"}]}, ensure_ascii=False), {}

    client = _MockLLMClient(handler)
    doc = zh_hans.translate_chapter_llm(client, {"uid": "B1"}, {"n": 1, "title": "T"}, blocks)
    assert doc["blocks"]["B01"]["text"] == "普通第一句。"
    assert doc["refused_blocks"] == ["B02"]
    assert doc["blocks"]["B02"]["status"] == "refused"


def test_llm_cancel_and_resume_skips_completed_blocks(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(root, "B8012", "Resume Book", [("01_ch1.md", "# Ch1\n\nBody.\n")])
    service = ReadingService(str(root), annotate=False)

    big = "This is a long English paragraph for chunk testing. " * 60  # ~3120 chars
    blocks = [
        {"id": "B01", "kind": "paragraph", "text": big},
        {"id": "B02", "kind": "paragraph", "text": "Second batch paragraph."},
    ]
    cancel_ev = threading.Event()
    translated_ids: list[str] = []

    def handler(call, _idx):
        ids = [b["id"] for b in call["payload"]["blocks"]]
        translated_ids.extend(ids)
        if ids == ["B01"]:
            cancel_ev.set()
            payload = {"chapter_title": "第一章", "blocks": [{"id": "B01", "text": "第一批译文。"}]}
            return json.dumps(payload, ensure_ascii=False), {}
        return json.dumps({"blocks": [{"id": "B02", "text": "第二批译文。"}]}, ensure_ascii=False), {}

    client = _MockLLMClient(handler)
    part1 = zh_hans.translate_chapter_llm(
        client,
        {"uid": "B8012", "title": "Resume Book"},
        {"n": 1, "title": "Ch1"},
        blocks,
        store=service.store,
        uid="B8012",
        n=1,
        source_sha="sha3",
        cancel_event=cancel_ev,
    )
    assert part1["status"] == "partial"
    assert part1.get("cancelled") is True
    assert part1["done_blocks"] == 1
    assert translated_ids == ["B01"]

    # 续传：不重复翻译 B01
    saved = service.store.zh_hans("B8012", 1, source_sha="sha3")
    part2 = zh_hans.translate_chapter_llm(
        client,
        {"uid": "B8012", "title": "Resume Book"},
        {"n": 1, "title": "Ch1"},
        blocks,
        store=service.store,
        uid="B8012",
        n=1,
        source_sha="sha3",
        existing_doc=saved,
    )
    assert part2["status"] == "ready"
    assert part2["done_blocks"] == 2
    assert translated_ids == ["B01", "B02"]


# ---- 4. Service 集成与简体提示词约束 ---------------------------------
def test_assist_prompts_include_zh_hans_rule():
    for action in ("explain", "translate", "critique", "ask"):
        msgs = _assist_prompts(
            action,
            book={"title": "Test"},
            chapter={"title": "Ch1"},
            selected_text="Hello world",
            block_ids=["B01"],
            context_text="Hello world",
        )
        assert ZH_HANS_OUTPUT_RULE in msgs[0]["content"], action


@pytest.mark.skipif(not zh_hans.opencc_available(), reason="opencc CLI not installed")
def test_service_prefers_zh_hans_and_maps_old_companion(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(
        root,
        "B8020",
        "軟體工程導論",
        [
            (
                "01_網路.md",
                "# 網際網路與記憶體\n\n"
                "網際網路與記憶體架構決定了現代軟體系統的穩定性與擴展能力，這一點在分散式系統中尤為明顯。\n\n"
                "記憶體快取與資料庫索引必須協同工作，才能確保網際網路應用在高併發場景下保持低延遲。\n",
            )
        ],
    )

    seen_prompts = []

    def handler(call, _idx):
        seen_prompts.append(call["messages"][1]["content"])
        return "这是基于简体正文的解释。", {}

    service = ReadingService(str(root), client=_MockLLMClient(handler))
    raw = service.library.read_chapter("B8020", 1)
    source_sha = raw["source_sha256"]

    # 先写一个旧版繁体伴读稿（无 source_text_mode）
    service.store.save_companion(
        "B8020",
        1,
        {
            "schema": "reading.companion.v1",
            "source_sha256": source_sha,
            "terms": [{"key": "網際網路", "label": "網際網路", "gloss": "全球電腦網路"}],
            "pre": {"overview": "介紹記憶體管理。"},
        },
    )

    # 转换本章为简体
    res = service.convert_chapter_zh_hans("B8020", 1, mode="opencc")
    assert res["status"] == "ready"
    assert res["method"] == "opencc"

    ch_view = service.chapter("B8020", 1)
    assert ch_view["language"] == "zh-Hant"
    assert ch_view["zh_hans"]["status"] == "ready"
    assert ch_view["zh_hans"]["companion_needs_refresh"] is True

    # companion 展示视图做轻量 OpenCC 映射，不修改磁盘旧文件
    comp_view = service.companion("B8020", 1)["companion"]
    assert comp_view["terms"][0]["key"] == "互联网"
    assert "内存" in comp_view["pre"]["overview"]
    disk_comp = service.store.companion("B8020", 1, source_sha=source_sha)
    assert disk_comp["terms"][0]["key"] == "網際網路"

    # assist(explain) 优先喂入简体正文；assist(translate) 保留原文
    service.assist("B8020", 1, "explain", block_ids=["B01"], selected_text="")
    assert "互联网" in seen_prompts[-1]
    service.assist("B8020", 1, "translate", block_ids=["B01"], selected_text="網際網路")
    assert "網際網路" in seen_prompts[-1]


# ---- 5. 整书后台队列与 HTTP/SSE 路由 ---------------------------------
def test_http_zh_hans_routes_opencc_llm_and_sse(tmp_path):
    root = _make_workspace(tmp_path)
    _write_book(
        root,
        "B8030",
        "軟體系統",
        [
            (
                "01_ch1.md",
                "# 網際網路\n\n"
                "網際網路與記憶體是現代軟體系統最重要的基礎設施，決定了擴展性與可靠性，"
                "讀者在實務中需要反覆驗證效能表現。\n",
            ),
            (
                "02_ch2.md",
                "# 記憶體管理\n\n"
                "現代軟體與資料庫高度依賴記憶體配置策略與網路傳輸效率，"
                "系統設計者必須權衡一致性與延遲之間的取捨。\n",
            ),
        ],
    )
    _write_book(
        root,
        "B8031",
        "Foreign Systems",
        [
            (
                "01_one.md",
                "# Chapter One\n\n"
                + ("Distributed consensus protocols guarantee safety even during asynchronous network delays. " * 2),
            ),
            (
                "02_two.md",
                "# Chapter Two\n\n"
                + (
                    "Storage engines organize immutable segments to optimize sequential write throughput on disks. " * 2
                ),
            ),
        ],
    )

    def handler(call, _idx):
        p = call["payload"]
        out_blocks = [{"id": b["id"], "text": f"译文：{b['id']}"} for b in p["blocks"]]
        return json.dumps({"chapter_title": "译章标题", "blocks": out_blocks}, ensure_ascii=False), {}

    service = ReadingService(str(root), client=_MockLLMClient(handler))
    base, cleanup = _start_inproc_server(service)
    try:
        # 短文本 OpenCC 接口（缺 opencc 时优雅原样返回）
        st, body, _ = _http_req(base, "/api/zh-hans/text", method="POST", body={"text": "網際網路與記憶體"})
        assert st == 200
        if zh_hans.opencc_available():
            assert json.loads(body)["text"] == "互联网与内存"
        else:
            assert json.loads(body)["text"] == "網際網路與記憶體"

        # 整书预估（繁体 -> opencc）
        st, body, _ = _http_req(base, "/api/book/B8030/zh-hans/estimate")
        assert st == 200
        est = json.loads(body)
        assert est["language"] == "zh-Hant"
        assert est["recommended_mode"] == "opencc"
        assert est["total_chapters"] == 2
        assert est["pending_chapters"] == 2

        if zh_hans.opencc_available():
            # 整书 OpenCC 同步返回 200
            st, body, _ = _http_req(base, "/api/book/B8030/zh-hans", method="POST", body={"mode": "auto"})
            assert st == 200
            book_res = json.loads(body)
            assert book_res["status"] == "ready"
            assert book_res["converted_chapters"] == 2
            assert "软件" in book_res["zh_title"]

            # 书页与书架应带 zh_hans_summary / zh_title
            st, body, _ = _http_req(base, "/api/book/B8030")
            assert st == 200
            bk = json.loads(body)
            assert bk["book"]["zh_hans_summary"]["status"] == "ready"
            assert bk["chapters"][0]["has_zh_hans"] is True

            st, body, _ = _http_req(base, "/api/shelf")
            assert st == 200
            shelf_books = {b["uid"]: b for b in json.loads(body)["books"]}
            assert shelf_books["B8030"]["zh_hans_summary"]["done_chapters"] == 2
            assert "软件" in shelf_books["B8030"]["zh_title"]

        # 单章 SSE 流式 LLM 翻译
        st, sse_body, ctype = _http_req(
            base,
            "/api/chapter/B8031/1/zh-hans",
            method="POST",
            body={"mode": "llm", "stream": True},
        )
        assert st == 200
        assert "text/event-stream" in ctype
        assert "event: start" in sse_body
        assert "event: chunk_done" in sse_body
        assert "event: done" in sse_body

        # 删除并清除落盘
        st, body, _ = _http_req(base, "/api/chapter/B8031/1/zh-hans?clear=1", method="DELETE")
        assert st == 200
        assert json.loads(body)["cleared"] is True

        # 整书 LLM 后台启动返回 202，并轮询至完成
        st, body, _ = _http_req(base, "/api/book/B8031/zh-hans", method="POST", body={"mode": "llm"})
        assert st == 202
        deadline = time.time() + 10
        final_status = {}
        while time.time() < deadline:
            st, body, _ = _http_req(base, "/api/book/B8031/zh-hans/status")
            assert st == 200
            final_status = json.loads(body)
            if not final_status["running"]:
                break
            time.sleep(0.05)
        assert final_status["status"] == "ready"
        assert final_status["done_chapters"] == 2

        # 取消接口可用
        st, body, _ = _http_req(base, "/api/book/B8031/zh-hans", method="DELETE")
        assert st == 200
    finally:
        cleanup()


# ---- 6. 真实语料核对（B1958 第 3 章） ---------------------------------
@pytest.mark.real_corpus
@pytest.mark.skipif(not zh_hans.opencc_available(), reason="opencc binary not installed")
def test_real_corpus_b1958_ch3_opencc_footnotes():
    corpus_root = Path.home() / "书库"
    if not (corpus_root / "books" / "B1958").is_dir():
        pytest.skip("~/书库/books/B1958 not available")

    service = ReadingService(str(corpus_root), annotate=False)
    res = service.chapter("B1958", 3)
    assert res is not None
    assert res["language"] == "zh-Hant"

    blocks = res["blocks"]
    doc = zh_hans.convert_chapter_opencc(
        res["book"],
        res["chapter"],
        blocks,
        source_sha=res["chapter"]["source_sha256"],
    )
    assert doc["status"] == "ready"

    checked = 0
    for blk in blocks:
        refs = blk.get("fn_refs") or []
        if not refs:
            continue
        entry = doc["blocks"][blk["id"]]
        conv_text = entry["text"]
        offsets = entry["fn_offsets"]
        previews = entry.get("fn_previews") or []
        assert len(offsets) == len(refs)
        for i, off in enumerate(offsets):
            assert 0 < off <= len(conv_text), f"{blk['id']}[{i}] offset out of range"
            assert conv_text[off - 1] in "。！？」；”’）", f"{blk['id']}[{i}] char_before={conv_text[off - 1]!r}"
            if i < len(previews) and previews[i]:
                # 含中文的脚注预览不应保留典型繁体高频字
                det = zh_hans.detect_blocks_language([{"kind": "paragraph", "text": previews[i]}])
                if det["cjk"] >= 40:
                    assert det["language"] == "zh-Hans", f"{blk['id']}[{i}] preview still hant: {previews[i][:40]}"
            checked += 1
    assert checked == 11
