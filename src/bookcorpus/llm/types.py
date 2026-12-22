"""统一 AI 直连层的数据类型、常量与预设配置。"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any

OPENAI_API = "openai-completions"
ANTHROPIC_API = "anthropic-messages"
SUPPORTED_APIS = (OPENAI_API, ANTHROPIC_API)

ANTHROPIC_VERSION = "2023-06-01"
DEFAULT_OPENAI_BASE_URL = "https://api.openai.com/v1"
DEFAULT_ANTHROPIC_BASE_URL = "https://api.anthropic.com"
DEFAULT_DEEPSEEK_BASE_URL = "https://api.deepseek.com/v1"

THINKING_BUDGETS: dict[str, int] = {
    "minimal": 1024,
    "low": 2048,
    "medium": 4096,
    "high": 8192,
    "xhigh": 12288,
    "max": 16384,
}

PRESETS: dict[str, dict[str, Any]] = {
    "anthropic": {
        "label": "Anthropic 官方 (Claude)",
        "api": ANTHROPIC_API,
        "provider": "anthropic",
        "base_url": DEFAULT_ANTHROPIC_BASE_URL,
        "default_model": "claude-sonnet-4-20250514",
        "needs_key": True,
        "key_env": "ANTHROPIC_API_KEY",
    },
    "openai": {
        "label": "OpenAI 官方",
        "api": OPENAI_API,
        "provider": "openai",
        "base_url": DEFAULT_OPENAI_BASE_URL,
        "default_model": "gpt-4o-mini",
        "needs_key": True,
        "key_env": "OPENAI_API_KEY",
    },
    "deepseek": {
        "label": "DeepSeek",
        "api": OPENAI_API,
        "provider": "deepseek",
        "base_url": DEFAULT_DEEPSEEK_BASE_URL,
        "default_model": "deepseek-chat",
        "needs_key": True,
        "key_env": "DEEPSEEK_API_KEY",
    },
    "openrouter": {
        "label": "OpenRouter",
        "api": OPENAI_API,
        "provider": "openrouter",
        "base_url": "https://openrouter.ai/api/v1",
        "default_model": "anthropic/claude-sonnet-4",
        "needs_key": True,
        "key_env": "OPENROUTER_API_KEY",
    },
    "ollama": {
        "label": "本地 Ollama",
        "api": OPENAI_API,
        "provider": "ollama",
        "base_url": "http://localhost:11434/v1",
        "default_model": "qwen2.5:7b",
        "needs_key": False,
        "key_env": "",
    },
    "custom-openai": {
        "label": "自定义 (OpenAI 兼容)",
        "api": OPENAI_API,
        "provider": "custom",
        "base_url": "",
        "default_model": "",
        "needs_key": True,
        "key_env": "BOOKS_MODEL_API_KEY",
    },
    "custom-anthropic": {
        "label": "自定义 (Anthropic 兼容)",
        "api": ANTHROPIC_API,
        "provider": "custom-anthropic",
        "base_url": "",
        "default_model": "",
        "needs_key": True,
        "key_env": "BOOKS_MODEL_API_KEY",
    },
}


def normalize_api(raw: str | None) -> str:
    """将常见协议别名规范为 ``openai-completions`` 或 ``anthropic-messages``。"""
    text = str(raw or "").strip().lower()
    if not text or text in ("openai", "openai-completions", "openai_completions"):
        return OPENAI_API
    if text in ("anthropic", "anthropic-messages", "anthropic_messages", "claude"):
        return ANTHROPIC_API
    return text


@dataclass(frozen=True)
class LLMConfig:
    """统一模型调用配置。"""

    api: str = OPENAI_API
    base_url: str = ""
    model: str = ""
    api_key: str = ""
    provider: str = ""
    thinking: str = ""
    max_tokens: int = 8192
    timeout: float = 120.0
    connect_timeout: float = 15.0
    extra_headers: dict[str, str] = field(default_factory=dict)
    session_id: str = ""


@dataclass(frozen=True)
class ToolCall:
    """归一化工具调用。"""

    id: str
    name: str
    arguments: str = "{}"

    def parsed_args(self) -> dict[str, Any]:
        """安全解析 JSON 参数字典；解析失败时返回空字典。"""
        try:
            loaded = json.loads(self.arguments or "{}")
        except ValueError:
            return {}
        return loaded if isinstance(loaded, dict) else {}

    def as_openai_dict(self) -> dict[str, Any]:
        """转换为 OpenAI assistant ``tool_calls`` 结构。"""
        return {
            "id": self.id,
            "type": "function",
            "function": {"name": self.name, "arguments": self.arguments or "{}"},
        }


@dataclass(frozen=True)
class StreamEvent:
    """归一化流式事件。"""

    kind: str  # "thinking" | "text_delta" | "tool_start" | "tool_call" | "usage" | "done"
    text: str = ""
    tool_call: ToolCall | None = None
    usage: dict[str, int] | None = None
    stop_reason: str = ""


@dataclass
class CompletionResult:
    """单轮模型补全结果。"""

    text: str
    thinking: str = ""
    tool_calls: list[ToolCall] = field(default_factory=list)
    usage: dict[str, int] = field(default_factory=dict)
    stop_reason: str = ""
    model: str = ""
    raw_status: int = 200
    raw_stream: str = ""


class LLMError(RuntimeError):
    """带机器可读分类与可重试标记的统一模型异常。"""

    def __init__(
        self,
        message: str,
        *,
        kind: str = "provider",
        status: int | None = None,
        retryable: bool = False,
        partial_result: CompletionResult | None = None,
    ) -> None:
        super().__init__(message)
        self.kind = kind
        self.status = status
        self.retryable = retryable
        self.partial_result = partial_result
