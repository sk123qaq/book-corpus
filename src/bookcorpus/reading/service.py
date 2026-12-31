"""阅读工作台编排服务：完整正文直出、划词伴读、知识地图与操作日志。"""

from __future__ import annotations

import os
import re
import time
import uuid

from .. import corpus_snapshot
from .. import preflight as env_preflight
from ..llm.lang import ZH_HANS_OUTPUT_RULE
from . import book_types, chapmap, companion_gen, corpus_recall, diagram_audit, diagrams, events, footnotes, zh_hans
from .library import Library
from .model import DEFAULT_EFFORT, DEFAULT_MODEL, ModelClient
from .preflight import chapter_map_gate, evaluate
from .store import Store

ASSIST_ACTIONS = ("diagram", "explain", "translate", "critique", "ask")
EXTENSION_ACTIONS = tuple(diagram_audit.EXTENSION_PROMPT_SPECS.keys())
ALL_ASSIST_ACTIONS = ASSIST_ACTIONS + EXTENSION_ACTIONS
ACTION_LABELS = {
    "chapter_map": "知识地图",
    "diagram": "图解此段",
    "explain": "说透这句",
    "translate": "词义/译注",
    "critique": "拆解前提",
    "ask": "问这段",
    "checklist": "自检清单",
    "failure_postmortem": "反例与失效复盘",
    "narrative_clues": "叙事视角与伏笔线索",
    "imagery": "意象、潜台词与细读",
    "historical_dossier": "人物与名物档案",
    "compare_context": "他书对照",
    "concept_glossary": "核心概念与公式词典",
    "boundary_check": "演进与适用边界",
    "sparring_dossier": "学术交锋档案",
    "counterexample_lab": "反例与现实检验",
    "method_audit": "方法与样本局限",
    "actor_incentives": "行动者激励与博弈",
    "craft_notes": "工艺流派考据",
    "zh_hans": "转简体",
    "pin": "钉住旁批",
    "unpin": "移除旁批",
}
DEFAULT_TOOLBAR = ("explain", "translate", "diagram", "critique", "ask")
WORDS_PER_MINUTE = 480


def _opencc_zh_needs_fn_refresh(raw_blocks, zh_doc):
    """若原文新识别出脚注引用或预览而旧 OpenCC 缓存缺少对齐偏移，则触发秒级自愈重转。"""
    zh_blocks = zh_doc.get("blocks") if isinstance(zh_doc, dict) else None
    if not isinstance(zh_blocks, dict):
        return False
    for blk in raw_blocks or ():
        bid = blk.get("id")
        if not bid:
            continue
        entry = zh_blocks.get(bid)
        if not isinstance(entry, dict) or entry.get("status", "ok") != "ok":
            continue
        refs = blk.get("fn_refs") or []
        if refs:
            offs = entry.get("fn_offsets")
            if not isinstance(offs, list) or len(offs) != len(refs):
                return True
            prevs = entry.get("fn_previews") if isinstance(entry.get("fn_previews"), list) else []
            if any(ref.get("preview") for ref in refs) and len(prevs) != len(refs):
                return True
    return False


def _now_iso():
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime())


def _empty_progress(uid):
    return {
        "uid": uid,
        "status": "unread",
        "last_chapter": 0,
        "last_block_id": "",
        "read_chapters": [],
        "started_at": "",
        "last_read_at": "",
        "finished_at": "",
    }


def _elapsed_ms(started):
    return max(0, int((time.perf_counter() - started) * 1000))


def _usage_tokens(usage):
    if not isinstance(usage, dict):
        return 0
    total = int(usage.get("total_tokens") or 0)
    if total:
        return total
    return int(usage.get("prompt_tokens") or usage.get("input_tokens") or 0) + int(
        usage.get("completion_tokens") or usage.get("output_tokens") or 0
    )


_TRANSLATOR_END_RE = re.compile(r"(?:——|—|--)\s*(?:译者|编者|校者|译注|编按)\s*$")
_TRANSLATOR_HEAD_RE = re.compile(r"^\s*(?:译者?注|编者?注|校者?注|编按|译注)\s*[:：]")
_TRANSLATOR_MID_RE = re.compile(r"(?:中译文[采参]?自|译文稍?有改动|编按\s*[:：])")
_BIB_REF_HEAD_RE = re.compile(
    r"^\s*(?:参见|另见|见|这一观点见|关于.{1,36}?的说明[，,]\s*见|对.{1,36}?的(?:一个)?(?:当代)?例子[，,]\s*见)\b"
)
_BIB_PURE_CIT_RE = re.compile(r"^\s*[A-Z][A-Za-zÀ-ÿ\s.,'\":;()&—–-]{2,120}(?:pp?\.\s*\d+|vol\.\s*\d+)\s*\.?\s*$")


def _is_translator_or_bib_note(text: str) -> bool:
    """识别译者注、编者注或纯文献出处尾注，避免喂入论证树/谱系图。"""
    txt = (text or "").strip()
    if not txt:
        return True
    if _TRANSLATOR_END_RE.search(txt) or _TRANSLATOR_HEAD_RE.match(txt) or _TRANSLATOR_MID_RE.search(txt):
        return True
    return bool(_BIB_REF_HEAD_RE.match(txt) or _BIB_PURE_CIT_RE.match(txt))


_PUA_RE = re.compile("[\ue000-\uf8ff]")
_CONTROL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")
_PAGE_NUM_RE = re.compile(r"^\s*[-–—]?\s*\d{1,4}\s*[-–—]?\s*$")
_PAGE_LABEL_RE = re.compile(r"^\s*第\s*\d{1,4}\s*页\s*$")
_CAPTION_RE = re.compile(r"^\s*(?:图|表|插图|附图|Figure|Fig\.?|Table|数据来源|资料来源|来源)\s*[:：]?\s*\d*", re.I)


def _clean_for_model(text):
    """去掉 PUA 私用区、控制字符与替换符，避免喂给模型时出现乱码块。"""
    txt = _PUA_RE.sub("", str(text or ""))
    txt = _CONTROL_RE.sub("", txt).replace("\ufffd", "")
    return re.sub(r"[ \t\u00a0]+", " ", txt).strip()


def _block_preview_text(block):
    text = (block.get("text") or "").strip()
    if text:
        return text
    items = block.get("items") or []
    if items:
        return "\n".join(str(item) for item in items)
    rows = block.get("rows") or []
    if rows:
        return "\n".join(" | ".join(str(cell) for cell in row) for row in rows if isinstance(row, list))
    return ""


def _block_text_with_neighbors(blocks, idx):
    """图片块 text 为空时，用相邻图注（图/表/Figure/数据来源）或文件名兜底。"""
    block = blocks[idx]
    text = _block_preview_text(block).strip()
    if text:
        return text
    if (block.get("kind") or "") != "image":
        return ""
    rel = str(block.get("rel") or "")
    for near in (idx + 1, idx - 1):
        if 0 <= near < len(blocks):
            caption = _block_preview_text(blocks[near]).strip()
            if caption and _CAPTION_RE.match(caption[:60]):
                return f"〔图片：{os.path.basename(rel) or '未命名'}〕{caption[:200]}"
    if rel:
        return f"〔图片：{os.path.basename(rel)}〕"
    return ""


def _tail_note_run(body_semantic):
    """文末连续 ≥3 条同族注号段落的位置（用于读时尾注兜底）。"""
    run = []
    family = None
    for idx in range(len(body_semantic) - 1, -1, -1):
        _, kind, txt = body_semantic[idx]
        if kind != "paragraph":
            break
        info = footnotes._match_tier2_prefix(txt)
        if not info or info[0] not in ("A", "B"):
            break
        if family is None:
            family = info[1]
        elif info[1] != family:
            break
        run.append(idx)
    return run if len(run) >= 3 else []


def _summarize_chapter_map(model_doc, blocks):
    """将结构模型收口成工作台左侧/顶部可直接渲染的知识地图。"""
    unit_by_id = {u.get("id"): u for u in (model_doc.get("units") or []) if isinstance(u, dict) and u.get("id")}
    sections = []
    for sec in model_doc.get("sections") or []:
        if not isinstance(sec, dict):
            continue
        sec_blocks = []
        seen_blocks = set()
        nodes = []
        for uid_item in sec.get("unit_ids") or []:
            unit = unit_by_id.get(uid_item)
            if not unit:
                continue
            for bid in unit.get("source_blocks") or []:
                if bid not in seen_blocks:
                    seen_blocks.add(bid)
                    sec_blocks.append(bid)
            nodes.append(
                {
                    "id": uid_item,
                    "kind": unit.get("kind") or "claim",
                    "importance": unit.get("importance") or "support",
                    "summary": unit.get("summary") or "",
                    "block_ids": list(unit.get("source_blocks") or []),
                    "hard_info": bool(unit.get("hard_info")),
                    "hard_info_note": unit.get("hard_info_note") or "",
                }
            )
        sections.append(
            {
                "id": sec.get("id") or "",
                "title": sec.get("title") or "未命名节拍",
                "summary": sec.get("summary") or "",
                "block_ids": sec_blocks,
                "nodes": nodes,
            }
        )
    terms = []
    for term in model_doc.get("terms") or []:
        if not isinstance(term, dict) or not term.get("term"):
            continue
        terms.append(
            {
                "term": term.get("term") or "",
                "definition": term.get("definition") or "",
                "source_block": term.get("source_block") or "",
                "quote": term.get("quote") or "",
            }
        )
    figures = []
    for fig in model_doc.get("figures") or []:
        if not isinstance(fig, dict):
            continue
        figures.append(
            {
                "id": fig.get("id") or "",
                "family": fig.get("family") or "flow",
                "caption": fig.get("caption") or "",
                "reading_note": fig.get("reading_note") or "",
                "html": diagrams.render_assist_figure(fig),
            }
        )
    return {
        "sections": sections,
        "terms": terms,
        "figures": figures,
        "stats": {
            "sections": len(sections),
            "units": len(unit_by_id),
            "terms": len(terms),
            "figures": len(figures),
            "blocks": len(blocks or []),
        },
    }


def _default_toolbar():
    return [{"action": act, "label": ACTION_LABELS[act]} for act in DEFAULT_TOOLBAR]


def _assist_prompts(
    action,
    *,
    book,
    chapter,
    selected_text,
    block_ids,
    context_text,
    question="",
    blueprint="",
    read_type="",
    sub_kind="",
    scope="selection",
    covered_blocks=0,
    sampled=False,
    external_context="",
    external_empty=False,
    external_reason="",
):
    book_title = (book or {}).get("title") or ""
    chapter_title = (chapter or {}).get("title") or ""
    loc = f"《{book_title}》· {chapter_title}（段落 {', '.join(block_ids) or '整章'}）"
    context_block = f"相邻上下文：\n{context_text}\n\n" if context_text else ""
    focus_block = f"读者选中的原文：\n{selected_text}" if selected_text else "读者针对当前章节提问。"

    if action == "diagram":
        return diagram_audit.prompt_for_diagram(
            blueprint=blueprint,
            read_type=read_type,
            book=book,
            chapter=chapter,
            selected_text=selected_text,
            block_ids=block_ids,
            context_text=context_text,
            scope=scope,
            covered_blocks=covered_blocks,
            sampled=sampled,
        )
    if action in EXTENSION_ACTIONS:
        return diagram_audit.prompt_for_extension(
            action,
            sub_kind=sub_kind,
            read_type=read_type,
            book=book,
            chapter=chapter,
            selected_text=selected_text,
            block_ids=block_ids,
            context_text=context_text,
            scope=scope,
            covered_blocks=covered_blocks,
            sampled=sampled,
            external_context=external_context,
            external_empty=external_empty,
            external_reason=external_reason,
        )

    if action == "explain":
        system = (
            "你是耐心的伴读老师。读者选中了一段觉得抽象或不好懂的文字。\n"
            "请先用平实准确的话在当前章节语境里说透它，不要硬凑生硬或跨体裁的比喻（读历史、文学时避免强打工程比方）。\n"
            "格式要求（直接输出清晰 Markdown，不要废话开头）：\n"
            "1. **一句话说透**（用最直白的话讲清核心意思）\n"
            "2. **放回这段上下文**（它在这里承接或推进了什么）\n"
            "3. **贴切示例（可选）**（仅当确实能帮读者更好理解时补一个贴合本书体裁的小例子，不必强凑）\n"
            "遇到源于原文的判断标 `[原文]`，补充背景或类比标 `[补充]`，让读者一眼分清。\n"
            f"{ZH_HANS_OUTPUT_RULE}"
        )
    elif action == "translate":
        system = (
            "你是双语、古今汉语及方言旧词对读编辑。"
            "请严格聚焦读者选中的文本本身，只处理语言与词义层，不要附加章节主旨分析：\n"
            "- 如果是文言/古文/半文言/近代白话旧词或方言俗语："
            "给出流畅准确的【现代汉语直译】，再列出【关键实词/典故/旧词注】；\n"
            "- 如果是中译本（翻译腔或术语）：给出更自然的重述，"
            "并尽可能还原对应的【英文原词/概念】，解释中文译名可能遮蔽的语境；\n"
            "- 如果是英文原文：给出信达雅的中文翻译，并标注关键学术/行业术语。\n"
            "原文词义标 `[原文]`，语言或背景延展标 `[补充]`。\n"
            f"{ZH_HANS_OUTPUT_RULE}"
        )
    elif action == "critique":
        system = (
            "你是严谨的文本细读同伴。读者主动要求拆解所选段落背后未明说的前提或视角。\n"
            "请克制、具体、不空泛地列出：\n"
            "1. **明面表述** `[原文]`\n"
            "2. **未明说的隐含前提** `[补充]`（这段话成立或如此叙述时默认了什么条件、立场或背景？）\n"
            "3. **适用边界 / 反例情景** `[补充]`（什么情况下这句话会失效、片面或需要限定？）\n"
            f"{ZH_HANS_OUTPUT_RULE}"
        )
    else:  # ask
        system = (
            "你是随身伴读助手。紧扣读者选中的原文与前后上下文回答问题。"
            "回答直接切中要点；引用书中已有事实请标 `[原文]`，涉及书外背景知识或推理补充请标 `[补充]`。\n"
            f"{ZH_HANS_OUTPUT_RULE}"
        )

    user = f"{loc}\n\n{context_block}{focus_block}"
    if question:
        user += f"\n\n读者追问：{question}"
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


class ReadingService:
    """8771 阅读工作台服务层。"""

    def __init__(self, root=None, annotate=None, client=None):
        self.library = Library(root)
        self.root = str(self.library.root)
        self.store = Store(self.library.layout)
        self.zh_jobs = zh_hans.ZhHansJobManager()
        if annotate is None:
            annotate = os.environ.get("READING_ANNOTATE", "1") != "0"
        self.annotate = bool(annotate)
        if client is not None:
            self.client = client
        else:
            from .. import pimodel

            model_values = pimodel.load(self.root).get("values") or {}
            self.client = ModelClient(session=model_values.get("session_id") or None)
        self.library.prepare_index()

    def _require_model_client(self):
        if self.client.available():
            return
        env_preflight.require(["reading.model"])

    def _zh_hans_summary(self, uid, total_chapters, *, zh_statuses=None):
        if zh_statuses is None:
            zh_chapters = self.store.zh_hans_book_chapters(uid)
            statuses = [item.get("status") for item in zh_chapters.values()]
        else:
            statuses = list(zh_statuses.values())
        done = sum(1 for st in statuses if st == "ready")
        if total_chapters > 0 and done >= total_chapters:
            status = "ready"
        elif statuses:
            status = "partial"
        else:
            status = "none"
        return {
            "done_chapters": done,
            "total_chapters": int(total_chapters or 0),
            "status": status,
        }

    def _blocks_for_model(self, uid, n, raw_blocks, source_sha, *, prefer_zh=True):
        """若启用优先简体且本章已有未过期的 ready 简体版本，返回替换文本后的块副本。"""
        if not prefer_zh:
            return raw_blocks, "original"
        zh_doc = self.store.zh_hans(uid, n, source_sha=source_sha)
        if not isinstance(zh_doc, dict) or zh_doc.get("stale") or zh_doc.get("status") != "ready":
            return raw_blocks, "original"
        zh_blocks = zh_doc.get("blocks")
        if not isinstance(zh_blocks, dict) or not zh_blocks:
            return raw_blocks, "original"
        out = []
        for blk in raw_blocks or ():
            bid = blk.get("id")
            entry = zh_blocks.get(bid) if bid else None
            if not isinstance(entry, dict) or entry.get("status", "ok") != "ok":
                out.append(blk)
                continue
            copy = dict(blk)
            if "text" in entry:
                copy["text"] = entry["text"]
                if blk.get("fn_refs") and isinstance(entry.get("fn_offsets"), list):
                    offs = entry["fn_offsets"]
                    prevs = entry.get("fn_previews") if isinstance(entry.get("fn_previews"), list) else []
                    new_refs = []
                    for i, ref in enumerate(blk["fn_refs"]):
                        rc = dict(ref)
                        if i < len(offs):
                            rc["pos"] = int(offs[i])
                        if i < len(prevs) and prevs[i]:
                            rc["preview"] = prevs[i]
                        new_refs.append(rc)
                    copy["fn_refs"] = new_refs
            elif "items" in entry:
                copy["items"] = list(entry["items"])
                if blk.get("item_fn_refs") and isinstance(entry.get("item_fn_offsets"), list):
                    i_offs = entry["item_fn_offsets"]
                    i_prevs = entry.get("item_fn_previews") if isinstance(entry.get("item_fn_previews"), list) else []
                    new_item_refs = []
                    for j, refs in enumerate(blk["item_fn_refs"]):
                        if not isinstance(refs, list):
                            new_item_refs.append(refs)
                            continue
                        j_offs = i_offs[j] if j < len(i_offs) and isinstance(i_offs[j], list) else []
                        j_prevs = i_prevs[j] if j < len(i_prevs) and isinstance(i_prevs[j], list) else []
                        row_refs = []
                        for i, ref in enumerate(refs):
                            rc = dict(ref)
                            if i < len(j_offs):
                                rc["pos"] = int(j_offs[i])
                            if i < len(j_prevs) and j_prevs[i]:
                                rc["preview"] = j_prevs[i]
                            row_refs.append(rc)
                        new_item_refs.append(row_refs)
                    copy["item_fn_refs"] = new_item_refs
            elif "head" in entry or "rows" in entry:
                if "head" in entry:
                    copy["head"] = list(entry["head"])
                if "rows" in entry:
                    copy["rows"] = [list(r) for r in entry["rows"]]
            out.append(copy)
        return out, "zh_hans"

    def _book_view(self, book, counts=None, zh_all=None, progress_map=None):
        data = dict(book)
        by_book = (counts or self.store.activity_counts()).get("by_book") or {}
        total_ch = int(book.get("chapters") or book.get("chapter_count") or 0)
        uid = book["uid"]
        data["packs"] = by_book.get(uid, 0)
        data["chapters"] = total_ch
        if zh_all is not None:
            data["zh_title"] = str((zh_all.get("titles") or {}).get(uid) or "")
            data["zh_hans_summary"] = self._zh_hans_summary(
                uid, total_ch, zh_statuses=(zh_all.get("chapters") or {}).get(uid) or {}
            )
        else:
            meta = self.store.zh_hans_meta(uid) or {}
            data["zh_title"] = str(meta.get("zh_title") or "")
            data["zh_hans_summary"] = self._zh_hans_summary(uid, total_ch)
        prog = (progress_map.get(uid) if progress_map is not None else self.store.book_reading_progress(uid)) or None
        data["reading_status"] = str(prog["status"]) if prog else "unread"
        data["last_chapter"] = int(prog.get("last_chapter") or 0) if prog else 0
        data["last_block_id"] = str(prog.get("last_block_id") or "") if prog else ""
        data["read_chapters_count"] = len(prog.get("read_chapters") or []) if prog else 0
        data["last_read_at"] = str(prog.get("last_read_at") or "") if prog else ""
        data["finished_at"] = str(prog.get("finished_at") or "") if prog else ""
        return data

    # ---- 只读书架 / 书目 / 书页 / 章节 --------------------------------
    def shelf(self):
        counts = self.store.activity_counts()
        zh_all = self.store.zh_hans_all_summaries()
        progress_map = self.store.reading_progress()
        books = [self._book_view(book, counts, zh_all, progress_map) for book in self.library.books()]
        books_by_uid = {book["uid"]: book for book in books}
        # 页头四个数从统一快照来：与 8765 / 8770 同一时刻同一组数。
        # 快照缺源（如盘上还没建 library.db）才退回逐本求和——那只能数到
        # 能解析的书，缺库时页头先给「—」比给小一号的数诚实。
        snap = corpus_snapshot.snapshot(self.root)
        readable = snap["books_readable"]
        if readable is None:
            readable = len(books)
        chapters = snap["chapters"]
        if chapters is None:
            chapters = sum(book["chapters"] for book in books)
        chars = snap["chars"]
        if chars is None:
            chars = sum(book["chars"] for book in books)
        built_at = snap["built_at"]
        recent = []
        reading_items = [prog for prog in progress_map.values() if prog.get("status") == "reading"]
        reading_items.sort(key=lambda p: p.get("uid") or "")
        reading_items.sort(key=lambda p: str(p.get("last_read_at") or ""), reverse=True)
        for prog in reading_items:
            uid = prog["uid"]
            book = books_by_uid.get(uid)
            if not book:
                continue
            last_n = int(prog.get("last_chapter") or 0)
            ch = self.library.chapter(uid, last_n) if last_n > 0 else None
            if not ch:
                chs = self.library.chapters(uid)
                ch = chs[0] if chs else None
            if not ch:
                continue
            recent.append(
                {
                    "uid": uid,
                    "n": "%02d" % int(ch["n"]),
                    "title": ch["title"],
                    "book_title": book.get("title") or "",
                    "zh_title": book.get("zh_title") or "",
                    "author": book.get("author") or "",
                    "chapters": int(book.get("chapters") or 0),
                    "read_chapters_count": len(prog.get("read_chapters") or []),
                    "last_block_id": str(prog.get("last_block_id") or ""),
                    "action": "继续阅读",
                    "updated_at": str(prog.get("last_read_at") or ""),
                }
            )
            if len(recent) >= 6:
                break
        if not recent and books:
            first_book = books[0]
            first_ch = self.library.chapters(first_book["uid"])
            if first_ch:
                recent.append(
                    {
                        "uid": first_book["uid"],
                        "n": "%02d" % int(first_ch[0]["n"]),
                        "title": first_ch[0]["title"],
                        "book_title": first_book.get("title") or "",
                        "zh_title": first_book.get("zh_title") or "",
                        "author": first_book.get("author") or "",
                        "chapters": int(first_book.get("chapters") or 0),
                        "read_chapters_count": 0,
                        "last_block_id": "",
                        "action": "开始阅读",
                        "updated_at": None,
                    }
                )
        reading_books = 0
        finished_books = 0
        read_chapters_total = 0
        for uid, prog in progress_map.items():
            if uid not in books_by_uid:
                continue
            st = prog.get("status")
            if st == "reading":
                reading_books += 1
            elif st == "finished":
                finished_books += 1
            read_chapters_total += len(prog.get("read_chapters") or [])
        return {
            "stats": {
                "readable": readable,
                "chapters": chapters,
                "chars": chars,
                "paras": snap["paras"],
                "packs": counts["chapters"],
                "notes": counts["notes"],
                "maps": counts["maps"],
                "reading_books": reading_books,
                "finished_books": finished_books,
                "read_chapters_total": read_chapters_total,
                "built_at": built_at,
            },
            # 「全部书目」= 藏书（library.db 全库），不是伴读能解析的书数。
            # 快照缺 library.db 时才退回 library.total()（只能数到能解析的书）。
            "total": snap["books_total"] if snap["books_total"] is not None else self.library.total(),
            "books": books,
            "recent": recent,
        }

    def catalog(self, q="", subject=""):
        counts = self.store.activity_counts()
        zh_all = self.store.zh_hans_all_summaries()
        progress_map = self.store.reading_progress()
        data = self.library.catalog(q, subject)
        snap = corpus_snapshot.snapshot(self.root)
        data["readable"] = [self._book_view(book, counts, zh_all, progress_map) for book in data.get("readable", [])]
        data["books"] = data["readable"]
        # 数从快照来（与书架 / 8765 / 8770 同源）；缺 library.db 时保留逐本口径。
        if snap["books_total"] is not None:
            data["total"] = snap["books_total"]
        if snap["books_readable"] is not None:
            data["readable_count"] = snap["books_readable"]
        data["stats"] = {"built_at": snap["built_at"]}
        return data

    def book(self, uid):
        book = self.library.book(uid)
        if not book:
            return None
        counts = self.store.activity_counts()
        prog = self.store.book_reading_progress(uid) or _empty_progress(uid)
        prog_map = {uid: prog} if prog["status"] != "unread" else {}
        view = self._book_view(book, counts, progress_map=prog_map)
        view["reading_progress"] = prog
        read_set = {int(x) for x in (prog.get("read_chapters") or [])}
        ops_by_ch = {}
        for op in self.store.ops_logs(limit=1000, uid=uid):
            ch_n = op.get("n") or ""
            ops_by_ch[ch_n] = ops_by_ch.get(ch_n, 0) + 1
        zh_chapters = self.store.zh_hans_book_chapters(uid)
        chapters = []
        for ch in self.library.chapters(uid):
            n_int = int(ch["n"])
            n_str = "%02d" % n_int
            notes = self.store.assist_notes(uid, n_int)
            cmap = self.store.chapter_map(uid, n_int)
            ch_zh = zh_chapters.get(n_str) or {}
            item = dict(ch)
            item["n"] = n_str
            item["minutes"] = max(1, round(ch.get("chars", 0) / WORDS_PER_MINUTE))
            item["note_count"] = len(notes)
            item["has_map"] = bool(cmap and cmap.get("supported", True))
            item["ops_count"] = ops_by_ch.get(n_str, 0)
            item["has_zh_hans"] = ch_zh.get("status") == "ready"
            item["zh_hans_status"] = ch_zh.get("status") or "none"
            item["zh_title"] = ch_zh.get("title") or ""
            item["is_read"] = n_int in read_set
            chapters.append(item)
        meta = self.store.zh_hans_meta(uid) or {}
        view["language"] = str(meta.get("language") or "") or zh_hans.detect_book_language(self.library, uid)
        view["zh_title"] = str(meta.get("zh_title") or "")
        view["zh_hans_summary"] = self._zh_hans_summary(uid, len(chapters))
        return {"book": view, "chapters": chapters}

    def chapter(self, uid, n):
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        if not book or not chapter:
            return None
        raw = self.library.read_chapter(uid, n)
        if not raw:
            return None
        source_sha = raw.get("source_sha256") or ""
        blocks = raw["blocks"]
        map_gate = chapter_map_gate(blocks)
        cap_gate = evaluate(blocks, chapmap.plan_chunks(blocks, 18000, 100)).to_dict()
        notes = self.store.assist_notes(uid, n, source_sha=source_sha)
        cmap = self.store.chapter_map(uid, n, source_sha=source_sha)
        cached_tools = self.store.list_chapter_tools(uid, n, source_sha=source_sha)
        ch_view = dict(chapter)
        ch_view["n"] = "%02d" % int(chapter["n"])
        ch_view["minutes"] = max(1, round(chapter.get("chars", 0) / WORDS_PER_MINUTE))
        ch_view["source_sha256"] = source_sha
        profile = book_types.resolve_read_profile(book.get("subjects"), title=book.get("title") or "")
        fn_meta = footnotes.enrich_cross_file_footnotes(
            blocks,
            self.library.chapters(uid),
            int(chapter["n"]),
            raw.get("source_files") or (),
            chapter_reader=lambda target_n: self.library.read_chapter(uid, target_n),
            source_title=chapter.get("title") or "",
        )
        meta = self.store.zh_hans_meta(uid) or {}
        language = str(meta.get("language") or "") or zh_hans.detect_blocks_language(blocks)["language"]
        zh_doc = self.store.zh_hans(uid, n, source_sha=source_sha)
        running = self.zh_jobs.is_chapter_running(uid, n)
        opencc_ok = zh_hans.opencc_available()
        comp_doc = self.store.companion(uid, n, source_sha=source_sha)
        zh_ready = bool(isinstance(zh_doc, dict) and zh_doc.get("status") == "ready" and not zh_doc.get("stale"))
        if zh_ready and zh_doc.get("method") == "opencc" and opencc_ok and _opencc_zh_needs_fn_refresh(blocks, zh_doc):
            zh_doc = zh_hans.convert_chapter_opencc(
                book,
                chapter,
                blocks,
                source_sha=source_sha,
            )
            self.store.save_zh_hans(uid, n, zh_doc)
        companion_needs_refresh = bool(
            zh_ready and isinstance(comp_doc, dict) and comp_doc.get("source_text_mode") != "zh_hans"
        )
        if (
            zh_ready
            and zh_doc.get("method") == "opencc"
            and opencc_ok
            and isinstance(cmap, dict)
            and cmap.get("source_text_mode") != "zh_hans"
        ):
            cmap = zh_hans.map_doc_opencc(cmap)
        if isinstance(zh_doc, dict):
            zh_info = {
                "status": str(zh_doc.get("status") or "idle"),
                "method": str(zh_doc.get("method") or ""),
                "profile": str(zh_doc.get("profile") or ""),
                "model": str(zh_doc.get("model") or ""),
                "title": str(zh_doc.get("title") or ""),
                "done_blocks": int(zh_doc.get("done_blocks") or 0),
                "total_blocks": int(zh_doc.get("total_blocks") or 0),
                "running": running,
                "stale": bool(zh_doc.get("stale")),
                "refused_blocks": list(zh_doc.get("refused_blocks") or []),
                "failed_blocks": list(zh_doc.get("failed_blocks") or []),
                "blocks": zh_doc.get("blocks") or {},
                "opencc_available": opencc_ok,
                "companion_needs_refresh": companion_needs_refresh,
                "updated_at": str(zh_doc.get("updated_at") or ""),
            }
        else:
            zh_info = {
                "status": "running" if running else "none",
                "method": "",
                "profile": "",
                "model": "",
                "title": "",
                "done_blocks": 0,
                "total_blocks": 0,
                "running": running,
                "stale": False,
                "refused_blocks": [],
                "failed_blocks": [],
                "blocks": {},
                "opencc_available": opencc_ok,
                "companion_needs_refresh": False,
                "updated_at": "",
            }
        prog = self.store.book_reading_progress(uid) or _empty_progress(uid)
        prog_map = {uid: prog} if prog["status"] != "unread" else {}
        return {
            "book": self._book_view(book, progress_map=prog_map),
            "chapter": ch_view,
            "blocks": blocks,
            "toolbar": _default_toolbar(),
            "reading_profile": profile,
            "preflight": {"chapter_map": map_gate, "capacity": cap_gate},
            "assist_notes": notes,
            "chapter_map": cmap,
            "cached_tools": cached_tools,
            "footnotes": fn_meta,
            "language": language,
            "zh_hans": zh_info,
            "reading_progress": prog,
        }

    # ---- 划词局部伴读（POST /api/assist） ------------------------------
    def _context_for_blocks(self, blocks, block_ids):
        if not blocks:
            return ""
        id_to_idx = {b.get("id"): idx for idx, b in enumerate(blocks) if b.get("id")}
        indices = [id_to_idx[bid] for bid in block_ids if bid in id_to_idx]
        if not indices:
            sample = blocks[:4]
        else:
            lo = max(0, min(indices) - 2)
            hi = min(len(blocks), max(indices) + 3)
            sample = blocks[lo:hi]
        parts = []
        for blk in sample:
            bid = blk.get("id") or ""
            idx = id_to_idx.get(bid)
            txt = _block_text_with_neighbors(blocks, idx) if idx is not None else _block_preview_text(blk)
            if txt:
                parts.append(f"[{bid}] {txt[:240]}")
        return "\n".join(parts)[:1800]

    def _cross_file_notes(self, uid, n, refs):
        """把指向别的注释章的 refs 解析成注文；按目标章缓存，避免反复读盘。"""
        cache = {}
        seen = set()
        out = []
        for ref, host_bid in refs:
            target = ref.get("target_chapter") or {}
            try:
                target_n = int(target.get("n") or 0)
            except (TypeError, ValueError):
                continue
            if not target_n or target_n == int(n):
                continue
            if target_n not in cache:
                cache[target_n] = self.library.read_chapter(uid, target_n) or {}
            blocks = cache[target_n].get("blocks") or []
            marker = str(ref.get("marker") or ref.get("_key") or "")
            block_id = str(target.get("block_id") or "")
            block = next((b for b in blocks if b.get("id") == block_id), None) if block_id else None
            if block is None and marker:
                block = next(
                    (b for b in blocks if b.get("kind") == "footnote" and str(b.get("marker") or "") == marker),
                    None,
                )
            if block is None:
                continue
            txt = _block_preview_text(block).strip()
            if not txt:
                continue
            key = (target_n, block.get("id") or marker)
            if key in seen:
                continue
            seen.add(key)
            if marker.startswith(("注", "註")):
                label = f"{host_bid}·{marker}"
            else:
                label = f"{host_bid}·注{marker}" if marker else f"{host_bid}·跨章注"
            out.append((label, txt))
        return out

    def _chapter_scope_context(self, uid, n, blocks, *, source_sha="", budget=24000):
        """构造全章作用域下的带块号文本（24k 内全量、超长章窗口采样、注释章与尾注隔离）。"""
        body_semantic: list[tuple[str, str, str]] = []
        fn_semantic: list[tuple[str, str, str]] = []
        cross_refs = []
        cited_fn_ids: set[str] = set()
        body_has_fn_refs = False
        for idx, blk in enumerate(blocks or []):
            bid = blk.get("id") or ""
            kind = blk.get("kind") or "paragraph"
            if kind == "footnote":
                txt = _clean_for_model(_block_preview_text(blk))
                if bid and txt:
                    fn_semantic.append((bid, kind, txt))
                for ref_bid in blk.get("ref_blocks") or []:
                    if ref_bid:
                        cited_fn_ids.add(bid)
                        break
                continue
            for ref in blk.get("fn_refs") or []:
                body_has_fn_refs = True
                tbid = (ref or {}).get("target_block")
                if tbid:
                    cited_fn_ids.add(tbid)
                elif (ref or {}).get("target_chapter"):
                    cross_refs.append((ref, bid))
            for item_refs in blk.get("item_fn_refs") or []:
                for ref in item_refs or []:
                    body_has_fn_refs = True
                    tbid = (ref or {}).get("target_block")
                    if tbid:
                        cited_fn_ids.add(tbid)
                    elif (ref or {}).get("target_chapter"):
                        cross_refs.append((ref, bid))
            txt = _clean_for_model(_block_text_with_neighbors(blocks, idx))
            if not txt:
                continue
            if kind == "paragraph" and (_PAGE_NUM_RE.match(txt) or _PAGE_LABEL_RE.match(txt)):
                continue
            if bid:
                body_semantic.append((bid, kind, txt))

        # 读时尾注兜底：文末连续 ≥3 条「注N/[N]/①」样段落分流到注释区，不混进正文。
        tail_run = _tail_note_run(body_semantic)
        for idx in sorted(tail_run, reverse=True):
            bid, _, txt = body_semantic.pop(idx)
            fn_semantic.append((bid, "footnote", txt))

        # 跨文件注释章：正文 ref 只有 target_chapter 时也要把注文取回来。
        cross_notes = self._cross_file_notes(uid, n, cross_refs) if cross_refs else []
        cross_labels = set()
        for label, txt in cross_notes:
            fn_semantic.append((label, "footnote", txt))
            cross_labels.add(label)

        # 剥离文末「注释/译注」小标题与未被标成 footnote 的文末译者注/编者注
        while body_semantic:
            last_bid, last_kind, last_txt = body_semantic[-1]
            if last_kind == "heading" and footnotes.NOTE_HEADING_RE.match(last_txt):
                body_semantic.pop()
                continue
            if _TRANSLATOR_END_RE.search(last_txt) or _TRANSLATOR_HEAD_RE.match(last_txt):
                fn_semantic.append((last_bid, "footnote", last_txt))
                body_semantic.pop()
                continue
            break

        pure_note = not body_semantic and bool(fn_semantic)
        if pure_note:
            body_semantic = fn_semantic
            fn_semantic = []
        if not body_semantic:
            return "", 0, False

        if cited_fn_ids:
            candidate_fns = [item for item in fn_semantic if item[0] in cited_fn_ids]
            candidate_fns.extend(item for item in fn_semantic if item[0] in cross_labels)
        elif not body_has_fn_refs:
            candidate_fns = fn_semantic
        else:
            candidate_fns = [item for item in fn_semantic if item[0] in cross_labels]
        # 跨文件注文是作者真实引用，不按译者注/文献注过滤。
        selected_fns = [
            item for item in candidate_fns if item[0] in cross_labels or not _is_translator_or_bib_note(item[2])
        ]

        body_chars = sum(len(t) for _, _, t in body_semantic)
        fn_budget = min(int(budget * 0.18), max(400, int(body_chars * 0.18)))
        pure_header = "【本章为全书/分卷注释汇总章】" if pure_note else ""

        def _append_footnotes(out_lines: list[str], cap: int) -> None:
            if not selected_fns or cap <= 0:
                return
            fn_lines: list[str] = []
            fn_used = 0
            for bid, _, txt in selected_fns:
                entry = f"[{bid}] {txt[:500]}"
                if fn_used + len(entry) > cap and fn_lines:
                    break
                if fn_used + len(entry) > cap:
                    entry = entry[:cap]
                fn_lines.append(entry)
                fn_used += len(entry) + 1
                if fn_used >= cap:
                    break
            if fn_lines:
                out_lines.append("")
                out_lines.append("【本章自带脚注（属原文出处，不可作为独立论证节点）】")
                out_lines.append(
                    "（注：以下脚注属于 [原文] 而非 [补充]，仅用于出处与概念核对，不可单独画作论证树节点。）"
                )
                out_lines.extend(fn_lines)

        if body_chars <= budget:
            lines = [pure_header] if pure_header else []
            lines.extend(f"[{bid}] {txt}" for bid, _, txt in body_semantic)
            _append_footnotes(lines, fn_budget)
            return "\n".join(lines), len(body_semantic), False

        total_len = len(body_semantic)
        avg_len = sum(len(t) for _, _, t in body_semantic) / max(1, total_len)
        # 戏剧/诗歌/OCR 碎行：短块允许窗口容纳更多块，避免只看到十几个块。
        open_max = 12 if avg_len >= 25 else 48
        window_max_blocks = 12 if avg_len >= 25 else 240

        parts: list[str] = [pure_header] if pure_header else []
        used_chars = 0
        cmap = self.store.chapter_map(uid, n, source_sha=source_sha)
        if isinstance(cmap, dict) and not cmap.get("stale") and cmap.get("sections"):
            parts.append("【已缓存全章结构节拍】")
            for sec in cmap.get("sections") or []:
                sec_title = sec.get("title") or ""
                sec_sum = sec.get("summary") or ""
                node_hints = "；".join(
                    f"{nd.get('summary') or ''}({','.join(nd.get('block_ids') or [])})"
                    for nd in (sec.get("nodes") or [])[:6]
                )
                line = f"- {sec_title}：{sec_sum} {node_hints}".strip()
                if used_chars + len(line) + 1 > 2400:
                    break
                parts.append(line)
                used_chars += len(line) + 1

        # 小标题骨架单独给出，长章也能看出目录脉络。
        headings = [(bid, txt) for bid, kind, txt in body_semantic if kind == "heading"]
        if headings:
            parts.append("【全章小标题脉络】")
            outline_used = 0
            for bid, txt in headings:
                line = f"- [{bid}] {txt}"
                if outline_used + len(line) + 1 > 1500:
                    break
                parts.append(line)
                outline_used += len(line) + 1

        # 超长章按字符预算抽取「连续场景窗口」：保留全部小标题 + 首尾连续段落 + 中段若干连续窗口。
        picked_idx = {idx for idx, (_, kind, _) in enumerate(body_semantic) if kind == "heading"}

        def _window_chars(indices):
            return sum(min(4000, len(body_semantic[i][2])) + 8 for i in indices)

        # 1) 开头连续窗口（至少前 3 段，最多 ~2,200 字；短块时多看一些）
        open_chars = 0
        open_end = 0
        for idx in range(min(total_len, open_max)):
            c_len = min(4000, len(body_semantic[idx][2])) + 8
            if idx >= 3 and open_chars + c_len > 2200:
                break
            picked_idx.add(idx)
            open_chars += c_len
            open_end = idx + 1

        # 2) 结尾连续窗口（至少末 3 段，最多 ~2,200 字），先预留配额确保结尾不丢失
        close_indices = []
        close_chars = 0
        for idx in range(total_len - 1, max(-1, open_end - 1), -1):
            c_len = min(4000, len(body_semantic[idx][2])) + 8
            if len(close_indices) >= 3 and close_chars + c_len > 2200:
                break
            close_indices.append(idx)
            close_chars += c_len
            if len(close_indices) >= open_max:
                break
        picked_idx.update(close_indices)
        close_start = min(close_indices) if close_indices else total_len

        # 3) 中段连续场景窗口（10 个窗口，短块章每窗可容纳更多块）
        reserved_chars = used_chars + _window_chars(picked_idx) + (fn_budget if selected_fns else 0)
        mid_budget = max(4000, budget - reserved_chars)
        if close_start > open_end:
            span = close_start - open_end
            num_windows = min(10, max(2, span // 12))
            per_win_budget = max(900, mid_budget // max(1, num_windows))
            for w_idx in range(num_windows):
                center = open_end + int((w_idx + 0.5) * span / num_windows)
                win_indices = [center]
                win_chars = min(4000, len(body_semantic[center][2])) + 8
                step = 1
                while win_chars < per_win_budget and len(win_indices) < window_max_blocks:
                    added = False
                    for cand in (center - step, center + step):
                        if open_end <= cand < close_start and cand not in picked_idx and cand not in win_indices:
                            c_len = min(4000, len(body_semantic[cand][2])) + 8
                            if win_chars + c_len <= per_win_budget or len(win_indices) < 3:
                                win_indices.append(cand)
                                win_chars += c_len
                                added = True
                    if not added:
                        break
                    step += 1
                picked_idx.update(win_indices)

        parts.append("【全章连续场景窗口节选（保留首尾、全部小标题及中段连续对话/叙事）】")

        def _snippet(text, cap=4000):
            return text[:cap] + ("…" if len(text) > cap else "")

        ordered = sorted(picked_idx)
        prev_idx = None
        pos = 0
        gap_markers = 0
        while pos < len(ordered):
            idx = ordered[pos]
            if prev_idx is not None and idx > prev_idx + 1:
                gap = idx - prev_idx - 1
                # OCR 碎块章可能有几百个断点；缺口标记本身会吃掉预算，限流。
                if gap_markers < 60:
                    parts.append(
                        f"……（略去 {body_semantic[prev_idx + 1][0]}–{body_semantic[idx - 1][0]} 共 {gap} 段）……"
                    )
                    gap_markers += 1
            # 连续短碎片（戏剧台词/诗歌行/OCR 断行）合并展示，保留真实块号范围。
            run = [idx]
            nxt = pos + 1
            while nxt < len(ordered) and ordered[nxt] == run[-1] + 1:
                cand = ordered[nxt]
                cand_txt = body_semantic[cand][2]
                if body_semantic[cand][1] == "heading" or len(cand_txt) > 40:
                    break
                run.append(cand)
                nxt += 1
            if len(run) >= 3 and sum(len(body_semantic[k][2]) for k in run) / len(run) < 25:
                joined = " ".join(body_semantic[k][2] for k in run)
                parts.append(f"[{body_semantic[run[0]][0]}–{body_semantic[run[-1]][0]}] {_snippet(joined)}")
                prev_idx = run[-1]
                pos = nxt
                continue
            bid, _, txt = body_semantic[idx]
            parts.append(f"[{bid}] {_snippet(txt)}")
            prev_idx = idx
            pos += 1
        _append_footnotes(parts, min(fn_budget, int(budget * 0.15)))
        text = "\n".join(parts)
        if len(text) > int(budget * 1.15):
            parts = [line for line in parts if not line.startswith("……（略去")]
            text = "\n".join(parts)
        return text, len(body_semantic), True

    def _chapter_tool_cache_key(self, read_type, action, blueprint):
        key_part = blueprint if action == "diagram" and blueprint else action
        return f"{read_type or 'social'}_{action}_{key_part}"

    def cached_chapter_tool(self, uid, n, *, action, blueprint="", read_type=""):
        """若命中未过期的全章缓存则返回缓存条目，否则返回 None。"""
        book = self.library.book(uid)
        raw = self.library.read_chapter(uid, n)
        if not book or not raw:
            return None
        profile = book_types.resolve_read_profile(book.get("subjects"), title=book.get("title") or "")
        effective_rt = str(read_type or profile.get("read_type") or "").strip()
        effective_bp = str(blueprint or "").strip()
        if action == "diagram" and not effective_bp and profile.get("blueprints"):
            effective_bp = profile["blueprints"][0]["blueprint"]
        key = self._chapter_tool_cache_key(effective_rt, action, effective_bp)
        cached = self.store.chapter_tool(uid, n, key, source_sha=raw.get("source_sha256") or "")
        if isinstance(cached, dict) and not cached.get("stale"):
            if action == "compare_context" and cached.get("recall_meta") is None:
                return None
            return dict(cached, cached=True, scope="chapter")
        return None

    def cached_chapter_tools(self, uid, n):
        """返回当前章节未过期的全章工具缓存键列表，找不到章节返回 None。"""
        book = self.library.book(uid)
        raw = self.library.read_chapter(uid, n)
        if not book or not raw:
            return None
        source_sha = raw.get("source_sha256") or ""
        return {
            "uid": uid,
            "n": "%02d" % int(n),
            "cached_tools": self.store.list_chapter_tools(uid, n, source_sha=source_sha),
        }

    def companion(self, uid, n):
        """返回当前章节的三态伴读数据（读前/读中/读后），无精编文件时 companion 为 None。"""
        book = self.library.book(uid)
        raw = self.library.read_chapter(uid, n)
        if not book or not raw:
            return None
        source_sha = raw.get("source_sha256") or ""
        comp_doc = self.store.companion(uid, n, source_sha=source_sha)
        zh_doc = self.store.zh_hans(uid, n, source_sha=source_sha)
        if (
            isinstance(comp_doc, dict)
            and comp_doc.get("source_text_mode") != "zh_hans"
            and isinstance(zh_doc, dict)
            and zh_doc.get("status") == "ready"
            and not zh_doc.get("stale")
            and zh_doc.get("method") == "opencc"
            and zh_hans.opencc_available()
        ):
            comp_doc = zh_hans.map_doc_opencc(comp_doc)
        return {
            "uid": uid,
            "n": "%02d" % int(n),
            "companion": comp_doc,
        }

    def generate_companion(self, uid, n, *, force=False, model=None, effort="medium", read_type="", sub_kind=""):
        """生成并缓存当前章节的三态伴读稿（读前/读中/读后）。"""
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")
        blocks = raw["blocks"]
        source_sha = raw.get("source_sha256") or ""
        eff_blocks, text_mode = self._blocks_for_model(uid, n, blocks, source_sha, prefer_zh=True)

        if not force:
            cached = self.store.companion(uid, n, source_sha=source_sha)
            if cached and not cached.get("stale"):
                return dict(cached, cached=True)

        self._require_model_client()
        profile = book_types.resolve_read_profile(book.get("subjects"), title=book.get("title") or "")
        effective_rt = str(read_type or profile.get("read_type") or "").strip()
        effective_sub = str(sub_kind or profile.get("sub_kind") or "").strip()
        requested_model = str(model or getattr(self.client, "model", None) or DEFAULT_MODEL).strip()
        requested_effort = str(effort or "medium").strip().lower()
        op_id = f"op-{uuid.uuid4().hex[:10]}"
        started = time.perf_counter()
        log_dir = os.path.join(self.store.base, "logs")
        try:
            with events.job_scope(log_dir, op_id):
                try:
                    payload = companion_gen.generate_companion(
                        self.client,
                        book,
                        dict(chapter, source_sha256=source_sha),
                        eff_blocks,
                        model=requested_model,
                        effort=requested_effort,
                        read_type=effective_rt,
                        sub_kind=effective_sub,
                    )
                except Exception as exc:
                    events.record_exception(exc, layer="companion")
                    raise
        except Exception as exc:
            self.store.append_op(
                {
                    "id": op_id,
                    "uid": uid,
                    "n": int(n),
                    "book_title": book.get("title") or "",
                    "chapter_title": chapter.get("title") or "",
                    "action": "companion",
                    "block_ids": [],
                    "status": "error",
                    "model": requested_model,
                    "tokens": 0,
                    "elapsed_ms": _elapsed_ms(started),
                    "summary": chapter.get("title") or "",
                    "error": str(exc),
                }
            )
            raise

        payload["source_text_mode"] = text_mode
        self.store.save_companion(uid, n, payload)
        self.store.append_op(
            {
                "id": op_id,
                "uid": uid,
                "n": int(n),
                "book_title": book.get("title") or "",
                "chapter_title": chapter.get("title") or "",
                "action": "companion",
                "block_ids": [],
                "status": "ok",
                "model": payload.get("model") or requested_model,
                "tokens": _usage_tokens(payload.get("usage") or {}),
                "elapsed_ms": payload.get("elapsed_ms") or _elapsed_ms(started),
                "summary": "三态伴读 · " + (chapter.get("title") or ""),
                "error": "",
            }
        )
        return dict(payload, cached=False)

    def assist(
        self,
        uid,
        n,
        action,
        *,
        block_ids=None,
        selected_text="",
        question="",
        blueprint="",
        read_type="",
        sub_kind="",
        scope=None,
        force=False,
        model=None,
        effort=None,
        on_delta=None,
    ):
        action = str(action or "").strip().lower()
        if action not in ALL_ASSIST_ACTIONS:
            raise ValueError("action 必须是 %s" % "/".join(ALL_ASSIST_ACTIONS))
        effective_scope = str(scope or "").strip().lower()
        if effective_scope and effective_scope not in ("selection", "chapter"):
            raise ValueError("scope 必须是 selection 或 chapter")
        if not effective_scope:
            effective_scope = "selection"

        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")

        blocks = raw["blocks"]
        source_sha = raw.get("source_sha256") or ""
        valid_ids = {b.get("id") for b in blocks if b.get("id")}
        clean_blocks = [str(bid).strip() for bid in (block_ids or []) if str(bid).strip()]
        invalid = [bid for bid in clean_blocks if bid not in valid_ids]
        if invalid:
            raise ValueError("block_ids 引用了不存在的段落：" + ", ".join(invalid))
        clean_text = str(selected_text or "").strip()
        clean_q = str(question or "").strip()

        profile = book_types.resolve_read_profile(book.get("subjects"), title=book.get("title") or "")
        effective_rt = str(read_type or profile.get("read_type") or "").strip()
        effective_sub = str(sub_kind or profile.get("sub_kind") or "").strip()
        effective_bp = str(blueprint or "").strip()
        if action == "diagram" and not effective_bp:
            bps = profile.get("blueprints") or []
            if bps:
                effective_bp = bps[0]["blueprint"]

        if effective_scope == "chapter":
            clean_blocks = []
            if not force and not clean_q:
                cache_key = self._chapter_tool_cache_key(effective_rt, action, effective_bp)
                cached = self.store.chapter_tool(uid, n, cache_key, source_sha=source_sha)
                if (
                    isinstance(cached, dict)
                    and not cached.get("stale")
                    and action == "compare_context"
                    and cached.get("recall_meta") is None
                ):
                    cached = None
                if isinstance(cached, dict) and not cached.get("stale"):
                    out = dict(cached, cached=True, scope="chapter")
                    out["cached_tools"] = self.store.list_chapter_tools(uid, n, source_sha=source_sha)
                    return out
            if not blocks:
                raise ValueError("本章暂无可用正文块")
        else:
            if not clean_text and clean_blocks:
                blk_map = {b.get("id"): b for b in blocks if b.get("id")}
                clean_text = "\n\n".join(
                    _block_preview_text(blk_map[bid]) for bid in clean_blocks if bid in blk_map
                ).strip()
            if not clean_text and not clean_q:
                raise ValueError("请先选中一段正文，或输入具体问题")

        self._require_model_client()
        requested_model = str(model or getattr(self.client, "model", None) or DEFAULT_MODEL).strip()
        requested_effort = str(effort or getattr(self.client, "effort", None) or DEFAULT_EFFORT).strip().lower()
        eff_blocks, _text_mode = self._blocks_for_model(uid, n, blocks, source_sha, prefer_zh=(action != "translate"))

        sampled = False
        if effective_scope == "chapter":
            context_text, covered_blocks, sampled = self._chapter_scope_context(
                uid, n, eff_blocks, source_sha=source_sha
            )
            ch_label = f"《{book.get('title') or ''}》「{chapter.get('title') or ''}」"
            prompt_text = clean_q or f"请围绕{ch_label}整章内容提取核心结构。"
        else:
            context_text = self._context_for_blocks(eff_blocks, clean_blocks)
            covered_blocks = len(clean_blocks)
            blk_map = {b.get("id"): b for b in eff_blocks if b.get("id")}
            if len(clean_blocks) > 1:
                labeled = [
                    f"[{bid}] {_block_preview_text(blk_map[bid])}"
                    for bid in clean_blocks
                    if bid in blk_map and _block_preview_text(blk_map[bid])
                ]
                prompt_text = "\n\n".join(labeled) if labeled else clean_text
            elif action != "translate" and not str(selected_text or "").strip() and clean_blocks:
                prompt_text = (
                    "\n\n".join(_block_preview_text(blk_map[bid]) for bid in clean_blocks if bid in blk_map).strip()
                    or clean_text
                )
            else:
                prompt_text = clean_text

        recall_info = None
        external_context = ""
        external_empty = False
        external_reason = ""
        recall_sources = []
        if action == "compare_context":
            cur_companion = self.store.companion(uid, n, source_sha=source_sha)
            cur_cmap = self.store.chapter_map(uid, n, source_sha=source_sha)
            queries = corpus_recall.extract_chapter_queries(
                chapter,
                companion=cur_companion,
                chapter_map=cur_cmap,
                question=clean_q or (clean_text[:80] if effective_scope != "chapter" else ""),
                read_type=effective_rt,
            )
            recall_info = corpus_recall.recall_other_books(
                self.root,
                exclude_uid=uid,
                query_terms=queries,
                preferred_read_type=effective_rt,
                limit_books=5,
            )
            raw_hits = recall_info.get("hits") or []
            if raw_hits:
                external_context = corpus_recall.format_recall_context(raw_hits)
                for hit in raw_hits:
                    h_uid = hit.get("uid") or ""
                    h_path = hit.get("path") or ""
                    h_file = os.path.basename(h_path) if h_path else ""
                    href = ""
                    if h_uid and h_file:
                        try:
                            for ch_item in self.library.chapters(h_uid) or []:
                                if h_file == ch_item.get("file") or h_file in (ch_item.get("source_files") or ()):
                                    href = f"/chapter/{h_uid}/{int(ch_item['n']):02d}"
                                    break
                        except Exception:
                            href = ""
                    recall_sources.append(
                        {
                            "uid": h_uid,
                            "title": hit.get("title") or h_uid,
                            "author": hit.get("author") or "",
                            "subject": hit.get("subject") or "",
                            "path": h_path,
                            "line": hit.get("line") or 0,
                            "matched_queries": hit.get("matched_queries") or [],
                            "excerpt": hit.get("excerpt") or "",
                            "href": href,
                        }
                    )
            else:
                external_empty = True
                external_reason = recall_info.get("reason") or "本地书库未命中相关他书段落"

        is_structured = action == "diagram" or action in EXTENSION_ACTIONS
        messages = _assist_prompts(
            action,
            book=book,
            chapter=chapter,
            selected_text=prompt_text,
            block_ids=clean_blocks,
            context_text=context_text,
            question=clean_q,
            blueprint=effective_bp,
            read_type=effective_rt,
            sub_kind=effective_sub,
            scope=effective_scope,
            covered_blocks=covered_blocks,
            sampled=sampled,
            external_context=external_context,
            external_empty=external_empty,
            external_reason=external_reason,
        )

        op_id = f"op-{uuid.uuid4().hex[:10]}"
        started = time.perf_counter()
        log_dir = os.path.join(self.store.base, "logs")
        try:
            with events.job_scope(log_dir, op_id):
                try:
                    # diagram 与结构化扩展需要严格 JSON，不直接向正文流推送原始 JSON 字符。
                    raw_content, usage = self.client.complete(
                        messages,
                        model=requested_model,
                        effort=requested_effort,
                        json_mode=is_structured,
                        on_delta=None if is_structured else on_delta,
                    )
                except Exception as exc:
                    events.record_exception(exc, layer=action)
                    raise
        except Exception as exc:
            self.store.append_op(
                {
                    "id": op_id,
                    "uid": uid,
                    "n": int(n),
                    "book_title": book.get("title") or "",
                    "chapter_title": chapter.get("title") or "",
                    "action": action,
                    "block_ids": clean_blocks,
                    "status": "error",
                    "model": requested_model,
                    "tokens": 0,
                    "elapsed_ms": _elapsed_ms(started),
                    "summary": (clean_q or clean_text or "全章分析")[:120],
                    "error": str(exc),
                }
            )
            raise

        elapsed_ms = _elapsed_ms(started)
        tokens = _usage_tokens(usage)
        diagram_html = ""
        figure = None
        content = str(raw_content or "").strip()
        default_anchor = (
            [b["id"] for b in blocks if b.get("id") and b.get("kind") != "footnote"][:1]
            or [b["id"] for b in blocks[:1] if b.get("id")]
            if effective_scope == "chapter"
            else clean_blocks
        )
        if action == "diagram":
            parsed = diagram_audit.parse_json_payload(content)
            if isinstance(parsed, dict) and (parsed.get("data") or parsed.get("items")):
                audited = diagram_audit.audit_blueprint_payload(
                    parsed,
                    valid_ids,
                    fallback_block_ids=default_anchor,
                    requested_blueprint=effective_bp,
                    requested_action=action,
                )
                figure = audited
                diagram_html = diagrams.render_assist_figure(audited)
                content = str(audited.get("summary") or "").strip()
            else:
                figure = None
                diagram_html = ""
        elif action in EXTENSION_ACTIONS:
            ext_bp = diagram_audit.EXTENSION_PROMPT_SPECS[action]["blueprint"]
            audited = diagram_audit.audit_blueprint_payload(
                content,
                valid_ids,
                fallback_block_ids=default_anchor,
                requested_blueprint=ext_bp,
                requested_action=action,
            )
            figure = audited
            diagram_html = diagrams.render_assist_figure(audited)
            content = str(audited.get("summary") or "").strip()

        summary_prefix = "全章 · " if effective_scope == "chapter" else ""
        summary_base = (clean_q or clean_text or chapter.get("title") or "").replace("\n", " ")[:90]
        summary = summary_prefix + summary_base
        if diagram_html and isinstance(figure, dict) and figure.get("caption"):
            summary = f"{summary_prefix}{figure['caption']}（{summary_base[:42]}）"
        op = self.store.append_op(
            {
                "id": op_id,
                "uid": uid,
                "n": int(n),
                "book_title": book.get("title") or "",
                "chapter_title": chapter.get("title") or "",
                "action": action,
                "block_ids": clean_blocks,
                "status": "ok",
                "model": requested_model,
                "tokens": tokens,
                "elapsed_ms": elapsed_ms,
                "summary": summary,
            }
        )
        result = {
            "id": op_id,
            "uid": uid,
            "n": "%02d" % int(n),
            "source_sha256": source_sha,
            "scope": effective_scope,
            "covered_blocks": covered_blocks,
            "sampled": sampled,
            "cached": False,
            "action": action,
            "action_label": ACTION_LABELS.get(action, action),
            "blueprint": (figure or {}).get("blueprint") or effective_bp,
            "block_ids": clean_blocks,
            "selected_text": clean_text,
            "question": clean_q,
            "content": content,
            "diagram_html": diagram_html,
            "figure": figure,
            "sources": recall_sources,
            "recall_meta": (
                {
                    "available": bool(recall_info.get("available")),
                    "queries": list(recall_info.get("queries") or []),
                    "reason": str(recall_info.get("reason") or ""),
                    "hit_count": len(recall_sources),
                    "filtered_out": int(recall_info.get("filtered_out") or 0),
                }
                if recall_info is not None
                else None
            ),
            "model": requested_model,
            "usage": usage or {},
            "tokens": tokens,
            "elapsed_ms": elapsed_ms,
            "op": op,
        }
        if effective_scope == "chapter" and not clean_q and figure is not None:
            cache_key = self._chapter_tool_cache_key(effective_rt, action, effective_bp)
            self.store.save_chapter_tool(uid, n, cache_key, result)
        result["cached_tools"] = self.store.list_chapter_tools(uid, n, source_sha=source_sha)
        return result

    # ---- 旁批钉住 / 删除 ---------------------------------------------
    def pin_assist_note(self, uid, n, payload):
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")
        valid_ids = {b.get("id") for b in raw["blocks"] if b.get("id")}
        saved = self.store.pin_assist_note(
            uid,
            n,
            payload,
            source_sha=raw.get("source_sha256") or "",
            valid_block_ids=valid_ids,
        )
        pin_summary = saved.get("title") or saved.get("content", "")
        pin_summary = pin_summary.replace("**", "").replace("`", "").replace("\n", " ").strip()[:80]
        self.store.append_op(
            {
                "uid": uid,
                "n": int(n),
                "book_title": book.get("title") or "",
                "chapter_title": chapter.get("title") or "",
                "action": "pin",
                "block_ids": saved["block_ids"],
                "status": "ok",
                "summary": pin_summary,
            }
        )
        return saved

    def unpin_assist_note(self, uid, n, note_id):
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")
        removed = self.store.unpin_assist_note(uid, n, note_id, source_sha=raw.get("source_sha256") or "")
        if removed is None:
            return None
        unpin_summary = removed.get("title") or removed.get("content", "")
        unpin_summary = unpin_summary.replace("**", "").replace("`", "").replace("\n", " ").strip()[:80]
        self.store.append_op(
            {
                "uid": uid,
                "n": int(n),
                "book_title": book.get("title") or "",
                "chapter_title": chapter.get("title") or "",
                "action": "unpin",
                "block_ids": removed.get("block_ids") or [],
                "status": "ok",
                "summary": unpin_summary,
            }
        )
        return {"ok": True, "deleted": note_id}

    # ---- 全章知识地图（POST /api/chapter-map/<uid>/<n>） ---------------
    def generate_chapter_map(self, uid, n, *, force=False, model=None, effort=None):
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")
        blocks = raw["blocks"]
        source_sha = raw.get("source_sha256") or ""

        plans = chapmap.plan_chunks(blocks, 18000, 100)
        cap_gate = evaluate(blocks, plans)
        cap_gate.raise_if_blocked()

        if not force:
            cached = self.store.chapter_map(uid, n, source_sha=source_sha)
            if cached and not cached.get("stale") and cached.get("supported", True):
                return dict(cached, cached=True)
            short_gate = chapter_map_gate(blocks)
            if not short_gate["supported"]:
                return {
                    "schema": 1,
                    "uid": uid,
                    "n": "%02d" % int(n),
                    "source_sha256": source_sha,
                    "supported": False,
                    "can_force": True,
                    "reason": short_gate["reason"],
                    "stats": short_gate["stats"],
                }

        self._require_model_client()
        eff_blocks, text_mode = self._blocks_for_model(uid, n, blocks, source_sha, prefer_zh=True)
        requested_model = str(model or getattr(self.client, "model", None) or DEFAULT_MODEL).strip()
        requested_effort = str(effort or getattr(self.client, "effort", None) or DEFAULT_EFFORT).strip().lower()
        op_id = f"op-{uuid.uuid4().hex[:10]}"
        started = time.perf_counter()
        log_dir = os.path.join(self.store.base, "logs")
        cache_dir = self.store.chapter_map_cache_dir(uid, n)
        try:
            with events.job_scope(log_dir, op_id):
                try:
                    model_doc, meta = chapmap.generate_chapter_model(
                        self.client,
                        book,
                        dict(chapter, source_sha256=source_sha),
                        eff_blocks,
                        model=requested_model,
                        effort=requested_effort,
                        cache_dir=cache_dir,
                        refresh=bool(force),
                    )
                except Exception as exc:
                    events.record_exception(exc, layer="chapter_map")
                    raise
        except Exception as exc:
            self.store.append_op(
                {
                    "id": op_id,
                    "uid": uid,
                    "n": int(n),
                    "book_title": book.get("title") or "",
                    "chapter_title": chapter.get("title") or "",
                    "action": "chapter_map",
                    "block_ids": [],
                    "status": "error",
                    "model": requested_model,
                    "tokens": 0,
                    "elapsed_ms": _elapsed_ms(started),
                    "summary": chapter.get("title") or "",
                    "error": str(exc),
                }
            )
            raise

        elapsed_ms = _elapsed_ms(started)
        usage = meta.get("usage") or {}
        tokens = _usage_tokens(usage)
        view = _summarize_chapter_map(model_doc, blocks)
        payload = {
            "schema": 1,
            "uid": uid,
            "n": "%02d" % int(n),
            "source_sha256": source_sha,
            "source_text_mode": text_mode,
            "supported": True,
            "forced": bool(force),
            "generated_at": _now_iso(),
            "model": meta.get("model") or requested_model,
            "usage": usage,
            "elapsed_ms": elapsed_ms,
            **view,
        }
        self.store.save_chapter_map(uid, n, payload)
        self.store.append_op(
            {
                "id": op_id,
                "uid": uid,
                "n": int(n),
                "book_title": book.get("title") or "",
                "chapter_title": chapter.get("title") or "",
                "action": "chapter_map",
                "block_ids": [],
                "status": "ok",
                "model": payload["model"],
                "tokens": tokens,
                "elapsed_ms": elapsed_ms,
                "summary": f"{view['stats']['sections']} 节 · {view['stats']['terms']} 术语",
            }
        )
        return payload

    # ---- 阅读进度与历史（/api/reading-progress, /api/reading-history） -
    def update_reading_progress(self, uid, *, action="touch", chapter_n=None, block_id="", status=""):
        book = self.library.book(uid)
        if not book:
            raise FileNotFoundError("没有这本书")
        act = str(action or "touch").strip().lower()
        if act == "status":
            st = str(status or "").strip().lower()
            if st not in ("reading", "finished", "unread"):
                raise ValueError("status 必须是 reading、finished 或 unread")
            n_val = None
            if chapter_n is not None and str(chapter_n).strip() != "":
                if isinstance(chapter_n, bool):
                    raise ValueError("章号必须是整数")
                n_val = int(chapter_n)
            entry = self.store.set_reading_status(
                uid, st, chapter_n=n_val, total_chapters=int(book.get("chapters") or 0)
            )
        elif act == "touch":
            if chapter_n is None or isinstance(chapter_n, bool) or str(chapter_n).strip() == "":
                raise ValueError("请提供正整数章号")
            n_int = int(chapter_n)
            if n_int <= 0:
                raise ValueError("章号必须是正整数")
            if not self.library.chapter(uid, n_int):
                raise FileNotFoundError("没有这一章")
            entry = self.store.touch_reading_progress(uid, n_int, block_id=block_id)
        else:
            raise ValueError("action 必须是 touch 或 status")
        return {"ok": True, "uid": uid, "progress": entry}

    def reading_history(self):
        progress_map = self.store.reading_progress()
        zh_all = self.store.zh_hans_all_summaries()
        zh_titles = zh_all.get("titles") or {}
        books_by_uid = {b["uid"]: b for b in self.library.books()}
        current_ym = _now_iso()[:7]
        items = []
        for uid, prog in progress_map.items():
            book = books_by_uid.get(uid)
            if not book:
                continue
            status = str(prog.get("status") or "")
            if status not in ("reading", "finished"):
                continue
            last_ch = int(prog.get("last_chapter") or 0)
            ch_meta = self.library.chapter(uid, last_ch) if last_ch > 0 else None
            last_chapter_title = str(ch_meta.get("title") or "") if ch_meta else ""
            read_chapters = list(prog.get("read_chapters") or [])
            last_read_at = str(prog.get("last_read_at") or "")
            finished_at = str(prog.get("finished_at") or "")
            sort_ts = finished_at if (status == "finished" and finished_at) else last_read_at
            items.append(
                {
                    "uid": uid,
                    "title": book.get("title") or "",
                    "zh_title": str(zh_titles.get(uid) or ""),
                    "author": book.get("author") or "",
                    "subject": book.get("subject") or "未分类",
                    "chapters": int(book.get("chapters") or 0),
                    "chars": int(book.get("chars") or 0),
                    "status": status,
                    "last_chapter": last_ch,
                    "last_chapter_title": last_chapter_title,
                    "last_block_id": str(prog.get("last_block_id") or ""),
                    "read_chapters": read_chapters,
                    "read_chapters_count": len(read_chapters),
                    "started_at": str(prog.get("started_at") or ""),
                    "last_read_at": last_read_at,
                    "finished_at": finished_at,
                    "sort_ts": sort_ts,
                }
            )
        items.sort(key=lambda item: item["uid"])
        items.sort(key=lambda item: (item["sort_ts"], item["last_read_at"]), reverse=True)
        finished_books = sum(1 for item in items if item["status"] == "finished")
        reading_books = sum(1 for item in items if item["status"] == "reading")
        finished_this_month = sum(
            1 for item in items if item["status"] == "finished" and item["finished_at"][:7] == current_ym
        )
        return {
            "summary": {
                "finished_books": finished_books,
                "reading_books": reading_books,
                "total_books": len(items),
                "total_read_chapters": sum(item["read_chapters_count"] for item in items),
                "finished_this_month": finished_this_month,
            },
            "items": items,
        }

    # ---- 操作日志查询（GET /api/records） ----------------------------
    def records(self, *, uid=None, action=None, status=None, limit=300):
        logs = self.store.ops_logs(limit=limit, uid=uid, action=action, status=status)
        chapter_map = {}
        ok_count = 0
        err_count = 0
        pin_count = 0
        map_count = 0
        assist_count = 0
        for item in logs:
            act = item.get("action") or ""
            st = item.get("status") or "ok"
            if st == "error":
                err_count += 1
            else:
                ok_count += 1
            if act in ("pin", "unpin"):
                pin_count += 1
            elif act == "chapter_map":
                map_count += 1
            elif act in ALL_ASSIST_ACTIONS:
                assist_count += 1

            key = (item.get("uid") or "", item.get("n") or "")
            if key[0] and key[1]:
                bucket = chapter_map.setdefault(
                    key,
                    {
                        "uid": key[0],
                        "n": key[1],
                        "book_title": item.get("book_title") or "",
                        "chapter_title": item.get("chapter_title") or "",
                        "ops": 0,
                        "last_ts": item.get("ts") or "",
                        "actions": [],
                    },
                )
                bucket["ops"] += 1
                if act and act not in bucket["actions"]:
                    bucket["actions"].append(act)

        chapters = sorted(chapter_map.values(), key=lambda c: c.get("last_ts") or "", reverse=True)
        for ch in chapters:
            notes = self.store.assist_notes(ch["uid"], int(ch["n"]))
            cmap = self.store.chapter_map(ch["uid"], int(ch["n"]))
            ch["note_count"] = len(notes)
            ch["has_map"] = bool(cmap and cmap.get("supported", True))
            if not ch["book_title"]:
                bk = self.library.book(ch["uid"])
                ch["book_title"] = (bk or {}).get("title") or ch["uid"]
            if not ch["chapter_title"]:
                meta = self.library.chapter(ch["uid"], int(ch["n"]))
                ch["chapter_title"] = (meta or {}).get("title") or f"第 {ch['n']} 章"

        return {
            "logs": logs,
            "chapters": chapters,
            "summary": {
                "total": len(logs),
                "ok": ok_count,
                "error": err_count,
                "assist": assist_count,
                "chapter_map": map_count,
                "pin": pin_count,
                "chapters": len(chapters),
            },
        }

    # ---- 繁转简（OpenCC tw2sp）与外文 LLM 翻译 -----------------------
    def convert_chapter_zh_hans(
        self,
        uid,
        n,
        *,
        mode="auto",
        force=False,
        model=None,
        effort=None,
        on_event=None,
        cancel_event=None,
    ):
        book = self.library.book(uid)
        chapter = self.library.chapter(uid, n)
        raw = self.library.read_chapter(uid, n)
        if not book or not chapter or not raw:
            raise FileNotFoundError("找不到章节")
        n_int = int(n)
        source_sha = raw.get("source_sha256") or ""
        blocks = [dict(b) for b in (raw["blocks"] or [])]
        footnotes.enrich_cross_file_footnotes(
            blocks,
            self.library.chapters(uid),
            n_int,
            raw.get("source_files") or (),
            chapter_reader=lambda target_n: self.library.read_chapter(uid, target_n),
            source_title=chapter.get("title") or "",
        )

        req_mode = str(mode or "auto").strip().lower()
        if req_mode not in ("auto", "opencc", "llm"):
            raise ValueError("mode 必须是 auto、opencc 或 llm")

        lang = zh_hans.detect_blocks_language(blocks)["language"]
        if req_mode == "auto":
            if lang == "zh-Hant":
                eff_mode = "opencc"
            elif lang == "foreign":
                eff_mode = "llm"
            else:
                meta = self.store.zh_hans_meta(uid) or {}
                meta_lang = str(meta.get("language") or "")
                eff_mode = "opencc" if meta_lang == "zh-Hant" else ("llm" if meta_lang == "foreign" else "none")
        else:
            eff_mode = req_mode

        if eff_mode == "none":
            return {
                "uid": uid,
                "n": "%02d" % n_int,
                "language": lang,
                "method": "none",
                "status": "skipped",
                "done_blocks": 0,
                "total_blocks": 0,
                "blocks": {},
                "reason": "本章已是简体中文",
            }

        existing = self.store.zh_hans(uid, n_int, source_sha=source_sha)
        if (
            not force
            and isinstance(existing, dict)
            and not existing.get("stale")
            and existing.get("status") == "ready"
            and existing.get("method") == eff_mode
        ):
            return dict(existing, cached=True, running=False)

        acquired_ev = self.zh_jobs.acquire_chapter(uid, n_int)
        if acquired_ev is None:
            return {
                "uid": uid,
                "n": "%02d" % n_int,
                "status": "running",
                "already_running": True,
                "running": True,
            }
        eff_cancel = cancel_event or acquired_ev

        op_id = f"op-{uuid.uuid4().hex[:10]}"
        started = time.perf_counter()
        try:
            if eff_mode == "opencc":
                if not zh_hans.opencc_available():
                    raise RuntimeError("本机未安装 opencc 命令行工具")
                if on_event is not None:
                    on_event("start", {"uid": uid, "n": "%02d" % n_int, "method": "opencc", "language": lang})
                doc = zh_hans.convert_chapter_opencc(book, chapter, blocks, source_sha=source_sha)
                self.store.save_zh_hans(uid, n_int, doc)
                self.store.append_op(
                    {
                        "id": op_id,
                        "uid": uid,
                        "n": n_int,
                        "book_title": book.get("title") or "",
                        "chapter_title": chapter.get("title") or "",
                        "action": "zh_hans",
                        "block_ids": [],
                        "status": "ok",
                        "model": "opencc:tw2sp",
                        "tokens": 0,
                        "elapsed_ms": _elapsed_ms(started),
                        "summary": f"OpenCC tw2sp · {doc['done_blocks']} 块",
                    }
                )
                return dict(doc, cached=False, running=False, language=lang)

            # LLM 翻译模式
            self._require_model_client()
            requested_model = str(model or getattr(self.client, "model", None) or DEFAULT_MODEL).strip()
            requested_effort = str(effort or zh_hans.LLM_DEFAULT_EFFORT).strip().lower()
            resume_doc = (
                existing
                if (
                    not force
                    and isinstance(existing, dict)
                    and not existing.get("stale")
                    and existing.get("method") == "llm"
                )
                else None
            )
            profile = book_types.resolve_read_profile(book.get("subjects"), title=book.get("title") or "")
            if on_event is not None:
                on_event(
                    "start",
                    {
                        "uid": uid,
                        "n": "%02d" % n_int,
                        "method": "llm",
                        "model": requested_model,
                        "language": lang,
                    },
                )
            doc = zh_hans.translate_chapter_llm(
                self.client,
                book,
                chapter,
                blocks,
                store=self.store,
                uid=uid,
                n=n_int,
                source_sha=source_sha,
                existing_doc=resume_doc,
                reading_profile=profile,
                model=requested_model,
                effort=requested_effort,
                cancel_event=eff_cancel,
                on_event=on_event,
            )
            self.store.append_op(
                {
                    "id": op_id,
                    "uid": uid,
                    "n": n_int,
                    "book_title": book.get("title") or "",
                    "chapter_title": chapter.get("title") or "",
                    "action": "zh_hans",
                    "block_ids": [],
                    "status": "ok" if doc.get("status") == "ready" else "error",
                    "model": requested_model,
                    "tokens": 0,
                    "elapsed_ms": _elapsed_ms(started),
                    "summary": f"LLM 翻译 · {doc['done_blocks']}/{doc['total_blocks']} 块",
                }
            )
            return dict(doc, cached=False, running=False, language=lang)
        except Exception as exc:
            self.store.append_op(
                {
                    "id": op_id,
                    "uid": uid,
                    "n": n_int,
                    "book_title": book.get("title") or "",
                    "chapter_title": chapter.get("title") or "",
                    "action": "zh_hans",
                    "block_ids": [],
                    "status": "error",
                    "model": str(model or eff_mode),
                    "tokens": 0,
                    "elapsed_ms": _elapsed_ms(started),
                    "summary": chapter.get("title") or "",
                    "error": str(exc),
                }
            )
            raise
        finally:
            self.zh_jobs.release_chapter(uid, n_int)

    def cancel_chapter_zh_hans(self, uid, n, *, clear=False):
        if not self.library.book(uid) or not self.library.chapter(uid, n):
            raise FileNotFoundError("找不到章节")
        n_int = int(n)
        cancelled = self.zh_jobs.cancel_chapter(uid, n_int)
        cleared = self.store.delete_zh_hans(uid, n_int) if clear else False
        return {"ok": True, "uid": uid, "n": "%02d" % n_int, "cancelled": cancelled, "cleared": cleared}

    def estimate_book_zh_hans(self, uid):
        return self.zh_jobs.estimate_book(self, uid)

    def start_book_zh_hans(self, uid, *, mode="auto", force=False, model=None, effort=None):
        return self.zh_jobs.start_book(self, uid, mode=mode, force=force, model=model, effort=effort)

    def book_zh_hans_status(self, uid):
        if not self.library.book(uid):
            raise FileNotFoundError("找不到书籍")
        return self.zh_jobs.book_status(uid)

    def cancel_book_zh_hans(self, uid):
        if not self.library.book(uid):
            raise FileNotFoundError("找不到书籍")
        return self.zh_jobs.cancel_book(uid)

    def convert_short_text_zh_hans(self, text):
        raw = str(text or "")
        if not raw:
            return ""
        if not zh_hans.opencc_available():
            return raw
        return zh_hans.opencc_convert_text(raw)
