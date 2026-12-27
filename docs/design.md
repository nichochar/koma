# Koma interface

The photo gets the most space. The inspector groups related decisions together and every panel uses the same type, dimensions and control states. Compare and Crop have the same button sizes so they feel like two views of one file.

![The inspector uses a segmented control for Crop and Adjust, a grid of aspect ratios, and three paired actions under the angle scale.](assets/koma-crop.jpg)

## Component contract

- [components.blood](../editor/src/components.blood) defines type roles, colors by role, sizing and feedback. [Paint.swift](../editor/Paint.swift) resolves the active palette, loads Inter from the bundle and draws controls with AppKit. Call `surface`, `textLabel` and `iconTitle` with a role. New variants belong in the component definitions.
- The [editor](../editor/src/layout.blood) and [review](../editor/src/review.blood) layouts write directly to a reusable display list. A control's rectangle is its hit area. Small icons sit inside the control and keep the larger target.
- [input.blood](../editor/src/input.blood) routes keys, cursors and gestures. Hover and press invalidate just the affected controls. Disabled controls ignore interaction. Esc and window deactivation clear pressed state.

## Measurements

| Role | Size in Mac points | Use |
| --- | --- | --- |
| Caption | 11.5 | Secondary details, shortcut hints, slider values |
| Label | 13 | Reading text |
| Control | 13 | Every button, including Save, tool names and options |
| Heading | 13 | Section titles and the current filename |
| Review | 15 | Agent note, with smaller roles for long notes |
| Brand | 17 | Koma and sheet title |
| Title | 24 | Empty folder view |

Use [Inter](https://rsms.me/inter/) Regular at weight 400 and optical size 14 for all app text. The fallback is the regular system font. Buttons, section headings and labels all use 13 points with −0.05 points of tracking. Keep numerals tabular for dimensions, counts and slider values. Selecting or hovering a button never changes its font or moves its label.

## States and emphasis

- Group controls with space and fine rules. Use light ink for the task, softer gray for context and quiet gray for unavailable actions.
- Keep neutral surfaces around the photo. A selected tab or option gets a lighter fill and a fine edge. A one-point shadow lifts buttons off the panel. Pressing a button removes its shadow. Hover and press have distinct fills even on a selected choice.
- Reserve Pollen or the chosen accent for the primary action, the active frame, edit feedback and precise indicators such as the angle needle. Buttons that switch modes use the same gray selection treatment across palettes.
- Review uses the same surfaces for All, Picks and Done. AppKit supplies the radio buttons' keyboard and accessibility behavior.

The inspector uses 20 points of horizontal padding. Actions are 32 points high. The two options in a 32-point segmented control have 2 points of inset. A 6-point gap separates related actions. Section spacing moves from 20 to 16 points in compact windows. Component corners use a 6-point radius and 0.75-point borders.

## Review changes

Run `editor/build.sh test`. Check small and large widths, selection, mouse hover and press, disabled actions, long names and notes, and keyboard-only editing. The tests check overlapping hit targets, the embedded font, number widths and press cancellation. Check a full redraw with `editor/bench.sh` after touching the paint path.

For background, see Apple’s [typography](https://developer.apple.com/design/human-interface-guidelines/typography), [button](https://developer.apple.com/design/human-interface-guidelines/buttons) and [segmented control](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) guidance.
