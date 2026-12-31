"""章节结构模型生成：分块、重试、缓存、合并与最终校验。

这个模块只产生 chapter_model 与调用元数据，不写文件。供全章知识地图与核心术语
按需生成使用。生成失败必须整体失败：不合成兜底模型，也不返回半截结果。
"""

import hashlib
import json
import time
from pathlib import Path

from ..llm.lang import ZH_HANS_JSON_RULE
from . import events
from .map_schema import PROMPT_VERSION, ChapterModelError, validate_chapter_model
from .mdparse import BLOCK_VERSION
from .model import DEFAULT_EFFORT, DEFAULT_MODEL, MAX_TOKENS, ModelProviderError, ModelTruncatedError
from .textnorm import normalize_verbatim

SYSTEM_PROMPT = "\n".join(
    [
        "你是书库的结构编辑。请把给定的一章正文拆成可核查的命题单元，只输出一个 JSON 对象。",
        "",
        "硬约束：",
        '1. quotes 是数组，每项写成 {"block":"B01","text":"逐字原文"}；'
        "block 必须是本次 user 消息给出的 block id，原样使用，不要加 id_prefix；"
        "text 必须是该 block.text 的逐字子串，不能跨块拼接，不能改写。",
        "2. 每个正文块必须被某个 unit 的 source_blocks 覆盖，或者进入 non_semantic。"
        "non_semantic 必须写 reason，不能和 unit 的 source_blocks 重叠。",
        "3. sections[].unit_ids 必须不重不漏地覆盖全部 unit；unit.section 可以省略，写出时必须等于所属 section id。",
        "4. unit.kind 只能是 definition/claim/conclusion/condition/risk/example/evidence/context/transition。",
        "5. unit.importance 只能是 core/support/detail。definition、判断、条件、风险、例外、结论、数字、"
        "图题、被引证据标 hard_info=true。hard_info 必须是布尔值；hard_info=true 时必须给 hard_info_note，"
        "写一条短而不可替代的原文事实（数字、名字、定义、结论），且该文本必须能在该 unit 的 quotes 里找到。"
        "summary 必须包含 hard_info_note 的原文短语；不要把整段叙述塞进 hard_info。",
        "6. 每个 unit 必须有 relations 数组，可为空；relations 只能是 supports/contrasts/causes/exemplifies/qualifies，"
        "to 必须指向本块另一个 unit。duplicate_of 指向本块另一个 unit，"
        "且该 unit 自己不能再是 duplicate；duplicate 不能是 core。",
        "7. 不要输出 tiers。档位由后续确定性计划器生成。",
        "8. 顶层必须有 schema、uid、n、source_sha256、prompt_version、units、sections、terms、figures、"
        "non_semantic、folds。schema 写 1，prompt_version 固定写 chapter-model-v1。"
        "字段可以多，不能少。sections 用 unit_ids，不用 units。"
        "顶层 uid 必须原样等于 chapter.uid，不得加 C01-、C04- 或任何分块前缀；"
        "分块前缀只用于 section、unit、figure 的局部 id。",
        "9. term 字段为 term、definition、source_block、quote；quote 必须是 source_block 的逐字子串。"
        "figure 字段为 id、family、question、units、origin、caption、reading_note、data、fallback；"
        "family 只能是 argument/matrix/tree/flow/timeline/network/quantity，"
        "origin 只能是 source/derived/external，data 是对象，phase 1 只需给出候选结构。",
        "10. 本块内的 section/unit/figure id 用局部编号即可，例如 S01、U01、F01；"
        "user 消息给了 id_prefix 时，这些局部 id 加这个前缀。block id 是最终 ID，"
        "不加 id_prefix，quotes、source_blocks、terms、non_semantic、folds 里的 block 引用一律原样写。"
        "合并器会改成全局编号。"
        "关系、duplicate_of、section.unit_ids、figure.units 都要使用同一套局部编号。",
        "11. 叙事章节按场景与转折分节，不按 H2 分节；原文没有 H2 时不要为了分节造标题。"
        "一个 unit 可以跨连续段落，只要它们属于同一场景节拍；保留 setup→turn→consequence 的因果/转折链。"
        "section.title 命名节拍（例如“跪下”“挨打”），不要照抄原文 heading。",
        "12. 表格是一个 block，但必须拆成多个 unit：表头（这张表在比较什么）、每个有意义的行/列组、"
        "结论行、读法。source_blocks 写表格 block id；quotes 必须是某个单元格文本的逐字子串，整行文本也可以。"
        "表头或结论行承载表格主张时 hard_info=true；普通数据行必须 importance=core，"
        "skim 用 condensed 保留，只有纯装饰或重复行才可 detail。合并或空白单元格归到最近的非空行/列；"
        "只有逐字表格子串才能写进 hard_info_note，"
        "否则把归属写进 summary。不要丢行，也不要把整张表压成一个 unit。",
        "13. 装饰图（封面、花纹、无图注且无相邻标题）放进 non_semantic，reason 写 decorative，"
        "不建 unit，不算硬信息。有语义的图/图表（有图注、相邻标题或承载论证）建 unit，"
        "source_blocks 同时包含图片块和图注块；quotes 用图注文本，图注为空时用 alt 文本；"
        "figure 的 origin=source、units=[unit_id]，并写 caption。"
        "语义图承载这一节的结构主张时，对应 unit 的 importance 设为 core；只作辅助证据时用 support。"
        "装饰图不得进入 unit 或 figure；不得声称图或图注里没有的数字。",
        "14. 宁可少而连贯，不要一句一个 unit；不要编造 section 标题、引文、数字或合并单元格归属。"
        "hard_info 必须是布尔值；hard_info_note 只放逐字原文短语。",
        f"15. {ZH_HANS_JSON_RULE}（quotes[].text、terms[].quote、hard_info_note 仍必须与输入原文逐字一致。）",
        "",
        "输出只包含 JSON，不要 markdown 围栏，不要解释。",
    ]
)

MAX_JSON_RETRIES = 1
PLAN_VERSION = 2
DEPTH_CHUNK_TOKENS = 96000
MAX_CHUNK_SPLIT_DEPTH = 2


class DepthModelError(RuntimeError):
    """结构模型生成失败。"""

    kind = "depth_model"

    def __init__(self, message, *, kind=None, payload=None, stats=None, remediation=None):
        super().__init__(message)
        if kind:
            self.kind = kind
        self.payload = payload
        self.stats = stats
        self.remediation = remediation


def _block_view(block):
    view = {"id": block.get("id"), "kind": block.get("kind"), "text": block.get("text") or ""}
    for key in ("level", "items", "rows", "head", "rel", "marker"):
        if key in block:
            view[key] = block[key]
    return view


def _book_view(book):
    if not isinstance(book, dict):
        return {}
    return {key: book.get(key) for key in ("uid", "title", "author", "subjects", "publisher", "year") if key in book}


def _chapter_view(chapter):
    if not isinstance(chapter, dict):
        return {}
    return {
        key: chapter.get(key) for key in ("uid", "n", "title", "source_sha256", "stem", "ordinal") if key in chapter
    }


def _messages(book, chapter, chunk, index, total, *, prev_title=None, next_title=None, id_prefix=""):
    payload = {
        "book": _book_view(book),
        "chapter": _chapter_view(chapter),
        "chunk": {
            "index": index + 1,
            "total": total,
            "prev_section_title": prev_title,
            "next_section_title": next_title,
            "id_prefix": id_prefix,
        },
        "blocks": [_block_view(block) for block in chunk],
        "reminder": "blocks[].id 是最终块 ID，所有 block 引用原样使用，不要加 id_prefix；"
        "id_prefix 只用于 section/unit/figure 的局部 id；每个块都要被 unit 覆盖或进 non_semantic；不要输出 tiers。",
    }
    return [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": json.dumps(payload, ensure_ascii=False)},
    ]


def _merge_usage(target, usage):
    if not isinstance(usage, dict):
        return
    for key, value in usage.items():
        if isinstance(value, bool):
            target.setdefault(key, value)
        elif isinstance(value, (int, float)):
            target[key] = target.get(key, 0) + value
        else:
            target.setdefault(key, value)


def _split_at_limit(blocks, limit, max_blocks=None):
    chunks = []
    current = []
    current_chars = 0
    if max_blocks is not None and max_blocks <= 0:
        max_blocks = None
    for block in blocks:
        size = len(block.get("text") or "")
        if current and (current_chars + size > limit or (max_blocks and len(current) >= max_blocks)):
            chunks.append(current)
            current = []
            current_chars = 0
        current.append(block)
        current_chars += size
    if current:
        chunks.append(current)
    return chunks


def _h2_groups(blocks):
    groups = []
    current = []
    for block in blocks:
        is_h2 = block.get("kind") == "heading" and block.get("level") == 2
        if is_h2 and current:
            groups.append(current)
            current = []
        current.append(block)
    if current:
        groups.append(current)
    return groups


def _chunk_plans(blocks, limit, max_blocks=None):
    """小章一次调用；超过 limit 或块数上限才按 H2 与字符上限切块。"""
    if max_blocks is not None and max_blocks <= 0:
        max_blocks = None
    total_chars = sum(len(block.get("text") or "") for block in blocks)
    if not blocks:
        plans = [{"blocks": [], "start": 0, "end": 0}]
    elif total_chars <= limit and (max_blocks is None or len(blocks) <= max_blocks):
        plans = [{"blocks": list(blocks), "start": 0, "end": len(blocks)}]
    else:
        plans = []
        start = 0
        for group in _h2_groups(blocks):
            for piece in _split_at_limit(group, limit, max_blocks):
                plans.append({"blocks": piece, "start": start, "end": start + len(piece)})
                start += len(piece)
    total = len(plans)
    for index, plan in enumerate(plans):
        plan["index"] = index
        plan["total"] = total
        plan["chunk_id"] = f"{plan['start']:04d}-{plan['end']:04d}"
        plan["prev_title"] = _neighbor_h2(blocks, plan["start"], -1)
        plan["next_title"] = _neighbor_h2(blocks, plan["end"] - 1, 1)
        plan["id_prefix"] = f"C{plan['chunk_id']}-" if total > 1 else ""
    return plans


def _neighbor_h2(blocks, index, step):
    current = index
    while 0 <= current < len(blocks):
        block = blocks[current]
        if block.get("kind") == "heading" and block.get("level") == 2:
            if current != index:
                return block.get("text") or ""
            if step < 0:
                current -= 1
                continue
        current += step
    return None


def plan_chunks(blocks, chunk_chars=18000, max_blocks=100):
    """预检与生成共用的分块规划；max_blocks=None 保持旧行为。"""
    return _chunk_plans(blocks, chunk_chars, max_blocks)


def _chunks(blocks, limit):
    """兼容旧调用：只返回每块的正文块列表。"""
    return [plan["blocks"] for plan in _chunk_plans(blocks, limit)]


def _normalize_block_entries(payload):
    """Accept ``blocks`` list entries from older model outputs.

    The prompt asks for one ``block`` per non_semantic/fold entry, but some
    providers group consecutive block ids under ``blocks``.  Expanding those
    entries preserves the model's own classification without inventing data.
    """
    data = dict(payload)
    for key in ("non_semantic", "folds"):
        entries = data.get(key)
        if not isinstance(entries, list):
            continue
        normalized = []
        for entry in entries:
            if not isinstance(entry, dict):
                normalized.append(entry)
                continue
            block = entry.get("block")
            blocks = entry.get("blocks")
            if isinstance(block, str):
                normalized.append(entry)
                continue
            ids = block if isinstance(block, list) else blocks
            if not isinstance(ids, list) or not all(isinstance(item, str) for item in ids):
                normalized.append(entry)
                continue
            for item in ids:
                copy = {k: v for k, v in entry.items() if k not in ("block", "blocks")}
                copy["block"] = item
                normalized.append(copy)
        data[key] = normalized
    return data


def _strip_chunk_prefix(value, id_prefix):
    if not id_prefix or not isinstance(value, str):
        return value
    if value.startswith(id_prefix):
        return value[len(id_prefix) :]
    return value


def _short_line_ratio(chunk):
    """段落块里 ≤40 字的比例；戏剧台词、诗歌、OCR 碎行会非常高。"""
    texts = [
        str(block.get("text") or "").strip()
        for block in chunk
        if isinstance(block, dict) and (block.get("kind") or "paragraph") == "paragraph"
    ]
    texts = [text for text in texts if text]
    if len(texts) < 20:
        return 0.0
    return sum(1 for text in texts if len(text) <= 40) / len(texts)


def _cover_structural_blocks(data, chunk):
    """Put structural leftovers into non_semantic instead of failing coverage."""
    if not chunk:
        return
    short_line_heavy = _short_line_ratio(chunk) >= 0.6
    referenced = set()
    for unit in data.get("units") or []:
        if isinstance(unit, dict):
            referenced.update(unit.get("source_blocks") or [])
    for term in data.get("terms") or []:
        if isinstance(term, dict) and isinstance(term.get("source_block"), str):
            referenced.add(term["source_block"])
    for key in ("non_semantic", "folds"):
        for entry in data.get(key) or []:
            if isinstance(entry, dict) and isinstance(entry.get("block"), str):
                referenced.add(entry["block"])
    entries = data.setdefault("non_semantic", [])
    if not isinstance(entries, list):
        return
    for block in chunk:
        if not isinstance(block, dict):
            continue
        block_id = block.get("id")
        if not isinstance(block_id, str) or block_id in referenced:
            continue
        kind = block.get("kind")
        text = (block.get("text") or "").strip()
        if kind == "heading":
            reason = "heading"
        elif kind == "image":
            reason = "decorative" if not text else "image"
        elif text.startswith("图") and len(text) <= 40:
            reason = "caption"
        elif len(text) <= 40 and short_line_heavy and kind == "paragraph":
            # 戏剧/诗歌/对话体：短段是正文台词，不能一刀切成 heading/transition 丢掉。
            reason = "dialogue"
        elif len(text) <= 40 and not text.endswith(("。", "！", "？", "；")):
            reason = "heading"
        elif len(text) <= 40:
            reason = "transition"
        else:
            continue
        entries.append({"block": block_id, "reason": reason})
        referenced.add(block_id)


def _normalize_chunk_refs(payload, id_prefix="", chunk=None):
    """Normalize provider-specific chunk references before schema validation.

    Multi-chunk prompts give the model an ``id_prefix`` for local section/unit
    ids.  Some providers also put that prefix on block ids even though block ids
    are already chapter-global.  Strip it from every block reference, then make
    ``unit.section`` agree with the section that lists the unit.
    """
    data = _normalize_block_entries(payload)
    if id_prefix:
        for unit in data.get("units") or []:
            if not isinstance(unit, dict):
                continue
            if isinstance(unit.get("source_blocks"), list):
                unit["source_blocks"] = [_strip_chunk_prefix(item, id_prefix) for item in unit["source_blocks"]]
            for quote in unit.get("quotes") or []:
                if isinstance(quote, dict):
                    quote["block"] = _strip_chunk_prefix(quote.get("block"), id_prefix)
        for term in data.get("terms") or []:
            if not isinstance(term, dict):
                continue
            for key in ("source_block", "block_id"):
                if key in term:
                    term[key] = _strip_chunk_prefix(term[key], id_prefix)
        for key in ("non_semantic", "folds"):
            for entry in data.get(key) or []:
                if isinstance(entry, dict):
                    entry["block"] = _strip_chunk_prefix(entry.get("block"), id_prefix)

    block_map = {block.get("id"): block for block in (chunk or []) if isinstance(block, dict)}
    norm_texts = {bid: normalize_verbatim(blk.get("text") or "") for bid, blk in block_map.items()}
    for unit in data.get("units") or []:
        if not isinstance(unit, dict):
            continue
        source_blocks = unit.get("source_blocks") or []
        if not isinstance(source_blocks, list):
            continue
        raw_quotes = unit.get("quotes") or []
        if not isinstance(raw_quotes, list):
            continue
        kept_quotes = []
        for quote in raw_quotes:
            if not isinstance(quote, dict):
                continue
            block_id = quote.get("block")
            text = quote.get("text")
            if not isinstance(block_id, str) or not isinstance(text, str) or not text.strip():
                events.current().emit("quote_dropped", unit=unit.get("id"), block=str(block_id or ""), reason="empty")
                continue
            norm_q = normalize_verbatim(text)
            if block_id in source_blocks and block_id in norm_texts and norm_q in norm_texts[block_id]:
                kept_quotes.append(quote)
                continue
            candidates = [
                candidate for candidate in source_blocks if candidate in norm_texts and norm_q in norm_texts[candidate]
            ]
            if candidates:
                quote["block"] = candidates[0]
                kept_quotes.append(quote)
                continue
            events.current().emit(
                "quote_dropped",
                unit=unit.get("id"),
                block=block_id,
                text=text[:60],
                reason="not_verbatim",
            )
        if len(kept_quotes) != len(raw_quotes):
            unit["quotes"] = kept_quotes
            if unit.get("hard_info") is True and not kept_quotes:
                unit["hard_info"] = False
                unit.pop("hard_info_note", None)
            elif unit.get("hard_info_note"):
                norm_note = normalize_verbatim(unit.get("hard_info_note") or "")
                if not any(norm_note in normalize_verbatim(q.get("text") or "") for q in kept_quotes):
                    unit.pop("hard_info_note", None)

    if isinstance(data.get("terms"), list):
        kept_terms = []
        for term in data.get("terms") or []:
            if not isinstance(term, dict):
                continue
            t_bid = term.get("source_block", term.get("block_id"))
            t_quote = term.get("quote")
            if not isinstance(t_bid, str) or not isinstance(t_quote, str) or not t_quote.strip():
                events.current().emit("term_dropped", term=str(term.get("term") or ""), reason="empty")
                continue
            norm_tq = normalize_verbatim(t_quote)
            if t_bid in norm_texts and norm_tq in norm_texts[t_bid]:
                kept_terms.append(term)
                continue
            match_bid = next((bid for bid, btxt in norm_texts.items() if norm_tq in btxt), None)
            if match_bid:
                term["source_block"] = match_bid
                term.pop("block_id", None)
                kept_terms.append(term)
                continue
            events.current().emit(
                "term_dropped",
                term=str(term.get("term") or ""),
                block=t_bid,
                text=t_quote[:60],
                reason="not_verbatim",
            )
        data["terms"] = kept_terms

    for unit in data.get("units") or []:
        if not isinstance(unit, dict) or unit.get("hard_info") is not True:
            continue
        note = unit.get("hard_info_note")
        summary = unit.get("summary")
        if not isinstance(note, str) or not note.strip() or not isinstance(summary, str):
            continue
        if normalize_verbatim(note) not in normalize_verbatim(summary):
            unit["summary"] = f"{summary}；{note}"

    _cover_structural_blocks(data, chunk)

    owners = {}
    for section in data.get("sections") or []:
        if not isinstance(section, dict):
            continue
        section_id = section.get("id")
        for unit_id in section.get("unit_ids", section.get("units")) or []:
            owners.setdefault(unit_id, []).append(section_id)
    for unit in data.get("units") or []:
        if not isinstance(unit, dict):
            continue
        matches = owners.get(unit.get("id"), [])
        if len(matches) == 1 and unit.get("section") != matches[0]:
            unit["section"] = matches[0]
    return data


def _brief(value):
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False, default=str)
    return text[:200]


def _chunk_payload(payload, chunk, chapter, *, id_prefix=""):
    raw = payload
    data = _normalize_chunk_refs(payload, id_prefix=id_prefix, chunk=chunk)
    chapter_view = chapter if isinstance(chapter, dict) else {}
    expected = (
        ("schema", 1, True),
        ("uid", chapter_view.get("uid"), False),
        ("n", chapter_view.get("n"), False),
        ("source_sha256", chapter_view.get("source_sha256"), False),
        ("prompt_version", PROMPT_VERSION, True),
    )
    corrected = {}
    for field, value, always in expected:
        if not always and (value is None or value == ""):
            continue
        if field not in data or data.get(field) != value:
            corrected[field] = _brief(data.get(field))
            data[field] = value
    if corrected:
        events.current().emit("envelope_corrected", fields=corrected)
    data.setdefault("folds", [])
    expected_uid = chapter_view.get("uid")
    expected_n = chapter_view.get("n")
    expected_sha = chapter_view.get("source_sha256")
    try:
        return validate_chapter_model(
            data,
            chunk,
            uid=expected_uid if expected_uid is not None else data.get("uid"),
            n=expected_n if expected_n is not None else data.get("n"),
            source_sha256=expected_sha if expected_sha is not None else data.get("source_sha256"),
        )
    except ChapterModelError as exc:
        if getattr(exc, "payload", None) is None:
            exc.payload = raw
        raise


def _complete_json(client, messages, model, effort, *, chunk=None, chapter=None, id_prefix="", max_tokens=None):
    json_attempts = 0
    provider_retried = False
    while True:
        try:
            result = client.complete_json(messages, model=model, effort=effort, max_tokens=max_tokens)
            payload, usage = result
            if not isinstance(payload, dict):
                raise json.JSONDecodeError("顶层不是对象", "", 0)
            if chunk is not None:
                payload = _chunk_payload(payload, chunk, chapter, id_prefix=id_prefix)
            return payload, usage
        except json.JSONDecodeError as exc:
            json_attempts += 1
            if json_attempts > MAX_JSON_RETRIES:
                raise DepthModelError(
                    f"连续 {MAX_JSON_RETRIES + 1} 次没有得到合法 JSON：{exc}",
                    kind="json",
                ) from exc
            events.current().emit(
                "json_retry",
                attempt=json_attempts,
                error_kind="json",
                error=str(exc)[:500],
            )
            messages = [
                *messages,
                {
                    "role": "user",
                    "content": f"上一次输出不是合法 JSON 对象：{exc}。请只输出完整 JSON，不要围栏或解释。",
                },
            ]
        except ChapterModelError as exc:
            json_attempts += 1
            if json_attempts > MAX_JSON_RETRIES:
                events.current().emit(
                    "schema_failed",
                    blocks=[block.get("id") for block in chunk or [] if isinstance(block, dict)],
                    error=str(exc)[:500],
                )
                raise DepthModelError(
                    f"连续 {MAX_JSON_RETRIES + 1} 次未通过校验：{exc}",
                    kind="schema",
                    payload=getattr(exc, "payload", None),
                ) from exc
            events.current().emit(
                "json_retry",
                attempt=json_attempts,
                error_kind="schema",
                error=str(exc)[:500],
            )
            messages = [
                *messages,
                {"role": "user", "content": f"上一次输出未通过结构校验：{exc}。请修正后只输出完整 JSON。"},
            ]
        except ModelTruncatedError:
            # 截断不是提供方故障：交给分块层二分，不在这里重试。
            raise
        except ModelProviderError as exc:
            if exc.retries_exhausted:
                raise
            if provider_retried:
                raise DepthModelError(f"模型提供方连续失败：{exc}", kind="provider") from exc
            provider_retried = True
            events.current().emit(
                "provider_retry",
                error_kind=exc.kind,
                error=str(exc)[:500],
            )
            messages = [*messages, {"role": "user", "content": "上一次调用失败，请重试并只输出 JSON 对象。"}]


def _local_section_map(payload):
    mapping = {}
    for index, section in enumerate(payload.get("sections") or []):
        if not isinstance(section, dict):
            raise DepthModelError("sections 里有非对象")
        local_id = section.get("id") or f"S{index + 1:02d}"
        if local_id in mapping:
            raise DepthModelError(f"本块 section id 重复：{local_id}")
        mapping[local_id] = section
    return mapping


def _required_local_unit_map(payload, section_map):
    units = payload.get("units") or []
    local_ids = []
    membership = {}
    for section_id, section in section_map.items():
        for unit_id in section.get("unit_ids", section.get("units")) or []:
            membership.setdefault(unit_id, section_id)
    for unit in units:
        if not isinstance(unit, dict):
            raise DepthModelError("units 里有非对象")
        local_id = unit.get("id")
        if not local_id:
            raise DepthModelError("单元缺少局部 id")
        local_ids.append(local_id)
    if len(set(local_ids)) != len(local_ids):
        raise DepthModelError("本块 unit id 重复")
    for unit in units:
        section = unit.get("section") or membership.get(unit["id"])
        if section is None:
            if len(section_map) == 1:
                section = next(iter(section_map))
            else:
                raise DepthModelError(f"单元 {unit['id']} 没有 section，且本块有多个 section")
        if section not in section_map:
            raise DepthModelError(f"单元 {unit['id']} 的 section 不在本块：{section}")
        unit["_section"] = section
    if units and not section_map:
        raise DepthModelError("本块有单元但没有 section")
    return {unit["id"]: unit for unit in units}, membership


def _unit_section(unit, section_map):
    section = unit.get("_section")
    if section is None:
        section = next(iter(section_map))
    return section


def _merge_chunks(payloads):
    units = []
    sections = []
    terms = []
    figures = []
    non_semantic = []
    folds = []
    section_counter = 0
    figure_counter = 0
    for payload in payloads:
        section_map = _local_section_map(payload)
        units_raw = payload.get("units") or []
        _, membership = _required_local_unit_map(payload, section_map)
        unit_global = {}
        unit_counters = {}
        section_global = {}
        for local_id in section_map:
            section_counter += 1
            section_global[local_id] = f"S{section_counter:02d}"
            unit_counters[local_id] = 0
        for unit in units_raw:
            section = _unit_section(unit, section_map)
            section_id = section_global[section]
            unit_counters[section] += 1
            unit_global[unit["id"]] = f"{section_id}-U{unit_counters[section]:02d}"
        for local_id, section in section_map.items():
            section_id = section_global[local_id]
            listed = section.get("unit_ids", section.get("units"))
            if listed is None:
                listed = [
                    unit["id"]
                    for unit in units_raw
                    if _unit_section(unit, section_map) == local_id or membership.get(unit["id"]) == local_id
                ]
            mapped = []
            for local_unit_id in listed:
                if local_unit_id not in unit_global:
                    raise DepthModelError(f"section {local_id} 引用了本块不存在的单元：{local_unit_id}")
                mapped.append(unit_global[local_unit_id])
            for unit in units_raw:
                if _unit_section(unit, section_map) == local_id and unit_global[unit["id"]] not in mapped:
                    mapped.append(unit_global[unit["id"]])
            item = dict(section)
            item["id"] = section_id
            item["unit_ids"] = mapped
            item.pop("units", None)
            sections.append(item)
        for unit in units_raw:
            item = dict(unit)
            item["id"] = unit_global[unit["id"]]
            item["section"] = section_global[_unit_section(unit, section_map)]
            item.pop("_section", None)
            relations = []
            for relation in item.get("relations") or []:
                relation = dict(relation)
                target = relation.get("target", relation.get("to"))
                if target not in unit_global:
                    raise DepthModelError(f"单元 {unit['id']} 的关系指向本块不存在的单元：{target}")
                relation.pop("target", None)
                relation["to"] = unit_global[target]
                relations.append(relation)
            item["relations"] = relations
            duplicate_of = item.get("duplicate_of")
            if duplicate_of is not None:
                if duplicate_of not in unit_global:
                    raise DepthModelError(f"单元 {unit['id']} 的 duplicate_of 指向本块不存在的单元：{duplicate_of}")
                item["duplicate_of"] = unit_global[duplicate_of]
            units.append(item)
        for figure in payload.get("figures") or []:
            figure_counter += 1
            item = dict(figure)
            item["id"] = f"F{figure_counter:02d}"
            mapped = []
            for local_unit_id in item.get("units") or []:
                if local_unit_id not in unit_global:
                    raise DepthModelError(f"figure 指向本块不存在的单元：{local_unit_id}")
                mapped.append(unit_global[local_unit_id])
            item["units"] = mapped
            figures.append(item)
        terms.extend(payload.get("terms") or [])
        non_semantic.extend(payload.get("non_semantic") or [])
        folds.extend(payload.get("folds") or [])
    return {
        "schema": 1,
        "prompt_version": PROMPT_VERSION,
        "units": units,
        "sections": sections,
        "terms": terms,
        "figures": figures,
        "non_semantic": non_semantic,
        "folds": folds,
    }


def _prompt_sha256():
    return hashlib.sha256(f"{PROMPT_VERSION}\n{SYSTEM_PROMPT}".encode()).hexdigest()


def cache_key(source_sha256, prompt_sha256, model, effort, chunk_chars=18000, max_tokens=None, max_blocks=None):
    """缓存键要带上所有影响输出的参数；少一个就会把别的调法当成命中。"""
    limit = MAX_TOKENS if max_tokens is None else max_tokens
    if max_blocks is not None and max_blocks <= 0:
        max_blocks = None
    block_limit = "all" if max_blocks is None else max_blocks
    parts = (
        f"{source_sha256}{prompt_sha256}{model}{effort}{chunk_chars}{limit}{block_limit}"
        f"{PROMPT_VERSION}{PLAN_VERSION}block{BLOCK_VERSION}"
    )
    return hashlib.sha256(parts.encode()).hexdigest()


def plan_hint_path(cache_dir):
    return Path(cache_dir) / "plan.json"


def _read_plan_hint(cache_dir, *, source_sha256, model, effort):
    """读上次成功的计划参数；源、模型、思考档或提示版本变了就不认。"""
    if cache_dir is None or not source_sha256:
        return None
    path = plan_hint_path(cache_dir)
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if not isinstance(data, dict):
        return None
    if data.get("source_sha256") != source_sha256:
        return None
    if str(data.get("prompt_version")) != str(PROMPT_VERSION):
        return None
    if data.get("model") != model or data.get("effort") != effort:
        return None
    chunk_chars = data.get("chunk_chars")
    if not isinstance(chunk_chars, int) or chunk_chars <= 0:
        return None
    return data


def _write_plan_hint(cache_dir, *, source_sha256, model, effort, chunk_chars, max_blocks, max_tokens):
    if cache_dir is None or not source_sha256:
        return
    path = plan_hint_path(cache_dir)
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "schema": 1,
        "source_sha256": source_sha256,
        "prompt_version": PROMPT_VERSION,
        "model": model,
        "effort": effort,
        "chunk_chars": chunk_chars,
        "max_blocks": max_blocks,
        "max_tokens": max_tokens,
        "updated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    }
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False, sort_keys=True), encoding="utf-8")
    tmp.replace(path)


def plan_signature(plan):
    """单块缓存还要认自己属于哪一段：切分改了而键没变，也不能把旧块拼进去。"""
    payload = {
        "chunk_id": plan.get("chunk_id"),
        "prev_title": plan.get("prev_title"),
        "next_title": plan.get("next_title"),
        "blocks": [block.get("id") for block in plan.get("blocks") or [] if isinstance(block, dict)],
    }
    text = json.dumps(payload, ensure_ascii=False, sort_keys=True)
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def chunk_cache_path(cache_dir, key, index, chunk_id=None):
    suffix = chunk_id if chunk_id is not None else f"{index:02d}"
    return Path(cache_dir) / "chunks" / f"{key}-{suffix}.json"


def _read_chunk_cache(path, key, index, signature="", chunk_id=None):
    """单块缓存：块一过校验就落盘，中断时已完成的块不再重花调用。"""
    if path is None or not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if data.get("prompt_version") != PROMPT_VERSION:
        return None
    expected = chunk_id if chunk_id is not None else f"{index:02d}"
    stored = data.get("chunk_id")
    if stored is None:
        stored_index = data.get("index")
        stored = f"{stored_index:02d}" if isinstance(stored_index, int) else None
    if stored != expected or data.get("cache_key") != key:
        return None
    if signature and data.get("signature") != signature:
        return None
    parts = data.get("parts")
    if parts is not None:
        if not isinstance(parts, list) or not all(isinstance(item, dict) for item in parts):
            return None
        return {"parts": parts, "usage": data.get("usage") or {}}
    if not isinstance(data.get("payload"), dict):
        return None
    return data


def _write_chunk_cache(path, key, index, payload, usage, signature="", *, chunk_id=None, parts=None):
    record = {
        "schema": 1,
        "prompt_version": PROMPT_VERSION,
        "cache_key": key,
        "chunk_id": chunk_id if chunk_id is not None else f"{index:02d}",
        "index": index,
        "signature": signature,
        "usage": usage,
    }
    if parts is not None:
        record["parts"] = parts
    else:
        record["payload"] = payload
    _write_cache(path, record)


def _read_cache(path, source_sha256, prompt_sha256, model, effort):
    if path is None or not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if data.get("prompt_version") != PROMPT_VERSION:
        return None
    if data.get("source_sha256") != source_sha256:
        return None
    if data.get("prompt_sha256") != prompt_sha256:
        return None
    if data.get("model") != model or data.get("effort") != effort:
        return None
    cached = data.get("chapter_model")
    if not isinstance(cached, dict):
        return None
    return cached, data.get("meta") or {}


def _write_cache(path, payload):
    if path is None:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False, sort_keys=True), encoding="utf-8")
    tmp.replace(path)


def _chunk_id(plan):
    return plan.get("chunk_id") or f"{plan['index']:02d}"


def _split_plan(plan):
    """把一个分块按块数二分；子块保留父块的 index/total/id_prefix。"""
    blocks = plan.get("blocks") or []
    if len(blocks) <= 1:
        return []
    mid = len(blocks) // 2
    parent_id = _chunk_id(plan)
    start = plan.get("start", 0)
    pieces = []
    for part in (blocks[:mid], blocks[mid:]):
        if not part:
            continue
        end = start + len(part)
        piece = dict(plan)
        piece["blocks"] = part
        piece["start"] = start
        piece["end"] = end
        piece["chunk_id"] = f"{parent_id}-{start:04d}-{end:04d}"
        pieces.append(piece)
        start = end
    return pieces


def _generate_plan(
    client,
    book,
    chapter,
    plan,
    *,
    model,
    effort,
    max_tokens,
    cache_dir,
    key,
    refresh=False,
    depth=0,
):
    """生成一个分块；截断时只二分这一块，其他块缓存不受影响。"""
    index = plan["index"]
    chunk_id = _chunk_id(plan)
    chunk_path = chunk_cache_path(cache_dir, key, index, chunk_id) if (cache_dir is not None and key) else None
    signature = plan_signature(plan)
    cached_chunk = None if refresh else _read_chunk_cache(chunk_path, key, index, signature, chunk_id)
    if cached_chunk is not None:
        parts = cached_chunk.get("parts")
        if parts is None:
            parts = [cached_chunk["payload"]]
        events.current().emit("chunk_cache_hit", chunk=index, total=plan.get("total"), chunk_id=chunk_id)
        return parts, cached_chunk.get("usage") or {}, {"cache_hit": True, "actual_model": None}
    started = time.monotonic()
    messages = _messages(
        book,
        chapter,
        plan["blocks"],
        plan["index"],
        plan["total"],
        prev_title=plan["prev_title"],
        next_title=plan["next_title"],
        id_prefix=plan["id_prefix"],
    )
    try:
        payload, chunk_usage = _complete_json(
            client,
            messages,
            model,
            effort,
            chunk=plan["blocks"],
            chapter=chapter,
            id_prefix=plan["id_prefix"],
            max_tokens=max_tokens,
        )
    except ModelTruncatedError as exc:
        if depth >= MAX_CHUNK_SPLIT_DEPTH or len(plan.get("blocks") or []) <= 1:
            exc.stats = {
                "chunk": index,
                "chunk_id": chunk_id,
                "blocks": [block.get("id") for block in plan.get("blocks") or []],
                "range": [plan.get("start"), plan.get("end")],
                "split_depth": depth,
                "max_tokens": max_tokens,
            }
            events.current().emit(
                "truncated",
                chunk=index,
                chunk_id=chunk_id,
                split_depth=depth,
                max_tokens=max_tokens,
            )
            raise
        events.current().emit(
            "chunk_retry",
            chunk=index,
            chunk_id=chunk_id,
            attempt=depth + 1,
            error_kind="truncated",
            error=str(exc)[:500],
        )
        children = _split_plan(plan)
        events.current().emit(
            "chunk_split",
            chunk=index,
            chunk_id=chunk_id,
            depth=depth + 1,
            blocks=len(plan.get("blocks") or []),
            max_tokens=max_tokens,
        )
        parts = []
        usage = {}
        actual_model = None
        for child in children:
            child_parts, child_usage, child_meta = _generate_plan(
                client,
                book,
                chapter,
                child,
                model=model,
                effort=effort,
                max_tokens=max_tokens,
                cache_dir=cache_dir,
                key=key,
                refresh=refresh,
                depth=depth + 1,
            )
            parts.extend(child_parts)
            _merge_usage(usage, child_usage)
            actual_model = child_meta.get("actual_model") or actual_model
        if chunk_path is not None:
            _write_chunk_cache(
                chunk_path,
                key,
                index,
                None,
                usage,
                signature,
                chunk_id=chunk_id,
                parts=parts,
            )
        events.current().emit(
            "chunk_done",
            chunk=index,
            total=plan.get("total"),
            chunk_id=chunk_id,
            elapsed_ms=int((time.monotonic() - started) * 1000),
            split=len(children),
        )
        return parts, usage, {"cache_hit": False, "actual_model": actual_model}
    actual_model = payload.pop("_model", None) or payload.get("model")
    if chunk_path is not None:
        _write_chunk_cache(chunk_path, key, index, payload, chunk_usage, signature, chunk_id=chunk_id)
    events.current().emit(
        "chunk_done",
        chunk=index,
        total=plan.get("total"),
        chunk_id=chunk_id,
        elapsed_ms=int((time.monotonic() - started) * 1000),
    )
    return [payload], chunk_usage, {"cache_hit": False, "actual_model": actual_model}


def generate_chapter_model(
    client,
    book,
    chapter,
    blocks,
    *,
    model=None,
    effort=None,
    chunk_chars=18000,
    max_blocks=100,
    max_tokens_per_chunk=DEPTH_CHUNK_TOKENS,
    cache_dir=None,
    refresh=False,
    plan_hint=True,
):
    """生成并校验 chapter_model，返回 ``(model, meta)``；不写任何文件。

    传入 ``cache_dir`` 时按 source、prompt、模型、effort、分块大小与输出上限的
    哈希读写缓存，并且每块单独落一份；中间中断时已完成的块直接复用。
    ``refresh=True`` 跳过读取、强制重新调用模型，并把结果回写缓存。
    失败抛异常，不生成合成兜底，也不返回部分结果。
    """
    if not isinstance(chunk_chars, int) or chunk_chars <= 0:
        raise ValueError("chunk_chars 必须是正整数")
    if max_tokens_per_chunk is not None and (not isinstance(max_tokens_per_chunk, int) or max_tokens_per_chunk <= 0):
        raise ValueError("max_tokens_per_chunk 必须是正整数或 None")
    if effort is not None and effort not in ("max", "high", "medium", "low"):
        raise ValueError("effort 必须是 max、high、medium 或 low")
    chapter_view = chapter if isinstance(chapter, dict) else {}
    requested_model = model or getattr(client, "model", None) or DEFAULT_MODEL
    requested_effort = effort or getattr(client, "effort", None) or DEFAULT_EFFORT
    source_sha256 = chapter_view.get("source_sha256")
    prompt_sha = _prompt_sha256()
    if plan_hint and cache_dir is not None and source_sha256 and chunk_chars == 18000:
        hint = _read_plan_hint(
            cache_dir,
            source_sha256=source_sha256,
            model=requested_model,
            effort=requested_effort,
        )
        if hint is not None:
            chunk_chars = hint["chunk_chars"]
            if max_blocks == 100 and isinstance(hint.get("max_blocks"), int) and hint["max_blocks"] > 0:
                max_blocks = hint["max_blocks"]
            if (
                max_tokens_per_chunk == DEPTH_CHUNK_TOKENS
                and isinstance(hint.get("max_tokens"), int)
                and hint["max_tokens"] > 0
            ):
                max_tokens_per_chunk = hint["max_tokens"]
    key = None
    cache_path = None
    if cache_dir is not None and source_sha256:
        key = cache_key(
            source_sha256,
            prompt_sha,
            requested_model,
            requested_effort,
            chunk_chars,
            max_tokens_per_chunk,
            max_blocks,
        )
        cache_path = Path(cache_dir) / f"{key}.json"
        cached = (
            None if refresh else _read_cache(cache_path, source_sha256, prompt_sha, requested_model, requested_effort)
        )
        if cached is not None:
            cached_model, cached_meta = cached
            try:
                validated = validate_chapter_model(
                    cached_model,
                    blocks or [],
                    uid=chapter_view.get("uid") or (book.get("uid") if isinstance(book, dict) else None),
                    n=chapter_view.get("n"),
                    source_sha256=source_sha256,
                )
            except ChapterModelError:
                pass
            else:
                meta = dict(cached_meta)
                meta.update(
                    {
                        "requested_model": requested_model,
                        "model": cached_model.get("model") or cached_meta.get("model") or requested_model,
                        "effort": requested_effort,
                        "cache_key": key,
                        "cache_hit": True,
                        "planned_chunk_chars": chunk_chars,
                    }
                )
                return validated, meta

    plans = _chunk_plans(blocks or [], chunk_chars, max_blocks)
    events.current().emit(
        "chunk_plan",
        chunks=len(plans),
        max_blocks=max_blocks,
        max_tokens=max_tokens_per_chunk,
        chunk_chars=chunk_chars,
    )
    payloads = []
    usage = {}
    actual_model = None
    for plan in plans:
        parts, chunk_usage, chunk_meta = _generate_plan(
            client,
            book,
            chapter,
            plan,
            model=requested_model,
            effort=requested_effort,
            max_tokens=max_tokens_per_chunk,
            cache_dir=cache_dir,
            key=key,
            refresh=refresh,
        )
        payloads.extend(parts)
        _merge_usage(usage, chunk_usage)
        actual_model = chunk_meta.get("actual_model") or actual_model
    if actual_model is None:
        actual_model = next((payload.get("model") for payload in payloads if payload.get("model")), None)
    merged = _merge_chunks(payloads)
    first = payloads[0] if payloads else {}
    merged["uid"] = chapter_view.get("uid") or (book.get("uid") if isinstance(book, dict) else None)
    merged["n"] = chapter_view.get("n")
    merged["source_sha256"] = source_sha256
    if merged["uid"] is None:
        merged["uid"] = first.get("uid")
    if merged["n"] is None:
        merged["n"] = first.get("n")
    if merged["source_sha256"] is None:
        merged["source_sha256"] = first.get("source_sha256")
    try:
        validated = validate_chapter_model(
            merged,
            blocks or [],
            uid=merged["uid"],
            n=merged["n"],
            source_sha256=merged["source_sha256"],
        )
    except ChapterModelError as exc:
        raise DepthModelError(
            f"合并后的结构模型没有通过校验：{exc}",
            kind="schema",
            payload=merged,
        ) from exc
    actual_model = actual_model or requested_model
    meta = {
        "requested_model": requested_model,
        "model": actual_model,
        "effort": requested_effort,
        "usage": usage,
        "fallback": bool(actual_model and actual_model != requested_model),
        "chunks": len(payloads),
        "parent_chunks": len(plans),
        "planned_chunk_chars": chunk_chars,
        "cache_key": key,
        "cache_hit": False,
        "refreshed": bool(refresh),
    }
    if cache_path is not None:
        _write_cache(
            cache_path,
            {
                "schema": 1,
                "prompt_version": PROMPT_VERSION,
                "source_sha256": source_sha256,
                "prompt_sha256": prompt_sha,
                "model": requested_model,
                "effort": requested_effort,
                "cache_key": key,
                "chapter_model": validated,
                "meta": meta,
            },
        )
        _write_plan_hint(
            cache_dir,
            source_sha256=source_sha256,
            model=requested_model,
            effort=requested_effort,
            chunk_chars=chunk_chars,
            max_blocks=max_blocks,
            max_tokens=max_tokens_per_chunk,
        )
    return validated, meta
