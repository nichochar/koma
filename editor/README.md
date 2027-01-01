# Koma

Koma edits photos directly in a shoot folder on an Apple Silicon Mac. Open
a folder with ⌘O, drop a folder on the window, or use Finder's **Open With** on a single photo. Opening a photo also
loads its neighbors. Koma lists the selected folder one level deep.

## Pick an accent

Open **View → Color Palette**. Move the pointer or use the arrow keys to
preview **Tide** (sea glass), **Blue Hour** (sky blue), **Iris** (lavender),
**Pollen** (pale gold) and **Ember** (coral). Press Return or click to
remember a choice. Escape restores your previous selection. Pollen is the
initial default. The palette changes controls and indicators. Photo
pixels, histogram channels and exported files stay the same.

## Edit a few favorites

Use the arrow keys to browse. On an untouched image, drag anywhere inside
the photo to draw a crop. Drag its edges or corners to resize it, or drag
inside to move it. **Option-drag** starts a fresh crop. The area outside
the frame stays visible. Use **Draw horizon** to trace something that
should be horizontal or vertical. Drag the angle scale for a manual correction.
Hold Shift for finer control. Double-click the scale or a color slider to reset it.

| Shortcut | Action |
| --- | --- |
| ← / → | Browse without saving |
| C / E | Crop or adjust light and color |
| V | Switch between editing and Compare |
| O | Toggle the framing outline in Compare |
| M | Match the framing on both sides when light or color also changed |
| G | Open Grid or return to the previous view |
| ⇧G | Cycle the guides in Crop |
| H | Trace a horizon or vertical edge |
| X | Swap width and height of the crop |
| [ / ] | Switch versions in Compare, straighten by 0.1° in Crop |
| A or ⌘K | Ask AI in Compare. Return sends, Shift-Return adds a line and Esc cancels |
| ⇧⌘J | Open Versions in Compare |
| Delete | Review the files to move to Trash in Compare. Return confirms and Esc cancels |
| ⌘[ / ⌘] | Rotate a quarter turn |
| Space | Hold for the original, with the same framing when Match crop is on |
| I | Show the Fujifilm settings the photo was shot with |
| F | Toggle a clean view of the edited photo |
| Double-click in Crop | Inspect the preview at 2.5× |
| Esc | Cancel a gesture or leave detail view |
| ⌘Z / ⇧⌘Z | Undo or redo on this photo |
| ⌘S | Save under the same name |
| ⇧⌘S | Review and save all pending edits in this folder |
| Return | Save and advance, or skip an unchanged photo |
| R | Confirm restoration of the camera original |
| ⌘J | Reveal in Finder |
| ? | Show or hide the shortcut row. Koma remembers your choice. |

Look below the photo for the output dimensions and save method. **Lossless
eligible** means Koma can try a crop without re-encoding. **JPEG 98** means
it will write a fresh JPEG. A message confirms which path succeeded.

A dot in your accent color marks a draft. A white dot marks a saved edit. Drafts live in
memory for the current folder. Save the edits you want before leaving the
folder or quitting. Koma asks before discarding changes. Browsing, dragging
and trying adjustments do not write to the shoot.

## Edit with an agent

Try “Give this shoot a Koma review. Crop each frame, pick your favorites
and show me why in Compare.” On a Mac with the `koma-review` Codex skill,
you can ask for the usual Koma pass. Agents can inspect, preview and stage
up to six different edits per request without changing your selection.

Use the same switcher for **Crop**, **Adjust**, **Compare** and **Grid**.
Press **V** to compare the camera original with the draft or saved edit.
The values below the photos show changes to framing, light and color.
An agent’s note explains its choices. Changing the photo by hand clears
the old explanation. Undo brings it back.

If the crop changed, click the left photo to toggle its outline. Click the
right photo to see the result alone. For a mix of framing and color edits,
press **M** to match the crop on both sides and judge color in isolation.

In Compare, press **A** to [ask for a new version](Automation.md#ask-ai-in-compare).
Use the brackets to flip between options. The left pane always uses
the camera original. To refine a version, switch to Crop or Adjust.
Save and Save All render only the active version of each photo.

**Delete** opens a confirmation listing the photo, any matching camera
file and any verified rendered companions. Koma pairs one JPEG with one
same-stem RAW in the same folder or the shoot’s RAW subfolder. Ambiguous
pairs and camera DCIM folders are blocked. **Return** moves the files
together into one folder in macOS Trash and advances to the next photo.
**Esc** cancels. To recover, move the files from that folder back into
the shoot, preserving the RAW subfolder. Hidden originals stay in place.
Unsaved changes to the trashed photo close with it.

Press **G** from any view to browse the shoot in the same window.
Choose **Picks** to narrow Grid to the starred frames. Use the arrows to
browse, then click a photo or press Return to compare. Crop and Adjust
open the highlighted photo directly. Escape or **G** takes you back to
your previous view and photo.

**Save All** includes your manual edits as well as agent drafts, even when
you were browsing picks. Check the counts in the confirmation first.
Koma skips pending restores. It saves one photo at a time, preserving the
current selection. If a file has changed, Koma stops and keeps the rest
as drafts. You can save a single photo with **⌘S** instead.

Select a photo and ask a connected agent to try an edit. For example,
“Level the horizon, keep the whole reflection, and leave it as a draft.”
Drag the resulting crop yourself or press **⌘Z** to undo the agent's edit.
**Agents → Drafts Only** is the default. It reserves saving and restoring for you.
The [agent guide](Automation.md) covers the Mac connection, privacy,
commands and examples.

## See which film look you used

Fujifilm cameras record the film simulation, grain, white balance shift, tone
and other look settings in each JPEG and RAF. Koma shows the look beside the
camera details in Crop and Adjust, and at the lower left in Compare. Click it or
press **I** for the full list.

Koma compares those settings with eleven published recipes, listed with their
sources in [film.blood](src/film.blood). An exact match gets the recipe's name.
With one or two differences the name starts with **≈**, and the card shows
your value next to the published one. Anything further away shows its film
simulation. The camera doesn't record a recipe name, so this is always a
comparison of settings.

In Grid, open **All looks** to see just one look. It combines with **Picks**.
The menu appears when the folder has Fujifilm settings to show. Saving
an edit keeps them in the JPEG. Files that another app exported without the
camera's MakerNote have no look to show. HEIF files aren't read yet.

For a RAF, the look describes the camera's own JPEG settings. The system RAW
preview doesn't apply them.

## Formats and companion files

Koma uses the [decoders](https://developer.apple.com/documentation/imageio/cgimagesourcecopytypeidentifiers%28%29) and [encoders](https://developer.apple.com/documentation/imageio/cgimagedestinationcopytypeidentifiers%28%29) available on the current Mac. File extensions narrow the folder listing. Koma also checks the actual container. Support for a RAW extension does not guarantee that macOS recognizes every camera model.

- **In place** — JPEG, PNG, TIFF, HEIC/HEIF, AVIF, BMP and JP2. HEIF output uses HEIC. The original is archived. Koma checks the rendered file before replacing the visible one. For a transparent PNG or a 16-bit TIFF, the save checks transparency and depth.
- **TIFF companion** — WebP, JPEG XL and supported camera RAW files, including RAF, DNG, CR2, CR3, ARW and NEF. Koma uses the system interpretation of the source and writes a rendered TIFF beside it. Reopen the source or its managed TIFF to resume. For `Coast.RAF` the TIFF is `Coast.RAF.koma.tif`. A conflicting file blocks the save. Restore moves the verified TIFF into the hidden archive and leaves the source untouched.
- **Limits** — Single stills only. Edits render one image. Don't rely on layers, depth maps, gain maps or other auxiliary data surviving in a rendered file. Keep originals and make a separate backup. Specialized RAW development controls such as demosaicing are outside Koma's toolset.

## What Save does

For `DSCF0001.JPG`, Koma retains the exact camera bytes in
`.originals/DSCF0001.JPG`. It stores edit settings in
`.originals/.iris/DSCF0001.JPG/<rendered-sha256>.json` and replaces the
visible JPEG atomically. Reopening a saved edit reloads those settings and
renders from the untouched original. Recipes are keyed by the visible file's
contents. When an edit has a review note, Koma keeps the explanation
and pick flag in a matching `<rendered-sha256>.review.json` beside the
recipe. They travel with the hidden archive and stay out of the JPEG.
The app does not retain every intermediate rendered JPEG.

An upright, unrotated crop with neutral color uses `/opt/homebrew/bin/jpegtran`
when available and compatible with the file. Koma snaps the crop origin to
JPEG block boundaries. This can move the frame a few pixels on release.
Rotation, tone adjustments, unsupported metadata or a failed lossless pass
use ImageIO at 0.98 JPEG quality. These files can change size. The app
preserves capture metadata and RGB color profiles where possible. The
archived original retains all embedded data. Filesystem tags and extended
attributes do not travel with a replacement. The preview is downsampled to
a maximum of 2560 pixels on its long edge. Save uses the full source.

Work on the Mac's local APFS volume. Saves need directory locks and atomic file swaps. If an outside application changes a photo or the saved
settings no longer match, Koma stops. Keep both versions and inspect them
before retrying. For manual recovery, reveal hidden files with **⇧⌘.** in
Finder and copy the original elsewhere before doing anything else.

Keep the whole shoot together, including `.originals`. This local archive
protects against editing mistakes. A separate device still needs its own
copy. Keep the hidden folder with your backup.
Exclude `**/.originals/**` in any recursive gallery indexer to avoid duplicates.

## Build and verify

Use macOS 15 or later on Apple Silicon with the Xcode command-line tools.
From the repository root run

```sh
editor/build.sh
open Koma.app
```

The first build downloads [Blood 0.0.24](https://github.com/anomalyco/blood/releases/tag/v0.0.24)
from Anomaly, verifies the pinned SHA-256, and extracts it in `.local/toolchain`.
The build links a native static library and ad-hoc signs the local app. It
does not install a global compiler. The built app runs without a compiler
or network. Blood is pre-alpha, so keep the compiler and source version
together when upgrading.

Blood owns the crop solver, gesture and control logic, layout, format selection, JPEG marker processing, save plans, RGB histogram, CLI and MCP server.
The Swift host draws that layout in AppKit, runs ImageIO and Core Image,
and coordinates filesystem operations using CryptoKit and Darwin. The
generated C header in `.local/build` is the interface between the two.

Run `editor/build.sh test` in a logged-in Mac session with graphics access.
It builds the app and exercises native Blood tests, temporary archive and
imaging fixtures, then an AppKit window with generated 7728 × 5152 JPEGs.
It also tests the file formats, local socket and image output, then runs MCP and CLI
requests against an isolated editor with a temporary shoot.
The tests generate their own photos.

Run `editor/bench.sh` to measure an optimized build. See the
[benchmark report](Performance.md) for methodology and comparisons.
