import Foundation

/// The Codex CLI's shared background server (`codex app-server --managed-daemon`), which runs the TUI's sessions.
/// Its thread status is the reliable "needs you": `waitingOnApproval` and `waitingOnUserInput` are set only once a
/// request reaches a person, after the PermissionRequest hooks and the auto-reviewer have had their turn.
/// It is read over the daemon's control socket, which speaks the app-server protocol over a WebSocket.
public enum CodexDaemon {
    public struct Thread: Equatable, Sendable {
        public var id: String
        public var cwd: String
        public var name: String
        public var state: SessionState

        public init(id: String, cwd: String, name: String, state: SessionState) {
            self.id = id
            self.cwd = cwd
            self.name = name
            self.state = state
        }
    }

    public static func socketPath(_ paths: Paths) -> String {
        "\(paths.home)/.codex/app-server-control/app-server-control.sock"
    }

    /// The daemon's loaded threads, or nil when it isn't running or doesn't answer.
    public static func threads(socket: String, timeout: TimeInterval = 2) -> [Thread]? {
        guard FileManager.default.fileExists(atPath: socket),
              let ws = UnixWebSocket(path: socket, timeout: timeout) else { return nil }
        defer { ws.close() }
        guard ws.request(id: 1, method: "initialize",
                         params: ["clientInfo": ["name": "session-bar", "version": "1"]]) != nil else { return nil }
        ws.notify(method: "initialized")
        guard let list = ws.request(id: 2, method: "thread/loaded/list", params: [:]) as? [String: Any],
              let ids = list["data"] as? [String] else { return nil }
        return ids.enumerated().compactMap { i, id in
            let r = ws.request(id: 10 + i, method: "thread/read", params: ["threadId": id, "includeTurns": false])
            return (r as? [String: Any]).flatMap(parse)
        }
    }

    /// A `thread/read` result.
    public static func parse(_ result: [String: Any]) -> Thread? {
        guard let t = result["thread"] as? [String: Any], let id = t["id"] as? String,
              let status = t["status"] as? [String: Any], let state = state(status) else { return nil }
        return Thread(id: id, cwd: t["cwd"] as? String ?? "", name: t["name"] as? String ?? "", state: state)
    }

    /// nil for a thread that isn't loaded.
    static func state(_ status: [String: Any]) -> SessionState? {
        switch status["type"] as? String {
        case "active": return (status["activeFlags"] as? [String] ?? []).isEmpty ? .busy : .waiting
        case "idle", "systemError": return .idle
        default: return nil
        }
    }

    /// Each TUI row takes its thread's state: found by thread id, or, for a row the hooks never reported,
    /// by being the only loaded thread in the row's folder. `since` says when a state the hooks didn't see began.
    public static func apply(_ threads: [Thread], to rows: [SessionRow], since: (Thread) -> Date?) -> [SessionRow] {
        var byId = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let claimed = Set(rows.map(\.sessionId))
        var out = rows
        for i in out.indices where out[i].kind == "interactive" {
            var t = byId[out[i].sessionId]
            if t == nil && out[i].sessionId.isEmpty {
                let here = byId.values.filter { $0.cwd == out[i].cwd && !claimed.contains($0.id) }
                let rowsHere = out.filter { $0.kind == "interactive" && $0.sessionId.isEmpty && $0.cwd == out[i].cwd }
                if here.count == 1 && rowsHere.count == 1 { t = here[0] }
            }
            guard let t else { continue }
            byId[t.id] = nil
            if out[i].sessionId.isEmpty {
                out[i].sessionId = t.id
                out[i].id = "codex:\(t.id)"
            }
            if out[i].state != t.state {
                out[i].state = t.state
                out[i].since = since(t)
            }
            if !t.name.isEmpty { out[i].title = t.name }
        }
        return out
    }
}

/// A minimal blocking WebSocket client over a Unix socket: text frames, masked as a client must, pings answered.
final class UnixWebSocket {
    private let fd: Int32
    private var buffer: [UInt8] = []

    init?(path: String, timeout: TimeInterval) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { p in
            p.copyBytes(from: bytes)
            p[bytes.count] = 0
        }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0, handshake() else {
            Darwin.close(fd)
            return nil
        }
    }

    func close() {
        Darwin.close(fd)
    }

    /// Sends a request and returns its `result`, skipping notifications; nil on an error reply or timeout.
    func request(id: Int, method: String, params: [String: Any]) -> Any? {
        guard send(["id": id, "method": method, "params": params]) else { return nil }
        for _ in 0..<10_000 {
            guard let text = receive() else { return nil }
            guard let o = (try? JSONSerialization.jsonObject(with: Data(text))) as? [String: Any],
                  (o["id"] as? Int) == id else { continue }
            return o["result"]
        }
        return nil
    }

    func notify(method: String) {
        _ = send(["method": method])
    }

    private func send(_ message: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return false }
        return write(Self.frame(opcode: 1, payload: Array(data), mask: Self.randomMask()))
    }

    private func handshake() -> Bool {
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        let request = "GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
        guard write(Array(request.utf8)) else { return false }
        let end: [UInt8] = Array("\r\n\r\n".utf8)
        while true {
            if let r = buffer.firstRange(of: end) {
                let head = String(decoding: buffer[..<r.lowerBound], as: UTF8.self)
                buffer.removeSubrange(..<r.upperBound)
                return head.hasPrefix("HTTP/1.1 101")
            }
            guard buffer.count < 16_384, fill() else { return false }
        }
    }

    /// The next whole text or binary message; nil when the connection closes or times out.
    private func receive() -> [UInt8]? {
        var message: [UInt8] = []
        while true {
            guard let f = nextFrame() else { return nil }
            switch f.opcode {
            case 8: return nil
            case 9: _ = write(Self.frame(opcode: 10, payload: f.payload, mask: Self.randomMask()))
            case 10: break
            default:
                message += f.payload
                if f.fin { return message }
            }
        }
    }

    private func nextFrame() -> (fin: Bool, opcode: UInt8, payload: [UInt8])? {
        while true {
            if let f = Self.parseFrame(&buffer) { return f }
            guard fill() else { return nil }
        }
    }

    private func fill() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let n = recv(fd, &chunk, chunk.count, 0)
        guard n > 0 else { return false }
        buffer += chunk[..<n]
        return true
    }

    private func write(_ bytes: [UInt8]) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
            guard n > 0 else { return false }
            sent += n
        }
        return true
    }

    static func randomMask() -> [UInt8] {
        (0..<4).map { _ in UInt8.random(in: 0...255) }
    }

    /// One final frame; `mask` is four bytes for a client's frame, nil for a server's.
    static func frame(opcode: UInt8, payload: [UInt8], mask: [UInt8]?) -> [UInt8] {
        var out: [UInt8] = [0x80 | opcode]
        let maskBit: UInt8 = mask == nil ? 0 : 0x80
        switch payload.count {
        case ..<126: out.append(maskBit | UInt8(payload.count))
        case ..<65_536: out += [maskBit | 126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default: out.append(maskBit | 127); out += (0..<8).reversed().map { UInt8((payload.count >> ($0 * 8)) & 0xFF) }
        }
        guard let mask else { return out + payload }
        return out + mask + payload.enumerated().map { $1 ^ mask[$0 % 4] }
    }

    /// Takes one whole frame off the front of `buffer`, unmasking it; nil until a whole frame is there.
    static func parseFrame(_ buffer: inout [UInt8]) -> (fin: Bool, opcode: UInt8, payload: [UInt8])? {
        guard buffer.count >= 2 else { return nil }
        let fin = buffer[0] & 0x80 != 0, opcode = buffer[0] & 0x0F, masked = buffer[1] & 0x80 != 0
        var length = Int(buffer[1] & 0x7F), offset = 2
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = Int(buffer[2]) << 8 | Int(buffer[3])
            offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            length = buffer[2..<10].reduce(0) { $0 << 8 | Int($1) }
            offset = 10
        }
        let maskKey = masked ? Array(buffer[offset..<min(offset + 4, buffer.count)]) : []
        if masked { offset += 4 }
        guard length >= 0, buffer.count >= offset + length else { return nil }
        var payload = Array(buffer[offset..<offset + length])
        if masked { payload = payload.enumerated().map { $1 ^ maskKey[$0 % 4] } }
        buffer.removeSubrange(..<(offset + length))
        return (fin, opcode, payload)
    }
}
