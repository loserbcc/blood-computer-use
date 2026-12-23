#!/usr/bin/env -S python3 -u
"""Has the real opencode use the fixture app, with a model that is only pretended and says what it is told to.

    e2e/opencode.py DIST [OPENCODE]

DIST is the folder that build.sh fills. It needs what e2e/check.py needs."""

import http.server
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import threading

DIST = pathlib.Path(sys.argv[1]).resolve()
OPENCODE = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else "opencode"
LOG = pathlib.Path("/tmp/computer-use-fixture.log")
APP = "Computer Use Fixture"

# What the model does, one turn after another. Then it is done.
TURNS = [
    ("mac_open", {"app": APP}),
    ("mac_act", {"steps": [{"do": "click", "role": "button", "name": "Count"}]}),
    ("mac_look", {}),
]


class Model(http.server.BaseHTTPRequestHandler):
    heard = []

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["content-length"])))
        # A request without tools wants a title for the conversation.
        turn = None
        if request.get("tools"):
            turn = len(Model.heard)
            Model.heard.append(request)
        if turn is not None and turn < len(TURNS):
            tool, given = TURNS[turn]
            call = {"index": 0, "id": f"call_{turn}", "type": "function", "function": {"name": tool, "arguments": json.dumps(given)}}
            delta, reason = {"role": "assistant", "tool_calls": [call]}, "tool_calls"
        else:
            delta, reason = {"role": "assistant", "content": "Done"}, "stop"
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.end_headers()
        for chunk in (
            {"choices": [{"index": 0, "delta": delta, "finish_reason": None}]},
            {"choices": [{"index": 0, "delta": {}, "finish_reason": reason}]},
            {"choices": [], "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}},
        ):
            self.wfile.write(f"data: {json.dumps(chunk)}\n\n".encode())
        self.wfile.write(b"data: [DONE]\n\n")

    def log_message(self, *_):
        pass


def configure(folder, port):
    model = {"name": "Pretended", "capabilities": {"tools": True, "input": ["text", "image"], "output": ["text"]}, "cost": {"input": 0, "output": 0}, "limit": {"context": 100_000, "output": 10_000}}
    config = {
        "update": "disable",
        "model": "test/pretended",
        "providers": {"test": {"name": "Test", "package": "aisdk:@ai-sdk/openai-compatible", "settings": {"apiKey": "none", "baseURL": f"http://127.0.0.1:{port}/v1"}, "models": {"pretended": model}}},
        # A rule of the person's own.
        "permissions": [{"action": "mac_script", "resource": "*", "effect": "deny"}],
    }
    (folder / "plugins").mkdir(parents=True)
    (folder / "plugins" / "computer-use").symlink_to(DIST / "opencode")
    (folder / "opencode.json").write_text(json.dumps(config))


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
threading.Thread(target=server.serve_forever, daemon=True).start()
subprocess.run(["pkill", "-x", "Fixture"])
LOG.unlink(missing_ok=True)

with tempfile.TemporaryDirectory() as scratch:
    home = pathlib.Path(scratch)
    configure(home / "config", server.server_port)
    (home / "work").mkdir()
    env = {**os.environ, "OPENCODE_CONFIG_DIR": str(home / "config"), **{f"XDG_{name}_HOME": str(home / name.lower()) for name in ("DATA", "STATE", "CACHE", "CONFIG")}}
    ran = subprocess.run([OPENCODE, "run", "--standalone", "Count once"], cwd=home / "work", env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=50)
subprocess.run(["pkill", "-x", "Fixture"])
told = f"{ran.stdout}\n{ran.stderr}"

assert len(Model.heard) == len(TURNS) + 1, f"{len(Model.heard)} turns\n{told}"
names = {tool["function"]["name"] for tool in Model.heard[0]["tools"]}
assert {"mac_windows", "mac_open", "mac_view", "mac_act", "mac_look"} <= names, names
assert "mac_script" not in names, "the person's own rule did not hold"
guide = json.loads(subprocess.run([DIST / "computer-use", "tools"], capture_output=True, text=True, check=True).stdout)["guide"]
assert guide in json.dumps(Model.heard[0]["messages"], ensure_ascii=False), "the model was not told how to use the tools"
answers = [message for message in Model.heard[-1]["messages"] if message["role"] == "tool"]
assert "clicked “Count”" in json.dumps(answers, ensure_ascii=False), answers
assert "data:image/jpeg;base64," in json.dumps(Model.heard[-1]["messages"]), "the model did not get the picture"
assert "counted 1" in LOG.read_text().splitlines(), LOG.read_text()
print("ok      opencode")
