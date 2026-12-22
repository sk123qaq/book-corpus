"""统一模型直连客户端（OpenAI 兼容 + Anthropic 原生）、配置解析与连通性测试。"""

from __future__ import annotations

import http.client
import json
import os
import ssl
import threading
import time
import tomllib
import uuid
from collections.abc import Callable, Mapping
from pathlib import Path
from typing import Any
from urllib.parse import urlsplit

from . import anthropic_adapter, openai_adapter
from .types import (
    ANTHROPIC_API,
    DEFAULT_ANTHROPIC_BASE_URL,
    DEFAULT_DEEPSEEK_BASE_URL,
    DEFAULT_OPENAI_BASE_URL,
    OPENAI_API,
    SUPPORTED_APIS,
    CompletionResult,
    LLMConfig,
    LLMError,
    StreamEvent,
    normalize_api,
)

_PROCESS_SESSION_ID: str | None = None


def new_session_id() -> str:
    """生成一个新的 OpenCode Go 会话头值（``ses_<uuid hex>``）。"""
    return "ses_" + uuid.uuid4().hex


def process_session_id() -> str:
    """进程级稳定的会话头：同一进程内不变，重启后重新生成。"""
    global _PROCESS_SESSION_ID
    if not _PROCESS_SESSION_ID:
        _PROCESS_SESSION_ID = new_session_id()
    return _PROCESS_SESSION_ID


def _is_opencode_go_url(base_url: str) -> bool:
    host = (urlsplit(str(base_url or "")).hostname or "").lower()
    return host == "opencode.ai" or host.endswith(".opencode.ai")


def resolve_session_id(values: Mapping[str, str] | None = None, base_url: str = "") -> str:
    """解析 ``x-opencode-session``：配置/环境变量优先且须稳定不变；
    未配置而端点是 OpenCode Go 时回退到进程级固定值（400 MissingSessionID 的兜底）。"""
    sid = str((values or {}).get("session_id") or "").strip()
    if not sid:
        sid = os.environ.get("BOOKS_MODEL_SESSION_ID", "").strip() or os.environ.get("OPENCODE_SESSION_ID", "").strip()
    if sid:
        return sid
    if _is_opencode_go_url(base_url):
        return process_session_id()
    return ""


_PROVIDER_DEFAULT_URLS: dict[str, tuple[str, str]] = {
    "anthropic": (ANTHROPIC_API, DEFAULT_ANTHROPIC_BASE_URL),
    "openai": (OPENAI_API, DEFAULT_OPENAI_BASE_URL),
    "deepseek": (OPENAI_API, DEFAULT_DEEPSEEK_BASE_URL),
    "openrouter": (OPENAI_API, "https://openrouter.ai/api/v1"),
    "ollama": (OPENAI_API, "http://localhost:11434/v1"),
}


def classify_http_error(status: int, body: str) -> LLMError:
    """将 HTTP 状态码映射为统一的 :class:`LLMError`。"""
    detail = body.strip()[:300]
    if status in (401, 403):
        return LLMError(f"鉴权失败（HTTP {status}）：{detail}", kind="auth", status=status, retryable=False)
    if status == 404:
        return LLMError(f"接口或模型不存在（HTTP 404）：{detail}", kind="not_found", status=status, retryable=False)
    if status == 429:
        return LLMError(f"请求频率受限（HTTP 429）：{detail}", kind="rate_limited", status=status, retryable=True)
    if status == 529:
        return LLMError(f"上游过载（HTTP 529）：{detail}", kind="overloaded", status=status, retryable=True)
    if status >= 500:
        return LLMError(f"服务端错误（HTTP {status}）：{detail}", kind="overloaded", status=status, retryable=True)
    return LLMError(f"请求参数错误（HTTP {status}）：{detail}", kind="bad_request", status=status, retryable=False)


def _adapter_for(api: str):
    norm = normalize_api(api)
    if norm == ANTHROPIC_API:
        return anthropic_adapter
    if norm == OPENAI_API:
        return openai_adapter
    raise LLMError(f"不支持的模型协议：{api}", kind="bad_request", retryable=False)


def _open_conn(url: str, timeout: float) -> tuple[http.client.HTTPConnection, str]:
    parsed = urlsplit(url)
    is_https = parsed.scheme.lower() == "https"
    host = parsed.hostname or "127.0.0.1"
    port = parsed.port or (443 if is_https else 80)
    target = parsed.path or "/"
    if parsed.query:
        target = f"{target}?{parsed.query}"
    if is_https:
        conn: http.client.HTTPConnection = http.client.HTTPSConnection(
            host, port, timeout=timeout, context=ssl.create_default_context()
        )
    else:
        conn = http.client.HTTPConnection(host, port, timeout=timeout)
    return conn, target


def _emit_result_events(result: CompletionResult, on_event: Callable[[StreamEvent], None] | None) -> None:
    if on_event is None:
        return
    if result.thinking:
        on_event(StreamEvent(kind="thinking", text=result.thinking))
    if result.text:
        on_event(StreamEvent(kind="text_delta", text=result.text))
    for tc in result.tool_calls:
        on_event(StreamEvent(kind="tool_start", tool_call=tc))
        on_event(StreamEvent(kind="tool_call", tool_call=tc))
    if result.usage:
        on_event(StreamEvent(kind="usage", usage=result.usage))
    on_event(StreamEvent(kind="done", stop_reason=result.stop_reason, usage=result.usage or None))


def _send(
    cfg: LLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    stream: bool = False,
    json_mode: bool = False,
    temperature: float | None = None,
    on_event: Callable[[StreamEvent], None] | None = None,
    cancel_event: threading.Event | None = None,
    attempts: int = 2,
) -> CompletionResult:
    norm_api = normalize_api(cfg.api)
    if norm_api not in SUPPORTED_APIS:
        raise LLMError(f"不支持的模型协议：{cfg.api}", kind="bad_request", retryable=False)
    if not str(cfg.model or "").strip():
        raise LLMError("模型名称不能为空", kind="bad_request", retryable=False)

    adapter = _adapter_for(norm_api)
    url, headers, body = adapter.build_request(
        cfg,
        messages,
        tools=tools,
        stream=stream,
        json_mode=json_mode,
        temperature=temperature,
    )
    if not any(key.lower() == "x-opencode-session" for key in headers):
        sid = cfg.session_id or resolve_session_id({}, cfg.base_url)
        if sid:
            headers["x-opencode-session"] = sid
    headers.setdefault("User-Agent", "book-corpus/0.2.0")
    raw_body = json.dumps(body, ensure_ascii=False).encode("utf-8")
    max_attempts = max(1, int(attempts))
    backoffs = (0.4, 1.2)
    deadline = time.monotonic() + max(1.0, float(cfg.timeout))

    for attempt in range(1, max_attempts + 1):
        if cancel_event is not None and cancel_event.is_set():
            raise LLMError("已暂停", kind="paused")
        emitted = False

        def _forward(ev: StreamEvent) -> None:
            nonlocal emitted
            if ev.kind in ("thinking", "text_delta", "tool_start", "tool_call"):
                emitted = True
            if on_event is not None:
                on_event(ev)

        remaining = max(1.0, deadline - time.monotonic())
        conn, target = _open_conn(url, min(float(cfg.connect_timeout), remaining))
        try:
            conn.request("POST", target, body=raw_body, headers=headers)
            if conn.sock is not None:
                conn.sock.settimeout(max(1.0, deadline - time.monotonic()))
            resp = conn.getresponse()
            if resp.status >= 400:
                err_text = resp.read(4096).decode("utf-8", errors="replace")
                raise classify_http_error(resp.status, err_text)

            ctype = (resp.getheader("Content-Type") or "").lower()
            if stream and "text/event-stream" in ctype:
                result = adapter.parse_sse_stream(
                    resp,
                    default_model=cfg.model,
                    on_event=_forward if on_event is not None else None,
                    cancel_event=cancel_event,
                    deadline=deadline,
                )
                result.raw_status = resp.status
                return result

            raw_json = resp.read().decode("utf-8", errors="replace")
            try:
                doc = json.loads(raw_json)
            except ValueError as exc:
                raise LLMError(f"模型返回了非法 JSON：{raw_json[:200]}", kind="protocol", retryable=True) from exc
            if not isinstance(doc, dict):
                raise LLMError("模型响应 JSON 顶层不是对象", kind="protocol", retryable=True)
            result = adapter.parse_json_response(doc, default_model=cfg.model)
            result.raw_status = resp.status
            if stream:
                _emit_result_events(result, _forward if on_event is not None else None)
            return result
        except LLMError as exc:
            if not exc.retryable or emitted or attempt >= max_attempts:
                raise
        except (OSError, http.client.HTTPException, TimeoutError) as exc:
            if emitted or attempt >= max_attempts:
                raise LLMError(f"网络传输失败：{exc}", kind="transport", retryable=True) from exc
        finally:
            conn.close()

        wait = backoffs[min(attempt - 1, len(backoffs) - 1)]
        time.sleep(min(wait, max(0.0, deadline - time.monotonic())))

    raise LLMError("模型请求重试次数已用尽", kind="transport", retryable=False)


def complete(
    cfg: LLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    json_mode: bool = False,
    temperature: float | None = None,
    attempts: int = 2,
) -> CompletionResult:
    """发一次非流式模型补全请求。"""
    return _send(
        cfg,
        messages,
        tools=tools,
        stream=False,
        json_mode=json_mode,
        temperature=temperature,
        attempts=attempts,
    )


def stream(
    cfg: LLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    json_mode: bool = False,
    temperature: float | None = None,
    on_event: Callable[[StreamEvent], None] | None = None,
    cancel_event: threading.Event | None = None,
    attempts: int = 2,
) -> CompletionResult:
    """发一次流式模型补全请求并实时触发 ``on_event`` 回调。"""
    return _send(
        cfg,
        messages,
        tools=tools,
        stream=True,
        json_mode=json_mode,
        temperature=temperature,
        on_event=on_event,
        cancel_event=cancel_event,
        attempts=attempts,
    )


def probe_connection(cfg: LLMConfig, *, timeout: float = 20.0) -> dict[str, Any]:
    """发一条最小探活请求校验协议、端点、密钥与模型是否可用。"""
    probe_cfg = LLMConfig(
        api=normalize_api(cfg.api),
        base_url=cfg.base_url,
        model=cfg.model,
        api_key=cfg.api_key,
        provider=cfg.provider,
        thinking="off",
        max_tokens=16,
        timeout=timeout,
        connect_timeout=min(10.0, timeout),
        extra_headers=cfg.extra_headers,
        session_id=cfg.session_id or resolve_session_id({}, cfg.base_url),
    )
    started = time.monotonic()
    try:
        res = complete(probe_cfg, [{"role": "user", "content": "Reply with OK."}], attempts=1)
        return {
            "ok": True,
            "api": probe_cfg.api,
            "model": res.model or probe_cfg.model,
            "ms": int((time.monotonic() - started) * 1000),
            "sample": res.text.strip()[:80],
        }
    except LLMError as exc:
        return {
            "ok": False,
            "api": probe_cfg.api,
            "model": probe_cfg.model,
            "ms": int((time.monotonic() - started) * 1000),
            "kind": exc.kind,
            "status": exc.status,
            "error": str(exc),
        }


test_connection = probe_connection


def resolve_api_key(values: Mapping[str, str], *, api: str, provider: str = "") -> str:
    """按环境变量优先级解析直连 API Key。"""
    direct = os.environ.get("BOOKS_MODEL_API_KEY", "").strip()
    if direct:
        return direct
    key_env = str(values.get("api_key_env") or "").strip()
    if key_env:
        val = os.environ.get(key_env, "").strip()
        if val:
            return val
    norm_api = normalize_api(api)
    prov = str(provider or "").strip().lower()
    if norm_api == ANTHROPIC_API:
        val = os.environ.get("ANTHROPIC_API_KEY", "").strip()
        if val:
            return val
    if prov == "deepseek":
        val = os.environ.get("DEEPSEEK_API_KEY", "").strip()
        if val:
            return val
    if prov == "openrouter":
        val = os.environ.get("OPENROUTER_API_KEY", "").strip()
        if val:
            return val
    if values.get("base_url") or prov in ("openai", "custom", "deepseek", "openrouter"):
        val = os.environ.get("OPENAI_API_KEY", "").strip()
        if val:
            return val
    return ""


def _strip_provider_prefix(model: str, provider: str) -> str:
    clean_model = str(model or "").strip()
    clean_prov = str(provider or "").strip()
    if clean_prov and clean_model.startswith(f"{clean_prov}/"):
        return clean_model.split("/", 1)[1]
    return clean_model


def resolve_from_values(
    values: Mapping[str, str],
    *,
    level: str | None = None,
    timeout: float = 120.0,
) -> LLMConfig | None:
    """根据 ``pimodel`` 风格配置字段解析直连配置；未满足直连条件或指定 ``pi`` 时返回 ``None``。"""
    if os.environ.get("BOOKS_MODEL_BACKEND", "").strip().lower() == "pi":
        return None

    provider = str(values.get("provider") or "").strip()
    prov_lower = provider.lower()
    raw_api = str(values.get("api") or "").strip()
    base_url = str(values.get("base_url") or "").strip()

    if not raw_api and prov_lower in _PROVIDER_DEFAULT_URLS:
        raw_api = _PROVIDER_DEFAULT_URLS[prov_lower][0]
    norm_api = normalize_api(raw_api)
    if norm_api not in SUPPORTED_APIS:
        return None

    api_key = resolve_api_key(values, api=norm_api, provider=provider)
    if not base_url and prov_lower in _PROVIDER_DEFAULT_URLS and _PROVIDER_DEFAULT_URLS[prov_lower][0] == norm_api:
        base_url = _PROVIDER_DEFAULT_URLS[prov_lower][1]

    explicit_direct = (
        bool(base_url) or norm_api == ANTHROPIC_API or bool(os.environ.get("BOOKS_MODEL_API_KEY", "").strip())
    )
    if not explicit_direct:
        return None

    if norm_api == ANTHROPIC_API and not base_url:
        base_url = DEFAULT_ANTHROPIC_BASE_URL
    if norm_api == OPENAI_API and not base_url:
        base_url = DEFAULT_OPENAI_BASE_URL

    model_id = _strip_provider_prefix(str(values.get("model") or ""), provider)
    if not model_id:
        return None

    thinking = str(level if level is not None else values.get("thinking") or "").strip().lower()
    return LLMConfig(
        api=norm_api,
        base_url=base_url,
        model=model_id,
        api_key=api_key,
        provider=provider or ("anthropic" if norm_api == ANTHROPIC_API else "openai"),
        thinking=thinking,
        timeout=timeout,
        session_id=resolve_session_id(values, base_url),
    )


def resolve_from_workspace(
    root: str | os.PathLike[str],
    *,
    section: str | None = None,
    level: str | None = None,
    timeout: float = 120.0,
) -> LLMConfig | None:
    """读取工作区 ``books.toml`` 的 ``[model]``（及可选子表覆盖）构造直连配置。"""
    manifest = Path(root) / "books.toml"
    table: dict[str, Any] = {}
    if manifest.is_file():
        try:
            with manifest.open("rb") as fh:
                doc = tomllib.load(fh)
            raw_table = doc.get("model")
            if isinstance(raw_table, dict):
                table = dict(raw_table)
        except (OSError, tomllib.TOMLDecodeError):
            table = {}

    merged: dict[str, str] = {}
    for field in ("provider", "model", "thinking", "base_url", "api_key_env", "api", "session_id"):
        val = table.get(field)
        if val is not None and not isinstance(val, dict):
            merged[field] = str(val).strip()

    if section and isinstance(table.get(section), dict):
        sub = table[section]
        for field in ("provider", "model", "thinking", "base_url", "api_key_env", "api", "session_id"):
            val = sub.get(field)
            if val is not None and str(val).strip():
                merged[field] = str(val).strip()

    env_map = {
        "provider": "BOOKS_MODEL_PROVIDER",
        "model": "BOOKS_MODEL",
        "thinking": "BOOKS_THINKING",
        "base_url": "BOOKS_BASE_URL",
        "api_key_env": "BOOKS_API_KEY_ENV",
        "api": "BOOKS_MODEL_API",
        "session_id": "BOOKS_MODEL_SESSION_ID",
    }
    for field, env_name in env_map.items():
        env_val = os.environ.get(env_name, "").strip()
        if env_val:
            merged[field] = env_val

    return resolve_from_values(merged, level=level, timeout=timeout)
