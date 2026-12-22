"""统一 AI 直连层（OpenAI 兼容 + Anthropic 原生）及四大接入点端到端测试。"""

from __future__ import annotations

import json
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

import pytest

from bookcorpus import pimodel, preflight
from bookcorpus.llm import (
    ANTHROPIC_API,
    ANTHROPIC_VERSION,
    OPENAI_API,
    LLMConfig,
    LLMError,
    StreamEvent,
    anthropic_adapter,
    complete,
    probe_connection,
    stream,
)
from bookcorpus.reading.model import ModelClient

REPO = Path(__file__).resolve().parents[1]


def _oa_sse(obj: dict[str, Any]) -> str:
    return f"data: {json.dumps(obj, ensure_ascii=False)}\n\n"


def _ant_sse(event: str, obj: dict[str, Any]) -> str:
    return f"event: {event}\ndata: {json.dumps(obj, ensure_ascii=False)}\n\n"


class _MockServer:
    def __init__(self, handler: Any) -> None:
        self.requests: list[dict[str, Any]] = []
        outer = self

        class _Handler(BaseHTTPRequestHandler):
            def do_POST(self) -> None:
                length = int(self.headers.get("Content-Length") or 0)
                raw_body = self.rfile.read(length).decode("utf-8", errors="replace")
                try:
                    parsed = json.loads(raw_body) if raw_body else {}
                except ValueError:
                    parsed = {"_raw": raw_body}
                req = {
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": parsed,
                    "index": len(outer.requests),
                }
                outer.requests.append(req)
                status, ctype, payload = handler(req)
                self.send_response(status)
                self.send_header("Content-Type", ctype)
                if isinstance(payload, list):
                    self.end_headers()
                    for chunk in payload:
                        self.wfile.write(chunk.encode("utf-8"))
                        self.wfile.flush()
                else:
                    raw = payload.encode("utf-8") if isinstance(payload, str) else payload
                    self.send_header("Content-Length", str(len(raw)))
                    self.end_headers()
                    self.wfile.write(raw)

            def log_message(self, fmt: str, *args: Any) -> None:
                return

        self._httpd = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
        self._thread = threading.Thread(target=self._httpd.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)
        self._thread.start()
        self.url = f"http://127.0.0.1:{self._httpd.server_address[1]}"

    def close(self) -> None:
        self._httpd.shutdown()
        self._httpd.server_close()


def test_openai_json_sse_and_retry_behavior():
    calls = {"n": 0}

    def handler(req: dict[str, Any]) -> tuple[int, str, str | list[str]]:
        assert req["path"] == "/v1/chat/completions"
        assert req["headers"].get("authorization") == "Bearer sk-oa"
        calls["n"] += 1
        if req["body"].get("stream"):
            tc_part1 = {"index": 0, "id": "c1", "function": {"name": "book_grep", "arguments": '{"pattern":'}}
            tc_part2 = {"index": 0, "function": {"arguments": '"阿Q"}'}}
            sse = [
                _oa_sse({"model": "gpt-x", "choices": [{"delta": {"reasoning_content": "想一想"}}]}),
                _oa_sse({"choices": [{"delta": {"content": "你好"}}]}),
                _oa_sse({"choices": [{"delta": {"content": "世界", "tool_calls": [tc_part1]}}]}),
                _oa_sse(
                    {
                        "choices": [{"delta": {"tool_calls": [tc_part2]}, "finish_reason": "tool_calls"}],
                        "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15},
                    }
                ),
                "data: [DONE]\n\n",
            ]
            return 200, "text/event-stream; charset=utf-8", sse
        if calls["n"] == 1:
            return 429, "application/json", json.dumps({"error": {"message": "rate limit"}})
        return (
            200,
            "application/json",
            json.dumps(
                {
                    "model": "gpt-x",
                    "choices": [{"finish_reason": "stop", "message": {"content": "OK"}}],
                    "usage": {"prompt_tokens": 3, "completion_tokens": 2, "total_tokens": 5},
                }
            ),
        )

    srv = _MockServer(handler)
    try:
        cfg = LLMConfig(api=OPENAI_API, base_url=f"{srv.url}/v1", model="gpt-x", api_key="sk-oa", thinking="low")
        res = complete(cfg, [{"role": "user", "content": "hi"}], attempts=2)
        assert res.text == "OK"
        assert len(srv.requests) == 2

        events: list[StreamEvent] = []
        sres = stream(cfg, [{"role": "user", "content": "hi"}], on_event=events.append)
        assert sres.thinking == "想一想"
        assert sres.text == "你好世界"
        assert len(sres.tool_calls) == 1
        assert sres.tool_calls[0].name == "book_grep"
        assert sres.tool_calls[0].parsed_args() == {"pattern": "阿Q"}
        assert any(ev.kind == "tool_start" for ev in events)
        assert any(ev.kind == "done" and ev.stop_reason == "tool_calls" for ev in events)
    finally:
        srv.close()

    def auth_fail(_req: dict[str, Any]) -> tuple[int, str, str]:
        return 401, "application/json", json.dumps({"error": {"message": "bad key"}})

    srv2 = _MockServer(auth_fail)
    try:
        cfg2 = LLMConfig(api=OPENAI_API, base_url=srv2.url, model="gpt-x", api_key="bad")
        with pytest.raises(LLMError) as exc_info:
            complete(cfg2, [{"role": "user", "content": "hi"}], attempts=3)
        assert exc_info.value.kind == "auth"
        assert exc_info.value.retryable is False
        assert len(srv2.requests) == 1
    finally:
        srv2.close()


def test_anthropic_url_message_conversion_and_thinking_budget():
    assert anthropic_adapter.messages_url("") == "https://api.anthropic.com/v1/messages"
    assert anthropic_adapter.messages_url("https://proxy.example.com") == "https://proxy.example.com/v1/messages"
    assert anthropic_adapter.messages_url("https://proxy.example.com/v1") == "https://proxy.example.com/v1/messages"
    assert (
        anthropic_adapter.messages_url("https://proxy.example.com/v1/messages")
        == "https://proxy.example.com/v1/messages"
    )

    msgs = [
        {"role": "system", "content": "系统规则"},
        {"role": "user", "content": "第一句"},
        {"role": "user", "content": "第二句"},
        {
            "role": "assistant",
            "content": "我来查一下",
            "tool_calls": [
                {"id": "tc_1", "type": "function", "function": {"name": "book_grep", "arguments": '{"pattern":"阿Q"}'}}
            ],
        },
        {"role": "tool", "tool_call_id": "tc_1", "content": "L1: 阿Q正传"},
        {"role": "tool", "tool_call_id": "tc_2", "content": "L2: 赵太爷"},
    ]
    sys_text, converted = anthropic_adapter.convert_messages(msgs)
    assert sys_text == "系统规则"
    assert [m["role"] for m in converted] == ["user", "assistant", "user"]
    assert len(converted[0]["content"]) == 2
    assert converted[1]["content"][1]["type"] == "tool_use"
    assert converted[1]["content"][1]["input"] == {"pattern": "阿Q"}
    assert [b["type"] for b in converted[2]["content"]] == ["tool_result", "tool_result"]

    cfg = LLMConfig(
        api=ANTHROPIC_API,
        base_url="https://api.anthropic.com",
        model="claude-sonnet-4-20250514",
        api_key="sk-ant",
        thinking="high",
        max_tokens=2048,
    )
    url, headers, body = anthropic_adapter.build_request(cfg, msgs, temperature=0.3)
    assert url == "https://api.anthropic.com/v1/messages"
    assert headers["x-api-key"] == "sk-ant"
    assert headers["anthropic-version"] == ANTHROPIC_VERSION
    assert body["thinking"] == {"type": "enabled", "budget_tokens": 8192}
    assert body["max_tokens"] > 8192
    assert "temperature" not in body


def test_anthropic_json_sse_and_529_retry():
    calls = {"n": 0}

    def handler(req: dict[str, Any]) -> tuple[int, str, str | list[str]]:
        assert req["path"] == "/v1/messages"
        assert req["headers"].get("x-api-key") == "sk-ant-1"
        assert req["headers"].get("anthropic-version") == ANTHROPIC_VERSION
        calls["n"] += 1
        if req["body"].get("stream"):
            sse = [
                _ant_sse(
                    "message_start",
                    {"type": "message_start", "message": {"model": "claude-x", "usage": {"input_tokens": 12}}},
                ),
                _ant_sse(
                    "content_block_start",
                    {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}},
                ),
                _ant_sse(
                    "content_block_delta",
                    {
                        "type": "content_block_delta",
                        "index": 0,
                        "delta": {"type": "thinking_delta", "thinking": "先查原文"},
                    },
                ),
                _ant_sse("content_block_stop", {"type": "content_block_stop", "index": 0}),
                _ant_sse(
                    "content_block_start",
                    {"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}},
                ),
                _ant_sse(
                    "content_block_delta",
                    {"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": "答案"}},
                ),
                _ant_sse("content_block_stop", {"type": "content_block_stop", "index": 1}),
                _ant_sse(
                    "content_block_start",
                    {
                        "type": "content_block_start",
                        "index": 2,
                        "content_block": {"type": "tool_use", "id": "toolu_9", "name": "read", "input": {}},
                    },
                ),
                _ant_sse(
                    "content_block_delta",
                    {
                        "type": "content_block_delta",
                        "index": 2,
                        "delta": {"type": "input_json_delta", "partial_json": '{"path":"01.md"}'},
                    },
                ),
                _ant_sse("content_block_stop", {"type": "content_block_stop", "index": 2}),
                _ant_sse(
                    "message_delta",
                    {"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 19}},
                ),
                _ant_sse("message_stop", {"type": "message_stop"}),
            ]
            return 200, "text/event-stream", sse
        if calls["n"] == 1:
            err_doc = {"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}
            return 529, "application/json", json.dumps(err_doc)
        return (
            200,
            "application/json",
            json.dumps(
                {
                    "model": "claude-x",
                    "stop_reason": "end_turn",
                    "content": [
                        {"type": "thinking", "thinking": "思考"},
                        {"type": "text", "text": "完成"},
                    ],
                    "usage": {"input_tokens": 5, "output_tokens": 7},
                }
            ),
        )

    srv = _MockServer(handler)
    try:
        cfg = LLMConfig(api=ANTHROPIC_API, base_url=srv.url, model="claude-x", api_key="sk-ant-1", thinking="low")
        res = complete(cfg, [{"role": "user", "content": "hi"}], attempts=2)
        assert res.text == "完成"
        assert res.thinking == "思考"
        assert len(srv.requests) == 2

        events: list[StreamEvent] = []
        sres = stream(cfg, [{"role": "user", "content": "hi"}], on_event=events.append)
        assert sres.thinking == "先查原文"
        assert sres.text == "答案"
        assert sres.stop_reason == "tool_use"
        assert sres.usage["input"] == 12
        assert sres.usage["output"] == 19
        assert len(sres.tool_calls) == 1
        assert sres.tool_calls[0].id == "toolu_9"
        assert sres.tool_calls[0].parsed_args() == {"path": "01.md"}
        assert any(ev.kind == "tool_call" for ev in events)
    finally:
        srv.close()


def test_probe_connection_for_openai_and_anthropic():
    def ok_handler(req: dict[str, Any]) -> tuple[int, str, str]:
        if req["path"] == "/v1/messages":
            return (
                200,
                "application/json",
                json.dumps(
                    {"model": "claude-test", "stop_reason": "end_turn", "content": [{"type": "text", "text": "OK"}]}
                ),
            )
        return 404, "application/json", json.dumps({"error": {"message": "model not found"}})

    srv = _MockServer(ok_handler)
    try:
        ok = probe_connection(LLMConfig(api=ANTHROPIC_API, base_url=srv.url, model="claude-test", api_key="k"))
        assert ok["ok"] is True
        assert ok["sample"] == "OK"

        bad = probe_connection(LLMConfig(api=OPENAI_API, base_url=f"{srv.url}/v1", model="missing", api_key="k"))
        assert bad["ok"] is False
        assert bad["kind"] == "not_found"
        assert bad["status"] == 404
    finally:
        srv.close()


def test_pimodel_and_preflight_direct_without_pi(tmp_path, monkeypatch):
    def handler(req: dict[str, Any]) -> tuple[int, str, str]:
        if req["path"] == "/v1/messages":
            return (
                200,
                "application/json",
                json.dumps({"stop_reason": "end_turn", "content": [{"type": "text", "text": "anthropic-ok"}]}),
            )
        return (
            200,
            "application/json",
            json.dumps({"choices": [{"finish_reason": "stop", "message": {"content": "openai-ok"}}]}),
        )

    srv = _MockServer(handler)
    try:
        ws = tmp_path / "ws"
        ws.mkdir()
        (ws / "books.toml").write_text('schema = 2\ntool = "test"\n', encoding="utf-8")
        monkeypatch.setenv("PATH", "")
        monkeypatch.setenv("PI_BIN", "nonexistent-pi-binary")
        monkeypatch.setenv("DIRECT_KEY", "sk-direct")

        pimodel.save(
            str(ws),
            {
                "api": ANTHROPIC_API,
                "provider": "anthropic",
                "model": "claude-test",
                "base_url": srv.url,
                "api_key_env": "DIRECT_KEY",
            },
        )
        status = preflight.check("books.model", str(ws))
        assert status.state == preflight.OK
        assert "anthropic-messages" in status.detail
        res = pimodel.run(pimodel.load(str(ws))["values"], "hello")
        assert res["ok"] is True
        assert res["text"] == "anthropic-ok"
        assert res["backend"] == "direct"

        pimodel.save(
            str(ws),
            {
                "api": OPENAI_API,
                "provider": "openai",
                "model": "gpt-test",
                "base_url": f"{srv.url}/v1",
                "api_key_env": "DIRECT_KEY",
            },
        )
        status2 = preflight.check("books.model", str(ws))
        assert status2.state == preflight.OK
        res2 = pimodel.run(pimodel.load(str(ws))["values"], "hello")
        assert res2["ok"] is True
        assert res2["text"] == "openai-ok"
    finally:
        srv.close()


def test_reading_model_client_supports_anthropic():
    def handler(req: dict[str, Any]) -> tuple[int, str, str | list[str]]:
        assert req["path"] == "/v1/messages"
        assert req["headers"].get("x-api-key") == "sk-read-ant"
        if req["body"].get("stream"):
            sse = [
                _ant_sse(
                    "message_start",
                    {"type": "message_start", "message": {"model": "claude-r", "usage": {"input_tokens": 8}}},
                ),
                _ant_sse(
                    "content_block_delta",
                    {
                        "type": "content_block_delta",
                        "index": 0,
                        "delta": {"type": "text_delta", "text": '{"ok": true}'},
                    },
                ),
                _ant_sse(
                    "message_delta",
                    {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 4}},
                ),
                _ant_sse("message_stop", {"type": "message_stop"}),
            ]
            return 200, "text/event-stream", sse
        return (
            200,
            "application/json",
            json.dumps({"stop_reason": "end_turn", "content": [{"type": "text", "text": '{"ok": true}'}]}),
        )

    srv = _MockServer(handler)
    try:
        client = ModelClient(
            endpoint=srv.url,
            model="claude-r",
            effort="medium",
            key="sk-read-ant",
            api=ANTHROPIC_API,
            backoff=(0,),
        )
        deltas: list[str] = []
        parsed, usage = client.complete_json([{"role": "user", "content": "输出 JSON"}])
        assert parsed == {"ok": True}
        assert usage["total_tokens"] == 12
        text, _ = client.complete([{"role": "user", "content": "再答一次"}], on_delta=deltas.append)
        assert '{"ok": true}' in text
        assert deltas
    finally:
        srv.close()


def test_demo_direct_llm_tool_loop_with_anthropic(tmp_path, monkeypatch):
    demo_dir = str(REPO / "apps" / "demo")
    if demo_dir not in sys.path:
        sys.path.insert(0, demo_dir)
    import direct_llm

    ws = tmp_path / "ws"
    md_dir = ws / "books" / "B0001" / "md"
    md_dir.mkdir(parents=True)
    (md_dir / "01_第一回.md").write_text("# 第一回\n\n未庄姓赵的太爷打了阿Q。\n", encoding="utf-8")
    (ws / "books.toml").write_text('schema = 2\ntool = "test"\n', encoding="utf-8")

    def handler(req: dict[str, Any]) -> tuple[int, str, list[str]]:
        assert req["path"] == "/v1/messages"
        assert req["headers"].get("x-api-key") == "sk-demo-ant"
        if req["index"] == 0:
            return (
                200,
                "text/event-stream",
                [
                    _ant_sse(
                        "message_start",
                        {"type": "message_start", "message": {"model": "claude-d", "usage": {"input_tokens": 20}}},
                    ),
                    _ant_sse(
                        "content_block_start",
                        {
                            "type": "content_block_start",
                            "index": 0,
                            "content_block": {"type": "tool_use", "id": "toolu_1", "name": "book_grep", "input": {}},
                        },
                    ),
                    _ant_sse(
                        "content_block_delta",
                        {
                            "type": "content_block_delta",
                            "index": 0,
                            "delta": {"type": "input_json_delta", "partial_json": '{"pattern":"赵太爷|阿Q"}'},
                        },
                    ),
                    _ant_sse("content_block_stop", {"type": "content_block_stop", "index": 0}),
                    _ant_sse(
                        "message_delta",
                        {"type": "message_delta", "delta": {"stop_reason": "tool_use"}, "usage": {"output_tokens": 10}},
                    ),
                    _ant_sse("message_stop", {"type": "message_stop"}),
                ],
            )
        # 第二轮必须已经把 tool_result 回传进 user 消息。
        last_msg = req["body"]["messages"][-1]
        assert last_msg["role"] == "user"
        assert any(b.get("type") == "tool_result" and "阿Q" in str(b.get("content")) for b in last_msg["content"])
        answer_json = json.dumps(
            {
                "answer": "赵太爷打了阿Q。",
                "citations": [{"uid": "B0001", "path": "01_第一回.md", "line": 3, "quote": "未庄姓赵的太爷打了阿Q。"}],
            },
            ensure_ascii=False,
        )
        return (
            200,
            "text/event-stream",
            [
                _ant_sse(
                    "message_start",
                    {"type": "message_start", "message": {"model": "claude-d", "usage": {"input_tokens": 30}}},
                ),
                _ant_sse(
                    "content_block_delta",
                    {
                        "type": "content_block_delta",
                        "index": 0,
                        "delta": {"type": "text_delta", "text": answer_json},
                    },
                ),
                _ant_sse(
                    "message_delta",
                    {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 15}},
                ),
                _ant_sse("message_stop", {"type": "message_stop"}),
            ],
        )

    srv = _MockServer(handler)
    try:
        monkeypatch.setenv("BOOKS_MODEL_API", ANTHROPIC_API)
        monkeypatch.setenv("BOOKS_BASE_URL", srv.url)
        monkeypatch.setenv("BOOKS_MODEL", "claude-d")
        monkeypatch.setenv("BOOKS_MODEL_API_KEY", "sk-demo-ant")
        monkeypatch.delenv("ANSWER_BACKEND", raising=False)

        cfg = direct_llm.resolve_config(ws, thinking="low")
        assert cfg is not None
        assert cfg["api"] == ANTHROPIC_API

        events: list[dict[str, Any]] = []
        res = direct_llm.invoke_answer(
            "谁打了阿Q？",
            [str(md_dir)],
            root=ws,
            cfg=cfg,
            on_event=events.append,
        )
        assert res.exit_code == 0, res.error
        assert len(res.tool_calls) == 1
        assert res.tool_calls[0]["name"] == "book_grep"
        assert "赵太爷打了阿Q" in res.text
        assert any(ev.get("type") == "answer_delta" for ev in events)
        assert len(srv.requests) == 2
    finally:
        srv.close()
