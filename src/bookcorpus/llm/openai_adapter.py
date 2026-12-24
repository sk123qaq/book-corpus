"""OpenAI Chat Completions 协议适配器。"""

from __future__ import annotations

import json
import threading
import time
from collections.abc import Callable
from typing import Any

from .types import DEFAULT_OPENAI_BASE_URL, CompletionResult, LLMConfig, LLMError, StreamEvent, ToolCall


def chat_url(base_url: str) -> str:
    """将 ``base_url`` 规范化为 ``/chat/completions`` 完整端点。"""
    base = str(base_url or "").strip().rstrip("/")
    if not base:
        return f"{DEFAULT_OPENAI_BASE_URL}/chat/completions"
    if base.endswith("/chat/completions"):
        return base
    return f"{base}/chat/completions"


def build_request(
    cfg: LLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    stream: bool = False,
    json_mode: bool = False,
    temperature: float | None = None,
) -> tuple[str, dict[str, str], dict[str, Any]]:
    """构造 OpenAI Chat Completions 的 ``(url, headers, body)``。"""
    url = chat_url(cfg.base_url)
    headers: dict[str, str] = {
        "Content-Type": "application/json",
        "Accept": "text/event-stream" if stream else "application/json",
    }
    if cfg.api_key:
        headers["Authorization"] = f"Bearer {cfg.api_key}"
    for key, val in cfg.extra_headers.items():
        headers[key] = val
    if cfg.session_id:
        headers["x-opencode-session"] = cfg.session_id

    body: dict[str, Any] = {
        "model": cfg.model,
        "messages": messages,
    }
    if cfg.max_tokens > 0:
        body["max_tokens"] = int(cfg.max_tokens)
    if stream:
        body["stream"] = True
        body["stream_options"] = {"include_usage": True}
    if json_mode:
        body["response_format"] = {"type": "json_object"}
    if temperature is not None:
        body["temperature"] = temperature
    level = str(cfg.thinking or "").strip().lower()
    if level and level != "off":
        body["reasoning_effort"] = level
    if tools:
        body["tools"] = tools
        body["tool_choice"] = "auto"
    return url, headers, body


def _normalize_usage(raw: dict[str, Any] | None) -> dict[str, int]:
    if not isinstance(raw, dict):
        return {}
    details = raw.get("prompt_tokens_details")
    cached = int(details.get("cached_tokens") or 0) if isinstance(details, dict) else 0
    prompt_tokens = int(raw.get("prompt_tokens") or 0)
    completion_tokens = int(raw.get("completion_tokens") or 0)
    total_tokens = int(raw.get("total_tokens") or (prompt_tokens + completion_tokens))
    return {
        "input": max(0, prompt_tokens - cached),
        "output": completion_tokens,
        "cache_read": cached,
        "cache_write": 0,
        "total": total_tokens,
    }


def parse_json_response(doc: dict[str, Any], *, default_model: str = "") -> CompletionResult:
    """解析非流式 OpenAI Chat Completions JSON 响应。"""
    if isinstance(doc.get("error"), dict):
        err = doc["error"]
        raise LLMError(str(err.get("message") or err), kind="bad_request")
    choices = doc.get("choices") or []
    text = ""
    thinking = ""
    stop_reason = ""
    tool_calls: list[ToolCall] = []
    if isinstance(choices, list) and choices and isinstance(choices[0], dict):
        choice = choices[0]
        stop_reason = str(choice.get("finish_reason") or "")
        raw_msg = choice.get("message")
        msg: dict[str, Any] = raw_msg if isinstance(raw_msg, dict) else {}
        text = str(msg.get("content") or "")
        thinking = str(msg.get("reasoning_content") or msg.get("reasoning") or "")
        raw_tcs = msg.get("tool_calls")
        if isinstance(raw_tcs, list):
            for idx, tc in enumerate(raw_tcs):
                if not isinstance(tc, dict):
                    continue
                raw_fn = tc.get("function")
                fn: dict[str, Any] = raw_fn if isinstance(raw_fn, dict) else {}
                tool_calls.append(
                    ToolCall(
                        id=str(tc.get("id") or f"call_{idx}"),
                        name=str(fn.get("name") or ""),
                        arguments=str(fn.get("arguments") or "{}"),
                    )
                )
    return CompletionResult(
        text=text,
        thinking=thinking,
        tool_calls=tool_calls,
        usage=_normalize_usage(doc.get("usage")),
        stop_reason=stop_reason,
        model=str(doc.get("model") or default_model),
    )


def parse_sse_stream(
    resp: Any,
    *,
    default_model: str = "",
    on_event: Callable[[StreamEvent], None] | None = None,
    cancel_event: threading.Event | None = None,
    deadline: float | None = None,
) -> CompletionResult:
    """解析 OpenAI Chat Completions SSE 响应流。"""
    content_parts: list[str] = []
    thinking_parts: list[str] = []
    raw_lines: list[str] = []
    tool_slots: dict[int, dict[str, str]] = {}
    usage: dict[str, int] = {}
    stop_reason = ""
    model = default_model

    def _snapshot() -> CompletionResult:
        return CompletionResult(
            text="".join(content_parts),
            thinking="".join(thinking_parts),
            usage=dict(usage),
            stop_reason=stop_reason,
            model=model,
            raw_stream="\n".join(raw_lines),
        )

    while True:
        if cancel_event is not None and cancel_event.is_set():
            raise LLMError("已暂停", kind="paused", partial_result=_snapshot())
        if deadline is not None and time.monotonic() >= deadline:
            raise LLMError("等待模型流式输出超时", kind="transport", retryable=True, partial_result=_snapshot())
        raw_line = resp.readline()
        if not raw_line:
            break
        line = raw_line.decode("utf-8", errors="replace").rstrip("\r\n")
        if not line or line.startswith(":") or not line.startswith("data:"):
            continue
        data_str = line[5:].lstrip()
        if data_str == "[DONE]":
            break
        raw_lines.append(data_str)
        try:
            chunk = json.loads(data_str)
        except ValueError:
            continue
        if not isinstance(chunk, dict):
            continue
        if isinstance(chunk.get("error"), dict):
            err = chunk["error"]
            raise LLMError(str(err.get("message") or err), kind="protocol", retryable=True)
        if chunk.get("model"):
            model = str(chunk["model"])
        if isinstance(chunk.get("usage"), dict):
            usage = _normalize_usage(chunk["usage"])
            if on_event is not None:
                on_event(StreamEvent(kind="usage", usage=usage))
        choices = chunk.get("choices")
        if not isinstance(choices, list) or not choices or not isinstance(choices[0], dict):
            continue
        choice = choices[0]
        if choice.get("finish_reason"):
            stop_reason = str(choice["finish_reason"])
        delta = choice.get("delta")
        if not isinstance(delta, dict):
            continue
        reas = delta.get("reasoning_content") or delta.get("reasoning")
        if isinstance(reas, str) and reas:
            thinking_parts.append(reas)
            if on_event is not None:
                on_event(StreamEvent(kind="thinking", text=reas))
        txt = delta.get("content")
        if isinstance(txt, str) and txt:
            content_parts.append(txt)
            if on_event is not None:
                on_event(StreamEvent(kind="text_delta", text=txt))
        tcs = delta.get("tool_calls")
        if isinstance(tcs, list):
            for tc in tcs:
                if not isinstance(tc, dict):
                    continue
                idx = int(tc["index"]) if tc.get("index") is not None else 0
                slot = tool_slots.setdefault(idx, {"id": "", "name": "", "arguments": ""})
                if tc.get("id"):
                    slot["id"] = str(tc["id"])
                fn = tc.get("function")
                if isinstance(fn, dict):
                    if fn.get("name"):
                        was_empty = not slot["name"]
                        slot["name"] += str(fn["name"])
                        if was_empty and on_event is not None:
                            on_event(
                                StreamEvent(
                                    kind="tool_start",
                                    tool_call=ToolCall(id=slot["id"] or f"call_{idx}", name=slot["name"]),
                                )
                            )
                    if fn.get("arguments"):
                        slot["arguments"] += str(fn["arguments"])

    tool_calls: list[ToolCall] = []
    for idx in sorted(tool_slots):
        slot = tool_slots[idx]
        tc_obj = ToolCall(
            id=slot["id"] or f"call_{idx}",
            name=slot["name"],
            arguments=slot["arguments"] or "{}",
        )
        tool_calls.append(tc_obj)
        if on_event is not None:
            on_event(StreamEvent(kind="tool_call", tool_call=tc_obj))

    if on_event is not None:
        on_event(StreamEvent(kind="done", stop_reason=stop_reason, usage=usage or None))

    return CompletionResult(
        text="".join(content_parts),
        thinking="".join(thinking_parts),
        tool_calls=tool_calls,
        usage=usage,
        stop_reason=stop_reason,
        model=model,
        raw_stream="\n".join(raw_lines),
    )
