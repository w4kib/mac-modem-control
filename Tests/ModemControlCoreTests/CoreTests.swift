import Foundation
import XCTest
@testable import ModemControlCore

final class LauncherTests: XCTestCase {
    func testProgramPathsOthersCouldHaveSwappedAreRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let exe = dir.appendingPathComponent("direwolf")
        try Data("#!/bin/sh\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        XCTAssertTrue(Launcher.isTrustedProgram(exe.path))
        XCTAssertEqual(Launcher.find("direwolf", override: exe.path), exe.path)

        try FileManager.default.setAttributes([.posixPermissions: 0o757], ofItemAtPath: exe.path)   // world-writable
        XCTAssertFalse(Launcher.isTrustedProgram(exe.path))
        XCTAssertNil(Launcher.find("direwolf", override: exe.path))
        var s = Settings(); s.direwolfPath = exe.path
        XCTAssertThrowsError(try Launcher.spec(for: .direwolf, settings: s)) { XCTAssertTrue("\($0)".contains("not trusted") || ($0 as? LaunchError).map { if case .invalid = $0 { true } else { false } } == true) }
        XCTAssertThrowsError(try Launcher.toneSpec(for: .direwolf, settings: s, seconds: 1))

        try FileManager.default.setAttributes([.posixPermissions: 0o775], ofItemAtPath: exe.path)   // group-writable
        XCTAssertFalse(Launcher.isTrustedProgram(exe.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: dir.path)   // swappable folder
        XCTAssertFalse(Launcher.isTrustedProgram(exe.path))
        XCTAssertTrue(Launcher.isTrustedProgram("/no/such/program"), "a missing file is reported as missing, not untrusted")
    }

    func testVardefmDefaultsToWide() throws {
        let spec = try Launcher.spec(for: .vardefm, settings: Settings(), fileExists: { _ in true })
        XCTAssertEqual(Array(spec.arguments.prefix(3)), ["modem", "--mode", "wide"])
        XCTAssertTrue(spec.arguments.contains("cm108"))
    }

    func testNarrowModeIsPassedThrough() throws {
        var s = Settings(); s.vardefmMode = .narrow
        let spec = try Launcher.spec(for: .vardefm, settings: s, fileExists: { _ in true })
        XCTAssertEqual(spec.arguments[2], "narrow")
    }

    func testMissingBinaryThrows() {
        XCTAssertThrowsError(try Launcher.spec(for: .pat, settings: Settings(), fileExists: { _ in false })) {
            XCTAssertEqual($0 as? LaunchError, .notFound("pat"))
        }
    }

    func testOverridePathIsUsedExclusively() {
        XCTAssertEqual(Launcher.find("x", override: "/a/x", fileExists: { $0 == "/a/x" }), "/a/x")
        XCTAssertNil(Launcher.find("x", override: "/a/x", fileExists: { $0 == "/opt/homebrew/bin/x" }))
    }
}

final class ConfigTests: XCTestCase {
    func testDirewolfConfigHasStationValues() {
        var s = Settings(); s.callsign = "K1ABC"; s.agwPort = 9000
        let c = ConfigRenderer.direwolf(s)
        XCTAssertTrue(c.contains("MYCALL K1ABC"))
        XCTAssertTrue(c.contains("AGWPORT 9000"))
    }

    func testPatMergeKeepsPasswordAndUpdatesStation() throws {
        var s = Settings(); s.callsign = "K1ABC"
        let existing = #"{"secure_login_password":"hunter2","mycall":"OLD","extra":1}"#.data(using: .utf8)
        let out = try ConfigRenderer.pat(s, existing: existing)
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any])
        XCTAssertEqual(j["secure_login_password"] as? String, "hunter2")
        XCTAssertEqual(j["mycall"] as? String, "K1ABC")
        XCTAssertEqual(j["extra"] as? Int, 1)
    }

    func testUnreadablePatConfigIsNeverOverwritten() {
        XCTAssertThrowsError(try ConfigRenderer.pat(Settings(), existing: Data("{not json".utf8))) {
            XCTAssertEqual($0 as? ConfigError, .patConfigUnreadable)
        }
        XCTAssertThrowsError(try ConfigRenderer.pat(Settings(), existing: Data("[1,2]".utf8)))
    }

    func testPasswordSurvivesEveryModem() throws {
        let existing = #"{"secure_login_password":"hunter2"}"#.data(using: .utf8)
        for m in [Service.direwolf, .vardefm, .mercury, .data2g, nil] {
            let j = try JSONSerialization.jsonObject(with: ConfigRenderer.pat(Settings(), existing: existing, modem: m)) as? [String: Any]
            XCTAssertEqual(j?["secure_login_password"] as? String, "hunter2")
        }
    }

    /// Pat's config and our backup hold the Winlink password: they must stay 0600, as Pat writes them.
    func testPatConfigAndBackupArePrivate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cfg = dir.appendingPathComponent("config.json")
        try Data(#"{"secure_login_password":"hunter2"}"#.utf8).write(to: cfg)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cfg.path)
        try ConfigRenderer.writeAll(Settings(), modem: .vardefm, direwolfConf: dir.appendingPathComponent("d.conf"),
                                    patConfig: cfg, mercuryIni: dir.appendingPathComponent("m.ini"))
        let mode = { (u: URL) in (try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? NSNumber)?.intValue }
        let backup = cfg.appendingPathExtension("macmodemcontrol.bak")
        XCTAssertEqual(try mode(cfg), 0o600)
        XCTAssertEqual(try mode(backup), 0o600)
        try ConfigRenderer.setPatPassword("new", patConfig: cfg)
        XCTAssertEqual(try mode(cfg), 0o600)
        XCTAssertEqual(ConfigRenderer.patPassword(patConfig: cfg), "new")

        // Files left 0644 by an earlier version are tightened.
        for u in [cfg, backup] { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: u.path) }
        ConfigRenderer.restrictPatFiles(patConfig: cfg)
        XCTAssertEqual(try mode(cfg), 0o600)
        XCTAssertEqual(try mode(backup), 0o600)
        // No temporary files are left behind.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".tmp") }, [])
    }

    func testCallsignLocatorAndDeviceNamesAreValidated() throws {
        for c in ["W1AW", "N0CALL", "W4KIB-15", "K1ABC/P", "w1aw-5"] { XCTAssertTrue(Settings.isValidCallsign(c), c) }
        for c in ["", "AB", "W1AW\nCOMMENTCMD x", "W1AW X", "W1AW\"", "W1AW;id", "W1AW-123", "W1AW\n"] { XCTAssertFalse(Settings.isValidCallsign(c), c) }
        for l in ["AA00", "FN31", "FN31pr", "fn31pr42"] { XCTAssertTrue(Settings.isValidLocator(l), l) }
        for l in ["", "ZZ99", "FN3", "FN31pr\nX"] { XCTAssertFalse(Settings.isValidLocator(l), l) }
        XCTAssertTrue(Settings.isValidDeviceName("USB PnP Sound Device"))
        for n in ["", "USB\"\nPTT", "a\\b", "x\ry"] { XCTAssertFalse(Settings.isValidDeviceName(n), n) }

        var bad = Settings(); bad.callsign = "W1AW\nCOMMENTCMD touch /tmp/x"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try ConfigRenderer.writeAll(bad, direwolfConf: dir.appendingPathComponent("d.conf"),
                                                         patConfig: dir.appendingPathComponent("c.json"), mercuryIni: dir.appendingPathComponent("m.ini")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "nothing is written when a value is refused")
        var badCard = Settings(); badCard.audioInput = "USB\"\nPTT CM108 /dev/x"
        XCTAssertThrowsError(try ConfigRenderer.validate(badCard))
        XCTAssertNoThrow(try ConfigRenderer.validate(Settings()))
    }

    func testSettingsFileIsPrivate() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        try SettingsStore(file: f).save(Settings())
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: f.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testSettingsRoundTrip() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let store = SettingsStore(file: f)
        var s = Settings(); s.callsign = "W1AW"; s.vardefmMode = .narrow
        try store.save(s)
        XCTAssertEqual(store.load(), s)
    }
}

final class InstallerTests: XCTestCase {
    func testVersionsMatchVersionsEnv() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("versions.env"), encoding: .utf8)
        XCTAssertTrue(text.contains("PAT_VERSION=\(Installer.patVersion)"))
        XCTAssertTrue(text.contains("VARDEFM_VERSION=\(Installer.vardefmVersion)"))
        XCTAssertTrue(text.contains("MERCURY_VERSION=\(Installer.mercuryVersion)"))
        XCTAssertTrue(text.contains("MERCURY_COMMIT=\(Installer.mercuryCommit)"))
        XCTAssertTrue(text.contains("DATA2G_VERSION=\(Installer.data2gVersion)"))
        XCTAssertTrue(text.contains("VARDEFM_SHA256_ARM64=\(Installer.vardefmSHA.arm64)"))
        XCTAssertTrue(text.contains("VARDEFM_SHA256_AMD64=\(Installer.vardefmSHA.amd64)"))
    }

    func testScriptsAreValidBash() throws {
        for s in Service.allCases {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-n", "-c", Installer.script(for: s)]
            try p.run(); p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0, "\(s)")
        }
    }
}

@MainActor
final class StationTests: XCTestCase {
    var lastModem: Service?

    var applied: [(value: Double, device: String, input: Bool)] = []
    var cardIn: Double? = 0.9
    var cardOut: Double? = 0.8

    func makeStation() -> Station {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        return Station(store: SettingsStore(file: f), writeConfigs: { _, m in self.lastModem = m },
                       makeSpec: { _, _ in LaunchSpec(executable: "/bin/sleep", arguments: ["30"]) },
                       cardLevels: .init(get: { _, input in input ? self.cardIn : self.cardOut },
                                         set: { v, d, input in self.applied.append((v, d, input)); return true }))
    }

    func testSavedVolumesAreAppliedWhenThatModemStarts() async throws {
        let st = makeStation()
        cardIn = 0.4; cardOut = 0.7
        st.saveVolumes(for: .direwolf)
        XCTAssertEqual(st.settings.inputVolumes["direwolf"], 0.4)
        XCTAssertEqual(st.settings.outputVolumes["direwolf"], 0.7)
        st.start(.pat)
        st.start(.vardefm)
        XCTAssertTrue(applied.isEmpty, "only modems with saved volumes get any applied")
        st.stopAll()
        // Stopping is asynchronous: until VardeFM has really exited it still holds the sound card and blocks Direwolf.
        try await Task.sleep(nanoseconds: 900_000_000)
        st.start(.direwolf)
        XCTAssertEqual(applied.count, 2)
        XCTAssertEqual(applied.first { $0.input }?.value, 0.4)
        XCTAssertEqual(applied.first { !$0.input }?.value, 0.7)
        st.clearVolumes(for: .direwolf)
        XCTAssertNil(st.settings.inputVolumes["direwolf"])
        XCTAssertNil(st.settings.outputVolumes["direwolf"])
        st.stopAll()
    }

    func testAddV20StationValidatesDedupesAndFlagsARestart() {
        let st = makeStation()
        st.addV20Station("w4kib-15")
        st.addV20Station("W4KIB-15")
        st.addV20Station("not a call")
        XCTAssertEqual(st.settings.v20Addresses, ["W4KIB-15"])
        st.addV20Station("N0CALL")
        XCTAssertEqual(st.settings.v20Addresses, ["W4KIB-15", "N0CALL"])
        XCTAssertFalse(st.direwolfRestartNeeded, "Direwolf is not running, so nothing to restart")
        st.start(.direwolf)
        st.addV20Station("W1AW")
        XCTAssertTrue(st.direwolfRestartNeeded)
        st.stopAll()
    }

    func testMissingSoundCardsAreReported() {
        var present: (inputs: [String], outputs: [String]) = (["Card A", "Mic"], ["Card A", "Speakers"])
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in }, presentCards: { present })
        st.settings.audioInput = "Card A"; st.settings.audioOutput = "Card A"
        st.refreshPresence()
        XCTAssertTrue(st.missingAudio.isEmpty)
        present = (["Mic"], ["Speakers"])
        st.refreshPresence()
        XCTAssertEqual(st.missingAudio, ["Card A (input)", "Card A (output)"])
        present = (["Card A"], ["Speakers"])
        st.refreshPresence()
        XCTAssertEqual(st.missingAudio, ["Card A (output)"])
    }

    var rigctldLaunches = 0

    func rigStation(listening: @escaping () -> Bool, responds: @escaping () -> Bool = { true }) -> Station {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        rigctldLaunches = 0
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in },
                         makeSpec: { svc, _ in
                             if svc == .rigctld { self.rigctldLaunches += 1 }
                             return LaunchSpec(executable: "/bin/sleep", arguments: ["30"])
                         },
                         rigListening: { _ in listening() }, rigResponds: { _ in responds() })
        st.settings.mercuryPTT = .rigctld
        st.settings.rigDevice = "/dev/cu.x"
        return st
    }

    func testModemWaitsForRigctldToListenThenStarts() async throws {
        var ready = false
        let st = rigStation(listening: { ready })
        st.start(.mercury)
        XCTAssertTrue(st.waitingForRig.contains(.mercury))
        XCTAssertEqual(st.state(.mercury), .stopped, "it must not launch before rigctld answers")
        XCTAssertTrue(st.isRunning(.rigctld), "rigctld itself is started first")
        ready = true
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertTrue(st.isRunning(.mercury))
        XCTAssertTrue(st.waitingForRig.isEmpty)
        st.stopAll()
    }

    func testModemStartsOnceAHealthyRigctldAnswers() async throws {
        let st = rigStation(listening: { true })
        st.start(.mercury)
        XCTAssertEqual(st.state(.mercury), .stopped, "the radio check comes before launching, even when rigctld already listens")
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertTrue(st.isRunning(.mercury))
        XCTAssertEqual(rigctldLaunches, 1, "a healthy rigctld is not restarted")
        st.stopAll()
    }

    func testSilentRigctldIsRestartedOnceThenTheModemStarts() async throws {
        var calls = 0
        let st = rigStation(listening: { true }, responds: { calls += 1; return calls > 1 })
        st.start(.mercury)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(rigctldLaunches, 2, "rigctld started once, then once more after it listened but did not answer")
        XCTAssertTrue(st.isRunning(.mercury))
        XCTAssertTrue(st.logs[.mercury]?.contains { $0.contains("restarting rigctld once") } == true)
        st.stopAll()
    }

    func testRadioThatNeverAnswersStopsTheModemWithANotice() async throws {
        let st = rigStation(listening: { true }, responds: { false })
        st.start(.mercury)
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertEqual(rigctldLaunches, 2, "restarted once, not in a loop")
        XCTAssertEqual(st.state(.mercury), .stopped)
        XCTAssertEqual(st.notice?.contains("radio does not answer"), true)
        XCTAssertTrue(st.waitingForRig.isEmpty)
        st.stopAll()
    }

    func testStopCancelsTheWaitForRigctld() async throws {
        var ready = false
        let st = rigStation(listening: { ready })
        st.start(.mercury)
        st.stop(.mercury)
        XCTAssertTrue(st.waitingForRig.isEmpty)
        ready = true
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(st.state(.mercury), .stopped, "a cancelled start must not launch later")
        st.stopAll()
    }

    func testRigControlOffBlocksRigctldAndHidesTheMissingPortWarning() {
        let st = makeStation()
        st.settings.rigDevice = "/dev/cu.gone"
        XCTAssertTrue(st.settings.rigControlEnabled)
        st.setRigControlEnabled(false)
        XCTAssertFalse(st.settings.rigControlEnabled)
        st.start(.rigctld)
        XCTAssertEqual(st.state(.rigctld), .stopped)
        XCTAssertEqual(st.notice?.contains("turned off"), true)
        st.notice = nil
        st.settings.mercuryPTT = .rigctld
        st.start(.mercury)
        XCTAssertEqual(st.state(.mercury), .stopped)
        XCTAssertEqual(st.notice?.contains("rig control is turned off"), true)
        st.refreshPresence()
        XCTAssertNil(st.missingRigPort)
    }

    func testRigControlOffMeansNoModemUsesRigctld() {
        var s = Settings(); s.mercuryPTT = .rigctld
        XCTAssertTrue(s.usesRigctld(.mercury))
        s.rigControlEnabled = false
        XCTAssertFalse(s.usesRigctld(.mercury))
        XCTAssertTrue(s.wantsRigctld(.mercury))
    }

    func testPickersAndSidebarShareTheStationsHardwareLists() {
        var ports = ["/dev/cu.a"]
        var cards: (inputs: [String], outputs: [String]) = (["In"], ["Out"])
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in }, presentCards: { cards }, presentPorts: { ports })
        XCTAssertEqual(st.serialPorts(), ["/dev/cu.a"])
        XCTAssertEqual(st.soundCards().inputs, ["In"])
        ports = ["/dev/cu.b"]; cards = (["In2"], ["Out2"])
        XCTAssertEqual(st.serialPorts(), ["/dev/cu.b"])
        XCTAssertEqual(st.soundCards().outputs, ["Out2"])
    }

    func testMissingRigPortIsReportedOnlyWhenConfigured() {
        var ports = ["/dev/cu.usbserial-1"]
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in }, presentPorts: { ports })
        st.refreshPresence()
        XCTAssertNil(st.missingRigPort, "no port chosen yet is not an error")
        st.settings.rigDevice = "/dev/cu.usbserial-1"
        st.refreshPresence()
        XCTAssertNil(st.missingRigPort)
        ports = []
        st.refreshPresence()
        XCTAssertEqual(st.missingRigPort, "/dev/cu.usbserial-1")
        ports = ["/dev/cu.usbserial-1"]
        st.refreshPresence()
        XCTAssertNil(st.missingRigPort)
    }

    func testUnreadableVolumesAreNotSaved() {
        let st = makeStation()
        cardIn = nil; cardOut = nil
        st.saveVolumes(for: .direwolf)
        XCTAssertNil(st.settings.inputVolumes["direwolf"])
        XCTAssertNotNil(st.notice)
    }

    func testTransmitTestsAreOffUntilSwitchedOn() {
        let st = makeStation()
        st.startTone(.direwolf, seconds: 3)
        XCTAssertEqual(st.test, .idle)
        XCTAssertNotNil(st.notice)
        st.notice = nil
        st.startConnectTest(.mercury, seconds: 10)
        XCTAssertEqual(st.test, .idle)
        XCTAssertNotNil(st.notice)
    }

    func testToneRefusedWhileAModemHoldsTheCard() {
        let st = makeStation()
        st.transmitTestsEnabled = true
        st.start(.direwolf)
        st.startTone(.vardefm, seconds: 3)
        XCTAssertEqual(st.test, .idle)
        XCTAssertEqual(st.notice?.contains("Direwolf"), true)
        st.stopAll()
    }

    func testConnectTestNeedsTheModemRunning() {
        let st = makeStation()
        st.transmitTestsEnabled = true
        st.startConnectTest(.mercury, seconds: 10)
        XCTAssertEqual(st.test, .idle)
        XCTAssertEqual(st.notice?.contains("must be running"), true)
    }

    func testModemStartsAfterTheOtherStops() async throws {
        let st = makeStation()
        st.start(.direwolf)
        st.stop(.direwolf)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        st.start(.vardefm)
        XCTAssertTrue(st.isRunning(.vardefm))
        st.stopAll()
    }
}

final class LevelsTests: XCTestCase {
    func testDirewolfLevelFromHeardAndStatsLines() {
        XCTAssertEqual(Levels.direwolfLevel(in: "W1AW audio level = 76(35/37)   [NONE]   ____||___"), 76)
        XCTAssertEqual(Levels.direwolfLevel(in: "ADEVICE0: Sample rate approx. 48.0 k, 0 errors, receive audio level CH0 52"), 52)
        XCTAssertEqual(Levels.direwolfLevel(in: "ADEVICE0: Sample rate approx. 48.0 k, 0 errors, receive audio levels CH0 61, CH1 10"), 61)
        XCTAssertNil(Levels.direwolfLevel(in: "Ready to accept AGW client application 0 on port 8000"))
    }

    func testV20HintIsParsedFromDirewolfsLog() {
        XCTAssertEqual(Levels.v20Station(in: "W4KIB-15 doesn't understand AX.25 v2.2.  Trying v2.0 ..."), "W4KIB-15")
        XCTAssertEqual(Levels.v20Station(in: "n0call doesn't understand AX.25 v2.2.  Trying v2.0 ..."), "N0CALL")
        XCTAssertNil(Levels.v20Station(in: "Stream 0: Connected to W4KIB-15.  (v2.0)"))
    }

    func testDirewolfScaleIsDBFS() {
        XCTAssertEqual(Levels.dbfs(direwolf: 100), -6.02, accuracy: 0.05)
        XCTAssertEqual(Levels.dbfs(direwolf: 50), -12.04, accuracy: 0.05)
        XCTAssertEqual(Levels.dbfs(direwolf: 0), -.infinity)
    }

    @MainActor
    func testALCPollingStopsWhenTheRadioHasNoALC() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let noALC = ALCSample(value: nil, fullScale: 30, source: "radio meter (RM;)", note: "meter 1", hamlibFailed: true)
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in },
                         makeSpec: { _, _ in LaunchSpec(executable: "/bin/sleep", arguments: ["30"]) },
                         rigctlPath: { "/usr/bin/true" }, alcSampler: { _, _, _ in noALC })
        st.settings.rigDevice = "/dev/cu.x"
        st.startALC()
        XCTAssertTrue(st.alcWatching)
        try await Task.sleep(nanoseconds: 2_600_000_000)
        XCTAssertFalse(st.alcWatching, "polling a meter the radio lacks must stop")
        XCTAssertEqual(st.alcNote?.contains("does not report it over CAT"), true)
        st.stopAll()
    }

    @MainActor
    func testALCPollingContinuesWhenTheRadioReportsIt() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        let good = ALCSample(value: 0.3, fullScale: 120, source: "Hamlib", note: nil, hamlibFailed: false)
        let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in },
                         makeSpec: { _, _ in LaunchSpec(executable: "/bin/sleep", arguments: ["30"]) },
                         rigctlPath: { "/usr/bin/true" }, alcSampler: { _, _, _ in good })
        st.settings.rigDevice = "/dev/cu.x"
        st.startALC()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertTrue(st.alcWatching)
        XCTAssertTrue(st.alc.valid)
        st.stopAll()
    }

    func testKenwoodMeterReplyIsParsed() {
        XCTAssertTrue(KenwoodMeter.parse("RM10010; ")?.meter == 1 && KenwoodMeter.parse("RM10010; ")?.value == 10)
        let alc = KenwoodMeter.parse("RM30012;\n")
        XCTAssertEqual(alc?.meter, 3)
        XCTAssertEqual(alc?.value, 12)
        XCTAssertNil(KenwoodMeter.parse("RPRT -1"))
        XCTAssertNil(KenwoodMeter.parse("RM3;"))
    }

    func testALCScaleFollowsTheRadio() {
        var a = ALCReading(); a.fullScale = 30; a.value = 0.4; a.peak = 0.8
        XCTAssertEqual(a.onRadioScale, 12)
        XCTAssertEqual(a.peakOnRadioScale, 24)
    }

    func testALCParsingAndScale() {
        XCTAssertEqual(Levels.parseALC("0.350000\n"), 0.35)
        XCTAssertNil(Levels.parseALC("RPRT -1"))
        XCTAssertNil(Levels.parseALC("7.0"))
        var a = ALCReading(); a.value = 0.5; a.peak = 0.25
        XCTAssertEqual(a.onRadioScale, 60)
        XCTAssertEqual(a.peakOnRadioScale, 30)
    }
}

final class ToneTests: XCTestCase {
    func testDirewolfToneArgs() throws {
        let a = try Launcher.toneSpec(for: .direwolf, settings: Settings(), tone: .mark, seconds: 5, direwolfConf: "/d.conf", fileExists: { _ in true }).arguments
        XCTAssertEqual(a, ["-t", "0", "-c", "/d.conf", "-x", "m"])
    }

    func testVardefmToneArgsUseSharedAudioAndItsPTT() throws {
        var s = Settings(); s.audioOutput = "Out"; s.vardefmPTT = "cm108"
        let a = try Launcher.toneSpec(for: .vardefm, settings: s, seconds: 7, freqHz: 1500, level: 0.5, fileExists: { _ in true }).arguments
        XCTAssertEqual(Array(a.prefix(1)), ["tone"])
        XCTAssertEqual(a[a.firstIndex(of: "--audio-out")! + 1], "Out")
        XCTAssertEqual(a[a.firstIndex(of: "--ptt")! + 1], "cm108")
        XCTAssertEqual(a[a.firstIndex(of: "--freq")! + 1], "1500")
        XCTAssertEqual(a[a.firstIndex(of: "--level")! + 1], "0.5")
        XCTAssertEqual(a[a.firstIndex(of: "--seconds")! + 1], "7")
    }

    func testMercuryAndData2gHaveNoTone() {
        XCTAssertThrowsError(try Launcher.toneSpec(for: .mercury, settings: Settings(), seconds: 5, fileExists: { _ in true }))
        XCTAssertThrowsError(try Launcher.toneSpec(for: .data2g, settings: Settings(), seconds: 5, fileExists: { _ in true }))
    }

    func testDirewolfGetsTheStatsInterval() throws {
        var s = Settings(); s.direwolfStatsSeconds = 5
        let a = try Launcher.spec(for: .direwolf, settings: s, fileExists: { _ in true }).arguments
        XCTAssertEqual(a[a.firstIndex(of: "-a")! + 1], "5")
    }
}

final class SettingsTests: XCTestCase {
    func testOldSettingsFileStillLoadsWithDefaults() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("s.json")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"callsign":"K1ABC","vardefmMode":"narrow"}"#.write(to: f, atomically: true, encoding: .utf8)
        let s = SettingsStore(file: f).load()
        XCTAssertEqual(s.callsign, "K1ABC")
        XCTAssertEqual(s.vardefmMode, .narrow)
        XCTAssertEqual(s.direwolfBaud, 1200)
    }

    func testIPhoneTestedPresetSetsTimingAndModeButLeavesPTTAlone() {
        var s = Settings()
        s.direwolfPTT = .cm108; s.vardefmPTT = "cm108"; s.mercuryPTT = .rigctld; s.data2gPTT = .none
        s.applyIPhoneTestedPreset()
        XCTAssertEqual(s.vardefmMode, .narrow)
        XCTAssertEqual(s.vardefmTxDelay, 0.4)
        XCTAssertEqual(s.vardefmTxTail, 0.1)
        XCTAssertEqual(s.vardefmTxGain, 0.75)
        XCTAssertEqual(s.direwolfPTT, .cm108)
        XCTAssertEqual(s.vardefmPTT, "cm108")
        XCTAssertEqual(s.mercuryPTT, .rigctld)
        XCTAssertEqual(s.data2gPTT, .none)
        let c = ConfigRenderer.direwolf(s)
        XCTAssertTrue(c.contains("TXDELAY 40") && c.contains("TXTAIL 30") && c.contains("PTT CM108"))
        XCTAssertEqual(Settings().direwolfTxDelay, 25)
    }

    func testModemsAreSeparatedFromServices() {
        XCTAssertEqual(Service.services, [.pat])
        XCTAssertEqual(Service.rigControl, [.rigctld])
        XCTAssertEqual(Set(Service.modems), [.direwolf, .vardefm, .mercury, .data2g])
    }

    func testVardefmArgsCarryItsOwnSettingsAndSharedAudio() throws {
        var s = Settings()
        s.audioInput = "In"; s.audioOutput = "Out"; s.vardefmTxGain = 0.8; s.vardefmPort = 8320
        let a = try Launcher.spec(for: .vardefm, settings: s, fileExists: { _ in true }).arguments
        XCTAssertEqual(a[a.firstIndex(of: "--audio-in")! + 1], "In")
        XCTAssertEqual(a[a.firstIndex(of: "--audio-out")! + 1], "Out")
        XCTAssertEqual(a[a.firstIndex(of: "--tx-gain")! + 1], "0.8")
        XCTAssertEqual(a[a.firstIndex(of: "--port")! + 1], "8320")
    }

    func testMercuryArgsUseCoreAudioAndItsOwnSettings() throws {
        var s = Settings()
        s.audioInput = "In"; s.audioOutput = "Out"; s.mercuryPort = 8310; s.mercuryPTT = .serial; s.mercuryPTTDevice = "/dev/cu.x"
        let a = try Launcher.spec(for: .mercury, settings: s, mercuryIni: "/m.ini", fileExists: { _ in true }).arguments
        XCTAssertEqual(a[a.firstIndex(of: "-x")! + 1], "coreaudio")
        XCTAssertEqual(a[a.firstIndex(of: "-C")! + 1], "/m.ini")
        XCTAssertEqual(a[a.firstIndex(of: "-p")! + 1], "8310")
        XCTAssertEqual(a[a.firstIndex(of: "-P")! + 1], "serial")
        XCTAssertEqual(a[a.firstIndex(of: "-A")! + 1], "/dev/cu.x")
    }

    func testData2gArgsAndNoRigWhenPTTNone() throws {
        var s = Settings(); s.data2gPTT = .none; s.data2gOutputVolume = -8
        let a = try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments
        XCTAssertTrue(a.contains("--no-rig"))
        XCTAssertEqual(a[a.firstIndex(of: "--output-volume")! + 1], "-8")
        XCTAssertEqual(a[a.firstIndex(of: "--kiss-port")! + 1], "8390")
        s.data2gPTT = .cm108
        let b = try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments
        XCTAssertFalse(b.contains("--no-rig"))
        XCTAssertTrue(b.contains("cm108"))
    }

    func testMercuryIniClampsGain() {
        var s = Settings(); s.mercuryTxGainDb = 40
        XCTAssertTrue(ConfigRenderer.mercuryIni(s).contains("tx_gain_db = 20.0"))
        s.mercuryTxGainDb = -4
        XCTAssertTrue(ConfigRenderer.mercuryIni(s).contains("tx_gain_db = -4.0"))
    }

    func testPatHFAddressFollowsTheRunningModem() throws {
        var s = Settings(); s.mercuryPort = 8300; s.data2gPort = 8380
        func addr(_ m: Service) throws -> String? {
            let j = try JSONSerialization.jsonObject(with: ConfigRenderer.pat(s, existing: nil, modem: m)) as? [String: Any]
            return (j?["varahf"] as? [String: Any])?["addr"] as? String
        }
        XCTAssertEqual(try addr(.mercury), "localhost:8300")
        XCTAssertEqual(try addr(.data2g), "localhost:8380")
    }

    func testPatListensOnlyOnTheRunningModemAndKeepsOtherEntries() throws {
        let s = Settings()
        let existing = #"{"listen":["telnet","ax25","varahf"]}"#.data(using: .utf8)
        func listen(_ m: Service?) throws -> [String] {
            let j = try JSONSerialization.jsonObject(with: ConfigRenderer.pat(s, existing: existing, modem: m)) as? [String: Any]
            return j?["listen"] as? [String] ?? []
        }
        XCTAssertEqual(try listen(.vardefm), ["telnet", "varafm"])
        XCTAssertEqual(try listen(.mercury), ["telnet", "varahf"])
        XCTAssertEqual(try listen(.direwolf), ["telnet", "ax25"])
        XCTAssertEqual(try listen(nil), ["telnet"])
    }

    func testV20ListIsValidatedAndRendered() {
        var s = Settings()
        s.direwolfV20Calls = "w4kib-15, N0CALL  bad!call W1AW-99"
        XCTAssertEqual(s.v20Addresses, ["W4KIB-15", "N0CALL"])
        XCTAssertTrue(ConfigRenderer.direwolf(s).contains("V20 W4KIB-15 N0CALL"))
        XCTAssertFalse(ConfigRenderer.direwolf(Settings()).contains("V20"))
    }

    func testRigctldArgsBindLocalhostAndNeedAPort() throws {
        var s = Settings(); s.rigDevice = "/dev/cu.usbserial-1"; s.rigModel = 3073; s.rigConf = "civaddr=0xB6"
        let a = try Launcher.spec(for: .rigctld, settings: s, fileExists: { _ in true }).arguments
        XCTAssertEqual(a[a.firstIndex(of: "-m")! + 1], "3073")
        XCTAssertEqual(a[a.firstIndex(of: "-T")! + 1], "127.0.0.1")
        XCTAssertTrue(a.contains("--set-conf=serial_handshake=None,civaddr=0xB6"), "flow control defaults to None, extra conf is appended")
        s.rigDevice = ""
        XCTAssertThrowsError(try Launcher.spec(for: .rigctld, settings: s, fileExists: { _ in true }))
    }

    func testDiagnosticSwitchesAddVerboseFlags() throws {
        var s = Settings(); s.rigDevice = "/dev/cu.x"; s.data2gPTT = .rigctld
        let quietR = try Launcher.spec(for: .rigctld, settings: s, fileExists: { _ in true }).arguments
        let quietD = try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments
        XCTAssertFalse(quietR.contains("-vvvv")); XCTAssertFalse(quietD.contains("--rig-debug"))
        s.rigVerbose = true; s.data2gRigDebug = true
        let r = try Launcher.spec(for: .rigctld, settings: s, fileExists: { _ in true }).arguments
        let d = try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments
        XCTAssertTrue(r.contains("-vvvv")); XCTAssertTrue(d.contains("--rig-debug"))
        s.data2gPTT = .none
        XCTAssertFalse(try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments.contains("--rig-debug"), "no rig, nothing to trace")
    }

    func testRigFlowControlIsPassedToHamlib() throws {
        var s = Settings(); s.rigDevice = "/dev/cu.x"; s.rigHandshake = .hardware
        let a = try Launcher.spec(for: .rigctld, settings: s, fileExists: { _ in true }).arguments
        XCTAssertTrue(a.contains("--set-conf=serial_handshake=Hardware"))
    }

    func testSpeedRangeAndCommonBauds() {
        XCTAssertEqual(RigControl.parseSpeedRange("Model name:\tTS-590S\nSerial speed: 4800..115200 baud, 8N1, ctrl=CTS/RTS\n"), 4800...115200)
        XCTAssertEqual(RigControl.parseSpeedRange("Serial speed: 115200..115200 baud, 8N1, ctrl=CTS/RTS"), 115200...115200)
        XCTAssertNil(RigControl.parseSpeedRange("Model name: Dummy\nSerial speed: none"))
        XCTAssertTrue(RigControl.commonBauds.contains(115200) && RigControl.commonBauds.contains(9600))
        XCTAssertEqual(RigControl.commonBauds, RigControl.commonBauds.sorted())
    }

    func testRigProbeSummary() {
        XCTAssertEqual(RigProbe.summary(frequency: "14078000\n", mode: "USB\n2200\n"), "14.078000 MHz USB")
        XCTAssertEqual(RigProbe.summary(frequency: "7074000", mode: ""), "7.074000 MHz")
        XCTAssertNil(RigProbe.summary(frequency: "", mode: "USB"))
    }

    func testHFModemsUseRigctldAsNetRigctl() throws {
        var s = Settings(); s.mercuryPTT = .rigctld; s.data2gPTT = .rigctld; s.rigPort = 4600
        let m = try Launcher.spec(for: .mercury, settings: s, fileExists: { _ in true }).arguments
        XCTAssertEqual(m[m.firstIndex(of: "-P")! + 1], "hamlib", "Mercury has no 'rigctld' PTT method")
        XCTAssertEqual(m[m.firstIndex(of: "-R")! + 1], "2")
        XCTAssertEqual(m[m.firstIndex(of: "-A")! + 1], "localhost:4600")
        let d = try Launcher.spec(for: .data2g, settings: s, fileExists: { _ in true }).arguments
        XCTAssertEqual(d[d.firstIndex(of: "--rig-model")! + 1], "2")
        XCTAssertEqual(d[d.firstIndex(of: "--rig-device")! + 1], "localhost:4600")
        XCTAssertTrue(s.usesRigctld(.mercury) && s.usesRigctld(.data2g) && !s.usesRigctld(.direwolf))
    }

    func testPatGetsTheRigOnlyWhenTheModemUsesRigctld() throws {
        var s = Settings(); s.mercuryPTT = .rigctld
        func hf(_ m: Service, _ existing: Data?) throws -> [String: Any] {
            let j = try JSONSerialization.jsonObject(with: ConfigRenderer.pat(s, existing: existing, modem: m)) as? [String: Any]
            return j ?? [:]
        }
        let on = try hf(.mercury, nil)
        XCTAssertEqual((on["varahf"] as? [String: Any])?["rig"] as? String, "macmodemcontrol")
        XCTAssertNotNil((on["hamlib_rigs"] as? [String: Any])?["macmodemcontrol"])
        let existing = try JSONSerialization.data(withJSONObject: on)
        let off = try hf(.direwolf, existing)
        XCTAssertNil((off["varahf"] as? [String: Any])?["rig"])
        s.mercuryPTT = .cm108
        let own = #"{"hamlib_rigs":{"mine":{"address":"x:1","network":"tcp"}},"varahf":{"rig":"mine"}}"#.data(using: .utf8)
        let kept = try hf(.mercury, own)
        XCTAssertEqual((kept["varahf"] as? [String: Any])?["rig"] as? String, "mine")
    }

    func testRigModelListAndSerialPortParsing() {
        let out = " Rig #  Mfg                    Model                   Version         Status      Macro\n     2  Hamlib                 NET rigctl              20250211.0      Stable      RIG_MODEL_NETRIGCTL\n  3073  Icom                   IC-7300                 20250517.14     Stable      RIG_MODEL_IC7300\n"
        XCTAssertEqual(RigControl.parseModels(out), [RigModel(id: 2, name: "Hamlib NET rigctl"), RigModel(id: 3073, name: "Icom IC-7300")])
        let ports = RigControl.serialPorts(in: "/dev", list: { _ in ["cu.usbserial-1", "cu.Bluetooth-Incoming-Port", "cu.debug-console", "tty.usbserial-1"] })
        XCTAssertEqual(ports, ["/dev/cu.usbserial-1"])
    }

    func testDirewolfConfigUsesSharedAudioBaudAndPTT() {
        var s = Settings()
        s.audioInput = "In"; s.audioOutput = "Out"; s.direwolfBaud = 9600; s.direwolfPTT = .none
        let c = ConfigRenderer.direwolf(s)
        XCTAssertTrue(c.contains(#"ADEVICE "In" "Out""#))
        XCTAssertTrue(c.contains("MODEM 9600"))
        XCTAssertFalse(c.contains("PTT CM108"))
    }
}

final class UpdateCheckTests: XCTestCase {
    private func src(_ s: Service) -> UpdateSource { UpdateSource.all.first { $0.service == s }! }

    func testVersionOrdering() {
        XCTAssertLessThan(Version("v1.0.1")!, Version("1.1.0")!)
        XCTAssertLessThan(Version("1.0.0-beta1")!, Version("1.0.0")!)
        XCTAssertLessThan(Version("1.0.0-beta1")!, Version("1.0.0-beta2")!)
        XCTAssertLessThan(Version("4.7")!, Version("4.7.1")!)
        XCTAssertFalse(Version("4.7")! < Version("4.7.0")!)
        XCTAssertFalse(Version("4.7.0")! < Version("4.7")!)
        XCTAssertNil(Version("latest"))
    }

    func testFindsVersionInToolOutput() {
        XCTAssertEqual(Version.find(in: "Pat v1.0.1 (unknown origin) darwin/arm64 - go1.27.4", after: "Pat")?.description, "1.0.1")
        XCTAssertEqual(Version.find(in: "rigctld Hamlib 4.7.2 2026-06-21T13:07:37Z", after: "Hamlib")?.description, "4.7.2")
        XCTAssertEqual(Version.find(in: "Dire Wolf Release 1.8.1, November 2025", after: "Release")?.description, "1.8.1")
        XCTAssertEqual(Version.find(in: "Rhizomatica Mercury Version 1.9.27 (git 2433fa0d)", after: "Version")?.description, "1.9.27")
        XCTAssertNil(Version.find(in: "no number here", after: "here"))
    }

    func testReportsOnlyNewerReleases() {
        let installed: [Service: String] = [.pat: "1.0.1", .rigctld: "4.7.2", .vardefm: "0.3.3"]
        let tags: [String: [String]] = ["la5nta/pat": ["v1.1.0", "v1.0.1"], "Hamlib/Hamlib": ["4.7.2", "4.7.1"], "notepid/vardeFM": ["v0.3.3"]]
        let found = UpdateCheck.newer(installed: { installed[$0.service].flatMap(Version.init) }, releases: { tags[$0.repo] })
        XCTAssertEqual(found.map(\.source.service), [.pat])
        XCTAssertEqual(found.first?.latest.description, "1.1.0")
        XCTAssertTrue(found.first?.message.contains("installed 1.0.1") == true)
    }

    func testSkipsToolsNotInstalledOrOffline() {
        XCTAssertTrue(UpdateCheck.newer(installed: { _ in nil }, releases: { _ in ["v9.9.9"] }).isEmpty)
        XCTAssertTrue(UpdateCheck.newer(installed: { _ in Version("1.0.0") }, releases: { _ in nil }).isEmpty)
    }

    func testPrereleasesAreIgnoredUnlessInstalledOne() {
        let tags = ["v1.1.0-rc1"]
        XCTAssertTrue(UpdateCheck.newer([src(.pat)], installed: { _ in Version("1.0.1") }, releases: { _ in tags }).isEmpty)
        XCTAssertEqual(UpdateCheck.newer([src(.pat)], installed: { _ in Version("1.1.0-rc0") }, releases: { _ in tags }).count, 1)
    }

    func testOnlyPlainVersionTagsAreSafe() {
        for t in ["v1.2.3", "1.0.0-beta1", "4.7", "v1.0.0-rc.1", "V2.0"] { XCTAssertTrue(UpdateCheck.isSafeTag(t), t) }
        for t in ["v1.0.0-beta2$(id)", "v1.0.0-a;b", "v1.0.0\n", "v1.0.0-`x`", "1.0.0-", "latest", "v1.0.0-a/b", "v1.0.0-'x'"] {
            XCTAssertFalse(UpdateCheck.isSafeTag(t), t)
        }
    }

    /// Git tags may hold shell metacharacters; the installer pastes the tag into bash, so such tags are never offered.
    func testTagsWithShellCharactersAreNeverOffered() {
        let d = src(.data2g)
        XCTAssertTrue(UpdateCheck.newer([d], installed: { _ in Version("1.0.0-beta1") }, releases: { _ in ["v1.0.0-beta2$(id)"] }).isEmpty)
        XCTAssertEqual(UpdateCheck.newer([d], installed: { _ in Version("1.0.0-beta1") }, releases: { _ in ["v1.0.0-beta3`id`", "v1.0.0-beta2"] }).first?.tag, "v1.0.0-beta2")
    }

    func testData2gStaysOnItsMajorVersion() {
        // 0.x and 1.x cannot talk on the air, so 0.6.1 is not an update to 1.0.0-beta1, but 1.0.0 is.
        let d = src(.data2g)
        XCTAssertTrue(UpdateCheck.newer([d], installed: { _ in Version("1.0.0-beta1") }, releases: { _ in ["v0.6.1"] }).isEmpty)
        XCTAssertEqual(UpdateCheck.newer([d], installed: { _ in Version("1.0.0-beta1") }, releases: { _ in ["v0.6.1", "v1.0.0"] }).first?.latest.description, "1.0.0")
    }

    @MainActor func testStationChecksOnceAtLaunchAndHonoursTheSetting() async throws {
        let info = UpdateInfo(source: UpdateSource.all[0], installed: Version("1.0.1")!, latest: Version("1.1.0")!, tag: "v1.1.0")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SettingsStore(file: dir.appendingPathComponent("s.json"))
        var off = Settings(); off.checkForUpdates = false
        try store.save(off)
        let quiet = Station(store: store, updateLookup: { _ in [info] })
        quiet.checkForUpdates()
        XCTAssertFalse(quiet.updateChecking)
        XCTAssertTrue(quiet.updates.isEmpty)

        XCTAssertFalse(Settings().checkForUpdates, "the app is offline until the user switches checking on")
        let onStore = SettingsStore(file: dir.appendingPathComponent("on.json"))
        var on = Settings(); on.checkForUpdates = true
        try onStore.save(on)
        let station = Station(store: onStore, updateLookup: { _ in [info] })
        station.checkForUpdates()
        for _ in 0..<100 where station.updateCheckedAt == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(station.updates, [info])
        XCTAssertEqual(station.update(for: .pat), info)
        XCTAssertNil(station.update(for: .direwolf))
    }
}

final class UpdateInstallTests: XCTestCase {
    private func info(_ s: Service, _ have: String, _ tag: String) -> UpdateInfo {
        UpdateInfo(source: UpdateSource.all.first { $0.service == s }!, installed: Version(have)!, latest: Version(tag)!, tag: tag)
    }

    func testUpdateScriptsFetchTheNewTagNotThePin() {
        XCTAssertTrue(Installer.script(for: .pat, update: info(.pat, "1.0.1", "v1.1.0")).contains("pat@v1.1.0"))
        let v = Installer.script(for: .vardefm, update: info(.vardefm, "0.3.3", "v0.3.4"))
        XCTAssertTrue(v.contains("download/v0.3.4"))
        XCTAssertTrue(v.contains("vardefm_0.3.4_darwin_"))
        let m = Installer.script(for: .mercury, update: info(.mercury, "1.9.27", "v1.9.28"))
        XCTAssertTrue(m.contains("refs/tags/v1.9.28"))
        XCTAssertFalse(m.contains(Installer.mercuryCommit))
        let d = Installer.script(for: .data2g, update: info(.data2g, "1.0.0-beta1", "v1.0.0"))
        XCTAssertTrue(d.contains("data2g-1.0.0-macos-"))
        XCTAssertFalse(d.contains(Installer.data2gSHA.arm64))
        XCTAssertTrue(Installer.script(for: .rigctld, update: info(.rigctld, "4.7.2", "4.8.0")).contains("brew upgrade hamlib"))
        XCTAssertTrue(Installer.script(for: .direwolf, update: info(.direwolf, "1.8.1", "1.9.0")).contains("brew upgrade direwolf"))
    }

    func testInstallerRefusesAnUnsafeTag() {
        let evil = UpdateInfo(source: UpdateSource.all.first { $0.service == .data2g }!, installed: Version("1.0.0-beta1")!,
                              latest: Version("1.0.0-beta2")!, tag: "v1.0.0-beta2$(touch /tmp/pwned)")
        for s in Service.allCases {
            let script = Installer.script(for: s, update: evil)
            XCTAssertFalse(script.contains("pwned"), "\(s)")
            XCTAssertTrue(script.contains("exit 1"), "\(s)")
        }
    }

    func testVardefmInstallUsesThePinnedChecksumAndUpdateUsesUpstreams() {
        let pinned = Installer.script(for: .vardefm)
        XCTAssertTrue(pinned.contains(Installer.vardefmSHA.arm64))
        XCTAssertTrue(pinned.contains(Installer.vardefmSHA.amd64))
        XCTAssertFalse(pinned.contains("checksums.txt"))
        let update = Installer.script(for: .vardefm, update: info(.vardefm, "0.3.3", "v0.3.4"))
        XCTAssertTrue(update.contains("checksums.txt"))
        XCTAssertFalse(update.contains(Installer.vardefmSHA.arm64))
        XCTAssertTrue(update.contains("Not pinned"))
    }

    func testPlainInstallStillUsesThePins() {
        XCTAssertFalse(Installer.script(for: .vardefm).contains("Not pinned"))
        XCTAssertTrue(Installer.script(for: .pat).contains("pat@\(Installer.patVersion)"))
        XCTAssertTrue(Installer.script(for: .mercury).contains(Installer.mercuryCommit))
        XCTAssertFalse(Installer.script(for: .rigctld).contains("upgrade"))
    }
}
