"""MOBI / AZW3 转 EPUB 统一入口：轻量纯 Python 解包优先，Calibre（ebook-convert）兜底。"""

from __future__ import annotations

import importlib
import importlib.util
import os
import shutil
import subprocess
import sys
from pathlib import Path

_MOBI_EXTS = frozenset({".mobi", ".azw", ".azw3", ".kf8", ".prc"})


def find_calibre() -> str | None:
    """探测系统安装的 Calibre ``ebook-convert`` 可执行文件。"""
    env_bin = os.environ.get("CALIBRE_EBOOK_CONVERT", "").strip()
    if env_bin:
        cand = Path(env_bin).expanduser()
        if cand.is_file():
            return str(cand)
        found = shutil.which(env_bin)
        if found:
            return found

    in_path = shutil.which("ebook-convert")
    if in_path:
        return in_path

    candidates = (
        (
            Path("C:/Program Files/Calibre2/ebook-convert.exe"),
            Path("C:/Program Files (x86)/Calibre2/ebook-convert.exe"),
        )
        if sys.platform == "win32"
        else (
            Path("/usr/bin/ebook-convert"),
            Path("/usr/local/bin/ebook-convert"),
            Path("/opt/calibre/ebook-convert"),
        )
    )
    for cand in candidates:
        if cand.is_file():
            return str(cand)
    return None


def has_python_mobi() -> bool:
    """检查当前环境是否安装轻量纯 Python ``mobi`` 解包库。"""
    return importlib.util.find_spec("mobi") is not None


def _extract_with_python_mobi(src: Path, dst_epub: Path) -> tuple[bool, str]:
    try:
        mobi_mod = importlib.import_module("mobi")
    except ImportError:
        return False, "未安装 python mobi 库"

    temp_dir: Path | None = None
    try:
        extracted = mobi_mod.extract(str(src))
        if not isinstance(extracted, tuple) or len(extracted) < 2:
            return False, "mobi.extract 返回格式异常"
        temp_dir = Path(str(extracted[0]))
        entry_path = Path(str(extracted[1]))
        epub_candidate: Path | None = None
        if entry_path.is_file() and entry_path.suffix.lower() == ".epub":
            epub_candidate = entry_path
        elif temp_dir.is_dir():
            found = sorted(temp_dir.rglob("*.epub"))
            if found:
                epub_candidate = found[0]
        if epub_candidate is None or not epub_candidate.is_file():
            return False, "MOBI 内未包含可直接提取的 KF8/EPUB 载荷（需 Calibre 转换）"
        dst_epub.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(epub_candidate, dst_epub)
        return True, f"python-mobi: extracted {epub_candidate.name}"
    except Exception as exc:
        return False, f"python-mobi 解包失败：{exc}"
    finally:
        if temp_dir is not None and temp_dir.is_dir():
            shutil.rmtree(temp_dir, ignore_errors=True)


def convert_to_epub(
    src: str | os.PathLike[str],
    dst_epub: str | os.PathLike[str],
    *,
    prefer_calibre: bool = False,
    timeout: int = 300,
) -> tuple[bool, str, str]:
    """将源电子书转为 EPUB，返回 ``(ok, method, detail)``。

    ``method`` 取值：``copy`` / ``python-mobi`` / ``calibre`` / ``missing-calibre`` / ``missing-source``。
    """
    src_path = Path(src)
    dst_path = Path(dst_epub)
    if not src_path.is_file():
        return False, "missing-source", f"源文件不存在：{src_path}"

    ext = src_path.suffix.lower()
    if ext == ".epub":
        dst_path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src_path, dst_path)
        return True, "copy", ""

    mobi_note = ""
    if not prefer_calibre and ext in _MOBI_EXTS and has_python_mobi():
        ok, detail = _extract_with_python_mobi(src_path, dst_path)
        if ok and dst_path.is_file():
            return True, "python-mobi", detail
        mobi_note = detail

    calibre_bin = find_calibre()
    if calibre_bin is None:
        msg = "未检测到 Calibre（ebook-convert）；EPUB/PDF/Office 无需安装，仅此 MOBI/AZW3 需安装 Calibre 转换"
        if mobi_note:
            msg = f"{mobi_note}；{msg}"
        return False, "missing-calibre", msg

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    try:
        proc = subprocess.run(
            [calibre_bin, str(src_path), str(dst_path)],
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return False, "calibre", f"ebook-convert 超时（{timeout} 秒）"
    except OSError as exc:
        return False, "calibre", f"调用 ebook-convert 失败：{exc}"

    out = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    if proc.returncode != 0 or not dst_path.is_file():
        detail = out or f"calibre rc={proc.returncode}"
        if mobi_note:
            detail = f"{mobi_note}\n{detail}"
        return False, "calibre", detail
    return True, "calibre", out
