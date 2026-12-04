import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Minimal RFC 6455 WebSocket client over a POSIX TCP socket (ws:// only).
/// Used by `phonedrive-cli` on Linux, where Foundation's URLSession has no
/// WebSocket support. The iOS app uses `URLSessionTransport`.
public final class SocketTransport: NT4Transport, @unchecked Sendable {
    public var onEvent: (@Sendable (TransportEvent) -> Void)?
    public var supportsPing: Bool { true }

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var finished = false
    private var pendingPongs: [@Sendable (String?) -> Void] = []

    public init() {}

    public func connect(url: URL, subprotocols: [String]) {
        Thread.detachNewThread { [self] in run(url: url, subprotocols: subprotocols) }
    }

    public func sendText(_ text: String) { sendFrame(opcode: 0x1, payload: Array(text.utf8)) }
    public func sendBinary(_ bytes: [UInt8]) { sendFrame(opcode: 0x2, payload: bytes) }

    public func sendPing(_ pong: @escaping @Sendable (String?) -> Void) {
        lock.lock(); pendingPongs.append(pong); lock.unlock()
        sendFrame(opcode: 0x9, payload: [])
    }

    public func close() {
        lock.lock()
        let s = fd
        let wasFinished = finished
        finished = true
        fd = -1
        let pongs = pendingPongs; pendingPongs = []
        lock.unlock()
        if s >= 0 {
            if !wasFinished { writeFrame(fd: s, opcode: 0x8, payload: [0x03, 0xE8]) }
            _ = shutdown(s, Int32(SHUT_RDWR))
            _ = Glibc_close(s)
        }
        pongs.forEach { $0("closed") }
    }

    // MARK: Connection thread

    private func run(url: URL, subprotocols: [String]) {
        guard let host = url.host else { return fail("bad url") }
        let port = url.port ?? 80
        guard let s = openSocket(host: host, port: port) else { return fail("connect to \(host):\(port) failed") }
        lock.lock()
        if finished { lock.unlock(); _ = Glibc_close(s); return }
        fd = s
        lock.unlock()

        var keyBytes = [UInt8](repeating: 0, count: 16)
        for i in keyBytes.indices { keyBytes[i] = UInt8.random(in: 0...255) }
        let key = Data(keyBytes).base64EncodedString()
        var path = url.path.isEmpty ? "/" : url.path
        if let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath, !encoded.isEmpty {
            path = encoded
        }
        var req = "GET \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        req += "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n"
        if !subprotocols.isEmpty { req += "Sec-WebSocket-Protocol: \(subprotocols.joined(separator: ", "))\r\n" }
        req += "\r\n"
        guard writeAll(fd: s, Array(req.utf8)) else { return fail("handshake write failed") }

        var reader = ByteReader(fd: s)
        guard let head = reader.readHTTPHead() else { return fail("handshake read failed") }
        let lines = head.components(separatedBy: "\r\n")
        guard let status = lines.first, status.contains(" 101") else {
            return fail("handshake rejected: \(lines.first ?? "")")
        }
        var proto: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "sec-websocket-protocol" {
                proto = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        onEvent?(.opened(subprotocol: proto))

        var message: [UInt8] = []
        var messageOpcode: UInt8 = 0
        while true {
            guard let b0 = reader.byte(), let b1 = reader.byte() else { return fail("connection closed") }
            let fin = b0 & 0x80 != 0
            let opcode = b0 & 0x0F
            var len = UInt64(b1 & 0x7F)
            if len == 126 {
                guard let e = reader.bytes(2) else { return fail("truncated") }
                len = UInt64(e[0]) << 8 | UInt64(e[1])
            } else if len == 127 {
                guard let e = reader.bytes(8) else { return fail("truncated") }
                len = e.reduce(0) { $0 << 8 | UInt64($1) }
            }
            var mask: [UInt8]?
            if b1 & 0x80 != 0 { mask = reader.bytes(4) }
            guard len < 16 << 20, var payload = reader.bytes(Int(len)) else { return fail("bad frame") }
            if let mask { for i in payload.indices { payload[i] ^= mask[i % 4] } }

            switch opcode {
            case 0x0, 0x1, 0x2:
                if opcode != 0 { messageOpcode = opcode; message = [] }
                message += payload
                if fin {
                    if messageOpcode == 0x1 {
                        onEvent?(.text(String(decoding: message, as: UTF8.self)))
                    } else {
                        onEvent?(.binary(message))
                    }
                    message = []
                }
            case 0x8:
                return fail("server closed")
            case 0x9:
                sendFrame(opcode: 0xA, payload: payload)
            case 0xA:
                lock.lock()
                let pong = pendingPongs.isEmpty ? nil : pendingPongs.removeFirst()
                lock.unlock()
                pong?(nil)
            default:
                break
            }
        }
    }

    private func fail(_ reason: String) {
        lock.lock()
        let already = finished
        lock.unlock()
        guard !already else { return }
        onEvent?(.closed(reason))
        close()
    }

    private func sendFrame(opcode: UInt8, payload: [UInt8]) {
        lock.lock()
        let s = fd
        let ok = !finished && s >= 0
        if ok { writeFrame(fd: s, opcode: opcode, payload: payload) }
        lock.unlock()
    }

    /// Caller holds `lock` (or owns the socket exclusively).
    private func writeFrame(fd: Int32, opcode: UInt8, payload: [UInt8]) {
        var frame: [UInt8] = [0x80 | opcode]
        let n = payload.count
        if n < 126 {
            frame.append(0x80 | UInt8(n))
        } else if n <= 0xFFFF {
            frame.append(0x80 | 126); frame.append(UInt8(n >> 8)); frame.append(UInt8(n & 0xFF))
        } else {
            frame.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8((UInt64(n) >> UInt64(shift)) & 0xFF)) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame += mask
        frame += payload.enumerated().map { $0.element ^ mask[$0.offset % 4] }
        _ = writeAll(fd: fd, frame)
    }

    private func openSocket(host: String, port: Int) -> Int32? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let first = res else { return nil }
        defer { freeaddrinfo(res) }
        var ai: UnsafeMutablePointer<addrinfo>? = first
        while let a = ai {
            let s = socket(a.pointee.ai_family, a.pointee.ai_socktype, a.pointee.ai_protocol)
            if s >= 0 {
                var tv = timeval(tv_sec: 3, tv_usec: 0)
                setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var one: Int32 = 1
                setsockopt(s, Int32(IPPROTO_TCP), TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
                #if canImport(Darwin)
                setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                #endif
                if Glibc_connect(s, a.pointee.ai_addr, a.pointee.ai_addrlen) == 0 { return s }
                _ = Glibc_close(s)
            }
            ai = a.pointee.ai_next
        }
        return nil
    }
}

private func writeAll(fd: Int32, _ bytes: [UInt8]) -> Bool {
    var off = 0
    while off < bytes.count {
        let n = bytes[off...].withUnsafeBytes { buf -> Int in
            #if canImport(Glibc)
            return send(fd, buf.baseAddress, buf.count, Int32(MSG_NOSIGNAL))
            #else
            return send(fd, buf.baseAddress, buf.count, 0)
            #endif
        }
        if n <= 0 { return false }
        off += n
    }
    return true
}

private struct ByteReader {
    let fd: Int32
    var buf = [UInt8](repeating: 0, count: 65536)
    var start = 0
    var end = 0

    init(fd: Int32) { self.fd = fd }

    mutating func fill() -> Bool {
        if start == end { start = 0; end = 0 }
        let n = buf.withUnsafeMutableBytes { recv(fd, $0.baseAddress! + end, $0.count - end, 0) }
        if n <= 0 { return false }
        end += n
        return true
    }

    mutating func byte() -> UInt8? {
        if start == end, !fill() { return nil }
        defer { start += 1 }
        return buf[start]
    }

    mutating func bytes(_ n: Int) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(n)
        while out.count < n {
            if start == end, !fill() { return nil }
            let take = min(n - out.count, end - start)
            out += buf[start..<start + take]
            start += take
        }
        return out
    }

    mutating func readHTTPHead() -> String? {
        var out: [UInt8] = []
        while out.count < 16384 {
            guard let b = byte() else { return nil }
            out.append(b)
            if out.count >= 4 && out.suffix(4) == [13, 10, 13, 10] {
                return String(decoding: out.dropLast(4), as: UTF8.self)
            }
        }
        return nil
    }
}

// Name the libc calls explicitly so they don't collide with the methods above.
#if canImport(Glibc)
private let Glibc_close = Glibc.close
private let Glibc_connect = Glibc.connect
#else
private let Glibc_close = Darwin.close
private let Glibc_connect = Darwin.connect
#endif
