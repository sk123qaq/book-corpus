"""三态伴读接口（companion.json）与全局去 Bxx 锚点胶囊行为测试。"""

from __future__ import annotations

import json
import subprocess
from pathlib import Path
from types import SimpleNamespace

from bookcorpus.reading.mdparse import BLOCK_VERSION
from bookcorpus.reading.store import Store

REPO = Path(__file__).resolve().parents[1]
RENDERER_JS = REPO / "apps" / "reading" / "web" / "assets" / "diagram_renderer.js"
COMPANION_JS = REPO / "apps" / "reading" / "web" / "assets" / "companion.js"


def test_store_companion_missing_fresh_and_stale(tmp_path: Path):
    store = Store(SimpleNamespace(work=str(tmp_path)))
    assert store.companion("B0001", 1, source_sha="abc") is None

    p = Path(store.companion_path("B0001", 1))
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(
        json.dumps(
            {"source_sha256": "abc", "block_version": BLOCK_VERSION, "pre": {"opening": "x"}},
            ensure_ascii=False,
        ),
        encoding="utf-8",
    )

    fresh = store.companion("B0001", 1, source_sha="abc")
    assert fresh is not None
    assert not fresh.get("stale")

    stale = store.companion("B0001", 1, source_sha="def")
    assert stale is not None
    assert stale.get("stale") is True


def test_render_anchor_pills_hides_bxx_and_uses_lookup():
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const rendererCode = fs.readFileSync(process.argv[1], 'utf8');
const makeEl = () => ({
  innerHTML: '',
  style: {},
  setAttribute() {},
  getAttribute() { return ''; },
  addEventListener() {},
  querySelector() { return null; },
  querySelectorAll() { return []; },
  getBoundingClientRect() { return { width: 176, height: 100 }; },
});
const container = makeEl();
const esc = (s) => String(s == null ? '' : s).replace(
  /[&<>"']/g,
  (c) => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]),
);
const ctx = {
  window: { RD: { esc } },
  document: {
    getElementById() { return null; },
    createElement() { return makeEl(); },
    querySelector() { return null; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console,
  Math,
  Number,
  String,
  Array,
  Object,
  Set,
  Map,
  RegExp,
};
ctx.globalThis = ctx;
vm.runInNewContext(rendererCode, ctx);
const D = ctx.window.RD.diagrams;
D.setBlockLookup((bid) => bid === 'B04'
  ? { section: '失去重心的帝国', pct: 4, quote: '长期的消极怠工' }
  : null
);
D.renderBlueprintCard(container, {
  blueprint: 'power_hierarchy',
  caption: '测试图',
  reading_note: '测试',
  data: {
    nodes: [
      {
        id: 'H1', role: 'sovereign', label: '甲', detail: '说明',
        blocks: ['B04', 'B07', 'B09', 'B10', 'B12'], source: '原文',
      },
      { id: 'H2', role: 'faction', label: '乙', detail: '说明', blocks: ['B15'], source: '原文' },
    ],
    edges: [{ from: 'H1', to: 'H2', label: '制衡', relation_type: 'constraint' }],
  },
}, {});
console.log(container.innerHTML);
"""
    res = subprocess.run(["node", "-e", node_script, str(RENDERER_JS)], capture_output=True, text=True, check=True)
    html = res.stdout
    # data-jump still carries internal block IDs for jumping
    assert 'data-jump="B04"' in html
    assert 'data-jump="B15"' in html
    # visible anchor button label must NOT contain Bxx (nor title tooltips)
    assert "↗ B04" not in html
    assert "块号：" not in html
    assert "失去重心的帝国" in html
    assert "长期的消极怠工" in html


def test_companion_js_fallback_zero_bxx():
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const ctx = {
  window: { RD: { esc: (s) => String(s == null ? '' : s) } },
  console,
  Math,
  Number,
  String,
  Array,
  Object,
  Set,
  Map,
  RegExp,
  setTimeout,
  clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
const host = {
  innerHTML: '',
  querySelector() { return null; },
  querySelectorAll() { return []; },
};
const ctrl = ctx.window.RD.companion.createController({
  container: host,
  companion: null,
  chapterData: {
    blocks: [
      { id: 'B01', text: '第一段引出核心矛盾。' },
      { id: 'B02', text: '第二段展开关键证据与反例。' },
    ],
    chapter_map: {
      supported: true,
      sections: [
        { id: 'S01', title: '引出矛盾', summary: '开篇立论', block_ids: ['B01'], nodes: [] },
        { id: 'S02', title: '关键证据', summary: '举证反例', block_ids: ['B02'], nodes: [] },
      ],
      terms: [{ term: '核心矛盾', definition: '主线张力', source_block: 'B01' }],
    },
  },
  initialStage: 'pre',
});
console.log(JSON.stringify({ html: host.innerHTML, meta: ctrl.metaMap, isCurated: ctrl.isCurated }));
"""
    res = subprocess.run(["node", "-e", node_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    out = json.loads(res.stdout)
    assert out["isCurated"] is False
    assert out["meta"]["B01"]["section"] == "引出矛盾"
    assert "B01" not in out["html"]
    assert "B02" not in out["html"]


def test_build_unified_glossary_dedups_and_groups():
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const ctx = {
  window: { RD: {} }, console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
const list = ctx.window.RD.companion.buildUnifiedGlossary(
  {
    chapter_map: {
      supported: true,
      terms: [
        { term: '国本', definition: '第一次释义', source_block: 'B19' },
        { term: '国本', definition: '第二次释义', source_block: 'B95' },
        { term: '留中', definition: '扣押不批', source_block: 'B09' },
        { term: '火耗', definition: '旧释义', source_block: 'B53' },
      ],
    },
  },
  {
    concept_terms: ['国本'],
    during: {
      notes: [{
        block_ids: ['B53', 'B54'],
        terms: [
          { key: '火耗', kind: 'context', label: '伴读补充', def: '精编释义' },
          { key: '收租', kind: 'quote', label: '海瑞原话', def: '津贴比喻' },
        ],
      }],
    },
  },
);
console.log(JSON.stringify(list));
"""
    res = subprocess.run(["node", "-e", node_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    items = {x["term"]: x for x in json.loads(res.stdout)}
    assert set(items.keys()) == {"国本", "留中", "火耗", "收租"}
    assert items["国本"]["group"] == "concept"
    assert items["国本"]["blocks"] == ["B19", "B95"]
    assert items["留中"]["group"] == "background"
    assert items["火耗"]["group"] == "background"
    assert items["火耗"]["def"] == "精编释义"
    assert items["火耗"]["blocks"] == ["B53", "B54"]
    assert items["收租"]["group"] == "concept"


def test_companion_gen_audit_drops_fake_quotes_and_reanchors():
    from bookcorpus.reading.companion_gen import audit_and_normalize_companion

    blocks = [
        {"id": "B01", "text": "开篇讲张居正死后帝国失去重心。"},
        {"id": "B02", "text": "奏本留中不批，制度依靠常例勉强维持。"},
    ]
    raw = {
        "genre_label": "结构论证",
        "concept_terms": ["失去重心"],
        "pre": {
            "opening": "开卷",
            "stops": [{"title": "失重", "block_id": "B99", "pct_span": 50, "desc": "开篇"}],
            "questions": [{"q": "为何？", "hint": "看留中", "block_id": "B02"}],
            "glossary": [],
            "scope_note": "略去细节",
        },
        "during": {
            "notes": [
                {
                    "block_ids": ["B01", "B02", "B99"],
                    "title": "失重与留中",
                    "action": "立论",
                    "move": "推进",
                    "terms": [
                        {"key": "失去重心", "group": "concept", "kind": "context", "def": "核心概念"},
                        {"key": "留中", "group": "background", "kind": "context", "def": "扣押不批"},
                    ],
                    "quotes": [
                        {"block_id": "B01", "text": "奏本留中不批", "note": "偏移需重定位"},
                        {"block_id": "B02", "text": "完全编造的不存在原话", "note": "应丢弃"},
                    ],
                }
            ]
        },
        "post": {
            "hooks": [
                {
                    "kind_label": "要点",
                    "kind": "primary",
                    "headline": "要点",
                    "quote": "帝国失去重心",
                    "block_id": "B01",
                }
            ],
            "tensions": [],
            "debunked": [],
            "uncertainties": [],
            "scope_note": "聚焦主线",
        },
    }
    doc = audit_and_normalize_companion(raw, uid="B0001", n=1, source_sha="abc", blocks=blocks, model="test")
    assert doc["pre"]["stops"][0]["block_id"] == "B01"
    note = doc["during"]["notes"][0]
    assert note["block_ids"] == ["B01", "B02"]
    assert note["quotes"] == [{"block_id": "B02", "text": "奏本留中不批", "note": "偏移需重定位"}]
    by_term = {t["key"]: t for t in note["terms"]}
    assert by_term["失去重心"]["group"] == "concept"
    assert by_term["失去重心"]["inline"] is False
    assert by_term["留中"]["group"] == "background"
    assert by_term["留中"]["inline"] is True
    assert doc["post"]["hooks"][0]["quote"] == "帝国失去重心"


def test_companion_gen_normalizes_people_and_reanchors():
    from bookcorpus.reading.companion_gen import audit_and_normalize_companion

    blocks = [
        {"id": "B01", "text": "张居正去世后，朝廷失去重心。"},
        {"id": "B02", "text": "申时行主张调和，避免激化党争。"},
    ]
    raw = {
        "people": [
            {"name": "申时行", "stance": "内阁首辅", "role": "试图调停朝局。", "block_id": "B99"},
            {"name": "申 时 行", "stance": "重复", "role": "应去重。", "block_id": "B01"},
            {"name": "张居正", "stance": "已故首辅", "role": "全章起点。", "block_id": "B01"},
            {"name": "无说明者", "stance": "", "role": "", "block_id": "B01"},
        ],
        "pre": {},
        "during": {"notes": []},
        "post": {},
    }
    doc = audit_and_normalize_companion(raw, uid="B0001", n=1, source_sha="abc", blocks=blocks, model="test")
    assert doc["people"] == [
        {"name": "申时行", "stance": "内阁首辅", "role": "试图调停朝局。", "block_id": "B02"},
        {"name": "张居正", "stance": "已故首辅", "role": "全章起点。", "block_id": "B01"},
    ]


def test_corpus_recall_real_fts_and_missing_index(tmp_path: Path):
    import sqlite3

    from bookcorpus.reading import corpus_recall
    from bookcorpus.scripts import lib_fts_cjk as cjk

    # Missing index -> honest empty result
    miss = corpus_recall.recall_other_books(str(tmp_path), exclude_uid="B0001", query_terms=["申时行"])
    assert miss["available"] is False
    assert miss["hits"] == []

    idx_dir = tmp_path / "build" / "检索"
    idx_dir.mkdir(parents=True)
    idx_con = sqlite3.connect(idx_dir / "index.db")
    idx_con.execute(
        "CREATE TABLE para (id INTEGER PRIMARY KEY, path TEXT, book TEXT, line INTEGER, "
        "chars INTEGER, tok TEXT, text TEXT)"
    )
    idx_con.execute("CREATE VIRTUAL TABLE para_fts USING fts5(tok, content='para', content_rowid='id')")
    samples = [
        (1, "books/B0001/md/01.md", "B0001", 10, 100, "申时行在本书里的论述应该被排除在外。"),
        (2, "books/B0002/md/02.md", "B0002", 20, 100, "小说演绎里的申时行站在台阶上微笑，与历史论述无关。" * 2),
        (3, "books/B0003/md/03.md", "B0003", 30, 100, "明史专著分析申时行与东林党之争时，认为调停策略难以为继。" * 2),
    ]
    for pid, pth, bk, ln, ch, tx in samples:
        tok = cjk.index_text(tx)
        idx_con.execute("INSERT INTO para VALUES (?, ?, ?, ?, ?, ?, ?)", (pid, pth, bk, ln, ch, tok, tx))
        idx_con.execute("INSERT INTO para_fts(rowid, tok) VALUES (?, ?)", (pid, tok))
    idx_con.commit()
    idx_con.close()

    lib_con = sqlite3.connect(tmp_path / "build" / "library.db")
    lib_con.execute("CREATE TABLE book (uid TEXT PRIMARY KEY, title TEXT, author TEXT, subject1 TEXT, subject2 TEXT)")
    lib_con.executemany(
        "INSERT INTO book VALUES (?, ?, ?, ?, ?)",
        [
            ("B0001", "当前书", "作者甲", "人文社科", "历史"),
            ("B0002", "历史演义", "作者乙", "文学", "严肃文学小说"),
            ("B0003", "明史札记", "z-library.sk", "人文社科", "历史"),
        ],
    )
    lib_con.commit()
    lib_con.close()

    res = corpus_recall.recall_other_books(
        str(tmp_path),
        exclude_uid="B0001",
        query_terms=["申时行", "东林党"],
        preferred_read_type="history",
        limit_books=5,
    )
    assert res["available"] is True
    assert [h["uid"] for h in res["hits"]] == ["B0003"]
    assert res["filtered_out"] == 1
    assert res["hits"][0]["title"] == "明史札记"
    assert res["hits"][0]["author"] == ""  # junk domain author stripped
    assert "明史专著分析" in res["hits"][0]["excerpt"]

    ctx = corpus_recall.format_recall_context(res["hits"])
    assert "《明史札记》" in ctx
    assert "《历史演义》" not in ctx


def test_compare_context_uses_recall_and_bypasses_legacy_cache(tmp_path: Path):
    import sqlite3

    from bookcorpus.reading.service import ReadingService
    from bookcorpus.scripts import lib_fts_cjk as cjk

    (tmp_path / "books.toml").write_text("", encoding="utf-8")
    # Minimal readable book B0001
    b1_dir = tmp_path / "books" / "B0001"
    (b1_dir / "md").mkdir(parents=True)
    (b1_dir / "book.json").write_text(
        json.dumps(
            {"uid": "B0001", "title": "万历测试", "author": "甲", "subjects": ["人文社科", "历史"]}, ensure_ascii=False
        ),
        encoding="utf-8",
    )
    (b1_dir / "md" / "01_申时行调停.md").write_text(
        "# 第一章 申时行调停\n\n申时行主张调和党争，尽量大事化小，避免朝局决裂。\n", encoding="utf-8"
    )

    # Another book B0002 indexed in FTS5
    b2_dir = tmp_path / "books" / "B0002"
    (b2_dir / "md").mkdir(parents=True)
    (b2_dir / "book.json").write_text(
        json.dumps(
            {"uid": "B0002", "title": "明季别史", "author": "乙", "subjects": ["人文社科", "历史"]}, ensure_ascii=False
        ),
        encoding="utf-8",
    )
    (b2_dir / "md" / "01_别论.md").write_text(
        "# 第一章 别论\n\n申时行在调停立储风波时虽求稳妥，却被清流视作软弱。" * 3 + "\n", encoding="utf-8"
    )

    idx_dir = tmp_path / "build" / "检索"
    idx_dir.mkdir(parents=True)
    idx_con = sqlite3.connect(idx_dir / "index.db")
    idx_con.execute(
        "CREATE TABLE para (id INTEGER PRIMARY KEY, path TEXT, book TEXT, line INTEGER, "
        "chars INTEGER, tok TEXT, text TEXT)"
    )
    idx_con.execute("CREATE VIRTUAL TABLE para_fts USING fts5(tok, content='para', content_rowid='id')")
    tx = "申时行在调停立储风波时虽求稳妥，却被清流视作软弱。" * 4
    tok = cjk.index_text(tx)
    idx_con.execute(
        "INSERT INTO para VALUES (?, ?, ?, ?, ?, ?, ?)", (1, "books/B0002/md/01_别论.md", "B0002", 3, len(tx), tok, tx)
    )
    idx_con.execute("INSERT INTO para_fts(rowid, tok) VALUES (?, ?)", (1, tok))
    idx_con.commit()
    idx_con.close()

    lib_con = sqlite3.connect(tmp_path / "build" / "library.db")
    lib_con.execute("CREATE TABLE book (uid TEXT PRIMARY KEY, title TEXT, author TEXT, subject1 TEXT, subject2 TEXT)")
    lib_con.executemany(
        "INSERT INTO book VALUES (?, ?, ?, ?, ?)",
        [("B0001", "万历测试", "甲", "人文社科", "历史"), ("B0002", "明季别史", "乙", "人文社科", "历史")],
    )
    lib_con.commit()
    lib_con.close()

    captured = []

    class FakeClient:
        model = "fake"
        effort = "low"

        def available(self):
            return True

        def complete(self, messages, **_kwargs):
            captured.append(messages)
            payload = {
                "blueprint": "extension_dossier",
                "caption": "他书对照",
                "reading_note": "基于本地书库召回",
                "summary": "两书侧重不同。",
                "sections": [
                    {
                        "id": "cross_books",
                        "title": "他书印证与分歧",
                        "items": [
                            {
                                "stance": "分歧",
                                "title": "《明季别史》：评为软弱",
                                "body": "更强调清流视角批评。",
                                "blocks": ["B01"],
                                "source": "补充",
                            }
                        ],
                    },
                    {
                        "id": "blindspots",
                        "title": "本章视角边界与未展开处",
                        "items": [
                            {"title": "未展开地方财政", "body": "聚焦内阁互动。", "blocks": ["B01"], "source": "原文"}
                        ],
                    },
                ],
            }
            return json.dumps(payload, ensure_ascii=False), {"total_tokens": 42}

    svc = ReadingService(str(tmp_path), client=FakeClient())
    raw_ch = svc.library.read_chapter("B0001", 1)
    svc.store.save_companion(
        "B0001",
        1,
        {
            "source_sha256": raw_ch["source_sha256"],
            "people": [{"name": "申时行", "stance": "首辅", "role": "调停", "block_id": "B01"}],
        },
    )
    # Seed legacy pre-recall cache (missing recall_meta) -> must be bypassed!
    svc.store.save_chapter_tool(
        "B0001",
        1,
        "history_compare_context_compare_context",
        {"source_sha256": raw_ch["source_sha256"], "content": "旧缓存", "figure": {"blueprint": "extension_dossier"}},
    )
    assert svc.cached_chapter_tool("B0001", 1, action="compare_context", read_type="history") is None

    res = svc.assist(uid="B0001", n=1, action="compare_context", scope="chapter")
    assert res["cached"] is False
    assert res["recall_meta"]["hit_count"] == 1
    assert res["sources"][0]["uid"] == "B0002"
    assert res["sources"][0]["href"] == "/chapter/B0002/01"
    assert "《明季别史》" in captured[0][1]["content"]
    # Second call now hits cache WITH recall_meta & sources preserved
    cached = svc.assist(uid="B0001", n=1, action="compare_context", scope="chapter")
    assert cached["cached"] is True
    assert cached["sources"][0]["uid"] == "B0002"


def test_companion_gen_retries_empty_sections_and_rejects_shell():
    import pytest

    from bookcorpus.reading.companion_gen import generate_companion

    blocks = [{"id": f"B0{i}", "text": f"第{i}段正文内容。"} for i in range(1, 5)]
    empty_doc = {"pre": {"opening": "开卷", "stops": []}, "during": {"notes": []}, "post": {"hooks": []}}
    good_doc = {
        "pre": {"opening": "开卷", "stops": [{"title": "站一", "block_id": "B01", "pct_span": 50, "desc": "起"}]},
        "during": {"notes": [{"block_ids": ["B01"], "title": "站一", "move": "立论"}]},
        "post": {"hooks": [{"headline": "记忆点", "quote": "第1段正文内容", "block_id": "B01"}]},
    }

    calls = []

    class RetryClient:
        last_model = "fake"

        def complete_json(self, messages, **_kwargs):
            calls.append(messages)
            return (empty_doc if len(calls) == 1 else good_doc), {"total_tokens": 10}

    doc = generate_companion(RetryClient(), {"uid": "B0001", "title": "书"}, {"n": 1, "title": "章"}, blocks)
    assert len(calls) == 2
    assert len(doc["pre"]["stops"]) == 1
    assert len(doc["post"]["hooks"]) == 1

    class AlwaysEmptyClient:
        last_model = "fake"

        def complete_json(self, _messages, **_kwargs):
            return empty_doc, {"total_tokens": 10}

    with pytest.raises(ValueError, match=r"pre\.stops"):
        generate_companion(AlwaysEmptyClient(), {"uid": "B0001", "title": "书"}, {"n": 1, "title": "章"}, blocks)


def test_chapmap_drops_bad_quote_and_term_without_crashing():
    from bookcorpus.reading.chapmap import _normalize_chunk_refs

    chunk = [
        {"id": "B01", "kind": "paragraph", "text": "张居正去世后，朝廷失去重心。"},
        {"id": "B02", "kind": "paragraph", "text": "申时行主张调和党争。"},
    ]
    payload = {
        "units": [
            {
                "id": "U01",
                "source_blocks": ["B01"],
                "hard_info": True,
                "hard_info_note": "不存在的硬事实",
                "quotes": [{"block": "B01", "text": "模型改写的非逐字引文"}],
            },
            {
                "id": "U02",
                "source_blocks": ["B02"],
                "hard_info": False,
                "quotes": [{"block": "B02", "text": "申时行主张调和"}],
            },
        ],
        "terms": [
            {"term": "好词", "definition": "释义", "source_block": "B01", "quote": "申时行主张调和"},
            {"term": "坏词", "definition": "释义", "source_block": "B01", "quote": "完全编造的引文"},
        ],
        "sections": [{"id": "S01", "title": "第一节", "unit_ids": ["U01", "U02"]}],
    }
    out = _normalize_chunk_refs(payload, chunk=chunk)
    assert out["units"][0]["quotes"] == []
    assert out["units"][0]["hard_info"] is False
    assert "hard_info_note" not in out["units"][0]
    assert out["units"][1]["quotes"] == [{"block": "B02", "text": "申时行主张调和"}]
    assert len(out["terms"]) == 1
    assert out["terms"][0]["term"] == "好词"
    assert out["terms"][0]["source_block"] == "B02"


def test_companion_js_skips_long_or_punctuated_inline_marks():
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const wrapped = [];
const makeWalker = (txt) => {
  let done = false;
  return {
    nextNode() {
      if (done) return null;
      done = true;
      return { nodeValue: txt, parentElement: { closest() { return null; } } };
    },
  };
};
const sampleText = '军户与典有所遵，赋当均派，合从抄出酌行以及超长无标点十二字术语词条都在这里。';
const ctx = {
  window: { RD: {} },
  document: {
    getElementById(id) { return { id, querySelectorAll() { return []; } }; },
    createTreeWalker() { return makeWalker(sampleText); },
    createElement() {
      return {
        setAttribute() {}, addEventListener() {}, className: '',
        set textContent(v) { wrapped.push(v); },
      };
    },
    createDocumentFragment() { return { appendChild() {} }; },
    createTextNode(v) { return { v }; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  NodeFilter: { SHOW_TEXT: 4 },
  console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
const host = { innerHTML: '', querySelector() { return null; }, querySelectorAll() { return []; } };
const ctrl = ctx.window.RD.companion.createController({
  container: host,
  companion: null,
  chapterData: {
    blocks: [{ id: 'B01', text: '军户与典有所遵，赋当均派，合从抄出酌行以及超长无标点十二字术语词条都在这里。' }],
    chapter_map: {
      supported: true,
      sections: [{ id: 'S01', title: '节', summary: '', block_ids: ['B01'], nodes: [] }],
      terms: [
        { term: '军户', definition: 'ok', source_block: 'B01' },
        { term: '典有所遵，赋当均派，合从抄出酌行', definition: 'too long', source_block: 'B01' },
        { term: '超长无标点十二字术语词条', definition: 'over 10 chars', source_block: 'B01' },
      ],
    },
  },
});
ctrl.applyInlineMarks();
console.log(JSON.stringify(wrapped));
"""
    # Add minimal parentNode stub to avoid null replaceChild crash
    node_script = node_script.replace(
        "parentElement: { closest() { return null; } }",
        "parentElement: { closest() { return null; } }, parentNode: { replaceChild() {} }",
    )
    res = subprocess.run(["node", "-e", node_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    assert json.loads(res.stdout) == ["军户"]


def test_companion_prompts_and_post_tools_follow_read_type():
    from bookcorpus.reading import book_types, companion_gen

    social_prof = book_types.resolve_read_profile(["人文社科", "社会与经济"], title="置身事内")
    assert [t["key"] for t in social_prof["post_tools"]] == ["causal_loop", "metric_chart", "compare_context"]
    assert [t["label"] for t in social_prof["post_tools"]] == ["因果回路", "实证数据", "他书对照"]
    assert social_prof["debunked_label"] == "误区澄清"

    hist_prof = book_types.resolve_read_profile(["人文社科", "历史"], title="万历十五年")
    assert [t["key"] for t in hist_prof["post_tools"]] == ["parallel_timeline", "compare_context"]
    assert hist_prof["debunked_label"] == "史料辨伪"

    blocks = [{"id": "B01", "text": "分税制改革改变了地方政府的财政激励。"}]
    social_msgs = companion_gen.build_messages(
        {"uid": "B0001", "title": "置身事内", "author": "兰小欢", "subjects": ["人文社科", "社会与经济"]},
        {"n": 2, "title": "财税与政府行为"},
        blocks,
    )
    joined_social = social_msgs[0]["content"] + "\n" + social_msgs[1]["content"]
    assert "官制、典故" not in joined_social
    assert "史料证伪" not in joined_social
    assert "社会科学" in joined_social

    lit_msgs = companion_gen.build_messages(
        {"uid": "B0002", "title": "红楼梦", "author": "曹雪芹", "subjects": ["文学", "严肃文学小说"]},
        {"n": 1, "title": "第一回"},
        blocks,
    )
    joined_lit = lit_msgs[0]["content"] + "\n" + lit_msgs[1]["content"]
    assert "严禁剧透" in joined_lit
    assert "史料证伪" not in joined_lit


def test_companion_js_renders_dynamic_post_tools_and_labels():
    node_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const host = { innerHTML: '', querySelector() { return null; }, querySelectorAll() { return []; } };
const ctx = {
  window: { RD: {} },
  document: {
    getElementById() { return null; },
    querySelector() { return null; },
    createElement() { return { setAttribute() {}, addEventListener() {} }; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
const clicked = [];
const bodyEl = {
  innerHTML: '',
  querySelectorAll(sel) {
    if (sel === '[data-cp-tool-idx]') {
      return [0, 1, 2].map((i) => ({
        getAttribute() { return String(i); },
        addEventListener(_ev, fn) { if (i === 1) fn(); },
      }));
    }
    return [];
  },
};
host.querySelector = (sel) => (sel === '.cp-body-wrap' ? bodyEl : null);
const postTools = [
  { kind: 'diagram', key: 'causal_loop', label: '因果回路' },
  { kind: 'diagram', key: 'metric_chart', label: '实证数据' },
  { kind: 'extension', key: 'compare_context', label: '他书对照' },
];
ctx.window.RD.companion.createController({
  container: host,
  initialStage: 'post',
  chapterData: {
    blocks: [{ id: 'B01', text: '正文。' }],
    reading_profile: {
      read_type: 'social',
      debunked_label: '误区澄清',
      debunked_badge: '作者实证',
      uncertain_label: '作者没下死话的地方',
    },
  },
  companion: {
    post: {
      hooks: [{ kind_label: '核心观点', kind: 'primary', headline: '要点', quote: '正文。', block_id: 'B01' }],
      debunked: [{ claim: '常见误解', finding: '实际如此', quote: '正文。', block_id: 'B01' }],
    },
  },
  postTools,
  onRunPostTool(tool) { clicked.push(tool.key); },
});
console.log(JSON.stringify({ html: bodyEl.innerHTML, clicked }));
"""
    res = subprocess.run(["node", "-e", node_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    data = json.loads(res.stdout)
    assert "史料辨伪" not in data["html"]
    assert "误区澄清" in data["html"]
    assert "因果回路" in data["html"]
    assert "实证数据" in data["html"]
    assert "他书对照" in data["html"]
    assert "时间轴" not in data["html"]
    assert data["clicked"] == ["metric_chart"]


def test_recall_concepts_first_and_preserves_middle_dot():
    from bookcorpus.reading.corpus_recall import extract_chapter_queries

    comp = {
        "people": [{"name": "维克多·雨果"}, {"name": "乔治·W.布什"}],
        "concept_terms": ["框架效应", "严父道德"],
    }
    social_q = extract_chapter_queries({"title": "框架的力量"}, companion=comp, read_type="social")
    assert social_q[:2] == ["框架效应", "严父道德"]
    assert "维克多·雨果" in social_q
    assert "维克多" not in social_q
    assert "乔治" not in social_q

    hist_q = extract_chapter_queries({"title": "法国议会"}, companion=comp, read_type="history")
    assert hist_q[0] == "维克多·雨果"


def test_diagram_audit_strips_inline_bxx_from_prose():
    from bookcorpus.reading.diagram_audit import audit_blueprint_payload

    raw = {
        "blueprint": "metric_chart",
        "caption": "测试图【B01】",
        "reading_note": "看这里 [B02]",
        "summary": "议员十五分钟反转【B09】，再次表决【B44】。",
        "data": {"mode": "not_applicable", "reason": "无实证数据", "highlights": []},
    }
    res = audit_blueprint_payload(raw, {"B01", "B02", "B09", "B44"}, requested_blueprint="metric_chart")
    assert "B01" not in res["caption"]
    assert "B02" not in res["reading_note"]
    assert "B09" not in res["summary"]
    assert "B44" not in res["summary"]


def test_corpus_recall_dedups_titles_excludes_self_edition_and_gates_bm25(tmp_path: Path, monkeypatch):
    import sqlite3

    from bookcorpus.reading import corpus_recall
    from bookcorpus.scripts import lib_fts_cjk as cjk

    assert corpus_recall._norm_title("以利为利：财政关系与地方政府行为") == corpus_recall._norm_title(
        "以利为利 财政关系与地方政府行为"
    )
    assert corpus_recall._norm_title("思考, 快与慢") == corpus_recall._norm_title("思考，快与慢")
    assert corpus_recall._norm_title("对白的解剖 (二版) 副标题") == corpus_recall._norm_title("对白的解剖：别版")

    idx_dir = tmp_path / "build" / "检索"
    idx_dir.mkdir(parents=True)
    idx_con = sqlite3.connect(idx_dir / "index.db")
    idx_con.execute(
        "CREATE TABLE para (id INTEGER PRIMARY KEY, path TEXT, book TEXT, line INTEGER, "
        "chars INTEGER, tok TEXT, text TEXT)"
    )
    idx_con.execute("CREATE VIRTUAL TABLE para_fts USING fts5(tok, content='para', content_rowid='id')")
    samples = [
        (1, "books/B0002/md/01.md", "B0002", 1, 100, "分税制改革改变了中央和地方的财政分成。" * 3),
        (2, "books/B0003/md/01.md", "B0003", 1, 100, "分税制改革改变了中央和地方的财政分成。" * 3),
        (3, "books/B0004/md/01.md", "B0004", 1, 100, "分税制改革改变了中央和地方的财政分成。" * 3),
        (4, "books/B0005/md/01.md", "B0005", 1, 100, "小说里偶然提到了分税制改革四个字。" * 4),
    ]
    for pid, pth, bk, ln, ch, tx in samples:
        tok = cjk.index_text(tx)
        idx_con.execute("INSERT INTO para VALUES (?, ?, ?, ?, ?, ?, ?)", (pid, pth, bk, ln, ch, tok, tx))
        idx_con.execute("INSERT INTO para_fts(rowid, tok) VALUES (?, ?)", (pid, tok))
    idx_con.commit()
    idx_con.close()

    lib_con = sqlite3.connect(tmp_path / "build" / "library.db")
    lib_con.execute("CREATE TABLE book (uid TEXT PRIMARY KEY, title TEXT, author TEXT, subject1 TEXT, subject2 TEXT)")
    lib_con.executemany(
        "INSERT INTO book VALUES (?, ?, ?, ?, ?)",
        [
            ("B0001", "置身事内：中国政府与经济发展", "兰小欢", "人文社科", "社会与经济"),
            ("B0002", "置身事内（精装版）", "兰小欢", "人文社科", "社会与经济"),
            ("B0003", "以利为利：财政关系与地方政府行为", "周飞舟", "人文社科", "社会与经济"),
            ("B0004", "以利为利 财政关系与地方政府行为", "周飞舟", "人文社科", "社会与经济"),
            ("B0005", "官场小说", "丙", "文学", "严肃文学小说"),
        ],
    )
    lib_con.commit()
    lib_con.close()

    # Dedup: self-edition B0002 dropped, duplicate B0004 dropped, fiction B0005 dropped -> only B0003
    res = corpus_recall.recall_other_books(
        str(tmp_path),
        exclude_uid="B0001",
        query_terms=["分税制"],
        preferred_read_type="social",
        limit_books=5,
    )
    assert [h["uid"] for h in res["hits"]] == ["B0003"]
    assert res["filtered_out"] == 3

    # BM25 gate active -> weak single-match hit dropped honestly (0 hits, no forced padding)
    monkeypatch.setattr(corpus_recall, "MIN_PARAS_FOR_BM25_GATE", 1)
    gated = corpus_recall.recall_other_books(
        str(tmp_path),
        exclude_uid="B0001",
        query_terms=["分税制"],
        preferred_read_type="social",
        limit_books=5,
    )
    assert gated["hits"] == []
    assert gated["filtered_out"] == 4
    assert "阈值" in gated["reason"]


def test_strip_inline_bxx_inside_section_items_and_dedup_during_terms():
    from bookcorpus.reading.companion_gen import audit_and_normalize_companion
    from bookcorpus.reading.diagram_audit import audit_blueprint_payload

    raw_ext = {
        "blueprint": "extension_dossier",
        "caption": "对照题",
        "reading_note": "导读",
        "summary": "总评",
        "sections": [
            {
                "id": "cross_books",
                "title": "他书印证与分歧",
                "items": [
                    {
                        "stance": "印证",
                        "title": "《他书》：观点",
                        "body": "本章以程序约束界定负责制[B04]，他书亦然[B37][B44]。",
                        "blocks": ["B04", "B37"],
                        "source": "补充",
                    }
                ],
            }
        ],
    }
    res = audit_blueprint_payload(raw_ext, {"B04", "B37", "B44"}, requested_action="compare_context")
    item = res["sections"][0]["items"][0]
    assert "B04" not in item["body"]
    assert "B37" not in item["body"]
    assert "B44" not in item["detail"]
    assert item["blocks"] == ["B04", "B37"]

    blocks = [{"id": "B01", "text": "分税制改革与两个比重。"}, {"id": "B02", "text": "再次提到分税制与两个比重。"}]
    comp = audit_and_normalize_companion(
        {
            "during": {
                "notes": [
                    {
                        "block_ids": ["B01"],
                        "title": "站一",
                        "terms": [{"key": "两个比重", "def": "释义一"}, {"key": "分税制", "def": "释义二"}],
                    },
                    {
                        "block_ids": ["B02"],
                        "title": "站二",
                        "terms": [{"key": "两个比重", "def": "重复"}, {"key": "税收返还", "def": "新词"}],
                    },
                ]
            }
        },
        uid="B0001",
        n=1,
        source_sha="abc",
        blocks=blocks,
    )
    assert [t["key"] for t in comp["during"]["notes"][0]["terms"]] == ["两个比重", "分税制"]
    assert [t["key"] for t in comp["during"]["notes"][1]["terms"]] == ["税收返还"]


def test_practical_option_a_tensions_label_and_decision_prefix_dedup():
    from bookcorpus.reading import book_types, companion_gen

    prac = book_types.resolve_read_profile(["生活与实用", "求职与职业"], title="深度工作")
    assert [t["key"] for t in prac["post_tools"]] == ["checklist", "decision_tree"]
    assert prac["tensions_label"] == ""
    msgs = companion_gen.build_messages(
        {"uid": "B1897", "title": "深度工作", "subjects": ["生活与实用", "求职与职业"]},
        {"n": 22, "title": "选定你的深度哲学"},
        [{"id": "B01", "text": "正文。"}],
    )
    assert "本书型不要输出 post.tensions" in msgs[1]["content"]

    social = book_types.resolve_read_profile(["人文社科", "社会与经济"], title="置身事内")
    assert social["tensions_label"] == "核心张力"

    # companion.js hides tensions when tensions_label === ""
    comp_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const bodyEl = { innerHTML: '', querySelectorAll() { return []; } };
const host = {
  innerHTML: '',
  querySelector(s) { return s === '.cp-body-wrap' ? bodyEl : null; },
  querySelectorAll() { return []; },
};
const ctx = {
  window: { RD: {} },
  document: {
    getElementById() { return null; },
    querySelector() { return null; },
    createElement() { return { setAttribute() {}, addEventListener() {} }; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
ctx.window.RD.companion.createController({
  container: host,
  initialStage: 'post',
  chapterData: {
    blocks: [{ id: 'B01', text: '正文。' }],
    reading_profile: { read_type: 'practical', tensions_label: '' },
  },
  companion: {
    post: {
      hooks: [{ kind_label: '要点', kind: 'primary', headline: 'h', quote: '正文。', block_id: 'B01' }],
      tensions: [{
        title: '① A vs B', tag: '对决', left_title: 'A', left_body: 'x',
        right_title: 'B', right_body: 'y', deadlock: 'z', block_id: 'B01',
      }],
    },
  },
  postTools: [
    { kind: 'extension', key: 'checklist', label: '自检清单' },
    { kind: 'diagram', key: 'decision_tree', label: '决策树' },
  ],
  profileLabels: {
    debunked_label: '常见误区',
    debunked_badge: '反例警示',
    uncertain_label: '适用边界与待验证处',
    tensions_label: '',
  },
  onRunPostTool() {},
});
console.log(bodyEl.innerHTML);
"""
    res = subprocess.run(["node", "-e", comp_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    assert "A vs B" not in res.stdout
    assert "核心张力" not in res.stdout
    assert "自检清单" in res.stdout
    assert "决策树" in res.stdout

    # diagram_renderer.js does not double-prefix 若「若...」 / 如果「若...」
    ren_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const makeEl = () => ({
  innerHTML: '', style: {}, setAttribute() {}, getAttribute() { return ''; },
  addEventListener() {}, querySelector() { return null; }, querySelectorAll() { return []; },
  getBoundingClientRect() { return { width: 200, height: 100 }; },
});
const container = makeEl();
const escMap = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => escMap[c]);
const ctx = {
  window: { RD: { esc } },
  document: {
    getElementById() { return null; },
    createElement() { return makeEl(); },
    querySelector() { return null; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
ctx.window.RD.diagrams.renderBlueprintCard(container, {
  blueprint: 'decision_tree',
  caption: '测试决策树',
  reading_note: '导读',
  data: {
    nodes: [
      { id: 'D1', role: 'diagnosis', label: '怎么选？', detail: '说明', blocks: ['B01'], source: '原文' },
      { id: 'D2', role: 'strategy', label: '策略A', detail: '说明', blocks: ['B01'], source: '原文' },
    ],
    edges: [{ from: 'D1', to: 'D2', label: '若能消失' }],
  },
}, {});
console.log(container.innerHTML);
"""
    r2 = subprocess.run(["node", "-e", ren_script, str(RENDERER_JS)], capture_output=True, text=True, check=True)
    assert "若「若能消失」" not in r2.stdout
    assert "如果「若能消失」" not in r2.stdout
    assert "若「能消失」" in r2.stdout
    assert "如果「能消失」" in r2.stdout


def test_social_only_companion_upgrades_and_during_glossary_dedup():
    from bookcorpus.reading import book_types, companion_gen

    social = book_types.resolve_read_profile(["人文社科", "社会与经济"], title="置身事内")
    assert social["people_label"] == "关键行动者 / 学者"
    assert social["debunked_badge"] == "作者辨析"
    assert social["show_core_thesis"] is True
    assert social["show_evidence_note"] is True

    hist = book_types.resolve_read_profile(["人文社科", "历史"], title="万历十五年")
    assert hist["people_label"] == "出场人物"
    assert hist["show_core_thesis"] is False
    assert hist["show_evidence_note"] is False

    blocks = [{"id": "B01", "text": "土地财政与建设用地指标。"}]
    s_msgs = companion_gen.build_messages(
        {"uid": "B0366", "title": "置身事内", "subjects": ["人文社科", "社会与经济"]},
        {"n": 13, "title": "土地财政"},
        blocks,
    )
    assert '"core_thesis"' in s_msgs[1]["content"]
    assert '"evidence"' in s_msgs[1]["content"]

    h_msgs = companion_gen.build_messages(
        {"uid": "B0019", "title": "万历十五年", "subjects": ["人文社科", "历史"]},
        {"n": 8, "title": "世间已无张居正"},
        blocks,
    )
    assert '"core_thesis"' not in h_msgs[1]["content"]
    assert '"evidence"' not in h_msgs[1]["content"]

    # companion.js renders core_thesis + evidence only when enabled, renames people, skips pre.glossary dup in during
    script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const bodyEl = { innerHTML: '', querySelectorAll() { return []; } };
const host = {
  innerHTML: '',
  querySelector(s) { return s === '.cp-body-wrap' ? bodyEl : null; },
  querySelectorAll() { return []; },
};
const ctx = {
  window: { RD: {} },
  document: {
    getElementById() { return null; },
    querySelector() { return null; },
    createElement() { return { setAttribute() {}, addEventListener() {} }; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
const doc = {
  people: [{ name: '地方政府', stance: '主体', role: '招商', block_id: 'B01' }],
  pre: { opening: '开', glossary: [{ term: '建设用地指标', def: '额度' }] },
  during: {
    notes: [{
      block_ids: ['B01'], title: '站一', move: '立论',
      terms: [{ key: '建设用地指标', def: '重复定义' }, { key: '招拍挂', def: '新词' }],
    }],
  },
  post: {
    core_thesis: '土地财政实质是房地产财政。',
    hooks: [{ kind_label: '核心观点', kind: 'primary', headline: '要点', quote: '土地财政', block_id: 'B01' }],
    debunked: [{ claim: '误区', finding: '辨析', quote: '土地财政', block_id: 'B01' }],
    evidence: { method: '宏观统计与跨国对比。', limits: ['未区分东西部差异。'] },
  },
};
const ctrl = ctx.window.RD.companion.createController({
  container: host,
  initialStage: 'pre',
  chapterData: {
    blocks: [{ id: 'B01', text: '土地财政与建设用地指标。' }],
    reading_profile: { read_type: 'social' },
  },
  companion: doc,
  profileLabels: {
    people_label: '关键行动者 / 学者',
    debunked_label: '误区澄清',
    debunked_badge: '作者辨析',
    uncertain_label: '作者没下死话的地方',
    tensions_label: '核心张力',
    show_core_thesis: true,
    show_evidence_note: true,
  },
});
const preHtml = bodyEl.innerHTML;
ctrl.setStage('during');
const duringHtml = bodyEl.innerHTML;
ctrl.setStage('post');
const postHtml = bodyEl.innerHTML;
console.log(JSON.stringify({ preHtml, duringHtml, postHtml }));
"""
    res = subprocess.run(["node", "-e", script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    out = json.loads(res.stdout)
    assert "关键行动者 / 学者" in out["preHtml"]
    assert "出场人物" not in out["preHtml"]
    assert "招拍挂" in out["duringHtml"]
    assert "重复定义" not in out["duringHtml"]
    assert "核心论点" in out["postHtml"]
    assert "土地财政实质是房地产财政。" in out["postHtml"]
    assert "证据与方法" in out["postHtml"]
    assert "未区分东西部差异。" in out["postHtml"]
    assert "作者辨析" in out["postHtml"]
    assert "三天后还能记住的锚点" in out["postHtml"]
    assert "3 个锚点" not in out["postHtml"]


def test_history_specific_companion_switches_are_isolated():
    from bookcorpus.reading import book_types, companion_gen

    blocks = [{"id": "B01", "text": "万历皇帝怠政。"}]
    hist = book_types.resolve_read_profile(["人文社科", "历史"], title="万历十五年")
    assert hist["term_badge"] == "背景与典故"
    assert hist["questions_badge"] == "默认不剧透"
    assert hist["tensions_label"] == "核心张力对决"
    assert hist["debunked_label"] == "史料辨伪"
    assert hist["debunked_badge"] == "作者实证"
    assert hist["uncertain_label"] == "作者没下死话的地方"

    h_msgs = companion_gen.build_messages(
        {"uid": "B0019", "title": "万历十五年", "subjects": ["人文社科", "历史"]},
        {"n": 8, "title": "世间已无张居正"},
        blocks,
    )
    assert "对决标题" in h_msgs[1]["content"]
    assert "共同困局或史论结论" in h_msgs[1]["content"]
    assert "史料辨伪" in h_msgs[1]["content"]

    p_msgs = companion_gen.build_messages(
        {"uid": "B1897", "title": "深度工作", "subjects": ["生活与实用", "求职与职业"]},
        {"n": 22, "title": "选定你的深度哲学"},
        blocks,
    )
    assert '"tensions"' not in p_msgs[1]["content"]
    assert "对决标题" not in p_msgs[1]["content"]
    assert "史料辨伪" not in p_msgs[1]["content"]

    s_msgs = companion_gen.build_messages(
        {"uid": "B0366", "title": "置身事内", "subjects": ["人文社科", "社会与经济"]},
        {"n": 13, "title": "土地财政"},
        blocks,
    )
    assert '"tensions"' in s_msgs[1]["content"]
    assert "对决标题" not in s_msgs[1]["content"]
    assert "史料辨伪" not in s_msgs[1]["content"]


def test_literature_option_a_people_hint_and_relation_graph_not_applicable():
    from bookcorpus.reading import book_types, companion_gen, diagram_audit

    lit = book_types.resolve_read_profile(["文学", "诗歌"], title="荒原")
    assert [t["key"] for t in lit["post_tools"]] == ["relation_graph", "imagery"]
    assert [t["label"] for t in lit["post_tools"]] == ["人物关系", "意象与细读"]

    blocks = [{"id": "B01", "text": "四月是最残忍的月份。"}]
    l_msgs = companion_gen.build_messages(
        {"uid": "B1243", "title": "荒原", "subjects": ["文学", "诗歌"]},
        {"n": 28, "title": "一死者的葬礼"},
        blocks,
    )
    assert "不含译注人物与仅作论据顺带提及的历史/文学典故" in l_msgs[0]["content"]
    assert "只列出正文实际出场或直接对话的角色" in l_msgs[0]["content"]

    h_msgs = companion_gen.build_messages(
        {"uid": "B0019", "title": "万历十五年", "subjects": ["人文社科", "历史"]},
        {"n": 8, "title": "世间已无张居正"},
        blocks,
    )
    assert "不含译注人物" not in h_msgs[0]["content"]

    audited = diagram_audit.audit_blueprint_payload(
        {
            "blueprint": "relation_graph",
            "caption": "本章无互动人物网",
            "reading_note": "抒情诗无须强画人物关系。",
            "summary": "全诗由意象拼贴推进。",
            "data": {
                "mode": "not_applicable",
                "not_applicable_reason": "全章为抒情诗意象拼贴，缺乏真实互动人物群。",
                "nodes": [],
                "edges": [],
            },
        },
        {"B01"},
        fallback_block_ids=["B01"],
        requested_blueprint="relation_graph",
    )
    assert audited["blueprint"] == "relation_graph"
    assert audited["data"]["mode"] == "not_applicable"
    assert audited["data"]["nodes"] == []
    assert audited["data"]["edges"] == []

    ren_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const makeEl = () => ({
  innerHTML: '', style: {}, setAttribute() {}, getAttribute() { return ''; },
  addEventListener() {}, querySelector() { return null; }, querySelectorAll() { return []; },
  getBoundingClientRect() { return { width: 200, height: 100 }; },
});
const container = makeEl();
const escMap = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => escMap[c]);
const ctx = {
  window: { RD: { esc } },
  document: {
    getElementById() { return null; },
    createElement() { return makeEl(); },
    querySelector() { return null; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
ctx.window.RD.diagrams.renderBlueprintCard(container, {
  blueprint: 'relation_graph',
  caption: '本章无互动人物网',
  reading_note: '说明',
  data: { mode: 'not_applicable', not_applicable_reason: '抒情诗无真实互动人物群。', nodes: [], edges: [] },
}, {});
console.log(container.innerHTML);
"""
    res = subprocess.run(["node", "-e", ren_script, str(RENDERER_JS)], capture_output=True, text=True, check=True)
    assert 'data-qa-target="relation-na"' in res.stdout
    assert "本章无显著互动人物关系网" in res.stdout
    assert "抒情诗无真实互动人物群。" in res.stdout


def test_science_option_a_switches_and_labels():
    from bookcorpus.reading import book_types, companion_gen

    sci = book_types.resolve_read_profile(["科学技术", "物理与天文"], title="时间的秩序")
    assert [t["key"] for t in sci["post_tools"]] == ["derivation_dag", "sensitivity_chart"]
    assert [t["label"] for t in sci["post_tools"]] == ["推导链", "临界与参数"]
    assert sci["show_core_thesis"] is True
    assert sci["show_evidence_note"] is True
    assert sci["core_thesis_label"] == "核心结论 / 规律"
    assert sci["evidence_note_label"] == "理想化前提与检验依据"
    assert sci["evidence_method_label"] == "关键前提与检验方式"
    assert sci["evidence_limits_label"] == "成立条件与失效边界"

    social = book_types.resolve_read_profile(["人文社科", "社会与经济"], title="置身事内")
    assert social["core_thesis_label"] == "核心论点"
    assert social["evidence_note_label"] == "证据与方法"
    assert social["evidence_method_label"] == "主要证据与方法"
    assert social["evidence_limits_label"] == "识别与样本局限"

    blocks = [{"id": "B01", "text": "孤立系统中 ΔS≥0。"}]
    s_msgs = companion_gen.build_messages(
        {"uid": "B0241", "title": "时间的秩序", "subjects": ["科学技术", "物理与天文"]},
        {"n": 5, "title": "2. 方向的消失"},
        blocks,
    )
    assert "严禁收录分子、蒸汽机" in s_msgs[0]["content"]
    assert "不含顺带引用的非科学历史人物" in s_msgs[0]["content"]
    assert "概括本章最终推出的科学结论" in s_msgs[1]["content"]
    assert "点明本章依赖哪些理想化前提" in s_msgs[1]["content"]
    assert "成立" not in s_msgs[1]["content"] or "失效" in s_msgs[1]["content"]

    comp_script = r"""
const fs = require('fs');
const vm = require('vm');
const code = fs.readFileSync(process.argv[1], 'utf8');
const bodyEl = { innerHTML: '', querySelectorAll() { return []; } };
const host = {
  innerHTML: '',
  querySelector(s) { return s === '.cp-body-wrap' ? bodyEl : null; },
  querySelectorAll() { return []; },
};
const ctx = {
  window: { RD: {} },
  document: {
    getElementById() { return null; },
    querySelector() { return null; },
    createElement() { return { setAttribute() {}, addEventListener() {} }; },
    addEventListener() {},
    body: { contains() { return false; }, appendChild() {} },
  },
  console, Math, Number, String, Array, Object, Set, Map, RegExp, setTimeout, clearTimeout,
};
ctx.globalThis = ctx;
vm.runInNewContext(code, ctx);
ctx.window.RD.companion.createController({
  container: host,
  initialStage: 'post',
  chapterData: {
    blocks: [{ id: 'B01', text: '孤立系统中 ΔS≥0。' }],
    reading_profile: { read_type: 'science', show_core_thesis: true, show_evidence_note: true },
  },
  companion: {
    post: {
      core_thesis: '时间方向仅在热量参与处显现。',
      evidence: {
        method: '热力学第二定律与玻尔兹曼洗牌类比',
        limits: ['仅限孤立系统与宏观粗粒化视角'],
      },
      hooks: [],
    },
  },
  postTools: [
    { kind: 'diagram', key: 'derivation_dag', label: '推导链' },
    { kind: 'diagram', key: 'sensitivity_chart', label: '临界与参数' },
  ],
  profileLabels: {
    debunked_label: '旧说澄清',
    debunked_badge: '科学依据',
    uncertain_label: '适用边界与未解处',
    tensions_label: '',
    show_core_thesis: true,
    show_evidence_note: true,
    core_thesis_label: '核心结论 / 规律',
    evidence_note_label: '理想化前提与检验依据',
    evidence_method_label: '关键前提与检验方式',
    evidence_limits_label: '成立条件与失效边界',
  },
  onRunPostTool() {},
});
console.log(bodyEl.innerHTML);
"""
    out = subprocess.run(["node", "-e", comp_script, str(COMPANION_JS)], capture_output=True, text=True, check=True)
    assert "核心结论 / 规律" in out.stdout
    assert "理想化前提与检验依据" in out.stdout
    assert "关键前提与检验方式" in out.stdout
    assert "成立条件与失效边界" in out.stdout
    assert "推导链" in out.stdout
    assert "临界与参数" in out.stdout


def test_philosophy_switches_and_labels():
    from bookcorpus.reading import book_types, companion_gen

    phil = book_types.resolve_read_profile(["人文社科", "思想与哲学"], title="人生的智慧")
    assert [t["key"] for t in phil["post_tools"]] == ["argument_map", "lineage_dag", "term_contrast"]
    assert [t["label"] for t in phil["post_tools"]] == ["论证树", "思想谱系", "词义辨析"]
    assert phil["show_core_thesis"] is True
    assert phil["show_evidence_note"] is True
    assert phil["core_thesis_label"] == "核心命题 / 立场"
    assert phil["evidence_note_label"] == "论证路径与隐含前提"
    assert phil["evidence_method_label"] == "主要论证方式 / 思想实验"
    assert phil["evidence_limits_label"] == "隐含前提与潜在反驳"

    msgs = companion_gen.build_messages(
        {"uid": "B0127", "title": "人生的智慧", "subjects": ["人文社科", "思想与哲学"]},
        {"n": 3, "title": "第一章基本的划分"},
        [{"id": "B01", "text": "人的幸福首先取决于自身的构成。"}],
    )
    assert "不收整句引文" in msgs[0]["content"]
    assert "排除自然科学" in msgs[0]["content"]
    assert "勿把“地位衰落但影响仍大”" in msgs[1]["content"]
    assert "概括作者本章到底立了什么核心命题与立场" in msgs[1]["content"]
    assert "隐含未言明前提、潜在反例" in msgs[1]["content"]
