"""桌面端单进程后端网关（``book-corpus serve``）。

在单个 Python 进程内统一提供 ``/_desktop/*`` 控制面 JSON API，并按需以守护线程托管
``home`` / ``search`` / ``reading`` / ``daily`` / ``ops`` 五个本地 HTTP 服务：

- 零多进程开销与零孤儿进程（退出时统一 ``shutdown`` + ``server_close``）；
- 零修改既有 5 个应用的前端根相对路径（``/api/*``、``/assets/*``、SSE 流原样保留）；
- 支持未选工作区时直接启动（供首启向导调用 ``/_desktop/init`` 与 ``/_desktop/doctor``）；
- 启动就绪后向 stdout 输出单行 JSON（``event=ready``），供桌面外壳事件驱动接管。
"""

from __future__ import annotations

import argparse
import contextlib
import importlib.util
import json
import os
import re
import signal
import socket
import sys
import threading
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from types import ModuleType
from typing import Any
from urllib.parse import parse_qs, urlsplit

from . import __version__, desktop_api, envfile
from .platform import paths as platform_paths
from .reading.library import Library

ALLOWED_HOST = re.compile(r"(?:127\.0\.0\.1|localhost)(?::\d{1,5})?", re.I)

APP_ORDER = ("home", "search", "reading", "daily", "ops")
APP_SCRIPTS: dict[str, str] = {
    "home": "home/server.py",
    "search": "demo/server.py",
    "reading": "reading/server.py",
    "daily": "daily/server.py",
    "ops": "ops/server.py",
}
APP_ENV_VARS: dict[str, str] = {
    "home": "BOOK_CORPUS_HOME_URL",
    "search": "BOOK_CORPUS_SEARCH_URL",
    "reading": "BOOK_CORPUS_READING_URL",
    "daily": "BOOK_CORPUS_DAILY_URL",
    "ops": "BOOK_CORPUS_OPS_URL",
}


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def _load_app_module(key: str, script_path: Path) -> ModuleType:
    """用隔离模块名加载各应用的 ``server.py``，避免同名 ``server`` 冲突。"""
    app_dir = str(script_path.parent)
    src_dir = str(Path(__file__).resolve().parents[1])
    for entry in (src_dir, app_dir):
        if entry and entry not in sys.path:
            sys.path.insert(0, entry)
    mod_name = f"_bc_gateway_{key}_server"
    existing = sys.modules.get(mod_name)
    if existing is not None:
        return existing
    spec = importlib.util.spec_from_file_location(mod_name, str(script_path))
    if spec is None or spec.loader is None:
        raise RuntimeError(f"无法加载服务脚本：{script_path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[mod_name] = module
    spec.loader.exec_module(module)
    return module


def _load_daily_feed(root: Path) -> dict[str, Any]:
    daily_dir = platform_paths.apps_dir() / "daily"
    if str(daily_dir) not in sys.path:
        sys.path.insert(0, str(daily_dir))
    import feed as daily_feed

    return daily_feed.load_feed(root)


_HOME_LIB_LOCK = threading.Lock()
_HOME_LIB_CACHE: dict[str, Library] = {}


def _shared_home_library(root: Path) -> Library:
    key = str(root.resolve())
    with _HOME_LIB_LOCK:
        lib = _HOME_LIB_CACHE.get(key)
        if lib is None:
            lib = Library(key)
            _HOME_LIB_CACHE[key] = lib
        return lib


def _load_home_overview(root: Path) -> dict[str, Any]:
    home_dir = platform_paths.apps_dir() / "home"
    if str(home_dir) not in sys.path:
        sys.path.insert(0, str(home_dir))
    import overview as home_overview

    library = _shared_home_library(root)
    raw_feed = _load_daily_feed(root)
    info = home_overview.build_overview(library, root, feed=raw_feed)
    books = library.books()
    recent: list[dict[str, Any]] = []
    for item in books[:8]:
        recent.append(
            {
                "uid": str(item.get("uid") or ""),
                "title": str(item.get("title") or item.get("uid") or ""),
                "author": str(item.get("author") or ""),
                "chapters": int(item.get("chapters") or 0),
                "chars": int(item.get("chars") or 0),
                "category": str(item.get("category") or item.get("primary") or ""),
            }
        )
    latest_issue = info.get("issue") if isinstance(info.get("issue"), dict) else None
    today_iso = str(info.get("today_iso") or "")
    daily_is_today = bool(latest_issue and today_iso and str(latest_issue.get("date") or "") == today_iso)
    return {
        "ok": True,
        "root": str(root),
        "workspace_name": root.name,
        "today": str(info.get("today") or ""),
        "today_iso": today_iso,
        "weekday": str(info.get("weekday") or ""),
        "readable": int(info.get("readable_books") or 0),
        "chapters": int(info.get("chapters") or 0),
        "chars": int(info.get("chars") or 0),
        "issue_count": int(info.get("issue_count") or 0),
        "latest_issue": latest_issue,
        "daily_is_today": daily_is_today,
        "daily_errors": list(info.get("feed_errors") or []),
        "recent_books": recent,
    }


def _build_app_server(key: str, root: Path, port: int, urls: dict[str, str]) -> tuple[ThreadingHTTPServer, Any]:
    script_path = platform_paths.apps_dir() / APP_SCRIPTS[key]
    if not script_path.is_file():
        raise FileNotFoundError(f"找不到应用入口：{script_path}")
    mod = _load_app_module(key, script_path)

    if key == "home":
        library = Library(str(root))
        template = mod.TEMPLATE_PATH.read_text(encoding="utf-8")
        targets = {k: urls[k] for k in ("search", "reading", "daily", "ops")}
        mod.Handler.library = library
        mod.Handler.root = root
        mod.Handler.targets = targets
        mod.Handler.urls = targets
        mod.Handler.template = template
        mod.Handler.quiet = True
        mod.Handler.allow_start = False
        mod.Handler.start_timeout = 0.5
        httpd = ThreadingHTTPServer(("127.0.0.1", port), mod.Handler)
        httpd.daemon_threads = True
        return httpd, None

    if key == "daily":
        mod.Handler.root = root
        mod.Handler.reading_url = urls["reading"]
        httpd = ThreadingHTTPServer(("127.0.0.1", port), mod.Handler)
        httpd.daemon_threads = True
        return httpd, None

    if key == "reading":
        from .reading.service import ReadingService

        annotate = os.environ.get("READING_ANNOTATE", "1") != "0"
        service = ReadingService(str(root), annotate=annotate)
        mod.Handler.service = service
        mod.Handler.quiet = True
        mod.Handler.allow_start = False
        mod.Handler.start_timeout = 0.5
        mod.Handler.targets = {"search": urls["search"], "home": urls["home"]}
        httpd = ThreadingHTTPServer(("127.0.0.1", port), mod.Handler)
        httpd.daemon_threads = True
        return httpd, service

    if key == "search":
        paths = mod.demo_context.configure_runtime(str(root))
        mod.Handler.root = str(paths.root)
        mod.Handler.allow_start = False
        mod.Handler.start_timeout = 0.5
        mod.Handler.quiet = True
        mod.Handler.targets = {"reading": urls["reading"], "home": urls["home"]}
        with contextlib.suppress(Exception):
            mod.session.recover_interrupted()
        httpd = ThreadingHTTPServer(("127.0.0.1", port), mod.Handler)
        httpd.daemon_threads = True
        return httpd, None

    if key == "ops":
        mod._bind_batches(str(root))
        env = mod.Env(str(root), search_url=urls["search"])
        app = mod.App(env)
        mod.Handler.app = app
        httpd = ThreadingHTTPServer(("127.0.0.1", port), mod.Handler)
        httpd.daemon_threads = True
        return httpd, app

    raise ValueError(f"未知应用：{key}")


class DesktopGateway:
    """在单一进程内托管桌面控制面与 5 个本地服务线程。"""

    def __init__(
        self,
        root: str | Path | None = None,
        *,
        host: str = "127.0.0.1",
        port: int = 0,
        token: str = "",
        eager: bool = False,
        quiet: bool = True,
    ) -> None:
        self.host = host
        self.port = int(port)
        self.token = str(token or "")
        self.eager = bool(eager)
        self.quiet = bool(quiet)
        self.root: Path | None = Path(root).expanduser().resolve() if root else None

        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._control_httpd: ThreadingHTTPServer | None = None
        self._apps: dict[str, tuple[ThreadingHTTPServer, threading.Thread, Any]] = {}
        self._ports: dict[str, int] = {key: _free_port() for key in APP_ORDER}
        self._urls: dict[str, str] = {key: f"http://127.0.0.1:{p}" for key, p in self._ports.items()}

        self._saved_env: dict[str, str | None] = {}
        tracked_keys = ("BOOKS_ROOT", *APP_ENV_VARS.values())
        for k in tracked_keys:
            self._saved_env[k] = os.environ.get(k)

        if self.root:
            os.environ["BOOKS_ROOT"] = str(self.root)
        for key, env_name in APP_ENV_VARS.items():
            os.environ[env_name] = self._urls[key]

    @property
    def control_url(self) -> str:
        if self._control_httpd is None:
            return ""
        return f"http://{self.host}:{self._control_httpd.server_address[1]}"

    @property
    def urls(self) -> dict[str, str]:
        return dict(self._urls)

    def started_keys(self) -> list[str]:
        with self._lock:
            return [k for k in APP_ORDER if k in self._apps]

    def ensure_app(self, key: str) -> dict[str, Any]:
        if key not in APP_SCRIPTS:
            raise ValueError(f"未知应用：{key}")
        if self.root is None or not (self.root / "books.toml").is_file():
            raise ValueError("尚未激活有效工作区（缺少 books.toml）")
        with self._lock:
            if key in self._apps:
                return {"ok": True, "key": key, "url": self._urls[key], "state": "already"}
            httpd, obj = _build_app_server(key, self.root, self._ports[key], self._urls)
            thread = threading.Thread(
                target=httpd.serve_forever,
                name=f"bc-app-{key}",
                daemon=True,
            )
            thread.start()
            self._apps[key] = (httpd, thread, obj)
            return {"ok": True, "key": key, "url": self._urls[key], "state": "started"}

    def _apply_secret_env(self, updates: dict[str, Any]) -> list[str]:
        allowed_prefixes = ("BOOKS_MODEL_", "READING_MODEL_", "OPENCODE_", "ANTHROPIC_", "OPENAI_")
        allowed_exact = frozenset({"BOOKS_BASE_URL", "BOOKS_MODEL", "BOOKS_API_KEY_ENV"})
        applied: list[str] = []
        for k, v in updates.items():
            name = str(k or "").strip()
            if not name or (name not in allowed_exact and not name.startswith(allowed_prefixes)):
                continue
            val = "" if v is None else str(v)
            if val:
                os.environ[name] = val
            else:
                os.environ.pop(name, None)
            applied.append(name)
        return applied

    def _make_handler(self) -> type[BaseHTTPRequestHandler]:
        gateway = self

        class ControlHandler(BaseHTTPRequestHandler):
            server_version = "BookCorpusGateway/0.2"
            protocol_version = "HTTP/1.1"

            def log_message(self, fmt: str, *args: Any) -> None:
                if not gateway.quiet:
                    super().log_message(fmt, *args)

            def _send_json(self, status: int, payload: dict[str, Any]) -> None:
                data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.end_headers()
                with contextlib.suppress(BrokenPipeError, ConnectionResetError):
                    self.wfile.write(data)

            def _host_ok(self) -> bool:
                return bool(ALLOWED_HOST.fullmatch((self.headers.get("Host") or "").strip()))

            def _auth_ok(self, route: str) -> bool:
                if not gateway.token or route == "/_desktop/health":
                    return True
                return (self.headers.get("X-BC-Token") or "") == gateway.token

            def _read_json_body(self) -> dict[str, Any]:
                raw_len = int(self.headers.get("Content-Length") or "0")
                if raw_len <= 0:
                    return {}
                if raw_len > 2 * 1024 * 1024:
                    raise ValueError("请求体过大")
                body = self.rfile.read(raw_len).decode("utf-8")
                parsed = json.loads(body or "{}")
                if not isinstance(parsed, dict):
                    raise ValueError("请求体必须是 JSON 对象")
                return parsed

            def do_GET(self) -> None:
                if not self._host_ok():
                    self._send_json(403, {"ok": False, "error": "仅允许本机 Host"})
                    return
                parsed = urlsplit(self.path)
                route = parsed.path
                if not self._auth_ok(route):
                    self._send_json(401, {"ok": False, "error": "缺少或无效的控制令牌"})
                    return
                query = parse_qs(parsed.query)
                try:
                    if route == "/_desktop/health":
                        self._send_json(
                            200,
                            {
                                "ok": True,
                                "pid": os.getpid(),
                                "version": __version__,
                                "root": str(gateway.root) if gateway.root else "",
                                "has_workspace": bool(gateway.root and (gateway.root / "books.toml").is_file()),
                                "urls": gateway.urls,
                                "started": gateway.started_keys(),
                            },
                        )
                        return
                    if route == "/_desktop/doctor":
                        req_root = (query.get("root") or [""])[0].strip()
                        target = req_root or (str(gateway.root) if gateway.root else "")
                        self._send_json(200, desktop_api.desktop_doctor(target or None))
                        return
                    if gateway.root is None or not (gateway.root / "books.toml").is_file():
                        self._send_json(400, {"ok": False, "error": "尚未激活有效工作区"})
                        return
                    if route == "/_desktop/overview":
                        payload = _load_home_overview(gateway.root)
                        payload["urls"] = gateway.urls
                        payload["started"] = gateway.started_keys()
                        self._send_json(200, payload)
                        return
                    if route == "/_desktop/daily":
                        feed = _load_daily_feed(gateway.root)
                        feed["ok"] = True
                        feed["reading_url"] = gateway.urls["reading"]
                        self._send_json(200, feed)
                        return
                    if route == "/_desktop/model":
                        self._send_json(200, desktop_api.get_model_settings(gateway.root))
                        return
                    self._send_json(404, {"ok": False, "error": f"未知接口：{route}"})
                except Exception as exc:
                    traceback.print_exc(file=sys.stderr)
                    self._send_json(500, {"ok": False, "error": str(exc)})

            def do_POST(self) -> None:
                if not self._host_ok():
                    self._send_json(403, {"ok": False, "error": "仅允许本机 Host"})
                    return
                route = urlsplit(self.path).path
                if not self._auth_ok(route):
                    self._send_json(401, {"ok": False, "error": "缺少或无效的控制令牌"})
                    return
                try:
                    body = self._read_json_body()
                    if route == "/_desktop/init":
                        target = str(body.get("root") or "").strip()
                        if not target:
                            raise ValueError("缺少 root 目录")
                        res = desktop_api.init_workspace(
                            target,
                            with_sample=bool(body.get("with_sample", True)),
                            force=bool(body.get("force", False)),
                        )
                        self._send_json(200, res)
                        return
                    if route == "/_desktop/model/probe":
                        self._send_json(200, desktop_api.probe_model(body))
                        return
                    if route == "/_desktop/env":
                        applied = gateway._apply_secret_env(body.get("env") or body)
                        self._send_json(200, {"ok": True, "applied": applied})
                        return
                    if route == "/_desktop/shutdown":
                        self._send_json(200, {"ok": True})
                        threading.Thread(target=gateway.stop, name="bc-shutdown", daemon=True).start()
                        return
                    if route.startswith("/_desktop/ensure"):
                        suffix = route[len("/_desktop/ensure") :].strip("/")
                        key = suffix or str(body.get("key") or "").strip()
                        self._send_json(200, gateway.ensure_app(key))
                        return
                    if gateway.root is None or not (gateway.root / "books.toml").is_file():
                        self._send_json(400, {"ok": False, "error": "尚未激活有效工作区"})
                        return
                    if route == "/_desktop/model":
                        self._send_json(200, desktop_api.save_model_settings(gateway.root, body))
                        return
                    if route == "/_desktop/drop-inbox":
                        files = body.get("files") or []
                        if not isinstance(files, list) or not files:
                            raise ValueError("files 必须是非空数组")
                        self._send_json(200, desktop_api.drop_to_inbox(gateway.root, [str(f) for f in files]))
                        return
                    self._send_json(404, {"ok": False, "error": f"未知接口：{route}"})
                except (ValueError, OSError) as exc:
                    self._send_json(400, {"ok": False, "error": str(exc)})
                except Exception as exc:
                    traceback.print_exc(file=sys.stderr)
                    self._send_json(500, {"ok": False, "error": str(exc)})

        return ControlHandler

    def start(self) -> dict[str, Any]:
        handler = self._make_handler()
        self._control_httpd = ThreadingHTTPServer((self.host, self.port), handler)
        self._control_httpd.daemon_threads = True
        ctrl_thread = threading.Thread(target=self._control_httpd.serve_forever, name="bc-control", daemon=True)
        ctrl_thread.start()

        if self.eager and self.root and (self.root / "books.toml").is_file():
            for key in APP_ORDER:
                self.ensure_app(key)

        return {
            "event": "ready",
            "ok": True,
            "pid": os.getpid(),
            "version": __version__,
            "control_url": self.control_url,
            "root": str(self.root) if self.root else "",
            "has_workspace": bool(self.root and (self.root / "books.toml").is_file()),
            "urls": self.urls,
            "started": self.started_keys(),
        }

    def wait(self) -> None:
        self._stop_event.wait()

    def stop(self) -> None:
        if self._stop_event.is_set():
            return
        self._stop_event.set()
        with self._lock:
            items = list(self._apps.items())
            self._apps.clear()
        for key, (httpd, _thread, obj) in items:
            if key == "ops" and obj is not None and hasattr(obj, "runner"):
                obj.runner.stopping = True
            with contextlib.suppress(Exception):
                httpd.shutdown()
            with contextlib.suppress(Exception):
                httpd.server_close()
        if self._control_httpd is not None:
            httpd = self._control_httpd
            self._control_httpd = None
            with contextlib.suppress(Exception):
                httpd.shutdown()
            with contextlib.suppress(Exception):
                httpd.server_close()
        for k, prev in self._saved_env.items():
            if prev is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = prev
        self._saved_env.clear()


def main(argv: list[str] | None = None) -> int:
    envfile.load()
    parser = argparse.ArgumentParser(prog="book-corpus serve", description="单进程桌面后台网关")
    parser.add_argument("--root", default="", help="工作区目录（可选；留空时仅起控制面供向导建库）")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=0, help="控制面端口，默认随机空闲端口")
    parser.add_argument("--eager", action="store_true", help="启动时立即拉起全部 5 个应用线程")
    parser.add_argument("--verbose", action="store_true", help="打印控制面 HTTP 访问日志")
    args = parser.parse_args(argv)

    token = os.environ.get("BOOK_CORPUS_CONTROL_TOKEN", "").strip()
    root = args.root.strip() or os.environ.get("BOOKS_ROOT", "").strip() or None
    gateway = DesktopGateway(
        root=root,
        host=args.host,
        port=args.port,
        token=token,
        eager=args.eager,
        quiet=not args.verbose,
    )

    def _handle_sig(_signum: int, _frame: Any) -> None:
        threading.Thread(target=gateway.stop, name="bc-sig-stop", daemon=True).start()

    signal.signal(signal.SIGTERM, _handle_sig)
    signal.signal(signal.SIGINT, _handle_sig)

    info = gateway.start()
    print(json.dumps(info, ensure_ascii=False), flush=True)
    gateway.wait()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
