import Darwin
import Foundation

final class AgentSocket {
    typealias Response = ([String: Any]) -> Void
    typealias Handler = ([String: Any], @escaping Response) -> Void

    private struct SocketError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }

        static func system(_ operation: String, code: Int32 = errno) -> SocketError {
            SocketError("\(operation): \(String(cString: strerror(code)))")
        }
    }

    private final class Client {
        let fd: Int32
        private let lock = NSLock()
        private let ready = DispatchSemaphore(value: 0)
        private var closed = false
        private var response: [String: Any]?

        init(_ fd: Int32) { self.fd = fd }
        deinit { Darwin.close(fd) }

        var active: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !closed
        }

        func reply(_ value: [String: Any]) {
            lock.lock()
            defer { lock.unlock() }
            guard !closed, response == nil else { return }
            response = value
            ready.signal()
        }

        func result(before deadline: DispatchTime) -> [String: Any]? {
            let signaled = ready.wait(timeout: deadline) == .success
            lock.lock()
            defer { lock.unlock() }
            closed = true
            let result = signaled ? response : nil
            response = nil
            return result
        }

        func cancel() {
            lock.lock()
            closed = true
            response = nil
            lock.unlock()
            shutdown(fd, SHUT_RDWR)
            ready.signal()
        }
    }

    private static let inputLimit = 64 * 1024
    private static let outputLimit = 8 * 1024 * 1024
    private static let clientLimit = 8
    private let queue = DispatchQueue(label: "iris.agent.socket", qos: .userInitiated)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let handler: Handler
    private let listener: Int32
    private let directory: Int32
    private let name: String
    private let identity: stat
    private let source: DispatchSourceRead
    private var clients: [Int32: Client] = [:]
    private var stopped = false

    init(path: String, handle: @escaping Handler) throws {
        let components = path.utf8.split(separator: 0x2F, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        guard components.first == "", components.count >= 3,
              components.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !path.utf8.contains(0), let name = components.last else {
            throw SocketError("Agent socket requires an absolute file path")
        }
        let parent = components.dropLast().joined(separator: "/")
        var address = try Self.address(path)
        let uid = geteuid()
        if mkdir(parent, 0o700) != 0 && errno != EEXIST {
            throw SocketError.system("Create agent socket directory")
        }
        let directory = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw SocketError.system("Open agent socket directory") }
        var keepDirectory = false
        defer { if !keepDirectory { Darwin.close(directory) } }
        var info = stat()
        guard fstat(directory, &info) == 0 else { throw SocketError.system("Inspect agent socket directory") }
        guard info.st_uid == uid, info.st_mode & 0o7777 == 0o700 else {
            throw SocketError("Agent socket directory must be owned by the current user and have mode 0700")
        }
        // Serialize startup, stale-path recovery and shutdown for this private directory.
        guard flock(directory, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw SocketError("An agent socket is already running in this directory") }
            throw SocketError.system("Lock agent socket directory")
        }
        try Self.removeStaleSocket(in: directory, name: name, uid: uid, address: &address)

        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw SocketError.system("Create agent listener") }
        var keepListener = false
        var boundIdentity: stat?
        defer {
            if !keepListener {
                if let boundIdentity { Self.unlinkSocket(in: directory, name: name, matching: boundIdentity) }
                Darwin.close(listener)
            }
        }
        try Self.configure(listener)
        let bound = Self.withAddress(&address) { bind(listener, $0, $1) }
        guard bound == 0 else { throw SocketError.system("Bind agent socket") }
        var entry = stat()
        guard fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw SocketError.system("Inspect bound agent socket")
        }
        guard entry.st_mode & S_IFMT == S_IFSOCK, entry.st_uid == uid else {
            throw SocketError("Agent socket changed during startup")
        }
        boundIdentity = entry
        guard fchmodat(directory, name, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw SocketError.system("Set agent socket permissions")
        }
        guard listen(listener, Int32(Self.clientLimit)) == 0 else { throw SocketError.system("Listen on agent socket") }

        self.directory = directory
        self.listener = listener
        self.name = name
        self.identity = entry
        self.handler = handle
        source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
        keepDirectory = true
        keepListener = true
        queue.setSpecific(key: queueKey, value: 1)
        source.setEventHandler { [weak self] in self?.acceptClients() }
        source.setCancelHandler { Darwin.close(listener) }
        source.resume()
    }

    deinit { stop() }

    func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopOnQueue()
        } else {
            queue.sync { stopOnQueue() }
        }
    }

    private func stopOnQueue() {
        guard !stopped else { return }
        stopped = true
        source.cancel()
        for client in clients.values { client.cancel() }
        clients.removeAll()
        Self.unlinkSocket(in: directory, name: name, matching: identity)
        Darwin.close(directory)
    }

    private func acceptClients() {
        guard !stopped else { return }
        for _ in 0..<(Self.clientLimit * 2) {
            let fd = accept(listener, nil, nil)
            if fd < 0 {
                if errno == EINTR { continue }
                return
            }
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else {
                Darwin.close(fd)
                continue
            }
            do { try Self.configure(fd) } catch {
                Darwin.close(fd)
                continue
            }
            guard clients.count < Self.clientLimit else {
                let busy = "{\"error\":\"Agent socket is busy\"}\n"
                _ = busy.withCString { send(fd, $0, busy.utf8.count, 0) }
                Darwin.close(fd)
                continue
            }
            let client = Client(fd)
            clients[fd] = client
            let handler = self.handler
            let queue = self.queue
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                Self.serve(client, handle: handler)
                // The state queue also owns the client's lifetime while stop can shut down its fd.
                queue.async { [weak self] in self?.clients.removeValue(forKey: fd) }
            }
        }
    }

    private static func serve(_ client: Client, handle: @escaping Handler) {
        let response: [String: Any]
        do {
            let request = try readRequest(client.fd, before: .now() + .seconds(5))
            let deadline = DispatchTime.now() + .seconds(30)
            DispatchQueue.main.async { [weak client] in
                guard let client, client.active, DispatchTime.now() < deadline else { return }
                handle(request) { [weak client] in client?.reply($0) }
            }
            response = client.result(before: deadline) ?? ["error": "Agent request timed out"]
        } catch {
            response = ["error": error.localizedDescription]
        }
        do {
            var data: Data
            if JSONSerialization.isValidJSONObject(response),
               let json = try? JSONSerialization.data(withJSONObject: response, options: [.withoutEscapingSlashes]), json.count <= outputLimit {
                data = json
            } else {
                data = Data("{\"error\":\"Agent response is invalid or too large\"}".utf8)
            }
            data.append(0x0A)
            try write(data, to: client.fd, before: .now() + .seconds(5))
        } catch {
            // The peer may disconnect or stop reading. Closing the connection releases the worker.
        }
    }

    private static func readRequest(_ fd: Int32, before deadline: DispatchTime) throws -> [String: Any] {
        var line = Data()
        var bytes = [UInt8](repeating: 0, count: 8192)
        while true {
            try wait(fd, for: Int16(POLLIN), before: deadline, timeout: "Agent request read timed out")
            let count = bytes.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            if count < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                throw SocketError.system("Read agent request")
            }
            guard count > 0 else { throw SocketError("Agent request must end with a newline") }
            let newline = bytes[..<count].firstIndex(of: 0x0A)
            let end = newline ?? count
            guard line.count + end <= inputLimit else { throw SocketError("Agent request exceeds 64 KiB") }
            line.append(contentsOf: bytes[..<end])
            if newline != nil {
                guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
                    throw SocketError("Agent request must be a JSON object")
                }
                return request
            }
        }
    }

    private static func write(_ data: Data, to fd: Int32, before deadline: DispatchTime) throws {
        try data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                try wait(fd, for: Int16(POLLOUT), before: deadline, timeout: "Agent response write timed out")
                let sent = send(fd, start.advanced(by: offset), bytes.count - offset, 0)
                if sent < 0 {
                    if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                    throw SocketError.system("Write agent response")
                }
                guard sent > 0 else { throw SocketError("Agent client disconnected") }
                offset += sent
            }
        }
    }

    private static func wait(_ fd: Int32, for events: Int16, before deadline: DispatchTime, timeout: String) throws {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { throw SocketError(timeout) }
            let remaining = deadline.uptimeNanoseconds - now
            let milliseconds = Int32(clamping: (remaining + 999_999) / 1_000_000)
            let result = poll(&descriptor, 1, milliseconds)
            if result > 0 { return }
            if result == 0 { throw SocketError(timeout) }
            if errno != EINTR { throw SocketError.system("Wait for agent socket") }
        }
    }

    private static func configure(_ fd: Int32) throws {
        var enabled: Int32 = 1
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw SocketError.system("Configure agent socket")
        }
    }

    private static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw SocketError("Agent socket path is too long")
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func withAddress(_ address: inout sockaddr_un, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func removeStaleSocket(in directory: Int32, name: String, uid: uid_t, address: inout sockaddr_un) throws {
        var entry = stat()
        if fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw SocketError.system("Inspect existing agent socket") }
            return
        }
        guard entry.st_mode & S_IFMT == S_IFSOCK, entry.st_uid == uid else {
            throw SocketError("Agent socket path already exists and is not an owned socket")
        }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw SocketError.system("Create agent socket probe") }
        defer { Darwin.close(probe) }
        try configure(probe)
        let connected = withAddress(&address) { connect(probe, $0, $1) }
        let failure = errno
        guard connected < 0 else { throw SocketError("An agent socket is already listening") }
        guard failure == ECONNREFUSED else { throw SocketError.system("Check existing agent socket", code: failure) }
        guard unlinkSocket(in: directory, name: name, matching: entry) else {
            throw SocketError("Could not remove the stale agent socket safely")
        }
    }

    @discardableResult
    private static func unlinkSocket(in directory: Int32, name: String, matching identity: stat) -> Bool {
        var current = stat()
        guard fstatat(directory, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
              current.st_mode & S_IFMT == S_IFSOCK, current.st_uid == identity.st_uid,
              current.st_dev == identity.st_dev, current.st_ino == identity.st_ino,
              current.st_birthtimespec.tv_sec == identity.st_birthtimespec.tv_sec,
              current.st_birthtimespec.tv_nsec == identity.st_birthtimespec.tv_nsec else { return false }
        return unlinkat(directory, name, 0) == 0
    }
}
