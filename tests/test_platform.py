"""跨平台底座（platform.lock / proc / paths）与 build_views 软链降级测试。"""

from __future__ import annotations

import importlib
import os
import sqlite3
import subprocess
import sys
import time
from pathlib import Path
from types import SimpleNamespace

import pytest

from bookcorpus import app_links
from bookcorpus.platform import lock as platform_lock
from bookcorpus.platform import paths as platform_paths
from bookcorpus.platform import proc as platform_proc

REPO = Path(__file__).resolve().parents[1]


def _wait_until(pred, timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if pred():
            return True
        time.sleep(0.03)
    return pred()


def test_file_lock_creates_parent_and_blocks_other_process(tmp_path):
    lock_path = tmp_path / "nested" / "sub" / "test.lock"
    with platform_lock.file_lock(lock_path):
        assert lock_path.exists()
        if sys.platform != "win32":
            assert platform_lock.is_locked(lock_path) is True
        with lock_path.open("a+", encoding="utf-8") as fh:
            # Linux 上同一进程内不同 fd 对同文件加 flock 仍会冲突，可直接验证非阻塞竞争。
            if sys.platform != "win32":
                with pytest.raises(BlockingIOError):
                    platform_lock.acquire_fd(fh.fileno(), nonblocking=True)

    ready_flag = tmp_path / "ready"
    release_flag = tmp_path / "release"
    holder_code = (
        "import sys, time\n"
        "from pathlib import Path\n"
        "from bookcorpus.platform import lock\n"
        "p, ready, rel = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])\n"
        "with lock.file_lock(p):\n"
        "    ready.write_text('1', encoding='utf-8')\n"
        "    while not rel.exists():\n"
        "        time.sleep(0.02)\n"
    )
    env = dict(os.environ)
    env["PYTHONPATH"] = str(REPO / "src")
    proc = subprocess.Popen(
        [sys.executable, "-c", holder_code, str(lock_path), str(ready_flag), str(release_flag)],
        env=env,
    )
    try:
        assert _wait_until(ready_flag.exists)
        assert platform_lock.is_locked(lock_path) is True
        with lock_path.open("a+", encoding="utf-8") as fh, pytest.raises(BlockingIOError):
            platform_lock.acquire_fd(fh.fileno(), nonblocking=True)
        release_flag.write_text("1", encoding="utf-8")
        assert proc.wait(timeout=5) == 0
        assert platform_lock.is_locked(lock_path) is False
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)


def test_shared_locks_allow_concurrency_and_block_exclusive(tmp_path):
    lock_path = tmp_path / "shared.lock"
    ready_flag = tmp_path / "shared_ready"
    release_flag = tmp_path / "shared_release"
    holder_code = (
        "import sys, time\n"
        "from pathlib import Path\n"
        "from bookcorpus.platform import lock\n"
        "p, ready, rel = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])\n"
        "with lock.file_lock(p, shared=True):\n"
        "    ready.write_text('1', encoding='utf-8')\n"
        "    while not rel.exists():\n"
        "        time.sleep(0.02)\n"
    )
    env = dict(os.environ)
    env["PYTHONPATH"] = str(REPO / "src")
    proc = subprocess.Popen(
        [sys.executable, "-c", holder_code, str(lock_path), str(ready_flag), str(release_flag)],
        env=env,
    )
    try:
        assert _wait_until(ready_flag.exists)
        with (
            lock_path.open("a+", encoding="utf-8") as fh,
            platform_lock.lock_fileobj(fh, shared=True, nonblocking=True),
        ):
            pass
        assert platform_lock.is_locked(lock_path) is True
        release_flag.write_text("1", encoding="utf-8")
        assert proc.wait(timeout=5) == 0
        assert platform_lock.is_locked(lock_path) is False
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)


def test_proc_pid_alive_and_cmdline():
    assert platform_proc.pid_alive(os.getpid()) is True
    assert platform_proc.pid_alive(None) is False
    assert platform_proc.pid_alive(0) is False
    assert platform_proc.pid_alive(-1) is False
    assert platform_proc.pid_alive(99999999) is False

    if sys.platform != "win32":
        cmd = platform_proc.cmdline_of(os.getpid())
        assert cmd


def test_proc_terminate_tree_kills_grandchild(tmp_path):
    child_pid_file = tmp_path / "grandchild.pid"
    spawner_code = (
        "import subprocess, sys, time\n"
        "from pathlib import Path\n"
        "gc = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'])\n"
        "Path(sys.argv[1]).write_text(str(gc.pid), encoding='utf-8')\n"
        "time.sleep(60)\n"
    )
    proc = subprocess.Popen(
        [sys.executable, "-c", spawner_code, str(child_pid_file)],
        **platform_proc.detached_popen_kwargs(),
    )
    try:
        assert _wait_until(child_pid_file.exists)
        grandchild_pid = int(child_pid_file.read_text(encoding="utf-8").strip())
        assert platform_proc.pid_alive(proc.pid) is True
        assert platform_proc.pid_alive(grandchild_pid) is True

        platform_proc.terminate_tree(proc.pid, grace_sec=2.0)
        proc.wait(timeout=5)
        assert _wait_until(lambda: not platform_proc.pid_alive(proc.pid))
        assert _wait_until(lambda: not platform_proc.pid_alive(grandchild_pid))
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)


def test_paths_resolution_and_env_overrides(monkeypatch, tmp_path):
    monkeypatch.delenv("BOOK_CORPUS_APP_DIR", raising=False)
    default_demo = platform_paths.app_script("apps/demo/server.py")
    assert default_demo == REPO / "apps" / "demo" / "server.py"
    assert default_demo.is_file()

    custom_apps = tmp_path / "packaged_apps"
    monkeypatch.setenv("BOOK_CORPUS_APP_DIR", str(custom_apps))
    assert platform_paths.app_script("apps/demo/server.py") == custom_apps.resolve() / "demo" / "server.py"
    cmd, _env = app_links.command_for("search", tmp_path / "ws")
    assert Path(cmd[1]) == custom_apps.resolve() / "demo" / "server.py"

    if sys.platform != "win32":
        cache_dir = tmp_path / "xdg_cache"
        cfg_dir = tmp_path / "xdg_cfg"
        monkeypatch.setenv("XDG_CACHE_HOME", str(cache_dir))
        monkeypatch.setenv("XDG_CONFIG_HOME", str(cfg_dir))
        assert platform_paths.user_cache_dir() == cache_dir / "book-corpus"
        assert platform_paths.user_config_dir() == cfg_dir / "book-corpus"


def test_build_views_symlink_fallback_on_win32_permission_error(monkeypatch, tmp_path):
    scripts_dir = str(REPO / "src" / "bookcorpus" / "scripts")
    if scripts_dir not in sys.path:
        sys.path.insert(0, scripts_dir)
    build_views = importlib.import_module("build_views")

    ws = tmp_path / "ws"
    (ws / "books" / "B0001").mkdir(parents=True)
    (ws / "build" / "views").mkdir(parents=True)
    lib_db = ws / "build" / "library.db"
    con = sqlite3.connect(lib_db)
    con.execute("CREATE TABLE book (uid TEXT PRIMARY KEY, title TEXT)")
    con.execute("CREATE TABLE book_award (award TEXT, uid TEXT, year TEXT, result TEXT)")
    con.execute("INSERT INTO book (uid, title) VALUES ('B0001', '测试样书')")
    con.execute("INSERT INTO book_award (award, uid, year, result) VALUES ('茅盾文学奖', 'B0001', '2020', '获奖')")
    con.commit()
    con.close()

    monkeypatch.setattr(
        build_views,
        "PATHS",
        SimpleNamespace(
            views=str(ws / "build" / "views"),
            library_db=str(lib_db),
            book=lambda uid: str(ws / "books" / uid),
        ),
    )
    monkeypatch.setattr(build_views.sys, "platform", "win32")

    def deny_symlink(*_args, **_kwargs):
        raise OSError(1314, "A required privilege is not held by the client")

    monkeypatch.setattr(build_views.os, "symlink", deny_symlink)
    monkeypatch.setitem(sys.modules, "_winapi", SimpleNamespace())

    assert build_views._make_dir_link(str(ws / "books" / "B0001"), str(tmp_path / "link")) is False
    build_views.build_awards()

    award_readme = ws / "build" / "views" / "奖项" / "茅盾文学奖" / "README.md"
    root_readme = ws / "build" / "views" / "奖项" / "README.md"
    assert award_readme.is_file()
    assert root_readme.is_file()
    assert "测试样书" in award_readme.read_text(encoding="utf-8")
