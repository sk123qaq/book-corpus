"""跨平台文件锁抽象（Linux 使用 fcntl.flock，Windows 使用 Win32 LockFileEx）。"""

from __future__ import annotations

import contextlib
import errno
import os
import sys
from collections.abc import Iterator
from pathlib import Path
from typing import Any

if sys.platform == "win32":
    import ctypes
    import msvcrt
    from ctypes import wintypes

    _LOCKFILE_FAIL_IMMEDIATELY = 0x00000001
    _LOCKFILE_EXCLUSIVE_LOCK = 0x00000002
    _ERROR_LOCK_VIOLATION = 33
    _LOCK_LEN_LOW = 0xFFFFFFFF
    _LOCK_LEN_HIGH = 0x7FFFFFFF

    class _OverlappedOffset(ctypes.Structure):
        _fields_ = [("Offset", wintypes.DWORD), ("OffsetHigh", wintypes.DWORD)]

    class _OverlappedUnion(ctypes.Union):
        _fields_ = [("DUMMYSTRUCTNAME", _OverlappedOffset), ("Pointer", ctypes.c_void_p)]

    class _Overlapped(ctypes.Structure):
        _anonymous_ = ("u",)
        _fields_ = [
            ("Internal", ctypes.c_void_p),
            ("InternalHigh", ctypes.c_void_p),
            ("u", _OverlappedUnion),
            ("hEvent", wintypes.HANDLE),
        ]

    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    _kernel32.LockFileEx.argtypes = [
        wintypes.HANDLE,
        wintypes.DWORD,
        wintypes.DWORD,
        wintypes.DWORD,
        wintypes.DWORD,
        ctypes.POINTER(_Overlapped),
    ]
    _kernel32.LockFileEx.restype = wintypes.BOOL
    _kernel32.UnlockFileEx.argtypes = [
        wintypes.HANDLE,
        wintypes.DWORD,
        wintypes.DWORD,
        wintypes.DWORD,
        ctypes.POINTER(_Overlapped),
    ]
    _kernel32.UnlockFileEx.restype = wintypes.BOOL

    def acquire_fd(fd: int, *, shared: bool = False, nonblocking: bool = False) -> None:
        """对已打开的文件描述符加锁；``nonblocking=True`` 冲突时统一抛 ``BlockingIOError``。"""
        handle = msvcrt.get_osfhandle(fd)
        flags = 0 if shared else _LOCKFILE_EXCLUSIVE_LOCK
        if nonblocking:
            flags |= _LOCKFILE_FAIL_IMMEDIATELY
        overlapped = _Overlapped()
        ok = _kernel32.LockFileEx(handle, flags, 0, _LOCK_LEN_LOW, _LOCK_LEN_HIGH, ctypes.byref(overlapped))
        if not ok:
            err = ctypes.get_last_error()
            if nonblocking and err == _ERROR_LOCK_VIOLATION:
                raise BlockingIOError(errno.EACCES, "file is locked")
            raise ctypes.WinError(err)

    def release_fd(fd: int) -> None:
        """释放文件描述符上的锁。"""
        handle = msvcrt.get_osfhandle(fd)
        overlapped = _Overlapped()
        ok = _kernel32.UnlockFileEx(handle, 0, _LOCK_LEN_LOW, _LOCK_LEN_HIGH, ctypes.byref(overlapped))
        if not ok:
            raise ctypes.WinError(ctypes.get_last_error())

else:
    import fcntl

    def acquire_fd(fd: int, *, shared: bool = False, nonblocking: bool = False) -> None:
        """对已打开的文件描述符加锁；``nonblocking=True`` 冲突时统一抛 ``BlockingIOError``。"""
        mode = fcntl.LOCK_SH if shared else fcntl.LOCK_EX
        if nonblocking:
            mode |= fcntl.LOCK_NB
        try:
            fcntl.flock(fd, mode)
        except BlockingIOError:
            raise
        except OSError as exc:
            if nonblocking and exc.errno in (errno.EACCES, errno.EAGAIN):
                raise BlockingIOError(exc.errno, exc.strerror) from exc
            raise

    def release_fd(fd: int) -> None:
        """释放文件描述符上的锁。"""
        fcntl.flock(fd, fcntl.LOCK_UN)


@contextlib.contextmanager
def lock_fileobj(fh: Any, *, shared: bool = False, nonblocking: bool = False) -> Iterator[None]:
    """对已打开的文件对象加锁并在退出时释放。"""
    fd = fh.fileno()
    acquire_fd(fd, shared=shared, nonblocking=nonblocking)
    try:
        yield
    finally:
        with contextlib.suppress(OSError):
            release_fd(fd)


@contextlib.contextmanager
def file_lock(path: str | os.PathLike[str], *, shared: bool = False, nonblocking: bool = False) -> Iterator[None]:
    """打开锁文件（自动建父目录）并在上下文内持有锁。"""
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("a+", encoding="utf-8") as fh, lock_fileobj(fh, shared=shared, nonblocking=nonblocking):
        yield


def is_locked(path: str | os.PathLike[str]) -> bool:
    """非阻塞探测锁文件当前是否被其他进程独占持有。"""
    target = Path(path)
    try:
        target.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(target, os.O_CREAT | os.O_RDWR, 0o644)
    except OSError:
        return False
    try:
        acquire_fd(fd, shared=False, nonblocking=True)
    except OSError:
        return True
    else:
        with contextlib.suppress(OSError):
            release_fd(fd)
        return False
    finally:
        with contextlib.suppress(OSError):
            os.close(fd)
