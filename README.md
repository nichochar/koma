<p align="center"><img src="docs/assets/koma.png" width="106" alt=""></p>
<h1 align="center">Koma</h1>
<p align="center"><strong>An agent-first photo editor for Mac.</strong><br>Ask AI for a new crop or let your agent edit a folder. You choose what to save.</p>

<p align="center">
  <a href="https://getkoma.pages.dev/download/latest/Koma-macOS-arm64.zip"><strong>Download Koma for Mac</strong></a> ·
  <a href="https://getkoma.pages.dev/">Try the demo</a> ·
  <a href="#ask-ai-in-compare">Ask AI</a> ·
  <a href="#connect-your-agent">Connect an agent</a> ·
  <a href="skills/koma-review/SKILL.md">Review skill</a> ·
  <a href="#build-from-source">Build from source</a>
  <br><sub>Apple silicon · macOS 15 or later · MIT</sub>
</p>

![Koma comparing the original lighthouse photo with a tighter, warmer second version. The shortcut row is visible below the filmstrip.](docs/assets/koma-compare.jpg)

> “Look through this folder. Crop each photo individually, star your favorites, and tell me what you changed. Leave everything as drafts.”

Your agent can review contact sheets, try crops, adjust light and color, and leave a note on each edit. Open Compare to see the original beside the draft. You can move a slider yourself or ask for another version.

I built Koma for the gap between getting JPEGs off my camera and syncing them. I wanted to fix a few frames, keep the filenames and move on. There's no catalog to import into or export folder to sort through.

## Get started

1. **[Download the Mac ZIP](https://getkoma.pages.dev/download/latest/Koma-macOS-arm64.zip)**, unzip it and drag **Koma.app** to **Applications**.
2. Open Koma. The public build is ad-hoc signed and **hasn't been notarized by Apple**. If macOS blocks it, first verify the download against the [release checksums](https://github.com/nichochar/koma/releases/latest/download/SHA256SUMS). If you trust it, follow [Apple's Open Anyway instructions](https://support.apple.com/en-us/102445) in **System Settings → Privacy & Security**. You can also [build locally](#build-from-source).
3. Press **⌘O** and choose a folder of photos. Opening a single photo also makes its neighbors in that folder available. Start with a copy of a small shoot.
4. **[Ask AI about one photo](#ask-ai-in-compare)**, **[connect an agent](#connect-your-agent)** for the whole folder, or press **C** to crop by hand. Manual editing works offline.

Starting with version 1.6, Koma checks GitHub for signed updates and asks before installing. Use **Koma → Check for Updates…** to check now or **Koma → Automatically Check for Updates** to turn off automatic checks. If you have 1.5 or earlier, download the current app once.

![Open a folder, ask your agent, compare drafts, save the edits.](docs/assets/workflow.svg)

## Ask AI in Compare

Press <kbd>V</kbd> for Compare, then <kbd>A</kbd> for Ask AI.

> Crop closer to the lighthouse, but keep the bend in the road. Make it a little warmer.

![Ask AI open on the wider lighthouse crop, with the request typed into the prompt.](docs/assets/koma-ask.jpg)

Press <kbd>Return</kbd> to send. Each new edit gets its own version. Switch between them with <kbd>[</kbd> and <kbd>]</kbd>, then press <kbd>⌘S</kbd> to save the one you like.

Toggle the shortcut row with <kbd>?</kbd>. It stays visible while you work, and Koma remembers your choice.

Ask AI needs a signed-in [Codex CLI](https://developers.openai.com/codex/cli/). It sends your prompt, two previews and edit context to Codex. You can skip the MCP setup below for single photos. [How requests and versions work](editor/Automation.md#ask-ai-in-compare)

## Connect your agent

Koma ships a local [Model Context Protocol](editor/Automation.md) server. Your agent supplies the vision model. It can do the entire photo workflow through **12 tools**, from the first contact sheet through crop, straighten, light and color, picks, comparison, undo, save and restore. You choose the folder and the agent's access level in Koma.

**For Codex**, with the app in Applications, run this once in Terminal.

```sh
codex mcp add koma -- /Applications/Koma.app/Contents/MacOS/koma-mcp mcp
```

**For other MCP clients**, use **Agents → Connect an Agent… → Copy MCP command**. Choose a client that can show the model image results. The [agent guide](editor/Automation.md#connect-a-client) includes configuration, CLI examples and the full `iris_` tool reference.

**Add the optional [Koma Review skill](skills/koma-review/SKILL.md)** to teach Codex how to frame a sequence, check each result and leave useful notes. [Download the skill ZIP](https://getkoma.pages.dev/download/latest/koma-review.zip) and put the unzipped `koma-review` folder in `~/.agents/skills/`. Or run this from the source checkout for a first install.

```sh
mkdir -p ~/.agents/skills
cp -R skills/koma-review ~/.agents/skills/
```

Start a fresh chat with Koma open. Try **“Use $koma-review on this folder. Keep the horizon level and leave breathing room around the birds. Show me the best one in Compare.”**

**You control writes.** Koma starts in **Agents → Drafts Only**. Switch to **Edit and Save** to let the agent save or restore individual files without another dialog. **Pause Access** disconnects local clients. Any process running under your Mac account with socket access can use enabled tools. Previews omit EXIF and GPS. Your agent may send the pictures, filenames and notes to its model provider.

## Take over at any point

**Crop · Adjust · Compare · Grid** stay in the same place as you work. Compare shows the camera original and the current result with the actual changes underneath, whether you moved the sliders or an agent did.

| I want to… | In Koma |
| --- | --- |
| Work through a folder | **←** and **→** browse photos. **Return** saves the current edit and advances, or skips an unchanged photo. |
| Review the whole shoot | **G** opens Grid from any view. Choose **Picks** to see the stars. Click a photo to compare it. |
| Review light and color | **V** opens Compare. If the framing also changed, **M** matches the crop on both sides. |
| Try a different edit | In Compare, **A** opens [Ask AI](#ask-ai-in-compare). **⇧⌘J** opens Versions to duplicate an edit by hand. |
| Cull a shot | In Compare, press **Delete**. Check the listed files. **Return** moves the group to Trash. **Esc** cancels. |
| See exactly what was cut | Toggle **O** in Compare or hold **Space** for the original. |
| Refine a draft | **C** to crop, **⇧G** to cycle guides, **H** to trace a horizon, **E** for light and color. |
| Know which Fujifilm look I shot with | Read its name beside the camera details and press **I** for every setting. In Grid, filter the shoot by look. |
| Undo the last edit on this photo | **⌘Z** works for your edits and the agent's. |
| Keep one or all | **⌘S** saves the current draft. **⇧⌘S** reviews all pending edits, including unstarred and manual drafts. |
| Get the camera file back | **R** asks for confirmation before restoring the original. |

![Koma cropping a puffin with the rest of the photo dimmed and golden ratio guides visible.](docs/assets/koma-crop.jpg)

<details>
<summary>See the light and color controls</summary>

![Koma's Adjust panel beside an Icelandic sea stack with a histogram and six controls.](docs/assets/koma-adjust.jpg)

</details>

<details>
<summary>See the whole shoot in Grid</summary>

![Twelve North Atlantic photos in the same window, with a filter for the two starred picks.](docs/assets/koma-grid.jpg)

</details>

## What happens to my files?

Drafts live in memory. Save writes the selected version of each photo and keeps alternate recipes on this Mac. If the current version is already saved, choose **Versions → Keep alternate versions on this Mac** before quitting.

Trash moves the visible photo and its matching JPEG or RAW into one recoverable folder. Koma looks for a unique same-name pair in the shoot and its RAW folder. The confirmation lists every file, including any Koma TIFF. Archived originals stay in place.

For formats Koma writes in place, it keeps the filename and archives the exact original bytes in a hidden folder. Reopening a saved edit starts from those original bytes, so repeated adjustments avoid stacking JPEG compression.

![Saving Coast.jpg keeps the edited photo under the same name and the original at .originals/Coast.jpg.](docs/assets/saving.svg)

| Input | Where the edit goes |
| --- | --- |
| JPEG, PNG, TIFF, HEIC/HEIF, AVIF, BMP, JPEG 2000 (.jp2) | The same filename. The original moves into `.originals/`. |
| Camera RAW (including supported Fuji RAF, DNG, CR2, NEF and ARW), WebP, JPEG XL | A separate TIFF next to the source. For example, editing `Coast.RAF` creates `Coast.RAF.koma.tif`. The RAW file stays untouched. |

Koma edits **single still images**. Available decoders, encoders and RAW camera models depend on your Mac. A RAW preview uses the system rendering. Koma skips unsupported formats and refuses multi-frame files. [Format details](editor/README.md#formats-and-companion-files)

Keep `.originals` with the shoot. It also holds edit settings and saved notes. Keep a separate backup too. Koma doesn't sync your files. [How saving, metadata and recovery work](editor/README.md#what-save-does)

## What you need

| | Requirements |
| --- | --- |
| Mac | Apple silicon (M1 or newer), macOS 15 Sequoia or later. |
| Photos | A writable local APFS folder with room for the edits and originals. Koma reads one level. |
| Ask AI | A signed-in Codex CLI with image input. |
| Folder review | A vision-capable MCP client. The native Blood server is bundled with Koma. |
| Optional lossless crops | [Homebrew jpeg-turbo](https://formulae.brew.sh/formula/jpeg-turbo) via `brew install jpeg-turbo`. Koma looks for `/opt/homebrew/bin/jpegtran`. |

Eligible upright, unrotated JPEG crops can snap to JPEG block boundaries for a lossless save. Without `jpegtran`, or for rotation, tone changes and incompatible files, Koma writes a quality-98 JPEG. File sizes can change. The status bar shows the planned save method and output dimensions.

## Build from source

With the Xcode Command Line Tools installed (`xcode-select --install`) on an Apple silicon Mac, run

```sh
git clone https://github.com/nichochar/koma.git
cd koma
editor/build.sh
open Koma.app
```

The first build downloads [Blood 0.0.24](https://github.com/anomalyco/blood/releases/tag/v0.0.24), checks its SHA-256 and keeps it under `.local/`. Blood powers [the editor core](editor/src), including geometry, format policy, JPEG metadata, layout, controls, batch save decisions and histogram math. It also powers [the MCP server and CLI](bridge/src). Swift hosts AppKit, ImageIO, Core Image, file operations and live editor state. The [design system](docs/design.md) defines shared controls and type roles in Blood.

- `editor/build.sh test` runs the native tests, a generated shoot and an isolated MCP session in a logged-in Mac desktop session.
- `editor/bench.sh` runs the [40 MP benchmarks](editor/Performance.md).
- `editor/package.sh` tests and packages the app, skill and checksums in `.local/dist/`.

[Editor guide](editor/README.md) · [Agent tools](editor/Automation.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE) · [Photography credits](docs/photography.md)
