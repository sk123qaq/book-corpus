"""断言全仓各模型 prompt 均默认强制输出中国大陆标准简体中文，并保留逐字引文校验约束。"""

from __future__ import annotations

import datetime as dt
import importlib.util
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEMO_DIR = ROOT / "apps" / "demo"
SCRIPTS_DIR = ROOT / "src" / "bookcorpus" / "scripts"

from bookcorpus.daily import Book, Chapter, build_prompt
from bookcorpus.llm.lang import ZH_HANS_JSON_RULE, ZH_HANS_PLAIN_RULE
from bookcorpus.reading import book_types, chapmap, companion_gen, diagram_audit


def _load_module(name: str, path: Path, extra_paths: tuple[Path, ...] = ()):
    for extra in extra_paths:
        extra_str = str(extra)
        if extra_str not in sys.path:
            sys.path.insert(0, extra_str)
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None
    assert spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def test_diagram_audit_prompts_require_zh_hans():
    diag_msgs = diagram_audit.prompt_for_diagram(
        blueprint="argument_map",
        read_type="philosophy",
        book={"title": "Test"},
        chapter={"title": "Ch1"},
        selected_text="Some text",
        block_ids=["B01"],
    )
    diag_sys = diag_msgs[0]["content"]
    assert "简体中文" in diag_sys
    assert ZH_HANS_PLAIN_RULE in diag_sys
    assert "关系图" in diag_sys

    ext_msgs = diagram_audit.prompt_for_extension(
        "historical_dossier",
        read_type="history",
        book={"title": "Test"},
        chapter={"title": "Ch1"},
        selected_text="Some text",
        block_ids=["B01"],
    )
    ext_sys = ext_msgs[0]["content"]
    assert "简体中文" in ext_sys
    assert ZH_HANS_JSON_RULE in ext_sys
    assert "逐字" in ext_sys


def test_companion_gen_prompt_requires_zh_hans_and_keeps_verbatim():
    sys_prompt = companion_gen._system_prompt(book_types.companion_prompt_hints())
    assert "中国大陆标准简体中文" in sys_prompt
    assert ZH_HANS_JSON_RULE in sys_prompt
    assert "引文必须逐字复制原文" in sys_prompt
    assert "原文原样出现" in sys_prompt


def test_chapmap_system_prompt_requires_zh_hans_and_keeps_verbatim():
    sys_prompt = chapmap.SYSTEM_PROMPT
    assert "简体中文" in sys_prompt
    assert ZH_HANS_JSON_RULE in sys_prompt
    assert "quotes[].text" in sys_prompt
    assert "terms[].quote" in sys_prompt
    assert "hard_info_note" in sys_prompt
    assert "逐字" in sys_prompt


def test_direct_llm_system_prompt_requires_zh_hans():
    direct_llm = _load_module("direct_llm", DEMO_DIR / "direct_llm.py", (DEMO_DIR,))
    assert "简体中文" in direct_llm.SYSTEM_PROMPT
    assert ZH_HANS_JSON_RULE in direct_llm.SYSTEM_PROMPT
    assert "逐字" in direct_llm.SYSTEM_PROMPT


def test_demo_answer_prompts_require_zh_hans_and_bump_versions():
    answer = _load_module("answer", DEMO_DIR / "answer.py", (DEMO_DIR, SCRIPTS_DIR))
    assert answer.PROMPT_VERSION == "answer-v17"
    assert answer.PROMPT_VERSION_MULTI == "answer-v23-multi"
    for prompt in (answer.PROMPT, answer.MULTI_PROMPT):
        assert "中国大陆标准简体中文" in prompt
        assert ZH_HANS_JSON_RULE in prompt
        assert "citations[].quote" in prompt
        assert "quote" in prompt
        assert "逐字" in prompt


def test_demo_trace_prompt_requires_zh_hans_terms():
    trace = _load_module("trace", DEMO_DIR / "trace.py", (DEMO_DIR, SCRIPTS_DIR))
    prompt = trace._prompt("介紹一下宋朝金融史")
    assert "简体中文" in prompt
    assert ZH_HANS_PLAIN_RULE in prompt
    assert "terms 和 groups 优先输出简体中文检索词" in prompt
    assert "同义变体" in prompt


def test_daily_prompt_requires_zh_hans_and_keeps_verbatim_quote():
    ch = Chapter(
        order=1,
        index=1,
        label="第1章",
        title="第一章",
        path="books/B0001/md/01.md",
        file=Path("books/B0001/md/01.md"),
        text="这是一段原文内容。",
    )
    book = Book(uid="B0001", title="测试书", author="作者", subjects=["历史"], chapters=[ch])
    prompt = build_prompt(book, ch, [ch], dt.date(2026, 12, 31), web=False)
    assert "中国大陆标准简体中文" in prompt
    assert ZH_HANS_JSON_RULE in prompt
    assert "headline、subject、body、why" in prompt
    assert "quote.text" in prompt
    assert "逐字" in prompt


def test_expand_prompts_require_zh_hans():
    book_expand = _load_module("book_expand", SCRIPTS_DIR / "book_expand.py", (SCRIPTS_DIR,))
    build_expand = _load_module("build_expand", SCRIPTS_DIR / "build_expand.py", (SCRIPTS_DIR,))
    packet = book_expand.ChapterPacket(
        path="books/B0001/md/01.md",
        title="第一章",
        chars=100,
        lines=10,
        best_line=3,
        window_start=1,
        window_end=10,
        window_text="示例正文内容",
        level=1,
        has_before=False,
        has_after=False,
        readme_status="ok",
    )
    expand_prompt = book_expand.prompt_for("什么是礼治", "乡土中国", packet)
    assert "简体中文" in expand_prompt
    assert ZH_HANS_PLAIN_RULE in expand_prompt
    assert "简体中文" in build_expand.SYS
    assert ZH_HANS_PLAIN_RULE in build_expand.SYS
