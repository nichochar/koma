import AppKit

extension Editor {
    func setGrid(_ visible: Bool) {
        guard visible != (reviewGrid != nil), !saving, drag == nil else { return }
        if visible {
            guard !files.isEmpty else { return }
            cancelQuestion()
            focus = false
            cancelGesture()
            filmCard?.close()
            setHover(0)
            let top = iris_header_height()
            let gallery = ReviewGrid(editor: self, size: CGSize(width: bounds.width, height: bounds.height - top - shortcutHeight))
            gallery.setFrameOrigin(CGPoint(x: 0, y: top))
            reviewGrid = gallery
            addSubview(gallery)
            window?.makeFirstResponder(gallery)
        } else {
            reviewGrid?.stop()
            reviewGrid?.removeFromSuperview()
            reviewGrid = nil
            window?.makeFirstResponder(self)
            updateTone()
        }
        needsDisplay = true
    }

    func openGridPhoto(_ position: Int) {
        guard reviewGrid != nil, files.indices.contains(position), !saving else { return }
        navigate(.compare, selection: position)
    }

    // Menu items and tabs select a destination. Only keyboard shortcuts
    // toggle or go back. Agent requests retain the revision-checked file.
    func navigate(_ destination: Workspace, selection: Int? = nil) {
        guard !saving, drag == nil, !files.isEmpty else { return }
        if destination != .compare { cancelQuestion() }
        if destination == .grid { setGrid(true); return }
        if workspace == destination && !focus && zoom == nil { return }
        filmCard?.close()
        setGrid(false)
        canvasView = destination
        if destination != .compare { lastPanel = destination }
        focus = false
        lastChange = nil
        scrollAmount = 0
        setHover(0)
        backdrop.clear()
        if let selection, selection != index { select(selection) }
        else { cancelGesture() }
    }

    func setCompare(_ enabled: Bool) {
        navigate(enabled ? .compare : lastPanel)
    }

    private func route(_ id: Int32) -> Int32 {
        guard !saving else { return 0 }
        let allowed: Bool
        switch id {
        case 2: allowed = draft?.undo.isEmpty == false
        case 3: allowed = draft?.redo.isEmpty == false
        case 6: allowed = draft?.dirty == true
        case 13:
            guard let doc = draft else { return 0 }
            allowed = !doc.revision.matches(doc.revision.changed(13, Double(mode)))
        case 16, 19: allowed = hasCompareOutline && !(canMatchCrop && matchCrop)
        case 34: allowed = canMatchCrop
        case 39, 44: allowed = (draft?.versionCount ?? 1) > 1
        case 36: allowed = draft != nil && asking == nil
        case 35: allowed = draft?.film != nil
        case 14: allowed = draft?.record.edit != nil
        case 17: allowed = draft?.dirty == true || drafts.values.contains(where: \.dirty)
        default: allowed = true
        }
        return iris_route(id, Int32(index), Int32(files.count), workspace.rawValue, focus, preview != nil, allowed)
    }

    func canUse(_ id: Int32) -> Bool { route(id) != 0 }

    private static let controlHints: [Int32: String] = [
        1: "Open folder or photo   ⌘O", 2: "Undo   ⌘Z", 3: "Redo   ⇧⌘Z", 4: "Hold to see the original   Space",
        5: "Toggle clean preview   F", 6: "Save edit and keep the original   ⌘S",
        7: "Previous photo   ←", 8: "Next photo   →", 10: "Crop and straighten   C", 11: "Light and color   E",
        12: "Swap aspect orientation   X", 13: "Reset this panel", 14: "Restore original   R",
        15: "Compare before and after   V", 16: "Toggle the crop outline   O", 17: "Save all edits…",
        18: "Review photos and picks   G", 35: "Film settings from the camera   I", 34: "Use the same framing to compare light and color   M",
        36: "Move photo and matching RAW to Trash…   ⌫", 37: "Ask AI for another version   A",
        38: "Compare versions   [ ]",
        30: "Drag the scale or scroll to straighten. Shift for precision. Double-click to level.",
        31: "Draw a line along a horizon or a vertical edge   H", 40: "Rule of thirds", 41: "Golden ratio",
        32: "Rotate left   ⌘[", 33: "Rotate right   ⌘]", 42: "Fine grid", 43: "Hide guides",
    ]

    func hint(_ id: Int32) -> String? {
        if id == 90 { return (showsShortcuts ? "Hide" : "Show") + " keyboard shortcuts   ?" }
        if id == 1, let folder { return folder.lastPathComponent + "   ⌘O" }
        if id == 6, let doc = draft, doc.format.isCompanion, doc.dirty && doc.savePlan != 0 {
            return "Save \(doc.record.outputURL.lastPathComponent) beside the original   ⌘S"
        }
        if id >= 100 && Int(id - 100) < files.count { return files[Int(id - 100)].lastPathComponent }
        if (50...55).contains(id) { return "Double-click to reset. Hold Shift while dragging for precision." }
        return Self.controlHints[id]
    }

    func pointer(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    func item(at p: CGPoint) -> iris_Item? {
        layoutItems()
        let slot = iris_hit_index(items, items.count, p.x, p.y)
        return slot < 0 ? nil : items[Int(slot)]
    }

    func setHover(_ id: Int32) {
        guard hover != id else { return }
        for item in items where item.id != 0 && (item.id == hover || item.id == id) {
            switch item.kind {
            case 1, 5, 6, 8, 9, 10, 14:
                setNeedsDisplay(item.rect.insetBy(dx: -5, dy: -5))
            default:
                break
            }
        }
        hover = id
    }

    private func setPressed(_ id: Int32) {
        guard pressedControl != id else { return }
        for item in items where item.id != 0 && (item.id == pressedControl || item.id == id) {
            setNeedsDisplay(item.rect.insetBy(dx: -5, dy: -5))
        }
        pressedControl = id
    }

    private func pointerPlan(_ e: NSEvent, _ point: CGPoint, _ item: iris_Item, doubleClick: Bool) -> iris_PointerPlan {
        var target = item
        var recipe = item.id == 80 ? (draft?.revision ?? iris_Recipe()) : iris_Recipe()
        return iris_pointer(&recipe, &target, point.x, point.y, focus, mode != 0, zoom != nil,
                            horizon, e.modifierFlags.contains(.option), doubleClick)
    }

    func track(_ e: NSEvent) {
        let p = pointer(e)
        if let reviewGrid, reviewGrid.frame.contains(p) { setHover(0); return }
        let target = item(at: p)
        setHover(target?.id ?? 0)
        guard let target, canUse(target.id) else { NSCursor.arrow.set(); return }
        switch pointerPlan(e, p, target, doubleClick: false).cursor {
        case 1: NSCursor.zoomIn.set()
        case 2: NSCursor.zoomOut.set()
        case 3: NSCursor.crosshair.set()
        case 4: NSCursor.openHand.set()
        case 5: NSCursor.resizeUpDown.set()
        case 6: NSCursor.resizeLeftRight.set()
        default: NSCursor.pointingHand.set()
        }
    }

    func press(_ e: NSEvent) {
        setPressed(0)
        let p = pointer(e)
        guard let t = item(at: p) else {
            if p.y < iris_header_height() { window?.performDrag(with: e) }
            return
        }
        guard canUse(t.id), drag == nil else { return }
        let plan = pointerPlan(e, p, t, doubleClick: e.clickCount == 2)
        if t.id != 80 { setPressed(t.id) }
        if plan.action == 0 {
            action(t.id, fromMouse: true)
            return
        }
        if plan.action == 1 {
            before = true
            needsDisplay = true
            return
        }
        guard let doc = draft, !before else { return }
        switch plan.action {
        case 2: change(t.id, 0)
        case 3:
            if plan.cursor == 4 { NSCursor.closedHand.set() }
            lastChange = nil
            let transform = iris_Projection(x: plan.x, y: plan.y, scale: plan.scale)
            drag = Gesture(item: t, start: p, previous: doc.revision, transform: transform,
                           handle: plan.handle, end: p, fine: e.modifierFlags.contains(.shift))
            if (50...55).contains(t.id) { updateDrag(e) }
        case 4, 5:
            zoom = plan.action == 4 ? CGPoint(x: plan.x, y: plan.y) : nil
            setNeedsDisplay(t.rect)
        default: break
        }
    }

    func updateDrag(_ e: NSEvent) {
        guard var d = drag, let doc = draft, !saving else { return }
        let pt = pointer(e)
        let dx = pt.x - d.start.x
        let dy = pt.y - d.start.y
        d.end = pt
        drag = d
        var next = d.previous
        if horizon && d.item.id == 80 {
            setNeedsDisplay(d.item.rect)
            return
        }
        var transform = d.transform
        var target = d.item
        iris_gesture(&next, &target, &transform, d.handle, d.start.x, d.start.y, dx, dy, d.fine)
        // A moving frame changes the mask and dimensions. Repaint the
        // rest only when Save or Reset changes state, and on release.
        if target.id == 80 && mode == 0 {
            let dirty = doc.dirty
            let reset = canUse(13)
            doc.revision = next
            if dirty == doc.dirty && reset == canUse(13) {
                for item in items where item.kind == 4 || item.kind == 12 {
                    setNeedsDisplay(item.rect)
                }
            } else {
                needsDisplay = true
            }
            return
        }
        doc.revision = next
        updateTone()
    }

    func release(_ e: NSEvent) {
        setPressed(0)
        if before {
            before = false
            needsDisplay = true
        }
        defer { track(e) }
        guard let d = drag, let doc = draft else { return }
        if horizon && d.item.id == 80 {
            let p = pointer(e)
            doc.revision = d.previous.changed(31, p.x - d.start.x, p.y - d.start.y)
            horizon = false
        }
        doc.checkpoint(from: d.previous, align: d.item.id == 80 || d.item.id == 30)
        drag = nil
        updateTone()
    }

    func cancelGesture() {
        setPressed(0)
        if let drag { draft?.revision = drag.previous }
        drag = nil
        horizon = false
        before = false
        zoom = nil
        updateTone()
    }

    func change(_ id: Int32, _ a: Double, coalesce: Bool = false) {
        guard let doc = draft, !saving, !comparing, reviewGrid == nil else { return }
        let old = doc.revision
        doc.revision = old.changed(id, a)
        let now = ProcessInfo.processInfo.systemUptime
        if coalesce, let (last, time) = lastChange, id == last && now - time < 0.35 {
            doc.redo.removeAll()
        } else {
            doc.checkpoint(from: old, align: id < 50)
        }
        lastChange = coalesce ? (id, now) : nil
        updateTone()
    }

    // UI actions are gated by the active workspace. A revision-checked
    // agent can also address the selected document while browsing Grid.
    @discardableResult
    func travelHistory(forward: Bool) -> Bool {
        guard !saving, drag == nil, let doc = draft, preview != nil,
              !(forward ? doc.redo : doc.undo).isEmpty else { return false }
        lastChange = nil
        before = false
        zoom = nil
        horizon = false
        doc.travel(forward: forward)
        updateTone()
        return true
    }

    func action(_ command: Int32, fromMouse: Bool = false) {
        if !fromMouse { setPressed(0) }
        let id = route(command)
        guard id != 0, drag == nil else { return }
        if id == 90 { shortcuts(); return }
        if let destination = Workspace.allCases.first(where: { $0.command == id }) {
            navigate(destination, selection: reviewGrid?.selectedIndex)
            return
        }
        defer { needsDisplay = true }
        lastChange = nil
        zoom = nil
        before = false
        if id != 31 { horizon = false }
        switch id {
        case 1: choose()
        case 2, 3: travelHistory(forward: id == 3)
        case 5: focus.toggle()
        case 6: save(advance: false)
        case 12, 13, 20...25, 32, 33: change(id, Double(mode))
        case 14: save(advance: false, restore: true)
        case 34: matchCrop.toggle()
        case 35: toggleFilmCard()
        case 36: confirmTrash()
        case 37: askForVersion()
        case 38: showVersions()
        case 39, 44: cycleVersion(id == 39 ? -1 : 1)
        case 16: compareOutline.toggle()
        case 17: saveAllDrafts()
        case 31:
            canvasView = .crop
            lastPanel = .crop
            focus = false
            horizon.toggle()
        case 40...43: grid = id - 40
        case 100...Int32.max: select(Int(id - 100))
        default: break
        }
    }

    func key(_ e: NSEvent) {
        if e.keyCode != 53 && (saving || drag != nil || e.modifierFlags.contains(.command)) { return }
        setPressed(0)
        if e.keyCode == 53, asking != nil { cancelQuestion(); flash("Request cancelled"); return }
        if e.keyCode == 53, let filmCard, filmCard.isShown {
            filmCard.close()
            return
        }
        let bytes = e.charactersIgnoringModifiers?.utf8
        var ascii = bytes?.count == 1 ? Int32(bytes?.first ?? 0) : 0
        if ascii == 71 || ascii == 103 { ascii = e.modifierFlags.contains(.shift) ? 71 : 103 }
        if let gallery = reviewGrid {
            switch e.keyCode {
            case 53: setGrid(false); return
            case 36, 76:
                if !e.isARepeat, let chosen = gallery.selectedIndex { openGridPhoto(chosen) }
                return
            default: break
            }
        }
        let command = iris_key(Int32(e.keyCode), ascii, e.isARepeat, comparing, focus, mode, grid)
        switch command {
        case 0: return
        case -1:
            if zoom == nil && drag == nil && !horizon { focus = false }
            cancelGesture()
        case -2: save(advance: true)
        case -5: navigate(lastPanel)
        case 18: setGrid(reviewGrid == nil)
        case -3, -4:
            change(30, (draft?.revision.number(30) ?? 0) + (command == -3 ? -0.1 : 0.1), coalesce: true)
        case 4:
            guard canUse(4) else { return }
            before = true
            needsDisplay = true
        default: action(command)
        }
    }

    func scroll(_ e: NSEvent) {
        guard !saving, drag == nil else { return }
        let p = pointer(e)
        let id = item(at: p)?.id ?? 0
        let delta = iris_scroll(id, e.scrollingDeltaX, e.scrollingDeltaY, e.hasPreciseScrollingDeltas)
        if id == 30 || (50...55).contains(id) {
            if e.momentumPhase != [] { return }
            let value = (draft?.revision.number(id) ?? 0) + delta
            change(id, value, coalesce: true)
        } else if !focus,
            let shelf = items.last(where: {
                $0.kind == 0 && $0.value == 1 && $0.rect.maxY == bounds.maxY - shortcutHeight
            }), shelf.rect.contains(p)
        {
            let next = iris_scroll_strip(&scrollAmount, delta, bounds.width, Int32(files.count), first)
            if first != next {
                first = next
                setNeedsDisplay(shelf.rect)
            }
        }
    }

    @objc func shortcuts() {
        guard !saving, drag == nil, window?.attachedSheet == nil else { return }
        setShortcuts(!showsShortcuts, remember: true)
    }

    func setShortcuts(_ visible: Bool, remember: Bool) {
        guard visible != showsShortcuts else { return }
        showsShortcuts = visible
        if remember { UserDefaults.standard.set(visible, forKey: Self.shortcutsKey) }
        filmCard?.close()
        setHover(0)
        setPressed(0)
        if let gallery = reviewGrid {
            gallery.setFrameSize(CGSize(width: bounds.width, height: bounds.height - iris_header_height() - shortcutHeight))
            gallery.needsLayout = true
            gallery.needsDisplay = true
        }
        needsDisplay = true
    }
}
