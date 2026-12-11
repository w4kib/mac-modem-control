import Foundation
import Darwin

/// A plain TCP connection to a modem's VARA-style command port on this Mac, used for the transmit test.
public final class TNCSession: @unchecked Sendable {
    private var fd: Int32 = -1
    private let lock = NSLock()
    public init() {}

    public enum SessionError: Error, LocalizedError {
        case connect(Int)
        public var errorDescription: String? {
            switch self { case .connect(let p): "Could not connect to the modem's command port \(p). Is it running? If the app shows it as running, open its Log tab: the modem may have hit a startup error and stopped listening." }
        }
    }

    /// `onLine` and `onClose` are called on the main queue.
    public func open(port: Int, onLine: @escaping @Sendable (String) -> Void, onClose: @escaping @Sendable () -> Void) throws {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { throw SessionError.connect(port) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard rc == 0 else { Darwin.close(s); throw SessionError.connect(port) }
        lock.lock(); fd = s; lock.unlock()
        DispatchQueue.global().async {
            var pending = Data()
            var buf = [UInt8](repeating: 0, count: 2048)
            while true {
                let n = recv(s, &buf, buf.count, 0)
                if n <= 0 { break }
                pending.append(contentsOf: buf[0..<n])
                while let i = pending.firstIndex(where: { $0 == 0x0D || $0 == 0x0A }) {
                    let line = String(decoding: pending[..<i], as: UTF8.self)
                    pending.removeSubrange(...i)
                    if !line.isEmpty { DispatchQueue.main.async { onLine(line) } }
                }
            }
            Darwin.close(s)
            DispatchQueue.main.async { onClose() }
        }
    }

    public func send(_ command: String) {
        lock.lock(); let s = fd; lock.unlock()
        guard s >= 0 else { return }
        let bytes = Array((command + "\r").utf8)
        _ = Darwin.send(s, bytes, bytes.count, 0)
    }

    /// Whether something accepts connections on this port on this Mac right now (loopback answers at once).
    public static func isListening(port: Int) -> Bool {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { Darwin.close(s) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(truncatingIfNeeded: port)).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    /// Ends the session; the read loop then closes the socket and calls `onClose`.
    public func close() {
        lock.lock(); let s = fd; fd = -1; lock.unlock()
        if s >= 0 { shutdown(s, SHUT_RDWR) }
    }
}
