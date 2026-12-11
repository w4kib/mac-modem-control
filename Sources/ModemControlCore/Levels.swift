import Foundation

public struct LevelReading: Equatable, Sendable {
    public var value: Int
    public var at: Date
    public init(value: Int, at: Date = Date()) { self.value = value; self.at = at }
}

/// The radio's ALC meter as Hamlib reports it: 0 to 1, which is the radio's own 0 to 120 scale divided by 120.
public struct ALCReading: Equatable, Sendable {
    public var value = 0.0
    public var peak = 0.0
    public var valid = false
    /// The scale the radio itself shows: 120 for Icom (Hamlib), 30 for Kenwood-type meters.
    public var fullScale = 120
    public init() {}
    public var onRadioScale: Int { Int((value * Double(fullScale)).rounded()) }
    public var peakOnRadioScale: Int { Int((peak * Double(fullScale)).rounded()) }
}

/// One poll of the ALC meter.
public struct ALCSample: Equatable, Sendable {
    public var value: Double?      // 0...1 of fullScale; nil when there is no ALC reading
    public var fullScale: Int
    public var source: String
    public var note: String?
    /// Hamlib could not read ALC on this radio, so later polls should skip it and read the meter directly.
    public var hamlibFailed: Bool
}

/// Kenwood-type meter replies: `RM` + meter number (1 SWR, 2 COMP, 3 ALC) + four digits, 0 to 30.
public enum KenwoodMeter {
    public static let fullScale = 30
    public static func parse(_ reply: String) -> (meter: Int, value: Int)? {
        guard let r = reply.range(of: #"RM([0-9])([0-9]{4});"#, options: .regularExpression) else { return nil }
        let t = reply[r]
        guard let meter = Int(t.dropFirst(2).prefix(1)), let value = Int(t.dropFirst(3).prefix(4)) else { return nil }
        return (meter, value)
    }
}

public enum Levels {
    private static let heard = try! NSRegularExpression(pattern: #"audio level\s*=\s*(\d+)"#, options: .caseInsensitive)
    private static let stats = try! NSRegularExpression(pattern: #"receive audio levels? CH0 (\d+)"#, options: .caseInsensitive)

    /// Direwolf prints its level on every decoded packet ("audio level = 76(...)") and, with -a, in its
    /// statistics line ("... receive audio level CH0 52"). Both use 0-200.
    public static func direwolfLevel(in line: String) -> Int? {
        let r = NSRange(line.startIndex..., in: line)
        for re in [heard, stats] {
            if let m = re.firstMatch(in: line, range: r), let g = Range(m.range(at: 1), in: line) { return Int(line[g]) }
        }
        return nil
    }

    private static let v20Hint = try! NSRegularExpression(pattern: #"([A-Za-z0-9]{1,6}(?:-\d{1,2})?) doesn't understand AX\.25 v2\.2"#)

    /// Direwolf says "W4KIB-15 doesn't understand AX.25 v2.2" when a station answers its v2.2 attempt with FRMR.
    public static func v20Station(in line: String) -> String? {
        let r = NSRange(line.startIndex..., in: line)
        guard let m = v20Hint.firstMatch(in: line, range: r), let g = Range(m.range(at: 1), in: line) else { return nil }
        return String(line[g]).uppercased()
    }

    /// Direwolf's scale: 200 is a full-scale swing, so 100 is about -6 dBFS and 50 about -12 dBFS.
    public static func dbfs(direwolf level: Int) -> Double {
        level <= 0 ? -.infinity : 20 * log10(Double(level) / 200)
    }

    /// Output of `rigctl get_level ALC`. Anything outside 0...1.5 is noise from a failed read.
    public static func parseALC(_ output: String) -> Double? {
        guard let v = Double(output.trimmingCharacters(in: .whitespacesAndNewlines)), v >= 0, v <= 1.5 else { return nil }
        return v
    }
}

/// Reads the radio's ALC meter through rigctl (talking to our rigctld as Hamlib NET rigctl).
public enum ALCReader {
    /// Hamlib first. Some radios (the FX-4CR answers only the selected meter, not the three Hamlib's TS-590 code
    /// wants) make that time out, so fall back to asking the radio for its meter with a plain `RM;`. Read-only:
    /// nothing is selected or set. The FX-4CR keeps reporting meter 1 even while transmitting, so on it ALC is
    /// not available over CAT.
    public static func sample(rigctl: String, port: Int, tryHamlib: Bool) -> ALCSample {
        if tryHamlib, let v = read(rigctl: rigctl, port: port) {
            return ALCSample(value: v, fullScale: 120, source: "Hamlib", note: nil, hamlibFailed: false)
        }
        let reply = raw("RM;", rigctl: rigctl, port: port)
        guard let m = KenwoodMeter.parse(reply) else {
            return ALCSample(value: nil, fullScale: KenwoodMeter.fullScale, source: "radio meter (RM;)",
                             note: "No meter reply from the radio.", hamlibFailed: true)
        }
        guard m.meter == 3 else {
            return ALCSample(value: nil, fullScale: KenwoodMeter.fullScale, source: "radio meter (RM;)",
                             note: "The radio reports meter \(m.meter) (1 SWR, 2 COMP), not ALC. If it stays on that meter while transmitting, this radio does not send ALC over CAT: read it on the radio's own display.", hamlibFailed: true)
        }
        return ALCSample(value: min(1, Double(m.value) / Double(KenwoodMeter.fullScale)), fullScale: KenwoodMeter.fullScale,
                         source: "radio meter (RM;)", note: nil, hamlibFailed: true)
    }

    /// Sends a raw command through rigctld (`w`) and returns the radio's reply. Only ever used for read queries.
    static func raw(_ command: String, rigctl: String, port: Int, timeout: TimeInterval = 3) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: rigctl)
        p.arguments = ["-m", "2", "-r", "localhost:\(port)", "w", command]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); kill.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    public static func read(rigctl: String, port: Int, timeout: TimeInterval = 2) -> Double? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: rigctl)
        p.arguments = ["-m", "2", "-r", "localhost:\(port)", "get_level", "ALC"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        kill.cancel()
        return Levels.parseALC(String(decoding: data, as: UTF8.self))
    }
}

/// Read-only checks of the radio through our running rigctld: the dial frequency and mode. Nothing is set or keyed.
public enum RigProbe {
    /// `14078000` and `USB` become "14.078000 MHz USB".
    public static func summary(frequency: String, mode: String) -> String? {
        guard let hz = Double(frequency.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let m = mode.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return String(format: "%.6f MHz", hz / 1_000_000) + (m.isEmpty ? "" : " \(m)")
    }

    /// One read command through rigctld, as `rigctl -m 2` (Hamlib NET rigctl). Read-only.
    static func get(_ cmd: String, rigctl: String, port: Int, timeout: TimeInterval = 6) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: rigctl)
        p.arguments = ["-m", "2", "-r", "localhost:\(port)", cmd]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); kill.cancel()
        return String(decoding: d, as: UTF8.self)
    }

    public static func read(rigctl: String, port: Int) -> String {
        summary(frequency: get("f", rigctl: rigctl, port: port), mode: get("m", rigctl: rigctl, port: port))
            ?? "No answer from the radio. Check the model, serial port, baud rate and flow control."
    }

    /// Whether rigctld can really talk to the radio: a listening port is not enough, since a rigctld that has lost the
    /// radio still accepts connections.
    public static func radioAnswers(rigctl: String, port: Int) -> Bool {
        Double(get("f", rigctl: rigctl, port: port, timeout: 4).trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }
}
