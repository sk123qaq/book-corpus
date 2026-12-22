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
    assert [h["uid"] for h in res["hits"]] == ["B0003", "B0002"]
    assert res["hits"][0]["title"] == "明史札记"
    assert res["hits"][0]["author"] == ""  # junk domain author stripped
    assert "明史专著分析" in res["hits"][0]["excerpt"]

    ctx = corpus_recall.format_recall_context(res["hits"])
    assert "《明史札记》" in ctx
    assert "《历史演义》" in ctx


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
