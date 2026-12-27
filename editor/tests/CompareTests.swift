import AppKit

struct CompareTests {
    @MainActor static func run(_ editor: Editor) {
        checkProjection()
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
