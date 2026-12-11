import Foundation

/// Runs one child process, streaming its output lines and reporting its exit.
public final class ManagedProcess: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()
    private let queue = DispatchQueue(label: "managed-process")
    private var buffer = Data()
    public var pid: Int32 { process.processIdentifier }
    public var isRunning: Bool { process.isRunning }

    public init() {}

    /// `onLine` and `onExit` are called on the main queue.
    public func start(_ spec: LaunchSpec, onLine: @escaping @Sendable (String) -> Void, onExit: @escaping @Sendable (Int32) -> Void) throws {
        process.executableURL = URL(fileURLWithPath: spec.executable)
        process.arguments = spec.arguments
        if let env = spec.environment { process.environment = ProcessInfo.processInfo.environment.merging(env) { $1 } }
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let self else { return }
            let d = h.availableData
            if d.isEmpty { return }
            self.queue.async {
                self.buffer.append(d)
                while let nl = self.buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: self.buffer[..<nl], as: UTF8.self)
                    self.buffer.removeSubrange(...nl)
                    DispatchQueue.main.async { onLine(line) }
                }
            }
        }
        process.terminationHandler = { [weak self] p in
            self?.pipe.fileHandleForReading.readabilityHandler = nil
            let code = p.terminationStatus
            DispatchQueue.main.async { onExit(code) }
        }
        try process.run()
    }

    /// SIGINT (Ctrl-C), as the tone commands expect so they release PTT, then SIGTERM, then SIGKILL.
    public func interrupt(grace: TimeInterval = 4) {
        guard process.isRunning else { return }
        process.interrupt()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            guard self?.process.isRunning == true else { return }
            self?.process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + grace) { if self?.process.isRunning == true { kill(pid, SIGKILL) } }
        }
    }

    /// SIGTERM, then SIGKILL if it has not exited after `grace` seconds.
    public func stop(grace: TimeInterval = 3) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { [weak self] in
            if self?.process.isRunning == true { kill(pid, SIGKILL) }
        }
    }
}
