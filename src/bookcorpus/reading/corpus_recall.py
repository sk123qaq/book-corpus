"""本地书库只读召回：为「他书对照」提供可核对的真实他书段落证据。

直接复用 ``build/检索/index.db``（FTS5 bigram）与 ``build/library.db``，
不依赖 8765 检索服务是否在运行；索引缺失或无命中时诚实返回空结果。
"""

from __future__ import annotations

import re
import sqlite3
from pathlib import Path
from typing import Any

from ..scripts import lib_fts_cjk as cjk

_CHAPTER_PREFIX_RE = re.compile(r"^第[一二三四五六七八九十百千万零〇\d]+[章节回卷篇部][·\s:：_\-]*")
_DOMAIN_JUNK_RE = re.compile(r"(?:z-lib|1lib|z-library|\.sk\b|\.org\b|\.com\b|\.net\b)", re.I)
_QUERY_STOP = frozenset(
    {
        "第一章",
        "第二章",
        "第三章",
        "第四章",
        "第五章",
        "第六章",
        "第七章",
        "第八章",
        "第九章",
        "第十章",
        "注释",
        "引言",
        "序言",
        "前言",
        "后记",
        "结语",
        "附录",
        "目录",
        "导论",
        "概述",
        "总结",
        "历史",
        "社会",
        "中国",
        "问题",
        "结构",
        "制度",
        "系统",
        "过程",
        "原因",
        "结果",
        "背景",
        "意义",
        "影响",
        "关系",
        "特点",
        "分析",
        "研究",
        "理论",
        "概念",
        "方法",
        "案例",
        "作者",
        "本章",
        "本书",
    }
)
_NON_FICTION_TYPES = frozenset({"history", "social", "philosophy", "science"})
_NON_FICTION_PREF = frozenset(
    {"历史", "人类学与考古", "社会与经济", "政治与法律", "心理与认知", "语言与文字", "思想与哲学", "宗教与神话"}
)
# SQLite FTS5 bm25() 为负值，越小越相关；两档阈值由真实书库抽样探测确定。
# 极小索引（测试/刚建库）IDF 远低于千书语料，故只在语料足够大时启用绝对 BM25 门槛。
MULTI_MATCH_MAX_BM25 = -11.5
SINGLE_MATCH_MAX_BM25 = -13.0
MIN_PARAS_FOR_BM25_GATE = 1000
_TITLE_SUB_SPLIT_RE = re.compile(r"[:：=]|(?<=[\u4e00-\u9fff])\s+(?=[\u4e00-\u9fff])")
_TITLE_PAREN_SUFFIX_RE = re.compile(r"[（(][^）)]*(?:版|册|卷|译|著|精校|套装|修订|增订|全)[^）)]*[）)]")
_TITLE_PUNCT_RE = re.compile(r"[\s,，.。;；!！?？·•・'\"“”‘’\-—–_（）()\[\]【】《》/\\|]+")


def _norm_title(title: str) -> str:
    """规范化主书名，合并标点/副标题/版本后缀不同的同书副本。"""
    raw = str(title or "").strip().lower()
    if not raw:
        return ""
    raw = _TITLE_PAREN_SUFFIX_RE.sub("", raw)
    raw = _TITLE_SUB_SPLIT_RE.split(raw, maxsplit=1)[0]
    return _TITLE_PUNCT_RE.sub("", raw)


def _clean_author(author: str) -> str:
    txt = str(author or "").strip()
    if not txt or _DOMAIN_JUNK_RE.search(txt):
        return ""
    return txt


def _index_paths(root: str) -> tuple[Path, Path]:
    base = Path(str(root or "").strip())
    return (
        base / "build" / "检索" / "index.db",
        base / "build" / "library.db",
    )


def _split_candidates(text: str) -> list[str]:
    clean = _CHAPTER_PREFIX_RE.sub("", str(text or "").strip())
    parts = re.split(r"[\s，、。；：！？“”\"'‘’（）()·—\-/\\|]+", clean)
    out: list[str] = []
    for p in parts:
        w = p.strip()
        if 2 <= len(w) <= 10 and w not in _QUERY_STOP:
            out.append(w)
    return out


def _clean_entity(text: str) -> list[str]:
    """拆分 '东林党（含顾宪成）' / '阴、阳' 等复合词为干净检索词，保留外文译名中的 '·'。"""
    raw = str(text or "").strip()
    if not raw:
        return []
    parts = re.split(r"[（()）、，,；;/\\\s]+", raw)
    out: list[str] = []
    for p in parts:
        w = p.strip().strip("·")
        if w.startswith("含") and len(w) >= 3:
            w = w[1:].strip()
        if w.endswith("皇帝") and len(w) >= 4:
            w = w[:-2].strip()
        if 2 <= len(w) <= 12 and w not in _QUERY_STOP:
            out.append(w)
    return out


def extract_chapter_queries(
    chapter: dict[str, Any] | None,
    *,
    companion: dict[str, Any] | None = None,
    chapter_map: dict[str, Any] | None = None,
    question: str = "",
    read_type: str = "",
    max_queries: int = 5,
) -> list[str]:
    """从读者追问、三态伴读稿、章节地图或章节标题确定性提取 2–5 个检索词。"""
    picked: list[str] = []
    seen: set[str] = set()

    def _add(term: str) -> None:
        for w in _clean_entity(term):
            if w in seen:
                continue
            seen.add(w)
            picked.append(w)
            if len(picked) >= max_queries:
                return

    if question:
        for w in _split_candidates(question):
            _add(w)
            if len(picked) >= max_queries:
                return picked

    curated = companion if isinstance(companion, dict) and not companion.get("stale") else None
    if curated:
        # 历史书人物/专名召回更准；社科/哲学/科学/实用书优先取核心概念词，避免译名首词跑偏
        concepts_first = read_type in {"social", "philosophy", "science", "practical"}
        if concepts_first:
            for t in (curated.get("concept_terms") or [])[:4]:
                _add(t)
                if len(picked) >= max_queries:
                    return picked
            for p in (curated.get("people") or [])[:4]:
                if isinstance(p, dict):
                    _add(p.get("name") or "")
                    if len(picked) >= max_queries:
                        return picked
        else:
            for p in (curated.get("people") or [])[:5]:
                if isinstance(p, dict):
                    _add(p.get("name") or "")
                    if len(picked) >= max_queries:
                        return picked
            for t in (curated.get("concept_terms") or [])[:4]:
                _add(t)
                if len(picked) >= max_queries:
                    return picked
        for s in ((curated.get("pre") or {}).get("stops") or [])[:3]:
            if isinstance(s, dict):
                for w in _split_candidates(s.get("title") or "")[:2]:
                    _add(w)
                    if len(picked) >= max_queries:
                        return picked

    cmap = chapter_map if isinstance(chapter_map, dict) and not chapter_map.get("stale") else None
    if cmap and len(picked) < max_queries:
        for t in (cmap.get("terms") or [])[:5]:
            if isinstance(t, dict):
                _add(t.get("term") or "")
                if len(picked) >= max_queries:
                    return picked
        for sec in (cmap.get("sections") or [])[:4]:
            if isinstance(sec, dict):
                for w in _split_candidates(sec.get("title") or "")[:1]:
                    _add(w)
                    if len(picked) >= max_queries:
                        return picked

    if chapter and len(picked) < max_queries:
        for w in _split_candidates((chapter or {}).get("title") or ""):
            _add(w)
            if len(picked) >= max_queries:
                return picked

    return picked[:max_queries]


def _make_excerpt(text: str, query: str, limit: int = 240) -> str:
    body = " ".join(str(text or "").split())
    if len(body) <= limit:
        return body
    pos = body.find(query) if query else -1
    if pos < 0:
        return body[:limit].rstrip() + "…"
    start = max(0, pos - 60)
    end = min(len(body), start + limit)
    snippet = body[start:end].strip()
    if start > 0:
        snippet = "…" + snippet
    if end < len(body):
        snippet = snippet + "…"
    return snippet


def _subject_rank(sub1: str, sub2: str, preferred_read_type: str) -> int:
    """非虚构史学/社科书优先于文学小说，避免「他书对照」被演义/网文占据。"""
    if preferred_read_type in _NON_FICTION_TYPES:
        if sub2 in _NON_FICTION_PREF:
            return 0
        if sub1 in {"人文社科", "科学技术"} and "小说" not in sub2:
            return 1
        if "小说" in sub2 or "网络文学" in sub2:
            return 3
    return 2


def recall_other_books(
    root: str,
    *,
    exclude_uid: str,
    query_terms: list[str],
    preferred_read_type: str = "",
    limit_books: int = 5,
    min_chars: int = 80,
) -> dict[str, Any]:
    """从本地 ``index.db`` 召回其他书的相关段落，按书去重并优先同领域非虚构。"""
    queries = [str(q or "").strip() for q in (query_terms or []) if str(q or "").strip()]
    index_db, library_db = _index_paths(root)
    if not queries:
        return {
            "available": index_db.exists(),
            "reason": "未能从本章提取有效检索词",
            "queries": [],
            "hits": [],
        }
    if not index_db.exists():
        return {
            "available": False,
            "reason": "本地检索索引未构建",
            "queries": queries,
            "hits": [],
        }

    meta_by_uid: dict[str, tuple[str, str, str, str]] = {}
    lib_con = None
    idx_con = None
    try:
        idx_con = sqlite3.connect(f"file:{index_db}?mode=ro", uri=True)
        total_paras = int(idx_con.execute("SELECT COUNT(*) FROM para").fetchone()[0] or 0)
        use_bm25_gate = total_paras >= MIN_PARAS_FOR_BM25_GATE
        exclude_norm_title = ""
        if library_db.exists():
            lib_con = sqlite3.connect(f"file:{library_db}?mode=ro", uri=True)
            erow = lib_con.execute("SELECT title FROM book WHERE uid = ?", (exclude_uid,)).fetchone()
            if erow and erow[0]:
                exclude_norm_title = _norm_title(erow[0])

        candidates: dict[str, dict[str, Any]] = {}
        for q in queries:
            expr = cjk.query_expr(q)
            if not expr:
                continue
            try:
                rows = idx_con.execute(
                    "SELECT p.book, p.path, p.line, p.text, bm25(para_fts) AS score "
                    "FROM para_fts f JOIN para p ON p.id = f.rowid "
                    "WHERE para_fts MATCH ? AND p.book != ? AND p.chars >= ? "
                    "ORDER BY score LIMIT 40",
                    (expr, exclude_uid, min_chars),
                ).fetchall()
            except sqlite3.OperationalError:
                continue
            for uid, path, line, text, bm25_score in rows:
                uid_str = str(uid or "").strip()
                if not uid_str or uid_str == exclude_uid:
                    continue
                if uid_str not in meta_by_uid:
                    if lib_con is not None:
                        mrow = lib_con.execute(
                            "SELECT title, author, subject1, subject2 FROM book WHERE uid = ?",
                            (uid_str,),
                        ).fetchone()
                    else:
                        mrow = None
                    meta_by_uid[uid_str] = (
                        str(mrow[0] or uid_str) if mrow else uid_str,
                        _clean_author(mrow[1] if mrow else ""),
                        str(mrow[2] or "") if mrow else "",
                        str(mrow[3] or "") if mrow else "",
                    )
                title, author, sub1, sub2 = meta_by_uid[uid_str]
                sub_rank = _subject_rank(sub1, sub2, preferred_read_type)
                cur = candidates.get(uid_str)
                # 多词命中加分；单书保留最相关的一段
                if cur is None:
                    candidates[uid_str] = {
                        "uid": uid_str,
                        "title": title,
                        "author": author,
                        "subject": sub2 or sub1,
                        "path": str(path or ""),
                        "line": int(line or 0),
                        "query": q,
                        "matched_queries": [q],
                        "bm25": float(bm25_score or 0.0),
                        "sub_rank": sub_rank,
                        "excerpt": _make_excerpt(text, q, limit=260),
                    }
                else:
                    if q not in cur["matched_queries"]:
                        cur["matched_queries"].append(q)
                    if float(bm25_score or 0.0) < cur["bm25"]:
                        cur["bm25"] = float(bm25_score or 0.0)
                        cur["path"] = str(path or "")
                        cur["line"] = int(line or 0)
                        cur["query"] = q
                        cur["excerpt"] = _make_excerpt(text, q, limit=260)

        ranked = sorted(
            candidates.values(),
            key=lambda item: (
                0
                if len(item["matched_queries"]) >= 2 and item["sub_rank"] <= 1
                else (1 if len(item["matched_queries"]) >= 2 else 2),
                item["sub_rank"],
                -len(item["matched_queries"]),
                item["bm25"],
            ),
        )
        # 过滤低相关性与同书副本（宁缺毋滥，不强凑 limit_books）
        non_fiction_mode = preferred_read_type in _NON_FICTION_TYPES
        passed: list[dict[str, Any]] = []
        seen_titles: set[str] = set()
        if exclude_norm_title:
            seen_titles.add(exclude_norm_title)
        filtered_out = 0
        for item in ranked:
            ntitle = _norm_title(item["title"])
            if ntitle and ntitle in seen_titles:
                filtered_out += 1
                continue
            n_hits = len(item["matched_queries"])
            sr = item["sub_rank"]
            score = item["bm25"]
            if non_fiction_mode and sr == 3:
                filtered_out += 1
                continue
            if n_hits >= 2:
                ok = (not use_bm25_gate) or score <= MULTI_MATCH_MAX_BM25
            else:
                ok = sr <= 1 and ((not use_bm25_gate) or score <= SINGLE_MATCH_MAX_BM25)
            if not ok:
                filtered_out += 1
                continue
            if ntitle:
                seen_titles.add(ntitle)
            passed.append(item)

        # 优先每个作者最多取 1 本，避免同一套多卷书占满「他书对照」；不足时再补齐
        diverse: list[dict[str, Any]] = []
        overflow: list[dict[str, Any]] = []
        seen_authors: set[str] = set()
        for item in passed:
            auth = item["author"].strip().lower()
            if auth and auth in seen_authors:
                overflow.append(item)
                continue
            if auth:
                seen_authors.add(auth)
            diverse.append(item)
        picked_items = (diverse + overflow)[:limit_books]
        hits = []
        for item in picked_items:
            hits.append(
                {
                    "uid": item["uid"],
                    "title": item["title"],
                    "author": item["author"],
                    "subject": item["subject"],
                    "path": item["path"],
                    "line": item["line"],
                    "query": item["query"],
                    "matched_queries": item["matched_queries"],
                    "excerpt": item["excerpt"],
                }
            )
        return {
            "available": True,
            "reason": "" if hits else "本地书库未命中高于相关性阈值的他书段落",
            "queries": queries,
            "filtered_out": filtered_out,
            "hits": hits,
        }
    except sqlite3.Error as exc:
        return {
            "available": False,
            "reason": f"本地检索索引读取失败：{exc}",
            "queries": queries,
            "hits": [],
        }
    finally:
        if lib_con is not None:
            lib_con.close()
        if idx_con is not None:
            idx_con.close()


def format_recall_context(hits: list[dict[str, Any]]) -> str:
    """将召回的他书段落格式化为喂给模型的只读证据块。"""
    lines = []
    for idx, hit in enumerate(hits, start=1):
        author_part = f"（{hit['author']}）" if hit.get("author") else ""
        sub_part = f" · {hit['subject']}" if hit.get("subject") else ""
        matched = "、".join(hit.get("matched_queries") or ([hit["query"]] if hit.get("query") else []))
        lines.append(
            f"[他书{idx}] 《{hit['title']}》{author_part}{sub_part}｜命中词：{matched}\n原句摘录：{hit['excerpt']}"
        )
    return "\n\n".join(lines)
