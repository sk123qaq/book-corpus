"""单进程桌面后台网关（bookcorpus.desktop_gateway）单元测试。"""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from bookcorpus import desktop_gateway


def _req(url: str, *, method: str = "GET", payload: dict[str, Any] | None = None, token: str = "") -> tuple[int, Any]:
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8") if payload is not None else None
    headers = {"Accept": "application/json"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["X-BC-Token"] = token
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        return exc.code, json.loads(body) if body.startswith("{") else {"raw": body}


def test_gateway_no_workspace_init_and_auth(tmp_path: Path) -> None:
    gw = desktop_gateway.DesktopGateway(root=None, token="secret-tok")
    info = gw.start()
    try:
        assert info["event"] == "ready"
        assert info["has_workspace"] is False
        base = info["control_url"]

        code, health = _req(f"{base}/_desktop/health")
        assert code == 200
        assert health["ok"] is True
        assert health["started"] == []

        code, unauth = _req(f"{base}/_desktop/doctor")
        assert code == 401
        assert unauth["ok"] is False

        code, doctor = _req(f"{base}/_desktop/doctor", token="secret-tok")
        assert code == 200
        assert "workspace" in doctor
        assert "preflight" in doctor
        assert "tools" in doctor

        ws = tmp_path / "my-lib"
        code, init_res = _req(
            f"{base}/_desktop/init",
            method="POST",
            payload={"root": str(ws), "with_sample": True},
            token="secret-tok",
        )
        assert code == 200
        assert init_res["ok"] is True
        assert (ws / "books.toml").is_file()
    finally:
        gw.stop()


def test_gateway_overview_daily_and_lazy_apps(tmp_path: Path) -> None:
    ws = tmp_path / "ws"
    gw0 = desktop_gateway.DesktopGateway(root=None)
    gw0.start()
    try:
        code, init_res = _req(
            f"{gw0.control_url}/_desktop/init",
            method="POST",
            payload={"root": str(ws), "with_sample": True},
        )
        assert code == 200
        assert init_res["ok"] is True
    finally:
        gw0.stop()

    daily_dir = ws / "日课"
    daily_dir.mkdir(exist_ok=True)
    (daily_dir / "2026-12-24.json").write_text(
        json.dumps(
            {
                "date": "2026-12-24",
                "title": "未庄的精神胜利法",
                "book_uid": "B0001",
                "book_title": "阿Q正传",
                "chapter": "01_第一回.md",
                "summary": "测试日课摘要。",
                "excerpt": "阿Q在形式上打败了。",
            },
            ensure_ascii=False,
        ),
        encoding="utf-8",
    )

    gw = desktop_gateway.DesktopGateway(root=ws, token="tok")
    info = gw.start()
    try:
        base = info["control_url"]
        assert info["has_workspace"] is True
        assert info["started"] == []

        code, ov = _req(f"{base}/_desktop/overview", token="tok")
        assert code == 200
        assert ov["ok"] is True
        assert ov["readable"] >= 1
        assert ov["chapters"] >= 1
        assert len(ov["recent_books"]) >= 1

        code, daily = _req(f"{base}/_desktop/daily", token="tok")
        assert code == 200
        assert daily["ok"] is True
        assert "issues" in daily

        code, started = _req(f"{base}/_desktop/ensure/reading", method="POST", payload={}, token="tok")
        assert code == 200
        assert started["ok"] is True
        assert started["state"] == "started"
        with urllib.request.urlopen(started["url"] + "/", timeout=5) as resp:
            assert resp.status == 200

        code, again = _req(f"{base}/_desktop/ensure/reading", method="POST", payload={}, token="tok")
        assert code == 200
        assert again["state"] == "already"

        code, ops_started = _req(f"{base}/_desktop/ensure/ops", method="POST", payload={}, token="tok")
        assert code == 200
        assert ops_started["ok"] is True
        with urllib.request.urlopen(ops_started["url"] + "/", timeout=5) as resp:
            assert resp.status == 200

        code, search_started = _req(f"{base}/_desktop/ensure/search", method="POST", payload={}, token="tok")
        assert code == 200
        assert search_started["ok"] is True
        with urllib.request.urlopen(search_started["url"] + "/api/health", timeout=5) as resp:
            assert resp.status == 200

        code, drop_res = _req(
            f"{base}/_desktop/drop-inbox",
            method="POST",
            payload={"files": [str(ws / "books.toml")]},
            token="tok",
        )
        assert code == 200
        assert drop_res["ok"] is True
    finally:
        gw.stop()
