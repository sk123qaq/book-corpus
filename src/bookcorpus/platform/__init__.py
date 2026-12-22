"""跨平台底层抽象：文件锁、进程树管理与标准路径解析。"""

from . import lock, paths, proc

__all__ = ["lock", "paths", "proc"]
