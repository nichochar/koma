"""Exercise real stdio, the Mac socket, AppKit, Blood and saves on a private shoot."""

import base64
import hashlib
import json
import os
import select
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path

def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        proc.wait(timeout=8)


def run(harness, helper, root, stack):
    endpoint = root / "agent/editor.sock"
    os.environ["KOMA_TEST_SOCKET"] = str(endpoint)
    command = [helper]
    client = subprocess.Popen(command + ["mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    stack.callback(stop, client)
    serial = 0

    def rpc(method, params=None, notify=False):
        nonlocal serial
        serial += 1
        req = {"jsonrpc": "2.0", "method": method, "params": params or {}}
        if not notify:
            req["id"] = serial
        client.stdin.write(json.dumps(req).encode() + b"\n")
        client.stdin.flush()
        if notify:
            return
        assert select.select([client.stdout], [], [], 38)[0], method
        msg = json.loads(client.stdout.readline())
        assert msg["jsonrpc"] == "2.0" and msg["id"] == serial, msg.keys()
        return msg

    def call(name, error=None, image=False, **args):
        msg = rpc("tools/call", {"name": "koma_" + name, "arguments": args})
        result = msg["result"]
        content = result["content"]
        state = json.loads(content[0]["text"])
        assert result["isError"] == bool(error), (name, args, state)
        if error:
            assert error.lower() in state["error"].lower(), state
        assert len(content) == 1 + int(image)
        if image:
            assert content[1]["mimeType"] == "image/jpeg"
            data = base64.b64decode(content[1]["data"], validate=True)
            assert data.startswith(b"\xff\xd8") and data.endswith(b"\xff\xd9")
            state["test_image_digest"] = hashlib.sha256(data).hexdigest()
        return state

    def manual(event):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(5)
            conn.connect(str(endpoint))
            conn.sendall(json.dumps({"tool": "test_" + event}).encode() + b"\n")
            with conn.makefile("rb") as stream:
                assert json.loads(stream.readline()) == {"ok": True}

    init = rpc("initialize", {"protocolVersion": "2025-06-18"})["result"]
    assert init["protocolVersion"] == "2025-06-18" and "tools" in init["capabilities"]
    assert init["serverInfo"]["name"] == "koma"
    assert "iris_" not in init["instructions"]
    rpc("notifications/initialized", notify=True)
    assert rpc("ping")["result"] == {}
    tools = rpc("tools/list")["result"]["tools"]
    names = "open state list contact_sheet batch select preview edit history view save restore".split()
    assert sorted(t["name"] for t in tools) == sorted("koma_" + name for name in names)
    assert "iris_" not in json.dumps(tools)
    assert all(t["inputSchema"]["additionalProperties"] is False for t in tools)
    assert rpc("tools/call", {"name": "other"})["error"]["code"] == -32602
    assert rpc("tools/call", {"name": "iris_unknown"})["error"]["code"] == -32602
    call("state", error="closed")
    app = subprocess.Popen([harness, str(root), "--mixed"])
    stack.callback(stop, app)
    for _ in range(240):
        if endpoint.exists():
            break
        assert app.poll() is None, "Editor quit during launch"
        time.sleep(0.05)
    assert endpoint.is_socket()
    shot = root / "shoot/Frame 01.JPG"
    original = shot.read_bytes()
    archive = shot.parent / ".originals"
    state = call("state")
    assert state["ready"] and state["count"] == 4 and state["filename"] == shot.name, state
    rev = state["revision"]
    legacy = rpc("tools/call", {"name": "iris_state"})["result"]
    assert json.loads(legacy["content"][0]["text"])["revision"] == rev
    assert call("list", start=2, limit=2)["photos"][0]["index"] == 2
    first_sheet = call("contact_sheet", image=True)
    assert len(first_sheet["photos"]) == 4
    assert call("contact_sheet", image=True)["test_image_digest"] == first_sheet["test_image_digest"]
    first_photo = call("preview", revision=rev, kind="original", image=True)["test_image_digest"]
    call("contact_sheet", limit=13, error="limit")
    call("open", path="/", error="unexpected")
    assert call("open")["revision"] == rev
    for kind in ("original", "overlay", "edited"):
        assert call("preview", revision=rev, kind=kind, image=True)["revision"] == rev
    cli_file = root / "cli.jpg"
    cli = command + ["preview", json.dumps({"revision": rev}), "--image", str(cli_file)]
    assert json.loads(subprocess.check_output(cli))["revision"] == rev
    assert cli_file.read_bytes().startswith(b"\xff\xd8")
    assert subprocess.run(cli, check=False, capture_output=True).returncode != 0

    for bad, error in [
        ({"crop": [0.4, 0, 0.9, 1]}, "crop"),
        ({"crop": [True, 0, 1, 1]}, "crop"),
        ({"preview_only": 1}, "preview_only"),
        ({"angle": 45}, "angle"),
        ({"exposure": 0.1, "mystery": 7}, "mystery"),
        ({"turn": "right", "horizon": [0, 0, 1, 1]}, "line"),
        ({"reason": "x" * 241}, "reason"),
        ({"reason": "two\nlines"}, "reason"),
        ({"pick": 1}, "pick"),
    ]:
        call("edit", revision=rev, error=error, **bad)
    for key, value, expected in [
        ("angle", True, "angle must be a number"), ("reset", "junk", "Invalid reset"),
        ("turn", False, "Invalid turn"), ("aspect", "foo", "Unknown aspect"),
        ("aspect", 55, "Invalid aspect"), ("horizon", [2,0,1,1], "horizon must be a number"),
        ("horizon", [0,1,1], "requires 4"), ("horizon", [0,0,0,0], "longer line"),
        ("crop", [0,0,2,1], "crop must be a number"), ("crop", [0,0,1], "requires 4"),
        ("crop", [0,0,0,0], "Crop must fit"), ("exposure", -2.1, "exposure"),
        ("warmth", True, "warmth must be a number"), ("contrast", "100", "contrast"),
        ("shadows", None, "shadows"), ("saturation", -101, "saturation"),
        ("highlights", 105, "highlights")
    ]:
        call("edit", revision=rev, error=expected, **{key:value})
    for aspect, expected in [("free",0), ("2:3",2/3), ("3:2",1.5), ("4:5",0.8), ("5:4",1.25),
                             ("16:9",16/9),("9:16",9/16),("1:1",1)]:
        actual=call("edit", revision=rev, preview_only=True, image=True, aspect=aspect, max_pixel=256)
        assert abs(actual["proposal"]["aspect_lock"]-expected)<0.0001,actual
    actual=call("edit", revision=rev, preview_only=True, image=True, reset="all",angle=2,turn="left",
                crop=[.06,.07,.70,.81],warmth=35,saturation=29,contrast=2,highlights=4,shadows=-3,exposure=-.43)
    assert actual["proposal"]["warmth"]==35 and actual["proposal"]["saturation"]==29
    assert actual["proposal"]["contrast"]==2 and actual["proposal"]["shadows"]==-3
    assert actual["proposal"]["highlights"]==4 and actual["proposal"]["exposure"]==-.43
    assert call("state")["revision"]==rev
    print("Extra proposal checks passed")
    call("edit", exposure=0.22, error="revision")
    proposed = call("edit", revision=rev, horizon=[0.1, 0.31, 0.9, 0.37], preview_only=True, image=True)
    assert proposed["proposal"]["clockwise_degrees"] < 0
    portrait = call("edit", revision=rev, turn="right", aspect="4:5", preview_only=True, image=True)
    assert portrait["proposal"]["clockwise_degrees"] == 90 and portrait["proposal"]["aspect_lock"] == 0.8
    note = {"reason": "Keep the brightest band near the center.", "pick": True}
    plan = {"crop": [0.1, 0.15, 0.8, 0.7], "shadows": 12, "exposure": 0.25, "saturation": -5, **note}
    estimate = call("edit", revision=rev, preview_only=True, image=True, **plan)
    assert not estimate["unsaved"] and not estimate["can_undo"]
    assert estimate["proposal_review"] == note and "review" not in estimate
    assert call("state")["revision"] == rev
    applied = call("edit", revision=rev, image=True, **plan)
    assert applied["draft"] == estimate["proposal"] and applied["unsaved"] and applied["can_undo"]
    assert applied["review"] == note
    assert applied["draft"]["crop_pixels"] == [120, 120, 960, 560], applied
    assert "koma_state" in call("edit", revision=rev, angle=1, error="stale")["error"]
    back = call("history", revision=applied["revision"], direction="undo")
    assert not back["unsaved"] and not back["can_undo"] and back["can_redo"]
    assert "review" not in back
    redone = call("history", revision=back["revision"], direction="redo")
    assert redone["draft"] == applied["draft"] and redone["review"] == note
    rev = redone["revision"]
    view = call("view", revision=rev, panel="adjust", guides="golden", focus=True)
    assert view["focus"] and view["panel"] == "adjust" and view["guides"] == "golden"
    assert call("view", revision=rev, detail=[0.5, 0.5])["detail"] == [0.5, 0.5]
    call("view", revision=rev, palette="unknown", error="palette")
    for color in ("tide", "blue_hour", "iris", "pollen", "ember", view["palette"]):
        restyled = call("view", revision=rev, palette=color)
        assert restyled["palette"] == color and restyled["detail"] == [0.5, 0.5]
        assert restyled["draft"] == view["draft"] and restyled["revision"] == rev
    assert call("contact_sheet", image=True)["test_image_digest"] != first_sheet["test_image_digest"]
    assert "detail" not in call("view", revision=rev, focus=False)
    hints = call("view", revision=rev, shortcuts=True)
    assert hints["shortcuts"] and hints["revision"] == rev
    compare = call("view", revision=rev, compare=True, compare_outline=False, shortcuts=False)
    assert not compare["shortcuts"]
    assert compare["compare"] and not compare["compare_outline"] and compare["revision"] == rev
    closed_compare = call("view", revision=rev, compare=False, compare_outline=True)
    assert not closed_compare["compare"] and closed_compare["compare_outline"]
    mixed = call("view", revision=rev, view="compare", match_crop=True)
    assert mixed["view"] == "compare" and mixed["match_crop"] and mixed["can_match_crop"]
    call("view", revision=rev, view="crop", compare=True, error="legacy")
    assert call("state")["view"] == "compare"
    gallery = call("view", revision=rev, view="grid", picks_only=True)
    assert gallery["view"] == "grid" and gallery["picks_only"] and not gallery["busy"]
    assert gallery["grid_index"] == gallery["index"] == 1 and gallery["revision"] == rev
    assert call("state")["draft"] == applied["draft"]
    call("view", revision=rev, view="crop", picks_only=True, error="grid")
    undone = call("history", revision=rev, direction="undo")
    assert undone["view"] == "grid" and not undone["picks_only"] and not undone["unsaved"]
    redone = call("history", revision=undone["revision"], direction="redo")
    assert redone["view"] == "grid" and redone["draft"] == applied["draft"]
    rev = redone["revision"]
    assert call("view", revision=rev, picks_only=False)["view"] == "grid"
    assert call("view", revision=rev, view="adjust", match_crop=False)["panel"] == "adjust"
    edited_sheet = call("contact_sheet", image=True)
    assert edited_sheet["photos"][0]["unsaved"]
    assert edited_sheet["test_image_digest"] != first_sheet["test_image_digest"]
    # Replace a prefetched camera file outside Koma. Neither the sheet nor
    # the first selected preview may reuse the obsolete frame.
    replacement = root / "replacement.jpg"
    replacement.write_bytes(original)
    replacement.replace(shot.parent / "Frame 02.JPG")
    assert call("contact_sheet", image=True)["test_image_digest"] != edited_sheet["test_image_digest"]
    second = call("select", revision=rev, direction="next")
    assert (
        call("preview", revision=second["revision"], kind="original", image=True)["test_image_digest"]
        == first_photo
    )
    assert second["index"] == 2 and not second["unsaved"]
    call("save", revision=rev, filename=shot.name, error="stale")
    first = call("select", revision=second["revision"], filename=shot.name)
    assert first["draft"] == applied["draft"] and first["unsaved"]
    manual("manual")
    call("save", revision=first["revision"], filename=shot.name, error="stale")
    call("edit", revision=first["revision"], angle=0, error="stale")
    current = call("state")
    assert current["draft"]["exposure"] == 0.5 and "review" not in current
    current = call("edit", revision=current["revision"], image=True, **note)
    assert current["review"] == note and current["draft"]["exposure"] == 0.5
    rev = current["revision"]
    call("save", revision=rev, filename="../" + shot.name, error="filename")
    manual("drafts")
    call("save", revision=rev, filename=shot.name, error="drafts")
    assert shot.read_bytes() == original and not archive.exists()
    manual("full")
    saved = call("save", revision=rev, filename=shot.name, advance=True)
    assert saved["saved"] == shot.name and saved["index"] == 2
    assert shot.read_bytes() != original and (archive / shot.name).read_bytes() == original
    selected = call("select", revision=saved["revision"], index=1)
    assert selected["has_saved_edit"] and not selected["unsaved"]
    assert selected["review"] == note
    neutral = call("edit", revision=selected["revision"], reset="all", image=True)
    call("save", revision=neutral["revision"], filename=shot.name, error="restore")
    call("restore", revision=neutral["revision"], filename=shot.name, error="unsaved")
    selected = call("history", revision=neutral["revision"], direction="undo")
    restored = call("restore", revision=selected["revision"], filename=shot.name)
    assert restored["restored"] == shot.name and not restored["has_saved_edit"]
    assert shot.read_bytes() == original and (archive / shot.name).read_bytes() == original

    # A shoot review stays on frame 1 while editing a previously visited
    # and a previously unvisited JPEG. Keep the caller's non-filmstrip order.
    def address(row):
        return {key: row[key] for key in ("index", "filename")}

    targets = [address(row) for row in reversed(call("list", start=2, limit=2)["photos"])]
    snapshots = {row["filename"]: (shot.parent / row["filename"]).read_bytes() for row in targets}
    rev = restored["revision"]
    call("batch", revision=rev, mode="inspect", items=[], error="1 to 6")
    call("batch", revision=rev, mode="inspect", items=[targets[0]] * 2, error="more than once")
    call("batch", revision=rev, mode="inspect", items=[dict(targets[0], filename=shot.name)], error="filename")
    batch_original = call("batch", revision=rev, mode="inspect", items=targets, kind="original", image=True)
    batch_overlay = call("batch", revision=rev, mode="inspect", items=targets, kind="overlay", image=True)
    assert batch_original["test_image_digest"] != batch_overlay["test_image_digest"]
    assert [address(row) for row in batch_original["photos"]] == targets
    assert all(row["source_pixels"] == [1200, 800] and not row["unsaved"] for row in batch_overlay["photos"])
    batch_plans = [
        dict(row, frame_revision=photo["frame_revision"])
        for row, photo in zip(targets, batch_overlay["photos"])
    ]
    batch_plans[0].update(edit={"crop": [0.15, 0.1, 0.75, 0.8], "exposure": 0.35}, reason=note["reason"], pick=True)
    batch_plans[1].update(edit={"crop": [0, 0.25, 1, 0.6], "warmth": 20}, reason="Trim the darker top edge.")
    batch_estimate = call("batch", revision=rev, mode="preview_only", items=batch_plans, image=True)
    assert batch_estimate["revision"] == rev
    assert batch_estimate["photos"][0]["proposal_review"] == note
    assert batch_estimate["photos"][1]["proposal"]["warmth"] == 20
    assert all(not row["unsaved"] for row in call("list")["photos"])
    malformed = [batch_plans[0], dict(batch_plans[1], edit={"crop": [0.25, 0, 1, 1]})]
    call("batch", revision=rev, mode="apply", items=malformed, error="crop")
    assert call("state")["revision"] == rev and all(not row["unsaved"] for row in call("list")["photos"])
    call("batch", revision=rev, mode="apply", items=[dict(targets[0], reason="Missing token")], error="frame_revision")
    manual("drafts")
    batch_apply = call("batch", revision=rev, mode="apply", items=batch_plans)
    manual("full")
    assert batch_apply["revision"] != rev and all(row["changed"] and row["can_undo"] for row in batch_apply["photos"])
    assert [row["draft"] for row in batch_apply["photos"]] == [row["proposal"] for row in batch_estimate["photos"]]
    unchanged = call("state")
    assert unchanged["filename"] == shot.name and unchanged["unsaved_count"] == 2
    assert unchanged["draft"] == restored["draft"]
    assert all((shot.parent / name).read_bytes() == before for name, before in snapshots.items())
    call("batch", revision=unchanged["revision"], mode="apply", items=batch_plans, error="frame_revision")
    single = call("batch", revision=unchanged["revision"], mode="inspect", items=targets[:1], max_pixel=1024, image=True)
    assert single["photos"][0]["review"] == note and single["photos"][0]["unsaved"]
    third = call("select", revision=single["revision"], index=3)
    assert third["draft"] == batch_apply["photos"][0]["draft"] and third["review"] == note
    reverted = call("history", revision=third["revision"], direction="undo")
    assert not reverted["unsaved"] and "review" not in reverted
    picked = call("edit", revision=reverted["revision"], image=True, **note)
    assert not picked["unsaved"] and picked["review"] == note
    cleared = call("edit", revision=picked["revision"], image=True, reason="", pick=False)
    assert not cleared["unsaved"] and "review" not in cleared and cleared["revision"] != picked["revision"]
    reopened = call("history", revision=cleared["revision"], direction="undo")
    assert reopened["review"] == note and not reopened["unsaved"]
    latest = call("batch", revision=reopened["revision"], mode="inspect", items=targets[:1], image=True)
    replacement.write_bytes(original)
    replacement.replace(shot.parent / targets[0]["filename"])
    outdated = dict(targets[0], frame_revision=latest["photos"][0]["frame_revision"], pick=False)
    call("batch", revision=latest["revision"], mode="apply", items=[outdated], error="frame_revision")
    assert call("state")["review"] == note
    # Check a non-JPEG in the same shoot via the real app and stdio.
    png = shot.parent / "Frame 04.png"
    before = png.read_bytes()
    fourth = call("select", revision=call("state")["revision"], index=4)
    assert fourth["format"] == "PNG" and fourth["save_mode"] == "in_place"
    assert fourth["output_filename"] == png.name
    edit = call("edit", revision=fourth["revision"], image=True, crop=[0.1, 0.15, 0.8, 0.7])
    assert edit["draft"]["output"] == "png"
    saved = call("save", revision=edit["revision"], filename=png.name)
    assert saved["saved_as"] == png.name and png.read_bytes().startswith(b"\x89PNG")
    assert png.read_bytes() != before and (archive / png.name).read_bytes() == before
    call("restore", revision=saved["revision"], filename=png.name)
    assert png.read_bytes() == before
    start = call("state")
    target = dict(index=4, filename=png.name)
    row = call("batch", revision=start["revision"], mode="inspect", items=[target], image=True)["photos"][0]
    fork = dict(target, new_version=True, frame_revision=row["frame_revision"],
                edit={"warmth": -25}, reason="Cool the window light.")
    estimate = call("batch", revision=start["revision"], mode="preview_only", items=[fork], image=True)
    assert call("state")["version_count"] == 1
    result = call("batch", revision=start["revision"], mode="apply", items=[fork])["photos"][0]
    assert result["draft"] == estimate["photos"][0]["proposal"] and result["version_index"] == 2
    old = call("history", revision=call("state")["revision"], direction="previous_version")
    assert old["version_index"] == 1 and not old["unsaved"]
    new = call("history", revision=old["revision"], direction="next_version")
    assert new["version_index"] == 2 and new["review"]["reason"] == fork["reason"]
    assert new["unsaved"] and png.read_bytes() == before
    manual("disabled")
    call("state", error="paused")
    print(
        "Koma MCP and CLI passed. Verified previews, comparison, batch drafts, review history, access and disk round trip."
    )


if __name__ == "__main__":
    with (
        tempfile.TemporaryDirectory(prefix="iris-live-", dir="/private/tmp") as directory,
        ExitStack() as stack,
    ):
        run(sys.argv[1], sys.argv[2], Path(directory), stack)
