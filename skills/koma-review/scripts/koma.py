"""Small stdio MCP client for Koma. Does not open or manipulate photo files."""
import base64
import copy
import json
import os
import sys
import subprocess
from pathlib import Path

def server_command():
    override = os.environ.get("KOMA_APP")
    candidates = [Path(override).expanduser()] if override else [
        Path("/Applications/Koma.app"),
        Path.home() / "Applications/Koma.app",
        Path(__file__).resolve().parents[3] / "Koma.app",
    ]
    for bundle in candidates:
        helper = bundle / "Contents/Resources/iris.py"
        if helper.is_file():
            return [sys.executable, "-I", str(helper), "mcp"]
    raise FileNotFoundError("Install Koma in Applications or set KOMA_APP to its .app path.")


class Koma:
    def __init__(self, command=None):
        self.command = command or server_command()
        self.seq = 0

    def __enter__(self):
        self.process = subprocess.Popen(self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        try:
            self.rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                    "clientInfo": {"name": "Koma Review", "version": "1"}})
            self.rpc("notifications/initialized", {}, notify=True)
            self.tools = {t["name"]: t for t in self.rpc("tools/list", {})["tools"]}
            self.state = self.call("state")
            return self
        except BaseException:
            self.close()
            raise

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait()
        self.process.stdout.close()

    def __exit__(self, *args):
        self.close()

    def rpc(self, method, params, notify=False):
        self.seq += 1
        req = dict(jsonrpc="2.0", method=method, params=params)
        if not notify:
            req["id"] = self.seq
        self.process.stdin.write(json.dumps(req, allow_nan=False).encode() + b"\n")
        self.process.stdin.flush()
        if notify:
            return
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError("MCP disconnected. Inspect Koma before repeating a change.")
        response = json.loads(line)
        if response.get("id") != self.seq or "error" in response:
            raise RuntimeError(response.get("error", "Mismatched response"))
        return response["result"]

    def call(self, tool, output=None, **args):
        name = "iris_" + tool
        if name not in self.tools:
            raise ValueError("Tool unavailable: " + name)
        if output and (Path(output).exists() or Path(output).is_symlink()):
            raise FileExistsError(output)
        result = self.rpc("tools/call", {"name": name, "arguments": args})
        blocks = result["content"]
        body = json.loads(blocks[0]["text"])
        if result.get("isError"):
            raise RuntimeError(body)
        if output:
            if len(blocks) != 2 or blocks[1].get("mimeType") != "image/jpeg":
                raise RuntimeError("No JPEG returned. Inspect state before repeating any changes.")
            data = base64.b64decode(blocks[1]["data"], validate=True)
            with Path(output).open("xb") as file:
                file.write(data)
        return body

    def inspect(self, rows, revision, output, kind="edited", max_pixel=1200):
        items = [dict(index=r["index"], filename=r["filename"]) for r in rows]
        return self.call("batch", output, revision=revision, mode="inspect",
                         items=items, kind=kind, max_pixel=max_pixel)

    def propose(self, inspection, decisions, output, kind="edited"):
        """decisions maps integer frame indices to edit/reason/pick, only for inspected frames."""
        items = []
        for row in inspection["photos"]:
            i = row["index"]
            if i not in decisions:
                continue
            fields = decisions[i]
            if set(fields) - {"edit", "reason", "pick"}:
                raise ValueError("Use edit, reason and pick fields only")
            items.append(dict(index=i, filename=row["filename"], frame_revision=row["frame_revision"], **copy.deepcopy(fields)))
        if not items or len(items) != len(decisions):
            raise ValueError("Expected decisions keyed by inspected indices")
        result = self.call("batch", output, revision=inspection["revision"], mode="preview_only",
                           kind=kind, items=items)
        return dict(items=items, preview=result)

    def apply(self, plan):
        """Apply the exact inspected proposals as drafts. Never automatically save or retry."""
        preview = plan["preview"]
        rows = preview["photos"]
        items = plan["items"]
        keys = ("index", "filename", "frame_revision")
        if len(items) != len(rows) or any(any(r[k] != item[k] for k in keys) for r, item in zip(rows, items)):
            raise ValueError("Preview and targets differ")
        result = self.call("batch", revision=preview["revision"], mode="apply", items=items)
        if len(result["photos"]) != len(rows):
            raise RuntimeError("Unexpected result count. Reinspect the drafts.")
        for before, after in zip(rows, result["photos"]):
            if (before["filename"] != after["filename"] or before["proposal"] != after["draft"]
                    or before.get("proposal_review") != after.get("review")):
                raise RuntimeError("Draft differs from preview. Inspect before continuing.")
        return result


if __name__ == "__main__":
    with Koma() as k:
        print(json.dumps(k.state, indent=2))
