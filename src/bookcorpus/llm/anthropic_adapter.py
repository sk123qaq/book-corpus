"""Anthropic Messages API 原生协议适配器（含 tool_use、thinking 与 SSE 流式解析）。"""

from __future__ import annotations

import json
import threading
import time
from collections.abc import Callable
from typing import Any

from .types import (
    ANTHROPIC_VERSION,
    DEFAULT_ANTHROPIC_BASE_URL,
    THINKING_BUDGETS,
    CompletionResult,
    LLMConfig,
    LLMError,
    StreamEvent,
    ToolCall,
)


def messages_url(base_url: str) -> str:
    """将 ``base_url`` 规范化为 Anthropic ``/v1/messages`` 完整端点。"""
    base = str(base_url or "").strip().rstrip("/")
    if not base:
        return f"{DEFAULT_ANTHROPIC_BASE_URL}/v1/messages"
    if base.endswith("/messages"):
        return base
    if base.endswith("/v1"):
        return f"{base}/messages"
    return f"{base}/v1/messages"


def convert_tools(tools: list[dict[str, Any]] | None) -> list[dict[str, Any]]:
    """把 OpenAI 或 Anthropic 格式的工具定义统一转换为 Anthropic ``tools`` 结构。"""
    if not tools:
        return []
    converted: list[dict[str, Any]] = []
    for item in tools:
        if not isinstance(item, dict):
            continue
        if item.get("type") == "function" and isinstance(item.get("function"), dict):
            fn = item["function"]
            converted.append(
                {
                    "name": str(fn.get("name") or ""),
                    "description": str(fn.get("description") or ""),
                    "input_schema": dict(fn.get("parameters") or {"type": "object", "properties": {}}),
                }
            )
            continue
        if "input_schema" in item:
            converted.append(dict(item))
    return converted


def _parse_json_dict(raw: Any) -> dict[str, Any]:
    if isinstance(raw, dict):
        return dict(raw)
    if isinstance(raw, str):
        try:
            loaded = json.loads(raw or "{}")
        except ValueError:
            return {}
        return loaded if isinstance(loaded, dict) else {}
    return {}


def _to_blocks(content: Any) -> list[dict[str, Any]]:
    if isinstance(content, list):
        blocks: list[dict[str, Any]] = []
        for item in content:
            if isinstance(item, dict):
                blocks.append(dict(item))
            elif isinstance(item, str) and item:
                blocks.append({"type": "text", "text": item})
        return blocks
    text = "" if content is None else str(content)
    return [{"type": "text", "text": text}] if text else []


def convert_messages(messages: list[dict[str, Any]]) -> tuple[str, list[dict[str, Any]]]:
    """将通用消息列表转换为 Anthropic ``(system_text, messages)`` 并保证角色严格交替。"""
    system_parts: list[str] = []
    normalized: list[dict[str, Any]] = []

    def append_turn(role: str, blocks: list[dict[str, Any]]) -> None:
        if not blocks:
            return
        if normalized and normalized[-1]["role"] == role:
            normalized[-1]["content"].extend(blocks)
            return
        normalized.append({"role": role, "content": blocks})

    for msg in messages:
        if not isinstance(msg, dict):
            continue
        role = str(msg.get("role") or "user").strip().lower()
        if role == "system":
            text = msg.get("content")
            if isinstance(text, list):
                joined = "\n".join(str(b.get("text") or "") for b in text if isinstance(b, dict)).strip()
            else:
                joined = str(text or "").strip()
            if joined:
                system_parts.append(joined)
            continue

        if role == "tool":
            raw_content = msg.get("content")
            content_val = (
                raw_content if isinstance(raw_content, (str, list)) else json.dumps(raw_content, ensure_ascii=False)
            )
            append_turn(
                "user",
                [
                    {
                        "type": "tool_result",
                        "tool_use_id": str(msg.get("tool_call_id") or msg.get("tool_use_id") or ""),
                        "content": content_val or "",
                    }
                ],
            )
            continue

        if role == "assistant":
            blocks = _to_blocks(msg.get("content"))
            raw_tcs = msg.get("tool_calls")
            if isinstance(raw_tcs, list):
                for idx, tc in enumerate(raw_tcs):
                    if not isinstance(tc, dict):
                        continue
                    raw_fn = tc.get("function")
                    fn: dict[str, Any] = raw_fn if isinstance(raw_fn, dict) else {}
                    name = str(fn.get("name") or tc.get("name") or "")
                    raw_args = fn.get("arguments") if fn else tc.get("input")
                    blocks.append(
                        {
                            "type": "tool_use",
                            "id": str(tc.get("id") or f"toolu_{idx}"),
                            "name": name,
                            "input": _parse_json_dict(raw_args),
                        }
                    )
            append_turn("assistant", blocks)
            continue

        blocks = _to_blocks(msg.get("content"))
        if not blocks:
            blocks = [{"type": "text", "text": " "}]
        append_turn("user", blocks)

    return "\n\n".join(system_parts), normalized


def build_request(
    cfg: LLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    stream: bool = False,
    json_mode: bool = False,
    temperature: float | None = None,
) -> tuple[str, dict[str, str], dict[str, Any]]:
    """构造 Anthropic Messages API 的 ``(url, headers, body)``。"""
    del json_mode  # Anthropic 不接收 response_format，由 prompt 约束 JSON。
    url = messages_url(cfg.base_url)
    headers: dict[str, str] = {
        "Content-Type": "application/json",
        "anthropic-version": ANTHROPIC_VERSION,
        "Accept": "text/event-stream" if stream else "application/json",
    }
    if cfg.api_key:
        headers["x-api-key"] = cfg.api_key
    for key, val in cfg.extra_headers.items():
        headers[key] = val
    if cfg.session_id:
        headers["x-opencode-session"] = cfg.session_id

    system_text, anthropic_msgs = convert_messages(messages)
    max_tokens = max(1024, int(cfg.max_tokens or 8192))
    body: dict[str, Any] = {
        "model": cfg.model,
        "messages": anthropic_msgs,
        "max_tokens": max_tokens,
    }
    if system_text:
        body["system"] = system_text
    if stream:
        body["stream"] = True

    level = str(cfg.thinking or "").strip().lower()
    budget = THINKING_BUDGETS.get(level)
    if budget is not None:
        body["thinking"] = {"type": "enabled", "budget_tokens": budget}
        if body["max_tokens"] <= budget:
            body["max_tokens"] = budget + 1024
    elif temperature is not None:
        body["temperature"] = temperature

    converted_tools = convert_tools(tools)
    if converted_tools:
        body["tools"] = converted_tools
    return url, headers, body


def _normalize_usage(raw: dict[str, Any] | None) -> dict[str, int]:
    if not isinstance(raw, dict):
        return {}
    inp = int(raw.get("input_tokens") or 0)
    out = int(raw.get("output_tokens") or 0)
    cache_read = int(raw.get("cache_read_input_tokens") or 0)
    cache_write = int(raw.get("cache_creation_input_tokens") or 0)
    return {
        "input": inp,
        "output": out,
        "cache_read": cache_read,
        "cache_write": cache_write,
        "total": inp + out + cache_read + cache_write,
    }


def parse_json_response(doc: dict[str, Any], *, default_model: str = "") -> CompletionResult:
    """解析非流式 Anthropic Messages JSON 响应。"""
    if doc.get("type") == "error" or isinstance(doc.get("error"), dict):
        raw_err = doc.get("error")
        err: dict[str, Any] = raw_err if isinstance(raw_err, dict) else doc
        err_type = str(err.get("type") or "")
        kind = "overloaded" if err_type == "overloaded_error" else "bad_request"
        raise LLMError(str(err.get("message") or err), kind=kind, retryable=kind == "overloaded")

    text_parts: list[str] = []
    thinking_parts: list[str] = []
    tool_calls: list[ToolCall] = []
    for block in doc.get("content") or []:
        if not isinstance(block, dict):
            continue
        btype = block.get("type")
        if btype == "text":
            text_parts.append(str(block.get("text") or ""))
        elif btype == "thinking":
            thinking_parts.append(str(block.get("thinking") or ""))
        elif btype == "tool_use":
            raw_input = block.get("input")
            args_str = json.dumps(raw_input if isinstance(raw_input, dict) else {}, ensure_ascii=False)
            tool_calls.append(
                ToolCall(
                    id=str(block.get("id") or f"toolu_{len(tool_calls)}"),
                    name=str(block.get("name") or ""),
                    arguments=args_str,
                )
            )
    return CompletionResult(
        text="".join(text_parts),
        thinking="".join(thinking_parts),
        tool_calls=tool_calls,
        usage=_normalize_usage(doc.get("usage")),
        stop_reason=str(doc.get("stop_reason") or ""),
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
    """解析 Anthropic Messages SSE 响应流。"""
    text_parts: list[str] = []
    thinking_parts: list[str] = []
    raw_lines: list[str] = []
    blocks: dict[int, dict[str, Any]] = {}
    tool_calls: list[ToolCall] = []
    usage_raw: dict[str, Any] = {}
    stop_reason = ""
    model = default_model
    current_event = ""

    def _snapshot() -> CompletionResult:
        return CompletionResult(
            text="".join(text_parts),
            thinking="".join(thinking_parts),
            usage=_normalize_usage(usage_raw),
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
        if not line:
            current_event = ""
            continue
        if line.startswith(":"):
            continue
        if line.startswith("event:"):
            current_event = line[6:].strip()
            continue
        if not line.startswith("data:"):
            continue
        data_str = line[5:].lstrip()
        if data_str == "[DONE]":
            break
        raw_lines.append(data_str)
        try:
            payload = json.loads(data_str)
        except ValueError:
            continue
        if not isinstance(payload, dict):
            continue

        ev_type = str(payload.get("type") or current_event)
        if ev_type == "error":
            raw_err = payload.get("error")
            err = raw_err if isinstance(raw_err, dict) else payload
            err_type = str(err.get("type") or "")
            retryable = err_type in ("overloaded_error", "rate_limit_error", "api_error")
            kind = (
                "overloaded"
                if err_type == "overloaded_error"
                else "rate_limited"
                if err_type == "rate_limit_error"
                else "protocol"
            )
            raise LLMError(str(err.get("message") or err), kind=kind, retryable=retryable)

        if ev_type == "message_start":
            msg = payload.get("message")
            if isinstance(msg, dict):
                if msg.get("model"):
                    model = str(msg["model"])
                if isinstance(msg.get("usage"), dict):
                    usage_raw.update(msg["usage"])
        elif ev_type == "content_block_start":
            idx = int(payload.get("index") or 0)
            block = payload.get("content_block")
            if isinstance(block, dict):
                btype = str(block.get("type") or "")
                entry: dict[str, Any] = {
                    "type": btype,
                    "id": str(block.get("id") or f"toolu_{idx}"),
                    "name": str(block.get("name") or ""),
                    "input": block.get("input") if isinstance(block.get("input"), dict) else {},
                    "json_parts": [],
                }
                blocks[idx] = entry
                if btype == "tool_use" and on_event is not None:
                    on_event(
                        StreamEvent(
                            kind="tool_start",
                            tool_call=ToolCall(id=entry["id"], name=entry["name"]),
                        )
                    )
        elif ev_type == "content_block_delta":
            idx = int(payload.get("index") or 0)
            delta = payload.get("delta")
            if not isinstance(delta, dict):
                continue
            dtype = str(delta.get("type") or "")
            if dtype == "text_delta":
                txt = str(delta.get("text") or "")
                if txt:
                    text_parts.append(txt)
                    if on_event is not None:
                        on_event(StreamEvent(kind="text_delta", text=txt))
            elif dtype == "thinking_delta":
                reas = str(delta.get("thinking") or "")
                if reas:
                    thinking_parts.append(reas)
                    if on_event is not None:
                        on_event(StreamEvent(kind="thinking", text=reas))
            elif dtype == "input_json_delta":
                partial_json = str(delta.get("partial_json") or "")
                if idx in blocks:
                    blocks[idx]["json_parts"].append(partial_json)
        elif ev_type == "content_block_stop":
            idx = int(payload.get("index") or 0)
            entry_opt = blocks.get(idx)
            if entry_opt is not None and entry_opt["type"] == "tool_use":
                raw_args = "".join(entry_opt["json_parts"]).strip()
                if not raw_args:
                    raw_args = json.dumps(entry_opt["input"], ensure_ascii=False)
                tc = ToolCall(id=entry_opt["id"], name=entry_opt["name"], arguments=raw_args)
                tool_calls.append(tc)
                if on_event is not None:
                    on_event(StreamEvent(kind="tool_call", tool_call=tc))
        elif ev_type == "message_delta":
            delta = payload.get("delta")
            if isinstance(delta, dict) and delta.get("stop_reason"):
                stop_reason = str(delta["stop_reason"])
            if isinstance(payload.get("usage"), dict):
                usage_raw.update(payload["usage"])
                if on_event is not None:
                    on_event(StreamEvent(kind="usage", usage=_normalize_usage(usage_raw)))
        elif ev_type == "message_stop":
            break

    usage = _normalize_usage(usage_raw)
    if on_event is not None:
        on_event(StreamEvent(kind="done", stop_reason=stop_reason, usage=usage or None))

    return CompletionResult(
        text="".join(text_parts),
        thinking="".join(thinking_parts),
        tool_calls=tool_calls,
        usage=usage,
        stop_reason=stop_reason,
        model=model,
        raw_stream="\n".join(raw_lines),
    )
