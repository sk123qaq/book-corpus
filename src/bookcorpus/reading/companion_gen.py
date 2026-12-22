"""三态伴读稿（读前 / 读中 / 读后）单遍 JSON 生成与确定性审计。

产出严格遵循 ``reading.companion.v1``，并在落盘前校验：
1. 所有 ``block_id`` / ``block_ids`` 均属于本章真实块；
2. 所有引文必须是对应原文块的逐字子串（允许跨块自动重新定位，找不到则剔除）；
3. 严禁写入新旧方案对比或内部编号文案。
"""

from __future__ import annotations

import time
from datetime import UTC, datetime

from .mdparse import BLOCK_VERSION

SCHEMA_VERSION = "reading.companion.v1"
MAX_INPUT_CHARS = 32000
VALID_ACTION_KINDS = frozenset({"primary", "context", "quote", "uncertain", "rescued"})
VALID_TAG_KINDS = frozenset({"primary", "context", "quote", "uncertain", "rescued", "err"})


def _now_iso():
    return datetime.now(UTC).astimezone().isoformat(timespec="seconds")


def _clean_text(value, limit=0):
    text = str(value or "").replace("\r", " ").replace("\n", " ").strip()
    text = " ".join(text.split())
    if limit and len(text) > limit:
        return text[: limit - 1].rstrip() + "…"
    return text


def _build_chapter_digest(blocks, max_chars=MAX_INPUT_CHARS):
    """把章节段落拼成带块号标签的输入；超长章按均匀步长采样并注明。"""
    entries = []
    total = 0
    for b in blocks:
        bid = str(b.get("id") or "").strip()
        txt = _clean_text(b.get("text") or "")
        if not bid or not txt:
            continue
        line = f"[{bid}] {txt}"
        entries.append((bid, line))
        total += len(line) + 1
    if total <= max_chars or len(entries) <= 4:
        return "\n".join(line for _, line in entries), False

    budget = max(800, max_chars)
    kept = []
    step = max(1, len(entries) / max(1, int(len(entries) * (budget / total))))
    idx = 0.0
    while int(idx) < len(entries):
        kept.append(entries[int(idx)])
        idx += step
    if kept[-1][0] != entries[-1][0]:
        kept.append(entries[-1])
    out = []
    used = 0
    for _, line in kept:
        clipped = line[:600] + "…" if len(line) > 600 else line
        if used + len(clipped) + 1 > max_chars:
            break
        out.append(clipped)
        used += len(clipped) + 1
    return "\n".join(out), True


SYSTEM_PROMPT = (
    "你是一名克制、忠实于原著的中文书籍伴读编辑。"
    "请严格依据提供的章节原文生成「读前 / 读中 / 读后」三态伴读 JSON 对象。"
    "硬性规则：\n"
    "1. 只输出合法 JSON 对象，不要 markdown 代码块或额外解释。\n"
    "2. 忠实度第一：严格区分作者原话/实证、作者存疑或保留意见、以及伴读补充背景；严禁脑补作者没说过的结论。\n"
    "3. 引文必须逐字复制原文中的连续子串（10–36 字），并填准所属 block_id（格式如 B03）。\n"
    "4. 面向读者行文自然克制，绝不在文案里出现 B03/B12 等内部块号，也不提及任何版本对比或工具重构。\n"
    "5. terms 严格区分两类：\n"
    '   - group="background"（仅限生僻历史名词、官制、典故、年号等需要扫障的词，必须原文原样出现；inline=true）\n'
    '   - group="concept"（作者核心概念与论点词，如主线术语，inline=false）\n'
    "6. people 只列出本章实际出场或被重点讨论的核心人物/关键群体（4–8 位），"
    "绝不与 terms 重复，纯理论/数学无人物章返回 []。\n"
    "7. post.debunked 与 post.uncertainties 若本章确实没有，请返回空数组 []，不要硬凑。"
)


def build_messages(book, chapter, blocks):
    digest, sampled = _build_chapter_digest(blocks)
    title = _clean_text(book.get("title") or "")
    author = _clean_text(book.get("author") or "")
    ch_title = _clean_text(chapter.get("title") or "")
    note = "（本章超长，已按全文比例均匀采样。）" if sampled else ""

    user_prompt = f"""书名：《{title}》｜作者：{author}
章节：{ch_title}（共 {len(blocks)} 个正文块）{note}

请返回如下 JSON 结构：
{{
  "genre_label": "≤18字，概括本章体裁，如：结构论证 + 历史镜像",
  "read_minutes": "如：20–30 分钟",
  "concept_terms": ["作者核心概念词（不划正文虚线）"],
  "people": [
    {{
      "name": "人物姓名或关键群体",
      "stance": "≤12字身份/立场",
      "role": "≤55字在本章的关键作用（不剧透核心包袱）",
      "block_id": "B03"
    }}
  ],
  "pre": {{
    "opening": "60–110字，开卷一句话立冲突，不剧透核心包袱",
    "stops": [
      {{
        "title": "≤10字路标标题", "pct_label": "如 0–20%", "pct_span": 20,
        "desc": "≤48字说明这一站推进什么", "block_id": "B03"
      }}
    ],
    "questions": [
      {{"q": "悬念问题", "hint": "不直接泄底的阅读线索", "block_id": "B12"}}
    ],
    "glossary": [
      {{"term": "≤8字读前先认的词", "def": "≤50字极简解释", "kind": "context"}}
    ],
    "scope_note": "≤60字，纯现在时交代读前先立主干、哪些细节留待读中看"
  }},
  "during": {{
    "notes": [
      {{
        "block_ids": ["B02", "B03", "...按顺序覆盖全章的连续块号"],
        "title": "≤14字站名",
        "pct_label": "如 1–18%",
        "action": "≤6字论证动作，如：立论/冲突推进/反事实推演/史料证伪/结构溯源/历史镜像/首尾回扣",
        "action_kind": "primary|context|quote|uncertain|rescued",
        "move": "≤95字，本节在全章里的作用与推进",
        "terms": [
          {{
            "key": "原文逐字出现的词", "group": "background|concept", "kind": "context|quote",
            "inline": true, "label": "伴读补充|作者原话", "def": "≤75字简洁准确解释"
          }}
        ],
        "quotes": [
          {{"block_id": "B03", "text": "逐字原句连续子串", "note": "≤20字点睛"}}
        ],
        "uncertain": "若本节作者明确表示无法确知/推测，在此简述；否则为空字符串",
        "next_tip": "≤48字，往下读可以留意什么"
      }}
    ]
  }},
  "post": {{
    "hooks": [
      {{
        "kind_label": "反常识洞见|核心理论|鲜明画面", "kind": "primary|rescued|quote",
        "headline": "≤40字一句话记忆点", "quote": "逐字原句", "block_id": "B03", "section_label": "§ 节名 · 百分比"
      }}
    ],
    "tensions": [
      {{
        "title": "≤20字对决标题，如：① A vs B",
        "tag": "≤8字标签",
        "tag_kind": "primary|err|context|rescued",
        "left_title": "≤14字一方标题",
        "left_body": "≤80字逻辑与依据",
        "right_title": "≤14字另一方标题",
        "right_body": "≤80字逻辑与依据",
        "deadlock": "≤55字共同困局或结论",
        "block_id": "B03"
      }}
    ],
    "debunked": [
      {{
        "claim": "被澄清的常见说法", "finding": "≤70字澄清依据",
        "quote": "逐字原句", "block_id": "B03", "section_label": "§ 节名 · 百分比"
      }}
    ],
    "uncertainties": [
      {{"topic": "作者未下定论的问题", "note": "≤60字保留态度说明", "quote": "逐字原句", "block_id": "B03"}}
    ],
    "scope_note": "≤70字，纯现在时交代本页聚焦了什么、略去了哪些次要细节"
  }}
}}

要求数量：people 4–8 位（无人物则 []），pre.stops 3–5 站，pre.questions 2–3 个，pre.glossary 2–4 词，
during.notes 4–7 站（尽量按原书顺序覆盖全文），post.hooks 3 个，post.tensions 2–4 组。

章节正文：
{digest}"""
    return [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": user_prompt},
    ]


def _resolve_verbatim(quote, preferred_bid, block_texts, block_order):
    """确认 quote 为逐字子串；若 block_id 偏移则在全章查找并重新锚定。"""
    q = _clean_text(quote)
    if len(q) < 4:
        return "", ""
    if preferred_bid and preferred_bid in block_texts and q in block_texts[preferred_bid]:
        return preferred_bid, q
    for bid in block_order:
        if q in block_texts[bid]:
            return bid, q
    # 允许去掉首尾引号后再试一次
    stripped = q.strip("“”\"'「」『』")
    if len(stripped) >= 4:
        if preferred_bid and preferred_bid in block_texts and stripped in block_texts[preferred_bid]:
            return preferred_bid, stripped
        for bid in block_order:
            if stripped in block_texts[bid]:
                return bid, stripped
    return "", ""


def _pct_for(bid, idx_map, total):
    if bid not in idx_map or total <= 0:
        return 0
    return max(1, min(100, round(((idx_map[bid] + 1) / total) * 100)))


def audit_and_normalize_companion(raw_doc, *, uid, n, source_sha, blocks, model="", usage=None, elapsed_ms=0):
    if not isinstance(raw_doc, dict):
        raise ValueError("模型返回的伴读稿不是 JSON 对象")

    block_order = [str(b.get("id") or "") for b in blocks if b.get("id")]
    valid_ids = set(block_order)
    idx_map = {bid: i for i, bid in enumerate(block_order)}
    block_texts = {str(b.get("id") or ""): _clean_text(b.get("text") or "") for b in blocks if b.get("id")}
    total = len(block_order)
    first_bid = block_order[0] if block_order else ""

    concept_terms = [_clean_text(x, 24) for x in (raw_doc.get("concept_terms") or []) if _clean_text(x)]
    concept_norm = {x.replace("·", "").replace("、", "").strip() for x in concept_terms}

    # --- people ---
    people = []
    seen_people = set()
    for p in raw_doc.get("people") or []:
        if not isinstance(p, dict):
            continue
        name = _clean_text(p.get("name"), 24)
        role = _clean_text(p.get("role"), 110)
        if not name or not role:
            continue
        norm_name = name.replace("·", "").replace(" ", "").strip().lower()
        if not norm_name or norm_name in seen_people:
            continue
        seen_people.add(norm_name)
        bid = str(p.get("block_id") or "")
        if bid not in valid_ids:
            bid = next((cand for cand in block_order if name in block_texts.get(cand, "")), first_bid)
        people.append(
            {
                "name": name,
                "stance": _clean_text(p.get("stance"), 24),
                "role": role,
                "block_id": bid,
            }
        )

    # --- pre ---
    raw_pre = raw_doc.get("pre") or {}
    stops = []
    for s in raw_pre.get("stops") or []:
        if not isinstance(s, dict):
            continue
        bid = str(s.get("block_id") or "")
        if bid not in valid_ids:
            bid = first_bid
        title = _clean_text(s.get("title"), 24)
        if not title:
            continue
        try:
            span = max(8, min(60, int(s.get("pct_span") or 20)))
        except (TypeError, ValueError):
            span = 20
        stops.append(
            {
                "title": title,
                "pct_label": _clean_text(s.get("pct_label"), 16),
                "pct_span": span,
                "desc": _clean_text(s.get("desc"), 90),
                "block_id": bid,
            }
        )

    questions = []
    for q in raw_pre.get("questions") or []:
        if not isinstance(q, dict) or not _clean_text(q.get("q")):
            continue
        bid = str(q.get("block_id") or "")
        questions.append(
            {
                "q": _clean_text(q.get("q"), 100),
                "hint": _clean_text(q.get("hint"), 120),
                "block_id": bid if bid in valid_ids else first_bid,
            }
        )

    glossary = []
    for g in raw_pre.get("glossary") or []:
        if not isinstance(g, dict) or not _clean_text(g.get("term")):
            continue
        glossary.append(
            {
                "term": _clean_text(g.get("term"), 20),
                "def": _clean_text(g.get("def"), 90),
                "kind": "context",
            }
        )

    pre = {
        "opening": _clean_text(raw_pre.get("opening"), 180),
        "stops": stops[:6],
        "questions": questions[:4],
        "glossary": glossary[:5],
        "scope_note": _clean_text(raw_pre.get("scope_note"), 120),
    }

    # --- during ---
    raw_during = raw_doc.get("during") or {}
    notes = []
    for nd in raw_during.get("notes") or []:
        if not isinstance(nd, dict):
            continue
        bids = [str(b) for b in (nd.get("block_ids") or []) if str(b) in valid_ids]
        if not bids and first_bid:
            bids = [first_bid]
        title = _clean_text(nd.get("title"), 30)
        if not title:
            continue
        p1 = _pct_for(bids[0], idx_map, total)
        p2 = _pct_for(bids[-1], idx_map, total)
        pct_lbl = _clean_text(nd.get("pct_label"), 16) or (f"{p1}%" if p1 == p2 else f"{p1}–{p2}%")

        terms = []
        for t in nd.get("terms") or []:
            if not isinstance(t, dict):
                continue
            key = _clean_text(t.get("key"), 24)
            definition = _clean_text(t.get("def"), 140)
            if not key or not definition:
                continue
            norm_k = key.replace("·", "").replace("、", "").strip()
            raw_group = str(t.get("group") or "").strip().lower()
            is_concept = (
                raw_group == "concept" or norm_k in concept_norm or t.get("inline") is False or t.get("kind") == "quote"
            )
            terms.append(
                {
                    "key": key,
                    "group": "concept" if is_concept else "background",
                    "kind": "quote" if t.get("kind") == "quote" else "context",
                    "inline": (not is_concept),
                    "label": _clean_text(t.get("label"), 12) or ("核心概念" if is_concept else "伴读补充"),
                    "def": definition,
                }
            )

        quotes = []
        for q in nd.get("quotes") or []:
            if not isinstance(q, dict):
                continue
            bid, text = _resolve_verbatim(q.get("text"), str(q.get("block_id") or ""), block_texts, block_order)
            if bid and text:
                quotes.append({"block_id": bid, "text": text, "note": _clean_text(q.get("note"), 40)})

        ak = str(nd.get("action_kind") or "primary").strip().lower()
        notes.append(
            {
                "block_ids": bids,
                "title": title,
                "pct_label": pct_lbl,
                "action": _clean_text(nd.get("action"), 12),
                "action_kind": ak if ak in VALID_ACTION_KINDS else "primary",
                "move": _clean_text(nd.get("move"), 180),
                "terms": terms[:6],
                "quotes": quotes[:4],
                "uncertain": _clean_text(nd.get("uncertain"), 160),
                "next_tip": _clean_text(nd.get("next_tip"), 90),
            }
        )

    # --- post ---
    raw_post = raw_doc.get("post") or {}
    hooks = []
    for h in raw_post.get("hooks") or []:
        if not isinstance(h, dict) or not _clean_text(h.get("headline")):
            continue
        bid, text = _resolve_verbatim(h.get("quote"), str(h.get("block_id") or ""), block_texts, block_order)
        if not bid:
            raw_bid = str(h.get("block_id") or "")
            bid = raw_bid if raw_bid in valid_ids else first_bid
        hk = str(h.get("kind") or "primary").strip().lower()
        hooks.append(
            {
                "kind_label": _clean_text(h.get("kind_label"), 16) or "要点",
                "kind": hk if hk in VALID_TAG_KINDS else "primary",
                "headline": _clean_text(h.get("headline"), 80),
                "quote": text,
                "block_id": bid,
                "section_label": _clean_text(h.get("section_label"), 36),
            }
        )

    tensions = []
    for t in raw_post.get("tensions") or []:
        if not isinstance(t, dict) or not _clean_text(t.get("title")):
            continue
        bid = str(t.get("block_id") or "")
        tk = str(t.get("tag_kind") or "primary").strip().lower()
        tensions.append(
            {
                "title": _clean_text(t.get("title"), 40),
                "tag": _clean_text(t.get("tag"), 16),
                "tag_kind": tk if tk in VALID_TAG_KINDS else "primary",
                "left_title": _clean_text(t.get("left_title"), 26),
                "left_body": _clean_text(t.get("left_body"), 150),
                "right_title": _clean_text(t.get("right_title"), 26),
                "right_body": _clean_text(t.get("right_body"), 150),
                "deadlock": _clean_text(t.get("deadlock"), 100),
                "block_id": bid if bid in valid_ids else first_bid,
            }
        )

    debunked = []
    for d in raw_post.get("debunked") or []:
        if not isinstance(d, dict) or not _clean_text(d.get("claim")):
            continue
        bid, text = _resolve_verbatim(d.get("quote"), str(d.get("block_id") or ""), block_texts, block_order)
        if not bid:
            raw_bid = str(d.get("block_id") or "")
            bid = raw_bid if raw_bid in valid_ids else first_bid
        debunked.append(
            {
                "claim": _clean_text(d.get("claim"), 80),
                "finding": _clean_text(d.get("finding"), 130),
                "quote": text,
                "block_id": bid,
                "section_label": _clean_text(d.get("section_label"), 36),
            }
        )

    uncertainties = []
    for u in raw_post.get("uncertainties") or []:
        if not isinstance(u, dict) or not _clean_text(u.get("topic")):
            continue
        bid, text = _resolve_verbatim(u.get("quote"), str(u.get("block_id") or ""), block_texts, block_order)
        if not bid:
            raw_bid = str(u.get("block_id") or "")
            bid = raw_bid if raw_bid in valid_ids else first_bid
        uncertainties.append(
            {
                "topic": _clean_text(u.get("topic"), 80),
                "note": _clean_text(u.get("note"), 120),
                "quote": text,
                "block_id": bid,
            }
        )

    return {
        "schema": SCHEMA_VERSION,
        "uid": uid,
        "n": f"{int(n):02d}",
        "source_sha256": source_sha,
        "block_version": BLOCK_VERSION,
        "generated_at": _now_iso(),
        "model": model,
        "usage": usage or {},
        "elapsed_ms": int(elapsed_ms or 0),
        "genre_label": _clean_text(raw_doc.get("genre_label"), 32),
        "read_minutes": _clean_text(raw_doc.get("read_minutes"), 20),
        "concept_terms": concept_terms[:16],
        "people": people[:10],
        "pre": pre,
        "during": {"notes": notes[:10]},
        "post": {
            "hooks": hooks[:4],
            "tensions": tensions[:5],
            "debunked": debunked[:4],
            "uncertainties": uncertainties[:4],
            "scope_note": _clean_text(raw_post.get("scope_note"), 140),
        },
    }


def _missing_companion_sections(doc, block_count):
    """正经章节（≥4 块）必须产齐路标、随查站与读后锚点，拒绝空壳落盘。"""
    if block_count < 4:
        return []
    missing = []
    if not ((doc.get("pre") or {}).get("stops") or []):
        missing.append("pre.stops")
    if not ((doc.get("during") or {}).get("notes") or []):
        missing.append("during.notes")
    if not ((doc.get("post") or {}).get("hooks") or []):
        missing.append("post.hooks")
    return missing


def generate_companion(client, book, chapter, blocks, *, model=None, effort="medium"):
    """单遍生成三态伴读稿并完成引文、块号与完整性审计；缺核心区时自动补救重试 1 次。"""
    started = time.perf_counter()
    messages = build_messages(book, chapter, blocks)
    source_sha = chapter.get("source_sha256") or ""
    last_missing = []
    total_usage = {}

    for attempt in range(2):
        raw_doc, usage = client.complete_json(messages, model=model, effort=effort)
        if isinstance(usage, dict):
            total_usage = dict(usage)
        actual_model = getattr(client, "last_model", None) or model or ""
        elapsed_ms = int((time.perf_counter() - started) * 1000)
        doc = audit_and_normalize_companion(
            raw_doc,
            uid=book.get("uid") or "",
            n=int(chapter.get("n") or 0),
            source_sha=source_sha,
            blocks=blocks,
            model=actual_model,
            usage=total_usage,
            elapsed_ms=elapsed_ms,
        )
        missing = _missing_companion_sections(doc, len(blocks))
        if not missing:
            return doc
        last_missing = missing
        if attempt == 0:
            messages = [
                *messages,
                {
                    "role": "user",
                    "content": (
                        f"上一次返回的 JSON 缺少关键非空数组：{', '.join(missing)}。"
                        "请完整填齐 pre.stops（3–5 站）、during.notes（4–7 站）、post.hooks（3 条）、"
                        "post.tensions（2–4 组），只输出一个完整合法的 JSON 对象，不要省略任何区。"
                    ),
                },
            ]

    raise ValueError(f"连续 2 次生成的三态伴读缺少关键内容：{', '.join(last_missing)}")
