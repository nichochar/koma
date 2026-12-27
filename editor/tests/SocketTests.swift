import Darwin
import Foundation

@main
struct SocketTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func check(_ result: Bool, _ message: String) throws {
        guard result else { throw Failure(message) }
    }

    static func expectFailure(_ message: String, _ action: () throws -> Void) throws {
        do { try action() } catch { return }
        throw Failure(message)
    }

    static func socketAt(_ path: String, bind shouldBind: Bool = false) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure("Create test socket: \(String(cString: strerror(errno)))") }
        var address = sockaddr_un()
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        var timeout = timeval(tv_sec: 12, tv_usec: 0)
        var enabled: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                let length = socklen_t(MemoryLayout<sockaddr_un>.size)
                return shouldBind ? bind(fd, address, length) : connect(fd, address, length)
            }
        }
        guard result == 0 else {
            let problem = String(cString: strerror(errno))
            close(fd)
            throw Failure("\(shouldBind ? "Bind" : "Connect") test socket: \(problem)")
        }
        return fd
    }

    static func sendRequest(_ message: String, to fd: Int32) throws {
        let request = Array(message.utf8)
        try request.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(fd, bytes.baseAddress!.advanced(by: sent), bytes.count - sent, 0)
                if count < 0 && errno == EINTR { continue }
                try check(count > 0, "Send test request")
                sent += count
            }
        }
    }

    static func receive(_ fd: Int32) throws -> [String: Any] {
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count < 0 && errno == EINTR { continue }
            try check(count >= 0, "Receive test response: \(String(cString: strerror(errno)))")
            if count == 0 { break }
            response.append(contentsOf: buffer[..<count])
        }
        try check(response.last == 0x0A && response.filter { $0 == 0x0A }.count == 1, "One newline-delimited response")
        guard let result = try JSONSerialization.jsonObject(with: response) as? [String: Any] else {
            throw Failure("Decode test response")
        }
        return result
    }

    static func roundTrip(_ message: String, at path: String) throws -> [String: Any] {
        let fd = try socketAt(path)
        defer { close(fd) }
        try sendRequest(message, to: fd)
        return try receive(fd)
    }

    static func main() throws {
        var template = ContiguousArray("/private/tmp/iris-socket-tests-XXXXXX".utf8CString)
        let temp = template.withUnsafeMutableBufferPointer { pointer -> String? in
            guard let path = mkdtemp(pointer.baseAddress!) else { return nil }
            return String(cString: path)
        }
        guard let temp else { throw Failure("Create socket fixture directory") }
        defer { try? FileManager.default.removeItem(atPath: temp) }
        let directory = "\(temp)/server"
        let path = "\(directory)/agent.sock"
        let noop: AgentSocket.Handler = { _, reply in reply([:]) }

        try check(mkdir(directory, 0o755) == 0, "Create insecure directory")
        try expectFailure("Reject insecure directory") { _ = try AgentSocket(path: path, handle: noop) }
        try check(chmod(directory, 0o700) == 0, "Secure test directory")
        let alias = "\(temp)/alias"
        try check(symlink(directory, alias) == 0, "Create directory symlink")
        try expectFailure("Reject symlinked socket directory") { _ = try AgentSocket(path: "\(alias)/agent.sock", handle: noop) }
        try expectFailure("Reject a dot component after a symlink") {
            _ = try AgentSocket(path: "\(alias)/./agent.sock", handle: noop)
        }
        try check(symlink("missing", path) == 0, "Create socket symlink")
        try expectFailure("Reject symlink in socket position") { _ = try AgentSocket(path: path, handle: noop) }
        try check(unlink(path) == 0, "Remove socket symlink")

        let live = try socketAt(path, bind: true)
        defer { close(live) }
        try check(listen(live, 1) == 0, "Start independent live listener")
        try expectFailure("Keep live listener without a lock") { _ = try AgentSocket(path: path, handle: noop) }
        var found = stat()
        try check(lstat(path, &found) == 0, "Independent live socket is still present")
        try check(unlink(path) == 0, "Remove independent fixture socket")

        close(try socketAt(path, bind: true))
        let largeSize = 4 * 1024 * 1024
        let server = try AgentSocket(path: path) { request, reply in
            precondition(Thread.isMainThread)
            DispatchQueue.main.async {
                if request["large"] as? Bool == true {
                    reply(["preview": String(repeating: "A", count: largeSize)])
                } else {
                    reply(["count": (request["text"] as? String)?.utf8.count ?? 0])
                }
                reply(["error": "Duplicate response"])
            }
        }
        defer { server.stop() }
        try check(lstat(path, &found) == 0 && found.st_mode & 0o777 == 0o600, "Socket has mode 0600")
        try expectFailure("Keep live server with a lock") { _ = try AgentSocket(path: path, handle: noop) }

        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { completed.signal() }
            do {
                let idle = try socketAt(path)
                defer { close(idle) }
                try sendRequest("{", to: idle)
                let good = try roundTrip("{\"text\":\"héllo\"}\n", at: path)
                try check(good["count"] as? Int == 6, "Serve an independent request while a client is idle")
                let bad = try roundTrip("[]\n", at: path)
                try check((bad["error"] as? String)?.contains("JSON object") == true, "Reject non-object JSON")
                let prefix = "{\"text\":\""
                let suffix = "\"}"
                let limit = 64 * 1024
                let textSize = limit - prefix.utf8.count - suffix.utf8.count
                let exact = try roundTrip(prefix + String(repeating: "a", count: textSize) + suffix + "\n", at: path)
                try check(exact["count"] as? Int == textSize, "Accept an object of exactly 64 KiB")
                let oversized = try roundTrip(prefix + String(repeating: "a", count: textSize + 1) + suffix + "\n", at: path)
                try check((oversized["error"] as? String)?.contains("64 KiB") == true, "Reject an oversized request")
                let large = try roundTrip("{\"large\":true}\n", at: path)
                try check((large["preview"] as? String)?.utf8.count == largeSize, "Send a 4 MiB response")
                do {
                    var parked: [Int32] = []
                    defer { for peer in parked { close(peer) } }
                    for _ in 1..<8 { parked.append(try socketAt(path)) }
                    let excess = try socketAt(path)
                    defer { close(excess) }
                    let busy = try receive(excess)
                    try check((busy["error"] as? String)?.contains("busy") == true, "Reject clients beyond the limit")
                }
                let timeout = try receive(idle)
                try check((timeout["error"] as? String)?.contains("timed out") == true, "Time out an incomplete request")
            } catch {
                fatalError("Socket round-trip test: \(error)")
            }
        }
        let deadline = DispatchTime.now() + .seconds(25)
        while completed.wait(timeout: .now()) == .timedOut {
            try check(DispatchTime.now() < deadline, "Socket tests timed out")
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }

        server.stop()
        try check(lstat(path, &found) == -1 && errno == ENOENT, "Stop removes the owned socket")
        let freshPath = "\(temp)/fresh/agent.sock"
        let successor = try AgentSocket(path: freshPath, handle: noop)
        defer { successor.stop() }
        try check(lstat("\(temp)/fresh", &found) == 0 && found.st_mode & 0o777 == 0o700, "Create private directory")
        try check(unlink(freshPath) == 0, "Unlink owned socket path for replacement test")
        close(try socketAt(freshPath, bind: true))
        successor.stop()
        try check(lstat(freshPath, &found) == 0 && found.st_mode & S_IFMT == S_IFSOCK, "Stop preserves a replacement socket")
        print("Koma socket tests passed")
    }
}
