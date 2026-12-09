import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The control packet the official 2027 FIRST Driver Station sends to a Systemcore's
/// `MrcCommDaemon` (UDP port 1110, every 20 ms). Decoded from captures of Driver
/// Station 2027.0.0-alpha-8 talking to a Systemcore image (Limelight OS 2027.0.0-beta15),
/// and checked against the daemon's own decode log:
///
///     0-1   sequence number, big endian
///     2     0x02 (protocol version, as the Driver Station sends it)
///     3     control flags: 0x02 always set by the Driver Station, 0x04 Enabled,
///           0x08 FMS attached, 0x10 timed match, 0x01 changes the mode
///     4     mode in bits 5-6 (1 auto, 2 teleop, 3 utility) plus REQUEST bits:
///           0x04 restart robot code, 0x08 reboot the Systemcore. Never set here.
///     5-14  zero
///     15    0x02 (as the Driver Station sends it)
///     16-23 sender timestamp, microseconds, big endian
///     24-27 zero
///     28-31 CRC-32C of bytes 0-27, little endian
///
/// The daemon disables the robot 125 ms after the last packet, and ignores a second
/// sender while one is active ("Blocking colliding packet"), so this cannot fight an
/// official Driver Station that is already connected.
public enum DriverStationPacket {
    public static let port: UInt16 = 1110
    public static let length = 32

    static let version: UInt8 = 0x02
    static let baseFlags: UInt8 = 0x02
    static let enabledFlag: UInt8 = 0x04
    static let trailerByte15: UInt8 = 0x02

    public static func modeByte(_ mode: DriveMode) -> UInt8 {
        switch mode {
        case .auto: return 1 << 5
        case .teleop: return 2 << 5
        }
    }

    public static func encode(sequence: UInt16, enabled: Bool, mode: DriveMode,
                              timestampMicros: UInt64) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: length)
        p[0] = UInt8(sequence >> 8); p[1] = UInt8(sequence & 0xff)
        p[2] = version
        p[3] = baseFlags | (enabled ? enabledFlag : 0)
        p[4] = modeByte(mode) // request bits (restart code, reboot) always clear
        p[15] = trailerByte15
        for i in 0..<8 { p[16 + i] = UInt8((timestampMicros >> (56 - 8 * UInt64(i))) & 0xff) }
        let crc = crc32c(p[0..<28])
        for i in 0..<4 { p[28 + i] = UInt8((crc >> (8 * UInt32(i))) & 0xff) }
        return p
    }

    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0x82F6_3B78 : c >> 1 }
        return c
    }

    /// CRC-32C (Castagnoli), as the packet trailer uses.
    public static func crc32c<C: Collection>(_ bytes: C) -> UInt32 where C.Element == UInt8 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

/// Sends `DriverStationPacket`s to the robot over UDP, so the phone enables the
/// robot itself instead of the official Driver Station. Not thread-safe: call from
/// one queue (the drive session's).
public final class DriverStationLink: @unchecked Sendable {
    private var fd: Int32 = -1
    private var address: sockaddr_in?
    private var host: String
    private var sequence: UInt16 = 0
    private let start = DispatchTime.now()

    public init(host: String) { self.host = host }

    deinit { close() }

    public func setHost(_ host: String) {
        guard host != self.host else { return }
        self.host = host
        address = nil
    }

    /// Sends one packet. Enabled only goes out true when `enabled` is true; a failed
    /// lookup or send just drops the packet, and the robot disables itself 125 ms later.
    public func send(enabled: Bool, mode: DriveMode) {
        if fd < 0 {
            fd = socket(AF_INET, Int32(SOCK_DGRAM), 0)
            guard fd >= 0 else { return }
        }
        if address == nil { address = Self.resolve(host) }
        guard var addr = address else { return }
        sequence &+= 1
        let micros = (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1000
        let packet = DriverStationPacket.encode(sequence: sequence, enabled: enabled, mode: mode,
                                                timestampMicros: micros)
        let sent = packet.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent < 0 { address = nil } // re-resolve next time (network changed)
    }

    /// Sends a disabled packet and closes the socket.
    public func stop(mode: DriveMode) {
        if fd >= 0 { send(enabled: false, mode: mode) }
        close()
    }

    private func close() {
        if fd >= 0 { _ = posixClose(fd); fd = -1 }
    }

    private static func resolve(_ host: String) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = Int32(SOCK_DGRAM)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(DriverStationPacket.port), &hints, &res) == 0, let r = res else { return nil }
        defer { freeaddrinfo(res) }
        return r.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
    }
}

#if canImport(Glibc)
private let posixClose = Glibc.close
#elseif canImport(Darwin)
private let posixClose = Darwin.close
#endif
