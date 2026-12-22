"""跨平台进程托管、存活探测与进程树终止。"""

from __future__ import annotations

import contextlib
import os
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

if sys.platform == "win32":
    import ctypes
    from ctypes import wintypes

    _PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
    _STILL_ACTIVE = 259
    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    _kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    _kernel32.OpenProcess.restype = wintypes.HANDLE
    _kernel32.GetExitCodeProcess.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.DWORD)]
    _kernel32.GetExitCodeProcess.restype = wintypes.BOOL
    _kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
    _kernel32.CloseHandle.restype = wintypes.BOOL


def detached_popen_kwargs() -> dict[str, Any]:
    """返回子进程独立会话/进程组所需的 ``Popen`` 关键字参数。"""
    if sys.platform == "win32":
        flags = getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x00000200) | getattr(
            subprocess, "CREATE_NO_WINDOW", 0x08000000
        )
        return {"creationflags": flags}
    return {"start_new_session": True}


def pass_fds_kwargs(fds: tuple[int, ...]) -> dict[str, Any]:
    """返回跨平台继承文件描述符的参数（Windows 不支持 ``pass_fds``）。"""
    if sys.platform != "win32" and fds:
        return {"pass_fds": fds}
    return {}


def pid_alive(pid: int | None) -> bool:
    """判断进程是否存活（POSIX 下排除僵尸进程 Z/X/x）。"""
    if not pid:
        return False
    try:
        pid_int = int(pid)
    except (TypeError, ValueError):
        return False
    if pid_int <= 0:
        return False

    if sys.platform == "win32":
        handle = _kernel32.OpenProcess(_PROCESS_QUERY_LIMITED_INFORMATION, False, pid_int)
        if not handle:
            return False
        try:
            code = wintypes.DWORD()
            if not _kernel32.GetExitCodeProcess(handle, ctypes.byref(code)):
                return False
            return int(code.value) == _STILL_ACTIVE
        finally:
            _kernel32.CloseHandle(handle)

    try:
        os.kill(pid_int, 0)
    except OSError:
        return False
    stat_path = Path(f"/proc/{pid_int}/stat")
    if stat_path.is_file():
        try:
            stat = stat_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            return False
        tail = stat[stat.rfind(")") + 1 :].split()
        if tail and tail[0] in ("Z", "X", "x"):
            return False
    return True


def cmdline_of(pid: int) -> list[str]:
    """读取进程命令行参数列表；不支持或无权限时返回空列表。"""
    if sys.platform == "win32":
        return []
    try:
        raw = Path(f"/proc/{int(pid)}/cmdline").read_bytes()
    except (OSError, ValueError):
        return []
    return [part.decode("utf-8", "replace") for part in raw.split(b"\0") if part]


def listening_tcp_ports() -> set[int] | None:
    """读取内核处于 LISTEN 状态的 TCP 端口集合；不支持时返回 ``None``。"""
    if sys.platform == "win32":
        return None
    ports: set[int] = set()
    found = False
    for name in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with Path(name).open(encoding="ascii", errors="replace") as fh:
                next(fh, None)
                for line in fh:
                    parts = line.split()
                    if len(parts) < 4 or parts[3] != "0A":
                        continue
                    _, _, port_hex = parts[1].rpartition(":")
                    if not port_hex:
                        continue
                    try:
                        ports.add(int(port_hex, 16))
                    except ValueError:
                        continue
            found = True
        except OSError:
            continue
    return ports if found else None


def terminate_tree(pid: int, *, grace_sec: float = 3.0, force_only: bool = False) -> None:
    """终止进程及其整个进程组/子进程树。"""
    if not pid:
        return
    try:
        pid_int = int(pid)
    except (TypeError, ValueError):
        return
    if pid_int <= 0:
        return

    if sys.platform == "win32":
        creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0x08000000)
        with contextlib.suppress(OSError, subprocess.TimeoutExpired):
            subprocess.run(
                ["taskkill", "/PID", str(pid_int), "/T", "/F"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=max(1.0, grace_sec),
                creationflags=creationflags,
                check=False,
            )
        return

    if force_only:
        try:
            force_pgid = os.getpgid(pid_int)
        except OSError:
            with contextlib.suppress(OSError):
                os.kill(pid_int, signal.SIGKILL)
            return
        with contextlib.suppress(OSError):
            os.killpg(force_pgid, signal.SIGKILL)
        return

    pgid: int | None = None
    try:
        pgid = os.getpgid(pid_int)
        os.killpg(pgid, signal.SIGTERM)
    except OSError:
        try:
            os.kill(pid_int, signal.SIGTERM)
        except OSError:
            return
        with contextlib.suppress(OSError):
            pgid = os.getpgid(pid_int)

    deadline = time.monotonic() + max(0.0, grace_sec)
    while time.monotonic() < deadline:
        if not pid_alive(pid_int):
            break
        time.sleep(0.05)

    if pgid is not None:
        try:
            os.killpg(pgid, 0)
        except OSError:
            return
        with contextlib.suppress(OSError):
            os.killpg(pgid, signal.SIGKILL)
        return

    if pid_alive(pid_int):
        with contextlib.suppress(OSError):
            os.kill(pid_int, signal.SIGKILL)
