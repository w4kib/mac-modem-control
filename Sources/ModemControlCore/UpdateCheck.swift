import Foundation

/// A dotted version such as `v1.0.1`, `4.7.2` or `1.0.0-beta1`, comparable by semver rules
/// (a pre-release sorts before its release; numeric identifiers compare as numbers).
public struct Version: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let numbers: [Int]
    public let pre: [String]

    public init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let core = t.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let nums = core[0].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !nums.isEmpty, !nums.contains(nil) else { return nil }
        numbers = nums.compactMap { $0 }
        pre = core.count > 1 ? core[1].split(separator: ".").map(String.init) : []
    }

    public var major: Int { numbers[0] }
    public var description: String { numbers.map(String.init).joined(separator: ".") + (pre.isEmpty ? "" : "-" + pre.joined(separator: ".")) }

    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.numbers.count, b.numbers.count) {
            let x = i < a.numbers.count ? a.numbers[i] : 0, y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        if a.pre.isEmpty != b.pre.isEmpty { return !a.pre.isEmpty }   // 1.0.0-beta1 < 1.0.0
        for (p, q) in zip(a.pre, b.pre) where p != q {
            switch (Int(p), Int(q)) {
            case let (m?, n?): return m < n
            case (_?, nil): return true
            case (nil, _?): return false
            default: return p < q
            }
        }
        return a.pre.count < b.pre.count
    }

    /// The first version-looking token in a program's output, after `marker` when given.
    public static func find(in text: String, after marker: String? = nil) -> Version? {
        var s = Substring(text)
        if let marker {
            guard let r = text.range(of: marker) else { return nil }
            s = text[r.upperBound...]
        }
        guard let r = s.range(of: #"v?\d+\.\d+(\.\d+)*(-[0-9A-Za-z.]+)?"#, options: .regularExpression) else { return nil }
        return Version(String(s[r]))
    }
}

/// One tool the app can compare against its newest upstream release.
public struct UpdateSource: Sendable, Equatable {
    public let service: Service
    public let name: String
    /// `owner/repo` on GitHub.
    public let repo: String
    /// Arguments that make the installed binary print its version, and the text that precedes the number.
    public let versionArgs: [String]
    public let marker: String?
    /// Only offer releases with the same major version as the installed one (Data2G 0.x and 1.x cannot talk on the air).
    public let sameMajorOnly: Bool
    /// How the user gets the newer one.
    public let howTo: String

    public static let pinned = "Use Update to install it."
    public static let all: [UpdateSource] = [
        UpdateSource(service: .pat, name: "Pat", repo: "la5nta/pat", versionArgs: ["version"], marker: "Pat", sameMajorOnly: false, howTo: pinned),
        UpdateSource(service: .vardefm, name: "VardeFM", repo: "notepid/vardeFM", versionArgs: ["--version"], marker: "vardefm", sameMajorOnly: false, howTo: pinned),
        UpdateSource(service: .mercury, name: "Mercury", repo: "Rhizomatica/mercury", versionArgs: ["-V"], marker: "Version", sameMajorOnly: false, howTo: pinned),
        UpdateSource(service: .data2g, name: "Data2G", repo: "arodland/Data2G", versionArgs: ["--version"], marker: nil, sameMajorOnly: true, howTo: pinned),
        UpdateSource(service: .rigctld, name: "Hamlib", repo: "Hamlib/Hamlib", versionArgs: ["--version"], marker: "Hamlib", sameMajorOnly: false, howTo: "Use Update to install it (brew upgrade hamlib)."),
        UpdateSource(service: .direwolf, name: "Direwolf", repo: "wb2osz/direwolf", versionArgs: ["-h"], marker: "Release", sameMajorOnly: false, howTo: "Use Update to install it (brew upgrade direwolf)."),
    ]
}

public struct UpdateInfo: Equatable, Sendable, Identifiable {
    public var id: Service { source.service }
    public let source: UpdateSource
    public let installed: Version
    public let latest: Version
    /// The release tag as upstream writes it (`v1.1.0`), which the installer fetches.
    public let tag: String
    public var message: String { "\(source.name) \(latest) is available (installed \(installed)). \(source.howTo)" }
}

public enum UpdateCheck {
    /// Whether a release tag is a plain version (`v1.2.3`, `1.0.0-beta1`, `4.7`). Tags come from GitHub, and git
    /// allows `$ ( ) ; | & ' "` and backticks in them; the installer pastes the tag into a bash script, so
    /// anything else is never offered or installed.
    public static func isSafeTag(_ tag: String) -> Bool {
        tag.range(of: #"\A[vV]?[0-9]+(\.[0-9]+){0,3}(-[0-9A-Za-z][0-9A-Za-z.-]*)?\z"#, options: .regularExpression) != nil
    }

    /// The newer releases among `sources`. `installed` returns the installed version, nil when the tool is absent or
    /// prints nothing readable; `releases` returns the upstream release tags, nil when they cannot be fetched.
    /// Pure, so tests can run it without a network or any installed tool.
    public static func newer(_ sources: [UpdateSource] = UpdateSource.all,
                             installed: (UpdateSource) -> Version?,
                             releases: (UpdateSource) -> [String]?) -> [UpdateInfo] {
        sources.compactMap { src in
            guard let have = installed(src), let tags = releases(src) else { return nil }
            let candidates = tags.filter(isSafeTag).compactMap { t in Version(t).map { (tag: t, version: $0) } }
                .filter { !src.sameMajorOnly || $0.version.major == have.major }
            // Stable releases only, unless the installed one is itself a pre-release.
            let usable = candidates.filter { have.pre.isEmpty ? $0.version.pre.isEmpty : true }
            guard let top = usable.max(by: { $0.version < $1.version }), top.version > have else { return nil }
            return UpdateInfo(source: src, installed: have, latest: top.version, tag: top.tag)
        }
    }

    /// Runs `<binary> <args>` and parses its version. Blocks, with a timeout so a hung tool cannot stall the check.
    public static func installedVersion(of src: UpdateSource, override: String = "", timeout: TimeInterval = 5) -> Version? {
        guard let exe = Launcher.find(src.service.binaryName, override: override) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = src.versionArgs
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if let v = Version.find(in: text, after: src.marker) { return v }
        // Data2G's wrapper script names the version in the path it execs.
        if src.service == .data2g, let script = try? String(contentsOfFile: exe, encoding: .utf8) {
            return Version.find(in: script, after: "/data2g/")
        }
        return nil
    }

    /// Release tags from GitHub (the newest 30, including pre-releases). Blocks; nil when offline or rate limited.
    public static func releaseTags(repo: String, timeout: TimeInterval = 8) -> [String]? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=30") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MacModemControl", forHTTPHeaderField: "User-Agent")
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let data, (resp as? HTTPURLResponse)?.statusCode == 200 { box.data = data }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 2)
        guard let data = box.data, let list = try? JSONDecoder().decode([Release].self, from: data) else { return nil }
        return list.filter { !$0.draft }.map(\.tag_name)
    }

    private struct Release: Decodable { let tag_name: String; let draft: Bool }
    private final class Box: @unchecked Sendable { var data: Data? }

    /// The live check: every installed tool against GitHub. Blocks; call it off the main thread.
    public static func live(overrides: [Service: String] = [:]) -> [UpdateInfo] {
        newer(installed: { installedVersion(of: $0, override: overrides[$0.service] ?? "") },
              releases: { releaseTags(repo: $0.repo) })
    }
}
