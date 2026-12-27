# Contributing to Koma

Start with the [build instructions](README.md#build-from-source). Work on copies of photos or use the generated fixtures. Keep private shoots, previews, filenames, credentials and local MCP configurations out of commits and issue reports.

- For interface changes, start with the [design principles](docs/design.md) and reuse the shared controls.
- For editor changes, run `editor/build.sh test` in a logged-in Mac session. Add a regression test next to the relevant tests in `editor/tests` or `editor/src`.
- If a photo operation changes, check both the Mac controls and the agent path. The two should agree on the resulting pixels, draft history and save behavior. Keep access controls and stale revision checks in place.
- For changes to the agent interface, update [the reference](editor/Automation.md) and check [the review skill](skills/koma-review/SKILL.md). Use an isolated shoot for end-to-end tests.
- When reporting a bug, include the Koma version, macOS version, steps and expected result. For performance changes include the workload and timings.

For screenshots use a generated or licensed example with attribution. The [photography credits](docs/photography.md) list the sample images used in this repo.
