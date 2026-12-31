"""Stage 1 桌面操作台后端测试：auto_pdf_probe、_chain_pdf_probe、GET /api/staged、GET /api/pipeline/recent。"""

import importlib.util
import json
import pathlib
import sqlite3
import sys
import threading
import urllib.request

HERE = pathlib.Path(__file__).resolve().parents[1]
SERVER = HERE / "apps" / "ops" / "server.py"


def _server():
    key = "ops_server_for_pipeline_api_test"
    if key not in sys.modules:
        spec = importlib.util.spec_from_file_location(key, SERVER)
        mod = importlib.util.module_from_spec(spec)
        sys.modules[key] = mod
        spec.loader.exec_module(mod)
    return sys.modules[key]


def _make_app(tmp_path, scripts=None, with_libdb=False):
    server = _server()
    root = tmp_path / "ws"
    root.mkdir(parents=True, exist_ok=True)
    (root / "books.toml").write_text("schema = 2\n", encoding="utf-8")
    env = server.Env(str(root), scripts=str(scripts) if scripts else None)
    env.prepare()
    if with_libdb:
        _init_libdb(env.libdb)
    app = server.App.__new__(server.App)
    app.env = env
    app.store = server.Store(env.ops_db)
    app.runner = server.Runner(env, app.store, app=app)
    app.status_cache = (0.0, None)
    app.status_lock = threading.Lock()
    app.status_gen = 0
    app._swr_running = False
    app._cold_event = None
    app._audit_lock = threading.Lock()
    app._audit_running = False
    app._audit_pending = False
    app._audit_done = threading.Event()
    app._audit_done.set()
    app.pdf_probe_down_until = 0.0
    app.pdf_page_cache = {}
    app.pdf_page_lock = threading.Lock()
    return server, app


def _init_libdb(path, books=(), landed=()):
    pathlib.Path(path).parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path)
    try:
        conn.execute(
            "CREATE TABLE IF NOT EXISTS book ("
            "uid TEXT PRIMARY KEY, title TEXT, author TEXT, subject1 TEXT, subject2 TEXT, "
            "format TEXT, path TEXT, series TEXT, volume TEXT)"
        )
        conn.execute(
            "CREATE TABLE IF NOT EXISTS source (uid TEXT, file TEXT, format TEXT, bytes INTEGER, primary_src INTEGER)"
        )
        conn.execute("CREATE TABLE IF NOT EXISTS derived (uid TEXT, kind TEXT, status TEXT)")
        conn.execute(
            "CREATE VIEW IF NOT EXISTS v_pending_md AS "
            "SELECT b.uid, b.title, b.subject1, b.subject2, b.format FROM book b "
            "WHERE NOT EXISTS (SELECT 1 FROM derived d WHERE d.uid = b.uid AND d.kind='md' AND d.status='done')"
        )
        for uid, title, fmt in books:
            conn.execute(
                "INSERT OR REPLACE INTO book (uid, title, subject1, subject2, format, path) VALUES (?,?,?,?,?,?)",
                (uid, title, "文学", "", fmt, uid),
            )
            conn.execute(
                "INSERT INTO source (uid, file, format, bytes, primary_src) VALUES (?,?,?,?,1)",
                (uid, f"books/{uid}/source/{uid}.{fmt}", fmt, 1024),
            )
        for uid in landed:
            conn.execute("INSERT INTO derived (uid, kind, status) VALUES (?, 'md', 'done')", (uid,))
        conn.commit()
    finally:
        conn.close()


def _http_get_json(server, app, path):
    class _H(server.Handler):
        pass

    _H.app = app
    httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), _H)
    port = httpd.server_address[1]
    t = threading.Thread(target=httpd.serve_forever, daemon=True)
    t.start()
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}{path}", timeout=5) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    finally:
        httpd.shutdown()
        httpd.server_close()


def _write_applied(env, job_id, rows):
    jdir = pathlib.Path(env.job_dir(job_id))
    jdir.mkdir(parents=True, exist_ok=True)
    (jdir / "applied.json").write_text(
        json.dumps({"version": 1, "conflicts": 0, "applied": rows, "failed": []}, ensure_ascii=False),
        encoding="utf-8",
    )
    return jdir


def test_settings_auto_pdf_probe_default_and_roundtrip(tmp_path):
    server, app = _make_app(tmp_path)
    assert app.get_settings() == {"auto_embed": True, "auto_split": True, "auto_pdf_probe": True}

    saved = app.save_settings({"auto_pdf_probe": False})
    assert saved["ok"] is True
    assert saved["auto_pdf_probe"] is False
    assert saved["auto_embed"] is True
    assert saved["auto_split"] is True
    assert app.get_settings() == {"auto_embed": True, "auto_split": True, "auto_pdf_probe": False}

    saved2 = app.save_settings({"auto_split": False})
    assert saved2["auto_pdf_probe"] is False
    assert saved2["auto_split"] is False
    assert saved2["auto_embed"] is True

    saved3 = app.save_settings({"auto_pdf_probe": True})
    assert saved3["auto_pdf_probe"] is True

    status, body = _http_get_json(server, app, "/api/settings")
    assert status == 200
    assert body["auto_pdf_probe"] is True


def test_chain_pdf_probe_triggers_idempotent_and_respects_flags(tmp_path):
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    (scripts / "ops_pdf_triage.py").write_text("# supports --no-model\n", encoding="utf-8")
    server, app = _make_app(tmp_path, scripts=scripts)
    env = app.env

    # 1) PDF add + replace + duplicate + non-PDF + delete -> single readonly pdf.triage job
    apply_id = app.runner.submit("import.apply", "导入混合", [])
    jdir = _write_applied(
        env,
        apply_id,
        [
            {"uid": "B0001", "file": "一.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0002", "file": "二.PDF", "format": "PDF", "action": "replace"},
            {"uid": "B0001", "file": "一-重复.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0003", "file": "三.epub", "format": "epub", "action": "add"},
            {"uid": "B0004", "file": "四.pdf", "format": "pdf", "action": "delete"},
            {"uid": "BAD", "file": "坏.pdf", "format": "pdf", "action": "add"},
        ],
    )
    assert app.runner._chain_pdf_probe(apply_id) is True

    seed = json.loads((jdir / "pdf-probe-seed.json").read_text(encoding="utf-8"))
    probe_id = seed["pdf_probe_job"]
    assert seed["uids"] == ["B0001", "B0002"]

    probe_job = app.store.get(probe_id)
    assert probe_job["kind"] == "pdf.triage"
    assert probe_job["title"] == "PDF 本地预检 2 本"
    assert server.KINDS[probe_job["kind"]]["readonly"] is True

    cmds = json.loads((pathlib.Path(env.job_dir(probe_id)) / "commands.json").read_text(encoding="utf-8"))
    assert len(cmds) == 2
    for cmd, uid in zip(cmds, ("B0001", "B0002"), strict=True):
        argv = cmd["argv"]
        assert cmd["script"] == "ops_pdf_triage.py"
        assert argv[argv.index("--uid") + 1] == uid
        assert argv[argv.index("--out") + 1].endswith(f"{probe_id}/{uid}")
        assert "--no-model" in argv
        assert "--root" in argv

    # 2) Idempotent on second call
    assert app.runner._chain_pdf_probe(apply_id) is False
    assert len([j for j in app.store.list(limit=20) if j["kind"] == "pdf.triage"]) == 1

    # 3) Respects auto_pdf_probe=False
    app.save_settings({"auto_pdf_probe": False})
    apply2 = app.runner.submit("import.apply", "关闭预检", [])
    jdir2 = _write_applied(env, apply2, [{"uid": "B0005", "file": "五.pdf", "format": "pdf", "action": "add"}])
    assert app.runner._chain_pdf_probe(apply2) is False
    assert not (jdir2 / "pdf-probe-seed.json").exists()

    # 4) Skips non-PDFs
    app.save_settings({"auto_pdf_probe": True})
    apply3 = app.runner.submit("import.apply", "纯电子书", [])
    jdir3 = _write_applied(env, apply3, [{"uid": "B0006", "file": "六.epub", "format": "epub", "action": "add"}])
    assert app.runner._chain_pdf_probe(apply3) is False
    assert not (jdir3 / "pdf-probe-seed.json").exists()

    # 5) Skips gracefully when script lacks --no-model
    (scripts / "ops_pdf_triage.py").write_text("# stub without flag\n", encoding="utf-8")
    apply4 = app.runner.submit("import.apply", "旧脚本", [])
    jdir4 = _write_applied(env, apply4, [{"uid": "B0007", "file": "七.pdf", "format": "pdf", "action": "add"}])
    assert app.runner._chain_pdf_probe(apply4) is False
    assert not (jdir4 / "pdf-probe-seed.json").exists()


def test_finalize_chains_pdf_probe_and_still_schedules_audit(tmp_path):
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    (scripts / "ops_pdf_triage.py").write_text("# --no-model\n", encoding="utf-8")
    _server, app = _make_app(tmp_path, scripts=scripts)
    audit_calls = []
    app.schedule_audit_refresh = lambda: audit_calls.append(1)

    apply_id = app.runner.submit("import.apply", "导入PDF", [])
    jdir = _write_applied(app.env, apply_id, [{"uid": "B0010", "file": "图.pdf", "format": "pdf", "action": "add"}])
    (jdir / "log.txt").write_text('"conflicts": 0\n未匹配 0 条\n', encoding="utf-8")
    app.runner._finalize(apply_id, app.store.get(apply_id), [], [("ingest apply", 0)])

    assert app.store.get(apply_id)["state"] == "succeeded"
    assert (jdir / "pdf-probe-seed.json").is_file()
    assert len(audit_calls) == 1


def test_api_staged_missing_db_and_dirs(tmp_path):
    server, app = _make_app(tmp_path, with_libdb=False)
    status, body = _http_get_json(server, app, "/api/staged")
    assert status == 200
    assert body == {"ok": True, "split": [], "pdf": []}


def test_api_staged_filters_dedups_and_enriches(tmp_path):
    server, app = _make_app(tmp_path, with_libdb=True)
    _init_libdb(
        app.env.libdb,
        books=[
            ("B0001", "库中书名甲", "epub"),
            ("B0002", "已落地书", "epub"),
            ("B0003", "重拆失败书", "epub"),
            ("B0004", "PDF待确认", "pdf"),
            ("B0005", "PDF已落地", "pdf"),
            ("B0006", "PDF失败", "pdf"),
        ],
        landed=["B0002", "B0005"],
    )
    batches = pathlib.Path(app.env.batches)

    # Older split batch
    s_old = batches / "split-ops-20261201-100000-aa" / "logs"
    s_old.mkdir(parents=True)
    (s_old / "B0001.json").write_text(
        json.dumps({"uid": "B0001", "status": "split-failed", "error": "旧失败"}), encoding="utf-8"
    )
    (s_old / "B0002.json").write_text(
        json.dumps({"uid": "B0002", "status": "staged-review", "reason": "应该被过滤"}), encoding="utf-8"
    )
    (s_old / "B0003.json").write_text(
        json.dumps({"uid": "B0003", "status": "staged-review", "detail": "旧暂存"}), encoding="utf-8"
    )

    # Newer resplit batch overrides B0001 and B0003
    s_new = batches / "resplit-ops-20261202-100000-bb" / "logs"
    s_new.mkdir(parents=True)
    (s_new / "B0001.json").write_text(
        json.dumps(
            {"uid": "B0001", "status": "staged-review", "summary": "目录需复核", "at": "2026-12-02T10:05:00+08:00"}
        ),
        encoding="utf-8",
    )
    (s_new / "B0003.json").write_text(
        json.dumps({"uid": "B0003", "status": "convert-failed", "error": "转换超时"}), encoding="utf-8"
    )
    (s_new / "B0009.json").write_text(
        json.dumps({"uid": "B0009", "status": "landed", "title": "不应出现"}), encoding="utf-8"
    )

    # PDF batches
    p_old = batches / "pdf-ocr-ops-2026-12-01" / "logs"
    p_old.mkdir(parents=True)
    (p_old / "B0004.json").write_text(
        json.dumps({"uid": "B0004", "status": "api-fatal", "error": "旧额度失败"}), encoding="utf-8"
    )
    (p_old / "B0005.json").write_text(
        json.dumps({"uid": "B0005", "status": "staged-review", "error": "已落地应排除"}), encoding="utf-8"
    )

    p_new = batches / "pdf-ocr-ops-2026-12-02" / "logs"
    p_new.mkdir(parents=True)
    (p_new / "B0004.json").write_text(
        json.dumps({"uid": "B0004", "status": "staged-review", "reason": "缺页待确认"}), encoding="utf-8"
    )
    (p_new / "B0006.json").write_text(
        json.dumps({"uid": "B0006", "status": "chunk-failed", "detail": "第3段失败"}), encoding="utf-8"
    )
    (p_new / "B0007.json").write_text(
        json.dumps({"uid": "B0007", "status": "deferred", "reason": "额度不足暂缓"}), encoding="utf-8"
    )

    status, body = _http_get_json(server, app, "/api/staged")
    assert status == 200
    assert body["ok"] is True

    split_by_uid = {it["uid"]: it for it in body["split"]}
    assert set(split_by_uid) == {"B0001", "B0003"}
    assert split_by_uid["B0001"] == {
        "uid": "B0001",
        "title": "库中书名甲",
        "batch": "resplit-ops-20261202-100000-bb",
        "status": "staged-review",
        "reason": "目录需复核",
        "updated_at": "2026-12-02T10:05:00+08:00",
        "kind": "split",
    }
    assert split_by_uid["B0003"]["batch"] == "resplit-ops-20261202-100000-bb"
    assert split_by_uid["B0003"]["status"] == "convert-failed"
    assert split_by_uid["B0003"]["reason"] == "转换超时"
    assert split_by_uid["B0003"]["updated_at"] != ""

    pdf_by_uid = {it["uid"]: it for it in body["pdf"]}
    assert set(pdf_by_uid) == {"B0004", "B0006"}
    assert pdf_by_uid["B0004"]["batch"] == "pdf-ocr-ops-2026-12-02"
    assert pdf_by_uid["B0004"]["status"] == "staged-review"
    assert pdf_by_uid["B0004"]["reason"] == "缺页待确认"
    assert pdf_by_uid["B0004"]["title"] == "PDF待确认"
    assert pdf_by_uid["B0004"]["kind"] == "pdf"
    assert pdf_by_uid["B0006"]["status"] == "chunk-failed"
    assert pdf_by_uid["B0006"]["reason"] == "第3段失败"


def test_api_pipeline_recent_skips_pdf_index_when_no_pdf(tmp_path, monkeypatch):
    server, app = _make_app(tmp_path, with_libdb=True)
    _init_libdb(app.env.libdb, books=[("B0001", "纯电子书", "epub")], landed=["B0001"])
    imp = app.runner.submit("import.apply", "导入", [])
    _write_applied(app.env, imp, [{"uid": "B0001", "file": "纯电子书.epub", "format": "epub", "action": "add"}])
    app.store.update(imp, state="succeeded", ended="2026-12-30T10:00:00+08:00")

    def boom():
        raise AssertionError("pdf_books_index should not be called when there are no PDFs")

    monkeypatch.setattr(app, "pdf_books_index", boom)
    status, body = _http_get_json(server, app, "/api/pipeline/recent")
    assert status == 200
    assert body["ok"] is True
    assert len(body["items"]) == 1
    assert body["items"][0]["stage"] == "ready"
    assert body["items"][0]["readable"] is True


def test_api_pipeline_recent_all_stages_and_replace_readable(tmp_path, monkeypatch):
    server, app = _make_app(tmp_path, with_libdb=True)
    _init_libdb(
        app.env.libdb,
        books=[
            ("B0001", "导入中书", "epub"),
            ("B0002", "拆章中书", "epub"),
            ("B0003", "待复核拆章", "epub"),
            ("B0004", "拆章失败书", "epub"),
            ("B0005", "已可读书", "epub"),
            ("B0006", "换源重拆中", "epub"),
            ("B0007", "待分诊PDF", "pdf"),
            ("B0008", "图册存档", "pdf"),
            ("B0009", "日文存档", "pdf"),
            ("B0010", "PDF暂存待确认", "pdf"),
            ("B0011", "手工格式书", "djvu"),
        ],
        landed=["B0005", "B0006"],
    )

    # Batch staged / failed entries
    s_logs = pathlib.Path(app.env.batches) / "split-ops-20261230-100000-aa" / "logs"
    s_logs.mkdir(parents=True)
    (s_logs / "B0003.json").write_text(
        json.dumps({"uid": "B0003", "status": "staged-review", "reason": "待人工看"}), encoding="utf-8"
    )
    p_logs = pathlib.Path(app.env.batches) / "pdf-ocr-ops-2026-12-30" / "logs"
    p_logs.mkdir(parents=True)
    (p_logs / "B0010.json").write_text(
        json.dumps({"uid": "B0010", "status": "staged-review", "reason": "待确认"}), encoding="utf-8"
    )

    # Completed import with mixed items
    imp_done = app.runner.submit("import.apply", "批次A", [])
    _write_applied(
        app.env,
        imp_done,
        [
            {"uid": "B0002", "file": "B0002.epub", "format": "epub", "action": "add"},
            {"uid": "B0003", "file": "B0003.epub", "format": "epub", "action": "add"},
            {"uid": "B0004", "file": "B0004.epub", "format": "epub", "action": "add"},
            {"uid": "B0005", "file": "B0005.epub", "format": "epub", "action": "add"},
            {"uid": "B0006", "file": "B0006.epub", "format": "epub", "action": "replace"},
            {"uid": "B0007", "file": "B0007.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0008", "file": "B0008.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0009", "file": "B0009.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0010", "file": "B0010.pdf", "format": "pdf", "action": "add"},
            {"uid": "B0011", "file": "B0011.djvu", "format": "djvu", "action": "add"},
        ],
    )
    app.store.update(imp_done, state="succeeded", ended="2026-12-30T10:00:00+08:00")

    # Actively importing job
    imp_run = app.runner.submit("import.apply", "批次B", [])
    _write_applied(app.env, imp_run, [{"uid": "B0001", "file": "B0001.epub", "format": "epub", "action": "add"}])
    app.store.update(imp_run, state="running", started="2026-12-30T10:05:00+08:00")

    # Active split jobs for B0002 (add) and B0006 (replace)
    split_run = app.runner.submit(
        "split.run",
        "拆章 2 本",
        [{"name": "split", "script": "split_md_batch.py", "argv": ["py", "s", "--uids", "B0002,B0006"]}],
    )
    app.store.update(split_run, state="running", started="2026-12-30T10:06:00+08:00")

    # Failed split job for B0004
    split_fail = app.runner.submit(
        "split.run",
        "拆章失败",
        [{"name": "split", "script": "split_md_batch.py", "argv": ["py", "s", "--uids", "B0004"]}],
    )
    app.store.update(split_fail, state="failed", ended="2026-12-30T10:07:00+08:00")

    # Fake pdf_books_index for PDF dispositions
    monkeypatch.setattr(
        app,
        "pdf_books_index",
        lambda: {
            "B0007": {"uid": "B0007", "disposition": "untriaged", "progress": "todo"},
            "B0008": {"uid": "B0008", "disposition": "gallery", "progress": "todo"},
            "B0009": {"uid": "B0009", "disposition": "ja", "progress": "todo"},
            "B0010": {"uid": "B0010", "disposition": "convert", "progress": "staged"},
        },
    )

    status, body = _http_get_json(server, app, "/api/pipeline/recent?limit=30")
    assert status == 200
    assert body["ok"] is True
    by_uid = {it["uid"]: it for it in body["items"]}
    assert set(by_uid) == {f"B{i:04d}" for i in range(1, 12)}

    assert by_uid["B0001"]["stage"] == "importing"
    assert by_uid["B0001"]["readable"] is False

    assert by_uid["B0002"]["stage"] == "converting"
    assert by_uid["B0002"]["job_id"] == split_run
    assert by_uid["B0002"]["readable"] is False

    assert by_uid["B0003"]["stage"] == "needs_decision"
    assert by_uid["B0003"]["decision_kind"] == "split_staged"
    assert by_uid["B0003"]["batch"] == "split-ops-20261230-100000-aa"
    assert by_uid["B0003"]["readable"] is False

    assert by_uid["B0004"]["stage"] == "failed"
    assert by_uid["B0004"]["decision_kind"] == "failed"
    assert by_uid["B0004"]["job_id"] == split_fail
    assert by_uid["B0004"]["readable"] is False

    assert by_uid["B0005"]["stage"] == "ready"
    assert by_uid["B0005"]["readable"] is True

    # replace while reconverting must NOT be marked readable even though derived.status == 'done'
    assert by_uid["B0006"]["stage"] == "converting"
    assert by_uid["B0006"]["action"] == "replace"
    assert by_uid["B0006"]["readable"] is False

    assert by_uid["B0007"]["stage"] == "needs_decision"
    assert by_uid["B0007"]["decision_kind"] == "pdf_triage"
    assert by_uid["B0007"]["readable"] is False

    assert by_uid["B0008"]["stage"] == "archived"
    assert by_uid["B0008"]["readable"] is False
    assert "图册" in by_uid["B0008"]["status_text"]

    assert by_uid["B0009"]["stage"] == "archived"
    assert "非中英文" in by_uid["B0009"]["status_text"]

    assert by_uid["B0010"]["stage"] == "needs_decision"
    assert by_uid["B0010"]["decision_kind"] == "pdf_staged"
    assert by_uid["B0010"]["batch"] == "pdf-ocr-ops-2026-12-30"

    assert by_uid["B0011"]["stage"] == "needs_decision"
    assert by_uid["B0011"]["decision_kind"] == "manual_format"

    # When sync.fts is running, landed add book transitions to syncing while staying readable
    sync_job = app.runner.submit("sync.fts", "FTS 增量同步", [])
    app.store.update(sync_job, state="running", started="2026-12-30T10:08:00+08:00")
    status2, body2 = _http_get_json(server, app, "/api/pipeline/recent")
    assert status2 == 200
    by_uid2 = {it["uid"]: it for it in body2["items"]}
    assert by_uid2["B0005"]["stage"] == "syncing"
    assert by_uid2["B0005"]["readable"] is True
    assert by_uid2["B0005"]["job_id"] == sync_job
    # Non-landed item stays in its own stage, not masked by global sync
    assert by_uid2["B0003"]["stage"] == "needs_decision"

    # Verify limit parameter
    status3, body3 = _http_get_json(server, app, "/api/pipeline/recent?limit=3")
    assert status3 == 200
    assert len(body3["items"]) == 3
