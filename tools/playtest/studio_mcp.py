"""Minimal stdio client for Roblox Studio's built-in MCP server (Studio must be open with the server enabled)."""

import json
import queue
import subprocess
import threading
import time

SERVER = "/Applications/RobloxStudio.app/Contents/MacOS/StudioMCP"


class StudioError(RuntimeError):
    pass


class Studio:
    def __init__(self, server=SERVER):
        self.studio_id = None
        self._id = 0
        self._lines = queue.Queue()
        self._proc = subprocess.Popen(
            [server], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True
        )
        threading.Thread(target=self._read, daemon=True).start()
        self._rpc(
            "initialize",
            {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "playtest", "version": "1"}},
        )
        self._send({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def _read(self):
        for line in self._proc.stdout:
            self._lines.put(line)
        self._lines.put(None)

    def _send(self, msg):
        self._proc.stdin.write(json.dumps(msg) + "\n")
        self._proc.stdin.flush()

    def _rpc(self, method, params, timeout=30):
        self._id += 1
        self._send({"jsonrpc": "2.0", "id": self._id, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        while True:
            try:
                line = self._lines.get(timeout=max(0.01, deadline - time.monotonic()))
            except queue.Empty:
                raise StudioError(f"{method} {params.get('name', '')} timed out after {timeout}s") from None
            if line is None:
                raise StudioError("StudioMCP exited")
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if msg.get("id") == self._id and "method" not in msg:
                if "error" in msg:
                    raise StudioError(str(msg["error"]))
                return msg["result"]

    def call(self, tool, timeout=30, **args):
        """Run a tool; returns its content list. Raises StudioError when the tool reports an error."""
        if self.studio_id and tool != "list_roblox_studios":
            args["studio_id"] = self.studio_id
        result = self._rpc("tools/call", {"name": tool, "arguments": args}, timeout)
        if result.get("isError"):
            raise StudioError(f"{tool}: {self.text(result['content'])}")
        return result["content"]

    @staticmethod
    def text(content):
        return "\n".join(c["text"] for c in content if c.get("type") == "text")

    def close(self):
        self._proc.terminate()
