import AppKit
import ImageIO

private final class HarnessPreferences: UserDefaults {
    private var strings = [String: String]()
    override func set(_ value: Any?, forKey key: String) { strings[key] = value as? String }
    override func string(forKey key: String) -> String? { strings[key] }
}

// Run a real editor and command dispatcher in an isolated process. This binary
// has no shoot discovery, no production socket and no preference changes.
@main
struct AgentHarness {
    @MainActor static func main() throws {
        Palette.defaults = HarnessPreferences()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let shoot = root.appendingPathComponent("shoot")
        try FileManager.default.createDirectory(at: shoot, withIntermediateDirectories: false)
        let bitmap = CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for frame in 1...3 {
            for i in 0..<12 {
                bitmap.setFillColor(
                    red: Double(i) / 12, green: Double(frame) / 4, blue: 1 - Double(i) / 12, alpha: 1)
                bitmap.fill(CGRect(x: i * 100, y: 0, width: 100, height: 800))
            }
            let url = shoot.appendingPathComponent("Frame 0\(frame).JPG")
            let file = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, bitmap.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(file))
        }
        if CommandLine.arguments.contains("--mixed") {
            let url = shoot.appendingPathComponent("Frame 04.png")
            let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(file, bitmap.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(file))
        }
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 1140, height: 760))
        let window = editor.makeWindow()
        editor.open(shoot)
        let commands = AgentCommands(editor)
        let socket = try AgentSocket(path: root.appendingPathComponent("agent/editor.sock").path) {
            request, reply in
            // These events enter the editor outside the MCP transport, like another user.
            switch request["tool"] as? String {
            case "test_manual": editor.change(50, 0.5)
            case "test_drafts": commands.draftsOnly = true
            case "test_full": commands.draftsOnly = false
            case "test_disabled": commands.enabled = false
            default:
                commands.handle(request, reply: reply)
                return
            }
            reply(["ok": true])
        }
        withExtendedLifetime((window, socket)) { RunLoop.main.run() }
    }
}
