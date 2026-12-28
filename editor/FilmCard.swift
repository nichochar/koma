import AppKit

// The look and every setting behind it, with the published value beside
// anything that differs. Drawn with the same roles as the inspector.
final class FilmCard: NSView {
    private static let width: CGFloat = 380
    private static let head: CGFloat = 68
    private static let row: CGFloat = 24
    private static let inset: CGFloat = 20
    private let look: FilmLook
    override var isFlipped: Bool { true }

    init(_ look: FilmLook) {
        self.look = look
        let height = Self.head + CGFloat(look.settings.count) * Self.row + 16
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: height))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Film settings")
        let rows = look.settings.map { row in
            "\(row.name) \(row.value)" + (row.recipe.map { ", recipe \($0)" } ?? "")
        }
        setAccessibilityValue(([look.recipe ?? look.simulation, subtitle] + rows).joined(separator: ". "))
    }

    required init?(coder: NSCoder) { fatalError("Use init(_:)") }

    var subtitle: String {
        guard look.recipe != nil else { return "Your own settings" }
        let count = look.changes.count
        if count == 0 { return look.simulation + "  ·  Matches the recipe" }
        return look.simulation + "  ·  \(count) \(count == 1 ? "setting differs" : "settings differ")"
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
        box(bounds, body)
        let line = bounds.insetBy(dx: Self.inset, dy: 0)
        textLabel(look.recipe ?? look.simulation, CGRect(x: line.minX, y: 12, width: line.width, height: 22), .review)
        textLabel(subtitle, CGRect(x: line.minX, y: 34, width: line.width, height: 20), .caption, muted)
        box(CGRect(x: line.minX, y: Self.head - 6, width: line.width, height: 1), rule)
        for (i, row) in look.settings.enumerated() {
            let r = CGRect(x: line.minX, y: Self.head + CGFloat(i) * Self.row, width: line.width, height: Self.row)
            textLabel(row.name, r, .label, muted)
            let differs = row.recipe != nil
            textLabel(row.value, r.left(112), .label, differs ? Palette.current.accent : ink, mono: true)
            if let recipe = row.recipe {
                let used = chromeWidth(row.value, .label) + 10
                textLabel("Recipe " + recipe, r.left(112 + used), .caption, muted, .right, mono: true)
            }
        }
    }
}

extension Editor: NSPopoverDelegate {
    func toggleFilmCard() {
        if let filmCard, filmCard.isShown {
            filmCard.close()
            return
        }
        // Clicking the label dismisses the card before the click arrives here.
        guard ProcessInfo.processInfo.systemUptime - filmCardClosed > 0.25,
              window != nil, let look = draft?.film else { return }
        layoutItems()
        guard let anchor = items.first(where: { $0.id == 35 })?.rect else { return }
        let controller = NSViewController()
        controller.view = FilmCard(look)
        let card = NSPopover()
        card.contentViewController = controller
        card.contentSize = controller.view.frame.size
        card.behavior = .transient
        card.delegate = self
        filmCard = card
        // Point at the look's name, not the middle of the capture details.
        let name = CGRect(x: anchor.minX, y: anchor.minY, width: min(anchor.width, 160), height: anchor.height)
        card.show(relativeTo: name, of: self, preferredEdge: .minY)
    }

    func popoverWillClose(_ notification: Notification) {
        filmCardClosed = ProcessInfo.processInfo.systemUptime
    }
}
