import Foundation

public struct LaunchSpec: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]? = nil

    public init(executable: String, arguments: [String], environment: [String: String]? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
    }
}

public enum LaunchError: Error, LocalizedError, Equatable {
    case notFound(String)
    case invalid(String)
    public var errorDescription: String? {
        switch self {
        case .notFound(let n): "\(n) not found. Run `make install` or set its path in Settings."
        case .invalid(let m): m
        }
    }
}

public enum Launcher {
    static let searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "~/go/bin", "~/bin", "/usr/bin"]

    /// A program the app launches runs with the app's microphone permission, so a program path from the settings
    /// is only used when other accounts cannot have swapped it: it must be owned by you or root, not writable by
    /// group or others, and not in a world-writable directory. A path that does not exist passes here (the
    /// caller reports it as missing).
    public static func isTrustedProgram(_ path: String) -> Bool {
        let fm = FileManager.default
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard let a = try? fm.attributesOfItem(atPath: real) else { return true }
        let mode = (a[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let owner = (a[.ownerAccountID] as? NSNumber)?.uint32Value ?? .max
        guard owner == getuid() || owner == 0, mode & 0o022 == 0 else { return false }
        let dir = (real as NSString).deletingLastPathComponent
        if let d = try? fm.attributesOfItem(atPath: dir), let dm = (d[.posixPermissions] as? NSNumber)?.intValue,
           dm & 0o002 != 0, dm & 0o1000 == 0 { return false }
        return true
    }

    static func untrustedMessage(_ name: String, _ path: String) -> String {
        "The \(name) path in Settings (\(path)) is not trusted: it must be owned by you, not writable by other users, and not in a world-writable folder. Fix its permissions (chmod go-w) or clear the path."
    }

    static func requireTrusted(_ name: String, _ override: String, fileExists: (String) -> Bool) throws {
        guard !override.isEmpty else { return }
        let o = (override as NSString).expandingTildeInPath
        if fileExists(o), !isTrustedProgram(o) { throw LaunchError.invalid(untrustedMessage(name, override)) }
    }

    /// GUI apps do not inherit the shell PATH, so look in the usual places.
    public static func find(_ name: String, override: String, fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                            trusted: (String) -> Bool = Launcher.isTrustedProgram) -> String? {
        let o = (override as NSString).expandingTildeInPath
        if !override.isEmpty { return fileExists(o) && trusted(o) ? o : nil }
        for d in searchDirs {
            let p = ((d as NSString).expandingTildeInPath as NSString).appendingPathComponent(name)
            if fileExists(p) { return p }
        }
        return nil
    }

    /// Mercury's -P takes none, hamlib, serial, cm108 or hermes_shm. Our "rigctld" is Hamlib talking to a rigctld (NET rigctl, -R 2).
    static func mercuryPTTMethod(_ p: MercuryPTT) -> String { p == .rigctld ? "hamlib" : p.rawValue }

    /// -k picks the capture channel; PTT is Mercury's own (Pat does not key it).
    static func mercuryArgs(_ s: Settings, ini: String) -> [String] {
        var a = ["-C", ini, "-x", "coreaudio", "-i", s.audioInput, "-o", s.audioOutput,
                 "-p", String(s.mercuryPort), "-k", s.audioInChannel.rawValue,
                 "-P", mercuryPTTMethod(s.mercuryPTT)]
        if s.mercuryPTT == .rigctld {
            // -R 2 is Hamlib's NET rigctl model; -A is then the rigctld address.
            a += ["-R", "2", "-A", "localhost:\(s.rigPort)"]
        } else if s.mercuryPTT != .none, !s.mercuryPTTDevice.isEmpty { a += ["-A", s.mercuryPTTDevice] }
        return a
    }

    /// Flags as verified on the Linux gateway; `--no-rig` keeps Data2G's own rig control and PTT off.
    static func data2gArgs(_ s: Settings) -> [String] {
        // rigctld: Hamlib NET rigctl (model 2) with CAT as the PTT method. Data2G 1.0.0-beta1 accepts `--ptt-method cat` (seen on the Mac).
        let ptt: [String] = switch s.data2gPTT {
        case .cm108: ["--ptt-method", "cm108", "--rig-model", "0"]
        case .rigctld: ["--rig-model", "2", "--rig-device", "localhost:\(s.rigPort)", "--ptt-method", "cat"]
        case .none: ["--no-rig"]
        }
        return ["--input-device", s.audioInput, "--output-device", s.audioOutput,
                "--command-port", String(s.data2gPort), "--kiss-port", String(s.data2gKissPort),
                "--output-volume", num(s.data2gOutputVolume)] + ptt + (s.data2gRigDebug && s.data2gPTT != .none ? ["--rig-debug"] : [])
    }

    /// What a Direwolf calibration tone sends: alternating mark/space, mark only, space only, or silence with PTT keyed.
    public enum DirewolfTone: String, CaseIterable, Sendable { case alternating = "a", mark = "m", space = "s", pttOnly = "p" }

    /// The command that keys the radio and plays a test tone. Direwolf's runs until interrupted; VardeFM's ends by itself.
    public static func toneSpec(for service: Service, settings s: Settings, tone: DirewolfTone = .alternating,
                                seconds: Int, freqHz: Int = 1000, level: Double = 1,
                                direwolfConf: String = Paths.direwolfConf.path,
                                fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) throws -> LaunchSpec {
        switch service {
        case .direwolf:
            try requireTrusted("direwolf", s.direwolfPath, fileExists: fileExists)
            guard let exe = find("direwolf", override: s.direwolfPath, fileExists: fileExists) else { throw LaunchError.notFound("direwolf") }
            return LaunchSpec(executable: exe, arguments: ["-t", "0", "-c", direwolfConf, "-x", tone.rawValue])
        case .vardefm:
            try requireTrusted("vardefm", s.vardefmPath, fileExists: fileExists)
            guard let exe = find("vardefm", override: s.vardefmPath, fileExists: fileExists) else { throw LaunchError.notFound("vardefm") }
            return LaunchSpec(executable: exe, arguments: ["tone", "--audio-out", s.audioOutput, "--out-channel", s.audioOutChannel.rawValue,
                                                           "--ptt", s.vardefmPTT, "--freq", String(freqHz), "--level", num(level), "--seconds", String(seconds)])
        default:
            throw LaunchError.invalid("\(service.title) has no tone command. Use the transmit test.")
        }
    }

    /// Bound to localhost: rigctld has no login and accepts commands that key the radio.
    static func rigctldArgs(_ s: Settings) -> [String] {
        var a = ["-m", String(s.rigModel), "-r", s.rigDevice, "-s", String(s.rigBaud), "-t", String(s.rigPort), "-T", "127.0.0.1"]
        let conf = ["serial_handshake=\(s.rigHandshake.rawValue)"] + (s.rigConf.isEmpty ? [] : [s.rigConf])
        a += ["--set-conf=\(conf.joined(separator: ","))"]
        if s.rigVerbose { a.append("-vvvv") }
        return a
    }

    static func num(_ d: Double) -> String { String(format: "%g", d) }

    public static func spec(for service: Service, settings s: Settings, direwolfConf: String = Paths.direwolfConf.path, patConfig: String = Paths.patConfig.path, mercuryIni: String = Paths.mercuryIni.path, fileExists: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                            trusted: (String) -> Bool = Launcher.isTrustedProgram) throws -> LaunchSpec {
        let (name, override) = switch service {
        case .direwolf: ("direwolf", s.direwolfPath)
        case .vardefm: ("vardefm", s.vardefmPath)
        case .mercury: ("mercury", s.mercuryPath)
        case .data2g: ("data2g-host", s.data2gPath)
        case .pat: ("pat", s.patPath)
        case .rigctld: ("rigctld", s.rigctldPath)
        }
        if service == .rigctld, s.rigDevice.isEmpty {
            throw LaunchError.invalid("Choose the radio's serial port in Rig Control settings first.")
        }
        if !override.isEmpty {
            let o = (override as NSString).expandingTildeInPath
            if fileExists(o), !trusted(o) { throw LaunchError.invalid(untrustedMessage(name, override)) }
        }
        guard let exe = find(name, override: override, fileExists: fileExists, trusted: trusted) else { throw LaunchError.notFound(name) }
        let args: [String] = switch service {
        case .direwolf: ["-t", "0", "-a", String(s.direwolfStatsSeconds), "-c", direwolfConf]
        case .vardefm: ["modem", "--mode", s.vardefmMode.rawValue,
                        "--audio-in", s.audioInput, "--audio-out", s.audioOutput,
                        "--in-channel", s.audioInChannel.rawValue, "--out-channel", s.audioOutChannel.rawValue,
                        "--ptt", s.vardefmPTT,
                        "--tx-gain", num(s.vardefmTxGain), "--txdelay", num(s.vardefmTxDelay), "--txtail", num(s.vardefmTxTail),
                        "--port", String(s.vardefmPort)]
        case .mercury: mercuryArgs(s, ini: mercuryIni)
        case .data2g: data2gArgs(s)
        case .pat: ["--config", patConfig, "http"]
        case .rigctld: rigctldArgs(s)
        }
        return LaunchSpec(executable: exe, arguments: args)
    }
}
