"""阅读工作台持久化：唯一写区 ``工作区/阅读``。

只存轻量产物与阅读进度：
- ``<uid>/ch/<nn>/assist_notes.json``：读者手动钉住的局部旁批
- ``<uid>/ch/<nn>/chapter_map.json``：按需生成的全章知识地图与术语表
- ``reading_progress.json``：每本书的阅读状态、最近章节与已读章列表
- ``ops_log.jsonl``：各章各功能的 append-only 操作日志
"""

from __future__ import annotations

import contextlib
import glob
import json
import os
import re
import threading
import uuid
from datetime import UTC, datetime

from bookcorpus.platform import lock as platform_lock

from .mdparse import BLOCK_VERSION

UID_RE = re.compile(r"^[A-Za-z0-9_-]+$")
OPS_LOG_LIMIT = 500


def _now_iso():
    return datetime.now(UTC).astimezone().isoformat(timespec="seconds")


def _payload_stale(doc, source_sha):
    """缓存载荷是否过期：源文件变了，或块号生成口径（BLOCK_VERSION）变了。"""
    if not source_sha or not isinstance(doc, dict):
        return False
    doc_sha = doc.get("source_sha256") or ""
    if not doc_sha:
        return False
    if doc_sha != source_sha:
        return True
    return doc.get("block_version") != BLOCK_VERSION


def _normalize_progress_entry(uid, raw):
    """规范化单本书的阅读进度记录，返回可安全修改的副本。"""
    data = raw if isinstance(raw, dict) else {}
    status = "finished" if data.get("status") == "finished" else "reading"
    raw_last = data.get("last_chapter")
    try:
        last_chapter = 0 if isinstance(raw_last, bool) or raw_last in (None, "") else max(0, int(raw_last))
    except (TypeError, ValueError):
        last_chapter = 0
    read_set: set[int] = set()
    raw_chapters = data.get("read_chapters")
    if isinstance(raw_chapters, list):
        for item in raw_chapters:
            if isinstance(item, bool):
                continue
            try:
                ch_n = int(item)
            except (TypeError, ValueError):
                continue
            if ch_n > 0:
                read_set.add(ch_n)
    return {
        "uid": uid,
        "status": status,
        "last_chapter": last_chapter,
        "last_block_id": str(data.get("last_block_id") or "").strip(),
        "read_chapters": sorted(read_set),
        "started_at": str(data.get("started_at") or "").strip(),
        "last_read_at": str(data.get("last_read_at") or "").strip(),
        "finished_at": str(data.get("finished_at") or "").strip(),
    }


def _unread_progress(uid):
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


class Store:
    """工作区阅读产物与操作日志读写器（全部原子写或加锁追加）。"""

    def __init__(self, layout):
        self.layout = layout
        self.base = os.path.join(layout.work, "阅读")
        self._op_lock = threading.Lock()

    def _check(self, uid, n):
        if not UID_RE.match(uid or ""):
            raise ValueError("非法 uid")
        n = int(n)
        if n <= 0:
            raise ValueError("非法章号")
        return uid, n

    def pack_dir(self, uid, n):
        uid, n = self._check(uid, n)
        return os.path.join(self.base, uid, "ch", "%02d" % n)

    def _write(self, path, data):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + f".tmp.{uuid.uuid4().hex[:8]}"
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(data)
        os.replace(tmp, path)

    @contextlib.contextmanager
    def _file_lock(self, path):
        """串行化同一目标文件的读-改-写（进程内锁 + 跨进程 flock）。"""
        lock_path = path + ".lock"
        with self._op_lock:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(lock_path, "a+", encoding="utf-8") as lock_fh, platform_lock.lock_fileobj(lock_fh):
                yield

    def _read_json(self, path):
        try:
            with open(path, encoding="utf-8") as fh:
                return json.load(fh)
        except (OSError, json.JSONDecodeError):
            return None

    # ---- 钉住旁批（assist_notes.json） --------------------------------
    def assist_notes_path(self, uid, n):
        return os.path.join(self.pack_dir(uid, n), "assist_notes.json")

    def assist_notes(self, uid, n, source_sha=None):
        doc = self._read_json(self.assist_notes_path(uid, n))
        if not isinstance(doc, dict):
            return []
        notes = doc.get("notes")
        if not isinstance(notes, list):
            return []
        stale = _payload_stale(doc, source_sha)
        out = []
        for item in notes:
            if not isinstance(item, dict) or not item.get("id"):
                continue
            copy = dict(item)
            if stale:
                copy["stale"] = True
            out.append(copy)
        return out

    def save_assist_notes(self, uid, n, notes, *, source_sha=""):
        payload = {
            "schema": 1,
            "uid": uid,
            "n": "%02d" % int(n),
            "source_sha256": source_sha or "",
            "block_version": BLOCK_VERSION,
            "updated_at": _now_iso(),
            "notes": list(notes or []),
        }
        self._write(self.assist_notes_path(uid, n), json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    def pin_assist_note(self, uid, n, note, *, source_sha="", valid_block_ids=None):
        """追加或更新一条按块锚定的旁批，落盘失败不影响已有笔记。"""
        block_ids = [str(bid) for bid in (note.get("block_ids") or []) if str(bid).strip()]
        if not block_ids:
            raise ValueError("旁批必须锚定至少一个正文块")
        if valid_block_ids is not None:
            missing = [bid for bid in block_ids if bid not in valid_block_ids]
            if missing:
                raise ValueError("旁批引用了不存在的正文块：" + ", ".join(missing))
        content = str(note.get("content") or "").strip()
        diagram_html = str(note.get("diagram_html") or "").strip()
        figure = note.get("figure") if isinstance(note.get("figure"), dict) else None
        if not content and not diagram_html and not figure:
            raise ValueError("旁批内容不能为空")

        with self._file_lock(self.assist_notes_path(uid, n)):
            existing = self.assist_notes(uid, n)
            note_id = str(note.get("id") or f"note-{uuid.uuid4().hex[:8]}")
            clean = {
                "id": note_id,
                "action": str(note.get("action") or "explain"),
                "title": str(note.get("title") or "").strip()[:120],
                "block_ids": block_ids,
                "selected_text": str(note.get("selected_text") or "").strip()[:1000],
                "question": str(note.get("question") or "").strip()[:400],
                "content": content,
                "diagram_html": diagram_html,
                "created_at": str(note.get("created_at") or _now_iso()),
                "updated_at": _now_iso(),
            }
            if figure is not None:
                clean["figure"] = figure
            updated = False
            new_notes = []
            for item in existing:
                if item.get("id") == note_id:
                    new_notes.append(clean)
                    updated = True
                else:
                    item.pop("stale", None)
                    new_notes.append(item)
            if not updated:
                new_notes.append(clean)
            self.save_assist_notes(uid, n, new_notes, source_sha=source_sha)
        return clean

    def unpin_assist_note(self, uid, n, note_id, *, source_sha=""):
        with self._file_lock(self.assist_notes_path(uid, n)):
            existing = self.assist_notes(uid, n)
            removed = None
            kept = []
            for item in existing:
                if item.get("id") == note_id and removed is None:
                    removed = item
                else:
                    item.pop("stale", None)
                    kept.append(item)
            if removed is None:
                return None
            self.save_assist_notes(uid, n, kept, source_sha=source_sha)
        return removed

    # ---- 全章知识地图（chapter_map.json） -----------------------------
    def chapter_map_path(self, uid, n):
        return os.path.join(self.pack_dir(uid, n), "chapter_map.json")

    def chapter_map_cache_dir(self, uid, n):
        return os.path.join(self.pack_dir(uid, n), "cache")

    def chapter_map(self, uid, n, source_sha=None):
        doc = self._read_json(self.chapter_map_path(uid, n))
        if not isinstance(doc, dict):
            return None
        if _payload_stale(doc, source_sha):
            copy = dict(doc)
            copy["stale"] = True
            return copy
        return doc

    def save_chapter_map(self, uid, n, payload):
        if isinstance(payload, dict):
            payload = dict(payload)
            payload["block_version"] = BLOCK_VERSION
        self._write(self.chapter_map_path(uid, n), json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    # ---- 三态伴读稿（companion.json） ----------------------------------
    def companion_path(self, uid, n):
        return os.path.join(self.pack_dir(uid, n), "companion.json")

    def companion(self, uid, n, source_sha=None):
        doc = self._read_json(self.companion_path(uid, n))
        if not isinstance(doc, dict):
            return None
        if _payload_stale(doc, source_sha):
            copy = dict(doc)
            copy["stale"] = True
            return copy
        return doc

    def save_companion(self, uid, n, payload):
        if isinstance(payload, dict):
            payload = dict(payload)
            payload["block_version"] = BLOCK_VERSION
        self._write(self.companion_path(uid, n), json.dumps(payload, ensure_ascii=False, indent=2))
        return payload

    # ---- 简体中文转换/翻译（zh_hans.json / meta / glossary） ----------
    def _check_uid(self, uid):
        if not UID_RE.match(uid or ""):
            raise ValueError("非法 uid")
        return uid

    def zh_hans_path(self, uid, n):
        return os.path.join(self.pack_dir(uid, n), "zh_hans.json")

    def zh_hans(self, uid, n, source_sha=None):
        doc = self._read_json(self.zh_hans_path(uid, n))
        if not isinstance(doc, dict):
            return None
        if _payload_stale(doc, source_sha):
            copy = dict(doc)
            copy["stale"] = True
            return copy
        return doc

    def save_zh_hans(self, uid, n, payload):
        if isinstance(payload, dict):
            payload = dict(payload)
            payload["block_version"] = BLOCK_VERSION
        self._write(self.zh_hans_path(uid, n), json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    def delete_zh_hans(self, uid, n):
        path = self.zh_hans_path(uid, n)
        try:
            os.remove(path)
            return True
        except FileNotFoundError:
            return False

    def zh_hans_meta_path(self, uid):
        uid = self._check_uid(uid)
        return os.path.join(self.base, uid, "zh_hans_meta.json")

    def zh_hans_meta(self, uid):
        doc = self._read_json(self.zh_hans_meta_path(uid))
        return doc if isinstance(doc, dict) else None

    def save_zh_hans_meta(self, uid, payload):
        uid = self._check_uid(uid)
        data = dict(payload or {})
        data.setdefault("schema", 1)
        data.setdefault("uid", uid)
        data["updated_at"] = _now_iso()
        self._write(self.zh_hans_meta_path(uid), json.dumps(data, ensure_ascii=False, indent=1))
        return data

    def zh_hans_glossary_path(self, uid):
        uid = self._check_uid(uid)
        return os.path.join(self.base, uid, "zh_hans_glossary.json")

    def zh_hans_glossary(self, uid):
        doc = self._read_json(self.zh_hans_glossary_path(uid))
        if not isinstance(doc, dict):
            return []
        terms = doc.get("terms")
        if not isinstance(terms, list):
            return []
        return [dict(item) for item in terms if isinstance(item, dict) and item.get("src") and item.get("zh")]

    def save_zh_hans_glossary(self, uid, terms):
        uid = self._check_uid(uid)
        path = self.zh_hans_glossary_path(uid)
        payload = {
            "schema": 1,
            "uid": uid,
            "updated_at": _now_iso(),
            "terms": [
                {"src": str(t["src"]).strip(), "zh": str(t["zh"]).strip()}
                for t in (terms or [])
                if isinstance(t, dict) and str(t.get("src") or "").strip() and str(t.get("zh") or "").strip()
            ],
        }
        with self._file_lock(path):
            self._write(path, json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    def zh_hans_book_chapters(self, uid):
        uid = self._check_uid(uid)
        out = {}
        pattern = os.path.join(self.base, uid, "ch", "*", "zh_hans.json")
        for path in sorted(glob.glob(pattern)):
            parts = path.split(os.sep)
            if len(parts) < 3:
                continue
            ch_str = parts[-2]
            doc = self._read_json(path)
            if not isinstance(doc, dict):
                continue
            out[ch_str] = {
                "status": str(doc.get("status") or "idle"),
                "method": str(doc.get("method") or ""),
                "title": str(doc.get("title") or ""),
                "done_blocks": int(doc.get("done_blocks") or 0),
                "total_blocks": int(doc.get("total_blocks") or 0),
            }
        return out

    def zh_hans_all_summaries(self):
        """单趟扫描全库 zh_hans 元数据与章节状态，避免 /api/shelf 逐本 glob。"""
        titles = {}
        for path in glob.glob(os.path.join(self.base, "*", "zh_hans_meta.json")):
            parts = path.split(os.sep)
            if len(parts) < 2:
                continue
            uid = parts[-2]
            doc = self._read_json(path)
            if isinstance(doc, dict) and doc.get("zh_title"):
                titles[uid] = str(doc.get("zh_title") or "")
        chapters_by_uid = {}
        for path in glob.glob(os.path.join(self.base, "*", "ch", "*", "zh_hans.json")):
            parts = path.split(os.sep)
            if len(parts) < 4:
                continue
            uid, ch_str = parts[-4], parts[-2]
            doc = self._read_json(path)
            if not isinstance(doc, dict):
                continue
            chapters_by_uid.setdefault(uid, {})[ch_str] = str(doc.get("status") or "idle")
        return {"titles": titles, "chapters": chapters_by_uid}

    # ---- 全章书型工具缓存（chapter_tools/<key>.json） ------------------
    def chapter_tool_path(self, uid, n, key):
        safe_key = re.sub(r"[^A-Za-z0-9_-]", "_", str(key or "tool")).strip("_") or "tool"
        return os.path.join(self.pack_dir(uid, n), "chapter_tools", f"{safe_key}.json")

    def chapter_tool(self, uid, n, key, source_sha=None):
        doc = self._read_json(self.chapter_tool_path(uid, n, key))
        if not isinstance(doc, dict):
            return None
        if _payload_stale(doc, source_sha):
            copy = dict(doc)
            copy["stale"] = True
            return copy
        return doc

    def save_chapter_tool(self, uid, n, key, payload):
        if isinstance(payload, dict):
            payload = dict(payload)
            payload["block_version"] = BLOCK_VERSION
        self._write(self.chapter_tool_path(uid, n, key), json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    def list_chapter_tools(self, uid, n, source_sha=None):
        """列出当前章节未过期的全章工具缓存键（不含 .json 后缀）。"""
        folder = os.path.join(self.pack_dir(uid, n), "chapter_tools")
        if not os.path.isdir(folder):
            return []
        keys = []
        for path in sorted(glob.glob(os.path.join(folder, "*.json"))):
            doc = self._read_json(path)
            if not isinstance(doc, dict):
                continue
            if _payload_stale(doc, source_sha):
                continue
            keys.append(os.path.splitext(os.path.basename(path))[0])
        return keys

    # ---- 全章活跃度统计（供书架/书页只读计数） -------------------------
    def activity_counts(self):
        """统计每本书已有旁批或知识地图的章数，以及总笔记/地图数。"""
        book_chapters = {}
        total_maps = 0
        total_notes = 0
        for path in glob.glob(os.path.join(self.base, "*", "ch", "*", "chapter_map.json")):
            parts = path.split(os.sep)
            if len(parts) < 4:
                continue
            uid, ch_str = parts[-4], parts[-2]
            doc = self._read_json(path)
            if isinstance(doc, dict) and doc.get("supported", True):
                book_chapters.setdefault(uid, set()).add(ch_str)
                total_maps += 1
        for path in glob.glob(os.path.join(self.base, "*", "ch", "*", "assist_notes.json")):
            parts = path.split(os.sep)
            if len(parts) < 4:
                continue
            uid, ch_str = parts[-4], parts[-2]
            doc = self._read_json(path)
            notes = doc.get("notes") if isinstance(doc, dict) else None
            if isinstance(notes, list) and notes:
                book_chapters.setdefault(uid, set()).add(ch_str)
                total_notes += len(notes)
        return {
            "by_book": {uid: len(chs) for uid, chs in book_chapters.items()},
            "chapters": sum(len(chs) for chs in book_chapters.values()),
            "maps": total_maps,
            "notes": total_notes,
        }

    # ---- 阅读进度与历史（reading_progress.json） -----------------------
    def reading_progress_path(self):
        return os.path.join(self.base, "reading_progress.json")

    def _seed_progress_from_ops(self):
        """从 ops_log.jsonl 按时间正序冷启动推演阅读进度（只读，不落盘）。"""
        path = self.ops_log_path()
        try:
            with open(path, encoding="utf-8") as fh:
                lines = fh.readlines()
        except OSError:
            return {}
        seeded: dict[str, dict] = {}
        chapters_by_uid: dict[str, set[int]] = {}
        for raw in lines:
            raw = raw.strip()
            if not raw:
                continue
            try:
                item = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if not isinstance(item, dict):
                continue
            uid = str(item.get("uid") or "").strip()
            if not UID_RE.match(uid):
                continue
            n_raw = item.get("n")
            if isinstance(n_raw, bool) or n_raw in (None, ""):
                continue
            try:
                n_int = int(n_raw)
            except (TypeError, ValueError):
                continue
            if n_int <= 0:
                continue
            ts = str(item.get("ts") or "").strip()
            if uid not in seeded:
                seeded[uid] = {
                    "uid": uid,
                    "status": "reading",
                    "last_chapter": n_int,
                    "last_block_id": "",
                    "read_chapters": [],
                    "started_at": ts,
                    "last_read_at": ts,
                    "finished_at": "",
                }
                chapters_by_uid[uid] = {n_int}
            else:
                entry = seeded[uid]
                chapters_by_uid[uid].add(n_int)
                entry["last_chapter"] = n_int
                if not entry["started_at"] and ts:
                    entry["started_at"] = ts
                if ts:
                    entry["last_read_at"] = ts
        out = {}
        for uid, entry in seeded.items():
            entry["read_chapters"] = sorted(chapters_by_uid[uid])
            out[uid] = _normalize_progress_entry(uid, entry)
        return out

    def _read_progress_map_from_disk(self):
        doc = self._read_json(self.reading_progress_path())
        if not isinstance(doc, dict):
            return {}
        books = doc.get("books")
        if not isinstance(books, dict):
            return {}
        out = {}
        for uid, raw in books.items():
            uid_s = str(uid or "").strip()
            if not UID_RE.match(uid_s) or not isinstance(raw, dict):
                continue
            out[uid_s] = _normalize_progress_entry(uid_s, raw)
        return out

    def _load_progress_for_write(self):
        if not os.path.exists(self.reading_progress_path()):
            return self._seed_progress_from_ops()
        return self._read_progress_map_from_disk()

    def _save_progress_map(self, books_map):
        payload = {
            "schema": 1,
            "bootstrapped": True,
            "updated_at": _now_iso(),
            "books": books_map,
        }
        self._write(self.reading_progress_path(), json.dumps(payload, ensure_ascii=False, indent=1))
        return payload

    def reading_progress(self):
        if not os.path.exists(self.reading_progress_path()):
            return self._seed_progress_from_ops()
        return self._read_progress_map_from_disk()

    def book_reading_progress(self, uid):
        uid = self._check_uid(uid)
        entry = self.reading_progress().get(uid)
        return _normalize_progress_entry(uid, entry) if entry is not None else None

    def touch_reading_progress(self, uid, chapter_n, *, block_id=""):
        uid, n = self._check(uid, chapter_n)
        clean_block = str(block_id or "").strip()
        path = self.reading_progress_path()
        with self._file_lock(path):
            books = self._load_progress_for_write()
            now = _now_iso()
            existing = books.get(uid)
            if existing is not None:
                prev_chapter = int(existing.get("last_chapter") or 0)
                status = "finished" if existing.get("status") == "finished" else "reading"
                read_set = {int(x) for x in (existing.get("read_chapters") or []) if int(x) > 0}
                read_set.add(n)
                if clean_block:
                    new_block_id = clean_block
                elif prev_chapter != n:
                    new_block_id = ""
                else:
                    new_block_id = str(existing.get("last_block_id") or "")
                entry = {
                    "uid": uid,
                    "status": status,
                    "last_chapter": n,
                    "last_block_id": new_block_id,
                    "read_chapters": sorted(read_set),
                    "started_at": str(existing.get("started_at") or "") or now,
                    "last_read_at": now,
                    "finished_at": str(existing.get("finished_at") or ""),
                }
            else:
                entry = {
                    "uid": uid,
                    "status": "reading",
                    "last_chapter": n,
                    "last_block_id": clean_block,
                    "read_chapters": [n],
                    "started_at": now,
                    "last_read_at": now,
                    "finished_at": "",
                }
            books[uid] = entry
            self._save_progress_map(books)
        return _normalize_progress_entry(uid, entry)

    def set_reading_status(self, uid, status, *, chapter_n=None, total_chapters=0):
        uid = self._check_uid(uid)
        clean_status = str(status or "").strip().lower()
        if clean_status not in ("reading", "finished", "unread"):
            raise ValueError("status 必须是 reading、finished 或 unread")
        n_val = 0
        if chapter_n is not None and str(chapter_n).strip() != "":
            if isinstance(chapter_n, bool):
                raise ValueError("非法章号")
            n_val = int(chapter_n)
            if n_val < 0:
                raise ValueError("非法章号")
        path = self.reading_progress_path()
        with self._file_lock(path):
            books = self._load_progress_for_write()
            if clean_status == "unread":
                books.pop(uid, None)
                self._save_progress_map(books)
                return _unread_progress(uid)
            now = _now_iso()
            existing = books.get(uid) or {}
            read_set = {int(x) for x in (existing.get("read_chapters") or []) if int(x) > 0}
            last_chapter = int(existing.get("last_chapter") or 0)
            last_block_id = str(existing.get("last_block_id") or "")
            started_at = str(existing.get("started_at") or "") or now
            if n_val > 0:
                if last_chapter != n_val:
                    last_block_id = ""
                last_chapter = n_val
                read_set.add(n_val)
            elif clean_status == "finished" and last_chapter == 0 and int(total_chapters or 0) > 0:
                last_chapter = int(total_chapters)
                read_set.add(last_chapter)
            entry = {
                "uid": uid,
                "status": clean_status,
                "last_chapter": last_chapter,
                "last_block_id": last_block_id,
                "read_chapters": sorted(read_set),
                "started_at": started_at,
                "last_read_at": now,
                "finished_at": now if clean_status == "finished" else "",
            }
            books[uid] = entry
            self._save_progress_map(books)
        return _normalize_progress_entry(uid, entry)

    # ---- 操作日志（ops_log.jsonl） ------------------------------------
    def ops_log_path(self):
        return os.path.join(self.base, "ops_log.jsonl")

    def append_op(self, entry):
        record = {
            "id": str(entry.get("id") or f"op-{uuid.uuid4().hex[:10]}"),
            "ts": str(entry.get("ts") or _now_iso()),
            "uid": str(entry.get("uid") or ""),
            "n": "%02d" % int(entry.get("n") or 0) if entry.get("n") else "",
            "book_title": str(entry.get("book_title") or ""),
            "chapter_title": str(entry.get("chapter_title") or ""),
            "action": str(entry.get("action") or ""),
            "block_ids": list(entry.get("block_ids") or []),
            "status": str(entry.get("status") or "ok"),
            "model": str(entry.get("model") or ""),
            "tokens": int(entry.get("tokens") or 0),
            "elapsed_ms": int(entry.get("elapsed_ms") or 0),
            "summary": str(entry.get("summary") or "")[:300],
            "error": str(entry.get("error") or "")[:500],
        }
        path = self.ops_log_path()
        line = json.dumps(record, ensure_ascii=False)
        with self._file_lock(path), open(path, "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
        return record

    def ops_logs(self, *, limit=OPS_LOG_LIMIT, uid=None, n=None, action=None, status=None):
        path = self.ops_log_path()
        try:
            with open(path, encoding="utf-8") as fh:
                lines = fh.readlines()
        except OSError:
            return []
        target_n = ("%02d" % int(n)) if n not in (None, "") else None
        out = []
        for raw in reversed(lines):
            raw = raw.strip()
            if not raw:
                continue
            try:
                item = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if not isinstance(item, dict):
                continue
            if uid and item.get("uid") != uid:
                continue
            if target_n and item.get("n") != target_n:
                continue
            if action and item.get("action") != action:
                continue
            if status and item.get("status") != status:
                continue
            out.append(item)
            if len(out) >= limit:
                break
        return out
