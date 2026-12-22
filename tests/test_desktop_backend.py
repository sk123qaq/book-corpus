"""阶段 1C 测试：内置环境复用、去 Poppler 探针、MOBI 解包与桌面后端控制接口。"""

from __future__ import annotations

import importlib
import json
import sys
import threading
import types
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import numpy as np
import pytest

from bookcorpus import desktop_api, docenv, ebook_convert, pdfenv, workspace
from bookcorpus.llm import ANTHROPIC_API, OPENAI_API

REPO = Path(__file__).resolve().parents[1]


def test_builtin_python_resolution_for_pdfenv_and_docenv(tmp_path, monkeypatch):
    ws = tmp_path / "ws"
    ws.mkdir()
    (ws / "books.toml").write_text('schema = 2\ntool = "test"\n', encoding="utf-8")

    monkeypatch.setattr(pdfenv, "builtin_available", lambda: True)
    monkeypatch.setattr(docenv, "builtin_available", lambda: True)
    assert pdfenv.resolved_python(str(ws)) == sys.executable
    assert docenv.resolved_python(str(ws)) == sys.executable

    pdf_calls: list[str] = []
    doc_calls: list[str] = []
    monkeypatch.setattr(pdfenv, "create", lambda r, **_kw: (pdf_calls.append(r), (True, "ok"))[1])
    monkeypatch.setattr(docenv, "create", lambda r, **_kw: (doc_calls.append(r), (True, "ok"))[1])
    monkeypatch.delenv("BOOKS_NO_PDF_VENV", raising=False)
    monkeypatch.delenv("BOOKS_NO_DOCS_VENV", raising=False)

    built = workspace.init(str(tmp_path / "ws2"), pdf_venv=True)
    assert pdf_calls == []
    assert doc_calls == []

    rows = workspace.check(built)
    labels = {label: (level, detail) for level, label, detail in rows}
    assert labels["PDF 环境"][0] == "ok"
    assert "内置" in labels["PDF 环境"][1]
    assert labels["文档环境"][0] == "ok"
    assert "内置" in labels["文档环境"][1]


def test_pdf_census_and_scan_probe_use_pymupdf_without_poppler(tmp_path, monkeypatch):
    scripts_dir = str(REPO / "src" / "bookcorpus" / "scripts")
    if scripts_dir not in sys.path:
        sys.path.insert(0, scripts_dir)
    pdf_census = importlib.import_module("pdf_census")
    pdf_scan_probe = importlib.import_module("pdf_scan_probe")

    ws = tmp_path / "ws"
    (ws / "books" / "B0001" / "source").mkdir(parents=True)
    pdf_path = ws / "books" / "B0001" / "source" / "book.pdf"
    pdf_path.write_bytes(b"%PDF-1.4\n")

    class _Rect:
        width = 595.0
        height = 842.0

    class _Pixmap:
        def __init__(self) -> None:
            self.width = 40
            self.height = 60
            self.n = 1
            arr = np.full((60, 40), 255, dtype=np.uint8)
            for y in range(6, 54, 4):
                arr[y, 4:36] = 20
            self.samples = arr.tobytes()

    class _Page:
        def __init__(self, idx: int) -> None:
            self.idx = idx
            self.rect = _Rect()

        def get_text(self, _mode: str = "text") -> str:
            return ("这是一段足够长的中文测试文本用来验证纯文本层判定。" * 10) + f" 第{self.idx + 1}页"

        def get_fonts(self, full: bool = True) -> list[tuple[Any, ...]]:
            del full
            return [(10, "ttf", "TrueType", "NotoSerifSC")]

        def get_image_info(self, xrefs: bool = True) -> list[dict[str, Any]]:
            del xrefs
            return []

        def get_pixmap(self, **_kw: Any) -> _Pixmap:
            return _Pixmap()

    class _Doc:
        is_encrypted = False
        needs_pass = False

        def __init__(self) -> None:
            self.metadata = {"producer": "FakePDF", "creator": "Unit", "format": "PDF 1.7"}
            self._pages = [_Page(0), _Page(1), _Page(2)]

        def __len__(self) -> int:
            return len(self._pages)

        def __getitem__(self, idx: int) -> _Page:
            return self._pages[idx]

        def close(self) -> None:
            return

    fake_fitz = types.ModuleType("pymupdf")
    fake_fitz.csGRAY = object()
    fake_fitz.open = lambda _path: _Doc()
    monkeypatch.setitem(sys.modules, "pymupdf", fake_fitz)

    def forbid_poppler(*_args: Any, **_kwargs: Any) -> Any:
        raise AssertionError("Poppler CLI 不应在 pymupdf 可用时被调用")

    monkeypatch.setattr(pdf_census, "run", forbid_poppler)
    monkeypatch.setattr(pdf_census, "ROOT", str(ws))
    monkeypatch.setattr(pdf_scan_probe.subprocess, "run", forbid_poppler)
    monkeypatch.setattr(pdf_scan_probe, "ROOT", str(ws))
    monkeypatch.delenv("BOOKS_PDF_CENSUS_BACKEND", raising=False)
    monkeypatch.delenv("BOOKS_PDF_PROBE_BACKEND", raising=False)

    row = pdf_census.measure("B0001", "样书", "历史", "中国史", "books/B0001/source/book.pdf", 1234)
    assert row["errors"] == []
    assert row["pages"] == 3
    assert row["n_fonts"] == 1
    assert row["n_fonts_embedded"] == 1
    assert pdf_census.classify(row) == "A 纯文本层"

    probed = pdf_scan_probe.probe("books/B0001/source/book.pdf", pages=3, sample=3)
    assert probed["errors"] == []
    assert len(probed["sampled"]) == 3
    assert probed["text_page_share"] == 1.0


def test_ebook_convert_mobi_priority_and_calibre_fallback(tmp_path, monkeypatch):
    epub_src = tmp_path / "a.epub"
    epub_src.write_bytes(b"EPUBDATA")
    dst = tmp_path / "out.epub"

    ok, method, _ = ebook_convert.convert_to_epub(epub_src, dst)
    assert ok is True
    assert method == "copy"
    assert dst.read_bytes() == b"EPUBDATA"

    mobi_src = tmp_path / "b.azw3"
    mobi_src.write_bytes(b"MOBIDATA")

    # 1. 纯 Python mobi 提取成功
    extract_dir = tmp_path / "mobi_tmp"
    extract_dir.mkdir()
    extracted_epub = extract_dir / "mobi8" / "book.epub"
    extracted_epub.parent.mkdir(parents=True)
    extracted_epub.write_bytes(b"KF8_EPUB")
    fake_mobi = types.ModuleType("mobi")
    fake_mobi.extract = lambda _src: (str(extract_dir), str(extracted_epub))
    monkeypatch.setitem(sys.modules, "mobi", fake_mobi)
    monkeypatch.setattr(ebook_convert, "has_python_mobi", lambda: True)

    dst2 = tmp_path / "out2.epub"
    ok2, method2, _ = ebook_convert.convert_to_epub(mobi_src, dst2)
    assert ok2 is True
    assert method2 == "python-mobi"
    assert dst2.read_bytes() == b"KF8_EPUB"

    # 2. 纯 Python 提取失败且无 Calibre -> 清晰报错
    fake_mobi.extract = lambda _src: (_ for _ in ()).throw(RuntimeError("legacy mobi6"))
    monkeypatch.setattr(ebook_convert, "find_calibre", lambda: None)
    ok3, method3, detail3 = ebook_convert.convert_to_epub(mobi_src, tmp_path / "out3.epub")
    assert ok3 is False
    assert method3 == "missing-calibre"
    assert "Calibre" in detail3

    # 3. Calibre 兜底成功
    monkeypatch.setattr(ebook_convert, "find_calibre", lambda: "/usr/bin/ebook-convert")

    def fake_run(cmd: list[str], **_kw: Any) -> Any:
        Path(cmd[2]).write_bytes(b"CALIBRE_EPUB")
        return types.SimpleNamespace(returncode=0, stdout="converted", stderr="")

    monkeypatch.setattr(ebook_convert.subprocess, "run", fake_run)
    dst4 = tmp_path / "out4.epub"
    ok4, method4, _ = ebook_convert.convert_to_epub(mobi_src, dst4)
    assert ok4 is True
    assert method4 == "calibre"
    assert dst4.read_bytes() == b"CALIBRE_EPUB"


def test_desktop_api_init_models_doctor_and_inbox(tmp_path, monkeypatch):
    monkeypatch.setenv("BOOKS_NO_PDF_VENV", "1")
    monkeypatch.setenv("BOOKS_NO_DOCS_VENV", "1")
    ws = tmp_path / "desktop_ws"

    res_init = desktop_api.init_workspace(ws, with_sample=True)
    assert res_init["ok"] is True
    assert res_init["sample_installed"] is True
    assert res_init["index_ready"] is True
    assert (ws / "build" / "library.db").is_file()
    assert (ws / "build" / "检索" / "index.db").is_file()

    with pytest.raises(ValueError, match="明文 api_key"):
        desktop_api.save_model_settings(ws, {"api": ANTHROPIC_API, "api_key": "sk-secret"})
    with pytest.raises(ValueError, match="不支持的模型配置字段"):
        desktop_api.save_model_settings(ws, {"unknown_field": "x"})

    saved = desktop_api.save_model_settings(
        ws,
        {
            "api": ANTHROPIC_API,
            "provider": "anthropic",
            "model": "claude-sonnet-4-20250514",
            "base_url": "https://api.anthropic.com",
            "thinking": "medium",
            "api_key_env": "MY_ANT_KEY",
        },
    )
    assert saved["api"] == ANTHROPIC_API
    assert saved["values"]["model"] == "claude-sonnet-4-20250514"
    assert "sk-" not in (ws / "books.toml").read_text(encoding="utf-8")

    # 本地假服务测 probe_model（OpenAI 与 Anthropic）
    class _Handler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            _ = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            if self.path == "/v1/messages":
                body = json.dumps({"model": "claude-x", "content": [{"type": "text", "text": "OK"}]}).encode("utf-8")
            else:
                body = json.dumps({"choices": [{"message": {"content": "OK"}}]}).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt: str, *args: Any) -> None:
            return

    httpd = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    threading.Thread(target=httpd.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
    url = f"http://127.0.0.1:{httpd.server_address[1]}"
    try:
        p1 = desktop_api.probe_model({"api": ANTHROPIC_API, "base_url": url, "model": "claude-x", "api_key": "k"})
        assert p1["ok"] is True
        p2 = desktop_api.probe_model({"api": OPENAI_API, "base_url": f"{url}/v1", "model": "gpt-x", "api_key": "k"})
        assert p2["ok"] is True
    finally:
        httpd.shutdown()
        httpd.server_close()

    doc = desktop_api.desktop_doctor(ws)
    assert doc["ok"] is True
    assert any(t["key"] == "rg" for t in doc["tools"])
    assert "epub" in doc["ebook_formats_builtin"]

    # 拖拽入收件箱：支持格式复制与重名防覆盖，非法格式拦截
    src_dir = tmp_path / "drops"
    src_dir.mkdir()
    b1 = src_dir / "新书.epub"
    b1.write_bytes(b"EPUB1")
    b2 = src_dir / "bad.exe"
    b2.write_bytes(b"MZ")

    r1 = desktop_api.drop_to_inbox(ws, [b1, b2])
    assert len(r1["accepted"]) == 1
    assert r1["accepted"][0]["name"] == "新书.epub"
    assert len(r1["rejected"]) == 1
    assert "不支持" in r1["rejected"][0]["reason"]

    r2 = desktop_api.drop_to_inbox(ws, [b1])
    assert r2["accepted"][0]["name"] == "新书-2.epub"
