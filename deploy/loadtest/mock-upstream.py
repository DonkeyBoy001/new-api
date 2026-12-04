"""压测用的模拟上游：返回 OpenAI 格式的流式 / 非流式回复，不消耗真实额度。

用法：python3 mock-upstream.py [端口，默认 9999]
环境变量：MOCK_CHUNKS（流式块数，默认 20）、MOCK_CHUNK_DELAY（每块间隔秒数，默认 0.05）
在后台添加一个 OpenAI 类型的渠道，Base URL 填 http://<本机 IP>:9999，Key 随便填，模型填 gpt-4o-mini。
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CHUNKS = int(os.environ.get("MOCK_CHUNKS", "20"))
DELAY = float(os.environ.get("MOCK_CHUNK_DELAY", "0.05"))


def chunk(model, delta, finish=None, usage=None):
    body = {"id": "mock", "object": "chat.completion.chunk", "created": int(time.time()), "model": model,
            "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
    if usage:
        body["usage"] = usage
    return f"data: {json.dumps(body)}\n\n".encode()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        body = json.dumps({"object": "list", "data": [{"id": "gpt-4o-mini", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        model = req.get("model", "gpt-4o-mini")
        usage = {"prompt_tokens": 20, "completion_tokens": CHUNKS, "total_tokens": 20 + CHUNKS}
        if not req.get("stream"):
            time.sleep(DELAY * CHUNKS)
            body = json.dumps({"id": "mock", "object": "chat.completion", "created": int(time.time()), "model": model,
                               "choices": [{"index": 0, "message": {"role": "assistant", "content": "ok " * CHUNKS},
                                            "finish_reason": "stop"}], "usage": usage}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()

        def send(data):
            self.wfile.write(f"{len(data):x}\r\n".encode() + data + b"\r\n")
            self.wfile.flush()

        for _ in range(CHUNKS):
            send(chunk(model, {"content": "ok "}))
            time.sleep(DELAY)
        send(chunk(model, {}, "stop", usage) + b"data: [DONE]\n\n")
        self.wfile.write(b"0\r\n\r\n")


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 9999
    ThreadingHTTPServer.daemon_threads = True
    ThreadingHTTPServer.request_queue_size = 1024
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
