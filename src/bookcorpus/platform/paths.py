"""跨平台应用资源、用户缓存与配置目录解析。"""

from __future__ import annotations

import os
import sys
from pathlib import Path


def repo_root() -> Path:
    """源码布局下的仓库根目录（开发态默认回退）。"""
    return Path(__file__).resolve().parents[3]


def apps_dir() -> Path:
    """返回 ``apps/`` 根目录，支持 ``BOOK_CORPUS_APP_DIR`` 运行时覆盖。"""
    raw = os.environ.get("BOOK_CORPUS_APP_DIR", "").strip()
    if raw:
        return Path(raw).expanduser().resolve()
    return repo_root() / "apps"


def app_script(rel_script: str) -> Path:
    """解析应用脚本路径（如 ``apps/demo/server.py``），优先走 ``apps_dir()``。"""
    normalized = rel_script.replace("\\", "/").lstrip("/")
    if normalized.startswith("apps/"):
        return apps_dir() / normalized[5:]
    return repo_root() / normalized


def user_cache_dir(app_name: str = "book-corpus") -> Path:
    """返回当前平台的用户缓存目录。"""
    if sys.platform == "win32":
        raw = os.environ.get("LOCALAPPDATA", "").strip()
        base = Path(raw).expanduser() if raw else Path.home() / "AppData" / "Local"
        return base / app_name / "Cache"
    raw = os.environ.get("XDG_CACHE_HOME", "").strip()
    base = Path(raw).expanduser() if raw else Path.home() / ".cache"
    return base / app_name


def user_config_dir(app_name: str = "book-corpus") -> Path:
    """返回当前平台的用户配置目录。"""
    if sys.platform == "win32":
        raw = os.environ.get("APPDATA", "").strip()
        base = Path(raw).expanduser() if raw else Path.home() / "AppData" / "Roaming"
        return base / app_name
    raw = os.environ.get("XDG_CONFIG_HOME", "").strip()
    base = Path(raw).expanduser() if raw else Path.home() / ".config"
    return base / app_name


def skills_dir(root: str | os.PathLike[str] | None = None) -> Path:
    """按 环境变量 > 工作区自带 > 仓库自带 顺序解析技能目录。"""
    raw = os.environ.get("BOOKS_SKILLS_DIR", "").strip()
    if raw:
        return Path(raw).expanduser().resolve()
    if root is not None:
        ws_skills = Path(root) / ".agents" / "skills"
        if ws_skills.is_dir():
            return ws_skills
    return repo_root() / ".agents" / "skills"
