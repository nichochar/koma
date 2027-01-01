# Koma design principles

- **Give the photo the most room.** Use neutral surfaces around it. Save the accent for the primary action, the active frame and precise feedback.
- **Keep navigation still.** Crop, Adjust, Compare and Grid are four views of the same shoot. Keep their order and position. Disable unavailable actions in place.
- **Let spacing do the work.** Use regular type throughout. Group related controls with proximity, contrast and fine rules. Hover and selection change the surface without moving the label.
- **Fit the whole label.** Allow room for the text, icon, shortcut and both side insets. Remove optional detail first when space is tight.
- **Make browsing reversible.** Keep ordinary navigation in the window. Let people look around and return without committing a selection. Reserve dialogs for decisions such as saving a batch.
- **Show the same edit to everyone.** People and agents share one draft. Show what actually changed, including light and color. Explain the edit when a note is available.

![Koma’s four views share one toolbar. Grid shows the current drafts with an optional Picks filter.](assets/koma-grid.jpg)

## Component contract

- [components.blood](../editor/src/components.blood) defines type roles, colors by role, sizing and feedback. [Paint.swift](../editor/Paint.swift) resolves the active palette, loads Inter from the bundle and draws controls with AppKit. Call `surface`, `textLabel` and `iconTitle` with a role. New variants belong in the component definitions.
- The [editor](../editor/src/layout.blood) owns the shared toolbar. [Compare](../editor/src/review.blood) adds its own canvas to that display list. [Grid](../editor/src/grid.blood) lays out a scrollable view clipped below the toolbar. A control's rectangle is its hit area. Small icons sit inside the control and keep the larger target.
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
- Grid uses the same selected surface for All and Picks as the view switcher. AppKit supplies the radio buttons' keyboard and accessibility behavior.

The inspector uses 20 points of horizontal padding. Actions are 32 points high. Segments sit 2 points inside a 32-point track. Give labeled actions at least 12 points on each side of the whole group. Align the toolbar divider with the inspector edge, even when switching to a view that hides the inspector. Let the Save button use the available width and hide its shortcut when space is tight. Below 1120 points, drop the switcher icons and keep all four labels visible. A 6-point gap separates related actions. Section spacing moves from 20 to 16 points in compact windows. Component corners use a 6-point radius and 0.75-point borders.

Keep photo dimensions in the same neutral caption color on both sides of Compare. Use a quieter caption for the settings under a review note. Each pane centers the full caption and action group under its photo. Actions use equal 116 × 28 point targets with 6 points between them. The optional shortcut row reserves its own space and gives it back to the workspace when hidden.

## Review changes

Run `editor/build.sh test`. Check small and large widths, selection, mouse hover and press, disabled actions, long names and notes, and keyboard-only editing. The tests measure labels in the embedded font, check the toolbar across widths and views, exercise clicks and keys, and compare rendered pixels for color edits. Check the running Mac window too. A child view can paint over a correct layout. Check a full redraw with `editor/bench.sh` after touching the paint path.

For background, see Apple’s [typography](https://developer.apple.com/design/human-interface-guidelines/typography), [button](https://developer.apple.com/design/human-interface-guidelines/buttons), [toolbar](https://developer.apple.com/design/human-interface-guidelines/toolbars), [modality](https://developer.apple.com/design/human-interface-guidelines/modality) and [segmented control](https://developer.apple.com/design/human-interface-guidelines/segmented-controls) guidance.
