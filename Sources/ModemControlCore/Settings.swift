import Foundation

public enum VardeMode: String, Codable, CaseIterable, Sendable {
    case wide, narrow
}

public enum Service: String, CaseIterable, Identifiable, Sendable {
    case direwolf, vardefm, mercury, data2g, pat, rigctld
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .direwolf: "Direwolf (packet)"
        case .vardefm: "VardeFM"
        case .mercury: "Mercury (HF)"
        case .data2g: "Data2G (HF)"
        case .pat: "Pat"
        case .rigctld: "Rig Control (rigctld)"
        }
    }
    /// The Pat transport name (as in Pat's `listen` list) that reaches this modem.
    public var patTransport: String? {
        switch self {
        case .direwolf: "ax25"
        case .vardefm: "varafm"
        case .mercury, .data2g: "varahf"
        case .pat, .rigctld: nil
        }
    }
    /// Executable name looked up on disk.
    public var binaryName: String {
        switch self {
        case .data2g: "data2g-host"
        default: rawValue
        }
    }
    /// Modems own the sound card, so only one may run at a time.
    public var isModem: Bool { self != .pat && self != .rigctld }
    public var usesSoundCard: Bool { isModem }
    public static var modems: [Service] { allCases.filter(\.isModem) }
    /// Sidebar groups: Services (Pat), Modems, Rig Control (rigctld).
    public static var services: [Service] { [.pat] }
    public static var rigControl: [Service] { [.rigctld] }
}

public enum ChannelIn: String, Codable, CaseIterable, Sendable { case left, right }
public enum ChannelOut: String, Codable, CaseIterable, Sendable { case left, right, both }
public enum PTTMethod: String, Codable, CaseIterable, Sendable { case cm108, none }
public enum MercuryPTT: String, Codable, CaseIterable, Sendable { case cm108, serial, rigctld, none }
/// Serial flow control for the radio's CAT cable (Hamlib's serial_handshake). Most USB CAT cables do not wire RTS/CTS.
public enum RigHandshake: String, Codable, CaseIterable, Sendable {
    case none = "None", hardware = "Hardware", software = "XONXOFF"
}
public enum Data2gPTT: String, Codable, CaseIterable, Sendable { case cm108, rigctld, none }

public struct Settings: Codable, Equatable, Sendable {
    // Station (shared)
    public var callsign = "N0CALL"
    public var locator = "AA00aa"

    // Audio (shared by every modem). Device names are CoreAudio names; both modems
    // accept a full name (VardeFM matches any unique part of it).
    public var audioInput = "USB PnP Sound Device"
    public var audioOutput = "USB PnP Sound Device"
    /// Channel selection applies to VardeFM; Direwolf runs one mono channel.
    public var audioInChannel = ChannelIn.left
    public var audioOutChannel = ChannelOut.both

    // Direwolf
    /// 1200 (AFSK, VHF packet) or 9600 (G3RUH).
    public var direwolfBaud = 1200
    public var direwolfPTT = PTTMethod.cm108
    /// Leader before each packet and PTT hold after it, in 10 ms units (Direwolf's TXDELAY / TXTAIL).
    /// Defaults are Direwolf's own leader (25) and the tail the Mac needed (30). A handheld on an audio-keyed
    /// interface wanted a longer leader (the preset sets 40); other radios key faster and may not need it.
    public var direwolfTxDelay = 25
    public var direwolfTxTail = 30
    /// Seconds between Direwolf's audio statistics lines (-a), which carry the receive level. 0 = off.
    public var direwolfStatsSeconds = 10
    /// Stations that only speak AX.25 v2.0 (LinBPQ does not do v2.2), space or comma separated. Direwolf then skips
    /// its failed v2.2 (SABME) attempt on every connect: "V20 W4KIB-15".
    public var direwolfV20Calls = ""
    public var agwPort = 8000
    public var kissPort = 8001

    // VardeFM
    public var vardefmMode = VardeMode.wide
    /// Command port; the data port is this + 1. Pat connects to it.
    public var vardefmPort = 8300
    /// VardeFM's own --ptt spec: none, vox, cm108[:gpio][@path], rts:<port>, ...
    public var vardefmPTT = "cm108"
    /// Transmit level multiplier, applied on top of the card's output volume.
    public var vardefmTxGain = 1.0
    /// Leader before each burst, seconds: longer than the radio's key-up time.
    public var vardefmTxDelay = 0.15
    /// Seconds PTT stays down after the audio.
    public var vardefmTxTail = 0.05

    // Mercury (open HF modem, VARA-style TCP)
    /// Command port; the data port is this + 1.
    public var mercuryPort = 8300
    /// Transmit gain in dB, -20 to 20 (its [audio] tx_gain_db). Read once at start.
    public var mercuryTxGainDb = 0.0
    public var mercuryPTT = MercuryPTT.cm108
    /// Serial port for serial PTT, or a CM108 device if auto-detection fails. Blank = default.
    public var mercuryPTTDevice = ""

    // Data2G (open HF data modem, pre-release; only talks to other Data2G stations)
    /// Command port; the data port is this + 1.
    public var data2gPort = 8380
    public var data2gKissPort = 8390
    /// Transmit level in dB (--output-volume). 0 puts a burst's peak at full scale and can clip the radio's ALC.
    public var data2gOutputVolume = -10.0
    public var data2gPTT = Data2gPTT.cm108
    /// --rig-debug: Data2G's Hamlib trace as "hamlib:" lines in its log. For diagnosing PTT.
    public var data2gRigDebug = false

    // Rig control: Hamlib's rigctld, shared by the HF modems (PTT) and Pat (frequency)
    /// Off for VHF-only setups with no rig to control: the sidebar row greys out and nothing starts rigctld.
    public var rigControlEnabled = true
    /// Hamlib model number (3073 = IC-7300; the model list is in the Rig control panel).
    public var rigModel = 3073
    /// Serial port of the radio's CAT cable.
    public var rigDevice = ""
    public var rigBaud = 19200
    /// Hamlib defaults many Kenwood-type rigs to RTS/CTS; a CH340 or CP210x cable then never gets an answer.
    public var rigHandshake = RigHandshake.none
    /// TCP port rigctld listens on (localhost only).
    public var rigPort = 4532
    /// Extra rigctld --set-conf value, e.g. civaddr=0xB6. Blank = none.
    public var rigConf = ""
    /// rigctld -vvvv: logs every command it gets (PTT, frequency) and what it sends the radio. For diagnosing.
    public var rigVerbose = false

    /// Receive volume (0 to 1, the macOS input volume of the chosen card) to apply when each modem starts, keyed by
    /// the service name. Each modem wants a different level: VardeFM bursts near -6 dBFS, Direwolf packets near 50.
    public var inputVolumes: [String: Double] = [:]
    /// The same for the card's output volume, which sets the transmit drive (Direwolf has no gain control of its own).
    public var outputVolumes: [String: Double] = [:]

    /// Look up newer releases of the modems, Pat and Hamlib on GitHub when the app starts. Off = fully offline.
    /// Off by default: the app makes no network call unless you switch this on or press "Check now".
    public var checkForUpdates = false

    // Pat
    public var patHTTP = "localhost:8080"

    /// Optional absolute paths; empty means search the usual install locations.
    public var direwolfPath = ""
    public var vardefmPath = ""
    public var patPath = ""
    public var mercuryPath = ""
    public var data2gPath = ""
    public var rigctldPath = ""

    public init() {}

    /// Values proven on air with the iPhone VardeFM app, a Digirig Lite and an Icom ID-51A handheld: narrow mode, a
    /// 0.4 s leader, 0.1 s tail and 0.75 gain. The long leader is likely the handheld's key-up time, so it is a
    /// preset, not a default. Direwolf is set to match. PTT is left as the user set it: the Digirig Lite keys from
    /// the audio (PTT none) and from its CM108 GPIO pin, and both work on the Mac.
    public mutating func applyIPhoneTestedPreset() {
        direwolfTxDelay = 40
        direwolfTxTail = 30
        vardefmMode = .narrow
        vardefmTxDelay = 0.4
        vardefmTxTail = 0.1
        vardefmTxGain = 0.75
    }

    /// A call sign as the modems and Pat take it: letters and digits, an optional /portable suffix and -SSID.
    /// Anything else (spaces, quotes, newlines) is refused, because these values are written into config files
    /// and sent on a modem's command port.
    public static func isValidCallsign(_ s: String) -> Bool {
        s.range(of: #"\A[A-Za-z0-9]{3,8}(/[A-Za-z0-9]{1,3})?(-[0-9]{1,2})?\z"#, options: .regularExpression) != nil
    }

    /// A Maidenhead grid locator: AA00, AA00aa or AA00aa00.
    public static func isValidLocator(_ s: String) -> Bool {
        s.range(of: #"\A[A-Ra-r]{2}[0-9]{2}([A-Xa-x]{2}([0-9]{2})?)?\z"#, options: .regularExpression) != nil
    }

    /// A sound card name that is safe inside a quoted config line: no control characters, quotes or backslashes.
    public static func isValidDeviceName(_ s: String) -> Bool {
        !s.isEmpty && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || $0 == "\"" || $0 == "\\" }
    }

    /// `direwolfV20Calls` as valid, upper-case call signs (optionally with -SSID 0 to 15); anything else is dropped.
    public var v20Addresses: [String] {
        direwolfV20Calls
            .split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" || $0 == "\t" })
            .map { $0.uppercased() }
            .filter { $0.range(of: #"^[A-Z0-9]{1,6}(-([0-9]|1[0-5]))?$"#, options: .regularExpression) != nil }
    }

    /// Whether this modem is set to key the radio through rigctld, whether or not rig control is switched on.
    public func wantsRigctld(_ s: Service) -> Bool {
        switch s {
        case .mercury: mercuryPTT == .rigctld
        case .data2g: data2gPTT == .rigctld
        default: false
        }
    }

    /// Whether this modem will really use rigctld: it wants it and rig control is switched on.
    public func usesRigctld(_ s: Service) -> Bool { rigControlEnabled && wantsRigctld(s) }
}

public enum Paths {
    public static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacModemControl", isDirectory: true)
    }
    public static var settingsFile: URL { supportDir.appendingPathComponent("settings.json") }
    public static var mercuryIni: URL { supportDir.appendingPathComponent("mercury.ini") }
    public static var direwolfConf: URL { supportDir.appendingPathComponent("direwolf.conf") }
    public static var patConfigDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/pat")
    }
    public static var patConfig: URL { patConfigDir.appendingPathComponent("config.json") }
}

public struct SettingsStore {
    public let file: URL
    public init(file: URL = Paths.settingsFile) { self.file = file }

    /// Missing keys fall back to defaults, so settings saved by an older version still load.
    public func load() -> Settings {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defaults = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: defaults.merging(saved) { $1 }),
              let s = try? JSONDecoder().decode(Settings.self, from: merged) else { return Settings() }
        return s
    }

    public func save(_ s: Settings) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Program paths in here are launched by the app, so other accounts must not be able to edit the file.
        try ConfigRenderer.writePrivate(enc.encode(s), to: file)
    }
}
