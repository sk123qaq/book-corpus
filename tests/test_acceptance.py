"""运维与演示的离线验收脚本，接进 pytest。

这些脚本原来是独立入口，夹具按 v1 的 库/ 目录/ 写死。迁移后它们全部改用 v2 临时根，
这里只负责逐个跑、把末行 ALL PASS 当通过。真正起 headless Chromium 的三个脚本
（test_sidebar_sticky / test_merge_note / test_selection_bar）标 `e2e`，由 CI 的 test-e2e job
跑；需要真实模型或真实会话的脚本（check_demo、check_session*、check_result_ms、shot_ops、repro-*）
不在这里跑，仍是手工验收。
"""

import os
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[1]
OPS = REPO / "tests" / "acceptance" / "ops"
DEMO = REPO / "tests" / "acceptance" / "demo"
READING = REPO / "tests" / "acceptance" / "reading"
INSTANCE = Path(os.environ.get("BOOKS_ROOT") or (Path.home() / "书库"))

OFFLINE = [
    (OPS / "check_ops.py", 300, ()),
    (OPS / "test_status.py", 180, ("--fixture-only",)),
    (OPS / "test_status_state.py", 240, ()),
    (OPS / "test_classify.py", 180, ()),
    (OPS / "test_doc_numbers.py", 180, ()),
    (OPS / "test_split.py", 180, ()),
    (OPS / "test_retire.py", 180, ()),
    (OPS / "test_pdf.py", 300, ()),
    (OPS / "test_sidebar_sticky.py", 180, ()),
    (READING / "test_merge_note.py", 180, ()),
    (READING / "test_selection_bar.py", 180, ()),
]

# 这三个脚本会起 headless Chromium 走 CDP，属浏览器 E2E：快测用 `-m "not e2e"` 排除，
# 独立 test-e2e job 用 `-m e2e` 只跑它们（其余 8 个纯离线脚本留在快测）。
BROWSER_E2E_SCRIPTS = {"test_sidebar_sticky.py", "test_merge_note.py", "test_selection_bar.py"}


def _offline_param(script, timeout, extra_args):
    marks = (pytest.mark.e2e,) if script.name in BROWSER_E2E_SCRIPTS else ()
    return pytest.param(script, timeout, extra_args, marks=marks)


REAL_CORPUS = [
    (OPS / "test_status.py", 180, ()),
    (DEMO / "test_answer_retry.py", 180, ()),
]


def pdf_python():
    """带 pymupdf 的解释器。没有就跳过 test_pdf，不伪装成通过。"""
    candidates = []
    if os.environ.get("BOOKS_PDF_PY"):
        candidates.append(os.environ["BOOKS_PDF_PY"])
    candidates += [
        str(INSTANCE / "工作区" / ".venv-pdf" / "bin" / "python"),
        str(Path.home() / "teleocr" / ".venv" / "bin" / "python"),
        sys.executable,
    ]
    for path in candidates:
        if not os.path.isfile(path):
            continue
        try:
            ok = subprocess.run([path, "-c", "import pymupdf"], capture_output=True, timeout=30).returncode == 0
        except (OSError, subprocess.SubprocessError):
            ok = False
        if ok:
            return path
    return ""


def acceptance_env():
    env = dict(os.environ)
    env["BOOKS_ROOT"] = str(INSTANCE)
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    pdf = pdf_python()
    if pdf:
        env["BOOKS_PDF_PY"] = pdf
    return env


@pytest.mark.parametrize(
    ("script", "timeout", "extra_args"),
    [_offline_param(*case) for case in OFFLINE],
    ids=[p.name for p, _, _ in OFFLINE],
)
def test_offline_acceptance(script, timeout, extra_args):
    if not script.is_file():
        pytest.fail("缺验收脚本 %s" % script)
    if script.name == "test_pdf.py" and not pdf_python():
        if os.environ.get("CI"):
            pytest.fail("CI 环境缺少带 pymupdf 的解释器，拒绝静默跳过 test_pdf.py")
        pytest.skip("没有带 pymupdf 的解释器；设 BOOKS_PDF_PY 后重跑")
    proc = subprocess.run(
        [sys.executable, str(script), *extra_args],
        cwd=str(REPO),
        env=acceptance_env(),
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        tail = (proc.stdout + "\n" + proc.stderr)[-4000:]
        pytest.fail("%s 退出码 %d\n%s" % (script.name, proc.returncode, tail))


@pytest.mark.real_corpus
@pytest.mark.parametrize(("script", "timeout", "extra_args"), REAL_CORPUS, ids=[p.name for p, _, _ in REAL_CORPUS])
def test_real_corpus_acceptance(script, timeout, extra_args):
    if not script.is_file():
        pytest.fail("缺验收脚本 %s" % script)
    if not INSTANCE.is_dir():
        pytest.fail("缺少实例目录 %s" % INSTANCE)
    if script.name == "test_answer_retry.py":
        chapter = INSTANCE / "books" / "B0210" / "md" / "05_序幕黑洞之旅.md"
        if not chapter.is_file():
            pytest.fail("实例里缺少 B0210 章节 %s" % chapter)
    proc = subprocess.run(
        [sys.executable, str(script), *extra_args],
        cwd=str(REPO),
        env=acceptance_env(),
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if proc.returncode != 0:
        tail = (proc.stdout + "\n" + proc.stderr)[-4000:]
        pytest.fail("%s 退出码 %d\n%s" % (script.name, proc.returncode, tail))
