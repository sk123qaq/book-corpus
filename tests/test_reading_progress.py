"""阅读进度与阅读历史（Store / Service / HTTP）测试。"""

import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import UTC, datetime
from pathlib import Path

from bookcorpus.reading.service import ReadingService

REPO = Path(__file__).resolve().parents[1]


def _free_port():
    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    sock.close()
    return port


def _start_server(reading_root):
    port = _free_port()
    env = dict(os.environ)
    env["READING_ANNOTATE"] = "0"
    proc = subprocess.Popen(
        [
            sys.executable,
            str(REPO / "apps" / "reading" / "server.py"),
            "--root",
            str(reading_root),
            "--port",
            str(port),
            "--quiet",
        ],
        cwd=str(REPO),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    base = f"http://127.0.0.1:{port}"
    deadline = time.time() + 15
    while time.time() < deadline:
        if proc.poll() is not None:
            raise AssertionError(f"server exited: {proc.stderr.read().decode('utf-8', 'replace')}")
        try:
            with urllib.request.urlopen(base + "/api/shelf", timeout=1) as resp:
                if resp.status == 200:
                    break
        except (urllib.error.URLError, ConnectionError):
            time.sleep(0.05)
    else:
        proc.terminate()
        proc.wait(timeout=5)
        raise AssertionError("server did not start")
    return proc, base


def _request(base, path, method="GET", body=None):
    data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(base + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read().decode("utf-8"))


def test_cold_start_bootstrap_from_ops_log_is_side_effect_free(reading_root):
    service = ReadingService(str(reading_root))
    store = service.store
    store.append_op({"uid": "B0001", "n": 1, "action": "explain", "ts": "2026-01-01T10:00:00+08:00"})
    store.append_op({"uid": "B0001", "n": 2, "action": "diagram", "ts": "2026-01-02T11:00:00+08:00"})
    store.append_op({"uid": "B0002", "n": 1, "action": "ask", "ts": "2026-01-03T12:00:00+08:00"})
    store.append_op({"uid": "B0001", "n": 1, "action": "pin", "ts": "2026-01-04T13:00:00+08:00"})
    store.append_op({"uid": "bad uid", "n": 1, "action": "explain", "ts": "2026-01-05T10:00:00+08:00"})
    store.append_op({"uid": "B0001", "n": 0, "action": "explain", "ts": "2026-01-05T11:00:00+08:00"})

    progress_path = Path(store.reading_progress_path())
    assert not progress_path.exists()

    progress = store.reading_progress()
    assert not progress_path.exists()
    assert progress["B0001"] == {
        "uid": "B0001",
        "status": "reading",
        "last_chapter": 1,
        "last_block_id": "",
        "read_chapters": [1, 2],
        "started_at": "2026-01-01T10:00:00+08:00",
        "last_read_at": "2026-01-04T13:00:00+08:00",
        "finished_at": "",
    }
    assert progress["B0002"]["read_chapters"] == [1]

    # GET paths (shelf/history/book/chapter) must not create reading_progress.json
    shelf = service.shelf()
    assert shelf["stats"]["reading_books"] == 2
    assert shelf["stats"]["finished_books"] == 0
    assert shelf["stats"]["read_chapters_total"] == 3
    service.reading_history()
    service.book("B0001")
    service.chapter("B0001", 1)
    assert not progress_path.exists()

    # First mutation persists bootstrapped entries alongside the new update
    updated = store.touch_reading_progress("B0002", 1, block_id="P02")
    assert progress_path.exists()
    doc = json.loads(progress_path.read_text(encoding="utf-8"))
    assert doc["schema"] == 1
    assert doc["bootstrapped"] is True
    assert set(doc["books"].keys()) == {"B0001", "B0002"}
    assert doc["books"]["B0001"]["read_chapters"] == [1, 2]
    assert updated["last_block_id"] == "P02"


def test_touch_accumulates_and_preserves_finished_status(reading_root):
    store = ReadingService(str(reading_root)).store

    first = store.touch_reading_progress("B0001", 1, block_id="P01")
    assert first["status"] == "reading"
    assert first["last_chapter"] == 1
    assert first["last_block_id"] == "P01"
    assert first["read_chapters"] == [1]
    assert first["finished_at"] == ""
    started = first["started_at"]

    # Same chapter with empty block_id preserves previous block_id
    same = store.touch_reading_progress("B0001", 1, block_id="")
    assert same["last_block_id"] == "P01"

    # Switching chapter with empty block_id clears block_id and appends to read_chapters
    second = store.touch_reading_progress("B0001", 2, block_id="")
    assert second["last_chapter"] == 2
    assert second["last_block_id"] == ""
    assert second["read_chapters"] == [1, 2]
    assert second["started_at"] == started

    # Mark finished, then revisit chapter 1: status & finished_at must be preserved
    done = store.set_reading_status("B0001", "finished", total_chapters=2)
    assert done["status"] == "finished"
    assert done["finished_at"] != ""
    finished_at = done["finished_at"]

    revisit = store.touch_reading_progress("B0001", 1, block_id="P05")
    assert revisit["status"] == "finished"
    assert revisit["finished_at"] == finished_at
    assert revisit["last_chapter"] == 1
    assert revisit["last_block_id"] == "P05"
    assert revisit["read_chapters"] == [1, 2]


def test_set_reading_status_transitions(reading_root):
    store = ReadingService(str(reading_root)).store
    assert store.book_reading_progress("B0001") is None

    # unread -> reading
    r1 = store.set_reading_status("B0001", "reading", chapter_n=1)
    assert r1["status"] == "reading"
    assert r1["last_chapter"] == 1
    assert r1["read_chapters"] == [1]
    assert r1["finished_at"] == ""

    # reading -> finished (with explicit chapter_n)
    r2 = store.set_reading_status("B0001", "finished", chapter_n=2, total_chapters=2)
    assert r2["status"] == "finished"
    assert r2["last_chapter"] == 2
    assert r2["read_chapters"] == [1, 2]
    assert r2["finished_at"] != ""

    # finished -> reading clears finished_at
    r3 = store.set_reading_status("B0001", "reading")
    assert r3["status"] == "reading"
    assert r3["finished_at"] == ""
    assert r3["read_chapters"] == [1, 2]

    # reading -> unread deletes entry from disk
    r4 = store.set_reading_status("B0001", "unread")
    assert r4["status"] == "unread"
    assert r4["read_chapters"] == []
    assert store.book_reading_progress("B0001") is None
    doc = json.loads(Path(store.reading_progress_path()).read_text(encoding="utf-8"))
    assert "B0001" not in doc["books"]

    # unread -> finished fills last_chapter from total_chapters when chapter_n omitted
    r5 = store.set_reading_status("B0001", "finished", total_chapters=2)
    assert r5["status"] == "finished"
    assert r5["last_chapter"] == 2
    assert r5["read_chapters"] == [2]


def test_shelf_book_chapter_and_history_views(reading_root):
    from conftest import write_book

    # Create 6 extra books (total 8 readable books) to verify recent cap at 6
    for idx in range(4, 10):
        write_book(reading_root, f"B000{idx}", "人文社科", f"书{idx}", [f"正文 {idx}。"])

    service = ReadingService(str(reading_root))
    store = service.store
    # Empty state falls back to books[0] chapter 1
    empty_shelf = service.shelf()
    assert len(empty_shelf["recent"]) == 1
    assert empty_shelf["recent"][0]["action"] == "开始阅读"
    assert empty_shelf["recent"][0]["uid"] == "B0001"
    assert empty_shelf["recent"][0]["book_title"] == "甲书"
    assert empty_shelf["recent"][0]["read_chapters_count"] == 0
    assert empty_shelf["recent"][0]["last_block_id"] == ""
    assert empty_shelf["stats"]["reading_books"] == 0
    assert empty_shelf["stats"]["finished_books"] == 0
    assert empty_shelf["stats"]["read_chapters_total"] == 0

    # Write progress directly for controlled timestamps (7 reading + 1 finished + 1 ghost uid)
    current_ym = datetime.now(UTC).astimezone().strftime("%Y-%m")
    payload = {
        "schema": 1,
        "bootstrapped": True,
        "updated_at": f"{current_ym}-10T10:00:00+08:00",
        "books": {
            "B0001": {
                "uid": "B0001",
                "status": "reading",
                "last_chapter": 2,
                "last_block_id": "P01",
                "read_chapters": [2],
                "started_at": f"{current_ym}-01T08:00:00+08:00",
                "last_read_at": f"{current_ym}-02T08:00:00+08:00",
                "finished_at": "",
            },
            "B0002": {
                "uid": "B0002",
                "status": "finished",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-01T09:00:00+08:00",
                "last_read_at": f"{current_ym}-09T09:00:00+08:00",
                "finished_at": f"{current_ym}-10T09:00:00+08:00",
            },
            "B0004": {
                "uid": "B0004",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-03T08:00:00+08:00",
                "last_read_at": f"{current_ym}-03T08:00:00+08:00",
                "finished_at": "",
            },
            "B0005": {
                "uid": "B0005",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-04T08:00:00+08:00",
                "last_read_at": f"{current_ym}-04T08:00:00+08:00",
                "finished_at": "",
            },
            "B0006": {
                "uid": "B0006",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-05T08:00:00+08:00",
                "last_read_at": f"{current_ym}-05T08:00:00+08:00",
                "finished_at": "",
            },
            "B0007": {
                "uid": "B0007",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-06T08:00:00+08:00",
                "last_read_at": f"{current_ym}-06T08:00:00+08:00",
                "finished_at": "",
            },
            "B0008": {
                "uid": "B0008",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "P09",
                "read_chapters": [1],
                "started_at": f"{current_ym}-07T08:00:00+08:00",
                "last_read_at": f"{current_ym}-08T08:00:00+08:00",
                "finished_at": "",
            },
            "B0009": {
                "uid": "B0009",
                "status": "reading",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1],
                "started_at": f"{current_ym}-01T01:00:00+08:00",
                "last_read_at": f"{current_ym}-01T01:00:00+08:00",
                "finished_at": "",
            },
            "GHOST": {
                "uid": "GHOST",
                "status": "finished",
                "last_chapter": 1,
                "last_block_id": "",
                "read_chapters": [1, 2, 3],
                "started_at": f"{current_ym}-01T00:00:00+08:00",
                "last_read_at": f"{current_ym}-11T00:00:00+08:00",
                "finished_at": f"{current_ym}-11T00:00:00+08:00",
            },
        },
    }
    progress_path = Path(store.reading_progress_path())
    progress_path.parent.mkdir(parents=True, exist_ok=True)
    progress_path.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    service.library._books_checked = 0.0

    shelf = service.shelf()
    assert len(shelf["recent"]) == 6
    assert [item["uid"] for item in shelf["recent"]] == ["B0008", "B0007", "B0006", "B0005", "B0004", "B0001"]
    assert shelf["recent"][0]["action"] == "继续阅读"
    assert shelf["recent"][0]["last_block_id"] == "P09"
    assert shelf["recent"][0]["book_title"] == "书8"
    assert shelf["recent"][0]["read_chapters_count"] == 1
    # Ghost UID excluded from stats
    assert shelf["stats"]["reading_books"] == 7
    assert shelf["stats"]["finished_books"] == 1
    assert shelf["stats"]["read_chapters_total"] == 8

    # Catalog also carries progress fields
    cat = service.catalog()
    cat_by_uid = {b["uid"]: b for b in cat["books"]}
    assert cat_by_uid["B0001"]["reading_status"] == "reading"
    assert cat_by_uid["B0001"]["last_chapter"] == 2
    assert cat_by_uid["B0002"]["reading_status"] == "finished"

    # book() includes reading_progress and per-chapter is_read
    b1 = service.book("B0001")
    assert b1["book"]["reading_progress"]["status"] == "reading"
    assert b1["chapters"][0]["is_read"] is False
    assert b1["chapters"][1]["is_read"] is True

    # chapter() includes reading_progress
    c1 = service.chapter("B0001", 1)
    assert c1["reading_progress"]["last_chapter"] == 2
    assert c1["reading_progress"]["last_block_id"] == "P01"

    # reading_history() summary and descending sort (B0002 finished_at on day 10 is first)
    hist = service.reading_history()
    assert hist["summary"] == {
        "finished_books": 1,
        "reading_books": 7,
        "total_books": 8,
        "total_read_chapters": 8,
        "finished_this_month": 1,
    }
    assert hist["items"][0]["uid"] == "B0002"
    assert hist["items"][0]["status"] == "finished"
    assert hist["items"][1]["uid"] == "B0008"
    assert hist["items"][-1]["uid"] == "B0009"
    assert all(item["uid"] != "GHOST" for item in hist["items"])


def test_http_reading_progress_and_history_endpoints(reading_root):
    proc, base = _start_server(reading_root)
    try:
        # Initially empty history
        status, hist = _request(base, "/api/reading-history")
        assert status == 200
        assert hist == {
            "summary": {
                "finished_books": 0,
                "reading_books": 0,
                "total_books": 0,
                "total_read_chapters": 0,
                "finished_this_month": 0,
            },
            "items": [],
        }

        # Touch chapter 1 using `n` alias
        status, res = _request(
            base,
            "/api/reading-progress/B0001",
            method="POST",
            body={"action": "touch", "n": 1, "block_id": "P03"},
        )
        assert status == 200
        assert res["ok"] is True
        assert res["uid"] == "B0001"
        assert res["progress"]["last_chapter"] == 1
        assert res["progress"]["last_block_id"] == "P03"

        # Mark finished using `status` action
        status, res = _request(
            base,
            "/api/reading-progress/B0001",
            method="POST",
            body={"action": "status", "status": "finished", "chapter": 2},
        )
        assert status == 200
        assert res["progress"]["status"] == "finished"
        assert res["progress"]["read_chapters"] == [1, 2]

        # History now reflects finished book
        status, hist = _request(base, "/api/reading-history")
        assert status == 200
        assert hist["summary"]["finished_books"] == 1
        assert hist["summary"]["finished_this_month"] == 1
        assert hist["items"][0]["uid"] == "B0001"

        # Error cases: 400 invalid input, 404 unknown book/chapter
        for bad_body in (
            {"action": "bogus"},
            {"action": "touch", "chapter": 0},
            {"action": "touch"},
            {"action": "status", "status": "paused"},
        ):
            status, _ = _request(base, "/api/reading-progress/B0001", method="POST", body=bad_body)
            assert status == 400, bad_body

        status, _ = _request(base, "/api/reading-progress/NOPE", method="POST", body={"action": "touch", "chapter": 1})
        assert status == 404

        status, _ = _request(
            base, "/api/reading-progress/B0001", method="POST", body={"action": "touch", "chapter": 99}
        )
        assert status == 404

        # Wrong HTTP methods
        status, _ = _request(base, "/api/reading-progress/B0001", method="GET")
        assert status == 405
        status, _ = _request(base, "/api/reading-history", method="POST", body={})
        assert status == 405
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
