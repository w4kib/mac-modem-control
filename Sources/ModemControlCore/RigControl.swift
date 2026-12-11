import Foundation

public struct RigModel: Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public init(id: Int, name: String) { self.id = id; self.name = name }
}

public enum RigControl {
    /// Baud rates offered in the picker; anything else is entered as a custom value.
    public static let commonBauds = [1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200]

    /// "Serial speed: 4800..115200 baud, 8N1, ctrl=CTS/RTS" from `rigctl -u`: the speeds Hamlib allows for the model.
    public static func parseSpeedRange(_ dump: String) -> ClosedRange<Int>? {
        guard let line = dump.split(separator: "\n").first(where: { $0.contains("Serial speed:") }),
              let m = line.range(of: #"(\d+)\.\.(\d+)"#, options: .regularExpression) else { return nil }
        let parts = line[m].components(separatedBy: "..").compactMap { Int($0) }
        guard parts.count == 2, parts[0] <= parts[1] else { return nil }
        return parts[0]...parts[1]
    }

    /// Asks Hamlib about a model. This only prints its capability table; it never opens the radio.
    public static func speedRange(model: Int, rigctl: String) -> ClosedRange<Int>? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: rigctl)
        p.arguments = ["-m", String(model), "-u"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseSpeedRange(String(decoding: data, as: UTF8.self))
    }

    /// Parse `rigctld -l`: columns are separated by two or more spaces.
    public static func parseModels(_ output: String) -> [RigModel] {
        output.split(separator: "\n").compactMap { line in
            let cols = line.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard cols.count >= 3, let id = Int(cols[0]) else { return nil }
            return RigModel(id: id, name: "\(cols[1]) \(cols[2])")
        }
    }

    /// Hamlib's model list, from the installed rigctld. Empty if it is not installed.
    public static func models(rigctld: String) -> [RigModel] {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: rigctld)
        p.arguments = ["-l"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parseModels(String(decoding: data, as: UTF8.self))
    }

    /// Serial ports a radio's CAT cable could appear as (callout devices, not the Bluetooth/console ones).
    public static func serialPorts(in dir: String = "/dev", list: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> [String] {
        list(dir)
            .filter { $0.hasPrefix("cu.") && !$0.contains("Bluetooth") && !$0.contains("debug-console") }
            .sorted()
            .map { dir + "/" + $0 }
    }
}
