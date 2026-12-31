#!/usr/bin/env python3
"""统一操作台的本地服务，127.0.0.1:8770，只用标准库。

页面读 ops_status.py 的 JSON 与 ops.db；按钮排队调 src/bookcorpus/scripts/ 里的脚本。
不写 tables/、build/，不重建真索引；除上传落 books/_收件箱/ 外不碰 books/。

  python3 apps/ops/server.py [--port 8770] [--root .]
"""

import argparse
import collections
import csv
import hashlib
import json
import os
import re
import shutil
import signal
import sqlite3
import subprocess
import sys
import threading
import time
import traceback
import urllib.error
import urllib.request
import uuid
from contextlib import contextmanager, suppress
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, unquote, urlparse

CODE_DIR = os.path.dirname(os.path.abspath(__file__))
WEB_DIR = os.path.join(CODE_DIR, "web")
REAL_ROOT = os.path.dirname(os.path.dirname(CODE_DIR))
_SRC_DIR = os.path.join(REAL_ROOT, "src")
if os.path.isdir(_SRC_DIR) and _SRC_DIR not in sys.path:
    sys.path.insert(0, _SRC_DIR)

from bookcorpus.platform import lock as platform_lock
from bookcorpus.platform import paths as platform_paths
from bookcorpus.platform import proc as platform_proc


def _package_scripts():
    try:
        from bookcorpus.paths import scripts_dir

        return scripts_dir()
    except ImportError:
        return os.path.join(os.path.dirname(os.path.dirname(CODE_DIR)), "src", "bookcorpus", "scripts")


def _envfile_module():
    """仓库根 ``.env`` 的读入口；没装包时先挂 ``src/`` 再试。"""
    src_dir = os.path.join(REAL_ROOT, "src")
    if os.path.isdir(src_dir) and src_dir not in sys.path:
        sys.path.insert(0, src_dir)
    try:
        from bookcorpus import envfile

        return envfile
    except ImportError:
        return None


def lib_common_module():
    """scripts/ 下的单一来源常量（ACCEPT_EXTS / DOC_FORMATS）从这里取，别在服务里再抄一份。"""
    scripts = _package_scripts()
    if scripts not in sys.path:
        sys.path.insert(0, scripts)
    import lib_common as LC

    return LC


STATES = ("queued", "running", "awaiting_review", "succeeded", "failed", "cancelled", "orphaned")
DONE_STATES = ("succeeded", "failed", "cancelled", "orphaned")
READ_SLOTS = 2
JSON_MAX = 1024 * 1024
UPLOAD_MAX = 2 * 1024**3
STATUS_TTL = 30.0
STATUS_SWR_TTL = 300.0
PDF_PROBE_RETRY = 30.0
KILL_WAIT = 10
LOG_TAIL_LINES = 200
SEARCH_URL = "http://127.0.0.1:8765"
DEMO_SERVER = str(platform_paths.app_script("apps/demo/server.py"))
TRIAGE_BATCH_PREFIX = "pdf-ocr-ops-"
CENSUS_BATCH_PREFIX = "pdf-普查-"
OCR_BATCH_PREFIX = "pdf-ocr-"
_INPROC_STATUS_LOCK = threading.Lock()
_OPS_STATUS_MOD = None


def _ops_status_module():
    global _OPS_STATUS_MOD
    if _OPS_STATUS_MOD is not None:
        return _OPS_STATUS_MOD
    scripts = _package_scripts()
    if scripts not in sys.path:
        sys.path.insert(0, scripts)
    import ops_status as OS

    _OPS_STATUS_MOD = OS
    return OS


def _latest_batch(root, prefix):
    """<root>/工作区/批次 下最近一个 <prefix>YYYY-MM-DD；没有就用今天的。"""
    pat = re.compile(r"^%s\d{4}-\d{2}-\d{2}$" % re.escape(prefix))
    base = os.path.join(root, "工作区", "批次")
    names = []
    with suppress(OSError):
        names = sorted(n for n in os.listdir(base) if pat.match(n) and os.path.isdir(os.path.join(base, n)))
    return os.path.join(base, names[-1] if names else prefix + time.strftime("%Y-%m-%d"))


def _bind_batches(root):
    """批次名带日期，不能写死 2026-10-19：新库没有那天的目录，读出来永远是空表。"""
    global TRIAGE_PDF_DIR, OCR_BATCH, PDF_SKIP_LIST, PDF_DEFER, PDF_WORKLIST
    TRIAGE_PDF_DIR = _latest_batch(root, CENSUS_BATCH_PREFIX)
    OCR_BATCH = _latest_batch(root, OCR_BATCH_PREFIX)
    PDF_SKIP_LIST = os.path.join(TRIAGE_PDF_DIR, "skip_list.tsv")
    PDF_DEFER = os.path.join(OCR_BATCH, "defer", "lang.tsv")
    PDF_WORKLIST = os.path.join(OCR_BATCH, "worklist.tsv")


TRIAGE_PDF_DIR = _latest_batch(".", CENSUS_BATCH_PREFIX)
OCR_BATCH = _latest_batch(".", OCR_BATCH_PREFIX)
PDF_SKIP_LIST = os.path.join(TRIAGE_PDF_DIR, "skip_list.tsv")
PDF_DEFER = os.path.join(OCR_BATCH, "defer", "lang.tsv")
PDF_WORKLIST = os.path.join(OCR_BATCH, "worklist.tsv")
VENV_PDF = os.path.join("工作区", ".venv-pdf", "bin", "python")
VENV_PDF_SCRIPTS = ("pdf_md_batch.py",)
PDF_DISPOSITIONS = ("convert", "gallery", "ja", "untriaged")
PDF_CONVERT_ROUTES = ("OCR", "本地抽文本")
PDF_METRIC_FILES = ("census.jsonl", "text.jsonl", "scan.jsonl")
PENDING_PDF_SQL = (
    "SELECT p.uid, p.title, p.subject1, p.subject2, s.file FROM v_pending_md p"
    " JOIN source s ON s.uid = p.uid AND s.primary_src = 1"
    " WHERE lower(coalesce(p.format, '')) = 'pdf'"
)
PROBE_TEXT_MIN_CHARS = 100
PDF_PAGE_SCRIPT = (
    """import json, sys
import pymupdf
TEXT_MIN = %d
out = {}
for item in json.load(sys.stdin):
    try:
        doc = pymupdf.open(item["path"])
    except Exception:
        continue
    pages = doc.page_count
    picks = sorted({1, (pages + 1) // 4, (pages + 1) // 2, (3 * (pages + 1)) // 4, pages})
    picks = [p for p in picks if 1 <= p <= pages]
    hits = sum(1 for p in picks if len(doc[p - 1].get_text().strip()) >= TEXT_MIN)
    out[item["uid"]] = {"pages": pages,
                        "text": int(bool(picks) and hits * 2 >= len(picks))}
print(json.dumps(out))
"""
    % PROBE_TEXT_MIN_CHARS
)
PDF_DAILY_CAP = 20000
PDF_SETTLE_ROUTES = ("OCR", "本地抽文本", "不转-记图册", "日文暂缓")
PDF_RECHECK_METRICS = ("OCR-复看", "复看-可能OCR")
# pdf_md_batch.py 逐本 result 的 status 词表（report_json 的 status_counts 就是它）：
# 只有 landed/replaced/accepted/staged-green/skipped-has-md/deferred/api-fatal/
# chunk-failed/source-missing/source-changed/assemble-failed/staged-review/
# no-chunks/incomplete-chunks/chunk-mismatch/error/interrupted，从来没有裸 failed。
# 库里老批次有 failed、分片账里有 quota，也一并认，门禁与清单不再各拼各的字符串。
PDF_FAIL_STATUSES = frozenset(
    {
        "failed",
        "error",
        "api-fatal",
        "chunk-failed",
        "assemble-failed",
        "source-missing",
        "source-changed",
        "chunk-mismatch",
        "incomplete-chunks",
        "no-chunks",
    }
)
PDF_DEFER_STATUSES = frozenset({"deferred", "interrupted", "quota"})
PDF_STAGED_STATUSES = frozenset({"staged-review"})
PDF_OK_STATUSES = frozenset({"landed", "skipped-has-md", "accepted", "replaced"})
PDF_MANIFEST_STATUSES = frozenset({"landed", "replaced", "accepted"})
SPLIT_FAIL_STATUSES = frozenset({"split-failed", "convert-failed", "error", "no-stage"})
SPLIT_STAGED_STATUSES = frozenset({"staged", "staged-review"})
SPLIT_OK_STATUSES = frozenset({"landed", "replaced", "accepted", "skipped-has-md"})

SCHEMA = """
CREATE TABLE IF NOT EXISTS job (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  argv TEXT NOT NULL,
  state TEXT NOT NULL,
  pid INTEGER,
  created TEXT NOT NULL,
  started TEXT,
  ended TEXT,
  exit_code INTEGER,
  summary TEXT,
  log_path TEXT,
  batch_dir TEXT,
  plan_hash TEXT
);
CREATE TABLE IF NOT EXISTS step (
  job_id TEXT NOT NULL,
  seq INTEGER NOT NULL,
  name TEXT NOT NULL,
  state TEXT NOT NULL,
  detail TEXT,
  started TEXT,
  ended TEXT,
  PRIMARY KEY (job_id, seq)
);
CREATE INDEX IF NOT EXISTS job_state ON job (state, created);
"""


def now_iso():
    return datetime.now().astimezone().isoformat(timespec="seconds")


def read_json(path, default=None):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return default


def _manual_exception(accepted):
    """人工写明的非正文例外（封底/扉页/图版/页脚注释）。"""
    text = str(accepted or "").strip()
    return text.startswith("人工核对") or "非正文" in text


def pdf_manifest_state(root, uid):
    """已受理的 OCR manifest 是否记录过读不出的页。

    只看 .manifest.json 的 skipped_unreadable_pages；缺 manifest、缺字段或字段不是
    列表都算未知，不能当成内容完整。accepted 已人工写明「非正文」的页不是内容
    缺口，计 content_complete，不计 partial。
    """
    man = read_json(os.path.join(root, "books", uid, "md", ".manifest.json"))
    if not isinstance(man, dict) or "skipped_unreadable_pages" not in man:
        return None
    skipped = man.get("skipped_unreadable_pages")
    if not isinstance(skipped, list):
        return None
    if skipped and not _manual_exception(man.get("accepted")):
        return "partial"
    return "content_complete"


def pdf_manifest_counts(root, pairs):
    """pairs=(uid, 最后状态)。只统计 landed/replaced/accepted。

    skipped-has-md 是「批次开跑时已有 md」，不是内容判断；如果那份 md 的 manifest
    自己写了 accepted，它仍是已受理的 OCR 产物，必须一起数，否则旧批次重跑过的
    书会从 partial 里消失。
    """
    partial = complete = 0
    for uid, status in pairs:
        if status not in PDF_MANIFEST_STATUSES:
            if status != "skipped-has-md":
                continue
            man = read_json(os.path.join(root, "books", uid, "md", ".manifest.json"))
            if not (
                isinstance(man, dict) and man.get("method") == "paddle-ocr" and str(man.get("accepted") or "").strip()
            ):
                continue
        state = pdf_manifest_state(root, uid)
        if state == "partial":
            partial += 1
        elif state == "content_complete":
            complete += 1
    return {"partial": partial, "content_complete": complete}


def write_json_atomic(path, value):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(value, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    os.replace(tmp, path)


def write_text_atomic(path, text):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write(text)
    os.replace(tmp, path)


SECRET_PATTERNS = (
    re.compile(r"sk-[A-Za-z0-9_\-]{8,}"),
    re.compile(r"(?i)(bearer\s+)[A-Za-z0-9._\-]+"),
    re.compile(r"(?i)(api[_-]?key[\"'\s:=]+)[A-Za-z0-9._\-]{8,}"),
)


def redact(text):
    out = text
    for pat in SECRET_PATTERNS:
        out = pat.sub("[redacted]", out)
    return out


def tail_bytes(path, limit=300_000):
    try:
        size = os.path.getsize(path)
        with open(path, "rb") as fh:
            if size > limit:
                fh.seek(size - limit)
            return fh.read().decode("utf-8", "replace")
    except OSError:
        return ""


def tail_lines(text, count=LOG_TAIL_LINES):
    lines = text.splitlines()
    return "\n".join(lines[-count:])


def json_blobs(text):
    """日志末尾能解析的 JSON 值，按结束位置升序。"""
    dec = json.JSONDecoder()
    window = text[-200_000:]
    out = []
    i = 0
    while i < len(window):
        if window[i] not in "{[":
            i += 1
            continue
        try:
            value, end = dec.raw_decode(window, i)
        except ValueError:
            i += 1
            continue
        out.append((value, end))
        i = end if end > i else i + 1
    return out


def last_json_blob(text):
    """日志里最后一个能解析的 JSON 值。"""
    best, best_end = None, -1
    for value, end in json_blobs(text):
        if end > best_end:
            best, best_end = value, end
    return best


def json_blob_with(text, key):
    """日志里最后一个带指定字段的 JSON 对象。重建步骤的 JSON 排在报告后面。"""
    found = None
    for value, _end in json_blobs(text):
        if isinstance(value, dict) and key in value:
            found = value
    return found


def pid_alive(pid):
    """活着才算活着：僵尸已经有退出码了，不能再当在跑。"""
    return platform_proc.pid_alive(pid)


def cmdline_of(pid):
    return platform_proc.cmdline_of(pid)


def rc_of_detail(detail):
    """步骤表里写的 rc=2 这种；读不出来就是 None，不拿 -1 冒充。"""
    match = re.match(r"^rc=(-?\d+)$", (detail or "").strip())
    return int(match.group(1)) if match else None


class Env:
    """一个数据根下的全部路径。--root 换根，代码目录仍指本文件所在处。"""

    def __init__(self, root, scripts=None, search_url=None, demo_server=None, mobile_port=None):
        self.root = os.path.abspath(root)
        # 搜索地址与演示页脚本可注入（离线验收用假服务），不设时就是本机 8765 与仓库里的
        # apps/demo/server.py，真实运行行为不变。构造参数优先于环境变量。
        url = search_url or os.environ.get("BOOK_CORPUS_SEARCH_URL") or SEARCH_URL
        self.search_url = str(url).rstrip("/")
        default_demo = (
            str(platform_paths.app_script("apps/demo/server.py"))
            if os.environ.get("BOOK_CORPUS_APP_DIR", "").strip()
            else DEMO_SERVER
        )
        script = demo_server or os.environ.get("BOOK_CORPUS_DEMO_SERVER") or default_demo
        self.demo_server = os.path.abspath(os.path.expanduser(str(script)))
        raw_mp = mobile_port if mobile_port is not None else os.environ.get("BOOK_CORPUS_MOBILE_PORT")
        try:
            self.mobile_port = int(raw_mp) if raw_mp not in (None, "") else None
        except (TypeError, ValueError):
            self.mobile_port = None
        self.ops = os.path.join(self.root, "工作区", "运维")
        self.jobs = os.path.join(self.ops, "jobs")
        self.scripts = os.path.abspath(scripts) if scripts else _package_scripts()
        self.batches = os.path.join(self.root, "工作区", "批次")
        self.lib = os.path.join(self.root, "books")
        self.inbox = os.path.join(self.lib, "_收件箱")
        self.cold = os.path.join(self.lib, "_冷宫")
        self.cat = os.path.join(self.root, "tables")
        self.views = os.path.join(self.root, "build", "views")
        self.libdb = os.path.join(self.root, "build", "library.db")
        self.indexdb = os.path.join(self.root, "build", "检索", "index.db")
        self.catalog_csv = os.path.join(self.root, "build", "书目总表.csv")
        self.ops_db = os.path.join(self.ops, "ops.db")
        self.settings = os.path.join(self.ops, "settings.json")
        self.lock = os.path.join(self.ops, ".writer.lock")
        self.reader_lock = os.path.join(self.ops, ".reader.lock")
        self.search_log = os.path.join(self.ops, "search.log")
        self.search_pid = os.path.join(self.ops, "search.pid")
        self.audit_cache = os.path.join(self.ops, "last-audit.json")
        self.status_cache_file = os.path.join(self.ops, "last-status-cache.json")
        self.status_script = os.path.join(self.scripts, "ops_status.py")

    def prepare(self):
        for path in (self.ops, self.jobs):
            os.makedirs(path, exist_ok=True)

    def job_dir(self, job_id):
        return os.path.join(self.jobs, job_id)

    def rel(self, path):
        try:
            return os.path.relpath(path, self.root)
        except ValueError:
            return path

    def child_env(self, writer_lock=False):
        """确保不带 --root 的子脚本也落在当前工作区，不被仓库 .env 抢回活库。"""
        env = dict(os.environ)
        env["BOOKS_ROOT"] = self.root
        if writer_lock:
            env["BOOK_CORPUS_WRITER_LOCK_PATH"] = os.path.realpath(self.lock)
        else:
            env.pop("BOOK_CORPUS_WRITER_LOCK_PATH", None)
        return env


class Store:
    _JOB_MIGRATE_COLS = (
        ("pid", "INTEGER"),
        ("started", "TEXT"),
        ("ended", "TEXT"),
        ("exit_code", "INTEGER"),
        ("summary", "TEXT"),
        ("log_path", "TEXT"),
        ("batch_dir", "TEXT"),
        ("plan_hash", "TEXT"),
    )

    def __init__(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.conn = sqlite3.connect(path, check_same_thread=False, timeout=15)
        self.conn.row_factory = sqlite3.Row
        self.conn.executescript(SCHEMA)
        self._migrate()
        self.conn.commit()
        self.lock = threading.RLock()

    def _migrate(self):
        cols = {row["name"] for row in self.conn.execute("PRAGMA table_info(job)").fetchall()}
        for name, col_type in self._JOB_MIGRATE_COLS:
            if name not in cols:
                self.conn.execute(f"ALTER TABLE job ADD COLUMN {name} {col_type}")

    def _exec(self, sql, args=()):
        with self.lock:
            cur = self.conn.execute(sql, args)
            self.conn.commit()
            return cur

    def _rows(self, sql, args=()):
        with self.lock:
            return [dict(r) for r in self.conn.execute(sql, args).fetchall()]

    def create(self, row):
        self._exec(
            "INSERT INTO job (id, kind, title, argv, state, pid, created, started,"
            " ended, exit_code, summary, log_path, batch_dir, plan_hash)"
            " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                row["id"],
                row["kind"],
                row["title"],
                row["argv"],
                row["state"],
                row.get("pid"),
                row["created"],
                row.get("started"),
                row.get("ended"),
                row.get("exit_code"),
                row.get("summary"),
                row.get("log_path"),
                row.get("batch_dir"),
                row.get("plan_hash"),
            ),
        )

    def update(self, job_id, **fields):
        if not fields:
            return
        keys = sorted(fields)
        self._exec(
            "UPDATE job SET %s WHERE id=?" % ", ".join("%s=?" % k for k in keys),  # noqa: S608 列名只来自 **fields 的关键字参数
            (*tuple(fields[k] for k in keys), job_id),
        )

    def get(self, job_id):
        rows = self._rows("SELECT * FROM job WHERE id=?", (job_id,))
        return rows[0] if rows else None

    def queued(self, limit=50):
        return self._rows("SELECT * FROM job WHERE state='queued' ORDER BY created ASC LIMIT ?", (limit,))

    def list(self, state=None, limit=200):
        if state:
            return self._rows(
                "SELECT rowid AS seq, * FROM job WHERE state=? ORDER BY created DESC LIMIT ?", (state, limit)
            )
        return self._rows("SELECT rowid AS seq, * FROM job ORDER BY created DESC LIMIT ?", (limit,))

    def counts(self):
        rows = self._rows("SELECT state, count(*) n FROM job GROUP BY state")
        return {r["state"]: r["n"] for r in rows}

    def add_step(self, job_id, seq, name, state="pending", detail=None):
        self._exec(
            "INSERT OR REPLACE INTO step (job_id, seq, name, state, detail, started) VALUES (?,?,?,?,?,?)",
            (job_id, seq, name, state, detail, now_iso()),
        )

    def step_state(self, job_id, seq, state, detail=None):
        self._exec(
            "UPDATE step SET state=?, detail=?, ended=? WHERE job_id=? AND seq=?",
            (state, detail, now_iso(), job_id, seq),
        )

    def steps(self, job_id):
        return self._rows(
            "SELECT seq, name, state, detail, started, ended FROM step WHERE job_id=? ORDER BY seq", (job_id,)
        )

    def steps_for_jobs(self, job_ids):
        if not job_ids:
            return {}
        rows = self._rows(
            "SELECT job_id, seq, name, state, detail, started, ended FROM step "
            "WHERE job_id IN (SELECT value FROM json_each(?)) ORDER BY job_id, seq",
            (json.dumps(list(job_ids)),),
        )
        out = {jid: [] for jid in job_ids}
        for row in rows:
            jid = row.pop("job_id")
            out.setdefault(jid, []).append(row)
        return out

    def delete(self, job_id):
        self._exec("DELETE FROM step WHERE job_id=?", (job_id,))
        self._exec("DELETE FROM job WHERE id=?", (job_id,))


class Ctx:
    """一个正在收尾的任务：跑过的命令、日志、产物。"""

    def __init__(self, env, job, commands, rcs):
        self.env = env
        self.job = job
        self.commands = commands
        self.rcs = rcs

    @property
    def job_dir(self):
        return self.env.job_dir(self.job["id"])

    def artifact(self, name):
        return read_json(os.path.join(self.job_dir, name))

    def text(self):
        return tail_bytes(os.path.join(self.job_dir, "log.txt"))

    def section(self, name):
        text = self.text()
        head = "---- step %s ----" % name
        start = text.rfind(head)
        if start < 0:
            return ""
        nxt = text.find("\n---- step ", start + len(head))
        return text[start:] if nxt < 0 else text[start:nxt]

    def failed(self):
        return [(n, rc) for n, rc in self.rcs if rc not in (0, None)]


def gate_rc(ctx):
    blob = last_json_blob(ctx.text())
    why, fail_why = "", ""
    if isinstance(blob, dict) and (blob.get("ok") is False or blob.get("error")):
        # rc=0 不等于脚本说成功：retire_book/pdf_apply_review 都会带 ok:false
        why = "：" + str(blob.get("error") or blob.get("ok"))[:200]
        fail_why = why
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s%s" % ("、".join("%s(rc=%s)" % (n, rc) for n, rc in bad), why)
    if fail_why:
        return "failed", "脚本报告失败%s" % fail_why
    return "succeeded", "%d 步完成%s" % (len(ctx.rcs), why)


def gate_import_scan(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "扫描失败：%s" % "；".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    plan = ctx.artifact("plan.json")
    if plan is None:
        return "failed", "计划文件没写出来（jobs/<id>/plan.json）"
    if not isinstance(plan, list):
        return "failed", "计划不是数组"
    if not plan:
        return "succeeded", "收件箱里没有可入库的书"
    counts = collections.Counter(str(i.get("action") or "?") for i in plan)
    summary = "扫描完成：add %d / replace %d / delete %d / review %d" % (
        counts.get("add", 0),
        counts.get("replace", 0),
        counts.get("delete", 0),
        counts.get("review", 0),
    )
    if counts.get("review"):
        summary += "；有 %d 行待核" % counts["review"]
    elif counts.get("replace"):
        summary += "；有 %d 行换源" % counts["replace"]
    return "succeeded", summary


def gate_import_apply(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    text = ctx.text()
    conflicts = re.findall(r'"conflicts":\s*(\d+)', text)
    if not conflicts:
        return "failed", "没取到 conflicts 读数（build_library 输出不在日志里）"
    if int(conflicts[-1]) != 0:
        return "failed", "路径冲突 conflicts=%s，不是 0" % conflicts[-1]
    if "未匹配 0 条" not in text:
        found = re.findall(r"未匹配 (\d+) 条", text)
        return "failed", "书目总表门槛未过：未匹配 %s 条" % (found[-1] if found else "?")
    return "succeeded", "conflicts=0，未匹配 0 条"


def gate_split(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    report = ctx.artifact("report.json")
    if report is None:
        report = json_blob_with(ctx.text(), "status_counts")
    if report is None:
        return "failed", "没取到 --report-json 统计，判不了 verify 与 audit"
    pending = report.get("pending_review")
    if not isinstance(pending, list):
        return "failed", "统计里没有待复核清单，重跑一次"
    counts = report.get("status_counts") or {}
    summary = "批次 %s：%s" % (
        report.get("batch") or "?",
        "，".join("%s %d" % (k, v) for k, v in sorted(counts.items())),
    )
    hard = sum(int(n or 0) for st, n in counts.items() if st in SPLIT_FAIL_STATUSES)
    staged = sum(int(n or 0) for st, n in counts.items() if st in SPLIT_STAGED_STATUSES)
    if hard > 0:
        detail = "、".join(
            "%s %d" % (st, counts[st]) for st in sorted(counts) if st in SPLIT_FAIL_STATUSES and counts[st]
        )
        return "failed", summary + "；失败 %d 本（%s）" % (hard, detail or "、".join(pending[:6]))
    if staged > 0 or pending:
        return "awaiting_review", summary + "；待复核 %d 本（%s）" % (len(pending), "、".join(pending[:6]))
    return "succeeded", summary


def gate_inspect(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    rows = ctx.artifact("result.json")
    if not isinstance(rows, list) or not rows:
        return "failed", "没取到这本书的核对证据（只查还留在暂存区的书）"
    row = rows[0]
    bits = []
    ratio = row.get("ratio")
    if isinstance(ratio, (int, float)):
        bits.append("审计比 %.1f%%" % (ratio * 100))
    uncovered = row.get("uncovered")
    if isinstance(uncovered, list):
        bits.append("未收录 %d 页" % len(uncovered))
    if row.get("dup_shingles"):
        bits.append("跨文件重复 %d 处" % row["dup_shingles"])
    if not bits:
        bits.append("没有发现疑点")
    return "succeeded", "《%s》%s" % (row.get("title") or row.get("uid") or "这本书", "，".join(bits))


def pdf_reports(ctx):
    """本次任务的 --report-json。ocr 与 text 两条路线各打一份，同一路线按最后一次算。

    以前只取 artifact/report.json 或最后一个 blob，text 路线排在后面，ocr 路线的
    硬失败就被整个盖掉了。
    """
    per_route = {}
    for value, _end in json_blobs(ctx.text()):
        if isinstance(value, dict) and isinstance(value.get("status_counts"), dict):
            per_route[str(value.get("route") or "")] = value
    if per_route:
        return [per_route[key] for key in sorted(per_route)]
    report = ctx.artifact("report.json")
    return [report] if isinstance(report, dict) else []


def pdf_status_counts(reports):
    """各路线 status_counts 加总；老日志的裸 failed 与分片账的 quota 一起认。"""
    counts = collections.Counter()
    for report in reports:
        counts.update(report.get("status_counts") or {})
    return counts


def gate_pdf(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    reports = pdf_reports(ctx)
    if not reports:
        return "failed", "没取到 --report-json 统计"
    landed = sum(int(report.get("landed") or 0) for report in reports)
    remaining = sum(int(report.get("remaining_books") or 0) for report in reports)
    pages = sum(int(report.get("remaining_pages") or 0) for report in reports)
    counts = pdf_status_counts(reports)
    hard = sum(n for status, n in counts.items() if status in PDF_FAIL_STATUSES)
    deferred = sum(n for status, n in counts.items() if status in PDF_DEFER_STATUSES)
    staged = sum(n for status, n in counts.items() if status in PDF_STAGED_STATUSES)
    summary = "本次落地 %s 本" % landed
    if counts.get("skipped-has-md"):
        summary += "，%s 本已有 md 跳过" % counts["skipped-has-md"]
    summary += "，本次范围剩 %s 本 / %s 页" % (remaining, pages)
    if hard:
        # 硬失败先判：额度用完的书改天还能续，坏书得人看
        detail = "、".join(
            "%s %d" % (status, counts[status]) for status in sorted(counts) if status in PDF_FAIL_STATUSES
        )
        return "failed", summary + "；硬失败 %d 本（%s）" % (hard, detail)
    if staged:
        return "awaiting_review", summary + "；%d 本待复核（staged-review）" % staged
    if deferred:
        return "succeeded", summary + "；%d 本暂缓（额度/中断），改天续跑" % deferred
    if remaining:
        return "succeeded", summary + "；剩余下次续跑"
    return "succeeded", summary


def gate_docs(ctx):
    """docs.run：只看 report.json。单本失败已经记在 items 里，这里只负责把人叫过来。"""
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    report = ctx.artifact("report.json")
    if not isinstance(report, dict):
        return "failed", "没有 report.json，判不了转 md 结果"
    summary = report.get("summary") or {}
    try:
        total = int(summary.get("total") or 0)
        done = int(summary.get("done") or 0)
        failed = int(summary.get("failed") or 0)
        skipped = int(summary.get("skipped") or 0)
    except (TypeError, ValueError):
        return "failed", "report.json 的 summary 读不出来"
    detail = "完成 %d/%d，失败 %d" % (done, total, failed)
    if skipped:
        detail += "，跳过 %d" % skipped
    if failed:
        uids = [str(it.get("uid") or "?") for it in (report.get("items") or []) if it.get("status") == "failed"]
        if uids:
            detail += "（%s）" % "、".join(uids[:6])
        return "failed", detail
    return "succeeded", detail


def gate_triage(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    result = ctx.artifact("result.json")
    if result is None:
        return gate_triage_batch(ctx)
    model = result.get("model") or {}
    thumbs = result.get("thumbs") or []
    if model.get("route"):
        summary = "模型建议 %s（%s）" % (model["route"], format_conf(model.get("confidence")))
    else:
        summary = "无模型建议，待人工判断"
    summary += "；缩略图 %d 张" % len(thumbs)
    return "succeeded", summary


def gate_triage_batch(ctx):
    try:
        names = sorted(os.listdir(ctx.job_dir))
    except OSError:
        names = []
    results = []
    for name in names:
        one = read_json(os.path.join(ctx.job_dir, name, "result.json"))
        if isinstance(one, dict) and one.get("uid") == name:
            results.append(one)
    if not results:
        return "failed", "分诊没有结果文件 result.json"
    routed = sum(1 for one in results if (one.get("model") or {}).get("route"))
    thumbs = sum(len(one.get("thumbs") or []) for one in results)
    return "succeeded", "%d 本出建议，%d 本有模型路线；缩略图共 %d 张" % (len(results), routed, thumbs)


def gate_dryrun(ctx):
    bad = ctx.failed()
    if bad:
        return "failed", "失败步：%s" % "、".join("%s(rc=%s)" % (n, rc) for n, rc in bad)
    blob = ctx.artifact("dry-run.json")
    if blob is None:
        return "failed", "预览没有输出 JSON（retire_book --dry-run --json）"
    if blob.get("ok") is False:
        return "failed", str(blob.get("error") or "预览拒绝")[:200]
    sources = blob.get("sources") or []
    summary = "预览 %s：源 %d 个，md %s 章，plan_hash %s" % (
        blob.get("title") or blob.get("uid"),
        len(sources),
        blob.get("md_chapters"),
        str(blob.get("plan_hash") or "")[:12],
    )
    return "succeeded", summary


def gate_maintain(ctx):
    misses, unknown = [], []
    ok_steps = 0
    rcs = dict(ctx.rcs)
    for cmd in ctx.commands:
        name, marker = cmd["name"], cmd.get("marker")
        if name not in rcs:
            misses.append("%s 没跑到" % name)
            continue
        rc = rcs[name]
        if rc is None:
            # 接管来的任务：这一步的退出码谁也拿不到。不当成没跑到（进程明明
            # 跑过），也不当成过关；_finalize 会据此降级成 awaiting_review。
            unknown.append(name)
            continue
        if rc != 0:
            misses.append("%s rc=%s" % (name, rc))
            continue
        if marker:
            text = ctx.section(name)
            if not re.search(marker, text):
                misses.append("%s 未出现门槛 %s" % (name, marker))
                continue
        ok_steps += 1
    if misses:
        return "failed", "门槛未过：" + "；".join(misses)
    summary = "%d 步全过" % ok_steps
    if unknown:
        summary += "；%s 退出码未知，待复核" % "、".join(unknown)
    return "succeeded", summary


def format_conf(value):
    try:
        return "%.2f" % float(value)
    except (TypeError, ValueError):
        return "-"


def recheck_row(row):
    if not row:
        return False
    if (row.get("route_metric") or "").strip() in PDF_RECHECK_METRICS:
        return True
    return "复看" in (row.get("verdict") or "")


def untriaged_split(books):
    out = {"books": 0, "pages": 0, "text": {"books": 0, "pages": 0}, "scan": {"books": 0, "pages": 0}}
    for row in books.values():
        if row["disposition"] != "untriaged":
            continue
        pages = int(row["pages"] or 0)
        out["books"] += 1
        out["pages"] += pages
        if row.get("text_layer") is None:
            continue
        key = "text" if row["text_layer"] else "scan"
        out[key]["books"] += 1
        out[key]["pages"] += pages
    return out


# readonly=True 的承诺：任务只写自己的 jobs/<id>/，读的共享文件都是 tmp+replace
# 原子写。锁按它分文件（.reader.lock / .writer.lock）；凡要动 库/、批次账、目录 的
# 步骤必须开成写任务，标错了锁就白分了。
KINDS = {
    "import.scan": {"label": "扫收件箱", "readonly": True, "gate": gate_import_scan},
    "import.apply": {"label": "导入入库", "readonly": False, "gate": gate_import_apply},
    "split.run": {"label": "电子书拆章", "readonly": False, "gate": gate_split},
    "split.inspect": {"label": "查看问题", "readonly": True, "gate": gate_inspect},
    "pdf.triage": {"label": "PDF 分诊", "readonly": True, "gate": gate_triage},
    "pdf.confirm": {"label": "分诊确认", "readonly": False, "gate": gate_rc},
    "pdf.run": {"label": "PDF 转 md", "readonly": False, "gate": gate_pdf},
    "docs.run": {"label": "文档转 md", "readonly": False, "gate": gate_docs},
    "maintain": {"label": "维护收尾", "readonly": False, "gate": gate_maintain},
    "sync.fts": {"label": "同步词法索引", "readonly": False, "gate": gate_rc},
    "sync.embed": {"label": "增量向量同步", "readonly": False, "gate": gate_rc},
    "sync.reconcile": {"label": "补齐偏差", "readonly": False, "gate": gate_maintain},
    "sync.expand": {"label": "主题扩展", "readonly": False, "gate": gate_rc},
    "embed.compact": {"label": "向量库压缩", "readonly": False, "gate": gate_rc},
    "manual.rescan": {"label": "扫描手工正文", "readonly": False, "gate": gate_rc},
    "delete.dry-run": {"label": "删书预览", "readonly": True, "gate": gate_dryrun},
    "delete.apply": {"label": "删书应用", "readonly": False, "gate": gate_rc},
}


MAINTAIN_STEPS = {
    "db": {
        "label": "重建 library.db",
        "script": "build_library.py",
        "args": ["--emit-json"],
        "marker": r'"conflicts":\s*0',
    },
    "index": {"label": "检索索引", "script": "build_para_index.py", "args": ["--rebuild"]},
    "awards": {"label": "奖项软链", "script": "build_views.py", "args": []},
    "audit": {"label": "深审计", "script": "audit_state.py", "args": ["--deep"], "marker": r"FAIL 0 项"},
    "verify": {"label": "四箱验收", "script": "verify_phase.py", "args": [], "marker": r"(?m)^全过：\d+ 项\s*$"},
    "catalog": {"label": "书目总表", "script": "gen_book_catalog.py", "args": [], "marker": r"未匹配 0 条"},
    "doc": {"label": "阅读版 html", "script": "build_index.py", "args": []},
}
MAINTAIN_ORDER = ("db", "index", "awards", "audit", "verify", "catalog", "doc")
FINISH_DEFAULT = ("db", "index", "awards", "audit", "verify", "catalog")


def rebuild_commands(env):
    return [
        make_cmd(env, "build_library", "build_library.py", ["--emit-json"]),
        make_cmd(env, "gen_book_catalog", "gen_book_catalog.py", []),
    ]


DOCS_SCRIPT = "docs_to_md.py"
DEFAULT_SPLIT_WORKERS = 4


def split_commands(env, batch, uids, *, workers=DEFAULT_SPLIT_WORKERS, replace=False, only=""):
    """split.run 固定三步：split_md_batch → build_library --emit-json → gen_book_catalog。"""
    args = ["--batch", batch]
    args += ["--only", only] if only else ["--uids", ",".join(uids)]
    args += ["--workers", str(workers), "--report-json"]
    if replace:
        args.append("--replace")
    if only:
        # 单本入口就是“真的重拆”，不然暂存区有产物时空转
        args.append("--force")
    return [make_cmd(env, "split", "split_md_batch.py", args), *rebuild_commands(env)]


def docs_commands(env, job_dir, applied="", only=""):
    """docs.run 固定四步：plan → convert → build_library --emit-json → gen_book_catalog。

    convert 单本失败只记 report.json 且返回 0，所以后面两步照样跑到，门槛只看
    report.json 里的失败计数（gate_docs）。
    """
    plan_args = ["plan", "--job-dir", job_dir]
    if applied:
        plan_args += ["--applied", applied]
    if only:
        plan_args += ["--only", only]
    return [
        make_cmd(env, "docs plan", DOCS_SCRIPT, plan_args, accepts_root=True),
        make_cmd(env, "docs convert", DOCS_SCRIPT, ["convert", "--job-dir", job_dir], accepts_root=True),
        *rebuild_commands(env),
    ]


def pdf_interpreter(env):
    try:
        from bookcorpus import pdfenv

        return pdfenv.resolved_python(env.root)
    except ImportError:
        return os.path.join(env.root, VENV_PDF)


def script_interpreter(env, script):
    """这几个脚本要 pymupdf，服务自己的解释器里没有：不换就死在脚本自己的守卫上。"""
    if script in VENV_PDF_SCRIPTS:
        return pdf_interpreter(env)
    return sys.executable


def make_cmd(env, name, script, args, accepts_root=False, marker=None, capture=None):
    path = os.path.join(env.scripts, script)
    argv = [script_interpreter(env, script), path, *list(args)]
    if accepts_root:
        argv += ["--root", env.root]
    return {"name": name, "script": script, "argv": argv, "marker": marker, "capture": capture}


def retarget(env, cmd):
    """重跑时按当前根重算解释器：旧 commands.json 可能留着跑不了 PDF 的那个。"""
    argv = list(cmd.get("argv") or [])
    if argv:
        argv[0] = script_interpreter(env, cmd.get("script") or "")
    return dict(cmd, argv=argv)


class Runner:
    """写任务互斥于批次账读改写（.writer.lock 独占）；只读任务共用 .reader.lock，
    与写任务互不阻塞，最多 READ_SLOTS 个并行。"""

    def __init__(self, env, store, app=None):
        self.env = env
        self.store = store
        self.app_ref = app
        self.cv = threading.Condition()
        self.active = {}
        self.active_read = 0
        self.active_write = 0
        self.procs = {}
        self.cancels = set()
        self.stopping = False
        self.search_proc = None
        self._started = False
        self.submit_lock = threading.Lock()

    def start(self):
        """起调度线程，幂等。必须晚于 adopt()：先认下接管任务占位 active_write，
        避免调度器抢先再派第二个写任务。"""
        with self.cv:
            if self._started:
                return False
            self._started = True
            self.cv.notify_all()
        threading.Thread(target=self._loop, daemon=True).start()
        return True

    # ---- public ----------------------------------------------------
    def submit(self, kind, title, commands, batch_dir=None, plan_hash=None):
        """commands 可以是列表，也可以是吃 job_id 出列表的函数：路径要带 job id。"""
        job_id = time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:4]
        job_dir = self.env.job_dir(job_id)
        os.makedirs(job_dir, exist_ok=True)
        if callable(commands):
            commands = commands(job_id)
        write_json_atomic(os.path.join(job_dir, "commands.json"), commands)
        row = {
            "id": job_id,
            "kind": kind,
            "title": title,
            "argv": json.dumps(commands[0]["argv"], ensure_ascii=False) if commands else "[]",
            "state": "queued",
            "created": now_iso(),
            "log_path": self.env.rel(os.path.join(job_dir, "log.txt")),
            "batch_dir": batch_dir,
            "plan_hash": plan_hash,
        }
        self.store.create(row)
        for seq, cmd in enumerate(commands):
            self.store.add_step(job_id, seq, cmd["name"], "pending")
        with self.cv:
            self.cv.notify_all()
        return job_id

    def snapshot(self):
        with self.cv:
            return {"writer": bool(self.active_write), "readers": int(self.active_read), "active": sorted(self.active)}

    def cancel(self, job_id):
        job = self.store.get(job_id)
        if not job or job["state"] in DONE_STATES:
            return False
        with self.cv:
            # 与 _loop / _spawn 同一把锁：原子读取 active 与 procs，避免 Popen 返回前读到 pid=None
            # 而漏杀正在启动中的子进程。
            picked = job_id in self.active
            self.cancels.add(job_id)
            proc = self.procs.get(job_id)
        pid = proc.pid if proc is not None else job.get("pid")
        if not pid:
            pid = self._read_pid_file(job_id)
        if not pid:
            if picked and job["state"] == "running":
                # 进程可能正在 _spawn 窗口内或靠写锁接管，先留 cancels 标记等收口，
                # 避免写锁还在占用或子进程仍在跑时提前把状态改成 cancelled。
                return True
            self.store.update(job_id, state="cancelled", summary="已取消（还没起进程）", ended=now_iso())
            with self.cv:
                if not picked and job_id not in self.active:
                    # 没人会再消费这个标记：DB 已是 cancelled，别让集合无限长
                    self.cancels.discard(job_id)
            return True
        threading.Thread(target=self._terminate, args=(job_id, int(pid)), daemon=True).start()
        return True

    def adopt(self):
        """服务重启后核对 running 任务：先按 DB/pid 文件/进程环境认人，写锁仍占时绝不误标孤儿。"""
        unmatched = []
        adopted_write = False
        for row in self.store.list(state="running", limit=200):
            argv = self._parse_argv(row.get("argv"))
            spec = KINDS.get(row["kind"]) or {}
            pid = self._resolve_running_pid(row, argv)
            if pid is not None:
                self._register_adopted(row, spec, pid, "接管：进程仍在跑")
                if not spec.get("readonly"):
                    adopted_write = True
                threading.Thread(target=self._watch_adopted, args=(row["id"], pid), daemon=True).start()
            else:
                unmatched.append((row, argv, spec))

        for row, _argv, spec in unmatched:
            if not spec.get("readonly") and not adopted_write and self._lock_held(self.env.lock):
                adopted_write = True
                self._register_adopted(row, spec, None, "接管：写锁仍在占用，等待写进程退出")
                threading.Thread(target=self._watch_adopted_lock, args=(row["id"], spec), daemon=True).start()
            else:
                self._mark_orphaned(row)

    # ---- internals -------------------------------------------------
    @staticmethod
    def _parse_argv(raw):
        try:
            parsed = json.loads(raw or "[]")
            return parsed if isinstance(parsed, list) else []
        except ValueError:
            return []

    def _pid_file(self, job_id):
        return os.path.join(self.env.job_dir(job_id), "pid")

    def _read_pid_file(self, job_id):
        try:
            with open(self._pid_file(job_id), encoding="utf-8") as fh:
                text = fh.read().strip()
        except OSError:
            return None
        return int(text) if text.isdigit() and int(text) > 0 else None

    @staticmethod
    def _lock_held(path):
        return platform_lock.is_locked(path)

    def _find_proc_by_job_id(self, job_id, argv):
        """仅在 DB 与 pid 文件都缺失/失效时兜底扫描 /proc，按子进程环境里的任务标记认领。"""
        if not os.path.isdir("/proc"):
            return None
        uid = os.getuid()
        root_real = os.path.realpath(self.env.root)
        matches = []
        try:
            entries = os.listdir("/proc")
        except OSError:
            return None
        for entry in entries:
            if not entry.isdigit():
                continue
            pid = int(entry)
            proc_dir = "/proc/%d" % pid
            try:
                if os.stat(proc_dir).st_uid != uid:
                    continue
                with open(proc_dir + "/environ", "rb") as fh:
                    raw = fh.read()
            except OSError:
                continue
            env_job = None
            env_root = None
            for item in raw.split(b"\0"):
                if item.startswith(b"BOOK_CORPUS_OPS_JOB_ID="):
                    env_job = item.split(b"=", 1)[1].decode("utf-8", "replace")
                elif item.startswith(b"BOOKS_ROOT="):
                    env_root = item.split(b"=", 1)[1].decode("utf-8", "replace")
            if env_job != job_id:
                continue
            if env_root != self.env.root and os.path.realpath(env_root or "") != root_real:
                continue
            if pid_alive(pid) and self._matches(pid, argv):
                matches.append(pid)
        return min(matches) if matches else None

    def _resolve_running_pid(self, row, argv):
        db_pid = row.get("pid")
        if db_pid and pid_alive(db_pid) and self._matches(int(db_pid), argv):
            return int(db_pid)
        file_pid = self._read_pid_file(row["id"])
        if file_pid and file_pid != db_pid and pid_alive(file_pid) and self._matches(file_pid, argv):
            self.store.update(row["id"], pid=file_pid)
            return file_pid
        proc_pid = self._find_proc_by_job_id(row["id"], argv)
        if proc_pid is not None:
            self.store.update(row["id"], pid=proc_pid)
            with suppress(OSError):
                write_text_atomic(self._pid_file(row["id"]), "%d\n" % proc_pid)
            return proc_pid
        return None

    def _register_adopted(self, row, spec, pid, summary):
        with self.cv:
            self.active[row["id"]] = row["kind"]
            if spec.get("readonly"):
                self.active_read += 1
            else:
                self.active_write += 1
            self.cv.notify_all()
        fields = {"summary": summary}
        if pid is not None and row.get("pid") != pid:
            fields["pid"] = pid
        self.store.update(row["id"], **fields)

    def _mark_orphaned(self, row):
        for step in self.store.steps(row["id"]):
            if step["state"] == "running":
                # 步骤表不能停在一个永远 running 的状态：被打断的那步
                # 退出码没人知道，记 unknown 交给 _finalize 降级
                self.store.step_state(row["id"], step["seq"], "unknown", "服务重启，进程已不在，退出码未知")
        self.store.update(row["id"], state="orphaned", ended=now_iso(), summary="服务重启，PID 核对不上，已标孤儿")

    @staticmethod
    def _lock_file(env, spec):
        """读任务锁 .reader.lock（与写互不阻塞），写任务与批次账读改写锁 .writer.lock。"""
        return env.reader_lock if spec.get("readonly") else env.lock

    @staticmethod
    def _matches(pid, argv):
        parts = [os.path.basename(p) for p in cmdline_of(pid)]
        if not argv:
            return False
        script = os.path.basename(argv[1]) if len(argv) > 1 else os.path.basename(argv[0])
        return script in parts

    def _loop(self):
        while not self.stopping:
            picked = None
            try:
                with self.cv:
                    queued_rows = self.store.queued()
                    for row in queued_rows:
                        if row["id"] in self.active:
                            continue
                        fresh = self.store.get(row["id"]) or {}
                        if fresh.get("state") != "queued":
                            # 排队期间被取消/被别的进程动了：不再起它
                            continue
                        spec = KINDS.get(row["kind"]) or {}
                        if spec.get("readonly"):
                            if self.active_read >= READ_SLOTS:
                                continue
                            self.active_read += 1
                        else:
                            if self.active_write:
                                continue
                            self.active_write += 1
                        self.active[row["id"]] = row["kind"]
                        picked = row
                        break
                    if picked is None:
                        wait_s = 5.0 if (not queued_rows and not self.active) else 0.4
                        self.cv.wait(wait_s)
                        continue
            except Exception:
                # 调度线程死了 = 队列永久停摆（ops.db 被外部锁住等）。吞掉记日志，
                # 缓一缓再回来；HTTP 侧还能照常受理与查询。
                traceback.print_exc()
                if self.stopping:
                    break
                time.sleep(1.0)
                continue
            threading.Thread(target=self._run, args=(picked,), daemon=True).start()

    def _release(self, job_id, spec):
        with self.cv:
            if job_id not in self.active:
                return
            self.active.pop(job_id, None)
            if spec.get("readonly"):
                self.active_read = max(0, self.active_read - 1)
            else:
                self.active_write = max(0, self.active_write - 1)
            self.cv.notify_all()

    def _run(self, job):
        job_id = job["id"]
        spec = KINDS.get(job["kind"]) or {"readonly": False, "gate": gate_rc}
        lock_fd = None

        def release():
            nonlocal lock_fd
            if lock_fd is not None:
                # 锁 fd 通过 pass_fds 继承给了子进程：只关闭父进程这一端而不调 LOCK_UN，
                # 子进程已退出时关闭最后一个引用即释放锁；子进程若仍活着则会继续持锁。
                with suppress(OSError):
                    os.close(lock_fd)
                lock_fd = None
            with self.cv:
                self.procs.pop(job_id, None)
            self._release(job_id, spec)
            with suppress(OSError):
                os.remove(self._pid_file(job_id))

        try:
            commands = read_json(os.path.join(self.env.job_dir(job_id), "commands.json")) or []
            lock_fd = os.open(self._lock_file(self.env, spec), os.O_CREAT | os.O_RDWR, 0o644)
            platform_lock.acquire_fd(lock_fd, shared=bool(spec.get("readonly")))
            # 拿锁可能等了几百 ms，这期间取消已经落库：以 DB 为准回读一次，
            # 不能拿内存集合当唯一依据，更不能把 cancelled 回写成 running
            state = (self.store.get(job_id) or {}).get("state")
            if state == "cancelled" or job_id in self.cancels:
                self.cancels.discard(job_id)
                release()
                self.store.update(job_id, state="cancelled", ended=now_iso(), summary="已取消（拿锁前）")
                return
            self.store.update(job_id, state="running", started=now_iso(), summary="")
            self._log(job_id, "=== %s %s %s\n" % (job_id, job["kind"], job["title"]), truncate=True)
            rcs = self._play(job_id, commands, spec=spec, lock_fd=lock_fd)
            self._finalize(job_id, job, commands, rcs, spec=spec, release=release)
        except Exception:
            detail = traceback.format_exc(limit=4)
            with suppress(OSError):
                self._log(job_id, "[服务异常]\n" + detail + "\n")
            release()
            self.store.update(
                job_id, state="failed", ended=now_iso(), summary="服务端异常：" + detail.strip().splitlines()[-1][:160]
            )
        finally:
            release()

    def _play(self, job_id, commands, start=0, rcs=None, spec=None, lock_fd=None):
        """从 start 开始按顺序跑命令，逐步记状态；rcs 里是前面几步已经知道的退出码。"""
        rcs = list(rcs or [])
        for seq in range(start, len(commands)):
            if job_id in self.cancels or (self.store.get(job_id) or {}).get("state") == "cancelled":
                # 每步之前都看一眼：取消落在两步之间时，下一步不能再起
                break
            cmd = commands[seq]
            self.store.add_step(job_id, seq, cmd["name"], "running")
            self.store.update(job_id, argv=json.dumps(cmd["argv"], ensure_ascii=False))
            rc = self._spawn(job_id, cmd, spec=spec, lock_fd=lock_fd)
            rcs.append((cmd["name"], rc))
            self.store.step_state(job_id, seq, "ok" if rc == 0 else "fail", "rc=%d" % rc)
            if cmd.get("capture"):
                self._capture(job_id, cmd["capture"])
            if job_id in self.cancels:
                break
            if rc != 0:
                break
            marker = cmd.get("marker")
            if marker and not re.search(marker, self._step_section(job_id, cmd["name"])):
                self.store.step_state(job_id, seq, "fail", "rc=0 但未出现门槛 %s" % marker)
                break
        return rcs

    def _step_section(self, job_id, name):
        """某一步在 log.txt 里的段落，与 Ctx.section 同口径。"""
        text = tail_bytes(os.path.join(self.env.job_dir(job_id), "log.txt"))
        head = "---- step %s ----" % name
        start = text.rfind(head)
        if start < 0:
            return ""
        nxt = text.find("\n---- step ", start + len(head))
        return text[start:] if nxt < 0 else text[start:nxt]

    def _log(self, job_id, text, truncate=False):
        job_dir = self.env.job_dir(job_id)
        os.makedirs(job_dir, exist_ok=True)
        path = os.path.join(job_dir, "log.txt")
        with open(path, "wb" if truncate else "ab") as fh:
            fh.write(text.encode("utf-8", "replace"))

    def _spawn(self, job_id, cmd, spec=None, lock_fd=None):
        argv = cmd["argv"]
        self._log(job_id, "\n---- step %s ----\n$ %s\n" % (cmd["name"], " ".join(argv)))
        if not os.path.exists(argv[0]):
            self._log(job_id, "[缺] 解释器不存在：%s\n" % argv[0])
            return 127
        if not os.path.exists(argv[1]):
            self._log(job_id, "[缺] 脚本不存在：%s\n" % argv[1])
            return 127
        with self.cv:
            if job_id in self.cancels:
                return -signal.SIGTERM
        path = os.path.join(self.env.job_dir(job_id), "log.txt")
        child_env = self.env.child_env(writer_lock=not (spec or {}).get("readonly"))
        child_env["BOOK_CORPUS_OPS_JOB_ID"] = job_id
        pass_fds = (lock_fd,) if lock_fd is not None else ()
        with open(path, "ab") as fh:
            proc = subprocess.Popen(  # noqa: S603 argv 固定为解释器+本仓脚本/常量，不含外部输入
                argv,
                cwd=self.env.root,
                env=child_env,
                stdout=fh,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                **platform_proc.detached_popen_kwargs(),
                **platform_proc.pass_fds_kwargs(pass_fds),
            )
        with self.cv:
            self.procs[job_id] = proc
            already_cancelled = job_id in self.cancels
        write_text_atomic(self._pid_file(job_id), "%d\n" % proc.pid)
        self.store.update(job_id, pid=proc.pid)
        if already_cancelled:
            threading.Thread(target=self._terminate, args=(job_id, proc.pid), daemon=True).start()
        return proc.wait()

    def _capture(self, job_id, name):
        text = tail_bytes(os.path.join(self.env.job_dir(job_id), "log.txt"))
        blob = last_json_blob(text)
        if blob is not None:
            write_json_atomic(os.path.join(self.env.job_dir(job_id), name), blob)

    def _app(self):
        if getattr(self, "app_ref", None) is not None:
            return self.app_ref
        app_ref = getattr(Handler, "app", None)
        if app_ref is not None and getattr(getattr(app_ref, "env", None), "root", None) == self.env.root:
            return app_ref
        return None

    def _finalize(self, job_id, job, commands, rcs, spec=None, release=None):
        spec = spec or KINDS.get(job["kind"]) or {"gate": gate_rc}
        current = (self.store.get(job_id) or {}).get("state")
        if job_id in self.cancels or current == "cancelled":
            # 取消赢过门槛：进程被 SIGTERM 打断时产物本来就残缺，不能因为它
            # 「读起来像失败/成功」就把 cancelled 覆盖掉
            self.cancels.discard(job_id)
            self._log(job_id, "\n---- 已取消 ----\n")
            if release is not None:
                release()
            self.store.update(job_id, state="cancelled", ended=now_iso(), summary="已取消")
            return
        ctx = Ctx(self.env, job, commands, rcs)
        try:
            state, summary = spec["gate"](ctx)
        except Exception:
            state, summary = "failed", "门槛判定出错：" + traceback.format_exc(limit=2).strip().splitlines()[-1][:160]
        unknown = [name for name, rc in rcs if rc is None]
        if unknown:
            summary += "；接管：%s 的退出码拿不到" % "、".join(unknown)
            if state == "succeeded":
                state = "awaiting_review"
        if job["kind"] in ("maintain", "sync.reconcile") and ("audit", 0) in rcs:
            # 只要 audit 步跑过（即便后续 verify/doc 失败），先同步刷新 last-audit.json，
            # 既不丢体检结果，也避免之后页面状态刷新与后台线程双跑 audit_state。
            self._refresh_audit(job_id)
        self._log(job_id, "\n---- 判定 %s：%s ----\n" % (state, summary))
        self._resolve_reviews(job_id, job, state)
        app_ref = self._app()
        if job["kind"] == "import.apply" and state == "succeeded":
            if os.path.realpath(self.env.scripts) == os.path.realpath(_package_scripts()):
                views_script = os.path.join(self.env.scripts, "build_views.py")
                if os.path.isfile(views_script):
                    with suppress(OSError, subprocess.SubprocessError):
                        subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本
                            [sys.executable, views_script],
                            cwd=self.env.root,
                            env=self.env.child_env(writer_lock=not spec.get("readonly")),
                            capture_output=True,
                            text=True,
                            timeout=30,
                        )
            chained_docs = self._chain_docs(job_id)
            chained_split = self._chain_split(job_id)
            self._chain_pdf_probe(job_id)
            if not chained_docs and not chained_split and app_ref is not None:
                app_ref.schedule_audit_refresh()
        elif job["kind"] in ("split.run", "docs.run", "pdf.run", "manual.rescan") and state in (
            "succeeded",
            "awaiting_review",
        ):
            chained = self._chain_auto_sync(job_id, job["kind"])
            if not chained.get("fts_job_id") and app_ref is not None:
                app_ref.schedule_audit_refresh()
        elif (job["kind"] in ("sync.fts", "sync.expand", "delete.apply") and state == "succeeded") or (
            job["kind"] in ("maintain", "sync.reconcile") and state == "succeeded" and ("audit", 0) not in rcs
        ):
            if app_ref is not None:
                app_ref.schedule_audit_refresh()
        # 先释放写锁与 active 槽位再把终态写入 DB：任何轮询者一旦看见 succeeded/failed，
        # 紧接着发起的下一个写请求绝不会因 active_write 尚未减零而撞 409。
        if release is not None:
            release()
        self.store.update(
            job_id, state=state, ended=now_iso(), summary=summary, exit_code=(rcs[-1][1] if rcs else None)
        )
        if app_ref is not None and not spec.get("readonly"):
            app_ref.invalidate_status()

    def _landed_uids(self):
        if not os.path.isfile(self.env.libdb):
            return set()
        try:
            con = sqlite3.connect("file:%s?mode=ro" % self.env.libdb, uri=True, timeout=5)
            try:
                return {r[0] for r in con.execute("SELECT uid FROM derived WHERE kind='md' AND status='done'")}
            finally:
                con.close()
        except sqlite3.Error:
            return set()

    def _resolve_reviews(self, job_id, job, state):
        """下游任务结束后收口关联的 awaiting_review，避免「待确认」队列只增不减。"""
        if state != "succeeded":
            return
        kind = job.get("kind")
        now = now_iso()
        if kind == "import.apply":
            for old in self.store.list(state="awaiting_review", limit=100):
                if old.get("kind") != "import.scan":
                    continue
                if old["id"] == job_id:
                    continue
                plan = read_json(os.path.join(self.env.job_dir(old["id"]), "plan.json"))
                # 只收口已经入库清空（文件不在收件箱）或哈希匹配本次 apply 的扫描计划
                if isinstance(plan, list) and all(
                    not os.path.isfile(os.path.join(self.env.inbox, os.path.basename(str(it.get("file") or ""))))
                    for it in plan
                ):
                    self.store.update(
                        old["id"], state="succeeded", ended=now, summary=(old.get("summary") or "") + "；已入库"
                    )
        elif kind == "split.run" and job.get("batch_dir"):
            batch_name = os.path.basename(str(job["batch_dir"]).rstrip("/"))
            logs_dir = os.path.join(self.env.batches, batch_name, "logs")
            if os.path.isdir(logs_dir):
                landed_uids = self._landed_uids()
                pending_statuses = ("staged", "staged-review", "split-failed", "convert-failed", "error", "no-stage")
                still_pending = False
                for fn in os.listdir(logs_dir):
                    if not fn.endswith(".json"):
                        continue
                    row = read_json(os.path.join(logs_dir, fn))
                    if isinstance(row, dict) and row.get("status") in pending_statuses:
                        uid = row.get("uid") or fn[:-5]
                        if uid not in landed_uids:
                            still_pending = True
                            break
                if not still_pending:
                    for old in self.store.list(state="awaiting_review", limit=100):
                        if old.get("kind") == "split.run" and old.get("batch_dir") == job.get("batch_dir"):
                            self.store.update(
                                old["id"],
                                state="succeeded",
                                ended=now,
                                summary=(old.get("summary") or "") + "；已复核落地",
                            )
        elif kind == "pdf.run" and job.get("batch_dir"):
            batch_name = os.path.basename(str(job["batch_dir"]).rstrip("/"))
            logs_dir = os.path.join(self.env.batches, batch_name, "logs")
            if os.path.isdir(logs_dir):
                landed_uids = self._landed_uids()
                still_staged = False
                for fn in os.listdir(logs_dir):
                    if not fn.endswith(".json"):
                        continue
                    row = read_json(os.path.join(logs_dir, fn))
                    if isinstance(row, dict) and row.get("status") in PDF_STAGED_STATUSES:
                        uid = row.get("uid") or fn[:-5]
                        if uid not in landed_uids:
                            still_staged = True
                            break
                if not still_staged:
                    for old in self.store.list(state="awaiting_review", limit=100):
                        if old.get("kind") == "pdf.run" and old.get("batch_dir") == job.get("batch_dir"):
                            self.store.update(
                                old["id"],
                                state="succeeded",
                                ended=now,
                                summary=(old.get("summary") or "") + "；已复核落地",
                            )
        elif kind == "pdf.confirm":
            app_ref = self._app()
            if app_ref is None:
                return
            untriaged = {u for u, row in app_ref.pdf_books_index().items() if row["disposition"] == "untriaged"}
            for old in self.store.list(state="awaiting_review", limit=100):
                if old.get("kind") != "pdf.triage":
                    continue
                jdir = self.env.job_dir(old["id"])
                uids = []
                single = read_json(os.path.join(jdir, "result.json"))
                if isinstance(single, dict) and single.get("uid"):
                    uids.append(single["uid"])
                with suppress(OSError):
                    for name in os.listdir(jdir):
                        sub = read_json(os.path.join(jdir, name, "result.json"))
                        if isinstance(sub, dict) and sub.get("uid") == name:
                            uids.append(name)
                if uids and all(u not in untriaged for u in uids):
                    self.store.update(
                        old["id"], state="succeeded", ended=now, summary=(old.get("summary") or "") + "；已确认"
                    )

    def _chain_docs(self, job_id):
        """导入入库成功后自动接一轮文档转 md。docs-seed.json 已在就不重发（幂等）。"""
        base = self.env.job_dir(job_id)
        seed = os.path.join(base, "docs-seed.json")
        if os.path.exists(seed):
            prev = read_json(seed, {}) or {}
            self._log(job_id, "\n[docs] 已派过文档转 md（%s），不重复提交\n" % prev.get("docs_job"))
            return False
        applied = read_json(os.path.join(base, "applied.json"))
        rows = applied.get("applied") if isinstance(applied, dict) else None
        doc_formats = lib_common_module().DOC_FORMATS
        hits = [
            r
            for r in (rows or [])
            if isinstance(r, dict)
            and str(r.get("action") or "") in ("add", "replace")
            and str(r.get("format") or "").lower() in doc_formats
        ]
        if not hits:
            return False
        applied_path = os.path.join(base, "applied.json")
        try:
            new_id = self.submit(
                "docs.run",
                "文档转 md %d 本" % len(hits),
                lambda jid: docs_commands(self.env, self.env.job_dir(jid), applied=applied_path),
            )
        except Exception as exc:
            self._log(job_id, "\n[docs] 接转提交失败：%s: %s\n" % (type(exc).__name__, exc))
            return False
        write_json_atomic(seed, {"docs_job": new_id})
        self._log(job_id, "\n[docs] %d 本 doc 格式自动接转：job %s\n" % (len(hits), new_id))
        return True

    def _chain_split(self, job_id):
        """导入入库成功后自动接力电子书拆章。split-seed.json 已在就不重发（幂等）。"""
        base = self.env.job_dir(job_id)
        seed = os.path.join(base, "split-seed.json")
        if os.path.exists(seed):
            prev = read_json(seed, {}) or {}
            self._log(job_id, "\n[split] 已派过电子书拆章（%s），不重复提交\n" % prev.get("split_job"))
            return False
        settings = read_json(self.env.settings)
        auto_split = True if not isinstance(settings, dict) else bool(settings.get("auto_split", True))
        if not auto_split:
            self._log(job_id, "\n[split] 自动拆章已关闭（auto_split=false），跳过电子书自动接力\n")
            return False
        applied = read_json(os.path.join(base, "applied.json"))
        rows = applied.get("applied") if isinstance(applied, dict) else None
        ebook_formats = lib_common_module().EBOOK_FORMATS
        add_uids, replace_uids = [], []
        for r in rows or []:
            if not isinstance(r, dict):
                continue
            action = str(r.get("action") or "")
            fmt = str(r.get("format") or "").lower()
            uid = str(r.get("uid") or "").strip()
            if fmt not in ebook_formats or not re.match(r"^B\d{4}$", uid):
                continue
            if action == "replace":
                if uid not in replace_uids:
                    replace_uids.append(uid)
            elif action == "add" and uid not in add_uids:
                add_uids.append(uid)
        if replace_uids:
            replace_set = set(replace_uids)
            add_uids = [u for u in add_uids if u not in replace_set]
        if not add_uids and not replace_uids:
            return False
        stamp = time.strftime("%Y%m%d-%H%M%S")
        raw_suffix = re.sub(r"[^A-Za-z0-9._-]+", "", str(job_id or "").split("-")[-1])
        tag = "%s-%s" % (stamp, raw_suffix) if raw_suffix else stamp
        groups = []
        if add_uids:
            groups.append((add_uids, False, "split-ops-" + tag))
        if replace_uids:
            groups.append((replace_uids, True, "resplit-ops-" + tag))
        submitted = []
        for uids, replace, batch in groups:
            workers = min(DEFAULT_SPLIT_WORKERS, max(1, len(uids)))
            title = "%s %d 本" % ("重拆" if replace else "拆章", len(uids))
            cmds = split_commands(self.env, batch, uids, workers=workers, replace=replace)
            try:
                new_id = self.submit(
                    "split.run",
                    title,
                    cmds,
                    batch_dir=os.path.join("工作区", "批次", batch),
                )
            except Exception as exc:
                self._log(job_id, "\n[split] 电子书自动拆章提交失败：%s: %s\n" % (type(exc).__name__, exc))
                continue
            submitted.append({"job_id": new_id, "batch": batch, "replace": replace, "uids": uids})
            self._log(
                job_id,
                "\n[split] %d 本电子书自动接力%s：job %s（批次 %s）\n"
                % (len(uids), "重拆" if replace else "拆章", new_id, batch),
            )
        if not submitted:
            return False
        write_json_atomic(
            seed,
            {
                "split_job": submitted[0]["job_id"],
                "batch": submitted[0]["batch"],
                "split_jobs": [item["job_id"] for item in submitted],
                "batches": [item["batch"] for item in submitted],
            },
        )
        return True

    def _chain_pdf_probe(self, job_id):
        """导入入库成功后自动接力免费本地 PDF 预检（--no-model）。pdf-probe-seed.json 已在就不重发（幂等）。"""
        base = self.env.job_dir(job_id)
        seed = os.path.join(base, "pdf-probe-seed.json")
        if os.path.exists(seed):
            prev = read_json(seed, {}) or {}
            self._log(job_id, "\n[pdf-probe] 已派过 PDF 本地预检（%s），不重复提交\n" % prev.get("pdf_probe_job"))
            return False
        settings = read_json(self.env.settings)
        auto_pdf_probe = True if not isinstance(settings, dict) else bool(settings.get("auto_pdf_probe", True))
        if not auto_pdf_probe:
            self._log(job_id, "\n[pdf-probe] 自动 PDF 预检已关闭（auto_pdf_probe=false），跳过本地预检接力\n")
            return False
        applied = read_json(os.path.join(base, "applied.json"))
        rows = applied.get("applied") if isinstance(applied, dict) else None
        uids = []
        for r in rows or []:
            if not isinstance(r, dict):
                continue
            action = str(r.get("action") or "")
            fmt = str(r.get("format") or "").lower()
            uid = str(r.get("uid") or "").strip()
            if action in ("add", "replace") and fmt == "pdf" and re.match(r"^B\d{4}$", uid) and uid not in uids:
                uids.append(uid)
        if not uids:
            return False
        if not self._script_supports("ops_pdf_triage.py", "--no-model"):
            self._log(job_id, "\n[pdf-probe] ops_pdf_triage.py 不支持 --no-model 或缺失，跳过本地预检接力\n")
            return False

        def build(jid):
            job_rel = self.env.rel(self.env.job_dir(jid))
            return [
                make_cmd(
                    self.env,
                    "probe " + uid,
                    "ops_pdf_triage.py",
                    ["--uid", uid, "--out", os.path.join(job_rel, uid), "--no-model"],
                    accepts_root=True,
                )
                for uid in uids
            ]

        try:
            new_id = self.submit("pdf.triage", "PDF 本地预检 %d 本" % len(uids), build)
        except Exception as exc:
            self._log(job_id, "\n[pdf-probe] PDF 本地预检提交失败：%s: %s\n" % (type(exc).__name__, exc))
            return False
        write_json_atomic(seed, {"pdf_probe_job": new_id, "uids": uids})
        self._log(job_id, "\n[pdf-probe] %d 本 PDF 自动接力本地预检：job %s\n" % (len(uids), new_id))
        return True

    def _script_supports(self, script_name, flag):
        path = os.path.join(self.env.scripts, script_name)
        if not os.path.isfile(path):
            return False
        try:
            with open(path, encoding="utf-8", errors="ignore") as fh:
                return flag in fh.read()
        except OSError:
            return False

    def _has_queued_kind(self, kind):
        return any(j.get("kind") == kind for j in self.store.queued(limit=50))

    def _chain_auto_sync(self, job_id, source_kind):
        """正文落地后自动接力：秒级 FTS5 增量同步 + 合并去重队列异步向量增量同步。"""
        base = self.env.job_dir(job_id)
        seed = os.path.join(base, "auto-sync.json")
        if os.path.exists(seed):
            return read_json(seed, {}) or {}
        queued = {}
        scripts = self.env.scripts
        if scripts not in sys.path:
            sys.path.insert(0, scripts)

        if self._script_supports("build_para_index.py", "--sync"):
            try:
                import build_para_index as BPI

                delta = BPI.diff_index(self.env.indexdb, root=self.env.root)
                n_fts = len(delta["added"]) + len(delta["modified"]) + len(delta["removed"])
                if n_fts > 0 and not self._has_queued_kind("sync.fts"):
                    cmd = make_cmd(
                        self.env,
                        "sync fts",
                        "build_para_index.py",
                        ["--sync"],
                        accepts_root=True,
                    )
                    fts_id = self.submit("sync.fts", "自动同步词法索引（%d 本）" % n_fts, [cmd])
                    queued["fts_job_id"] = fts_id
                    self._log(job_id, "\n[sync] 自动接力词法索引增量同步：job %s\n" % fts_id)
            except Exception as exc:
                self._log(job_id, "\n[sync] 自动词法同步探测跳过：%s\n" % exc)

        settings = read_json(self.env.settings)
        auto_embed = True if not isinstance(settings, dict) else bool(settings.get("auto_embed", True))
        if auto_embed and self._script_supports("embed_corpus.py", "--sync"):
            try:
                import embed_corpus as EC

                ediff = EC.diff_embed(self.env.root, check_network=False)
                # 防线：只有 emb.db 已完成首次构建（有效块 > 0）才自动增量接力，
                # 防止空向量库在新书落地时静默拉起 6-7 小时全库首次嵌入。
                emb_initialized = bool(ediff.get("has_db") and (ediff.get("chunks") or 0) > 0)
                if not emb_initialized:
                    self._log(job_id, "\n[sync] 向量库尚未首次构建（有效块 0），跳过自动向量同步\n")
                else:
                    need_embed = bool(ediff["orphan"]) or (
                        ediff["engine_ready"] and bool(ediff["added"] or ediff["modified"])
                    )
                    if need_embed and not self._has_queued_kind("sync.embed"):
                        n_emb = len(ediff["added"]) + len(ediff["modified"]) + len(ediff["orphan"])
                        cmd = make_cmd(
                            self.env,
                            "sync embed",
                            "embed_corpus.py",
                            ["--sync", "--allow-missing-engine"],
                            accepts_root=True,
                        )
                        emb_id = self.submit("sync.embed", "自动增量向量同步（%d 本）" % n_emb, [cmd])
                        queued["embed_job_id"] = emb_id
                        self._log(job_id, "\n[sync] 自动接力向量增量同步：job %s\n" % emb_id)
            except Exception as exc:
                self._log(job_id, "\n[sync] 自动向量同步探测跳过：%s\n" % exc)

        if queued:
            write_json_atomic(seed, {**queued, "source": source_kind, "at": now_iso()})
        return queued

    def _refresh_audit(self, job_id):
        """收尾跑完就重写体检缓存。页面关着也照样刷新，下次打开不再显示跑之前的读数。"""
        app_ref = self._app()
        if app_ref is not None:
            app_ref._run_audit_refresh(job_id=job_id)
            return
        argv = [sys.executable, self.env.status_script, "--json", "--deep", "--root", self.env.root]
        try:
            proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本/常量，不含外部输入
                argv, cwd=self.env.root, env=self.env.child_env(), capture_output=True, text=True, timeout=180
            )
        except (OSError, subprocess.SubprocessError) as exc:
            self._log(job_id, "[体检缓存] 刷新失败：%s\n" % exc)
            return
        if proc.returncode != 0:
            self._log(
                job_id,
                "[体检缓存] ops_status rc=%d：%s\n" % (proc.returncode, (proc.stderr or proc.stdout).strip()[-200:]),
            )

    def _watch_adopted(self, job_id, pid):
        """等接管来的进程退出，再把剩下的步骤跑完，最后按产物收尾。"""
        row = self.store.get(job_id) or {}
        spec = KINDS.get(row.get("kind")) or {}

        def release():
            self._release(job_id, spec)
            with suppress(OSError):
                os.remove(self._pid_file(job_id))

        try:
            while pid_alive(pid):
                if job_id in self.cancels:
                    self._terminate(job_id, pid)
                time.sleep(0.15)
            self.resume(job_id, spec, release=release)
        except Exception:
            detail = traceback.format_exc(limit=4)
            with suppress(OSError):
                self._log(job_id, "[接管异常]\n" + detail + "\n")
            release()
            self.store.update(
                job_id,
                state="failed",
                ended=now_iso(),
                summary="接管后收尾失败：" + detail.strip().splitlines()[-1][:160],
            )
        finally:
            release()

    def _watch_adopted_lock(self, job_id, spec):
        """PID 没追到但写锁仍被占时，等写锁释放再收尾；若中途查到 PID 也可顺手取消。"""
        row = self.store.get(job_id) or {}
        argv = self._parse_argv(row.get("argv"))

        def release():
            self._release(job_id, spec)
            with suppress(OSError):
                os.remove(self._pid_file(job_id))

        try:
            while self._lock_held(self.env.lock):
                if job_id in self.cancels:
                    found = self._find_proc_by_job_id(job_id, argv)
                    if found is not None:
                        self._terminate(job_id, found)
                        break
                time.sleep(0.15)
            self.resume(job_id, spec, release=release)
        except Exception:
            detail = traceback.format_exc(limit=4)
            with suppress(OSError):
                self._log(job_id, "[接管异常]\n" + detail + "\n")
            release()
            self.store.update(
                job_id,
                state="failed",
                ended=now_iso(),
                summary="接管后收尾失败：" + detail.strip().splitlines()[-1][:160],
            )
        finally:
            release()

    def resume(self, job_id, spec, release=None):
        """接管后的续跑：跑到一半的那一步没人知道退出码，记 unknown；剩下的命令接着跑。"""
        job = self.store.get(job_id)
        if not job:
            return
        lock_fd = None

        def release_all():
            nonlocal lock_fd
            if lock_fd is not None:
                with suppress(OSError):
                    os.close(lock_fd)
                lock_fd = None
            if release is not None:
                release()

        try:
            commands = read_json(os.path.join(self.env.job_dir(job_id), "commands.json")) or []
            lock_fd = os.open(self._lock_file(self.env, spec), os.O_CREAT | os.O_RDWR, 0o644)
            platform_lock.acquire_fd(lock_fd, shared=bool(spec.get("readonly")))
            rcs, start = self._adopted_rcs(job_id)
            if job_id in self.cancels:
                self._finalize(job_id, job, commands, rcs, spec=spec or None, release=release_all)
                return
            if start < len(commands):
                self._log(job_id, "\n[接管] 服务重启过，剩下的 %d 步接着跑\n" % (len(commands) - start))
            rcs = self._play(job_id, commands, start, rcs, spec=spec, lock_fd=lock_fd)
            self._finalize(job_id, job, commands, rcs, spec=spec or None, release=release_all)
        finally:
            release_all()

    def _adopted_rcs(self, job_id):
        """接管前那几步的结果从步骤表还原；跑到一半的那步记 None，没人知道它的退出码。"""
        rcs, start = [], 0
        for step in self.store.steps(job_id):
            if step["state"] in ("ok", "fail"):
                rc = 0 if step["state"] == "ok" else rc_of_detail(step.get("detail"))
                rcs.append((step["name"], rc))
                start = step["seq"] + 1
                continue
            if step["state"] == "running":
                self.store.step_state(job_id, step["seq"], "unknown", "接管：进程退出，退出码未知")
                rcs.append((step["name"], None))
                start = step["seq"] + 1
            break
        return rcs, start

    def _terminate(self, job_id, pid):
        platform_proc.terminate_tree(pid, grace_sec=KILL_WAIT)


class App:
    def __init__(self, env):
        self.env = env
        env.prepare()
        self.store = Store(env.ops_db)
        self.runner = Runner(env, self.store, app=self)
        self.status_cache = (0.0, None)
        self.status_cache_fp = None
        self.status_lock = threading.Lock()
        self.status_gen = 0
        self._swr_running = False
        self._cold_event = None
        self._audit_lock = threading.Lock()
        self._audit_running = False
        self._audit_pending = False
        self._audit_done = threading.Event()
        self._audit_done.set()
        self.pdf_probe_down_until = 0.0
        self.pdf_page_cache = {}
        self.pdf_page_lock = threading.Lock()
        self._mobile_mgr = None
        self._mobile_lib = None
        self._mobile_catalog_lock = threading.Lock()
        self._mobile_catalog_cache = None
        # 先接管再起调度：把还在跑的写任务登记进 active_write，再启动调度循环
        self.runner.adopt()
        self.reconcile_stale_reviews()
        self.runner.start()

    # ---- awaiting_review reconciliation & auto audit ----------------
    def reconcile_stale_reviews(self):
        """启动时幂等收口历史残留与非阻塞型的 awaiting_review 任务。"""
        now = now_iso()
        rows = self.store.list(state="awaiting_review", limit=200)
        if not rows:
            return
        landed_uids = self.runner._landed_uids()
        pdf_idx = None
        for old in rows:
            kind = old.get("kind")
            summary = old.get("summary") or ""
            ended = old.get("ended") or now
            if kind == "import.scan":
                plan = read_json(os.path.join(self.env.job_dir(old["id"]), "plan.json"))
                any_in_inbox = isinstance(plan, list) and any(
                    os.path.isfile(os.path.join(self.env.inbox, os.path.basename(str(it.get("file") or ""))))
                    for it in plan
                )
                suffix = "；扫描已完成" if any_in_inbox else "；扫描计划已收口"
                self.store.update(old["id"], state="succeeded", ended=ended, summary=summary + suffix)
            elif kind == "pdf.triage":
                self.store.update(old["id"], state="succeeded", ended=ended, summary=summary + "；分诊建议已生成")
            elif kind == "split.run":
                batch_dir = old.get("batch_dir")
                if not batch_dir:
                    continue
                logs_dir = os.path.join(self.env.root, str(batch_dir), "logs")
                if not os.path.isdir(logs_dir):
                    continue
                entries = []
                for fn in os.listdir(logs_dir):
                    if not fn.endswith(".json"):
                        continue
                    row = read_json(os.path.join(logs_dir, fn))
                    if isinstance(row, dict):
                        entries.append((row.get("uid") or fn[:-5], row.get("status") or ""))
                if not entries:
                    continue
                still_staged = any(st in SPLIT_STAGED_STATUSES and uid not in landed_uids for uid, st in entries)
                if still_staged:
                    continue
                any_failed = any(st in SPLIT_FAIL_STATUSES and uid not in landed_uids for uid, st in entries)
                if any_failed:
                    self.store.update(old["id"], state="failed", ended=ended, summary=summary + "；已核：含失败书目")
                else:
                    self.store.update(old["id"], state="succeeded", ended=ended, summary=summary + "；已复核落地")
            elif kind == "pdf.run":
                if "staged-review" not in summary:
                    self.store.update(old["id"], state="succeeded", ended=ended, summary=summary + "；已收口")
                    continue
                batch_dir = old.get("batch_dir")
                if not batch_dir:
                    continue
                logs_dir = os.path.join(self.env.root, str(batch_dir), "logs")
                if not os.path.isdir(logs_dir):
                    continue
                if pdf_idx is None:
                    pdf_idx = self.pdf_books_index()
                staged_uids = []
                for fn in os.listdir(logs_dir):
                    if not fn.endswith(".json"):
                        continue
                    row = read_json(os.path.join(logs_dir, fn))
                    if isinstance(row, dict) and row.get("status") in PDF_STAGED_STATUSES:
                        uid = row.get("uid") or fn[:-5]
                        if uid not in landed_uids and (pdf_idx.get(uid) or {}).get("progress") == "staged":
                            staged_uids.append(uid)
                if not staged_uids:
                    self.store.update(old["id"], state="succeeded", ended=ended, summary=summary + "；已复核落地")

    def _ensure_audit_sync_state(self):
        lock = getattr(self, "_audit_lock", None)
        if lock is None:
            lock = threading.Lock()
            self._audit_lock = lock
            self._audit_running = False
            self._audit_pending = False
            self._audit_done = threading.Event()
            self._audit_done.set()
        return lock

    def _run_audit_refresh(self, job_id=None):
        """直接刷新 last-audit.json；真实脚本走 audit_state --json --deep，测试 stub 走 ops_status --deep。"""
        use_direct = os.path.realpath(self.env.scripts) == os.path.realpath(_package_scripts())
        audit_script = os.path.join(self.env.scripts, "audit_state.py")
        try:
            if use_direct and os.path.isfile(audit_script):
                proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本/常量
                    [sys.executable, audit_script, "--json", "--deep", "--root", self.env.root],
                    cwd=self.env.root,
                    env=self.env.child_env(),
                    capture_output=True,
                    text=True,
                    timeout=180,
                )
                try:
                    data = json.loads(proc.stdout)
                except ValueError as exc:
                    if job_id and hasattr(self, "runner"):
                        self.runner._log(job_id, "[体检缓存] audit_state 输出解析失败：%s\n" % exc)
                    return
                if not isinstance(data, dict):
                    return
                cache = {
                    "at": datetime.now().astimezone().replace(microsecond=0).isoformat(),
                    "root": self.env.root,
                    "deep": True,
                    "fail": data.get("fail") or [],
                    "warn": data.get("warn") or [],
                    "ok": data.get("ok") or [],
                }
                with suppress(OSError):
                    write_json_atomic(self.env.audit_cache, cache)
            elif os.path.isfile(self.env.status_script):
                proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本/常量
                    [sys.executable, self.env.status_script, "--json", "--deep", "--root", self.env.root],
                    cwd=self.env.root,
                    env=self.env.child_env(),
                    capture_output=True,
                    text=True,
                    timeout=180,
                )
                if proc.returncode != 0 and job_id and hasattr(self, "runner"):
                    self.runner._log(
                        job_id,
                        "[体检缓存] ops_status rc=%d：%s\n"
                        % (proc.returncode, (proc.stderr or proc.stdout).strip()[-200:]),
                    )
        except (OSError, subprocess.SubprocessError) as exc:
            if job_id and hasattr(self, "runner"):
                self.runner._log(job_id, "[体检缓存] 刷新失败：%s\n" % exc)
        finally:
            self.invalidate_status()

    def _audit_worker(self):
        lock = self._ensure_audit_sync_state()
        try:
            while True:
                with lock:
                    if not self._audit_pending:
                        self._audit_running = False
                        self._audit_done.set()
                        break
                    self._audit_pending = False
                if os.path.isdir(self.env.root) and os.path.exists(self.env.libdb):
                    self._run_audit_refresh()
        finally:
            with lock:
                self._audit_running = False
                self._audit_done.set()
            self.invalidate_status()

    def schedule_audit_refresh(self):
        """合并去重后台刷新体检缓存，避免写入后「体检提醒」亮过期警告。"""
        if not os.path.exists(self.env.libdb):
            return False
        lock = self._ensure_audit_sync_state()
        with lock:
            self._audit_pending = True
            if self._audit_running:
                return False
            self._audit_running = True
            self._audit_done.clear()
        threading.Thread(target=self._audit_worker, daemon=True).start()
        return True

    def wait_audit_refresh(self, timeout=15.0):
        lock = self._ensure_audit_sync_state()
        with lock:
            ev = self._audit_done
        return ev.wait(timeout)

    def invalidate_status(self):
        lock = getattr(self, "status_lock", None)
        if lock is None:
            return
        with lock:
            self.status_gen = getattr(self, "status_gen", 0) + 1
            self.status_cache = (0.0, None)
            self.status_cache_fp = None
        cat_lock = getattr(self, "_mobile_catalog_lock", None)
        if cat_lock is not None:
            with cat_lock:
                self._mobile_catalog_cache = None
        else:
            self._mobile_catalog_cache = None
        env = getattr(self, "env", None)
        cache_file = getattr(env, "status_cache_file", None) if env is not None else None
        if cache_file:
            with suppress(OSError):
                os.remove(cache_file)

    def _status_fingerprint(self):
        env = getattr(self, "env", None)
        if env is None:
            return None
        targets = (
            ("libdb", env.libdb),
            ("ledger_db", os.path.join(env.cat, "ledger.db")),
            ("class_csv", os.path.join(env.cat, "分类表.csv")),
            ("indexdb", env.indexdb),
            ("emb_db", os.path.join(env.root, "build", "检索", "embeddings", "emb.db")),
            ("catalog_csv", env.catalog_csv),
            ("audit_cache", env.audit_cache),
            ("books", env.lib),
            ("inbox", env.inbox),
            ("batches", env.batches),
            ("views_awards", os.path.join(env.views, "奖项")),
            ("settings", env.settings),
        )
        fp = []
        for name, path in targets:
            try:
                st = os.stat(path)
                fp.append([name, int(st.st_mtime_ns), int(st.st_size)])
            except OSError:
                fp.append([name, 0, 0])
        return fp

    def _can_use_disk_status_cache(self):
        env = getattr(self, "env", None)
        if env is None or os.environ.get("OPS_STATUS_FIXTURE"):
            return False
        cache_file = getattr(env, "status_cache_file", None)
        if not cache_file:
            return False
        return os.path.realpath(env.scripts) == os.path.realpath(_package_scripts())

    def _read_disk_status_cache(self, expected_fp):
        if expected_fp is None or not self._can_use_disk_status_cache():
            return None
        data = read_json(self.env.status_cache_file)
        if not isinstance(data, dict):
            return None
        if data.get("schema") != 1:
            return None
        if os.path.realpath(str(data.get("root") or "")) != os.path.realpath(self.env.root):
            return None
        if data.get("fingerprint") != expected_fp:
            return None
        payload = data.get("value")
        if not isinstance(payload, dict) or payload.get("state") == "unknown":
            return None
        return payload

    def _write_disk_status_cache(self, fp, value):
        if fp is None or not self._can_use_disk_status_cache():
            return
        if not isinstance(value, dict) or value.get("state") == "unknown":
            return
        doc = {
            "schema": 1,
            "root": self.env.root,
            "at": time.time(),
            "fingerprint": fp,
            "value": value,
        }
        with suppress(OSError):
            write_json_atomic(self.env.status_cache_file, doc)

    def _patch_live_status(self, value):
        if not isinstance(value, dict) or not hasattr(self, "store") or not hasattr(self, "runner"):
            return value
        out = dict(value)
        counts = self.store.counts()
        snap = self.runner.snapshot()
        snap["audit_refreshing"] = bool(getattr(self, "_audit_running", False))
        out["ops"] = snap
        out["state_counts"] = counts
        if isinstance(out.get("status"), dict):
            st = dict(out["status"])
            jobs = dict(st.get("jobs") or {})
            jobs["queued"] = counts.get("queued", 0)
            jobs["running"] = counts.get("running", 0)
            jobs["awaiting_review"] = counts.get("awaiting_review", 0)
            jobs["failed"] = counts.get("failed", 0)
            st["jobs"] = jobs
            out["status"] = st
        return out

    def _swr_refresh(self, gen):
        lock = self.status_lock
        try:
            fp_before = self._status_fingerprint()
            value = self._load_status(deep=False)
            stored = False
            with lock:
                if gen + 1 == self.status_gen:
                    self.status_cache = (time.time(), value)
                    self.status_cache_fp = fp_before
                    stored = True
            if stored:
                self._write_disk_status_cache(fp_before, value)
        except Exception:
            traceback.print_exc()
        finally:
            with lock:
                self._swr_running = False

    # ---- status ----------------------------------------------------
    def status(self, refresh=False, deep=False):
        if deep:
            refresh = True
        lock = self.status_lock
        cur_fp = self._status_fingerprint() if not refresh else None
        cold_ev = None
        wait_ev = None
        need_disk_check = False
        gen = 0
        with lock:
            _at, value = self.status_cache
            cached_fp = getattr(self, "status_cache_fp", None)
            if not refresh and value is not None:
                if cached_fp == cur_fp:
                    self.status_cache = (time.time(), value)
                    return self._patch_live_status(value)
                if not getattr(self, "_swr_running", False):
                    self._swr_running = True
                    gen = self.status_gen
                    self.status_gen += 1
                    threading.Thread(target=self._swr_refresh, args=(gen,), daemon=True).start()
                return self._patch_live_status(value)
            if not refresh and value is None and self._can_use_disk_status_cache():
                need_disk_check = True
            elif not refresh:
                existing = getattr(self, "_cold_event", None)
                if existing is not None:
                    wait_ev = existing
                else:
                    cold_ev = threading.Event()
                    self._cold_event = cold_ev
                    gen = self.status_gen
                    self.status_gen += 1
            else:
                gen = self.status_gen
                self.status_gen += 1
        if need_disk_check:
            disk_val = self._read_disk_status_cache(cur_fp)
            if disk_val is not None:
                with lock:
                    if self.status_cache[1] is None:
                        self.status_cache = (time.time(), disk_val)
                        self.status_cache_fp = cur_fp
                return self._patch_live_status(disk_val)
            with lock:
                _at, value = self.status_cache
                if value is not None:
                    return self._patch_live_status(value)
                existing = getattr(self, "_cold_event", None)
                if existing is not None:
                    wait_ev = existing
                else:
                    cold_ev = threading.Event()
                    self._cold_event = cold_ev
                    gen = self.status_gen
                    self.status_gen += 1
        if wait_ev is not None:
            wait_ev.wait(timeout=30.0)
            with lock:
                _, cached = self.status_cache
            if cached is not None:
                return self._patch_live_status(cached)
            with lock:
                gen = self.status_gen
                self.status_gen += 1
        try:
            # _load_status 必须在锁外跑：一次刷新不该把别的状态请求一起堵住。
            # gen 保证先发起的慢刷新不能盖掉后发起的新结果。
            fp_before = self._status_fingerprint()
            value = self._load_status(deep=deep)
            stored = False
            with lock:
                if gen + 1 == self.status_gen:
                    self.status_cache = (time.time(), value)
                    self.status_cache_fp = fp_before
                    stored = True
            if stored:
                self._write_disk_status_cache(fp_before, value)
            return value
        finally:
            if cold_ev is not None:
                with lock:
                    if getattr(self, "_cold_event", None) is cold_ev:
                        self._cold_event = None
                cold_ev.set()

    def _load_status(self, deep=False):
        script = self.env.status_script
        source, payload, error = "missing", None, None
        fixture = os.environ.get("OPS_STATUS_FIXTURE")
        use_inproc = (
            not fixture
            and os.path.realpath(self.env.scripts) == os.path.realpath(_package_scripts())
            and os.path.exists(script)
        )
        if use_inproc:
            try:
                os_mod = _ops_status_module()
                with _INPROC_STATUS_LOCK:
                    payload = os_mod.collect(os_mod.Paths(self.env.root), deep=deep)
                source = "script"
            except Exception as exc:
                error = "ops_status.py 出错：%s" % exc
        elif os.path.exists(script):
            argv = [sys.executable, script, "--json", "--root", self.env.root]
            if deep:
                argv.append("--deep")
            try:
                proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本/常量，不含外部输入
                    argv, cwd=self.env.root, env=self.env.child_env(), capture_output=True, text=True, timeout=120
                )
                if proc.returncode == 0:
                    blob = last_json_blob(proc.stdout)
                    if isinstance(blob, dict):
                        payload, source = blob, "script"
                    else:
                        error = "ops_status.py 输出不是 JSON"
                else:
                    error = (proc.stderr or proc.stdout or "").strip()[-300:]
            except subprocess.TimeoutExpired:
                error = "ops_status.py 超时"
            except OSError as exc:
                error = "ops_status.py 起不来：%s" % exc
        if payload is None and fixture:
            blob = read_json(fixture)
            if isinstance(blob, dict):
                payload, source = blob, "fixture"
            else:
                error = (error or "") + " fixture 读不出"
        if payload is None:
            payload = {
                "at": now_iso(),
                # 脚本没跑起来时计数一律 None（未知），别拿 0 冒充读数；前端按「—」渲染。
                "books": None,
                "books_readable": None,
                "stats_chapters": None,
                "stats_chars": None,
                "stats_built_at": "",
                "md_done": 0,
                "zero_chapter_done": None,
                "pending": {"pdf": 0, "txt": 0, "djvu": 0},
                "inbox": {"files": 0, "items": []},
                "ledger": {"rows": 0, "mtime": None},
                "catalog": {"mtime": None, "unmatched": None, "ok": False},
                "index": {
                    "built_at": None,
                    "paras": 0,
                    "chapters": 0,
                    "books": 0,
                    "lag_books": 0,
                    "lag_chapters": 0,
                    "extra_books": 0,
                    "extra_chapters": 0,
                    "filtered_chapters": 0,
                    "empty_books": 0,
                    "db": None,
                    "ok": False,
                },
                "library": {"db": None, "ok": False},
                "views": {"awards": 0, "broken": 0, "ok": False},
                "md_canonical": {
                    "ok": False,
                    "total": 0,
                    "canonical": 0,
                    "pending": 0,
                    "coverage_pct": 0.0,
                    "single_chapter_pending": 0,
                    "pdf_text_single_pending": 0,
                    "batches": {
                        "batch1_html": 0,
                        "batch2_single_split": 0,
                        "batch3a_pdf_text": 0,
                        "batch3b_other": 0,
                    },
                    "source": "none",
                },
                "audit": {"fail": 0, "warn": 0, "items": [], "at": None, "ran": False, "stale": False},
                "ocr": {"remaining_books": 0, "remaining_pages": 0, "quota": "20000/天"},
                "jobs": {"running": 0, "awaiting_review": 0, "last": None},
                "problems": [],
            }
            error = error or "ops_status.py 未就绪，页面显示空状态"
        complete = source in ("script", "fixture")
        # 三态是给页面与验收用的新字段；ok/error 保持原义，老消费者不受影响。
        #   unknown: 状态脚本没跑成，读数是填的零
        #   degraded: 读到了，但缺库/有问题/体检未跑
        #   ok: 读数完整且没有问题
        problems = payload.get("problems")
        if problems is None:
            problems = []
        elif isinstance(problems, str):
            problems = [problems]
        elif not isinstance(problems, list):
            problems = [str(problems)]
        if error and error not in problems:
            problems.append(error)
        payload["problems"] = problems
        missing = [
            name for name in ("library", "catalog", "index", "views") if (payload.get(name) or {}).get("ok") is False
        ]
        audit = payload.get("audit") or {}
        audit_at = audit.get("at")
        audit_stale = bool(audit.get("stale"))
        if error is not None or not complete:
            state = "unknown"
        elif problems or missing or not audit_at:
            state = "degraded"
        else:
            state = "ok"
        counts = self.store.counts()
        pdf = self.pdf_books_index()
        archived = [row for row in pdf.values() if row["disposition"] in ("gallery", "ja")]
        payload["archive"] = {
            "books": len(archived),
            "pages": sum(int(row["pages"] or 0) for row in archived),
            "gallery": sum(1 for row in archived if row["disposition"] == "gallery"),
            "ja": sum(1 for row in archived if row["disposition"] == "ja"),
        }
        payload["convertible"] = max(0, int(payload.get("pending", {}).get("total") or 0) - len(archived))
        groups = dict(payload.get("pending_groups") or {})
        if not groups:
            pend = payload.get("pending") or {}
            ebooks = lib_common_module().EBOOK_FORMATS
            docs = lib_common_module().DOC_FORMATS
            groups = {
                "ebook": sum(int(pend.get(k) or 0) for k in ebooks),
                "doc": sum(int(pend.get(k) or 0) for k in docs),
                "pdf": int(pend.get("pdf") or 0),
                "other": sum(int(pend.get(k) or 0) for k in pend if k not in (*ebooks, *docs, "pdf", "total")),
            }
        groups["pdf"] = max(0, int(groups.get("pdf") or 0) - len(archived))
        payload["convertible_groups"] = groups
        books_readable = payload.get("books_readable")
        md_done = payload.get("md_done")
        if (
            isinstance(books_readable, int)
            and not isinstance(books_readable, bool)
            and isinstance(md_done, int)
            and not isinstance(md_done, bool)
        ):
            payload["zero_chapter_done"] = max(0, md_done - books_readable)
        elif "zero_chapter_done" not in payload:
            payload["zero_chapter_done"] = None
        payload["prefill_ready"] = os.path.isfile(os.path.join(self.env.cat, "分类预填.csv"))
        payload["jobs"] = {
            "queued": counts.get("queued", 0),
            "running": counts.get("running", 0),
            "awaiting_review": counts.get("awaiting_review", 0),
            "failed": counts.get("failed", 0),
            "last": (self.store.list(limit=1) or [None])[0],
        }
        snap = self.runner.snapshot()
        snap["audit_refreshing"] = bool(getattr(self, "_audit_running", False))
        return {
            "ok": error is None,
            "state": state,
            "complete": complete,
            "stale": not audit_at or audit_stale,
            "missing": missing,
            "source": source,
            "error": error,
            "status": payload,
            "ops": snap,
            "state_counts": counts,
            "at": now_iso(),
        }

    # ---- search ----------------------------------------------------
    def search_health(self):
        out = {"ok": True, "running": False, "url": self.env.search_url, "pid": None, "meta": None, "error": None}
        pid_file = read_json(self.env.search_pid)
        if isinstance(pid_file, dict):
            out["pid"] = pid_file.get("pid")
        try:
            with urllib.request.urlopen(  # noqa: S310 地址来自 Env，默认 http://127.0.0.1:8765
                self.env.search_url + "/api/health", timeout=1.5
            ) as r:
                blob = json.loads(r.read().decode("utf-8"))
            out["running"] = True
            out["meta"] = blob.get("meta")
            # 进程在跑不等于索引健康：把演示侧的降级原因透出来，顶栏点只改提示，不改运行判定。
            out["degraded"] = bool(blob.get("degraded"))
            out["db"] = blob.get("db")
            out["message"] = blob.get("message")
        except (urllib.error.URLError, ValueError, OSError) as exc:
            out["error"] = "%s" % getattr(exc, "reason", exc)
        return out

    def search_start(self):
        health = self.search_health()
        if health["running"]:
            return {"ok": True, "already": True, "health": health}
        script = self.env.demo_server
        if not os.path.exists(script):
            return {"ok": False, "error": "演示页脚本不存在：%s" % self.env.rel(script)}
        if os.path.abspath(script) != os.path.abspath(DEMO_SERVER):
            # 演示页脚本被注入（离线验收）：按注入地址的端口直接拉起它，不碰真 8765。
            return self._start_injected_search(script)
        src_dir = os.path.join(REAL_ROOT, "src")
        if src_dir not in sys.path:
            sys.path.insert(0, src_dir)
        from bookcorpus import app_links

        result = app_links.ensure("search", self.env.root, timeout=8.0)
        if result.get("ok"):
            os.makedirs(self.env.ops, exist_ok=True)
            write_json_atomic(
                self.env.search_pid,
                {"pid": result.get("pid"), "at": now_iso(), "argv": result.get("command") or [sys.executable, script]},
            )
            if self.search_health()["running"]:
                return {"ok": True, "started": True, "pid": result.get("pid")}
            return {
                "ok": False,
                "error": "起来了但 8765 健康检查还没通，看 %s" % result.get("log", "search.log"),
                "pid": result.get("pid"),
            }
        return {"ok": False, "error": str(result.get("error") or "演示页启动失败"), "pid": result.get("pid")}

    def _start_injected_search(self, script):
        """注入模式：拉起注入的演示页脚本并在注入地址上等健康；只给离线验收用。"""
        port = urlparse(self.env.search_url).port or 80
        os.makedirs(self.env.ops, exist_ok=True)
        cmd = [sys.executable, script, "--port", str(port), "--root", self.env.root]
        with open(self.env.search_log, "ab") as fh:
            fh.write(("\n=== start %s %s ===\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), " ".join(cmd))).encode())
            fh.flush()
            proc = subprocess.Popen(  # noqa: S603 argv 固定为解释器+注入的本地演示页脚本，不含外部输入
                cmd,
                cwd=self.env.root,
                stdin=subprocess.DEVNULL,
                stdout=fh,
                stderr=subprocess.STDOUT,
                **platform_proc.detached_popen_kwargs(),
            )
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            if self.search_health()["running"]:
                write_json_atomic(self.env.search_pid, {"pid": proc.pid, "at": now_iso(), "argv": cmd})
                return {"ok": True, "started": True, "pid": proc.pid}
            if proc.poll() is not None:
                break
            time.sleep(0.05)
        platform_proc.terminate_tree(proc.pid, grace_sec=1.0)
        return {"ok": False, "error": "演示页没起来：%s" % self.env.rel(self.env.search_log), "pid": proc.pid}

    # ---- read-only data --------------------------------------------
    def db_rows(self, sql, args=()):
        path = self.env.libdb
        if not os.path.exists(path):
            raise FileNotFoundError("library.db 不存在")
        conn = sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=5)
        conn.row_factory = sqlite3.Row
        try:
            return [dict(r) for r in conn.execute(sql, args).fetchall()]
        finally:
            conn.close()

    def pending(self):
        return self.db_rows(
            "SELECT p.uid, p.title, p.subject1, p.subject2, p.format, s.bytes,"
            " s.file, b.path, b.series, b.volume, b.author"
            " FROM v_pending_md p JOIN book b ON b.uid = p.uid"
            " LEFT JOIN source s ON s.uid = p.uid AND s.primary_src = 1"
            " ORDER BY p.uid"
        )

    def _scan_inbox(self):
        items, ignored = [], []
        accept = lib_common_module().ACCEPT_EXTS
        if os.path.isdir(self.env.inbox):
            for name in sorted(os.listdir(self.env.inbox)):
                path = os.path.join(self.env.inbox, name)
                if not os.path.isfile(path) or name.startswith(".") or name.endswith(".part"):
                    continue
                if name.lower() in ("readme.md", "readme.txt"):
                    # 与 ingest scan 的跳过规则一致：说明文件不是书
                    continue
                st = os.stat(path)
                entry = {
                    "name": name,
                    "bytes": st.st_size,
                    "format": os.path.splitext(name)[1].lstrip(".").lower(),
                    "mtime": datetime.fromtimestamp(st.st_mtime).astimezone().isoformat(timespec="seconds"),
                }
                if os.path.splitext(name)[1].lower() not in accept:
                    ignored.append(entry)
                    continue
                items.append(entry)
        return items, ignored

    def inbox(self):
        return self._scan_inbox()[0]

    def inbox_ignored(self):
        return self._scan_inbox()[1]

    def split_books(self, batch):
        # 批次名直接来自查询串：点段与路径分隔符一律不收，且必须真的是
        # 工作区/批次/ 下的一层目录（POST 侧 split_target 同一道门）
        batch_dir = safe_batch_dir(self.env, batch)
        if batch_dir is None:
            return []
        logs = os.path.join(batch_dir, "logs")
        out = []
        if not os.path.isdir(logs):
            return out

        for name in sorted(os.listdir(logs)):
            if not name.endswith(".json"):
                continue
            row = read_json(os.path.join(logs, name))
            if not isinstance(row, dict):
                continue
            out.append(
                {
                    "uid": row.get("uid") or name[:-5],
                    "title": row.get("title"),
                    "status": row.get("status"),
                    "verify_rc": row.get("verify_rc"),
                    "audit_rc": row.get("audit_rc"),
                    "audit_ratio": row.get("audit_ratio"),
                    "chapters": row.get("chapters"),
                    "images": row.get("images"),
                    "fix": len(row.get("fix") or []) if isinstance(row.get("fix"), list) else row.get("fix"),
                    "dest": row.get("dest"),
                    "previous": row.get("previous"),
                    "note": row.get("note"),
                }
            )
        return out

    def pdf_queue(self):
        triage = read_table(self.env.root, os.path.join(TRIAGE_PDF_DIR, "triage_final.csv"), ",")
        skip = read_table(self.env.root, os.path.join(TRIAGE_PDF_DIR, "skip_list.tsv"))
        defer = read_table(self.env.root, os.path.join(OCR_BATCH, "defer", "lang.tsv"))
        work = read_table(self.env.root, os.path.join(OCR_BATCH, "worklist.tsv"))
        logs_dir = os.path.join(self.env.root, OCR_BATCH, "logs")
        done = {}
        if os.path.isdir(logs_dir):
            for name in os.listdir(logs_dir):
                if name.endswith(".json"):
                    row = read_json(os.path.join(logs_dir, name)) or {}
                    done[name[:-5]] = row.get("status")
        groups = collections.OrderedDict(
            (k, {"route": k, "books": 0, "pages": 0, "uids": []})
            for k in ("OCR", "本地抽文本", "不转-记图册", "人工确认", "日文暂缓")
        )
        for row in triage:
            route = (row.get("route") or "").strip()
            if not route:
                continue
            key = route if route in groups else "人工确认"
            groups[key]["books"] += 1
            groups[key]["pages"] += int(float(row.get("pages") or 0))
            groups[key]["uids"].append(row.get("uid"))
        ja_rows = [r for r in defer if (r.get("lang") or "").strip() == "ja"]
        ja_deferred = {r.get("uid") for r in ja_rows}
        groups["日文暂缓"] = {
            "route": "日文暂缓",
            "books": len(ja_rows),
            "pages": sum(int(float(r.get("pages") or 0)) for r in ja_rows),
            "uids": [r.get("uid") for r in ja_rows],
        }
        batch_landed = sum(1 for uid, status in done.items() if status in ("landed", "skipped-has-md", "accepted"))
        remaining = [r for r in work if r.get("uid") not in done]
        counts = collections.Counter(s for s in done.values() if s)
        # 分账只算 worklist 里的书：logs 里可能有别的批次顺带跑过的 uid，
        # 拿 len(work)-landed-failed-staged 减出来的数不是划分。
        work_uids = [r.get("uid") for r in work if r.get("uid")]
        mine = collections.Counter(done[uid] for uid in work_uids if done.get(uid))
        landed = sum(n for status, n in mine.items() if status in PDF_OK_STATUSES)
        failed = sum(n for status, n in mine.items() if status in PDF_FAIL_STATUSES)
        deferred = sum(n for status, n in mine.items() if status in PDF_DEFER_STATUSES)
        staged = sum(n for status, n in mine.items() if status in PDF_STAGED_STATUSES)
        manifest_counts = pdf_manifest_counts(self.env.root, [(uid, done.get(uid)) for uid in work_uids])
        # 没 log 的书才是真的没开跑：有 log 但状态不认识的不能算未开跑
        untouched = sum(1 for uid in work_uids if not done.get(uid))
        batch = {
            "name": os.path.basename(OCR_BATCH),
            "readonly": True,
            "worklist": len(work),
            "landed": batch_landed,
            "remaining_books": len(remaining),
            "remaining_pages": sum(int(float(r.get("pages") or 0)) for r in remaining),
            "quota": "20000/天",
            "partition": {
                "landed": landed,
                "failed": failed,
                "staged": staged,
                "deferred": deferred,
                "untouched": untouched,
                # landed 的细分，不参与 left 求和：partial 的书已经落地，只是有读不出的页。
                "partial": manifest_counts["partial"],
                "content_complete": manifest_counts["content_complete"],
                "left": failed + staged + deferred + untouched,
            },
            "status_counts": counts,
        }
        return {
            "groups": list(groups.values()),
            "skip": len(skip),
            "deferred": deferred,
            "deferred_ja": len(ja_deferred),
            "batch": batch,
            "triage_path": os.path.join(TRIAGE_PDF_DIR, "triage_final.csv"),
        }

    def pdf_batches(self):
        """后建的批次盖前面的那一份。"""
        root = self.env.batches
        if not os.path.isdir(root):
            return []
        return [
            os.path.join("工作区", "批次", name)
            for name in sorted(os.listdir(root))
            if name.startswith(TRIAGE_BATCH_PREFIX) and os.path.isdir(os.path.join(root, name))
        ]

    def pdf_last_status(self):
        out = {}
        for rel in [OCR_BATCH, *self.pdf_batches()]:
            logs = os.path.join(self.env.root, rel, "logs")
            if not os.path.isdir(logs):
                continue
            for name in sorted(os.listdir(logs)):
                if not name.endswith(".json"):
                    continue
                row = read_json(os.path.join(logs, name)) or {}
                out[row.get("uid") or name[:-5]] = row.get("status")
        return out

    def job_argvs(self, job_id):
        commands = read_json(os.path.join(self.env.job_dir(job_id), "commands.json")) or []
        argvs = [c.get("argv") or [] for c in commands if isinstance(c, dict)]
        row = self.store.get(job_id) or {}
        if row.get("argv"):
            with suppress(ValueError):
                argvs.append(json.loads(row["argv"]))
        return argvs

    def pdf_running(self):
        out = set()
        for row in self.store.list(limit=500):
            if row.get("kind") != "pdf.run" or row.get("state") not in ("queued", "running"):
                continue
            for argv in self.job_argvs(row["id"]):
                for seq, part in enumerate(argv):
                    if part in ("--uids", "--only") and seq + 1 < len(argv):
                        out.update(u.strip() for u in str(argv[seq + 1]).split(",") if u.strip())
        return out

    def pdf_probe(self, items):
        out, todo = {}, []
        with self.pdf_page_lock:
            for uid, rel in items:
                try:
                    st = os.stat(os.path.join(self.env.root, rel) if rel else "")
                except OSError:
                    continue
                stamp = (st.st_mtime_ns, st.st_size)
                hit = self.pdf_page_cache.get(uid)
                if hit and hit[0] == stamp:
                    out[uid] = {"pages": hit[1], "text": hit[2]}
                else:
                    todo.append((uid, rel, stamp))
        if not todo:
            return out

        # 探针失败过就安静 30 秒：已缓存的命中照常返回，未命中的先留空，
        # 别让每次 /api/status 都再起一次注定失败的子进程。
        if time.time() < self.pdf_probe_down_until:
            return out

        interpreter = pdf_interpreter(self.env)
        if not os.path.isfile(interpreter):
            self.pdf_probe_down_until = time.time() + PDF_PROBE_RETRY
            return out

        payload = json.dumps([{"uid": uid, "path": rel} for uid, rel, _stamp in todo], ensure_ascii=False)
        try:
            proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本/常量，不含外部输入
                [interpreter, "-c", PDF_PAGE_SCRIPT],
                input=payload,
                cwd=self.env.root,
                env=self.env.child_env(),
                capture_output=True,
                text=True,
                timeout=30,
            )
        except (OSError, subprocess.SubprocessError):
            self.pdf_probe_down_until = time.time() + PDF_PROBE_RETRY
            return out

        if proc.returncode != 0:
            self.pdf_probe_down_until = time.time() + PDF_PROBE_RETRY
            return out

        # 成功一次就恢复：解释器补上或临时故障过去，下一次请求立刻重试
        self.pdf_probe_down_until = 0.0
        blob = {}
        tail = (proc.stdout or "").strip().splitlines()
        if tail:
            try:
                blob = json.loads(tail[-1])
            except ValueError:
                blob = {}
        if not isinstance(blob, dict):
            blob = {}
        with self.pdf_page_lock:
            for uid, _rel, stamp in todo:
                item = blob.get(uid)
                if not isinstance(item, dict):
                    continue
                try:
                    pages = int(item["pages"])
                except (KeyError, TypeError, ValueError):
                    continue
                text = 1 if item.get("text") else 0
                self.pdf_page_cache[uid] = (stamp, pages, text)
                out[uid] = {"pages": pages, "text": text}
        return out

    def pdf_books_index(self):
        try:
            pending = self.db_rows(PENDING_PDF_SQL)
            landed = {r["uid"] for r in self.db_rows("SELECT uid FROM derived WHERE kind='md' AND status='done'")}
        except FileNotFoundError:
            return {}
        pages, route = {}, {}
        # 先读全局普查表（542 行），再用 ops 批次覆盖：ops 批次只记当天改过的书，
        # 只读它会把普查里已有的 route 全丢掉，清单页整片变「未分诊」。
        for row in read_table(self.env.root, os.path.join(TRIAGE_PDF_DIR, "triage_final.csv"), ","):
            uid = row.get("uid")
            if not uid:
                continue
            route[uid] = row.get("route") or ""
            pages[uid] = row.get("pages")
        for row in (
            read_table(self.env.root, PDF_WORKLIST)
            + read_table(self.env.root, PDF_SKIP_LIST)
            + read_table(self.env.root, PDF_DEFER)
        ):
            uid = row.get("uid")
            if uid and not pages.get(uid):
                pages[uid] = row.get("pages")
        for rel in self.pdf_batches():
            for row in read_table(self.env.root, os.path.join(rel, "triage_final.csv"), ","):
                uid = row.get("uid")
                if not uid:
                    continue
                route[uid] = row.get("route") or ""
                if row.get("pages"):
                    pages[uid] = row.get("pages")
        skipped = {r["uid"]: r for r in read_table(self.env.root, PDF_SKIP_LIST) if r.get("uid")}
        japanese = {r.get("uid") for r in read_table(self.env.root, PDF_DEFER) if (r.get("lang") or "").strip() == "ja"}
        last = self.pdf_last_status()
        running = self.pdf_running()
        books = {}
        for row in pending:
            uid = row["uid"]
            r = route.get(uid)
            if r in PDF_CONVERT_ROUTES:
                disposition = "convert"
            elif r == "不转-记图册":
                disposition = "gallery"
            elif r == "日文暂缓":
                disposition = "ja"
            elif uid in skipped:
                disposition = "gallery"
            elif uid in japanese:
                disposition = "ja"
            else:
                disposition = "untriaged"
            if uid in landed:
                progress = "landed"
            elif uid in running:
                progress = "running"
            elif last.get(uid) in PDF_FAIL_STATUSES:
                progress = "failed"
            elif last.get(uid) in PDF_DEFER_STATUSES:
                progress = "deferred"
            elif last.get(uid) in PDF_STAGED_STATUSES:
                progress = "staged"
            else:
                progress = "todo"
            try:
                count = int(float(pages.get(uid) or 0)) or None
            except (TypeError, ValueError):
                count = None
            manifest_state = pdf_manifest_state(self.env.root, uid)
            books[uid] = {
                "uid": uid,
                "title": row.get("title"),
                "subject1": row.get("subject1") or "",
                "subject2": row.get("subject2") or "",
                "pages": count,
                "disposition": disposition,
                "route": route.get(uid) if disposition == "convert" else None,
                "progress": progress,
                "partial": manifest_state == "partial",
                "content_complete": manifest_state == "content_complete",
                "recheck": disposition == "gallery" and recheck_row(skipped.get(uid)),
                "why": (skipped.get(uid) or {}).get("why") if disposition == "gallery" else None,
                "last": last.get(uid),
                "has_md": os.path.isdir(os.path.join(self.env.lib, uid, "md")),
            }
        todo = [
            (row["uid"], row.get("file") or "")
            for row in pending
            if books[row["uid"]]["pages"] is None or books[row["uid"]]["disposition"] == "untriaged"
        ]
        probe = self.pdf_probe(todo)
        for uid, info in probe.items():
            if uid not in books:
                continue
            if books[uid]["pages"] is None:
                books[uid]["pages"] = info["pages"]
            books[uid]["text_layer"] = (info["text"] == 1) if info["text"] is not None else None
        suggestions = self.pdf_suggestions([uid for uid, row in books.items() if row["disposition"] == "untriaged"])
        for uid, row in books.items():
            row.setdefault("text_layer", None)
            hit = suggestions.get(uid)
            row["suggestion"] = (
                {
                    "route": hit["route"],
                    "confidence": hit["confidence"],
                    "reason": hit["reason"],
                    "manual": bool(hit.get("manual")),
                }
                if hit
                else None
            )
            row["suggest_job"] = hit["job"] if hit else None
        return dict(sorted(books.items()))

    def pdf_today(self):
        """只有真走 OCR 的书占当天额度：skipped-has-md 没提交，text 路线不花额度，
        deferred 是没提交成的，都不算。"""
        logs = os.path.join(self.env.batches, TRIAGE_BATCH_PREFIX + time.strftime("%Y-%m-%d"), "logs")
        used = 0
        if os.path.isdir(logs):
            for name in os.listdir(logs):
                if not name.endswith(".json"):
                    continue
                row = read_json(os.path.join(logs, name)) or {}
                if row.get("status") == "skipped-has-md":
                    continue
                if row.get("route") == "text" or row.get("status") == "deferred":
                    continue
                with suppress(TypeError, ValueError):
                    used += int(float(row.get("pages") or 0))
        return {"used": used, "cap": PDF_DAILY_CAP}

    def pdf_triage_jobs(self):
        """全部分诊任务，新的在前。不按状态筛：结果落盘就属于那本书，任务后来

        失败、被取消、还在跑，都不该让已经出来的建议和分诊行消失。
        同一秒建的任务按 id 排是随机的，rowid 才是真的先后。
        """
        jobs = [row for row in self.store.list(limit=500) if row.get("kind") == "pdf.triage"]
        return sorted(jobs, key=lambda row: (row.get("seq") or 0, row.get("created") or ""), reverse=True)

    def pdf_suggestions(self, uids):
        out, want = {}, set(uids)
        for job in self.pdf_triage_jobs():
            left = want - set(out)
            if not left:
                break
            job_dir = self.env.job_dir(job["id"])
            results = {}
            single = read_json(os.path.join(job_dir, "result.json"))
            if isinstance(single, dict) and single.get("uid"):
                results[single["uid"]] = single
            try:
                names = os.listdir(job_dir)
            except OSError:
                names = []
            for name in names:
                if name not in left:
                    continue
                batch_one = read_json(os.path.join(job_dir, name, "result.json"))
                if isinstance(batch_one, dict) and batch_one.get("uid") == name:
                    results[name] = batch_one
            for uid, result in results.items():
                if uid not in left:
                    continue
                model = result.get("model") or {}
                # 分诊脚本把「拿不准」记成人工确认（模型漏字段时也是它）：这是个
                # 一等结果，丢掉它会让页面以为没建议，反复重跑烧模型
                route = model.get("route") or "人工确认"
                if route not in PDF_ROUTES:
                    continue
                out[uid] = {
                    "route": route,
                    "confidence": model.get("confidence"),
                    "reason": model.get("reason") or "",
                    "job": job["id"],
                    "manual": route == "人工确认",
                }
        return out

    def pdf_triage_info(self, uid):
        """取最新分诊结果、指标与缩略图相对路径（支持单本和批量分诊）。"""
        for job in self.pdf_triage_jobs():
            jdir = self.env.job_dir(job["id"])
            for sub in (uid, ""):
                base = os.path.join(jdir, sub) if sub else jdir
                res = read_json(os.path.join(base, "result.json"))
                if not isinstance(res, dict) or res.get("uid") != uid:
                    continue
                thumbs = []
                for rel in res.get("thumbs") or []:
                    cand = os.path.join(base, str(rel))
                    if os.path.isfile(cand):
                        thumbs.append(self.env.rel(cand))
                return {"job_id": job["id"], "result": res, "thumbs": thumbs}
        return None

    def next_uid(self):
        """基于现有人账与 library.db 算下一个可用 Bxxxx。"""
        nums = []
        with suppress(Exception):
            for r in self._ledger_mod().categories(root=self.env.root, create=False):
                m = re.match(r"^B(\d+)$", str(r.get("uid") or ""))
                if m:
                    nums.append(int(m.group(1)))
        with suppress(Exception):
            for r in self.db_rows("SELECT uid FROM book"):
                m = re.match(r"^B(\d+)$", str(r.get("uid") or ""))
                if m:
                    nums.append(int(m.group(1)))
        return "B%04d" % (max(nums) + 1 if nums else 1)

    def pdf_triage_row(self, uid, index):
        for job in self.pdf_triage_jobs():
            for rel in (
                os.path.join("jobs", job["id"], uid, "triage.csv"),
                os.path.join("jobs", job["id"], "triage.csv"),
            ):
                for row in read_table(self.env.ops, rel, ","):
                    if row.get("uid") == uid:
                        return row, (row.get("verdict") or "").strip()
        sources = [os.path.join(rel, "triage_final.csv") for rel in reversed(self.pdf_batches())]
        sources.append(os.path.join(TRIAGE_PDF_DIR, "triage_final.csv"))
        for rel in sources:
            for row in read_table(self.env.root, rel, ","):
                if row.get("uid") == uid:
                    return row, (row.get("verdict") or "").strip()
        work = {r.get("uid"): r for r in read_table(self.env.root, PDF_WORKLIST)}
        book = index.get(uid) or {}
        return {
            "uid": uid,
            "title": book.get("title") or "",
            "subject1": book.get("subject1") or "",
            "subject2": book.get("subject2") or "",
            "class": (work.get(uid) or {}).get("class") or "",
            "route": "",
            "pages": "" if book.get("pages") is None else book["pages"],
            "mb": "",
            "note": "",
            "verdict": "",
        }, ""

    def pdf_metrics_dir(self, uid):
        """分诊产物目录：与 pdf_triage_row 同一顺序，新的任务先看。

        triage.csv 里的 uid 必须对上：批量分诊的一份表是整批的，认错目录会把
        别的书的 census 并到这本书名下。找不到就返回 None。
        """
        for job in self.pdf_triage_jobs():
            job_dir = self.env.job_dir(job["id"])
            for src in (os.path.join(job_dir, uid), job_dir):
                for row in read_table(self.env.ops, os.path.join(src, "triage.csv"), ","):
                    if row.get("uid") == uid:
                        return src
        return None

    def merge_pdf_metrics(self, batch_dir, src_dir, uid):
        """把分诊目录里的 census/text/scan.jsonl 按 uid 并进当天批次账。

        pdf_apply_review.py 靠这三份算 image_share 与 measure；不搬过去，改写出的
        triage_final.csv 这两列恒空。找不到源文件就跳过。
        """
        for name in PDF_METRIC_FILES:
            src = os.path.join(src_dir, name)
            if not os.path.isfile(src):
                continue
            rows = []
            with open(src, encoding="utf-8") as fh:
                for line in fh:
                    if not line.strip():
                        continue
                    with suppress(ValueError):
                        rows.append(json.loads(line))
            merge_jsonl(os.path.join(batch_dir, name), rows, uid)

    def pdf_settle(self, items, index):
        batch = TRIAGE_BATCH_PREFIX + time.strftime("%Y-%m-%d")
        batch_dir = os.path.join(self.env.batches, batch)
        os.makedirs(batch_dir, exist_ok=True)
        review_dir = os.path.join(batch_dir, "review")
        batch_triage = os.path.join(batch_dir, "triage.csv")
        for item in items:
            uid, route = item["uid"], item["route"]
            row, verdict = self.pdf_triage_row(uid, index)
            row["route"] = route
            upsert_csv(batch_triage, row, list(row.keys()))
            suggestion = item.get("suggestion") or {}
            review = {
                "uid": uid,
                "verdict": item.get("verdict") or verdict or route,
                "evidence": "",
                "route": route,
                "reason": item.get("reason") or "在 PDF 清单里改处置",
                "model": (
                    {
                        "route": suggestion.get("route"),
                        "confidence": suggestion.get("confidence"),
                        "reason": suggestion.get("reason") or "",
                        "at": now_iso(),
                    }
                    if suggestion.get("route")
                    else None
                ),
                "at": now_iso(),
            }
            write_json_atomic(os.path.join(review_dir, uid + ".json"), review)
            # carry/forced 的书分诊指标还在 job 目录里；不并进当天批次，
            # apply_review 的 image_share 恒空。此处已在 settle_pdf 的锁里，别再套锁。
            metrics_dir = self.pdf_metrics_dir(uid)
            if metrics_dir:
                self.merge_pdf_metrics(batch_dir, metrics_dir, uid)
        command = make_cmd(
            self.env,
            "apply_review",
            "pdf_apply_review.py",
            [
                "--batch",
                batch,
                "--triage",
                self.env.rel(batch_triage),
                "--out-dir",
                self.env.rel(batch_dir),
                "--review",
                self.env.rel(review_dir),
            ],
        )
        return batch, command

    def retire_search(self, query):
        like = "%%%s%%" % query
        rows = self.db_rows(
            "SELECT uid, title, author, path, subject1, subject2, series, volume,"
            " retention FROM book WHERE uid=? OR title LIKE ? OR author LIKE ?"
            " ORDER BY uid LIMIT 30",
            (query, like, like),
        )
        return self._retire_enrich(rows)

    def retire_drop(self, limit=100):
        """账表里保留=drop 的书。删书页先列这一队，不用再靠搜。"""
        rows = self.db_rows(
            "SELECT uid, title, author, path, subject1, subject2, series, volume,"
            " retention FROM book WHERE retention='drop' ORDER BY uid LIMIT ?",
            (limit,),
        )
        return self._retire_enrich(rows)

    def _retire_enrich(self, rows):
        for row in rows:
            row["sources"] = self.db_rows(
                "SELECT file, format, bytes, sha256, primary_src FROM source WHERE uid=?", (row["uid"],)
            )
            md = self.db_rows("SELECT chapters, bytes, status FROM derived WHERE uid=? AND kind='md'", (row["uid"],))
            row["md"] = md[0] if md else None
            row["awards"] = self.db_rows("SELECT award, year, result FROM book_award WHERE uid=?", (row["uid"],))
            row["retired"] = self._retired(row["uid"])
        return rows

    # ---- 账表（tables/ledger.db 的人账与检索词表，读改写都走 lib_common） ----
    @staticmethod
    def _ledger_mod():
        scripts = _package_scripts()
        if scripts not in sys.path:
            sys.path.insert(0, scripts)
        import lib_common as LC

        return LC

    def ledger_tables(self):
        LC = self._ledger_mod()
        root = self.env.root
        p = LC.ledger_path(root)
        out = {
            "ok": True,
            "ledger_db": p if os.path.isfile(p) else None,
            "ledger": LC.categories(root=root),
        }
        out["ledger"].sort(key=lambda r: r.get("uid") or "")
        return out

    def ledger_row_put(self, payload):
        LC = self._ledger_mod()
        row = payload.get("row")
        if not isinstance(row, dict) or not str(row.get("uid") or "").strip():
            raise ValueError("row.uid 为空")
        uid = str(row["uid"]).strip()
        if not re.match(r"^B\d{4}$", uid):
            raise ValueError("uid 形如 B1234")
        stamp = ""
        with ledger_lock(self.env):
            # 读已知 uid 与现有行都放进锁里：锁外读、锁内写会让并发的删行
            # 与这里的 upsert 互相插回已删的 uid
            known = {r["uid"]: r for r in LC.categories(root=self.env.root, create=False)}
            if uid not in known:
                raise ValueError("人账里没有 %s，新书走「新书导入」，不在这里加" % uid)
            old = known[uid]
            # 只覆盖请求里出现的键。category_put 是整行 upsert，缺键用默认值
            # 会清掉备注/保留/作者层/正式书名（页面只改一个字段时就会发生）
            clean = {"uid": uid}
            for key, _default in (
                ("一级", ""),
                ("二级", ""),
                ("作者层", "0"),
                ("保留", "keep"),
                ("正式书名", ""),
                ("备注", ""),
            ):
                value = row[key] if key in row and row[key] is not None else old.get(key)
                clean[key] = "" if value is None else str(value).strip()
            clean["作者层"] = clean["作者层"] or "0"
            clean["保留"] = clean["保留"] or "keep"
            if clean["保留"] not in ("keep", "review", "drop"):
                raise ValueError("保留只收 keep、review、drop")
            if not clean["一级"]:
                raise ValueError("一级不能为空")
            stamp = LC.category_put(clean, updated_by="ops", root=self.env.root)
        sync_res = self.sync_metadata_fast()
        return {"ok": True, "uid": uid, "updated_at": stamp, **sync_res}

    def ledger_rows_delete(self, payload):
        LC = self._ledger_mod()
        uids = [str(u).strip() for u in (payload.get("uids") or []) if str(u).strip()]
        if not uids:
            raise ValueError("uids 为空")
        bad = [u for u in uids if not re.match(r"^B\d{4}$", u)]
        if bad:
            raise ValueError("这些不是 uid：%s" % "、".join(bad))
        with ledger_lock(self.env):
            n = LC.categories_delete(uids, root=self.env.root)
        return {"ok": True, "deleted": n}

    def ledger_rows_confirm(self, payload):
        """同意一批分类：只把备注里的「待复核」换成「分类确认 日期」，别的不动。

        「待复核」是 ingest、分类预填、样例导入写进备注的自由文本，没有字段，
        所以复核动作就是在原句上改这一个词——来源日期、图册不转之类的尾巴都留着。
        """
        LC = self._ledger_mod()
        uids = [str(u).strip() for u in (payload.get("uids") or []) if str(u).strip()]
        if not uids:
            raise ValueError("uids 为空")
        bad = [u for u in uids if not re.match(r"^B\d{4}$", u)]
        if bad:
            raise ValueError("这些不是 uid：%s" % "、".join(bad))
        today = time.strftime("%Y-%m-%d")
        done, skipped, rows = [], [], []
        with ledger_lock(self.env):
            known = {r["uid"]: r for r in LC.categories(root=self.env.root, create=False)}
            for uid in uids:
                old = known.get(uid)
                if old is None:
                    skipped.append(uid)
                    continue
                note = str(old.get("备注") or "")
                if "待复核" not in note:
                    skipped.append(uid)
                    continue
                clean = {k: old.get(k) for k in ("uid", "一级", "二级", "作者层", "保留", "正式书名")}
                # 样例导入写的是「待复核 2026-11-03」，连那个日期一起吃掉，
                # 不然会留下两个日期
                clean["备注"] = re.sub(r"待复核(\s+\d{4}-\d{2}-\d{2})?", "分类确认 " + today, note, count=1)
                rows.append(clean)
                done.append(uid)
            if rows:
                LC.category_put_many(rows, updated_by="ops", root=self.env.root)
        sync_res = self.sync_metadata_fast() if done else {"synced": True}
        return {"ok": True, "confirmed": len(done), "uids": done, "skipped": skipped, **sync_res}

    def sync_metadata_fast(self):
        """人账修改后立即同步轻量元数据（library.db + 差量 book.json + 奖项视图），耗时 <1s。"""
        lib_script = os.path.join(self.env.scripts, "build_library.py")
        views_script = os.path.join(self.env.scripts, "build_views.py")
        if not os.path.isfile(lib_script):
            return {"synced": False, "sync_note": "缺 build_library.py"}
        try:
            proc = subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本
                [sys.executable, lib_script, "--emit-json"],
                cwd=self.env.root,
                env=self.env.child_env(),
                capture_output=True,
                text=True,
                timeout=30,
            )
            if proc.returncode != 0:
                msg = (proc.stderr or proc.stdout or "").strip().splitlines()[-1:]
                return {"synced": False, "sync_note": (msg[0] if msg else "build_library 失败")[:160]}
            if os.path.isfile(views_script):
                subprocess.run(  # noqa: S603 argv 固定为解释器+本仓脚本
                    [sys.executable, views_script],
                    cwd=self.env.root,
                    env=self.env.child_env(),
                    capture_output=True,
                    text=True,
                    timeout=30,
                )
        except Exception as exc:
            return {"synced": False, "sync_note": str(exc)[:160]}
        self.invalidate_status()
        self.schedule_audit_refresh()
        return {"synced": True}

    def get_settings(self):
        raw = read_json(self.env.settings)
        auto_embed = True if not isinstance(raw, dict) else bool(raw.get("auto_embed", True))
        auto_split = True if not isinstance(raw, dict) else bool(raw.get("auto_split", True))
        auto_pdf_probe = True if not isinstance(raw, dict) else bool(raw.get("auto_pdf_probe", True))
        return {"auto_embed": auto_embed, "auto_split": auto_split, "auto_pdf_probe": auto_pdf_probe}

    def save_settings(self, payload):
        cur = self.get_settings()
        if "auto_embed" in payload:
            cur["auto_embed"] = bool(payload["auto_embed"])
        if "auto_split" in payload:
            cur["auto_split"] = bool(payload["auto_split"])
        if "auto_pdf_probe" in payload:
            cur["auto_pdf_probe"] = bool(payload["auto_pdf_probe"])
        write_json_atomic(self.env.settings, cur)
        self.invalidate_status()
        return {"ok": True, **cur}

    @staticmethod
    def _log_reason(row):
        if not isinstance(row, dict):
            return ""
        for key in ("error", "reason", "detail", "summary", "note"):
            val = row.get(key)
            if val:
                return str(val).strip()
        return ""

    @staticmethod
    def _log_updated_at(row, path):
        if isinstance(row, dict):
            for key in ("updated_at", "at", "ts"):
                val = row.get(key)
                if val:
                    return str(val).strip()
        try:
            st = os.stat(path)
            return datetime.fromtimestamp(st.st_mtime).astimezone().isoformat(timespec="seconds")
        except OSError:
            return ""

    def _library_landed_and_titles(self):
        landed, titles, formats = set(), {}, {}
        try:
            for r in self.db_rows("SELECT uid FROM derived WHERE kind='md' AND status='done'"):
                landed.add(r["uid"])
        except (FileNotFoundError, sqlite3.Error):
            pass
        try:
            for r in self.db_rows("SELECT uid, title, format FROM book"):
                uid = r.get("uid")
                if not uid:
                    continue
                if r.get("title"):
                    titles[uid] = str(r["title"])
                if r.get("format"):
                    formats[uid] = str(r["format"]).lower()
        except (FileNotFoundError, sqlite3.Error):
            pass
        return landed, titles, formats

    def staged_books(self):
        landed, titles, _formats = self._library_landed_and_titles()
        split_wanted = set(SPLIT_STAGED_STATUSES | SPLIT_FAIL_STATUSES)
        pdf_wanted = set(PDF_STAGED_STATUSES | PDF_FAIL_STATUSES | {"staged"})
        split_out, pdf_out = [], []

        def scan_batches(batch_items, kind, wanted, ok_statuses, out_list):
            seen = set()
            for batch_name, batch_dir in batch_items:
                logs_dir = os.path.join(batch_dir, "logs")
                if not os.path.isdir(logs_dir):
                    continue
                try:
                    files = sorted(fn for fn in os.listdir(logs_dir) if fn.endswith(".json"))
                except OSError:
                    continue
                for fn in files:
                    fpath = os.path.join(logs_dir, fn)
                    row = read_json(fpath)
                    if not isinstance(row, dict):
                        continue
                    uid = str(row.get("uid") or fn[:-5]).strip()
                    if not uid or uid in landed or uid in seen:
                        continue
                    status = str(row.get("status") or "").strip()
                    if status in ok_statuses:
                        seen.add(uid)
                        continue
                    if status not in wanted:
                        continue
                    seen.add(uid)
                    out_list.append(
                        {
                            "uid": uid,
                            "title": str(row.get("title") or titles.get(uid) or "").strip(),
                            "batch": batch_name,
                            "status": status,
                            "reason": self._log_reason(row),
                            "updated_at": self._log_updated_at(row, fpath),
                            "kind": kind,
                        }
                    )

        split_batches = []
        if os.path.isdir(self.env.batches):
            try:
                names = os.listdir(self.env.batches)
            except OSError:
                names = []
            for name in names:
                if not name.startswith(("split-ops-", "resplit-ops-")):
                    continue
                full = os.path.join(self.env.batches, name)
                if not os.path.isdir(full):
                    continue
                try:
                    mtime_ns = os.stat(full).st_mtime_ns
                except OSError:
                    mtime_ns = 0
                stamp_key = re.sub(r"^(?:re)?split-ops-", "", name)
                split_batches.append(((stamp_key, mtime_ns, name), name, full))
            split_batches.sort(key=lambda item: item[0], reverse=True)
        scan_batches(
            [(name, full) for _k, name, full in split_batches[:30]],
            "split",
            split_wanted,
            SPLIT_OK_STATUSES,
            split_out,
        )

        pdf_batch_items = [
            (os.path.basename(rel.rstrip("/")), os.path.join(self.env.root, rel))
            for rel in list(reversed(self.pdf_batches()))[:30]
        ]
        scan_batches(pdf_batch_items, "pdf", pdf_wanted, PDF_OK_STATUSES, pdf_out)
        return {"split": split_out, "pdf": pdf_out}

    def _job_target_uids(self, job, seed_uids_by_job):
        jid = job["id"]
        uids = set(seed_uids_by_job.get(jid) or ())
        for argv in self.job_argvs(jid):
            for seq, part in enumerate(argv):
                if part in ("--uids", "--only", "--uid") and seq + 1 < len(argv):
                    uids.update(u.strip() for u in str(argv[seq + 1]).split(",") if re.match(r"^B\d{4}$", u.strip()))
        if not uids and job.get("title"):
            uids.update(re.findall(r"\bB\d{4}\b", str(job["title"])))
        if not uids and job.get("batch_dir"):
            bdir = safe_batch_dir(self.env, os.path.basename(str(job["batch_dir"]).rstrip("/")))
            if bdir:
                logs_dir = os.path.join(bdir, "logs")
                if os.path.isdir(logs_dir):
                    with suppress(OSError):
                        for fn in os.listdir(logs_dir):
                            if re.match(r"^B\d{4}\.json$", fn):
                                uids.add(fn[:-5])
        return uids

    def pipeline_recent(self, limit=30):
        try:
            limit = max(1, min(100, int(limit)))
        except (TypeError, ValueError):
            limit = 30

        def job_key(job):
            return (str(job.get("created") or ""), int(job.get("seq") or 0))

        all_jobs = self.store.list(limit=200)
        import_jobs = [j for j in all_jobs[:100] if j.get("kind") == "import.apply"]
        import_jobs.sort(key=job_key, reverse=True)
        import_jobs = import_jobs[:12]

        recent_entries = []
        seen_uids = set()
        seed_uids_by_job = {}
        doc_formats = lib_common_module().DOC_FORMATS
        ebook_formats = lib_common_module().EBOOK_FORMATS

        for ijob in import_jobs:
            jdir = self.env.job_dir(ijob["id"])
            applied = read_json(os.path.join(jdir, "applied.json"))
            rows = applied.get("applied") if isinstance(applied, dict) else None
            rows = [r for r in (rows or []) if isinstance(r, dict) and str(r.get("action") or "") in ("add", "replace")]

            # 顺带记录 seed 映射，供下游任务定位对应 uid
            docs_seed = read_json(os.path.join(jdir, "docs-seed.json"))
            if isinstance(docs_seed, dict) and docs_seed.get("docs_job"):
                d_uids = {
                    str(r.get("uid") or "").strip() for r in rows if str(r.get("format") or "").lower() in doc_formats
                }
                seed_uids_by_job.setdefault(docs_seed["docs_job"], set()).update(u for u in d_uids if u)
            split_seed = read_json(os.path.join(jdir, "split-seed.json"))
            if isinstance(split_seed, dict):
                s_uids = {
                    str(r.get("uid") or "").strip() for r in rows if str(r.get("format") or "").lower() in ebook_formats
                }
                s_jobs = list(split_seed.get("split_jobs") or [])
                if split_seed.get("split_job") and split_seed["split_job"] not in s_jobs:
                    s_jobs.append(split_seed["split_job"])
                for sjid in s_jobs:
                    seed_uids_by_job.setdefault(sjid, set()).update(u for u in s_uids if u)
            probe_seed = read_json(os.path.join(jdir, "pdf-probe-seed.json"))
            if isinstance(probe_seed, dict) and probe_seed.get("pdf_probe_job"):
                seed_uids_by_job.setdefault(probe_seed["pdf_probe_job"], set()).update(
                    str(u).strip() for u in (probe_seed.get("uids") or []) if str(u).strip()
                )

            if len(recent_entries) >= limit:
                continue
            for r in rows:
                uid = str(r.get("uid") or "").strip()
                if not uid or uid in seen_uids:
                    continue
                seen_uids.add(uid)
                recent_entries.append((uid, r, ijob))
                if len(recent_entries) >= limit:
                    break

        if not recent_entries:
            return []

        landed, db_titles, db_formats = self._library_landed_and_titles()
        staged = self.staged_books()
        staged_split = {it["uid"]: it for it in staged.get("split") or []}
        staged_pdf = {it["uid"]: it for it in staged.get("pdf") or []}

        has_pdf = any(
            str(r.get("format") or db_formats.get(uid) or "").lower() == "pdf" for uid, r, _ij in recent_entries
        )
        pdf_index = self.pdf_books_index() if has_pdf else {}

        recent_uids = {uid for uid, _r, _ij in recent_entries}
        active_conv = {}
        failed_conv = {}
        latest_triage = {}
        active_sync = None
        conv_kinds = {"split.run", "docs.run", "pdf.run", "pdf.triage"}

        for job in sorted(all_jobs, key=job_key, reverse=True):
            kind = job.get("kind") or ""
            state = job.get("state") or ""
            if kind in ("sync.fts", "sync.embed") and state in ("queued", "running"):
                if active_sync is None or (kind == "sync.fts" and active_sync.get("kind") != "sync.fts"):
                    active_sync = job
                continue
            if kind not in conv_kinds:
                continue
            if state not in ("queued", "running", "failed") and kind != "pdf.triage":
                continue
            target_uids = self._job_target_uids(job, seed_uids_by_job) & recent_uids
            if not target_uids:
                continue
            for uid in target_uids:
                if kind == "pdf.triage" and uid not in latest_triage:
                    latest_triage[uid] = job
                if state in ("queued", "running"):
                    prev = active_conv.get(uid)
                    if prev is None or (prev.get("kind") == "pdf.triage" and kind != "pdf.triage"):
                        active_conv[uid] = job
                elif state == "failed" and uid not in failed_conv:
                    failed_conv[uid] = job

        def pick_time(*candidates):
            for c in candidates:
                if c:
                    return str(c)
            return ""

        items = []
        for uid, row, ijob in recent_entries:
            fmt = str(row.get("format") or db_formats.get(uid) or "").lower()
            action = str(row.get("action") or "add")
            title = str(
                db_titles.get(uid) or row.get("title") or os.path.splitext(str(row.get("file") or ""))[0] or uid
            )
            md_done = uid in landed
            import_state = str(ijob.get("state") or "")
            staged_hit = staged_pdf.get(uid) if fmt == "pdf" else staged_split.get(uid)
            pdf_info = pdf_index.get(uid) if fmt == "pdf" else None
            a_job = active_conv.get(uid)
            f_job = failed_conv.get(uid)
            if f_job is not None and job_key(f_job) < job_key(ijob):
                f_job = None
            t_job = latest_triage.get(uid)

            has_replace_work = bool(a_job or f_job or staged_hit)
            readable = bool(md_done and not (action == "replace" and has_replace_work))

            stage = "ready"
            decision_kind = ""
            status_text = "已可阅读"
            batch = ""
            job_id = ijob["id"]
            updated_at = pick_time(ijob.get("ended"), ijob.get("created"))

            if import_state in ("queued", "running"):
                stage = "importing"
                status_text = "正在入库"
                readable = False
                updated_at = pick_time(ijob.get("started"), ijob.get("created"))
            elif fmt == "pdf" and pdf_info and pdf_info.get("disposition") in ("gallery", "ja"):
                stage = "archived"
                status_text = (
                    "存档·图册（不转不删）" if pdf_info["disposition"] == "gallery" else "存档·非中英文（不转不删）"
                )
                readable = md_done
            elif a_job is not None and (not md_done or action == "replace"):
                stage = "converting"
                job_id = a_job["id"]
                updated_at = pick_time(a_job.get("started"), a_job.get("created"), updated_at)
                if a_job.get("kind") == "pdf.triage":
                    t_title = str(a_job.get("title") or "")
                    status_text = "正在预检 PDF" if "预检" in t_title else "正在分诊 PDF"
                elif a_job.get("kind") == "pdf.run":
                    status_text = "正在识别 PDF"
                elif a_job.get("kind") == "docs.run":
                    status_text = "正在转正文"
                else:
                    status_text = "正在拆章"
                readable = False if action == "replace" else md_done
            elif staged_hit is not None and (not md_done or action == "replace"):
                batch = staged_hit.get("batch") or ""
                updated_at = pick_time(staged_hit.get("updated_at"), updated_at)
                st_val = staged_hit.get("status") or ""
                if fmt == "pdf":
                    if st_val in PDF_FAIL_STATUSES:
                        stage = "failed"
                        decision_kind = "failed"
                        status_text = "PDF 转换失败，需处理"
                        if f_job:
                            job_id = f_job["id"]
                    else:
                        stage = "needs_decision"
                        decision_kind = "pdf_staged"
                        status_text = "PDF 产物待确认"
                else:
                    if st_val in SPLIT_FAIL_STATUSES:
                        stage = "failed"
                        decision_kind = "failed"
                        status_text = "拆章失败，需处理"
                        if f_job:
                            job_id = f_job["id"]
                    else:
                        stage = "needs_decision"
                        decision_kind = "split_staged"
                        status_text = "拆章结果待复核"
                readable = False
            elif f_job is not None and (not md_done or action == "replace"):
                stage = "failed"
                decision_kind = "failed"
                job_id = f_job["id"]
                updated_at = pick_time(f_job.get("ended"), f_job.get("created"), updated_at)
                f_kind = f_job.get("kind")
                if f_kind == "pdf.triage":
                    status_text = "PDF 预检失败"
                elif f_kind == "pdf.run":
                    status_text = "PDF 转换失败"
                elif f_kind == "docs.run":
                    status_text = "文档转正文失败"
                else:
                    status_text = "拆章失败"
                readable = False
            elif md_done:
                if active_sync is not None:
                    stage = "syncing"
                    status_text = "正在更新检索索引"
                    job_id = active_sync["id"]
                    updated_at = pick_time(active_sync.get("started"), active_sync.get("created"), updated_at)
                else:
                    stage = "ready"
                    status_text = "已可阅读"
                readable = True
            elif fmt == "pdf":
                if pdf_info and pdf_info.get("disposition") == "convert":
                    if pdf_info.get("progress") == "failed":
                        stage = "failed"
                        decision_kind = "failed"
                        status_text = "PDF 转换失败"
                    else:
                        stage = "needs_decision"
                        decision_kind = "pdf_triage"
                        status_text = "PDF 待开始转换"
                else:
                    stage = "needs_decision"
                    decision_kind = "pdf_triage"
                    status_text = "PDF 待确认处置方式"
                if t_job is not None:
                    job_id = t_job["id"]
                    updated_at = pick_time(t_job.get("ended"), t_job.get("created"), updated_at)
                readable = False
            else:
                stage = "needs_decision"
                decision_kind = "manual_format"
                status_text = "待手动触发转换" if fmt in (ebook_formats | doc_formats) else "需手动处理"
                readable = False

            items.append(
                {
                    "uid": uid,
                    "title": title,
                    "format": fmt,
                    "action": action,
                    "import_job_id": ijob["id"],
                    "updated_at": updated_at,
                    "readable": readable,
                    "stage": stage,
                    "decision_kind": decision_kind,
                    "status_text": status_text,
                    "batch": batch,
                    "job_id": job_id,
                }
            )
        return items

    def _cold_tsvs(self):
        """退库台账清单：最新批次在前。"""
        out = []
        if not os.path.isdir(self.env.batches):
            return out
        for name in sorted(os.listdir(self.env.batches), reverse=True):
            if not name.startswith("移出-"):
                continue
            path = os.path.join(self.env.batches, name, "retired.tsv")
            if os.path.isfile(path):
                out.append((name, path))
        return out

    def _cold_abs(self, cold_path):
        """把台账里的 cold_path 解析成绝对路径；空值或越出 books/_冷宫 的返回 None。"""
        rel = (cold_path or "").strip().replace("\\", "/")
        if not rel:
            return None
        full = os.path.normpath(os.path.join(self.env.root, rel))
        cold = os.path.normpath(self.env.cold)
        if full != cold and not full.startswith(cold + os.sep):
            return None
        return full

    def _cold_physical(self):
        """books/_冷宫 顶层实物：{名字: 绝对路径}，跳过 README 与点文件。"""
        out = {}
        if not os.path.isdir(self.env.cold):
            return out
        for name in sorted(os.listdir(self.env.cold)):
            if name.startswith(".") or name == "README.md":
                continue
            out[name] = os.path.join(self.env.cold, name)
        return out

    def _cold_item(self, row, batch, state, checked_at):
        note = (row.get("note") or "").strip()
        return {
            "batch": batch,
            "retired_at": row.get("retired_at") or "",
            "uid": (row.get("uid") or "").strip(),
            "title": row.get("title") or "",
            "old_path": row.get("old_path") or "",
            "cold_path": row.get("cold_path") or "",
            "format": row.get("format") or "",
            "bytes": int(row["bytes"]) if str(row.get("bytes") or "").isdigit() else 0,
            "reason": row.get("reason") or "",
            "note": note,
            "backfilled": note.startswith(COLD_BACKFILL_REASON),
            "last_checked": (row.get("last_checked") or "").strip(),
            "state": state,
            "checked_at": checked_at,
        }

    def _cold_extra_item(self, name, full, checked_at):
        meta = cold_name_meta(name, full)
        return {
            "batch": "",
            "retired_at": "",
            "uid": meta["uid"],
            "title": meta["title"],
            "old_path": "",
            "cold_path": self.env.rel(full),
            "format": meta["format"],
            "bytes": meta["bytes"],
            "reason": "未登记",
            "note": "",
            "backfilled": False,
            "last_checked": "",
            "state": "unregistered",
            "checked_at": checked_at,
        }

    def cold_view(self):
        """冷宫统一视图（只读）：台账每行按 books/_冷宫 实物判三态，再补未登记实物。

        in_cold      台账有记录、实物在
        missing      台账有记录、实物已不在
        unregistered 实物在、台账没记录
        旧 retired.tsv 没有 state 列也照常按实物推断，不因缺列报错。
        """
        items = []
        errors = []
        checked_at = now_iso()
        registered = []
        for batch, path in self._cold_tsvs():
            header, rows, _text = read_retired_tsv(path)
            if not header:
                errors.append("%s：读不出台账表头" % batch)
                continue
            for row in rows:
                if retired_row_failed(row):
                    continue
                full = self._cold_abs(row.get("cold_path"))
                if full:
                    registered.append(full)
                state = "in_cold" if (full and os.path.exists(full)) else "missing"
                items.append(self._cold_item(row, batch, state, checked_at))
        for name, full in self._cold_physical().items():
            if any(p == full or p.startswith(full + os.sep) for p in registered):
                continue
            items.append(self._cold_extra_item(name, full, checked_at))
        counts = {key: sum(1 for item in items if item["state"] == key) for key in COLD_STATES}
        counts["backfilled"] = sum(1 for item in items if item["backfilled"])
        counts["total"] = len(items)
        return {
            "ok": True,
            "items": items,
            "counts": counts,
            "checked_at": checked_at,
            "cold_dir": self.env.rel(self.env.cold),
            "cold_dir_exists": os.path.isdir(self.env.cold),
            "batches_exists": os.path.isdir(self.env.batches),
            "errors": errors,
        }

    def _cold_new_batch(self, now):
        """没有历史批次可挂补登行时，新开今天的批次日。"""
        batch = "移出-" + now[:10]
        return {
            "batch": batch,
            "path": os.path.join(self.env.batches, batch, "retired.tsv"),
            "header": list(RETIRED_COLUMNS) + list(RETIRED_EXTRA_COLUMNS),
            "rows": [],
            "text": None,
            "dirty": True,
        }

    def cold_reconcile(self):
        """按 books/_冷宫 实物校正退库台账，返回校正后的视图与本次改动。

        实物在 → in_cold；实物缺失 → missing 且留行记 last_checked（删行丢审计）；
        实物在但台账没记录 → 追加补登行到最新批次。写盘与退库/删书共用
        .writer.lock，只在内容真变了才写，所以连点两次第二次 changed=0。
        """
        now = now_iso()
        changed = 0
        checked = 0
        appended = 0
        marked_missing = 0
        backups = []
        with ledger_lock(self.env):
            files = []
            registered = []
            for batch, path in self._cold_tsvs():
                header, rows, text = read_retired_tsv(path)
                files.append(
                    {
                        "batch": batch,
                        "path": path,
                        "header": header or list(RETIRED_COLUMNS),
                        "rows": rows,
                        "text": text,
                        "dirty": not header,
                    }
                )
            for item in files:
                for col in RETIRED_EXTRA_COLUMNS:
                    if col not in item["header"]:
                        item["header"].append(col)
                        item["dirty"] = True
                for row in item["rows"]:
                    if retired_row_failed(row):
                        continue
                    checked += 1
                    full = self._cold_abs(row.get("cold_path"))
                    if full:
                        registered.append(full)
                    state = "in_cold" if (full and os.path.exists(full)) else "missing"
                    if row.get("state") == state and not (
                        state == "missing" and not (row.get("last_checked") or "").strip()
                    ):
                        continue
                    row["state"] = state
                    if state == "missing":
                        row["last_checked"] = now
                        marked_missing += 1
                    item["dirty"] = True
                    changed += 1
            extra = [
                (name, full)
                for name, full in self._cold_physical().items()
                if not any(p == full or p.startswith(full + os.sep) for p in registered)
            ]
            if extra:
                if files:
                    target = files[0]
                else:
                    target = self._cold_new_batch(now)
                    files.append(target)
                for name, full in extra:
                    meta = cold_name_meta(name, full)
                    row = dict.fromkeys(target["header"], "")
                    row.update(
                        {
                            "retired_at": now,
                            "uid": meta["uid"],
                            "title": meta["title"],
                            "cold_path": self.env.rel(full),
                            "format": meta["format"],
                            "bytes": str(meta["bytes"]) if meta["bytes"] else "",
                            "reason": COLD_BACKFILL_REASON,
                            "note": COLD_BACKFILL_NOTE,
                            "state": "in_cold",
                        }
                    )
                    target["rows"].append(row)
                    appended += 1
                    changed += 1
                target["dirty"] = True
            for item in files:
                if not item["dirty"]:
                    continue
                text = render_retired_tsv(item["header"], item["rows"])
                if text == item["text"]:
                    continue
                if os.path.isfile(item["path"]):
                    backups.append(backup_retired_tsv(item["path"]))
                write_text_atomic(item["path"], text)
        view = self.cold_view()
        view.update(
            {
                "changed": changed,
                "backups": backups,
                "reconcile": {"checked": checked, "appended": appended, "marked_missing": marked_missing},
            }
        )
        return view

    def _app_links_mod(self):
        src_dir = os.path.join(REAL_ROOT, "src")
        if os.path.isdir(src_dir) and src_dir not in sys.path:
            sys.path.insert(0, src_dir)
        from bookcorpus import app_links

        return app_links

    def _mobile_gateway_mods(self):
        src_dir = os.path.join(REAL_ROOT, "src")
        if os.path.isdir(src_dir) and src_dir not in sys.path:
            sys.path.insert(0, src_dir)
        from bookcorpus.mobile_gateway import bundler as mg_bundler
        from bookcorpus.mobile_gateway import manager as mg_manager
        from bookcorpus.mobile_gateway import progress as mg_progress
        from bookcorpus.mobile_gateway import server as mg_server
        from bookcorpus.reading.book_types import resolve_read_profile
        from bookcorpus.reading.library import CLOTHES, Library, _nkey

        return mg_manager, mg_server, mg_bundler, mg_progress, Library, CLOTHES, _nkey, resolve_read_profile

    def _mobile_manager(self):
        mgr = getattr(self, "_mobile_mgr", None)
        if mgr is None:
            mg_manager = self._mobile_gateway_mods()[0]
            mgr = mg_manager.MobileGatewayManager(
                self.env.root,
                search_url=getattr(self.env, "search_url", "http://127.0.0.1:8765"),
                port_override=getattr(self.env, "mobile_port", None),
            )
            self._mobile_mgr = mgr
        return mgr

    def _mobile_library(self):
        lib = getattr(self, "_mobile_lib", None)
        if lib is None:
            Library = self._mobile_gateway_mods()[4]
            lib = Library(self.env.root, overlay_root="")
            self._mobile_lib = lib
        return lib

    @staticmethod
    def _companion_dir_stat(work_reading_dir):
        try:
            st = os.stat(work_reading_dir)
        except OSError:
            return (0, 0, ())
        entries = []
        try:
            with os.scandir(work_reading_dir) as it:
                for entry in it:
                    if entry.is_dir(follow_symlinks=False):
                        ch_dir = os.path.join(entry.path, "ch")
                        try:
                            cst = os.stat(ch_dir)
                            entries.append((entry.name, int(cst.st_mtime_ns)))
                        except OSError:
                            continue
        except OSError:
            return (int(st.st_mtime_ns), int(st.st_size), ())
        entries.sort()
        return (int(st.st_mtime_ns), int(st.st_size), tuple(entries))

    def _mobile_outbox(self):
        mg_server = self._mobile_gateway_mods()[1]
        return mg_server.OutboxStore(self.env.root)

    def _mobile_progress(self):
        mg_progress = self._mobile_gateway_mods()[3]
        return mg_progress.ProgressStore(self.env.root)

    def _enrich_outbox_tickets(self, tickets):
        book_map = {}
        with suppress(Exception):
            lib = self._mobile_library()
            book_map = {str(b["uid"]): b for b in lib.books()}
        out = []
        for t in tickets:
            row = dict(t)
            info = book_map.get(str(t.get("uid") or ""))
            row["title"] = str((info or {}).get("title") or row.get("uid") or "")
            row["author"] = str((info or {}).get("author") or "")
            out.append(row)
        return out

    def mobile_status(self):
        mgr = self._mobile_manager()
        st = mgr.status(include_qr=True)
        outbox_tickets = self._mobile_outbox().list_tickets()
        inbox_items = mgr.list_mobile_inbox()
        st["outbox_count"] = len(outbox_tickets)
        st["inbox_count"] = len(inbox_items)
        return st

    def mobile_start(self):
        res = self._mobile_manager().start()
        if isinstance(res.get("status"), dict):
            res["status"]["outbox_count"] = len(self._mobile_outbox().list_tickets())
            res["status"]["inbox_count"] = len(self._mobile_manager().list_mobile_inbox())
        return res

    def mobile_stop(self):
        res = self._mobile_manager().stop()
        if isinstance(res.get("status"), dict):
            res["status"]["outbox_count"] = len(self._mobile_outbox().list_tickets())
            res["status"]["inbox_count"] = len(self._mobile_manager().list_mobile_inbox())
        return res

    def mobile_restart(self):
        res = self._mobile_manager().restart()
        if isinstance(res.get("status"), dict):
            res["status"]["outbox_count"] = len(self._mobile_outbox().list_tickets())
            res["status"]["inbox_count"] = len(self._mobile_manager().list_mobile_inbox())
        return res

    def mobile_config(self, payload):
        res = self._mobile_manager().update_config(payload or {})
        if isinstance(res.get("status"), dict):
            res["status"]["outbox_count"] = len(self._mobile_outbox().list_tickets())
            res["status"]["inbox_count"] = len(self._mobile_manager().list_mobile_inbox())
        return res

    def mobile_token_rotate(self):
        res = self._mobile_manager().rotate_token()
        if isinstance(res.get("status"), dict):
            res["status"]["outbox_count"] = len(self._mobile_outbox().list_tickets())
            res["status"]["inbox_count"] = len(self._mobile_manager().list_mobile_inbox())
        return res

    def mobile_catalog(self, query="", has_cache=None):
        _m, _s, mg_bundler, _p, _Library, CLOTHES, _nkey, resolve_read_profile = self._mobile_gateway_mods()
        from bookcorpus.md.roles import load_manifest_chapter_roles, resolve_chapter_role
        from bookcorpus.reading.chapters import merge_title_pages

        try:
            lib = self._mobile_library()
            books_sig = lib._books_signature()
            comp_stat = self._companion_dir_stat(lib.layout.work_reading)
        except Exception:
            return {"ok": True, "books": [], "total": 0}

        cache_lock = getattr(self, "_mobile_catalog_lock", None)
        if cache_lock is None:
            cache_lock = threading.Lock()
            self._mobile_catalog_lock = cache_lock

        now = time.time()
        all_items = None
        cache_key = (books_sig, comp_stat)
        with cache_lock:
            cached_entry = getattr(self, "_mobile_catalog_cache", None)
            if cached_entry is not None:
                c_at, c_key, c_items = cached_entry
                if c_key == cache_key and (now - c_at) < 30.0:
                    all_items = c_items

        if all_items is None:
            try:
                books = list(lib.books())
                raw_by_uid = lib._shelf_index().all_chapters_by_uid()
            except Exception:
                return {"ok": True, "books": [], "total": 0}
            built = []
            for book in books:
                uid = str(book["uid"])
                title = str(book.get("title") or uid)
                author = str(book.get("author") or "")
                subjects = list(book.get("subjects") or [])
                raw_rows = [dict(r) for r in raw_by_uid.get(uid, ())]
                manifest_roles = load_manifest_chapter_roles(lib.layout.md(uid))
                for row in raw_rows:
                    fm_role = row.pop("fm_role", "")
                    row["chapter_role"] = resolve_chapter_role(
                        meta={"chapter_role": fm_role} if fm_role else None,
                        manifest_roles=manifest_roles,
                        file_name=row["file"],
                    )
                logical_count = len(merge_title_pages(raw_rows))
                cached = mg_bundler.has_non_stale_companion_cache(lib, uid)
                profile = resolve_read_profile(subjects, title=title)
                blob = _nkey(" ".join([uid, title, author, " ".join(subjects)]))
                built.append(
                    (
                        blob,
                        {
                            "uid": uid,
                            "title": title,
                            "author": author,
                            "subjects": subjects,
                            "read_type": str(profile.get("read_type") or "social"),
                            "sub_kind": str(profile.get("sub_kind") or ""),
                            "cloth_color": str(book.get("cloth") or CLOTHES[sum(ord(c) for c in uid) % len(CLOTHES)]),
                            "logical_chapter_count": logical_count,
                            "has_companion_cache": cached,
                        },
                    )
                )
            with cache_lock:
                self._mobile_catalog_cache = (time.time(), cache_key, built)
            all_items = built

        q_norm = _nkey(query) if query else ""
        items = []
        for blob, row in all_items:
            if q_norm and q_norm not in blob:
                continue
            if has_cache is not None and row["has_companion_cache"] != has_cache:
                continue
            items.append(row)
        return {"ok": True, "books": items, "total": len(items)}

    def mobile_outbox(self):
        tickets = self._mobile_outbox().list_tickets()
        return {"ok": True, "tickets": self._enrich_outbox_tickets(tickets)}

    def mobile_outbox_enqueue(self, payload):
        raw_uids = payload.get("uids")
        if raw_uids is None and payload.get("uid"):
            raw_uids = [payload.get("uid")]
        if not isinstance(raw_uids, list) or not raw_uids:
            raise ValueError("请至少选择一本书")
        uids = [str(u or "").strip() for u in raw_uids if str(u or "").strip()]
        lib = self._mobile_library()
        for uid in uids:
            if lib.book(uid) is None:
                raise FileNotFoundError("书目不存在或暂无可读正文：%s" % uid)
        include_cache = bool(payload.get("include_cache", True))
        added = self._mobile_outbox().enqueue(uids, include_cache=include_cache)
        tickets = self._enrich_outbox_tickets(self._mobile_outbox().list_tickets())
        return {"ok": True, "added": added, "tickets": tickets}

    def mobile_outbox_remove(self, payload):
        raw_ids = payload.get("ticket_ids")
        if raw_ids is None and payload.get("ticket_id"):
            raw_ids = [payload.get("ticket_id")]
        if not isinstance(raw_ids, list) or not raw_ids:
            raise ValueError("缺少 ticket_ids")
        res = self._mobile_outbox().ack([str(tid) for tid in raw_ids])
        return {
            "ok": True,
            "acked": res["acked"],
            "remaining": res["remaining"],
            "tickets": self._enrich_outbox_tickets(res["tickets"]),
        }

    def mobile_outbox_clear(self):
        res = self._mobile_outbox().clear()
        return {"ok": True, "removed": res["removed"], "remaining": 0, "tickets": []}

    def mobile_bundle(self, uid, include_cache=True):
        mg_bundler = self._mobile_gateway_mods()[2]
        lib = self._mobile_library()
        return mg_bundler.ensure_cached_bundle(lib, uid, include_cache=include_cache)

    def mobile_progress(self):
        rows = self._mobile_progress().list_all_books()
        book_map = {}
        with suppress(Exception):
            lib = self._mobile_library()
            book_map = {str(b["uid"]): b for b in lib.books()}
        for row in rows:
            info = book_map.get(str(row.get("uid") or ""))
            row["title"] = str((info or {}).get("title") or row.get("uid") or "")
            row["author"] = str((info or {}).get("author") or "")
        return {"ok": True, "books": rows}

    def mobile_inbox(self):
        return {"ok": True, "items": self._mobile_manager().list_mobile_inbox()}

    def mobile_lan_pull(self, payload):
        action = str(payload.get("action") or "preview").strip().lower()
        url = str(payload.get("url") or "").strip()
        code = str(payload.get("code") or "").strip()
        if action == "preview":
            return self._mobile_manager().lan_pull_preview(url, code)
        if action == "fetch":
            include_book = bool(payload.get("include_book", True))
            return self._mobile_manager().lan_pull_fetch(url, code, include_book=include_book)
        raise ValueError("action 仅支持 preview 或 fetch")

    def mobile_inbox_to_import(self, payload):
        item_id = str(payload.get("item_id") or "").strip()
        res = self._mobile_manager().send_inbox_book_to_import(item_id)
        self.invalidate_status()
        return res

    def services_status(self):
        """探测本机其它 4 个书库应用（首页/找一段/翻开书/日课）与移动网关状态。"""
        al = self._app_links_mod()
        out = []
        for key in ("home", "search", "reading", "daily"):
            svc = al.SERVICES[key]
            out.append(
                {
                    "key": key,
                    "name": svc.name,
                    "port": svc.port,
                    "url": "http://127.0.0.1:%d/" % svc.port,
                    "running": bool(al.port_open(svc.port)),
                }
            )
        mst = self._mobile_manager().quick_status()
        out.append(
            {
                "key": "mobile",
                "name": "移动网关",
                "port": int(mst["port"]),
                "url": "#mobile",
                "running": bool(mst["running"]),
                "internal": True,
            }
        )
        return out

    def service_start(self, key):
        key = str(key or "").strip()
        if key == "mobile":
            res = self._mobile_manager().start()
            st = res.get("status") or {}
            return {
                "ok": bool(res.get("ok")),
                "key": "mobile",
                "name": "移动网关",
                "port": int(st.get("port") or 8780),
                "url": "#mobile",
                "already": bool(res.get("already")),
                "error": res.get("error"),
            }
        if key not in ("home", "search", "reading", "daily"):
            raise ValueError("不支持的服务：%s" % key)
        al = self._app_links_mod()
        res = al.ensure(key, self.env.root)
        svc = al.SERVICES[key]
        return {
            "ok": bool(res.get("ok")),
            "key": key,
            "name": svc.name,
            "port": svc.port,
            "url": "http://127.0.0.1:%d/" % svc.port,
            "already": res.get("state") == "already",
            "error": res.get("error"),
        }

    def _retired(self, uid):
        batch_root = os.path.join(self.env.batches)
        if not os.path.isdir(batch_root):
            return False
        for name in sorted(os.listdir(batch_root), reverse=True):
            path = os.path.join(batch_root, name, "retired.tsv")
            if not os.path.exists(path):
                continue
            try:
                with open(path, encoding="utf-8", newline="") as fh:
                    for row in csv.DictReader(fh, delimiter="\t"):
                        # 退库失败记录（retire_book 写「failed at …」）的书还在原处，
                        # 不算移出账；补登行的 note 不是失败标记，见 retired_row_failed
                        if retired_row_failed(row):
                            continue
                        if (row.get("uid") or "").strip() == uid:
                            return True
            except OSError:
                continue
        return False

    # ---- ops.db maintenance ----------------------------------------
    def clean(self, keep_days=90, keep_jobs=200, thumb_days=30, dry_run=False):
        jobs = self.store.list(limit=10000)
        keep = {j["id"] for j in jobs[:keep_jobs]}
        now = time.time()
        cutoff = now - keep_days * 86400
        thresh = now - thumb_days * 86400
        jobs_root = os.path.realpath(self.env.jobs)
        candidates = []
        for job in jobs:
            if job["state"] not in DONE_STATES:
                continue
            job_dir = self.env.job_dir(job["id"])
            try:
                ended = os.path.getmtime(os.path.join(job_dir, "log.txt"))
            except OSError:
                ended = 0
            stale = bool(ended) and ended <= cutoff
            # 90 天或 200 个任务，先到为准：最新 200 个之外的一律清，
            # 之内的也要够老才清（不是无条件保 200 个）
            if job["id"] in keep and not stale:
                continue
            if self._has_fresh_thumbs(job_dir, thresh):
                # 缩略图还在保留期：整本任务跳过，行与建议都留着，过期后再清
                continue
            real_dir = os.path.realpath(job_dir)
            safe_dir = real_dir if real_dir.startswith(jobs_root + os.sep) else None
            candidates.append((job["id"], safe_dir))
        if dry_run:
            ids = [jid for jid, _ in candidates]
            return {
                "dry_run": True,
                "would_remove": len(ids),
                "removed": 0,
                "ids": ids[:20],
                "keep_days": keep_days,
                "keep_jobs": keep_jobs,
                "thumb_days": thumb_days,
            }
        removed = []
        for jid, safe_dir in candidates:
            if safe_dir is not None:
                shutil.rmtree(safe_dir, ignore_errors=True)
            self.store.delete(jid)
            removed.append(jid)
        return {"removed": len(removed), "ids": removed[:20]}

    @staticmethod
    def _has_fresh_thumbs(job_dir, thresh):
        thumbs = os.path.join(job_dir, "thumbs")
        try:
            for name in os.listdir(thumbs):
                if os.path.getmtime(os.path.join(thumbs, name)) > thresh:
                    return True
        except OSError:
            pass
        return False


def json_bytes(value):
    return json.dumps(value, ensure_ascii=False).encode("utf-8")


# id 段不收点段：`jobs/../log.txt` 这种能过白名单，realpath 会落到 jobs 外
JOB_ID_SEG = r"(?!\.{1,2}/)[A-Za-z0-9._-]+"
FILE_ALLOW = (
    re.compile(
        r"^工作区/运维/jobs/" + JOB_ID_SEG + r"/(?:[A-Za-z0-9._-]+/)?(log\.txt|plan\.json|commands\.json|"
        r"result\.json|review\.json|dry-run\.json|report\.json|status\.json)$"
    ),
    re.compile(r"^工作区/运维/jobs/" + JOB_ID_SEG + r"/review/[A-Za-z0-9._-]+\.json$"),
    re.compile(r"^工作区/运维/jobs/" + JOB_ID_SEG + r"/(?:[A-Za-z0-9._-]+/)?thumbs/[A-Za-z0-9._-]+\.png$"),
    re.compile(r"^(build/(书目总表\.xlsx|书目总表\.csv)|tables/分类预填\.csv)$"),
)
CONTENT_TYPES = {
    ".json": "application/json; charset=utf-8",
    ".txt": "text/plain; charset=utf-8",
    ".csv": "text/csv; charset=utf-8",
    ".png": "image/png",
    ".xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
}
# 这些走 /api/file 时按文本解码头再脱敏；png/xlsx 是二进制，原样下发
TEXT_DOWNLOAD_EXTS = {".txt", ".json", ".csv", ".tsv", ".log", ".md"}


class Handler(BaseHTTPRequestHandler):
    server_version = "BookOps/1.0"
    protocol_version = "HTTP/1.1"
    app = None

    def log_message(self, fmt, *args):
        if os.environ.get("OPS_HTTP_LOG"):
            sys.stderr.write("%s %s\n" % (self.address_string(), fmt % args))

    # ---- plumbing --------------------------------------------------
    def send(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        if code >= 400:
            # 出错路径常常没读尽请求体（403 拒站外、413 超限、400 超大 JSON）。
            # HTTP/1.1 keep-alive 下残余 body 字节会被下一条请求当请求行解析，
            # 连接直接失步；出错一律断开，代价只是重连。
            self.close_connection = True
        if isinstance(body, (dict, list)):
            body = json_bytes(body)
        elif isinstance(body, str):
            body = body.encode("utf-8")
        try:
            self.send_response(code)
            if code >= 400:
                self.send_header("Connection", "close")
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            for key, value in (extra or {}).items():
                self.send_header(key, value)
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, OSError):
            self.close_connection = True
        except (UnicodeError, ValueError) as exc:
            # 头部写过一半就不补第二条响应，只能断开
            sys.stderr.write("响应头写失败：%s\n" % exc)
            self.close_connection = True

    def send_json(self, code, value):
        self.send(code, value)

    def fail(self, code, message):
        self.send_json(code, {"ok": False, "error": message})

    def static(self, name, ctype):
        path = os.path.join(WEB_DIR, name)
        try:
            with open(path, "rb") as fh:
                body = fh.read()
        except OSError:
            self.fail(404, "静态文件缺失：" + name)
            return
        self.send(200, body, ctype)

    def static_page(self, name):
        """页面 HTML 里的 app.js / style.css 带上答案指纹。

        浏览器对 no-store 也会走内存缓存（刷新、后退都能拿到旧字节），
        改完前端就地刷新常看到旧页面。给资源地址挂一个随文件 mtime 变的
        ?v=，改一次换一次 URL，旧字节就再也命不中了。
        """
        try:
            with open(os.path.join(WEB_DIR, name), "rb") as fh:
                body = fh.read().decode("utf-8")
        except (OSError, UnicodeDecodeError):
            self.fail(404, "静态文件缺失：" + name)
            return
        stamp = 0
        for asset in ("app.js", "style.css", name):
            # 少哪个文件都不至于打不开页面，指纹按剩下的算
            with suppress(OSError):
                stamp = max(stamp, int(os.stat(os.path.join(WEB_DIR, asset)).st_mtime))
        self.send(200, body.replace("__V__", str(stamp)), "text/html; charset=utf-8")

    def local_ok(self):
        host = self.headers.get("Host") or ""
        origin = self.headers.get("Origin")
        host_ok = bool(re.match(r"^(127\.0\.0\.1|localhost)(:\d+)?$", host))
        origin_ok = origin is None or bool(re.match(r"^http://(127\.0\.0\.1|localhost)(:\d+)?$", origin))
        return host_ok and origin_ok

    def body_json(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length <= 0:
            return {}
        if length > JSON_MAX:
            raise ValueError("请求体过大")
        raw = self.rfile.read(length)
        try:
            value = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise ValueError("请求体不是合法 JSON") from None
        if not isinstance(value, dict):
            raise ValueError("请求体必须是 JSON 对象")
        return value

    # ---- GET -------------------------------------------------------
    def do_GET(self):
        if not self.local_ok():
            # GET 也得校验：DNS rebinding 的页面一样能读 /api/jobs 与日志下载
            self.fail(403, "只接受本机页面的请求")
            return
        parsed = urlparse(self.path)
        route = unquote(parsed.path)
        query = parse_qs(parsed.query)
        try:
            if route in ("/", "/index.html"):
                self.static_page("index.html")
            elif route == "/app.js":
                self.static("app.js", "application/javascript; charset=utf-8")
            elif route == "/style.css":
                self.static("style.css", "text/css; charset=utf-8")
            elif route == "/favicon.svg":
                fav = os.path.join(os.path.dirname(CODE_DIR), "favicon.svg")
                if os.path.isfile(fav):
                    with open(fav, "rb") as fh:
                        self.send(200, fh.read(), "image/svg+xml; charset=utf-8")
                else:
                    self.fail(404, "图标缺失")
            elif route == "/favicon.ico":
                self.send(204, b"", "image/x-icon")
            elif route == "/api/status":
                refresh = (query.get("refresh") or ["0"])[0] not in ("0", "", "false")
                deep = (query.get("deep") or ["0"])[0] not in ("0", "", "false")
                self.send_json(200, self.app.status(refresh=refresh, deep=deep))
            elif route == "/api/jobs":
                self.api_jobs(query)
            elif re.match(r"^/api/jobs/[^/]+/log$", route):
                self.api_job_log(route.split("/")[3], query)
            elif re.match(r"^/api/jobs/[^/]+$", route):
                self.api_job(route.split("/")[3])
            elif route == "/api/inbox":
                items, ignored = self.app._scan_inbox()
                self.send_json(200, {"ok": True, "items": items, "ignored": ignored})
            elif route == "/api/pdf/triage-info":
                uid = (query.get("uid") or [""])[0].strip()
                if not re.match(r"^B\d{4}$", uid):
                    self.fail(400, "uid 形如 B1234")
                else:
                    info = self.app.pdf_triage_info(uid)
                    self.send_json(
                        200, {"ok": True, "uid": uid, **(info or {"job_id": None, "result": None, "thumbs": []})}
                    )
            elif route == "/api/import/latest":
                self.api_import_latest()
            elif route == "/api/pending":
                self.send_json(200, {"ok": True, "items": self.app.pending()})
            elif route == "/api/staged":
                self.send_json(200, {"ok": True, **self.app.staged_books()})
            elif route == "/api/pipeline/recent":
                limit_raw = (query.get("limit") or ["30"])[0]
                self.send_json(200, {"ok": True, "items": self.app.pipeline_recent(limit=limit_raw)})
            elif route == "/api/split/books":
                batch = (query.get("batch") or [""])[0]
                self.send_json(200, {"ok": True, "batch": batch, "books": self.app.split_books(batch)})
            elif route == "/api/pdf/queue":
                self.send_json(200, dict(self.app.pdf_queue(), ok=True))
            elif route == "/api/docs/report":
                self.api_docs_report(query)
            elif route == "/api/pdf/books":
                books = self.app.pdf_books_index()
                counts = dict.fromkeys(PDF_DISPOSITIONS, 0)
                for row in books.values():
                    counts[row["disposition"]] += 1
                self.send_json(
                    200,
                    {
                        "ok": True,
                        "books": list(books.values()),
                        "counts": counts,
                        "today": self.app.pdf_today(),
                        "untriaged": untriaged_split(books),
                    },
                )
            elif route == "/api/ledger":
                self.send_json(200, self.app.ledger_tables())
            elif route == "/api/retire/drop":
                self.send_json(200, {"ok": True, "books": self.app.retire_drop()})
            elif route == "/api/retire/search":
                q = (query.get("q") or [""])[0].strip()
                if not q:
                    self.fail(400, "q 为空")
                else:
                    self.send_json(200, {"ok": True, "books": self.app.retire_search(q)})
            elif route == "/api/search/health":
                self.send_json(200, self.app.search_health())
            elif route == "/api/cold":
                self.send_json(200, self.app.cold_view())
            elif route == "/api/settings":
                self.send_json(200, {"ok": True, **self.app.get_settings()})
            elif route == "/api/services":
                self.send_json(200, {"ok": True, "services": self.app.services_status()})
            elif route == "/api/mobile/status":
                self.send_json(200, self.app.mobile_status())
            elif route == "/api/mobile/catalog":
                q = (query.get("q") or [""])[0]
                hc_raw = (query.get("has_cache") or [""])[0].strip().lower()
                has_cache = None if hc_raw == "" else hc_raw in ("1", "true", "yes", "on")
                self.send_json(200, self.app.mobile_catalog(query=q, has_cache=has_cache))
            elif route == "/api/mobile/outbox":
                self.send_json(200, self.app.mobile_outbox())
            elif route == "/api/mobile/bundle":
                uid = (query.get("uid") or [""])[0].strip()
                ic_raw = (query.get("include_cache") or ["1"])[0].strip().lower()
                include_cache = ic_raw not in ("0", "false", "no", "off")
                self.api_mobile_bundle(uid, include_cache=include_cache)
            elif route == "/api/mobile/progress":
                self.send_json(200, self.app.mobile_progress())
            elif route == "/api/mobile/inbox":
                self.send_json(200, self.app.mobile_inbox())
            elif route == "/api/file":
                self.api_file((query.get("path") or [""])[0])
            elif route.startswith("/api/"):
                self.fail(404, "没有这个接口")
            else:
                self.fail(404, "not found")
        except FileNotFoundError as exc:
            self.fail(404, str(exc))
        except ValueError as exc:
            self.fail(400, str(exc))
        except Exception as exc:
            traceback.print_exc()
            self.fail(500, "%s: %s" % (exc.__class__.__name__, exc))

    def api_jobs(self, query):
        state = (query.get("state") or [""])[0] or None
        if state and state not in STATES:
            self.fail(400, "state 不认识：%s" % state)
            return
        try:
            limit = int((query.get("limit") or ["200"])[0])
        except ValueError:
            limit = 200
        limit = max(1, min(limit, 1000))
        jobs = self.app.store.list(state=state, limit=limit)
        steps_map = self.app.store.steps_for_jobs([job["id"] for job in jobs])
        for job in jobs:
            job["steps"] = steps_map.get(job["id"], [])
        self.send_json(200, {"ok": True, "jobs": jobs, "counts": self.app.store.counts()})

    def api_job(self, job_id):
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        log_path = os.path.join(self.app.env.job_dir(job_id), "log.txt")
        payload = {
            "ok": True,
            "job": job,
            "steps": self.app.store.steps(job_id),
            "log_tail": redact(tail_lines(tail_bytes(log_path))),
            "commands": read_json(os.path.join(self.app.env.job_dir(job_id), "commands.json")) or [],
            "files": self.job_files(job_id),
        }
        if (job or {}).get("kind") == "import.apply":
            seed = read_json(os.path.join(self.app.env.job_dir(job_id), "docs-seed.json")) or {}
            payload["docs_job"] = seed.get("docs_job")
            split_seed = read_json(os.path.join(self.app.env.job_dir(job_id), "split-seed.json")) or {}
            payload["split_job"] = split_seed.get("split_job")
            payload["split_batch"] = split_seed.get("batch")
            if split_seed.get("split_jobs"):
                payload["split_jobs"] = split_seed.get("split_jobs")
        self.send_json(200, payload)

    def job_files(self, job_id):
        out = {}
        names = (
            "plan.json",
            "result.json",
            "review.json",
            "dry-run.json",
            "report.json",
            "commands.json",
            "worklist.json",
            "progress.json",
            "applied.json",
            "docs-seed.json",
            "split-seed.json",
        )
        for name in names:
            path = os.path.join(self.app.env.job_dir(job_id), name)
            if os.path.exists(path):
                out[name] = self.app.env.rel(path)
        books = os.path.join(self.app.env.job_dir(job_id), "books")
        if os.path.isdir(books):
            for name in sorted(os.listdir(books)):
                if re.match(r"^B\d{4}\.json$", name):
                    out["books/" + name] = self.app.env.rel(os.path.join(books, name))
        return out

    def api_job_log(self, job_id, query):
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        path = os.path.join(self.app.env.job_dir(job_id), "log.txt")
        try:
            size = os.path.getsize(path)
        except OSError:
            size = 0
        try:
            offset = int((query.get("offset") or ["0"])[0])
        except ValueError:
            offset = 0
        offset = max(0, min(offset, size))
        text = ""
        consumed = 0
        if offset < size:
            with open(path, "rb") as fh:
                fh.seek(offset)
                raw = fh.read(400_000)
            # 结尾的不完整多字节序列退回给下一页，不变成 U+FFFD；next 按实际
            # 消费的字节算，页与页之间不丢不重。一次 decode 拿 exc.start，
            # 逐字节回退最坏 O(n²)。
            try:
                text = raw.decode("utf-8")
                consumed = len(raw)
            except UnicodeDecodeError as exc:
                if exc.start == 0:
                    # 段首就是坏字节：按 replace 吞掉一个字节，offset 不能原地踏步
                    text = raw[:1].decode("utf-8", "replace")
                    consumed = 1
                else:
                    text = raw[: exc.start].decode("utf-8")
                    consumed = exc.start
        next_offset = offset + consumed
        self.send_json(
            200,
            {
                "ok": True,
                "offset": offset,
                "next": next_offset,
                "size": size,
                "eof": next_offset >= size,
                "text": redact(text),
            },
        )

    def api_mobile_bundle(self, uid, include_cache=True):
        artifact = self.app.mobile_bundle(uid, include_cache=include_cache)
        try:
            self.send_response(200)
            self.send_header("Content-Type", "application/zip")
            self.send_header("Content-Length", str(artifact.size))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("ETag", artifact.etag)
            self.send_header("Content-Disposition", 'attachment; filename="%s.bcbook"' % artifact.uid)
            self.end_headers()
            with open(artifact.path, "rb") as fh:
                while True:
                    chunk = fh.read(65536)
                    if not chunk:
                        break
                    self.wfile.write(chunk)
        except (BrokenPipeError, ConnectionResetError, OSError):
            self.close_connection = True

    def api_file(self, relpath):
        if not relpath:
            self.fail(400, "path 为空")
            return
        rel = relpath.strip().lstrip("/")
        if not any(pat.match(rel) for pat in FILE_ALLOW):
            self.fail(404, "不在白名单")
            return
        root = os.path.realpath(self.app.env.root)
        path = os.path.realpath(os.path.join(root, rel))
        if not (path == root or path.startswith(root + os.sep)):
            self.fail(404, "路径越界")
            return
        if rel.startswith("工作区/运维/jobs/"):
            # 白名单已挡点段，这里再按真实路径卡一道：软链也不能跑出 jobs/
            jobs_root = os.path.realpath(self.app.env.jobs)
            if not path.startswith(jobs_root + os.sep):
                self.fail(404, "路径越界")
                return
        if not os.path.isfile(path):
            self.fail(404, "文件不存在")
            return
        try:
            with open(path, "rb") as fh:
                body = fh.read()
        except OSError as exc:
            self.fail(404, "读不出：%s" % exc)
            return
        ext = os.path.splitext(path)[1].lower()
        if ext in TEXT_DOWNLOAD_EXTS:
            # 文本产物（日志/计划/结果）走下载口也要脱敏，与 /api/jobs/<id>/log 同口径
            body = redact(body.decode("utf-8", "replace")).encode("utf-8")
        extra = {"X-File-Name": quote(os.path.basename(path))}
        ctype = CONTENT_TYPES.get(ext, "application/octet-stream")
        if not ctype.startswith("image/"):
            # 裸 <a href> 下载拿不到自定义头：没 Content-Disposition 的话浏览器
            # 会把 .xlsx/.csv 存成 file.xlsx / file.csv
            extra["Content-Disposition"] = "attachment; filename*=UTF-8''%s" % quote(os.path.basename(path), safe="")
        self.send(200, body, ctype, extra)

    # ---- POST ------------------------------------------------------
    def do_POST(self):
        if not self.local_ok():
            self.fail(403, "只接受本机页面的请求")
            return
        route = unquote(urlparse(self.path).path)
        try:
            if route == "/api/import/upload":
                self.api_upload()
                return
            payload = self.body_json()
            handler = {
                "/api/import/scan": lambda: self.api_import_scan(payload),
                "/api/import/plan": lambda: self.api_import_plan(payload),
                "/api/import/apply": lambda: self.api_import_apply(payload),
                "/api/split/run": lambda: self.api_split_run(payload),
                "/api/split/recheck": lambda: self.api_split_recheck(payload),
                "/api/split/inspect": lambda: self.api_split_inspect(payload),
                "/api/split/accept": lambda: self.api_batch_accept(payload),
                "/api/pdf/triage": lambda: self.api_pdf_triage(payload),
                "/api/pdf/triage-batch": lambda: self.api_pdf_triage_batch(payload),
                "/api/pdf/settle": lambda: self.api_pdf_settle(payload),
                "/api/pdf/confirm": lambda: self.api_pdf_confirm(payload),
                "/api/pdf/run": lambda: self.api_pdf_run(payload),
                "/api/pdf/accept": lambda: self.api_batch_accept(
                    payload, default_batch=TRIAGE_BATCH_PREFIX + time.strftime("%Y-%m-%d")
                ),
                "/api/docs/run": lambda: self.api_docs_run(payload),
                "/api/maintain": lambda: self.api_maintain(payload),
                "/api/sync/reconcile": lambda: self.api_sync_reconcile(payload),
                "/api/sync/expand": lambda: self.api_sync_expand(payload),
                "/api/maintain/advanced": lambda: self.api_maintain_advanced(payload),
                "/api/manual/rescan": lambda: self.api_manual_rescan(payload),
                "/api/settings": lambda: self.send_json(200, self.app.save_settings(payload)),
                "/api/services/start": lambda: self.send_json(200, self.app.service_start(payload.get("key"))),
                "/api/mobile/start": lambda: self.send_json(200, self.app.mobile_start()),
                "/api/mobile/stop": lambda: self.send_json(200, self.app.mobile_stop()),
                "/api/mobile/restart": lambda: self.send_json(200, self.app.mobile_restart()),
                "/api/mobile/config": lambda: self.send_json(200, self.app.mobile_config(payload)),
                "/api/mobile/token/rotate": lambda: self.send_json(200, self.app.mobile_token_rotate()),
                "/api/mobile/outbox/enqueue": lambda: self.send_json(200, self.app.mobile_outbox_enqueue(payload)),
                "/api/mobile/outbox/remove": lambda: self.send_json(200, self.app.mobile_outbox_remove(payload)),
                "/api/mobile/outbox/clear": lambda: self.send_json(200, self.app.mobile_outbox_clear()),
                "/api/mobile/lan-pull": lambda: self.send_json(200, self.app.mobile_lan_pull(payload)),
                "/api/mobile/inbox/to-import": lambda: self.send_json(200, self.app.mobile_inbox_to_import(payload)),
                "/api/delete/dry-run": lambda: self.api_delete_dry(payload),
                "/api/delete/apply": lambda: self.api_delete_apply(payload),
                "/api/jobs/clean": lambda: self.api_clean(payload),
                "/api/search/start": lambda: self.send_json(200, self.app.search_start()),
                "/api/ledger/row": lambda: self.send_json(200, self.app.ledger_row_put(payload)),
                "/api/ledger/rows/delete": lambda: self.send_json(200, self.app.ledger_rows_delete(payload)),
                "/api/ledger/rows/confirm": lambda: self.send_json(200, self.app.ledger_rows_confirm(payload)),
                "/api/cold/reconcile": lambda: self.send_json(200, self.app.cold_reconcile()),
            }.get(route)
            if handler:
                if route in WRITE_ROUTES:
                    # busy 检查与 submit 必须原子：两个并发写请求都过了检查，
                    # 就会各起一个写任务抢同一份人账
                    with self.app.runner.submit_lock:
                        if self.writer_busy():
                            self.fail(409, "有写任务在跑，等它结束再发")
                            return
                        handler()
                else:
                    handler()
                return
            if re.match(r"^/api/jobs/[^/]+/cancel$", route):
                self.api_cancel(route.split("/")[3], payload)
                return
            if re.match(r"^/api/jobs/[^/]+/rerun$", route):
                self.api_rerun(route.split("/")[3])
                return
            if re.match(r"^/api/jobs/[^/]+/resolve$", route):
                self.api_resolve(route.split("/")[3], payload)
                return
            self.fail(404, "没有这个接口")
        except FileNotFoundError as exc:
            self.fail(404, str(exc))
        except ValueError as exc:
            self.fail(400, str(exc))
        except Exception as exc:
            traceback.print_exc()
            self.fail(500, "%s: %s" % (exc.__class__.__name__, exc))

    def writer_busy(self):
        snap = self.app.runner.snapshot()
        if snap["writer"]:
            return True
        # 只看排队中的「写」任务：只读任务排队不该让写按钮报「有写任务在跑」
        return any(not (KINDS.get(row["kind"]) or {}).get("readonly") for row in self.app.store.queued(limit=200))

    def api_upload(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length <= 0:
            self.fail(400, "空上传")
            return
        if length > UPLOAD_MAX:
            self.fail(413, "超过 2 GB 上限，用文件管理器放进收件箱")
            return
        raw = self.headers.get("X-Filename") or ""
        name = unquote(raw).replace("\\", "/").split("/")[-1].strip()
        if not name or name in (".", "..") or name.startswith(".") or any(ch in name for ch in "\x00\r\n"):
            self.fail(400, "文件名不合法：%r" % raw)
            return
        if ".." in name:
            self.fail(400, "文件名不能含 ..")
            return
        ext = os.path.splitext(name)[1].lower()
        accept = lib_common_module().ACCEPT_EXTS
        if ext not in accept:
            self.fail(400, "不收 .%s：只收 %s" % (ext.lstrip(".") or "无后缀", "、".join(sorted(accept))))
            return
        os.makedirs(self.app.env.inbox, exist_ok=True)
        target = os.path.join(self.app.env.inbox, name)
        stem, ext = os.path.splitext(name)
        n = 2
        while os.path.exists(target):
            target = os.path.join(self.app.env.inbox, "%s-%d%s" % (stem, n, ext))
            n += 1
        part = "%s.%d.part" % (target, threading.get_ident())
        # 并发同名上传各有各的 .part，不会交错写同一个临时文件；最后 os.replace
        # 谁后到谁生效。中断残留的 .part 不进收件箱清单（见 inbox）。
        got = 0
        with open(part, "wb") as fh:
            while got < length:
                chunk = self.rfile.read(min(262_144, length - got))
                if not chunk:
                    break
                fh.write(chunk)
                got += len(chunk)
        if got != length:
            with suppress(OSError):
                os.remove(part)
            self.fail(400, "上传中断：收到 %d / %d" % (got, length))
            return
        os.replace(part, target)
        self.app.invalidate_status()
        self.send_json(
            200, {"ok": True, "name": os.path.basename(target), "path": self.app.env.rel(target), "bytes": got}
        )

    def api_import_scan(self, _payload=None):
        def build(job_id):
            job_rel = self.app.env.rel(self.app.env.job_dir(job_id))
            out = os.path.join(job_rel, "plan.json")
            # 分类缓存落任务自己的目录：import.scan 标了 readonly，
            # 不能写共享的 工作区/批次/ingest/classify.json
            cache = os.path.join(job_rel, "classify.json")
            return [
                make_cmd(
                    self.app.env,
                    "scan",
                    "ingest.py",
                    ["scan", "--json", "--out", out, "--cache", cache],
                    accepts_root=True,
                )
            ]

        job_id = self.app.runner.submit("import.scan", "扫收件箱", build)
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_import_plan(self, payload):
        job_id = str(payload.get("job_id") or "")
        if not re.match(r"^[A-Za-z0-9._-]+$", job_id):
            self.fail(400, "job_id 不合法")
            return
        job = self.app.store.get(job_id)
        if not job or job["kind"] != "import.scan":
            self.fail(404, "没有这个扫描任务")
            return
        items = payload.get("items")
        if not isinstance(items, list):
            self.fail(400, "items 必须是数组")
            return
        path = os.path.join(self.app.env.job_dir(job_id), "plan.json")
        plan = read_json(path)
        if not isinstance(plan, list):
            self.fail(409, "原计划不存在")
            return
        if len(items) != len(plan):
            self.fail(400, "计划行数与磁盘上的不一致")
            return
        merged = []
        for old, new in zip(plan, items, strict=False):
            if not isinstance(new, dict):
                self.fail(400, "每行必须是对象")
                return
            row = dict(old)
            if old.get("plan_version") != 2:
                self.fail(409, "旧清单，先重新生成入库清单")
                return
            action = new.get("action", old.get("action"))
            if action not in ("add", "replace", "delete", "review"):
                self.fail(400, "动作不认识：%s" % action)
                return
            retention = new.get("retention", old.get("retention"))
            if retention not in ("keep", "review", "drop"):
                self.fail(400, "保留策略不认识：%s" % retention)
                return
            uid = str(new.get("uid", old.get("uid")) or "").strip()
            if uid and not re.match(r"^B\d{4}$", uid):
                self.fail(400, "uid 形如 B1234：%r" % uid)
                return
            if action == "replace" and not uid:
                self.fail(400, "换源行要填书号：%s" % (old.get("file") or ""))
                return
            subjects = new.get("subjects", old.get("subjects") or [])
            if isinstance(subjects, str):
                subjects = [s.strip() for s in re.split(r"[/,]", subjects) if s.strip()]
            if not isinstance(subjects, list):
                self.fail(400, "subjects 必须是数组或 一级/二级")
                return
            subjects = [str(x).strip() for x in subjects if str(x).strip()] or ["其他"]
            target_subjects = new.get("target_subjects", old.get("target_subjects") or [])
            if isinstance(target_subjects, str):
                target_subjects = [s.strip() for s in re.split(r"[/,]", target_subjects) if s.strip()]
            if not isinstance(target_subjects, list):
                self.fail(400, "target_subjects 必须是数组或 一级/二级")
                return
            target_subjects = [str(x).strip() for x in target_subjects if str(x).strip()] or ["其他"]
            title = str(new.get("title", old.get("title")) or "").strip()
            if not title:
                self.fail(400, "书名不能空：%s" % (old.get("file") or ""))
                return
            row.update(
                action=action,
                retention=retention,
                uid=uid,
                subjects=subjects,
                target_subjects=target_subjects,
                title=title,
            )
            merged.append(row)
        write_json_atomic(path, merged)
        self.send_json(200, {"ok": True, "items": len(merged), "plan_path": self.app.env.rel(path)})

    def api_import_latest(self):
        jobs = self.app.store.list(limit=100)
        job = next(
            (j for j in jobs if j.get("kind") == "import.scan" and j.get("state") in ("succeeded", "awaiting_review")),
            None,
        )
        plan = None
        if job is not None:
            plan = read_json(os.path.join(self.app.env.job_dir(job["id"]), "plan.json"))
        next_uid = self.app.next_uid()
        if not isinstance(plan, list) or not plan:
            self.send_json(200, {"ok": True, "job_id": None, "plan": None, "legacy": False, "next_uid": next_uid})
            return
        # 旧计划的 conflict/skip 没有对应按钮，也不再入库；让页面提示重新扫描。
        if any(not isinstance(i, dict) or i.get("plan_version") != 2 for i in plan) or any(
            i.get("action") not in ("add", "replace", "delete", "review") for i in plan
        ):
            self.send_json(
                200,
                {
                    "ok": True,
                    "job_id": job["id"],
                    "created": job.get("created"),
                    "plan": None,
                    "legacy": True,
                    "next_uid": next_uid,
                },
            )
            return
        for item in plan:
            name = os.path.basename(str(item.get("file") or ""))
            if not name or not os.path.isfile(os.path.join(self.app.env.inbox, name)):
                self.send_json(200, {"ok": True, "job_id": None, "plan": None, "legacy": False, "next_uid": next_uid})
                return
        self.send_json(
            200,
            {
                "ok": True,
                "job_id": job["id"],
                "created": job.get("created"),
                "plan": plan,
                "legacy": False,
                "next_uid": next_uid,
            },
        )

    def api_import_apply(self, payload):
        plan = plan_path(self.app.env, payload.get("plan_path"))
        items = read_json(plan)
        if not isinstance(items, list):
            self.fail(409, "计划不存在")
            return
        if not items:
            self.fail(400, "清单是空的，没有要入库的书")
            return
        if any(not isinstance(i, dict) or i.get("plan_version") != 2 for i in items):
            self.fail(409, "旧清单，先重新生成入库清单")
            return
        bad = [i for i in items if i.get("action") not in ("add", "replace", "delete", "review")]
        if bad:
            self.fail(400, "动作不认识：%s" % bad[0].get("action"))
            return
        review = [i for i in items if i.get("action") == "review"]
        if review:
            self.fail(400, "还有 %d 行待核，改成新增/换源/删除再入库" % len(review))
            return
        # 分类为空不再拦：落「其他」，且把归一后的值写回计划，页面与 apply 看到的一致。
        for item in items:
            if not (item.get("subjects") or []):
                item["subjects"] = ["其他"]
            if not (item.get("target_subjects") or []):
                item["target_subjects"] = ["其他"]
        no_uid = [i for i in items if i.get("action") == "replace" and not str(i.get("uid") or "").strip()]
        if no_uid:
            self.fail(400, "还有 %d 行换源没填书号" % len(no_uid))
            return
        for item in items:
            name = os.path.basename(str(item.get("file") or ""))
            if not name or name != item.get("file") or not os.path.isfile(os.path.join(self.app.env.inbox, name)):
                self.fail(400, "收件箱里没有这个文件：%s" % (item.get("file") or ""))
                return
        write_json_atomic(plan, items)
        env = self.app.env

        def _commands(job_id):
            # --result 写在这次 job 自己的目录下：后面接的 docs.run 靠它认新书
            result = os.path.join(env.job_dir(job_id), "applied.json")
            first = make_cmd(
                env,
                "ingest apply",
                "ingest.py",
                ["apply", plan, "--apply", "--result", result],
                accepts_root=True,
            )
            return [first, *rebuild_commands(env)]

        job_id = self.app.runner.submit(
            "import.apply",
            "导入入库 %s" % os.path.basename(os.path.dirname(plan)),
            _commands,
            plan_hash=plan_file_hash(plan),
        )
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_docs_run(self, payload):
        uids = uid_list(payload.get("uids"))
        only = ",".join(uids)
        env = self.app.env
        title = "文档转 md %d 本" % len(uids) if uids else "文档转 md"
        job_id = self.app.runner.submit(
            "docs.run",
            title,
            lambda jid: docs_commands(env, env.job_dir(jid), only=only),
        )
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_docs_report(self, query):
        job_id = (query.get("job_id") or [""])[0].strip()
        if not job_id:
            rows = [row for row in self.app.store.list(limit=200) if row.get("kind") == "docs.run"]
            if not rows:
                # 没跑过不是错：给 200 空包，别让页面每次开都背一条控制台 404。
                self.send_json(200, {"ok": True, "job_id": None, "report": None, "none": True})
                return
            # 默认取「最近一次真转过书的」：手动补转零本也会留一条空任务，
            # 不能让它把上一次转换的明细顶掉。
            job_id = rows[0]["id"]
            for row in rows:
                rep = read_json(os.path.join(self.app.env.job_dir(row["id"]), "report.json")) or {}
                if int((rep.get("summary") or {}).get("total") or 0) > 0:
                    job_id = row["id"]
                    break
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        if job.get("kind") != "docs.run":
            self.fail(400, "%s 不是文档转 md 任务" % job_id)
            return
        base = self.app.env.job_dir(job_id)
        self.send_json(
            200,
            {
                "ok": True,
                "job_id": job_id,
                "state": job.get("state"),
                "progress": read_json(os.path.join(base, "progress.json")),
                "report": read_json(os.path.join(base, "report.json")),
            },
        )

    def api_split_run(self, payload):
        uids = uid_list(payload.get("uids"))
        only = (payload.get("only") or "").strip()
        batch = (payload.get("batch") or "").strip()
        if only:
            if not re.match(r"^B\d{4}$", only):
                self.fail(400, "uid 形如 B1234")
                return
            batch_dir = safe_batch_dir(self.app.env, batch)
            if batch_dir is None:
                self.fail(400, "只重跑一本要给已有批次名")
                return
            if not os.path.isdir(batch_dir):
                self.fail(404, "批次不存在：%s" % batch)
                return
            uids = [only]
        if not uids:
            self.fail(400, "uids 为空")
            return
        try:
            workers = max(1, min(int(payload.get("workers") or 4), 16))
        except (TypeError, ValueError):
            workers = 4
        replace = bool(payload.get("replace"))
        if not only:
            batch = "resplit-ops-" if replace else "split-ops-"
            batch += time.strftime("%Y%m%d-%H%M%S")
        commands = split_commands(self.app.env, batch, uids, workers=workers, replace=replace, only=only)
        job_id = self.app.runner.submit(
            "split.run",
            "%s %d 本" % ("重拆" if replace else "拆章", len(uids)),
            commands,
            batch_dir=os.path.join("工作区", "批次", batch),
        )
        self.send_json(200, {"ok": True, "job_id": job_id, "batch": batch})

    def split_target(self, payload):
        uid = (payload.get("uid") or "").strip()
        batch = (payload.get("batch") or "").strip()
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return None
        batch_dir = safe_batch_dir(self.app.env, batch)
        if batch_dir is None:
            self.fail(400, "批次名不合法")
            return None
        if not os.path.isdir(os.path.join(batch_dir, "logs")):
            self.fail(404, "这个批次没有记录")
            return None
        return batch, uid

    def api_split_recheck(self, payload):
        target = self.split_target(payload)
        if target is None:
            return
        batch, uid = target
        commands = [
            make_cmd(
                self.app.env,
                "split",
                "split_md_batch.py",
                ["--batch", batch, "--only", uid, "--workers", "1", "--report-json", "--recheck"],
            )
        ]
        commands += rebuild_commands(self.app.env)
        job_id = self.app.runner.submit(
            "split.run", "重新检查 %s" % uid, commands, batch_dir=os.path.join("工作区", "批次", batch)
        )
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_split_inspect(self, payload):
        target = self.split_target(payload)
        if target is None:
            return
        batch, uid = target

        def build(job_id):
            out = os.path.join(self.app.env.rel(self.app.env.job_dir(job_id)), "result.json")
            return [make_cmd(self.app.env, "review", "md_review_report.py", [batch, uid, "--json", out])]

        job_id = self.app.runner.submit("split.inspect", "查看问题 %s" % uid, build)
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_batch_accept(self, payload, default_batch=None):
        """给 staged-review 写入 overrides/<uid>.json（accept 理由），拆章与 PDF 共用。"""
        uid = (payload.get("uid") or "").strip()
        batch = (payload.get("batch") or default_batch or "").strip()
        reason = (payload.get("reason") or "").strip()
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return
        if not batch or not re.match(r"^(?!\.{1,2}$)[A-Za-z0-9._-]+$", batch):
            self.fail(400, "批次名不合法")
            return
        batch_dir = safe_batch_dir(self.app.env, batch)
        if batch_dir is None:
            self.fail(404, "批次不合法：%s" % batch)
            return
        if default_batch and batch == default_batch:
            os.makedirs(batch_dir, exist_ok=True)
        elif not os.path.isdir(batch_dir):
            self.fail(404, "批次不存在：%s" % batch)
            return
        if not reason:
            self.fail(400, "受理理由不能空")
            return
        ov_path = os.path.join(batch_dir, "overrides", uid + ".json")
        existing = read_json(ov_path)
        doc = dict(existing) if isinstance(existing, dict) else {}
        doc["accept"] = reason
        with ledger_lock(self.app.env):
            write_json_atomic(ov_path, doc)
        self.send_json(200, {"ok": True, "path": self.app.env.rel(ov_path), "accept": reason})

    def api_pdf_triage(self, payload):
        uid = (payload.get("uid") or "").strip()
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return

        def build(job_id):
            out = self.app.env.rel(self.app.env.job_dir(job_id))
            return [
                make_cmd(self.app.env, "triage", "ops_pdf_triage.py", ["--uid", uid, "--out", out], accepts_root=True)
            ]

        job_id = self.app.runner.submit("pdf.triage", "分诊 %s" % uid, build)
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_pdf_confirm(self, payload):
        uid = (payload.get("uid") or "").strip()
        route = (payload.get("route") or "").strip()
        reason = (payload.get("reason") or "").strip()
        model = payload.get("model") or {}
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return
        if route not in PDF_ROUTES:
            self.fail(400, "route 只收：%s" % "、".join(PDF_ROUTES))
            return
        job_id = (payload.get("job_id") or "").strip()
        job = self.app.store.get(job_id) if job_id else None
        if job is None or job.get("kind") != "pdf.triage":
            job = next(
                (
                    row
                    for row in self.app.store.list(limit=500)
                    if row.get("kind") == "pdf.triage" and row.get("title") == "分诊 " + uid
                ),
                None,
            )
        if not job:
            self.fail(400, "先对这个 uid 做分诊，分诊结果里才有 triage.csv")
            return
        job_dir = self.app.env.job_dir(job["id"])
        # 批量分诊把产物写进 jobs/<id>/<uid>/，单本分诊写在 jobs/<id>/ 下
        per_uid = os.path.join(job_dir, uid)
        triage_csv = next(
            (
                p
                for p in (os.path.join(per_uid, "triage.csv"), os.path.join(job_dir, "triage.csv"))
                if os.path.isfile(p)
            ),
            None,
        )
        if triage_csv is None:
            self.fail(400, "分诊结果没有 triage.csv，重跑分诊")
            return
        result = next(
            (
                blob
                for blob in (
                    read_json(os.path.join(per_uid, "result.json")),
                    read_json(os.path.join(job_dir, "result.json")),
                )
                if isinstance(blob, dict) and blob.get("uid") == uid
            ),
            None,
        )
        if not result:
            self.fail(400, "分诊结果与 uid 不一致")
            return
        with open(triage_csv, encoding="utf-8", newline="") as fh:
            reader = csv.DictReader(fh)
            triage_fields = reader.fieldnames or []
            triage_row = next(reader, None)
        if not triage_row or not triage_fields:
            self.fail(400, "分诊 triage.csv 没有数据行")
            return
        if (triage_row.get("uid") or "").strip() != uid:
            # 按这一行的 uid 写 upsert，就会把 route 记到别的书上
            self.fail(400, "分诊结果里的 uid 与请求不一致")
            return
        batch = TRIAGE_BATCH_PREFIX + time.strftime("%Y-%m-%d")
        batch_dir = os.path.join(self.app.env.batches, batch)
        review_dir = os.path.join(batch_dir, "review")
        os.makedirs(batch_dir, exist_ok=True)
        batch_triage = os.path.join(batch_dir, "triage.csv")
        with ledger_lock(self.app.env):
            upsert_csv(batch_triage, triage_row, triage_fields)
            # 指标文件与 triage.csv 同目录：批量分诊在 jobs/<id>/<uid>/，单本在
            # jobs/<id>/。用 triage_csv 的目录，别硬编码 job 根。
            self.app.merge_pdf_metrics(batch_dir, os.path.dirname(triage_csv), uid)
            review = {
                "uid": uid,
                "verdict": payload.get("verdict") or route,
                "evidence": payload.get("evidence") or "",
                "route": route,
                "reason": reason,
                "model": (
                    {
                        "route": model.get("route"),
                        "confidence": model.get("confidence"),
                        "reason": model.get("reason"),
                        "at": model.get("at") or now_iso(),
                    }
                    if isinstance(model, dict) and model.get("route")
                    else None
                ),
                "at": now_iso(),
            }
            write_json_atomic(os.path.join(review_dir, uid + ".json"), review)
            job_id = self.app.runner.submit(
                "pdf.confirm",
                "分诊确认 %s → %s" % (uid, route),
                [
                    make_cmd(
                        self.app.env,
                        "apply_review",
                        "pdf_apply_review.py",
                        [
                            "--batch",
                            batch,
                            "--triage",
                            self.app.env.rel(batch_triage),
                            "--out-dir",
                            self.app.env.rel(batch_dir),
                            "--review",
                            self.app.env.rel(review_dir),
                        ],
                    )
                ],
                batch_dir=os.path.join("工作区", "批次", batch),
            )
        # 只有校验与落盘都过了，分诊任务才算确认完：先改状态再写，写失败就
        # 停在 succeeded，人以为那本书已经处置了
        if job.get("state") == "awaiting_review":
            self.app.store.update(job["id"], state="succeeded", ended=now_iso(), summary="已确认 route=%s" % route)
        self.send_json(
            200,
            {
                "ok": True,
                "job_id": job_id,
                "review": self.app.env.rel(os.path.join(review_dir, uid + ".json")),
                "batch": batch,
            },
        )

    def api_pdf_triage_batch(self, payload):
        uids = uid_list(payload.get("uids"))
        index = self.app.pdf_books_index()
        explicit = bool(uids)
        if not uids:
            uids = [uid for uid, row in index.items() if row["disposition"] == "untriaged"]
        if not uids:
            self.fail(400, "没有未分诊的 PDF")
            return
        unknown = [uid for uid in uids if uid not in index]
        if unknown:
            self.fail(400, "这些不在待转 PDF 里：%s" % "、".join(unknown))
            return
        if not explicit:
            # 已经有建议的书不再跑一次，模型要钱，建议又不会变
            have = self.app.pdf_suggestions(uids)
            uids = [uid for uid in uids if uid not in have]
            if not uids:
                self.fail(400, "未分诊的书都已经有建议，去清单里确认")
                return

        def build(job_id):
            job_dir = self.app.env.job_dir(job_id)
            return [
                make_cmd(
                    self.app.env,
                    "triage " + uid,
                    "ops_pdf_triage.py",
                    ["--uid", uid, "--out", self.app.env.rel(os.path.join(job_dir, uid))],
                    accepts_root=True,
                )
                for uid in uids
            ]

        job_id = self.app.runner.submit("pdf.triage", "批量分诊 %d 本" % len(uids), build)
        self.send_json(200, {"ok": True, "job_id": job_id, "uids": uids})

    def api_pdf_settle(self, payload):
        items = payload.get("items")
        if not isinstance(items, list) or not items:
            self.fail(400, "items 为空")
            return
        clean, routes, seen = [], collections.Counter(), set()
        for item in items:
            if not isinstance(item, dict):
                self.fail(400, "items 里每一项要是 {uid, route}")
                return
            uid = str(item.get("uid") or "").strip()
            route = str(item.get("route") or "").strip()
            if not re.match(r"^B\d{4}$", uid):
                self.fail(400, "uid 形如 B1234")
                return
            if route not in PDF_SETTLE_ROUTES:
                self.fail(400, "route 只收：%s" % "、".join(PDF_SETTLE_ROUTES))
                return
            if uid in seen:
                continue
            seen.add(uid)
            clean.append({"uid": uid, "route": route})
            routes[route] += 1
        index = self.app.pdf_books_index()
        unknown = [item["uid"] for item in clean if item["uid"] not in index]
        if unknown:
            self.fail(400, "这些不在待转 PDF 里：%s" % "、".join(unknown))
            return
        for item in clean:
            suggestion = index[item["uid"]].get("suggestion") or {}
            follow = suggestion.get("route") == item["route"]
            item["reason"] = "按分诊建议确认" if follow else "在 PDF 清单里改处置"
            item["suggestion"] = suggestion if follow else None
        # 批次账读改写与 confirm 同一把锁：并发 settle 之间、settle 与 confirm
        # 之间都不能互相抹行。
        with ledger_lock(self.app.env):
            batch, command = self.app.pdf_settle(clean, index)
            job_id = self.app.runner.submit(
                "pdf.confirm", "改处置 %d 本" % len(clean), [command], batch_dir=os.path.join("工作区", "批次", batch)
            )
        self.send_json(200, {"ok": True, "job_id": job_id, "batch": batch, "routes": dict(routes)})

    def api_pdf_run(self, payload):
        uids = uid_list(payload.get("uids"))
        if not uids:
            self.fail(400, "uids 为空")
            return
        try:
            limit = int(payload.get("limit") or 0)
        except (TypeError, ValueError):
            limit = 0
        try:
            workers = max(1, min(int(payload.get("workers") or 3), 8))
        except (TypeError, ValueError):
            workers = 3
        force = payload.get("force") is True
        replace = payload.get("replace") is True
        index = self.app.pdf_books_index()
        unknown = [uid for uid in uids if uid not in index]
        if unknown:
            self.fail(400, "这些不在待转 PDF 里：%s" % "、".join(unknown))
            return
        groups = collections.defaultdict(list)
        for uid in uids:
            groups[index[uid]["disposition"]].append(uid)
        gallery, japanese = groups["gallery"], groups["ja"]
        convert, untriaged = groups["convert"], groups["untriaged"]
        if untriaged:
            # 已经有建议（含人工确认）的书不再烧一遍模型：建议不会变，点一次
            # 转一次只会循环烧额度。要重跑分诊得去分诊页或带 force
            already = self.app.pdf_suggestions(untriaged)
            if already and not force:
                untriaged = [uid for uid in untriaged if uid not in already]
        if (gallery or japanese) and not force:
            self.fail(
                400,
                "选中的 %d 本里有 %d 本只记图册、%d 本日文暂缓，默认不转；"
                "要转就再确认一次" % (len(gallery) + len(japanese), len(gallery), len(japanese)),
            )
            return
        batch = TRIAGE_BATCH_PREFIX + time.strftime("%Y-%m-%d")
        batch_dir = os.path.join(self.app.env.batches, batch)
        batch_triage = os.path.join(batch_dir, "triage_final.csv")
        triage = self.app.env.rel(batch_triage)
        routes = {"ocr": [], "text": []}
        commands = []
        carried = []
        if convert:
            routes.update(split_by_route(batch_triage, convert))
            placed = set(routes.get("ocr") or []) | set(routes.get("text") or [])
            carried = [uid for uid in convert if uid not in placed]
            if carried:
                for uid in carried:
                    key = "ocr" if index[uid]["route"] == "OCR" else "text"
                    routes[key].append(uid)
                    placed.add(uid)
            missing = [uid for uid in convert if uid not in placed]
            if missing:
                self.fail(400, "这些 uid 在 %s 里没有可转的 route，先做分诊确认：%s" % (triage, "、".join(missing)))
                return
        forced = gallery + japanese
        if forced:
            routes["ocr"] = (routes.get("ocr") or []) + forced
        # limit 是整次任务的总预算，连 forced 一起算：以前每个路线各传一遍
        # --limit，混合选择时最多能跑 2×limit+len(forced)。按路线顺序（ocr 在前）
        # 扣预算，超出的留在分诊表里，下次再转。
        budget, skipped = limit, []
        if limit:
            for name in sorted(routes):
                group = routes[name]
                keep = group[: max(0, budget)]
                skipped.extend(group[len(keep) :])
                routes[name] = keep
                budget -= len(keep)
        allocated = {uid for group in routes.values() for uid in group}
        # carry/forced 也要吃同一份预算：它们先写 triage_final.csv，必须排在
        # 驱动前面，但只能带预算里留下来的 uid，否则 --limit 对这两类不生效。
        kept_carried = [uid for uid in carried if uid in allocated]
        kept_forced = [uid for uid in forced if uid in allocated]
        if kept_carried or kept_forced:
            # 两类都要落 triage_final.csv/skip_list.tsv，合成一次 apply_review：
            # 分两条同名命令会被任意一条覆盖，后写的看不到前一条的行。
            commands.append(self.settle_pdf(kept_carried, kept_forced, index))
        for name in sorted(routes):
            group = routes[name]
            if not group:
                continue
            args = [
                "--batch",
                batch,
                "--route",
                name,
                "--uids",
                ",".join(group),
                "--workers",
                str(workers),
                "--triage",
                triage,
                "--report-json",
            ]
            if replace or any((index.get(u) or {}).get("has_md") for u in group):
                # 换源后待转的书磁盘已有旧 md/，不带 --replace 会直接 skipped-has-md
                args.append("--replace")
            commands.append(make_cmd(self.app.env, "pdf %s" % name, "pdf_md_batch.py", args))
        triage_jobs = []
        for uid in untriaged:

            def build(job_id, uid=uid):
                out = self.app.env.rel(self.app.env.job_dir(job_id))
                return [
                    make_cmd(
                        self.app.env, "triage", "ops_pdf_triage.py", ["--uid", uid, "--out", out], accepts_root=True
                    )
                ]

            triage_jobs.append(self.app.runner.submit("pdf.triage", "分诊 %s" % uid, build))
        job_id = None
        if commands:
            commands += rebuild_commands(self.app.env)
            job_id = self.app.runner.submit(
                "pdf.run", "PDF 转 md %d 本" % len(allocated), commands, batch_dir=os.path.join("工作区", "批次", batch)
            )
        response = {
            "ok": True,
            "job_id": job_id,
            "batch": batch if job_id else "",
            "routes": {k: len(v) for k, v in routes.items() if v},
            "forced": len([uid for uid in forced if uid in allocated]),
            "triaged": len(untriaged),
            "carried": len([uid for uid in carried if uid in allocated]),
            "triage_jobs": triage_jobs,
            "limit": limit,
            "over_limit": len(skipped),
        }
        if skipped:
            response["note"] = (
                "限额 %d 本是这次任务的总预算（含二次确认的书），"
                "超出的 %d 本没排进，留在分诊表里下次再转" % (limit, len(skipped))
            )
        self.send_json(200, response)

    def settle_pdf(self, carried, forced, index):
        """carry/forced 合成一次 apply_review，排在驱动前面写 triage_final.csv。

        carried 沿用之前批次的 route；forced 改判 OCR。两类都在同一份批次账里，
        必须一次写完，否则第二条命令会把第一条的行覆盖掉。
        """
        items = [
            {"uid": uid, "route": index[uid]["route"], "reason": "今天这张表里没有这本书，沿用之前批次的 route"}
            for uid in carried
        ]
        items += [
            {"uid": uid, "route": "OCR", "verdict": "文字书", "reason": "在 PDF 清单里二次确认按扫描识别转"}
            for uid in forced
        ]
        # 与 api_pdf_confirm 用同一把锁：两处都在读改写当天的 triage.csv，
        # 并发时后写的一方会把前一方刚加的行抹掉。
        with ledger_lock(self.app.env):
            return self.app.pdf_settle(items, index)[1]

    def api_maintain(self, payload):
        # steps 缺省走默认清单；显式给空数组是「一个都没选」，不能静默当成默认
        steps = payload.get("steps")
        if steps is None:
            steps = list(FINISH_DEFAULT)
        if not isinstance(steps, list):
            self.fail(400, "steps 必须是数组")
            return
        if not steps:
            self.fail(400, "没有选步骤")
            return
        unknown = [s for s in steps if s not in MAINTAIN_STEPS]
        if unknown:
            self.fail(400, "不认识的步骤：%s" % "、".join(map(str, unknown)))
            return
        ordered = [s for s in MAINTAIN_ORDER if s in steps]
        if not ordered:
            self.fail(400, "没有选步骤")
            return
        commands = []
        for key in ordered:
            spec = MAINTAIN_STEPS[key]
            commands.append(make_cmd(self.app.env, key, spec["script"], spec["args"], marker=spec.get("marker")))
        job_id = self.app.runner.submit("maintain", "收尾 %d 步" % len(ordered), commands)
        self.send_json(200, {"ok": True, "job_id": job_id, "steps": ordered})

    def api_sync_reconcile(self, payload):
        """偏差兜底增量同步：按需仅跑增量元数据、FTS5 --sync、向量 --sync、快速体检与可选导出。"""
        allowed = ("meta", "fts", "embed", "expand", "catalog", "doc", "audit")
        steps = payload.get("steps")
        if steps is None:
            steps = ["meta", "fts", "embed", "audit"]
        if not isinstance(steps, list) or not steps:
            self.fail(400, "steps 不能为空")
            return
        bad = [s for s in steps if s not in allowed]
        if bad:
            self.fail(400, "不支持的增量步骤：%s" % "、".join(map(str, bad)))
            return
        ordered = [s for s in allowed if s in steps]
        commands = []
        for key in ordered:
            if key == "meta":
                commands.append(
                    make_cmd(
                        self.app.env,
                        "db",
                        "build_library.py",
                        ["--emit-json"],
                        marker=r'"conflicts":\s*0',
                    )
                )
                commands.append(make_cmd(self.app.env, "awards", "build_views.py", []))
            elif key == "fts":
                commands.append(
                    make_cmd(self.app.env, "fts sync", "build_para_index.py", ["--sync"], accepts_root=True)
                )
            elif key == "embed":
                # 向量库尚未首次建库时，日常「补齐偏差」不顺带触发 6-7 小时全库建库（除非显式 force_embed）
                run_embed = bool(payload.get("force_embed"))
                if not run_embed:
                    try:
                        scripts = self.app.env.scripts
                        if scripts not in sys.path:
                            sys.path.insert(0, scripts)
                        import embed_corpus as EC

                        ediff = EC.diff_embed(self.app.env.root, check_network=False)
                        run_embed = bool(ediff.get("orphan")) or bool(
                            ediff.get("has_db") and (ediff.get("chunks") or 0) > 0
                        )
                    except Exception:
                        run_embed = False
                if run_embed:
                    commands.append(
                        make_cmd(
                            self.app.env,
                            "embed sync",
                            "embed_corpus.py",
                            ["--sync", "--allow-missing-engine"],
                            accepts_root=True,
                        )
                    )
            elif key == "expand":
                commands.append(make_cmd(self.app.env, "expand", "build_expand.py", ["--all", "--workers", "6"]))
            elif key == "catalog":
                commands.append(make_cmd(self.app.env, "catalog", "gen_book_catalog.py", [], marker=r"未匹配 0 条"))
            elif key == "doc":
                commands.append(make_cmd(self.app.env, "doc", "build_index.py", []))
            elif key == "audit":
                commands.append(make_cmd(self.app.env, "audit", "audit_state.py", [], marker=r"FAIL 0 项"))
        job_id = self.app.runner.submit("sync.reconcile", "增量同步 %d 步" % len(ordered), commands)
        self.send_json(200, {"ok": True, "job_id": job_id, "steps": ordered})

    def api_sync_expand(self, payload):
        """付费可选：按指定书或全库未覆盖章节增量跑 LLM 章级主题扩展。"""
        uids = uid_list(payload.get("uids"))
        args = ["--books", ",".join(uids), "--workers", "6"] if uids else ["--all", "--workers", "6"]
        cmd = make_cmd(self.app.env, "expand", "build_expand.py", args)
        title = "主题扩展 %d 本" % len(uids) if uids else "增量主题扩展（未覆盖章节）"
        job_id = self.app.runner.submit("sync.expand", title, [cmd])
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_maintain_advanced(self, payload):
        """低频高级运维与灾备：向量零推理压缩、词法全量重建、向量全量重嵌、深度体检+四箱验收。"""
        action = str(payload.get("action") or "").strip()
        if action == "embed_init":
            cmd = make_cmd(self.app.env, "embed init", "embed_corpus.py", ["--sync"], accepts_root=True)
            job_id = self.app.runner.submit("sync.embed", "首次构建全库向量索引", [cmd])
        elif action == "embed_compact":
            cmd = make_cmd(self.app.env, "embed compact", "embed_corpus.py", ["--compact"], accepts_root=True)
            job_id = self.app.runner.submit("embed.compact", "向量库零推理压缩", [cmd])
        elif action == "fts_rebuild":
            cmd = make_cmd(self.app.env, "index", "build_para_index.py", ["--rebuild"], accepts_root=True)
            job_id = self.app.runner.submit("maintain", "全量重建词法索引 index.db", [cmd])
        elif action == "embed_rebuild":
            cmd = make_cmd(self.app.env, "embed rebuild", "embed_corpus.py", ["--force"], accepts_root=True)
            job_id = self.app.runner.submit("sync.embed", "全量重嵌向量库", [cmd])
        elif action == "deep_verify":
            cmds = [
                make_cmd(self.app.env, "audit", "audit_state.py", ["--deep"], marker=r"FAIL 0 项"),
                make_cmd(self.app.env, "verify", "verify_phase.py", [], marker=r"(?m)^全过：\d+ 项\s*$"),
            ]
            job_id = self.app.runner.submit("maintain", "深度体检与四箱验收", cmds)
        else:
            self.fail(400, "不支持的高级动作：%s" % action)
            return
        self.send_json(200, {"ok": True, "job_id": job_id, "action": action})

    def api_manual_rescan(self, _payload=None):
        """手工格式（djvu/csv 等）把转好的 md 放进 books/<uid>/md/ 后，扫描落位并自动触发增量检索同步。"""
        cmds = [
            make_cmd(self.app.env, "build_library", "build_library.py", ["--emit-json"], marker=r'"conflicts":\s*0'),
            make_cmd(self.app.env, "gen_book_catalog", "gen_book_catalog.py", [], marker=r"未匹配 0 条"),
        ]
        job_id = self.app.runner.submit("manual.rescan", "扫描手工正文落位", cmds)
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_delete_dry(self, payload):
        uid = (payload.get("uid") or "").strip()
        reason = (payload.get("reason") or "").strip()
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return
        if not reason:
            self.fail(400, "理由不能空")
            return
        job_id = self.app.runner.submit(
            "delete.dry-run",
            "删书预览 %s" % uid,
            [
                make_cmd(
                    self.app.env,
                    "dry-run",
                    "retire_book.py",
                    ["--uid", uid, "--reason", reason, "--dry-run", "--json"],
                    accepts_root=True,
                    capture="dry-run.json",
                )
            ],
        )
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_delete_apply(self, payload):
        uid = (payload.get("uid") or "").strip()
        reason = (payload.get("reason") or "").strip()
        plan_hash = (payload.get("plan_hash") or "").strip()
        confirm = (payload.get("confirm_uid") or "").strip()
        if not re.match(r"^B\d{4}$", uid):
            self.fail(400, "uid 形如 B1234")
            return
        if confirm != uid:
            self.fail(400, "输入的 uid 与目标不一致")
            return
        if not plan_hash:
            self.fail(400, "缺 plan_hash，先做预览")
            return
        if not reason:
            self.fail(400, "理由不能空")
            return
        if payload.get("confirm") is not True:
            # 设计与 README 都把「勾选确认」列为 apply 条件，前端有 checkbox，
            # 服务端也得卡住，不然一个脚本就能跳过人确认
            self.fail(400, "没勾选确认")
            return
        if self.writer_busy():
            self.fail(409, "有写任务在跑，等它结束再发")
            return
        job_id = self.app.runner.submit(
            "delete.apply",
            "删书 %s" % uid,
            [
                make_cmd(
                    self.app.env,
                    "retire",
                    "retire_book.py",
                    ["--uid", uid, "--reason", reason, "--plan-hash", plan_hash, "--apply"],
                    accepts_root=True,
                )
            ],
            plan_hash=plan_hash,
        )
        self.send_json(200, {"ok": True, "job_id": job_id})

    def api_clean(self, payload):
        dry_run = (payload or {}).get("dry_run", False)
        if not isinstance(dry_run, bool):
            raise ValueError("dry_run 必须是布尔值")
        res = self.app.clean(dry_run=dry_run)
        if not dry_run:
            self.app.invalidate_status()
        return self.send_json(200, dict(ok=True, **res))

    def api_resolve(self, job_id, payload):
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        if job["state"] != "awaiting_review":
            self.fail(409, "只有待确认的任务可以人工收口：%s" % job["state"])
            return
        resolution = str(payload.get("resolution") or "succeeded").strip()
        spec = {
            "succeeded": ("succeeded", "人工确认完成"),
            "failed": ("failed", "人工标为失败"),
            "dismissed": ("cancelled", "人工忽略关闭"),
        }.get(resolution)
        if not spec:
            self.fail(400, "resolution 只收 succeeded / failed / dismissed")
            return
        new_state, label = spec
        note = str(payload.get("note") or "").strip()[:200]
        suffix = "；%s%s" % (label, ("：" + note) if note else "")
        summary = (job.get("summary") or "") + suffix
        self.app.store.update(job_id, state=new_state, ended=now_iso(), summary=summary)
        os.makedirs(self.app.env.job_dir(job_id), exist_ok=True)
        self.app.runner._log(job_id, "\n---- 人工收口 %s：%s ----\n" % (new_state, suffix.lstrip("；")))
        self.app.invalidate_status()
        self.send_json(200, {"ok": True, "job": self.app.store.get(job_id)})

    def api_cancel(self, job_id, payload):
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        if job["state"] in DONE_STATES or job["state"] == "awaiting_review":
            self.fail(409, "任务已结束：%s" % job["state"])
            return
        if self.app.runner.cancel(job_id):
            self.send_json(200, {"ok": True, "job_id": job_id, "state": "cancelling"})
        else:
            self.fail(409, "取消不了")

    def api_rerun(self, job_id):
        job = self.app.store.get(job_id)
        if not job:
            self.fail(404, "没有这个任务")
            return
        commands = read_json(os.path.join(self.app.env.job_dir(job_id), "commands.json"))
        if not commands:
            self.fail(409, "找不到原来的命令行")
            return
        commands = [retarget(self.app.env, c) for c in commands if isinstance(c, dict)]
        if not commands:
            self.fail(409, "原来的命令行里没有可重跑的步骤")
            return

        def enqueue():
            return self.app.runner.submit(
                job["kind"],
                job["title"] + "（重跑）",
                commands,
                batch_dir=job.get("batch_dir"),
                plan_hash=job.get("plan_hash"),
            )

        if KINDS.get(job["kind"], {}).get("readonly"):
            new_id = enqueue()
        else:
            with self.app.runner.submit_lock:
                if self.writer_busy():
                    self.fail(409, "有写任务在跑，等它结束再发")
                    return
                new_id = enqueue()
        self.send_json(200, {"ok": True, "job_id": new_id})


WRITE_ROUTES = (
    "/api/import/apply",
    "/api/split/run",
    "/api/split/recheck",
    "/api/split/accept",
    "/api/pdf/settle",
    "/api/pdf/confirm",
    "/api/pdf/run",
    "/api/pdf/accept",
    "/api/docs/run",
    "/api/maintain",
    "/api/sync/reconcile",
    "/api/sync/expand",
    "/api/maintain/advanced",
    "/api/manual/rescan",
    "/api/delete/apply",
    "/api/ledger/row",
    "/api/ledger/rows/delete",
    "/api/ledger/rows/confirm",
    "/api/cold/reconcile",
)
PDF_ROUTES = ("OCR", "本地抽文本", "不转-记图册", "人工确认", "日文暂缓")

BATCH_NAME_RE = re.compile(r"^(?!\.{1,2}$)[A-Za-z0-9._-]+$")


def safe_batch_dir(env, batch):
    """批次名转目录：点段与分隔符不收，真实路径必须正好落在 工作区/批次/ 下。"""
    if not isinstance(batch, str) or not BATCH_NAME_RE.match(batch):
        return None
    path = os.path.join(env.batches, batch)
    if os.path.realpath(path) != os.path.join(os.path.realpath(env.batches), batch):
        return None
    return path


def plan_path(env, raw):
    if not isinstance(raw, str) or not raw.strip():
        raise ValueError("plan_path 为空")
    rel = raw.strip()
    if not rel.startswith("工作区/运维/jobs/"):
        raise ValueError("plan_path 必须在 工作区/运维/jobs/ 下")
    path = os.path.realpath(os.path.join(env.root, rel))
    root = os.path.realpath(env.root)
    if not path.startswith(root + os.sep):
        raise ValueError("plan_path 越界")
    if not os.path.exists(path):
        raise ValueError("plan 文件不存在：%s" % rel)
    return path


def plan_file_hash(path):
    """plan 内容哈希，给 job.plan_hash。这个字段在删书那边是预览哈希，
    导入这边以前错存了文件路径，排查时误导。"""
    try:
        with open(path, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()[:16]
    except OSError:
        return ""


def uid_list(raw):
    if isinstance(raw, str):
        raw = raw.split(",")
    if not isinstance(raw, list):
        return []
    out = []
    for item in raw:
        uid = str(item).strip()
        if not uid:
            continue
        if not re.match(r"^B\d{4}$", uid):
            raise ValueError("uid 形如 B1234：%r" % uid)
        out.append(uid)
    seen = set()
    return [u for u in out if not (u in seen or seen.add(u))]


def split_by_route(triage_path, uids):
    if not os.path.exists(triage_path):
        return {}
    want = set(uids)
    routes = {"ocr": [], "text": []}
    for row in read_table("", triage_path, ","):
        uid = (row.get("uid") or "").strip()
        if uid not in want:
            continue
        route = (row.get("route") or "").strip()
        if route == "OCR":
            routes["ocr"].append(uid)
        elif route == "本地抽文本":
            routes["text"].append(uid)
    return {k: v for k, v in routes.items() if v}


@contextmanager
def ledger_lock(env):
    """批次账读改写的互斥锁：与写任务共用 .writer.lock。确认与改处置在
    HTTP 线程里直接改批次账，两个标签页并发时会互相抹行，必须串行。"""
    with lib_common_module().writer_lock(env.root):
        yield


# ---- 冷宫台账（retired.tsv）-----------------------------------------
# 台账列序：老列含义不变，新列一律追加在末尾。
RETIRED_COLUMNS = (
    "retired_at",
    "uid",
    "title",
    "old_path",
    "cold_path",
    "sources",
    "source_sha256",
    "format",
    "bytes",
    "md_chapters",
    "md_bytes",
    "reason",
    "shared_with",
    "series_docs",
    "note",
)
RETIRED_EXTRA_COLUMNS = ("state", "last_checked")
COLD_STATES = ("in_cold", "missing", "unregistered")
COLD_BACKFILL_REASON = "补登"
COLD_BACKFILL_NOTE = "补登：刷新时发现实物无台账"
COLD_FAIL_NOTE_PREFIX = "failed"
COLD_UID_RE = re.compile(r"^(B\d{4,})[\s_\-·．.]*(.*)$")


def retired_row_failed(row):
    """note 以 failed 开头的行是退库失败记录（书还在原处），不是移出账。

    只认 `failed` 前缀、不认「note 非空」：补登行的 note 写「补登：…」，
    不能因为附带说明就从视图和退库判定里消失。
    """
    return (row.get("note") or "").strip().startswith(COLD_FAIL_NOTE_PREFIX)


def read_retired_tsv(path):
    """读一份 retired.tsv，返回 (表头, 行, 原文)。缺文件返回 ([], [], None)。"""
    try:
        with open(path, encoding="utf-8", newline="") as fh:
            text = fh.read()
    except OSError:
        return [], [], None
    reader = csv.DictReader(text.splitlines(), delimiter="\t")
    header = [c for c in (reader.fieldnames or []) if c]
    if not header:
        return [], [], text
    rows = [{k: (v or "") for k, v in row.items() if k is not None} for row in reader]
    return header, rows, text


def render_retired_tsv(header, rows):
    """按统一列序渲染台账文本；值里的 tab/换行压成空格，保持一行一条。"""

    def cell(value):
        return str(value if value is not None else "").replace("\t", " ").replace("\r", " ").replace("\n", " ")

    lines = ["\t".join(cell(col) for col in header)]
    for row in rows:
        lines.append("\t".join(cell(row.get(col, "")) for col in header))
    return "\n".join(lines) + "\n"


def backup_retired_tsv(path, keep=3):
    """写回台账前留一份同目录备份，最多保留最新 keep 份；返回备份文件名。"""
    dst = "%s.bak-%s" % (path, time.strftime("%Y%m%d-%H%M%S"))
    shutil.copy2(path, dst)
    folder = os.path.dirname(path) or "."
    prefix = os.path.basename(path) + ".bak-"
    for name in sorted(n for n in os.listdir(folder) if n.startswith(prefix))[:-keep]:
        with suppress(OSError):
            os.remove(os.path.join(folder, name))
    return os.path.basename(dst)


def cold_name_meta(name, full):
    """从冷宫实物名／目录里的 book.json 推断 uid、书名、格式与体积；推断不到留空。"""
    uid, title = "", name
    match = COLD_UID_RE.match(name)
    if match:
        uid = match.group(1)
        title = match.group(2) or name
    fmt, size = "", 0
    if os.path.isfile(full):
        fmt = os.path.splitext(name)[1].lstrip(".").lower()
        with suppress(OSError):
            size = os.path.getsize(full)
    elif os.path.isdir(full):
        for cand in ("book.json.归档", "book.json"):
            doc = read_json(os.path.join(full, cand))
            if isinstance(doc, dict):
                uid = uid or str(doc.get("uid") or "")
                title = str(doc.get("title") or title)
                break
    return {"uid": uid, "title": title, "format": fmt, "bytes": size}


def upsert_csv(path, row, cols):
    """按 uid 合并一行；已有同 uid 行替换，其余保留。"""
    rows = []
    if os.path.isfile(path):
        with open(path, encoding="utf-8", newline="") as fh:
            reader = csv.DictReader(fh)
            cols = reader.fieldnames or cols
            rows = [r for r in reader if (r.get("uid") or "") != row["uid"]]
    rows.append({c: row.get(c, "") for c in cols})
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=cols)
        writer.writeheader()
        writer.writerows(rows)
    os.replace(tmp, path)


def merge_jsonl(path, rows, uid):
    """按 uid 合并 JSONL；同 uid 旧行丢弃，保留其它书。"""
    keep = []
    if os.path.isfile(path):
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                if not line.strip():
                    continue
                try:
                    obj = json.loads(line)
                except ValueError:
                    continue
                if (obj.get("uid") or "") != uid:
                    keep.append(obj)
    keep.extend(rows)
    write_text_atomic(path, "".join(json.dumps(x, ensure_ascii=False) + "\n" for x in keep))


def read_table(root, rel, delim="\t"):
    """读批次账：csv 走 csv 模块（书名里常有逗号），tsv 按制表符切。"""
    path = rel if os.path.isabs(rel) else os.path.join(root, rel)
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8", newline="") as fh:
        if delim == ",":
            reader = csv.DictReader(fh)
            return [{(k or "").strip(): (v or "").strip() for k, v in row.items()} for row in reader]
        head = [h.strip() for h in fh.readline().rstrip("\n").split(delim)]
        rows = []
        for line in fh:
            cells = line.rstrip("\n").split(delim)
            if len(cells) != len(head):
                continue
            rows.append(dict(zip(head, [c.strip() for c in cells], strict=False)))
        return rows


def main(argv=None):
    envmod = _envfile_module()
    if envmod is not None:
        envmod.load()  # 仓库根 .env 里的 BOOKS_ROOT；shell 里 export 的仍然优先
    ap = argparse.ArgumentParser(description="统一操作台服务（127.0.0.1:8770）")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=8770, help="0 表示随机端口（测试用）")
    ap.add_argument("--root", default=None, help="数据根，默认读 .env 里的 BOOKS_ROOT（测试指向临时库）")
    ap.add_argument("--scripts", default=None, help="脚本目录，测试指向 stub")
    args = ap.parse_args(argv)
    if envmod is not None:
        try:
            root = str(envmod.resolve_books_root(args.root))
        except SystemExit as exc:
            ap.error(str(exc))
    else:
        raw = args.root or os.environ.get("BOOKS_ROOT")
        if not raw:
            ap.error("未配置工作区根：请在仓库根 .env 中设置 BOOKS_ROOT，或传 --root <目录>")
        root = os.path.abspath(os.path.expanduser(raw))
    _bind_batches(root)
    if args.root:
        # 显式传入 --root 时同步覆盖当前进程的 BOOKS_ROOT，免得子脚本读回仓库 .env
        os.environ["BOOKS_ROOT"] = root

    env = Env(root, args.scripts)
    app = App(env)
    Handler.app = app
    httpd = ThreadingHTTPServer((args.host, args.port), Handler)
    httpd.daemon_threads = True
    port = httpd.server_address[1]
    print("统一操作台：http://%s:%d  root=%s" % (args.host, port, env.root), flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\n停止", flush=True)
    finally:
        with app.runner.cv:
            app.runner.stopping = True
            app.runner.cv.notify_all()
        httpd.server_close()


if __name__ == "__main__":
    main()
