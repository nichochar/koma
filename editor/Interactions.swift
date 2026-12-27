import AppKit

extension Editor {
    func canUse(_ id: Int32) -> Bool {
        if saving { return false }
        if id >= 100 || id == 1 || id == 5 { return true }
        if id == 7 { return index > 0 }
        if id == 8 { return index + 1 < files.count }
        if id == 15 || id == 18 { return !files.isEmpty }
        if id == 16 || id == 19 { return comparing && !focus && preview != nil }
        if id == 29 { return comparing && preview != nil }
        if id == 17 { return drafts.values.contains(where: \.dirty) }
        if comparing && (id == 10 || id == 11) { return true }
        if comparing && ![2, 3, 4, 6].contains(id) { return false }
        guard let doc = draft, preview != nil else { return false }
        switch id {
        case 2: return !doc.undo.isEmpty
        case 3: return !doc.redo.isEmpty
        case 6: return doc.dirty
        case 13: return !doc.revision.matches(doc.revision.changed(13, Double(mode)))
        case 14: return doc.record.edit != nil
        default: return true
        }
    }

    func hint(_ id: Int32) -> String? {
        let names: [Int32: String] = [
            1: "Open folder or JPEG   ⌘O", 2: "Undo   ⌘Z", 3: "Redo   ⇧⌘Z", 4: "Hold to see the original   Space",
            5: "Toggle clean preview   F", 6: "Save in place and keep the camera original   ⌘S",
            7: "Previous photo   ←", 8: "Next photo   →", 10: "Crop and straighten   C", 11: "Light and color   E",
            12: "Swap aspect orientation   X", 13: "Reset this panel", 14: "Restore original JPEG   R",
            15: "Compare before and after   V", 16: "Toggle the crop outline   O", 17: "Save all edits…",
            18: "Review photos and picks   G",
            30: "Drag the scale or scroll to straighten. Shift for precision. Double-click to level.",
            31: "Draw a line along a horizon or a vertical edge   H", 40: "Rule of thirds", 41: "Golden ratio",
            32: "Rotate left   ⌘[", 33: "Rotate right   ⌘]", 42: "Fine grid", 43: "Hide guides",
        ]
        if id >= 100 && Int(id - 100) < files.count { return files[Int(id - 100)].lastPathComponent }
        if (50...55).contains(id) { return "Double-click to reset. Hold Shift while dragging for precision." }
        return names[id]
    }

    func pointer(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    func item(at p: CGPoint) -> iris_Item? {
        layoutItems()
        let id = iris_hit(items, items.count, p.x, p.y)
        return id == 0 ? nil : items.first { $0.id == id }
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

    func track(_ e: NSEvent) {
        let p = pointer(e)
        let t = item(at: p)
        let id = t?.id ?? 0
        setHover(id)
        guard id != 0, canUse(id) else {
            NSCursor.arrow.set()
            return
        }
        if id == 29 {
            (focus ? NSCursor.zoomOut : NSCursor.zoomIn).set()
        } else if id == 80, var r = draft?.revision, var a = t {
            if zoom != nil {
                NSCursor.zoomOut.set()
                return
            }
            if focus || mode != 0 {
                NSCursor.zoomIn.set()
                return
            }
            if horizon || e.modifierFlags.contains(.option) {
                NSCursor.crosshair.set()
                return
            }
            var proj = iris_project(&r, &a, 0)
            switch iris_handle(&r, &proj, p.x, p.y) {
            case 0:
                if r.w == r.iw && r.h == r.ih && r.angle == 0 {
                    NSCursor.crosshair.set()
                } else {
                    NSCursor.openHand.set()
                }
            case 2, 6: NSCursor.resizeUpDown.set()
            case 4, 8: NSCursor.resizeLeftRight.set()
            default: NSCursor.crosshair.set()
            }
        } else if id == 30 || (50...55).contains(id) {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.pointingHand.set()
        }
    }

    func press(_ e: NSEvent) {
        let p = pointer(e)
        guard var t = item(at: p) else {
            if p.y < 60 { window?.performDrag(with: e) }
            return
        }
        guard canUse(t.id), drag == nil else { return }
        if t.id == 4 {
            before = true
            needsDisplay = true
            return
        }
        if !(t.id == 80 || t.id == 30 || (50...55).contains(t.id)) {
            action(t.id)
            return
        }
        guard let doc = draft, !before else { return }
        var r = doc.revision
        var proj = iris_project(&r, &t, mode == 1 || focus ? 1 : 0)
        var handle: Int32 = 0
        if t.id == 80 {
            if zoom != nil {
                zoom = nil
                setNeedsDisplay(t.rect)
                return
            }
            if focus || mode != 0 || (e.clickCount == 2 && !horizon) {
                zoom = CGPoint(x: (p.x - proj.x) / proj.scale, y: (p.y - proj.y) / proj.scale)
                setNeedsDisplay(t.rect)
                return
            }
            handle = e.modifierFlags.contains(.option) ? 9 : iris_handle(&r, &proj, p.x, p.y)
            if handle == 0 && r.x == 0 && r.y == 0 && r.w == r.iw && r.h == r.ih && r.angle == 0 {
                handle = 9
            }
            if handle == 0 { NSCursor.closedHand.set() }
        } else if e.clickCount == 2 {
            change(t.id, 0)
            return
        }
        lastChange = nil
        drag = Gesture(
            item: t, start: p, previous: r, transform: proj, handle: handle, end: p,
            fine: e.modifierFlags.contains(.shift))
        if t.id >= 50 && t.id <= 55 { updateDrag(e) }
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
        doc.revision = next
        updateTone()
    }

    func release(_ e: NSEvent) {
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
        if let drag { draft?.revision = drag.previous }
        drag = nil
        horizon = false
        before = false
        zoom = nil
        updateTone()
    }

    func change(_ id: Int32, _ a: Double, coalesce: Bool = false) {
        guard let doc = draft, !saving, !comparing else { return }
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

    func action(_ id: Int32) {
        guard canUse(id), drag == nil else { return }
        defer { needsDisplay = true }
        lastChange = nil
        zoom = nil
        before = false
        if id != 31 { horizon = false }
        switch id {
        case 1: choose()
        case 2, 3:
            draft?.travel(forward: id == 3)
            updateTone()
        case 5, 29: focus.toggle()
        case 6: save(advance: false)
        case 7: select(index - 1)
        case 8: select(index + 1)
        case 10, 11:
            setCompare(false)
            mode = id - 10
            focus = false
            updateTone()
        case 12, 13, 20...25, 32, 33: change(id, Double(mode))
        case 14: save(advance: false, restore: true)
        case 15: setCompare(!comparing)
        case 16, 19: compareOutline.toggle()
        case 17: saveAllDrafts()
        case 18: showReviewGrid()
        case 31:
            mode = 0
            focus = false
            horizon.toggle()
        case 40...43: grid = id - 40
        case 100...Int32.max: select(Int(id - 100))
        default: break
        }
    }

    func key(_ e: NSEvent) {
        if e.keyCode == 53 {
            if comparing {
                if focus { action(5) } else { setCompare(false) }
                return
            }
            if zoom == nil && drag == nil && !horizon { focus = false }
            cancelGesture()
            return
        }
        guard !saving, drag == nil, !e.modifierFlags.contains(.command) else { return }
        switch e.keyCode {
        case 123: action(7)
        case 124: action(8)
        case 36, 76: if !e.isARepeat { save(advance: true) }
        case 49:
            before = true
            needsDisplay = true
        default:
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "c": action(10)
            case "e": action(11)
            case "h": action(31)
            case "x": if mode == 0 { action(12) }
            case "r": if !e.isARepeat { action(14) }
            case "v": if !e.isARepeat { action(15) }
            case "o": if !e.isARepeat { action(16) }
            case "g":
                if comparing {
                    if !e.isARepeat { action(18) }
                } else {
                    action(40 + (grid + 1) % 4)
                }
            case "f": if !e.isARepeat { action(5) }
            case "[", "]":
                let step = (e.charactersIgnoringModifiers == "[" ? -0.1 : 0.1)
                change(30, (draft?.revision.number(30) ?? 0) + step, coalesce: true)
            case "?": shortcuts()
            default: break
            }
        }
    }

    func scroll(_ e: NSEvent) {
        guard !saving, drag == nil else { return }
        let p = pointer(e)
        let id = item(at: p)?.id ?? 0
        let delta = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        if id == 30 || (50...55).contains(id) {
            if e.momentumPhase != [] { return }
            let scale = id == 30 || id == 50 ? 0.1 : 1
            let value = (draft?.revision.number(id) ?? 0) + delta * scale * (e.hasPreciseScrollingDeltas ? 0.3 : 1)
            change(id, value, coalesce: true)
        } else if !focus,
            let shelf = items.last(where: {
                $0.kind == 0 && $0.value == 1 && $0.rect.maxY == bounds.maxY - (comparing ? 30 : 0)
            }), shelf.rect.contains(p)
        {
            scrollAmount -= delta * (e.hasPreciseScrollingDeltas ? 1 : 32)
            let jump = Int32(scrollAmount / 65)
            if jump != 0 {
                let last = iris_first(bounds.width, 0, Int32(files.count) - 1, Int32(files.count))
                scrollAmount -= Double(jump) * 65
                let next = max(0, min(last, first + jump))
                guard next != first else { return }
                first = next
                setNeedsDisplay(shelf.rect)
            }
        }
    }

    @objc func shortcuts() {
        let alert = NSAlert()
        alert.messageText = "Koma shortcuts"
        alert.informativeText = """
            ←  →      Browse photos, keeping unsaved edits
            C / E      Crop / Adjust
            V / O      Compare before and after / Toggle crop outline
            X             Swap crop orientation
            ⌘[ / ⌘]   Rotate left / right
            G             Cycle guides or open Grid in Compare
            H             Trace a horizon or vertical edge
            [  ]            Straighten by 0.1°
            Space     Hold for original
            F              Full preview
            Esc          Cancel gesture or return to editor
            ⌘Z          Undo     ⇧⌘Z  Redo
            ⌘S          Save this edit
            Return    Save and advance
            R             Restore the camera original

            Drag crop edges to resize. Option-drag to draw a new crop. Double-click the photo for detail, or a slider to reset. Shift-drag for finer control.
            """
        alert.runModal()
    }
}
