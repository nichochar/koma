# Editing with agents in Koma

Open Koma and select a photo or shoot. A connected agent can work in the
same window. Here are three ways to start.

- “Try a close portrait and a wider crop. Tell me which you prefer and why. Leave my draft alone.”
- “Straighten this against the doorframe, lift the shadows a little and leave it open for me.”
- “Look at frames 15 through 24. Pick the two strongest expressions and crop those. Don't save anything.”

A proposal gives the agent a rendered image without changing your window.
An applied edit appears immediately, with an accent-colored dot in the filmstrip.
On the selected photo, **⌘Z** undoes a step within a version, including its review note.
You can adjust the crop by hand, open Compare to see the original beside the
draft, then save with **⌘S**. Drafts stay in memory while you browse the
open shoot. Save the ones you want before leaving the folder or quitting.

## Ask AI in Compare

Press **A** or **⌘K**, then type a request about the current photo.
**Return** sends it. **Shift-Return** starts a new line. **Esc** cancels. This requires a recent, signed-in
[Codex CLI](https://developers.openai.com/codex/cli/) with image input.
Koma looks in the usual Homebrew, local bin, Vite+ and app locations.
This is a separate one-photo request, independent of the MCP access menu.

On Send, Koma passes Codex two JPEG previews (original and current, up to
1056 pixels), the prompt, crop, adjustments, current note and the last
answer on that photo. Previews are newly rendered without camera metadata.
The CLI runs an ephemeral read-only session with web search and shell
tools disabled. Koma validates the returned crop and six sliders locally.
An answer can explain a choice. An edit opens a new version. Moving to a
different photo cancels the request. A late reply cannot overwrite a newer edit.

Use **[** and **]** to switch between versions in Compare. Each has its
own undo history. **⇧⌘J** lists versions and lets you duplicate one for
manual edits. Saving renders the active version and keeps alternate
recipes and notes under `~/Library/Application Support/Koma/Versions`.
If the selected version already matches disk, use **Keep alternate versions
on this Mac** in that menu. Versions follow the file path and original
content on this Mac. Undo stacks and chat context end with the session.

## Choose the agent's access

The **Agents** menu remembers the last choice on this Mac.

| Mode | What local clients can do |
| --- | --- |
| Pause Access | Disconnect the local socket and block new requests. A save already in progress can finish. |
| Drafts Only (default) | See photo previews and filenames, navigate, change the view, edit drafts and use the shared undo and redo history. |
| Edit and Save | Also save or restore an individual photo by exact filename and revision. |

The MCP helper runs locally over standard input and output. It connects to
a Unix socket restricted to your Mac account. Any local process running
as that user with socket access can use the enabled operations. Koma opens
no network listener. A connected agent can send returned images, filenames
and other tool results to its model provider. The preview renderer omits
camera EXIF and GPS metadata. The subject matter remains visible.

Tools operate on the open shoot. To switch folders, drop a folder or photo
on Koma, press **⌘O**, or ask an agent to bring up the Mac file picker.
The protocol accepts no arbitrary filesystem paths. The agent can't change
its own access level. There is no sync or delete command.

Saving and restoring use the same archive as the Mac controls. The `format`, `save_mode` and `output_filename` fields show the source type and destination before a save. An `in_place` save replaces the visible file. A `companion` save creates or updates a separate `.koma.tif`. Always address the source filename. Check `saved_as` in a successful save response, especially when advancing. Restoring a companion moves the verified TIFF to the hidden archive. Agents are instructed to
leave edits as drafts unless asked to save. In **Edit and Save**, explicit
tool calls can write without an additional confirmation dialog. Choose
**Drafts Only** to enforce review. See [What Save does](README.md#what-save-does)
for JPEG quality, metadata and recovery.

## Connect a client

In **Agents → Connect an Agent…**, choose **Copy MCP command**. For
clients that take separate fields, use the absolute path to
`Koma.app/Contents/MacOS/koma-mcp` as the executable with the single argument
`mcp`. The native Blood helper uses standard input and output. It supports
tool discovery while the editor is closed. If you configured Koma 1.3,
replace the old Python command with the native one and restart the client.

For Codex, the project-local entry in a trusted checkout's
`.codex/config.toml` looks like this. Replace the example path with the
actual app location. Keep this local file out of version control.

```toml
[mcp_servers.koma]
command = "/Applications/Koma.app/Contents/MacOS/koma-mcp"
args = ["mcp"]
```

Open a fresh chat in the project if an existing chat hasn't picked up the
tools. The MCP tools use the
`iris_` prefix for compatibility. Use the `koma` server name in your client.

## Tool reference

| Tool | Use |
| --- | --- |
| `iris_open` | Launch or focus Koma. Pass `choose: true` to present the native picker. |
| `iris_state` | Get the current selection, revision, crop, tones, review note, view, save plan, access and undo status. No image. |
| `iris_list` | List up to 200 filenames, indices, unsaved flags and known review notes. Indices start at 1. |
| `iris_contact_sheet` | See up to 12 numbered thumbnails, including drafts, without changing selection. |
| `iris_batch` | Inspect, propose or apply drafts on up to six indexed photos without moving selection. |
| `iris_select` | Choose an index, filename or direction. Other drafts stay in memory. |
| `iris_preview` | Inspect the edited frame, original or dimmed crop overlay as JPEG. |
| `iris_edit` | Try a proposal with `preview_only: true` or apply one undoable edit. Both return the result as JPEG. |
| `iris_history` | Step through undo or redo within the active version, or switch versions. |
| `iris_view` | Switch between Crop, Adjust, Compare and Grid. Set guides, clean preview, detail zoom, matched framing, picks or palette. |
| `iris_save` | Save a draft and optionally advance. Check `saved_as` and the JPEG `lossless` flag. |
| `iris_restore` | Restore the archived original or retire the matching TIFF companion. |

Read `iris_state` and inspect the relevant image before editing. Carry the
latest `revision` into selection, preview, edit, batch, history, view, save
and restore requests. Saves and restores also require the exact selected filename.
If someone changes the selection or draft, inspect the new state and
preview before replanning. If a request times out, check the current state
before issuing another command.

The `palette` field in `iris_state` describes the current interface.
Pass `tide`, `blue_hour`, `iris`, `pollen` or `ember` as `palette` in
`iris_view` to change the remembered accent when asked. A palette-only
change keeps the draft, selection and zoom intact.

Set `shortcuts` in `iris_view` to show or hide the current workspace’s shortcut
row for the session. The user can press **?** to remember a preference on this Mac.

Pass `view` to `iris_view` with `crop`, `adjust`, `compare` or `grid`. Read
`view` in the reply for the active workspace. The legacy `panel` reports
the last editing panel. Existing callers can still send `panel` and
`compare` together. Omit both when sending `view`.

Compare shows all current edits against the original, including adjustments
to saturation and exposure. Use `compare_outline: false` to hide the crop
outline. When `can_match_crop` is true, use `match_crop: true` to give
both panes identical framing for judging light and color. Set it to false
to see the full camera original again. These options never edit pixels.

In Grid, use `picks_only: true` to filter to starred photos. Check
`picks_only` in the response. With no known picks Grid shows All. If
`loading_picks` is true, check again after the archive scan. The highlighted
tile (`grid_index`, `grid_filename`) can differ from the selected photo
(`index`, `filename`). Use `iris_select` to change the agent’s target.
Switching views alone never adopts a browsing cursor.

For crops, measure `[left, top, width, height]` on the clean edited
preview, using fractions from 0 to 1 with the origin at top left.
For example, `[0.1, 0.1, 0.8, 0.8]` removes 10% from each edge. Use
`reset: "crop"` first when measuring on the camera original. The output
`crop_pixels` is in full-size pixels in the rotated coordinate system.
It can have a negative origin after a quarter turn. Check the returned
preview for the exact composition after pixel or JPEG block alignment.

Apply operations in order. Reset, turn, straighten, crop, set an aspect
ratio, then set tones. Alternatively, trace a horizon or vertical line with
`horizon: [x1, y1, x2, y2]` on the edited preview in a separate geometry
step. Angles are absolute clockwise degrees within the current quarter
turn. Exposure is absolute EV from −2 to +2. Contrast, highlights, shadows,
warmth and saturation range from −100 to 100. Unspecified tones stay intact.

For Fujifilm JPEG and RAF files, `iris_state` and `iris_batch` include a
`film` object with the `look`, film `simulation` and camera `settings`. When a
published recipe is within two settings, `recipe` names it and `differs` lists
each departure with both values. `iris_list` gives the `look` for each photo.
While `loading_looks` is true, some may be missing. Pass one of those names as
`film` to `iris_view` with the grid view to show only that look, or `all` to
clear it. Check `film_filter` in the reply. A look starting with `≈` is a near
match. These settings describe the capture and can't be edited.

## Review a shoot in batches

Use `iris_contact_sheet` for an overview and `iris_batch` for specific
frames. Each batch contains one to six distinct `items` with the one-based
`index` and exact `filename` from a list or contact sheet. Results follow
that order. Inspect and proposal calls return a numbered JPEG sheet for
multiple frames, or a larger JPEG for one frame. Use a single item with
`max_pixel` up to 1600 to check details.

1. Send `mode: "inspect"` and the current `revision`. Set `kind` to
   `"edited"`, `"original"` or `"overlay"`. Each photo row includes its
   own `frame_revision`, current draft settings and any review note.
2. Send `mode: "preview_only"` with each item's `frame_revision` and
   its own `edit` object. Use the same crop and tone fields as `iris_edit`.
   Each row reports the resulting settings under `proposal`. Use
   `kind: "overlay"` to inspect the proposal's crop boundaries.
3. When ready, send `mode: "apply"` with the revisions and proposed
   edit fields. Koma validates the whole batch before applying it.
   Each changed photo gets an undo step or a new version, plus a fresh `frame_revision`.
   Apply returns the resulting draft settings and leaves the photos on disk
   untouched.

For an alternate, pass `new_version: true` beside `edit` in a batch
item or at the top level in `iris_edit`. Include it in the preview and
apply calls. Only changed proposals fork. Read `version_index` (one-based),
`version_count` and `version_title` on the returned photo. On the selected
photo use `iris_history` with `direction` set to `previous_version` or
`next_version` to cycle without changing either recipe. Carry the new revision
forward. Saving affects only the active version. Moving files to Trash
requires the Mac confirmation and is unavailable over MCP.

An item can also include a plain-language `reason` of up to 240 characters
and a Boolean `pick` flag. These fields sit beside `edit` in a batch
item and at the top level in `iris_edit`. A reason or pick can be added
without changing pixels. Use an empty reason or `pick: false` to clear
either field. Pixel changes carry a fresh note when provided. Saving an
edited JPEG preserves its review note with the saved edit. Notes added to
an otherwise clean photo stay in the current session.

Use the most recent global `revision` between calls and the
`frame_revision` for each target. If a revision is stale, inspect the
affected frames again before retrying. To save a photo after review,
select it and use `iris_save` with its exact filename and current
revision.

## Command line

The same tools work from a shell without an MCP client. Drop the `iris_`
prefix. With Koma installed in Applications and open, try these commands.

```sh
koma=/Applications/Koma.app/Contents/MacOS/koma-mcp
"$koma" tools
"$koma" state
"$koma" list '{"start":1,"limit":6}'
```

For a non-mutating visual proposal, use the revision from the current
photo. Choose a new file in a private temporary directory for the preview.
The CLI prints JSON and only writes the preview when given `--image`.

```sh
preview_dir="$(mktemp -d)"
"$koma" edit \
  '{"revision":"REPLACE_WITH_CURRENT_REVISION","aspect":"4:5","shadows":8,"preview_only":true}' \
  --image "$preview_dir/portrait.jpg"
```

Run `editor/build.sh test` to verify the bridge against a generated shoot.
The test process uses a separate private socket and never connects to the
running editor.
