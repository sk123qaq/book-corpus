"""桌面外壳（Electron）调用的后端控制与引导接口。

提供工作区初始化、样书安装、模型配置读写（OpenAI / Anthropic）、连通性测试、
环境体检与拖拽文件入收件箱能力，支持直接导入调用或 ``python -m bookcorpus.desktop_api``。
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import uuid
from collections.abc import Iterable, Mapping
from pathlib import Path
from typing import Any

from . import __version__, docenv, ebook_convert, pdfenv, pimodel, preflight, sample, workspace
from .llm import (
    PRESETS,
    SUPPORTED_APIS,
    LLMConfig,
    new_session_id,
    normalize_api,
    probe_connection,
    resolve_session_id,
)

MODEL_FIELDS = frozenset({"api", "provider", "model", "base_url", "thinking", "api_key_env", "session_id"})
_UNSAFE_FILENAME_RE = re.compile(r'[\\/\x00-\x1f<>:"|?*]+')


def _run_pkg_cmd(root: Path, *args: str) -> tuple[bool, str]:
    env = dict(os.environ, BOOKS_ROOT=str(root))
    proc = subprocess.run(
        [sys.executable, "-m", "bookcorpus", *args],
        capture_output=True,
        text=True,
        env=env,
        check=False,
    )
    out = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    return proc.returncode == 0, out


def init_workspace(
    target: str | Path,
    *,
    with_sample: bool = True,
    force: bool = False,
) -> dict[str, Any]:
    """初始化工作区，并可选装入内置样书《阿Q正传》及建库建索引。"""
    root_path = Path(workspace.init(str(target), tool_version=__version__, force=force))
    sample_installed = False
    sample_uid = ""
    index_ok = True
    detail = ""

    if with_sample:
        existing = sample.load_books(str(root_path))
        if existing:
            sample_uid = str(existing[0][0])
        else:
            sample_uid, _chapters, _chars = sample.install(str(root_path))
            sample_installed = True
        ok_lib, out_lib = _run_pkg_cmd(root_path, "library")
        ok_idx, out_idx = _run_pkg_cmd(root_path, "index", "--rebuild")
        index_ok = ok_lib and ok_idx
        if not index_ok:
            detail = (out_lib + "\n" + out_idx).strip()

    return {
        "ok": True,
        "root": str(root_path),
        "sample_installed": sample_installed,
        "sample_uid": sample_uid,
        "index_ready": index_ok,
        "detail": detail,
    }


def get_model_settings(root: str | Path) -> dict[str, Any]:
    """读取当前工作区的模型配置与供应商预设（绝不返回明文密钥）。"""
    cfg = pimodel.load(str(root))
    values = dict(cfg.get("values") or {})
    sources = dict(cfg.get("sources") or {})
    direct = pimodel.direct_config(values)
    api = direct.api if direct is not None else normalize_api(values.get("api"))
    return {
        "ok": True,
        "root": str(root),
        "presets": PRESETS,
        "values": {field: str(values.get(field) or "") for field in pimodel.FIELDS},
        "sources": {field: str(sources.get(field) or "") for field in pimodel.FIELDS},
        "ref": str(cfg.get("ref") or ""),
        "api": api,
        "direct_ready": direct is not None,
    }


def save_model_settings(root: str | Path, payload: Mapping[str, Any]) -> dict[str, Any]:
    """校验并将非敏感模型配置写入工作区 ``books.toml`` 的 ``[model]``。"""
    if str(payload.get("api_key") or "").strip():
        raise ValueError("禁止把明文 api_key 写入 books.toml，请通过桌面安全存储或环境变量传入")

    changes: dict[str, str] = {}
    for key, raw_val in payload.items():
        if key == "api_key":
            continue
        if key not in MODEL_FIELDS:
            raise ValueError(f"不支持的模型配置字段：{key}")
        val = "" if raw_val is None else str(raw_val).strip()
        if key == "api" and val:
            val = normalize_api(val)
            if val not in SUPPORTED_APIS:
                raise ValueError(f"不支持的协议：{val}")
        if key == "thinking" and val and val.lower() not in pimodel.LEVELS:
            raise ValueError(f"非法的思考等级：{val}")
        changes[key] = val.lower() if key == "thinking" and val else val

    if "session_id" in changes:
        sid = changes["session_id"]
        if any(ch.isspace() for ch in sid):
            raise ValueError("x-opencode-session 会话头不能包含空白字符")
        if not sid:
            # 留空 = 沿用已存值，没有则生成一次并持久化，保证跨重启不变（prompt cache 路由）
            existing = str((pimodel.load(str(root)).get("values") or {}).get("session_id") or "").strip()
            sid = existing or new_session_id()
        changes["session_id"] = sid

    pimodel.save(str(root), changes)
    return get_model_settings(root)


def probe_model(payload: Mapping[str, Any]) -> dict[str, Any]:
    """用提供的配置试发一条最小请求，返回中文诊断。"""
    api = normalize_api(str(payload.get("api") or ""))
    if api not in SUPPORTED_APIS:
        return {"ok": False, "api": api, "error": f"不支持的协议：{api}"}
    base_url = str(payload.get("base_url") or "").strip()
    cfg = LLMConfig(
        api=api,
        base_url=base_url,
        model=str(payload.get("model") or "").strip(),
        api_key=str(payload.get("api_key") or "").strip(),
        provider=str(payload.get("provider") or "").strip(),
        thinking="off",
        timeout=float(payload.get("timeout") or 20.0),
        session_id=resolve_session_id({"session_id": str(payload.get("session_id") or "")}, base_url),
    )
    return probe_connection(cfg, timeout=cfg.timeout)


def _tool_capabilities(root: str | None) -> list[dict[str, Any]]:
    rg_bin = os.environ.get("BOOKS_RG") or shutil.which("rg")
    pymupdf_ok = pdfenv.builtin_available() or (bool(root) and Path(pdfenv.python(root)).exists())
    docs_ok = docenv.builtin_available() or (bool(root) and Path(docenv.python(root)).exists())
    mobi_ok = ebook_convert.has_python_mobi()
    calibre_bin = ebook_convert.find_calibre()
    mobi_detail = "内置解包就绪" if mobi_ok else (f"Calibre: {calibre_bin}" if calibre_bin else "未安装 mobi/Calibre")
    return [
        {
            "key": "rg",
            "label": "ripgrep 全文检索",
            "required": True,
            "ok": bool(rg_bin),
            "detail": rg_bin or "未找到 rg（将退回纯 Python 扫描）",
        },
        {
            "key": "pymupdf",
            "label": "PDF 文本提取与渲染 (PyMuPDF)",
            "required": True,
            "ok": pymupdf_ok,
            "detail": "就绪" if pymupdf_ok else "缺少 PyMuPDF 运行时",
        },
        {
            "key": "markitdown",
            "label": "Office 文档转换 (markitdown)",
            "required": False,
            "ok": docs_ok,
            "detail": "就绪" if docs_ok else "缺少 markitdown 运行时",
        },
        {
            "key": "mobi",
            "label": "MOBI / AZW3 轻量解包",
            "required": False,
            "ok": mobi_ok or bool(calibre_bin),
            "detail": mobi_detail,
        },
        {
            "key": "calibre",
            "label": "Calibre 兜底转换 (ebook-convert)",
            "required": False,
            "ok": bool(calibre_bin),
            "detail": calibre_bin or "未安装（仅少数畸形 MOBI/AZW3 需要）",
        },
    ]


def desktop_doctor(root: str | Path | None = None) -> dict[str, Any]:
    """生成前端「环境体检」页所需的完整结构化检查结果。"""
    root_str = str(root) if root else None
    ws_rows = [
        {"level": level, "label": label, "detail": detail}
        for level, label, detail in (workspace.check(root_str, __version__) if root_str else [])
    ]
    preflight_rows = [item.as_dict() for item in preflight.check_all(root_str)]
    tools = _tool_capabilities(root_str)
    has_fail = any(row["level"] == "fail" for row in ws_rows)
    return {
        "ok": not has_fail,
        "version": __version__,
        "root": root_str or "",
        "workspace": ws_rows,
        "preflight": preflight_rows,
        "tools": tools,
        "ebook_formats_builtin": {
            "epub": True,
            "pdf": pdfenv.builtin_available() or (bool(root_str) and Path(pdfenv.python(root_str)).exists()),
            "office": docenv.builtin_available() or (bool(root_str) and Path(docenv.python(root_str)).exists()),
            "mobi": ebook_convert.has_python_mobi() or bool(ebook_convert.find_calibre()),
        },
        "python_modules": {
            "bs4": importlib.util.find_spec("bs4") is not None,
            "numpy": importlib.util.find_spec("numpy") is not None,
            "pymupdf": importlib.util.find_spec("pymupdf") is not None,
            "markitdown": importlib.util.find_spec("markitdown") is not None,
            "mobi": importlib.util.find_spec("mobi") is not None,
        },
    }


def _safe_filename(name: str) -> str:
    cleaned = _UNSAFE_FILENAME_RE.sub("_", Path(name).name).strip(" .")
    return cleaned or "book"


def _unique_dest(inbox: Path, filename: str) -> Path:
    stem = Path(filename).stem or "book"
    suffix = Path(filename).suffix
    candidate = inbox / f"{stem}{suffix}"
    idx = 2
    while candidate.exists():
        candidate = inbox / f"{stem}-{idx}{suffix}"
        idx += 1
    return candidate


def drop_to_inbox(root: str | Path, files: Iterable[str | Path]) -> dict[str, Any]:
    """校验并将拖入窗口的电子书文件安全复制到 ``books/_收件箱/``。"""
    from .scripts.lib_common import ACCEPT_EXTS

    root_path = Path(root)
    if not (root_path / "books.toml").is_file():
        raise ValueError(f"目标目录不是有效工作区：{root_path}")

    inbox = root_path / "books" / "_收件箱"
    inbox.mkdir(parents=True, exist_ok=True)
    accepted: list[dict[str, str]] = []
    rejected: list[dict[str, str]] = []

    for raw in files:
        src = Path(raw)
        if not src.is_file():
            rejected.append({"source": str(src), "reason": "文件不存在或不是普通文件"})
            continue
        ext = src.suffix.lower()
        if ext not in ACCEPT_EXTS:
            rejected.append({"source": str(src), "reason": f"不支持的电子书格式：{ext or '无扩展名'}"})
            continue
        safe_name = _safe_filename(src.name)
        if Path(safe_name).suffix.lower() != ext:
            safe_name = f"{Path(safe_name).stem}{ext}"
        dest = _unique_dest(inbox, safe_name)
        tmp = dest.with_name(f".{dest.name}.tmp.{uuid.uuid4().hex[:8]}")
        try:
            shutil.copyfile(src, tmp)
            tmp.replace(dest)
        except OSError as exc:
            if tmp.exists():
                tmp.unlink(missing_ok=True)
            rejected.append({"source": str(src), "reason": f"复制失败：{exc}"})
            continue
        accepted.append(
            {
                "source": str(src),
                "dest": str(dest),
                "name": dest.name,
                "relpath": dest.relative_to(root_path).as_posix(),
            }
        )

    return {"ok": True, "inbox": str(inbox), "accepted": accepted, "rejected": rejected}


def _read_json_arg(raw: str | None) -> dict[str, Any]:
    text = raw if raw is not None else sys.stdin.read()
    loaded = json.loads(text or "{}")
    if not isinstance(loaded, dict):
        raise ValueError("输入 JSON 必须是对象")
    return loaded


def main(argv: list[str] | None = None) -> int:
    """命令行 JSON 入口，供 Electron 主进程通过子进程调用。"""
    parser = argparse.ArgumentParser(prog="book-corpus-desktop-api")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_init = sub.add_parser("init")
    p_init.add_argument("--root", required=True)
    p_init.add_argument("--no-sample", action="store_true")
    p_init.add_argument("--force", action="store_true")

    p_doc = sub.add_parser("doctor")
    p_doc.add_argument("--root", default="")

    p_mget = sub.add_parser("model-get")
    p_mget.add_argument("--root", required=True)

    p_msave = sub.add_parser("model-save")
    p_msave.add_argument("--root", required=True)
    p_msave.add_argument("--json", dest="json_text")

    p_mprobe = sub.add_parser("model-probe")
    p_mprobe.add_argument("--json", dest="json_text")

    p_drop = sub.add_parser("drop-inbox")
    p_drop.add_argument("--root", required=True)
    p_drop.add_argument("files", nargs="+")

    args = parser.parse_args(argv)
    try:
        if args.cmd == "init":
            res = init_workspace(args.root, with_sample=not args.no_sample, force=args.force)
        elif args.cmd == "doctor":
            res = desktop_doctor(args.root or None)
        elif args.cmd == "model-get":
            res = get_model_settings(args.root)
        elif args.cmd == "model-save":
            res = save_model_settings(args.root, _read_json_arg(args.json_text))
        elif args.cmd == "model-probe":
            res = probe_model(_read_json_arg(args.json_text))
        elif args.cmd == "drop-inbox":
            res = drop_to_inbox(args.root, args.files)
        else:
            res = {"ok": False, "error": f"未知命令：{args.cmd}"}
    except (ValueError, OSError, SystemExit) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 1

    print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
