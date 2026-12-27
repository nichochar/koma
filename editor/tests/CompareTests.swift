import AppKit

struct CompareTests {
    @MainActor static func run(_ editor: Editor) {
        checkProjection()
        checkControls()
        let doc = editor.draft!
        let original = doc.revision
        let originalOutline = editor.compareOutline

        editor.layoutItems()
        let entry = editor.items.first { $0.id == 15 }!.rect.center
        precondition(editor.item(at: entry)?.id == 15, "Compare must be reachable from the editor toolbar")

        editor.action(15)
        precondition(editor.comparing && !editor.focus)
        editor.layoutItems()
        for id: Int32 in [5, 7, 8, 10, 11, 15, 16, 17, 18, 100] {
            let point = editor.items.first { $0.id == id }!.rect.center
            precondition(editor.item(at: point)?.id == id, "Compare control has an overlapping hit target")
        }
        precondition(!editor.items.contains { $0.id == 80 })
        editor.action(22)
        editor.action(32)
        editor.change(50, 0.25)
        precondition(doc.revision.matches(original), "Review shortcuts must not edit the crop or tone")

        editor.action(16)
        precondition(editor.compareOutline != originalOutline)
        editor.action(5)
        editor.layoutItems()
        precondition(editor.comparing && editor.focus && !editor.items.contains { $0.id >= 100 })
        editor.action(5)
        editor.action(10)
        precondition(!editor.comparing && !editor.focus && editor.mode == 0 && doc.revision.matches(original))
        editor.compareOutline = originalOutline
    }

    // Check the same display lists the renderer and mouse handling use.
    private static func checkControls() {
        for size in [(940, 640), (1000, 739), (1152, 740), (1280, 832), (1512, 982), (2560, 1440)] {
            for mode: Int32 in [0, 1, 2, 3] {
                var screen = iris_Screen(width: Double(size.0), height: Double(size.1), mode: mode % 2,
                                         grid: 0, count: 200, index: 0, first: 0, focus: mode >= 2 ? mode : 0)
                var items = [iris_Item](repeating: iris_Item(), count: 256)
                let count = mode < 2 ? iris_layout(&screen, &items, 256) : iris_review_layout(&screen, &items, 256)
                let controls = items.prefix(Int(count)).filter { $0.id > 0 }
                for item in controls {
                    let box = item.rect
                    precondition(box.minX >= 0 && box.minY >= 0 && box.maxX <= screen.width && box.maxY <= screen.height)
                    precondition(!controls.contains { $0.id != item.id && $0.rect.intersects(box) },
                                 "Overlapping controls at \(size) for id \(item.id)")
                    precondition(iris_hit(items, Int(count), box.midX, box.midY) == item.id)
                    if item.kind == 6 || item.kind == 8 {
                        precondition(box.height == 32)
                    }
                }
            }
        }
        precondition(uiFont(.control).familyName?.hasPrefix("Inter") == true, "Inter must ship with the app")
        let attrs: [NSAttributedString.Key: Any] = [.font: uiFont(.caption, digits: true)]
        let widths = ["11", "88", "90"].map { ($0 as NSString).size(withAttributes: attrs).width }
        precondition(widths.max()! - widths.min()! < 0.01, "Use tabular digits on numeric controls")
    }

    private static func checkProjection() {
        var r = iris_Recipe()
        r.iw = 400
        r.ih = 300
        r.x = 100
        r.y = 30
        r.w = 100
        r.h = 150
        r.angle = 90

        let originalBounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let original = ComparePhoto(recipe: r, in: originalBounds, original: true)
        precondition(original.frame == originalBounds && original.angle == 0)
        let expected = [CGPoint(x: 80, y: 250), CGPoint(x: 80, y: 150),
                        CGPoint(x: 230, y: 150), CGPoint(x: 230, y: 250)]
        for (point, reference) in zip(original.outline(for: r), expected) {
            precondition(abs(point.x - reference.x) < 0.0001 && abs(point.y - reference.y) < 0.0001,
                         "Original outline must undo the crop's rotation")
        }

        let cropBounds = CGRect(x: 50, y: 70, width: 300, height: 450)
        let after = ComparePhoto(recipe: r, in: cropBounds, original: false)
        precondition(after.frame == cropBounds && after.angle == .pi / 2)
        precondition(after.imageCenter == CGPoint(x: 350, y: 430) && after.imageSize == CGSize(width: 1200, height: 900))
    }
}
