# Editor performance

## Koma 1.5.0

The editor now draws four view labels and their icons in one toolbar. It caches fixed label widths. The existing benchmark repaints the top 52 points of the window at 2×. The median rose from 0.24 to 0.36 ms across 40 samples. A full crop redraw took 5.17 ms, down from 6.38 ms across 30 samples.

These runs used the same 12 generated 40 MP photos. They measure offscreen drawing and exclude presentation. Timings vary with system load. See [1.4.1 samples](../docs/benchmarks/v1.4.1.json) and [1.5.0 samples](../docs/benchmarks/v1.5.0.json).

## Koma 1.4.1

For the interface update, I reran the previous build and the new build on the same M4 Pro with the same 12 generated 40 MP JPEGs. The median full 2× crop redraw went from 7.16 to 6.38 ms over 30 samples. The earlier 1.4 run below was faster than either of these, so treat these as a pair of observations. The measurements vary with system load. A square save rose from 374 to 441 ms, while a save with rotation and exposure fell from 297 to 261 ms. Each save test has only four samples.

Blood now divides the dimmed area into four rectangles that meet at device pixel boundaries. The renderer fills those strips directly. During an actual crop drag, Koma can also skip repainting unchanged controls. The full redraw test still paints the entire editor on every sample and excludes that extra saving.

Raw milliseconds for [the 1.4 rerun](../docs/benchmarks/v1.4-repeat.json) and [1.4.1](../docs/benchmarks/v1.4.1.json) include the shared fixture digest.

## Koma 1.3 to 1.4

The 40 MP benchmark uses the same 12 generated JPEGs and fixture digest in both versions. These are medians in milliseconds from one run per version on an M4 Pro with macOS 26.3 and Blood 0.0.24. The second build includes Inter, the new components and the expanded format support. This measures the local editor, including the app side of agent requests. It excludes MCP transport, model time and the display compositor.

| Task | Samples per build | 1.3 (ms) | 1.4 (ms) |
| --- | ---: | ---: | ---: |
| Crop drag with full 2× redraw | 30 | 6.37 | 4.91 |
| Toolbar redraw at 2× | 40 | 0.26 | 0.23 |
| Next frame with 2× redraw | 11 | 17.20 | 14.05 |
| Agent crop proposal | 12 | 8.23 | 7.07 |
| First 12-photo contact sheet | 4 | 352.68 | 354.53 |
| Open the folder | 7 | 118.51 | 118.76 |
| Save a square crop | 4 | 471.11 | 452.30 |
| Save rotation and exposure | 4 | 238.30 | 241.81 |

The largest visible changes in this run are interactive redraws. Decode, first sheet and save times were close. Small samples and system load limit comparisons. See the full raw timings for [1.3](../docs/benchmarks/v1.3.json) and [1.4](../docs/benchmarks/v1.4.json), including control measurements. Earlier development results are below.

## Run the benchmark

Run from the repository root on macOS. Run `editor/build.sh` first if the
pinned Blood compiler is missing. Install `jpegtran` at
`/opt/homebrew/bin/jpegtran` to reproduce the lossless square-crop save.

```sh
editor/bench.sh
# To compare two builds, pass a new results file followed by a baseline.

# Compile the baseline editor sources with the current benchmark harness.
mkdir -p .local/bench
IRIS_BENCH_SOURCE=/path/to/other/checkout/editor editor/bench.sh .local/bench/baseline.json
editor/bench.sh .local/bench/current.json .local/bench/baseline.json
```

The default output is `.local/bench/latest.json`. JSON contains the raw
milliseconds for each test, the workload ID, the fixture hash, and the OS
version. With a baseline, the runner checks that the workload and fixture
match, then prints baseline median divided by current median. Ratios above
1× indicate faster completion.

## What the timer includes

- The harness generates 12 distinct 7728 × 5152 JPEGs. It opens them in the
  real editor with a detached AppKit view and uses a monotonic clock.
  Fixture generation and compilation are outside the timed sections.
- Paced browsing lets thumbnail and neighbor preparation settle between
  selections. “Ready to draw” ends once the editor has the preview. The
  paired redraw row also includes painting and flushing a full 2460 × 1600
  offscreen buffer. Cached revisits time a preview handoff. The 11-selection
  burst gives preloading no artificial pause between frames.
- Crop dragging includes a full warm 2× redraw. Exposure timing ends when
  the updated histogram is ready. Offscreen drawing excludes display
  compositing, refresh synchronization, and physical input latency.
- The first contact sheet starts with a fresh agent command handler. The
  immediate repeat uses the same handler and verifies identical output.
  These calls exercise local command processing and JPEG generation without
  socket transport or an external model.
- Saves time the existing archive and write path against fresh copies.
  The square crop uses the lossless path when `jpegtran` is available.
  Straighten plus exposure exercises a full JPEG render.

## Iris 1.1 → Koma 1.2

Apple M4 Pro, macOS 26.3, Blood 0.0.24, Swift 6.3.3 with `-O` and
whole-module optimization. Two synthetic runs per version, pooled by row.
Median and p95 are in milliseconds. Sample counts are per version.
Ratios use unrounded medians. For the two Blood rows each sample is a
per-operation average over 20,000 drags or 50 histograms. The histogram
uses 256 × 192 interleaved RGBA pixels.

| Test | n | Iris median | Koma median | Median ratio | p95 Iris → Koma |
| --- | ---: | ---: | ---: | ---: | ---: |
| Open shoot through first preview | 14 | 117.95 | 117.45 | 1.00× | 123.05 → 123.53 |
| Preloaded next photo, ready to draw | 22 | 13.80 | 0.11 | 129.41× | 15.13 → 0.12 |
| Preloaded next photo, through full redraw | 22 | 40.81 | 16.45 | 2.48× | 42.21 → 18.75 |
| Return to cached photo, ready to draw | 40 | 0.18 | 0.0037 | 46.88× | 0.29 → 0.0054 |
| 11 consecutive selections, no pauses | 6 | 1,344.09 | 735.35 | 1.83× | 1,369.78 → 744.48 |
| Drag corner and redraw the full editor | 60 | 23.63 | 7.42 | 3.19× | 26.34 → 8.35 |
| Exposure change through updated histogram | 50 | 10.44 | 7.98 | 1.31× | 13.02 → 8.92 |
| Redraw toolbar | 80 | 1.38 | 0.22 | 6.15× | 1.77 → 0.26 |
| Agent crop proposal with JPEG preview | 24 | 7.32 | 7.42 | 0.99× | 7.55 → 8.20 |
| First 12-photo contact sheet | 8 | 1,405.88 | 348.54 | 4.03× | 1,432.98 → 354.18 |
| Repeat 12-photo contact sheet | 8 | 1,350.73 | 8.16 | 165.51× | 1,373.35 → 9.13 |
| First square crop save, lossless | 8 | 422.33 | 426.66 | 0.99× | 464.99 → 468.02 |
| First save with straighten and exposure | 8 | 223.74 | 235.99 | 0.95× | 373.71 → 366.50 |
| Blood corner drag alone | 50 | 0.000057 | 0.000057 | 1.01× | 0.000067 → 0.000059 |
| Blood histogram alone | 50 | 0.0398 | 0.0304 | 1.31× | 0.0475 → 0.0311 |
| Downsample and calculate histogram | 50 | 0.16 | 0.13 | 1.20× | 0.19 → 0.15 |
| Read and verify original | 18 | 9.87 | 9.22 | 1.07× | 11.79 → 10.12 |
| Decode preview from JPEG | 18 | 107.28 | 107.33 | 1.00× | 109.41 → 109.73 |
| Empty background task and callback | 60 | 0.0117 | 0.0151 | 0.78× | 0.0204 → 0.0217 |

Use the full redraw row for paced browsing. The larger ready-to-draw and
cached revisit ratios describe work done before drawing, and the repeat
contact-sheet ratio describes cache hits within one handler. Initial open
and JPEG decode moved little. The save write path is unchanged. Square
save was effectively flat, while the straighten-and-exposure median and
agent crop proposal were slower. Small sample counts, synthetic image
content, and local filesystem caches limit how far these results
generalize.

## What changed

- The loader keeps an in-flight neighbor decode and rechecks the file
  before promoting its preview. Saves still verify full content digests.
- The editor caches the photo under the moving crop at the actual output
  scale and color space. It shadows four narrow edges, caches symbol
  images, and repaints fewer controls on hover. The backdrop cache holds
  one surface of at most eight million pixels.
- Core Image renders adjustments into a directly drawable bitmap.
  The histogram runs in Adjust and uses packed RGBA reads in Blood.
- Four workers build contact sheets in filmstrip order. A 32 MiB
  thumbnail cache checks the source version and current edit on reuse.
