"""OpenCode Go 会话头 ``x-opencode-session`` 统一解析与透传测试。"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from bookcorpus import pimodel
from bookcorpus.reading.service import ReadingService

REPO = Path(__file__).resolve().parents[1]
DEMO_DIR = str(REPO / "apps" / "demo")


def test_pimodel_resolve_session_id_priority_and_fallback(monkeypatch):
    monkeypatch.delenv("BOOKS_MODEL_SESSION_ID", raising=False)
    monkeypatch.delenv("OPENCODE_SESSION_ID", raising=False)

    assert pimodel.is_opencode_url("https://opencode.ai/inference/go/v1") is True
    assert pimodel.is_opencode_url("https://api.openai.com/v1") is False

    # 非 OpenCode 端点未配时留空
    assert pimodel.resolve_session_id({}, "https://api.openai.com/v1") == ""

    # OpenCode 端点未配时回退到稳定进程级 ses_* 值
    s1 = pimodel.resolve_session_id({}, "https://opencode.ai/inference/go/v1")
    s2 = pimodel.resolve_session_id({}, "https://opencode.ai/inference/go/v1")
    assert s1.startswith("ses_")
    assert s1 == s2

    # 环境变量优先于进程默认；books.toml values 优先于环境变量
    monkeypatch.setenv("OPENCODE_SESSION_ID", "ses_env_opencode")
    assert pimodel.resolve_session_id({}, "https://opencode.ai/inference/go/v1") == "ses_env_opencode"
    monkeypatch.setenv("BOOKS_MODEL_SESSION_ID", "ses_env_books")
    assert pimodel.resolve_session_id({}, "https://opencode.ai/inference/go/v1") == "ses_env_books"
    assert pimodel.resolve_session_id({"session_id": "ses_toml"}, "https://opencode.ai/inference/go/v1") == "ses_toml"


def test_direct_llm_branch1_attaches_opencode_session_and_auth_fallback(tmp_path: Path, monkeypatch):
    if DEMO_DIR not in sys.path:
        sys.path.insert(0, DEMO_DIR)
    import direct_llm

    monkeypatch.delenv("BOOKS_MODEL_SESSION_ID", raising=False)
    monkeypatch.delenv("OPENCODE_SESSION_ID", raising=False)
    monkeypatch.delenv("OPENCODE_GO_API_KEY", raising=False)
    monkeypatch.delenv("ANSWER_BACKEND", raising=False)

    agent_dir = tmp_path / "pi-agent"
    agent_dir.mkdir()
    (agent_dir / "auth.json").write_text(
        json.dumps({"opencode-go": {"key": "sk-test-opencode"}}, ensure_ascii=False),
        encoding="utf-8",
    )
    monkeypatch.setenv("PI_CODING_AGENT_DIR", str(agent_dir))

    (tmp_path / "books.toml").write_text(
        "[model]\n"
        'provider = "opencode-go"\n'
        'model = "deepseek-v4.1-flash"\n'
        'thinking = "low"\n'
        'base_url = "https://opencode.ai/inference/go/v1"\n'
        'api = "openai-completions"\n'
        'session_id = "ses_fixed_from_toml"\n',
        encoding="utf-8",
    )
    cfg = direct_llm.resolve_config(tmp_path, thinking="low")
    assert cfg is not None
    assert cfg["api_key"] == "sk-test-opencode"
    assert cfg["session_id"] == "ses_fixed_from_toml"
    assert cfg["headers"]["x-opencode-session"] == "ses_fixed_from_toml"
    assert cfg["send_session_affinity"] is True
    assert cfg["thinking_format"] == "deepseek"
    assert cfg["requires_reasoning_content"] is True

    # 未写 session_id 时仍须自动补进程级稳定 ses_*，不得裸发缺头请求
    (tmp_path / "books.toml").write_text(
        "[model]\n"
        'provider = "opencode-go"\n'
        'model = "deepseek-v4.1-flash"\n'
        'base_url = "https://opencode.ai/inference/go/v1"\n'
        'api = "openai-completions"\n',
        encoding="utf-8",
    )
    cfg2 = direct_llm.resolve_config(tmp_path, thinking="low")
    assert cfg2 is not None
    assert cfg2["headers"]["x-opencode-session"].startswith("ses_")


def test_reading_service_passes_books_toml_session_id(tmp_path: Path, monkeypatch):
    monkeypatch.delenv("BOOKS_MODEL_SESSION_ID", raising=False)
    monkeypatch.delenv("OPENCODE_SESSION_ID", raising=False)
    (tmp_path / "books.toml").write_text(
        '[model]\nsession_id = "ses_reading_toml"\n',
        encoding="utf-8",
    )
    svc = ReadingService(str(tmp_path))
    assert svc.client.session == "ses_reading_toml"
