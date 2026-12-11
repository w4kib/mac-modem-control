import Foundation
import Combine

public enum RunState: Equatable, Sendable {
    case stopped
    case running
    case failed(String)
}

public enum TestState: Equatable, Sendable {
    case idle
    case running(String)
}

/// Owns settings and the three managed services. Only one modem may run at a
/// time (they share the sound card); starting a second is refused with a notice.
@MainActor
public final class Station: ObservableObject {
    @Published public var settings: Settings
    @Published public private(set) var states: [Service: RunState] = [:]
    @Published public private(set) var logs: [Service: [String]] = [:]
    @Published public var lastError: String?
    /// A warning the user must act on (not a failure), e.g. another modem is running.
    @Published public var notice: String?
    /// Pat is running with a config for a different modem than the one running now.
    @Published public private(set) var patRestartNeeded = false
    /// A station Direwolf found to speak only AX.25 v2.0, offered for the V20 list.
    @Published public private(set) var v20Suggestion: String?
    /// The V20 list changed while Direwolf runs; it reads its config only at start.
    @Published public private(set) var direwolfRestartNeeded = false
    /// Direwolf's last receive level (0-200), from its log; nil until it prints one.
    @Published public private(set) var direwolfLevel: LevelReading?
    /// Transmitting tests key the radio, so they stay off until switched on, and are off again at every launch.
    @Published public var transmitTestsEnabled = false
    @Published public private(set) var test: TestState = .idle
    @Published public private(set) var testLog: [String] = []
    @Published public private(set) var alc = ALCReading()
    @Published public private(set) var alcWatching = false
    /// How the ALC is being read ("Hamlib" or "radio meter (RM;)"), and why there is no reading when there isn't.
    @Published public private(set) var alcSource = ""
    @Published public private(set) var alcNote: String?
    /// Result of the last "read frequency and mode" check, or a hint if the radio did not answer.
    /// The selected sound cards that are not connected right now, e.g. "USB Audio Device (input)".
    @Published public private(set) var missingAudio: [String] = []
    /// The radio's configured serial port, when it is not connected right now (nil when unset or present).
    @Published public private(set) var missingRigPort: String?
    /// Modems waiting for rigctld to start accepting connections before they launch.
    @Published public private(set) var waitingForRig: Set<Service> = []
    @Published public private(set) var rigStatus = ""
    @Published public private(set) var rigReading = false
    @Published public private(set) var installing: Service?
    /// Newer upstream releases than the installed tools, from the last update check.
    @Published public private(set) var updates: [UpdateInfo] = []
    @Published public private(set) var updateChecking = false
    /// When the last check finished; nil until one has.
    @Published public private(set) var updateCheckedAt: Date?
    @Published public private(set) var installTick = 0

    private var processes: [Service: ManagedProcess] = [:]
    private var restartPatWhenStopped = false
    private var restartDirewolfWhenStopped = false
    private var toneProcess: ManagedProcess?
    private var tnc: TNCSession?
    private var testStopItem: DispatchWorkItem?
    private var alcTask: Task<Void, Never>?
    private let store: SettingsStore
    private let maxLines = 2000
    private let writeConfigs: (Settings, Service?) throws -> Void
    private let makeSpec: (Service, Settings) throws -> LaunchSpec

    /// Reads and sets the macOS input or output volume of a card (0 to 1); swapped out in tests.
    public struct CardLevels {
        public var get: (_ device: String, _ input: Bool) -> Double?
        public var set: (_ value: Double, _ device: String, _ input: Bool) -> Bool
        public init(get: @escaping (String, Bool) -> Double?, set: @escaping (Double, String, Bool) -> Bool) { self.get = get; self.set = set }
        public static let live = CardLevels(get: { CardVolume.get(device: $0, input: $1) }, set: { CardVolume.set($0, device: $1, input: $2) })
    }
    private let cardLevels: CardLevels
    /// The names of the sound cards present right now, as (inputs, outputs); swapped out in tests.
    private let presentCards: () -> (inputs: [String], outputs: [String])
    /// The serial ports present right now; swapped out in tests.
    private let presentPorts: () -> [String]
    /// Whether rigctld accepts connections on a port yet; swapped out in tests.
    private let rigListening: (Int) -> Bool
    /// Where rigctl is, and how one ALC sample is taken; swapped out in tests.
    /// Whether rigctld can really read the radio; swapped out in tests.
    private let rigResponds: (Int) -> Bool
    private let rigctlPath: () -> String?
    private let alcSampler: (_ rigctl: String, _ port: Int, _ tryHamlib: Bool) -> ALCSample
    /// Looks up newer releases (blocking, so it runs off the main thread); swapped out in tests.
    private let updateLookup: @Sendable ([Service: String]) -> [UpdateInfo]

    public init(store: SettingsStore = SettingsStore(),
                writeConfigs: @escaping (Settings, Service?) throws -> Void = { try ConfigRenderer.writeAll($0, modem: $1) },
                makeSpec: @escaping (Service, Settings) throws -> LaunchSpec = { try Launcher.spec(for: $0, settings: $1) },
                cardLevels: CardLevels = .live,
                presentCards: @escaping () -> (inputs: [String], outputs: [String]) = { (AudioDevices.inputs(), AudioDevices.outputs()) },
                presentPorts: @escaping () -> [String] = { RigControl.serialPorts() },
                rigListening: @escaping (Int) -> Bool = { TNCSession.isListening(port: $0) },
                rigResponds: @escaping (Int) -> Bool = { port in
                    guard let r = Launcher.find("rigctl", override: "") else { return true }   // cannot check: assume it does
                    return RigProbe.radioAnswers(rigctl: r, port: port)
                },
                rigctlPath: @escaping () -> String? = { Launcher.find("rigctl", override: "") },
                alcSampler: @escaping (String, Int, Bool) -> ALCSample = { ALCReader.sample(rigctl: $0, port: $1, tryHamlib: $2) },
                updateLookup: @escaping @Sendable ([Service: String]) -> [UpdateInfo] = { UpdateCheck.live(overrides: $0) }) {
        self.updateLookup = updateLookup
        self.rigListening = rigListening
        self.rigResponds = rigResponds
        self.rigctlPath = rigctlPath
        self.alcSampler = alcSampler
        self.presentPorts = presentPorts
        self.cardLevels = cardLevels
        self.presentCards = presentCards
        self.store = store
        self.settings = store.load()
        self.writeConfigs = writeConfigs
        self.makeSpec = makeSpec
        for s in Service.allCases { states[s] = .stopped; logs[s] = [] }
    }

    public func state(_ s: Service) -> RunState { states[s] ?? .stopped }
    public func isRunning(_ s: Service) -> Bool { state(s) == .running }

    /// The Winlink password as Pat holds it (shown masked in the app; kept in Pat's config, not in our settings).
    @Published public var winlinkPassword = ""

    public func loadPatPassword(patConfig: URL = Paths.patConfig) {
        ConfigRenderer.restrictPatFiles(patConfig: patConfig)
        winlinkPassword = ConfigRenderer.patPassword(patConfig: patConfig)
    }

    /// Whether the call sign is still the N0CALL placeholder (or blank), which Winlink and the radio cannot use.
    public var callsignIsPlaceholder: Bool {
        let c = settings.callsign.trimmingCharacters(in: .whitespaces).uppercased()
        return c.isEmpty || c == "N0CALL"
    }

    public func savePatPassword(patConfig: URL = Paths.patConfig) {
        do { try ConfigRenderer.setPatPassword(winlinkPassword, patConfig: patConfig); lastError = nil }
        catch { lastError = "Could not save the Winlink password: \(error.localizedDescription)" }
    }

    public func saveSettings() {
        do { try store.save(settings); lastError = nil } catch { lastError = "Could not save settings: \(error.localizedDescription)" }
    }

    public func start(_ service: Service) {
        guard !isRunning(service), !waitingForRig.contains(service) else { return }
        if callsignIsPlaceholder, service == .pat || service.isModem {
            notice = "Your call sign is still N0CALL. Set it under Pat > Station."
        }
        if service == .rigctld, !settings.rigControlEnabled {
            notice = "Rig control is turned off. Turn it on in the Rig Control panel to use a radio's CAT."
            return
        }
        if settings.wantsRigctld(service), !settings.rigControlEnabled {
            notice = "\(service.title) is set to key the radio through rigctld, but rig control is turned off. Turn it on, or choose another PTT."
            return
        }
        if service.isModem, toneProcess != nil {
            notice = "A tone test is using the sound card. Stop it before starting \(service.title)."
            return
        }
        if let other = runningModem(besides: service) {
            notice = "\(other.title) is running and holds the sound card. Stop it before starting \(service.title)."
            return
        }
        // A modem keyed through rigctld needs it running: start it first.
        if settings.usesRigctld(service), !isRunning(.rigctld) {
            start(.rigctld)
            if case .failed(let m) = state(.rigctld) {
                notice = "\(service.title) keys the radio through rigctld, which did not start: \(m)"
                return
            }
        }
        // rigctld opens the radio before it listens, which takes a second or two: starting the modem at once
        // makes Mercury's Hamlib fail with "rig_open ... IO error". And a rigctld that is already up can have lost
        // the radio while still listening. So always check that it answers before launching the modem.
        if settings.usesRigctld(service) {
            waitForRigctld(then: service)
            return
        }
        launch(service)
    }

    /// Wait for rigctld to listen and to read the radio, restarting it once if it listens but the radio does not
    /// answer, then launch the modem. Gives up with a notice after about 20 seconds.
    private func waitForRigctld(then service: Service) {
        waitingForRig.insert(service)
        let port = settings.rigPort
        append(service, "== checking that rigctld can talk to the radio (port \(port))")
        let responds = rigResponds
        Task { [weak self] in
            var restarted = false
            for _ in 0..<80 {   // quarter-seconds
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, self.waitingForRig.contains(service) else { return }   // cancelled with Stop
                guard self.isRunning(.rigctld) else {
                    self.giveUpWaiting(service, "rigctld stopped before it was ready, so \(service.title) was not started. See the Rig Control log.")
                    return
                }
                guard self.rigListening(port) else { continue }
                let answered = await Task.detached { responds(port) }.value
                guard self.waitingForRig.contains(service) else { return }
                if answered {
                    self.waitingForRig.remove(service)
                    self.append(service, "== rigctld is ready")
                    self.launch(service)
                    return
                }
                if restarted {
                    self.giveUpWaiting(service, "rigctld is running but the radio does not answer, so \(service.title) was not started. Check the radio is on, and the model, baud rate and flow control in Rig Control.")
                    return
                }
                // Listening but silent: the state a rigctld gets into after serial timeouts. Start it afresh, once.
                restarted = true
                self.append(service, "== rigctld is listening but the radio does not answer: restarting rigctld once")
                self.stop(.rigctld)
                for _ in 0..<20 where self.isRunning(.rigctld) { try? await Task.sleep(nanoseconds: 250_000_000) }
                guard self.waitingForRig.contains(service) else { return }
                self.start(.rigctld)
                if case .failed(let m) = self.state(.rigctld) {
                    self.giveUpWaiting(service, "rigctld did not restart: \(m)")
                    return
                }
            }
            guard let self, self.waitingForRig.contains(service) else { return }
            self.giveUpWaiting(service, "rigctld did not become ready within 20 seconds, so \(service.title) was not started. See the Rig Control log.")
        }
    }

    private func giveUpWaiting(_ service: Service, _ message: String) {
        waitingForRig.remove(service)
        notice = message
        append(service, "== \(message)")
    }

    /// Everything after the checks: save, apply volumes, write configs and spawn the process.
    private func launch(_ service: Service) {
        saveSettings()
        applySavedVolumes(for: service)
        do {
            // Pat's config follows the modem: the one starting now, or else the one already running.
            try writeConfigs(settings, service.isModem ? service : activeModem)
            let spec = try makeSpec(service, settings)
            let p = ManagedProcess()
            append(service, "$ \(spec.executable) \(spec.arguments.joined(separator: " "))")
            try p.start(spec, onLine: { [weak self] line in
                MainActor.assumeIsolated { self?.append(service, line) }
            }, onExit: { [weak self] code in
                MainActor.assumeIsolated { self?.exited(service, process: p, code: code) }
            })
            processes[service] = p
            states[service] = .running
            if service == .direwolf { direwolfRestartNeeded = false }
            if service == .pat { patRestartNeeded = false }
            else if isRunning(.pat) { patRestartNeeded = true }
        } catch {
            states[service] = .failed(error.localizedDescription)
            append(service, "error: \(error.localizedDescription)")
        }
    }

    /// Remember the card's current input (receive) and output (transmit) volumes for `modem`.
    public func saveVolumes(for modem: Service) {
        guard modem.isModem else { return }
        let device = settings.audioInput
        let inV = cardLevels.get(device, true)
        let outV = cardLevels.get(settings.audioOutput, false)
        guard inV != nil || outV != nil else {
            notice = "The volumes of \(device) could not be read, so nothing was saved."
            return
        }
        settings.inputVolumes[modem.rawValue] = inV
        settings.outputVolumes[modem.rawValue] = outV
        saveSettings()
    }

    public func clearVolumes(for modem: Service) {
        settings.inputVolumes[modem.rawValue] = nil
        settings.outputVolumes[modem.rawValue] = nil
        saveSettings()
    }

    private func applySavedVolumes(for service: Service) {
        guard service.isModem else { return }
        let key = service.rawValue
        for (value, device, input) in [(settings.inputVolumes[key], settings.audioInput, true), (settings.outputVolumes[key], settings.audioOutput, false)] {
            guard let v = value else { continue }
            let what = input ? "input" : "output"
            let ok = cardLevels.set(v, device, input)
            append(service, ok ? "== \(what) volume set to \(Int((v * 100).rounded()))% for \(service.title)"
                               : "== could not set the \(what) volume of \(device) (the card does not allow it)")
        }
    }

    /// Add a station to Direwolf's V20 list (valid call signs only, no duplicates). Direwolf reads it at its next start.
    public func addV20Station(_ call: String) {
        let c = call.trimmingCharacters(in: .whitespaces).uppercased()
        var probe = Settings(); probe.direwolfV20Calls = c
        guard probe.v20Addresses == [c] else { return }
        if !settings.v20Addresses.contains(c) {
            settings.direwolfV20Calls = (settings.v20Addresses + [c]).joined(separator: " ")
            saveSettings()
            if isRunning(.direwolf) { direwolfRestartNeeded = true }
        }
        if v20Suggestion == c { v20Suggestion = nil }
    }

    /// Stop Direwolf and start it again so it reads its new config.
    public func restartDirewolf() {
        guard isRunning(.direwolf) else { start(.direwolf); return }
        restartDirewolfWhenStopped = true
        stop(.direwolf)
    }

    /// The modem that is running, if any.
    public var activeModem: Service? { Service.modems.first { isRunning($0) } }

    /// Stop Pat and start it again so it reads the config for the current modem.
    public func restartPat() {
        guard isRunning(.pat) else { start(.pat); return }
        restartPatWhenStopped = true
        stop(.pat)
    }

    /// The modem currently running, other than `service`, if `service` is a modem too.
    public func runningModem(besides service: Service) -> Service? {
        guard service.isModem else { return nil }
        return Service.modems.first { $0 != service && isRunning($0) }
    }

    public func isInstalled(_ s: Service) -> Bool {
        _ = installTick
        let override = [Service.direwolf: settings.direwolfPath, .vardefm: settings.vardefmPath, .mercury: settings.mercuryPath,
                        .data2g: settings.data2gPath, .pat: settings.patPath, .rigctld: settings.rigctldPath][s] ?? ""
        return Launcher.find(s.binaryName, override: override) != nil
    }

    /// Compare the installed tools with their newest upstream releases. The app calls it once at launch (when
    /// `checkForUpdates` is on); the Pat settings page has a button for it. Offline or rate limited, it finds nothing.
    public func checkForUpdates(force: Bool = false) {
        guard !updateChecking, force || (settings.checkForUpdates && updateCheckedAt == nil) else { return }
        updateChecking = true
        let overrides: [Service: String] = [.direwolf: settings.direwolfPath, .vardefm: settings.vardefmPath, .mercury: settings.mercuryPath,
                                            .data2g: settings.data2gPath, .pat: settings.patPath, .rigctld: settings.rigctldPath]
        let lookup = updateLookup
        Task.detached {
            let found = lookup(overrides)
            await MainActor.run {
                self.updates = found
                self.updateCheckedAt = Date()
                self.updateChecking = false
            }
        }
    }

    public func update(for service: Service) -> UpdateInfo? { updates.first { $0.source.service == service } }

    /// Install a modem's binary. One install at a time; output goes to that service's log.
    /// With `update`, installs that newer release over the current one (the modem must be stopped first).
    public func install(_ service: Service, update: UpdateInfo? = nil) {
        guard installing == nil else { return }
        if update != nil, isRunning(service) {
            notice = "Stop \(service.title) before updating it."
            return
        }
        installing = service
        let p = ManagedProcess()
        append(service, update.map { "== Updating \(service.title) to \($0.latest)" } ?? "== Installing \(service.title)")
        do {
            try p.start(Installer.spec(for: service, update: update), onLine: { [weak self] line in
                MainActor.assumeIsolated { self?.append(service, line) }
            }, onExit: { [weak self] code in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.installing = nil
                    self.installTick += 1
                    let ok = code == 0 && self.isInstalled(service)
                    self.append(service, ok ? "== Installed" : "== Install failed (exit \(code))")
                    // Look again rather than assume it worked: the notice goes away only if the new version is really there.
                    if ok, update != nil { self.checkForUpdates(force: true) }
                    if !ok { self.lastError = "Installing \(service.title) failed. See its log." }
                    _ = p
                }
            })
        } catch {
            installing = nil
            lastError = "Could not start installer: \(error.localizedDescription)"
        }
    }

    public func stop(_ service: Service) {
        waitingForRig.remove(service)   // cancels a start that is waiting for rigctld
        processes[service]?.stop()
    }

    public func stopAll() {
        stopTest()
        stopALC()
        for s in Service.allCases { stop(s) }
    }

    public func clearLog(_ service: Service) { logs[service] = [] }

    private func exited(_ service: Service, process: ManagedProcess, code: Int32) {
        // Ignore a stale exit from a previous run of the same service.
        guard processes[service] === process else { return }
        processes[service] = nil
        let requested = code == SIGTERM || code == SIGKILL || code == 0
        states[service] = requested ? .stopped : .failed("exited with status \(code)")
        append(service, "-- exited (\(code))")
        if service == .direwolf {
            direwolfLevel = nil
            direwolfRestartNeeded = false
            if restartDirewolfWhenStopped { restartDirewolfWhenStopped = false; start(.direwolf) }
        }
        if service.isModem, isRunning(.pat) { patRestartNeeded = true }
        if service == .pat {
            patRestartNeeded = false
            if restartPatWhenStopped { restartPatWhenStopped = false; start(.pat) }
        }
    }

    private func append(_ service: Service, _ line: String) {
        var l = logs[service] ?? []
        l.append(line)
        if l.count > maxLines { l.removeFirst(l.count - maxLines) }
        logs[service] = l
        if service == .direwolf, let v = Levels.direwolfLevel(in: line) { direwolfLevel = LevelReading(value: v) }
        if service == .direwolf, let c = Levels.v20Station(in: line), !settings.v20Addresses.contains(c) { v20Suggestion = c }
    }

    // MARK: Test transmissions and ALC

    public static let toneModems: [Service] = [.direwolf, .vardefm]
    public static let connectTestModems: [Service] = [.vardefm, .mercury, .data2g]

    private func commandPort(_ modem: Service) -> Int {
        switch modem {
        case .vardefm: settings.vardefmPort
        case .mercury: settings.mercuryPort
        default: settings.data2gPort
        }
    }

    private func canStartTest() -> Bool {
        guard transmitTestsEnabled else { notice = "Turn on \"Allow transmitting tests\" first. Tests key the radio: use a dummy load."; return false }
        guard test == .idle else { notice = "A test is already running. Stop it first."; return false }
        return true
    }

    /// Key the radio with a test tone. The tone needs the sound card, so no modem may be running.
    public func startTone(_ modem: Service, tone: Launcher.DirewolfTone = .alternating, seconds: Int, freqHz: Int = 1000, level: Double = 1) {
        guard canStartTest() else { return }
        if let m = activeModem {
            notice = "\(m.title) is running and holds the sound card. Stop it before a tone test."
            return
        }
        do {
            try writeConfigs(settings, nil)
            let spec = try Launcher.toneSpec(for: modem, settings: settings, tone: tone, seconds: seconds, freqHz: freqHz, level: level)
            testLog = ["$ \(spec.executable) \(spec.arguments.joined(separator: " "))"]
            let p = ManagedProcess()
            try p.start(spec, onLine: { [weak self] l in MainActor.assumeIsolated { self?.testLog.append(l) } },
                        onExit: { [weak self] code in MainActor.assumeIsolated { self?.toneEnded(p, code: code) } })
            toneProcess = p
            test = .running("\(modem.title) tone")
            // Direwolf's -x runs until interrupted; VardeFM's ends itself, so this is only a backstop for it.
            scheduleTestStop(after: seconds + (modem == .direwolf ? 0 : 3))
        } catch {
            lastError = "Could not start the tone: \(error.localizedDescription)"
        }
    }

    /// Make a running modem transmit its real connect frames: connect to its command port and "CONNECT" to NOCALL.
    /// Nothing answers, so only the modem's own transmission goes out. Mercury and Data2G have no tone command.
    public func startConnectTest(_ modem: Service, seconds: Int) {
        guard canStartTest() else { return }
        guard Self.connectTestModems.contains(modem), isRunning(modem) else {
            notice = "\(modem.title) must be running for the transmit test."
            return
        }
        let call = settings.callsign
        guard Settings.isValidCallsign(call) else {
            lastError = "The call sign \"\(call.prefix(20))\" is not valid, so the transmit test was not started."
            return
        }
        let session = TNCSession()
        testLog = ["Connecting to \(modem.title) on port \(commandPort(modem))"]
        do {
            try session.open(port: commandPort(modem),
                             onLine: { [weak self] l in MainActor.assumeIsolated { self?.testLog.append(l) } },
                             onClose: { [weak self] in MainActor.assumeIsolated { self?.tncEnded(session) } })
        } catch {
            lastError = error.localizedDescription
            return
        }
        tnc = session
        test = .running("\(modem.title) transmit test")
        for cmd in ["MYCALL \(call)", "CONNECT \(call) NOCALL"] {
            testLog.append("> \(cmd)")
            session.send(cmd)
        }
        scheduleTestStop(after: seconds)
    }

    /// Ends the test: interrupts a tone (Ctrl-C, so PTT is released), or disconnects a connect attempt.
    /// If the radio is still keyed afterwards, stop the modem itself.
    public func stopTest() {
        testStopItem?.cancel()
        testStopItem = nil
        toneProcess?.interrupt()
        if let t = tnc {
            testLog.append("> DISCONNECT")
            t.send("DISCONNECT")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { t.close() }
        }
    }

    private func scheduleTestStop(after seconds: Int) {
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.stopTest() } }
        testStopItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: item)
    }

    private func toneEnded(_ p: ManagedProcess, code: Int32) {
        guard toneProcess === p else { return }
        toneProcess = nil
        testStopItem?.cancel()
        test = .idle
        testLog.append("-- tone ended (\(code))")
    }

    private func tncEnded(_ s: TNCSession) {
        guard tnc === s else { return }
        tnc = nil
        testStopItem?.cancel()
        test = .idle
        testLog.append("-- test ended")
    }

    /// Turn rig control on or off. Off stops rigctld and the ALC reading, and the sidebar row greys out.
    public func setRigControlEnabled(_ on: Bool) {
        settings.rigControlEnabled = on
        if !on {
            stopALC()
            stop(.rigctld)
            rigStatus = ""
        }
        saveSettings()
        refreshPresence()
    }

    /// The sound cards and serial ports present right now. The panels' pickers use these, as the sidebar's red
    /// checks do, so what a picker lists and what the sidebar flags can never disagree.
    public func soundCards() -> (inputs: [String], outputs: [String]) { presentCards() }
    public func serialPorts() -> [String] { presentPorts() }

    /// Re-check that the selected sound cards and the radio's serial port are connected.
    public func refreshPresence() {
        refreshAudioPresence()
        let port: String? = !settings.rigControlEnabled || settings.rigDevice.isEmpty || presentPorts().contains(settings.rigDevice) ? nil : settings.rigDevice
        if port != missingRigPort { missingRigPort = port }
    }

    private func refreshAudioPresence() {
        let cards = presentCards()
        var missing: [String] = []
        if !cards.inputs.contains(settings.audioInput) { missing.append("\(settings.audioInput) (input)") }
        if !cards.outputs.contains(settings.audioOutput) { missing.append("\(settings.audioOutput) (output)") }
        if missing != missingAudio { missingAudio = missing }
    }

    /// Ask the radio for its frequency and mode through rigctld (read-only), starting rigctld if needed.
    public func readRig() {
        guard !rigReading else { return }
        guard settings.rigControlEnabled else { rigStatus = "Rig control is turned off."; return }
        guard let rigctl = Launcher.find("rigctl", override: ""), !settings.rigDevice.isEmpty else {
            rigStatus = "Choose the radio's serial port first, and install hamlib (Rig Control > Install)."
            return
        }
        if !isRunning(.rigctld) {
            start(.rigctld)
            if case .failed(let m) = state(.rigctld) { rigStatus = "rigctld did not start: \(m)"; return }
        }
        rigReading = true
        rigStatus = "Reading…"
        let port = settings.rigPort
        Task { [weak self] in
            // rigctld needs a moment to open the serial port after it starts.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let text = await Task.detached { RigProbe.read(rigctl: rigctl, port: port) }.value
            self?.rigStatus = text
            self?.rigReading = false
        }
    }

    /// Poll the radio's ALC meter through rigctld (twice a second), keeping the peak. Starts rigctld if needed.
    public func startALC() {
        guard alcTask == nil else { return }
        guard settings.rigControlEnabled else { notice = "Rig control is turned off, so the ALC cannot be read."; return }
        guard let rigctl = rigctlPath(), !settings.rigDevice.isEmpty else {
            notice = "The ALC reading needs Rig Control set up (the radio's serial port) and Homebrew hamlib installed."
            return
        }
        if !isRunning(.rigctld) {
            start(.rigctld)
            if case .failed(let m) = state(.rigctld) { notice = "rigctld did not start: \(m)"; return }
        }
        alc = ALCReading()
        alcWatching = true
        let port = settings.rigPort
        let sampler = alcSampler
        alcTask = Task { [weak self] in
            var tryHamlib = true   // dropped for good once Hamlib has failed on this radio
            var misses = 0         // polls in a row where the radio gave no ALC
            while !Task.isCancelled {
                let hamlib = tryHamlib
                let sample = await Task.detached { sampler(rigctl, port, hamlib) }.value
                guard let self else { return }
                if sample.hamlibFailed { tryHamlib = false }
                self.record(sample)
                misses = (sample.value == nil && sample.hamlibFailed) ? misses + 1 : 0
                if misses >= 3 {
                    // Every poll is a request to rigctld, which talks to the radio one request at a time: polling a
                    // meter the radio does not have only delays the modem's PTT commands (Data2G timed out on them).
                    self.stopALC()
                    self.alcNote = "Stopped reading ALC: this radio does not report it over CAT. Polling was turned off so it does not tie up the rig link. Read ALC on the radio's own display."
                    return
                }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    public func stopALC() {
        alcTask?.cancel()
        alcTask = nil
        alcWatching = false
        alc.valid = false
    }

    private func record(_ s: ALCSample) {
        alcSource = s.source
        alcNote = s.note
        alc.fullScale = s.fullScale
        guard let v = s.value else { alc.valid = false; return }
        alc.value = v
        alc.peak = max(alc.peak, v)
        alc.valid = true
    }
}
