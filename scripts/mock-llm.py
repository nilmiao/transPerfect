#!/usr/bin/env python3
"""本机模拟的大模型服务，用来在没有真实密钥时验证「应用发请求、流式收译文」这条链路。

用法：
  python3 scripts/mock-llm.py [端口，默认 18765] [处理几个请求后退出，默认 3]

只监听 127.0.0.1。收到 POST /v1/chat/completions 后，把固定译文拆成几段按流式格式返回，
每段之间停 0.15 秒；同时把请求里的关键信息打印出来，方便核对应用发了什么。
路径带 /fail401 时返回 401，用来验证密钥错误的提示。
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18765
LIMIT = int(sys.argv[2]) if len(sys.argv) > 2 else 3
PIECES = ["由于", "缺少", "依赖项，", "构建", "失败。"]
handled = 0


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        global handled
        handled += 1
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        user = next((m["content"] for m in body.get("messages", []) if m.get("role") == "user"), "")
        print(json.dumps({
            "path": self.path, "model": body.get("model"), "stream": body.get("stream"),
            "has_auth": "Authorization" in self.headers, "extra": {k: v for k, v in body.items()
                                                                 if k not in ("model", "stream", "messages")},
            "user_content": user,
        }, ensure_ascii=False), flush=True)
        if "/fail401" in self.path:
            self.send_response(401)
            self.end_headers()
            self.wfile.write(b'{"error":{"message":"bad key"}}')
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        chunks = [{"choices": [{"delta": {"role": "assistant"}}]}]
        chunks += [{"choices": [{"delta": {"content": p}}]} for p in PIECES]
        for chunk in chunks:
            self.wfile.write(f"data: {json.dumps(chunk, ensure_ascii=False)}\n\n".encode())
            self.wfile.flush()
            time.sleep(0.15)
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()


server = HTTPServer(("127.0.0.1", PORT), Handler)
server.timeout = 60
while handled < LIMIT:
    before = handled
    server.handle_request()
    if handled == before:  # 60 秒没有请求
        break
print(f"done handled={handled}", flush=True)
