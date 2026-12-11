import SwiftUI
import AppKit
import ModemControlCore

enum Panel: Hashable {
    case service(Service)
    case audio
    case levels
}

final class Nav: ObservableObject {
    @Published var selected: Panel
    init(selected: Panel = .service(.pat)) { self.selected = selected }
}

// MARK: Sidebar model (plain values, so the rules are testable without inspecting views)

struct SidebarRow: Identifiable, Equatable {
    var id: Panel { panel }
    var panel: Panel
    var title: String
    var symbol: String
    var tint: Color
    var help: String
    var dimmed: Bool
}

struct SidebarSection: Identifiable, Equatable {
    var id: String { title }
    var title: String
    var rows: [SidebarRow]
}

@MainActor
enum Sidebar {
    /// Every row is an icon. A service's icon is tinted by its run state: gray stopped, green running, red failed.
    /// The radio's serial port being unplugged is red whatever the run state is; rig control switched off dims the row.
    static func row(_ s: Service, _ station: Station) -> SidebarRow {
        let rig = s == .rigctld
        var help: String = !rig ? "" : (!station.settings.rigControlEnabled ? "Rig control is turned off"
            : station.missingRigPort.map { "Serial port not connected: \($0)" } ?? "")
        if let u = station.update(for: s) { help += (help.isEmpty ? "" : "\n") + u.message }
        return SidebarRow(panel: .service(s), title: s.title, symbol: s.symbol,
                          tint: rig && station.missingRigPort != nil ? .red : color(station.state(s)),
                          help: help, dimmed: rig && !station.settings.rigControlEnabled)
    }

    static func sections(for station: Station) -> [SidebarSection] {
        let audioMissing = !station.missingAudio.isEmpty
        return [
            SidebarSection(title: "Services", rows: Service.services.map { row($0, station) }),
            SidebarSection(title: "Modems", rows: Service.modems.map { row($0, station) }),
            SidebarSection(title: "Rig Control", rows: Service.rigControl.map { row($0, station) }),
            SidebarSection(title: "Audio", rows: [
                SidebarRow(panel: .audio, title: "Sound card (all modems)", symbol: "speaker.wave.2",
                           tint: audioMissing ? .red : .secondary,
                           help: audioMissing ? "Not connected: " + station.missingAudio.joined(separator: ", ") : "", dimmed: false),
                SidebarRow(panel: .levels, title: "Levels and test tones", symbol: "slider.horizontal.3",
                           tint: .secondary, help: "", dimmed: false),
            ]),
        ]
    }
}

struct SidebarView: View {
    @EnvironmentObject var station: Station
    @Binding var selection: Panel

    var body: some View {
        List(selection: $selection) {
            ForEach(Sidebar.sections(for: station)) { section in
                Section(section.title) {
                    ForEach(section.rows) { row in
                        Label {
                            Text(row.title)
                        } icon: {
                            Image(systemName: row.symbol).foregroundStyle(row.tint)
                        }
                        .help(row.help)
                        .opacity(row.dimmed ? 0.45 : 1)
                        .tag(row.panel)
                    }
                }
            }
        }
    }
}

public struct ContentView: View {
    @EnvironmentObject var station: Station
    @StateObject private var nav: Nav

    public init() { _nav = StateObject(wrappedValue: Nav()) }
    /// For tests and screenshots: open on a given panel.
    init(initial: Panel) { _nav = StateObject(wrappedValue: Nav(selected: initial)) }

    public var body: some View {
        NavigationSplitView {
            SidebarView(selection: $nav.selected)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            switch nav.selected {
            case .service(let s):
                VStack(spacing: 0) {
                    ServiceHeader(service: s)
                    Divider()
                    TabView {
                        LogView(service: s).tabItem { Text("Log") }
                        Form { ServiceSettings(service: s) }
                            .formStyle(.grouped)
                            .onChange(of: station.settings) { _, _ in station.saveSettings() }
                            .tabItem { Text("Settings") }
                    }
                }
            case .audio:
                AudioSettingsView()
            case .levels:
                LevelsView()
            }
        }
        // USB cards come and go, so keep checking that the selected ones are there.
        .onAppear { station.loadPatPassword(); station.refreshPresence(); station.checkForUpdates() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in station.refreshPresence() }
        .onChange(of: station.settings.audioInput) { _, _ in station.refreshPresence() }
        .onChange(of: station.settings.audioOutput) { _, _ in station.refreshPresence() }
        .onChange(of: station.settings.rigDevice) { _, _ in station.refreshPresence() }
        .alert("Error", isPresented: .constant(station.lastError != nil)) {
            Button("OK") { station.lastError = nil }
        } message: { Text(station.lastError ?? "") }
        .alert("Not now", isPresented: .constant(station.notice != nil)) {
            Button("OK") { station.notice = nil }
        } message: { Text(station.notice ?? "") }
    }
}

extension Service {
    /// SF Symbol for the sidebar.
    var symbol: String {
        switch self {
        case .pat: "envelope.fill"
        case .direwolf, .vardefm, .mercury, .data2g: "dot.radiowaves.left.and.right"  // every modem
        case .rigctld: "dial.medium"
        }
    }
}

func color(_ s: RunState) -> Color {
    switch s {
    case .stopped: .gray
    case .running: .green
    case .failed: .red
    }
}

struct ServiceHeader: View {
    @EnvironmentObject var station: Station
    let service: Service

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading) {
                Text(service.title).font(.title2.bold())
                Text(statusText).font(.callout).foregroundStyle(.secondary)
                if let u = station.update(for: service) {
                    Label(u.message, systemImage: "arrow.up.circle.fill").font(.callout).foregroundStyle(.orange)
                }
            }
            Spacer()
            if service == .direwolf, let c = station.v20Suggestion {
                Button("\(c) only speaks AX.25 v2.0: add to V20 list") { station.addV20Station(c) }
                    .buttonStyle(.borderedProminent).tint(.orange)
            }
            if service == .direwolf, station.direwolfRestartNeeded {
                Button("Restart Direwolf to apply") { station.restartDirewolf() }
                    .buttonStyle(.borderedProminent).tint(.orange)
            }
            if service == .pat, station.patRestartNeeded {
                Button("Restart Pat for \(station.activeModem?.title ?? "no modem")") { station.restartPat() }
                    .buttonStyle(.borderedProminent).tint(.orange)
            }
            if service == .pat, station.isRunning(.pat), let url = URL(string: "http://\(station.settings.patHTTP)"), url.host != nil {
                Link("Open web UI", destination: url)
            }
            if let u = station.update(for: service), station.isInstalled(service) {
                Button(station.installing == service ? "Updating…" : "Update to \(u.latest)") { station.install(service, update: u) }
                    .disabled(station.installing != nil || station.isRunning(service))
                    .help(station.isRunning(service) ? "Stop it first" : u.message)
            }
            if station.waitingForRig.contains(service) {
                ProgressView().controlSize(.small)
                Button("Cancel") { station.stop(service) }
            } else if !station.isInstalled(service) {
                Button(station.installing == service ? "Installing…" : "Install") { station.install(service) }
                    .buttonStyle(.borderedProminent)
                    .disabled(station.installing != nil)
            } else if station.isRunning(service) {
                Button("Stop") { station.stop(service) }
            } else {
                Button("Start") { station.start(service) }.buttonStyle(.borderedProminent)
                    .disabled(service == .rigctld && !station.settings.rigControlEnabled)
            }
        }.padding()
    }

    var statusText: String {
        if station.waitingForRig.contains(service) { return "Waiting for rigctld to be ready…" }
        return switch station.state(service) {
        case .stopped: station.isInstalled(service) ? "Stopped" : "Not installed"
        case .running where service == .pat:
            station.patRestartNeeded ? "Running. Its config no longer matches the running modem: restart Pat."
                : "Running, listening on \(station.activeModem?.title ?? "no modem")"
        case .running where service == .rigctld: "Running on localhost:\(station.settings.rigPort)"
        case .running: "Running (holds the USB sound card)"
        case .failed(let m): "Failed: \(m)"
        }
    }
}

/// Each log line is its own selectable view, so a drag cannot span lines; these buttons copy the text instead.
func copyToClipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

struct LogView: View {
    @EnvironmentObject var station: Station
    let service: Service

    var body: some View {
        let lines = station.logs[service] ?? []
        VStack(alignment: .trailing) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                            Text(l).font(.system(.caption, design: .monospaced)).textSelection(.enabled).id(i)
                        }
                    }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: lines.count) { _, n in if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) } }
            }
            HStack {
                Button("Copy last 200 lines") { copyToClipboard(lines.suffix(200).joined(separator: "\n")) }
                Button("Copy all") { copyToClipboard(lines.joined(separator: "\n")) }
                Button("Clear") { station.clearLog(service) }
            }.padding([.trailing, .bottom], 8)
        }
    }
}

/// Settings that belong to one service only. Shared audio lives in AudioSettingsView.
struct ServiceSettings: View {
    @EnvironmentObject var station: Station
    let service: Service

    var body: some View {
        switch service {
        case .pat:
            Section("Station") {
                TextField("Callsign", text: $station.settings.callsign)
                TextField("Grid locator", text: $station.settings.locator)
                SecureField("Winlink password", text: $station.winlinkPassword)
                    .onSubmit { station.savePatPassword() }
                if station.callsignIsPlaceholder {
                    Text("Set your call sign: it is still the N0CALL placeholder, and it is written to Pat and Direwolf every time they start.")
                        .font(.caption).foregroundStyle(.red)
                }
                Text("Call sign and locator are written to Pat each time you start it. The password is stored in Pat's own config (not in these settings); press Return to save it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Pat") {
                TextField("Web UI address", text: $station.settings.patHTTP)
            }
            binary("pat", $station.settings.patPath)
            UpdatesSection()
        case .rigctld:
            RigSettings()
            binary("rigctld", $station.settings.rigctldPath)
            note("Hamlib's daemon, listening on localhost only. Mercury and Data2G (PTT = CAT via rigctld) and Pat (frequency) share the radio through it. On Icom radios turn CI-V Transceive off. Needs Homebrew hamlib (Install).")
        case .direwolf:
            Section("Direwolf") {
                Picker("Modem", selection: $station.settings.direwolfBaud) {
                    Text("1200 baud AFSK (VHF packet)").tag(1200)
                    Text("9600 baud G3RUH").tag(9600)
                }
                Picker("PTT", selection: $station.settings.direwolfPTT) {
                    Text("CM108 GPIO pin (DRA-50, Digirig, AIOC)").tag(PTTMethod.cm108)
                    Text("None: audio-keyed or external (radio VOX off)").tag(PTTMethod.none)
                }
                IntField("Leader TXDELAY (10 ms units; 40 = 0.4 s)", value: $station.settings.direwolfTxDelay)
                IntField("Tail TXTAIL (10 ms units)", value: $station.settings.direwolfTxTail)
                IntField("Level readout interval (s, 0 = off)", value: $station.settings.direwolfStatsSeconds)
                TextField("AX.25 v2.0-only stations (V20), e.g. W4KIB-15", text: $station.settings.direwolfV20Calls)
                if station.settings.v20Addresses.count != station.settings.direwolfV20Calls.split(whereSeparator: { $0 == " " || $0 == "," }).count {
                    Text("Some entries are not valid call signs and are ignored.").font(.caption).foregroundStyle(.red)
                }
                Text("LinBPQ gateways do not speak AX.25 v2.2. Listing one here skips Direwolf's failed v2.2 attempt, which otherwise costs an extra exchange on every connect.")
                    .font(.caption).foregroundStyle(.secondary)
                IntField("AGW port (Pat uses this)", value: $station.settings.agwPort)
                IntField("KISS port", value: $station.settings.kissPort)
            }
            binary("direwolf", $station.settings.direwolfPath)
            note("Uses the shared sound card from Audio. Callsign comes from Pat's Station settings.")
        case .vardefm:
            Section("VardeFM") {
                Picker("Mode", selection: $station.settings.vardefmMode) {
                    Text("Wide (9600 data port)").tag(VardeMode.wide)
                    Text("Narrow (mic/speaker)").tag(VardeMode.narrow)
                }
                IntField("Command port (data = +1)", value: $station.settings.vardefmPort)
                Picker("PTT", selection: Binding(
                    get: { ["none", "cm108"].contains(station.settings.vardefmPTT) ? station.settings.vardefmPTT : "custom" },
                    set: { if $0 != "custom" { station.settings.vardefmPTT = $0 } else if ["none", "cm108"].contains(station.settings.vardefmPTT) { station.settings.vardefmPTT = "rts:/dev/cu.usbserial" } })) {
                    Text("None: audio-keyed or external (radio VOX off)").tag("none")
                    Text("CM108 GPIO pin (DRA-50, Digirig, AIOC)").tag("cm108")
                    Text("Other (type it below)").tag("custom")
                }
                if !["none", "cm108"].contains(station.settings.vardefmPTT) {
                    TextField("PTT spec", text: $station.settings.vardefmPTT)
                }
                Text("none, vox, cm108[:gpio][@path], rts:<port>, dtr:<port>, rigctld[:host:port]. With none the modem hears calls and never answers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("iPhone-tested values (Digirig Lite + handheld)") {
                Button("Apply the iPhone-tested values") { station.settings.applyIPhoneTestedPreset() }
                Text("Narrow mode, 0.4 s leader, 0.1 s tail, 0.75 gain, Direwolf TXDELAY 40 / TXTAIL 30, from the on-air tests with the iPhone app, a Digirig Lite and an Icom ID-51A. It does not change PTT: the Digirig Lite keys from its CM108 GPIO pin (PTT CM108) and, with PTT None, from the audio alone (radio VOX off, about 0.7 level). The long leader probably covers the handheld's key-up time, so other radios may not need it. Keep the radio squelch fully open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Transmit") {
                DoubleField("Tx gain (multiplier)", value: $station.settings.vardefmTxGain)
                DoubleField("Tx delay (s): longer than the radio's key-up time", value: $station.settings.vardefmTxDelay)
                DoubleField("Tx tail (s): PTT hold after the audio", value: $station.settings.vardefmTxTail)
                Text("Trim level here rather than lowering the card volume, which Direwolf shares.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            binary("vardefm", $station.settings.vardefmPath)
            note("Uses the shared sound card from Audio. Talks only to other VardeFM stations.")
        case .mercury:
            Section("Mercury") {
                IntField("Command port (data = +1)", value: $station.settings.mercuryPort)
                Picker("PTT", selection: $station.settings.mercuryPTT) {
                    Text("CM108 GPIO pin (DRA-50, Digirig, AIOC)").tag(MercuryPTT.cm108)
                    Text("Serial (RTS)").tag(MercuryPTT.serial)
                    Text("CAT via rigctld (Hamlib)").tag(MercuryPTT.rigctld)
                    Text("None: audio-keyed or external (radio VOX off)").tag(MercuryPTT.none)
                }
                if station.settings.mercuryPTT == .rigctld {
                    Text("Starts rigctld for you. Set the radio under Rig Control.").font(.caption).foregroundStyle(.secondary)
                } else if station.settings.mercuryPTT != .none {
                    TextField("PTT device (blank = default)", text: $station.settings.mercuryPTTDevice)
                }
            }
            Section("Transmit") {
                DoubleField("Tx gain (dB, -20 to 20)", value: $station.settings.mercuryTxGainDb)
                Text("At 0 dB, version 1.9.27 peaks about -2 dBFS. Tune with the radio's ALC, not by ear. Read once at start.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            binary("mercury", $station.settings.mercuryPath)
            note("Uses the shared sound card from Audio. Pat reaches it as VARA HF. Install builds Mercury from source (needs the Xcode Command Line Tools), and the CoreAudio device names are unverified on Apple Silicon.")
        case .data2g:
            Section("Data2G") {
                IntField("Command port (data = +1)", value: $station.settings.data2gPort)
                IntField("KISS port", value: $station.settings.data2gKissPort)
                Picker("PTT", selection: $station.settings.data2gPTT) {
                    Text("CM108 GPIO pin (DRA-50, Digirig, AIOC)").tag(Data2gPTT.cm108)
                    Text("CAT via rigctld (Hamlib)").tag(Data2gPTT.rigctld)
                    Text("None: audio-keyed or external (radio VOX off)").tag(Data2gPTT.none)
                }
                if station.settings.data2gPTT == .rigctld {
                    Text("Starts rigctld for you. Set the radio under Rig Control.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Transmit") {
                DoubleField("Output volume (dB)", value: $station.settings.data2gOutputVolume)
                Text("0 dB puts a burst's peak at full scale, which clipped one radio's ALC. -10 is a little low. Raise in small steps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Diagnostics") {
                Toggle("Hamlib trace in the log (--rig-debug)", isOn: $station.settings.data2gRigDebug)
                Text("Adds hamlib: lines showing the PTT commands Data2G sends to the radio. Turn it on when it transmits but the radio does not key. Takes effect at the next start.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            binary("data2g-host", $station.settings.data2gPath)
            note("Uses the shared sound card from Audio. Pat reaches it as VARA HF. Pre-release: only talks to other Data2G stations, and 0.x versions cannot connect to 1.x.")
        }
    }

    func binary(_ name: String, _ path: Binding<String>) -> some View {
        Section("Binary") { TextField("\(name) path (blank = auto-detect)", text: path) }
    }

    func note(_ t: String) -> some View {
        Text("Changes apply the next time it starts. " + t).font(.caption).foregroundStyle(.secondary)
    }
}

/// Whether to look for newer releases at launch, and what the last look found.
struct UpdatesSection: View {
    @EnvironmentObject var station: Station

    var body: some View {
        Section("Updates") {
            Toggle("Check for newer versions at launch (asks GitHub)", isOn: $station.settings.checkForUpdates)
            HStack {
                Button("Check now") { station.checkForUpdates(force: true) }.disabled(station.updateChecking)
                if station.updateChecking { ProgressView().controlSize(.small) }
            }
            if station.updates.isEmpty {
                Text(station.updateCheckedAt == nil ? "Not checked yet." : "Everything installed is up to date (or GitHub could not be reached).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(station.updates) { Text($0.message).font(.caption).foregroundStyle(.orange) }
        }
    }
}

/// Bumped by a Rescan button so the view re-reads what is plugged in.
final class RescanTick: ObservableObject {
    @Published var tick = 0
}

/// One sound card choice for every modem.
struct AudioSettingsView: View {
    @EnvironmentObject var station: Station
    @StateObject private var rescan = RescanTick()

    var body: some View {
        let _ = rescan.tick   // re-render on Rescan
        let cards = station.soundCards()
        Form {
            if !station.missingAudio.isEmpty {
                Section {
                    Label("Not connected: " + station.missingAudio.joined(separator: ", ") + ". Plug it in or choose another card; a modem started now will not find it.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
            Section("Sound card") {
                devicePicker("Input (receive)", cards.inputs, $station.settings.audioInput)
                devicePicker("Output (transmit)", cards.outputs, $station.settings.audioOutput)
                Button("Rescan sound cards") { rescan.tick += 1; station.refreshPresence() }
            }
            Section("Channels (VardeFM, Mercury input)") {
                Picker("Input channel", selection: $station.settings.audioInChannel) {
                    ForEach(ChannelIn.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Picker("Output channel", selection: $station.settings.audioOutChannel) {
                    ForEach(ChannelOut.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            }
            Text("Direwolf and VardeFM use this card; only one modem can run at a time. Set the card's input and output volume in System Settings > Sound. Changes apply the next time a modem starts.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .navigationTitle("Audio")
        .onChange(of: station.settings) { _, _ in station.saveSettings() }
    }

    func devicePicker(_ title: String, _ names: [String], _ sel: Binding<String>) -> some View {
        let missing = !names.contains(sel.wrappedValue)
        return Picker(title, selection: sel) {
            if missing { Text("\(sel.wrappedValue) (not connected)").tag(sel.wrappedValue) }
            ForEach(names, id: \.self) { Text($0).tag($0) }
        }
    }
}

final class RigLists: ObservableObject {
    @Published var models: [RigModel] = []
    @Published var search = ""
    /// The user chose "Custom" in the baud picker (or the saved baud is not a common one).
    @Published var customBaud = false
    @Published var speedHint = ""
    func updateSpeedHint(model: Int, rigctl: String?) {
        guard let rigctl, let r = RigControl.speedRange(model: model, rigctl: rigctl) else { speedHint = ""; return }
        speedHint = r.lowerBound == r.upperBound ? "This model is fixed at \(r.lowerBound) baud." : "This model allows \(r.lowerBound) to \(r.upperBound) baud."
    }
    func refresh(rigctld: String?) {
        if models.isEmpty, let rigctld { models = RigControl.models(rigctld: rigctld) }
    }
}

struct RigSettings: View {
    @EnvironmentObject var station: Station
    @StateObject private var lists = RigLists()

    var body: some View {
        let s = station.settings
        let ports = station.serialPorts()
        let search = lists.search
        let matches = lists.models.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || String($0.id) == search }.prefix(60)
        Section("Rig control") {
            Toggle("Use rig control (HF radios with CAT; leave off for VHF)", isOn: Binding(
                get: { s.rigControlEnabled }, set: { station.setRigControlEnabled($0) }))
            if !s.rigControlEnabled {
                Text("Off: the sidebar row is greyed out and rigctld will not start. Turn it on to use a radio's CAT for PTT, frequency control and the ALC meter.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("Radio") {
            TextField("Search models (e.g. 7300)", text: $lists.search)
                // Lifecycle hooks go on a real control: SwiftUI never runs them on an EmptyView.
                .onAppear {
                    lists.refresh(rigctld: Launcher.find("rigctld", override: s.rigctldPath))
                    lists.updateSpeedHint(model: s.rigModel, rigctl: Launcher.find("rigctl", override: ""))
                }
                .onChange(of: s.rigModel) { _, m in lists.updateSpeedHint(model: m, rigctl: Launcher.find("rigctl", override: "")) }
            Picker("Model", selection: $station.settings.rigModel) {
                if !matches.contains(where: { $0.id == s.rigModel }) {
                    Text(lists.models.first { $0.id == s.rigModel }?.name ?? "Model \(s.rigModel)").tag(s.rigModel)
                }
                ForEach(Array(matches)) { Text("\($0.name) (\($0.id))").tag($0.id) }
            }
            if let missing = station.missingRigPort {
                Label("Not connected: \(missing). Plug in the radio's USB cable, then Rescan.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            Picker("Serial port", selection: $station.settings.rigDevice) {
                Text("Choose…").tag("")
                if !s.rigDevice.isEmpty, !ports.contains(s.rigDevice) { Text("\(s.rigDevice) (not connected)").tag(s.rigDevice) }
                ForEach(ports, id: \.self) { Text($0).tag($0) }
            }
            Picker("Baud rate", selection: Binding(
                get: { RigControl.commonBauds.contains(s.rigBaud) && !lists.customBaud ? s.rigBaud : -1 },
                set: { if $0 == -1 { lists.customBaud = true } else { lists.customBaud = false; station.settings.rigBaud = $0 } })) {
                ForEach(RigControl.commonBauds, id: \.self) { Text("\($0)").tag($0) }
                Text("Custom…").tag(-1)
            }
            if lists.customBaud || !RigControl.commonBauds.contains(s.rigBaud) {
                IntField("Custom baud rate", value: $station.settings.rigBaud)
            }
            if !lists.speedHint.isEmpty { Text(lists.speedHint).font(.caption).foregroundStyle(.secondary) }
            Picker("Flow control", selection: $station.settings.rigHandshake) {
                Text("None (most USB CAT cables)").tag(RigHandshake.none)
                Text("Hardware (RTS/CTS)").tag(RigHandshake.hardware)
                Text("Software (XON/XOFF)").tag(RigHandshake.software)
            }
            Button("Rescan ports and models") {
                lists.models = []   // also re-renders the view, which re-reads the ports
                lists.refresh(rigctld: Launcher.find("rigctld", override: s.rigctldPath))
                station.refreshPresence()
            }
        }
        .disabled(!s.rigControlEnabled)
        Section("Check the radio (read only)") {
            HStack {
                Button(station.rigReading ? "Reading…" : "Read frequency and mode") { station.readRig() }
                    .disabled(station.rigReading || s.rigDevice.isEmpty)
                Text(station.rigStatus).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("Starts rigctld if it is not running, then asks the radio for its dial frequency and mode. It does not change anything or key the radio. No answer usually means the wrong model, baud rate or flow control.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(!s.rigControlEnabled)
        Section("Daemon") {
            IntField("rigctld port", value: $station.settings.rigPort)
            TextField("Extra --set-conf (e.g. civaddr=0xB6)", text: $station.settings.rigConf)
            Toggle("Verbose log (rigctld -vvvv)", isOn: $station.settings.rigVerbose)
            Text("Logs every command rigctld receives (PTT, frequency) and what it sends the radio. Turn it on to see whether a modem's PTT request arrives. It is noisy while the ALC meter polls. Takes effect at the next start.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(!s.rigControlEnabled)
    }
}

final class TestSetup: ObservableObject {
    enum Kind: String, CaseIterable { case tone = "Test tone", connect = "Transmit test" }
    @Published var modem: Service = .direwolf
    @Published var kind = Kind.tone
    @Published var seconds = 5
    @Published var tone = Launcher.DirewolfTone.alternating
    @Published var freq = 1000
    @Published var level = 1.0
    @Published var confirming = false

    var kinds: [Kind] {
        switch modem {
        case .direwolf: [.tone]
        case .vardefm: [.tone, .connect]
        default: [.connect]
        }
    }
    var range: ClosedRange<Int> { kind == .tone ? 1...10 : 10...60 }
    func normalize() {
        if !kinds.contains(kind) { kind = kinds[0] }
        seconds = min(range.upperBound, max(range.lowerBound, kind == .tone ? 5 : 15))
    }
}

final class CardVolumes: ObservableObject {
    @Published var input: Double?
    @Published var output: Double?
    func refresh(_ s: ModemControlCore.Settings) {
        input = CardVolume.get(device: s.audioInput, input: true)
        output = CardVolume.get(device: s.audioOutput, input: false)
    }
}

/// Tune send and receive levels: card volume, Direwolf's receive level, the radio's ALC, and test transmissions.
struct LevelsView: View {
    @EnvironmentObject var station: Station
    @StateObject private var setup = TestSetup()
    @StateObject private var volumes = CardVolumes()

    var body: some View {
        let s = station.settings
        Form {
            Section("Card volume") {
                volumeRow("Input (receive)", volumes.input) { v in
                    volumes.input = v; CardVolume.set(v, device: s.audioInput, input: true)
                }
                volumeRow("Output (transmit)", volumes.output) { v in
                    volumes.output = v; CardVolume.set(v, device: s.audioOutput, input: false)
                }
                Text("The volume macOS holds for the cards chosen under Audio. Many USB codecs expose no adjustable volume; then use the radio's own controls. Output level plus each modem's tx gain set the drive to the radio. With PTT None a Digirig Lite keys from the audio and needs about 0.7; CM108 PTT does not depend on the level.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Receive level (Direwolf)") { receiveLevel() }
            Section("Receive volume per modem") { perModemVolumes() }
            Section("Transmit tests") { tests() }
            Section("Radio ALC (HF)") { alcSection() }
            if !station.testLog.isEmpty {
                Section("Test log") {
                    Text(station.testLog.suffix(12).joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Button("Copy test log") { copyToClipboard(station.testLog.joined(separator: "\n")) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Levels and test tones")
        .onAppear { volumes.refresh(station.settings); setup.normalize() }
        // The card's volume also changes when a modem starts (saved levels are applied) or outside this app, so re-read it.
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in volumes.refresh(station.settings) }
        .alert("Transmit now?", isPresented: $setup.confirming) {
            Button("Transmit", role: .destructive) { run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This keys the radio for up to \(setup.seconds) seconds. Use a dummy load, or a quiet frequency with the power turned down.")
        }
    }

    func volumeRow(_ title: String, _ value: Double?, set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(title)
            if let value {
                Slider(value: Binding(get: { value }, set: set), in: 0...1)
                Text("\(Int((value * 100).rounded()))").monospacedDigit().frame(width: 34, alignment: .trailing)
            } else {
                Spacer()
                Text("not adjustable").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder func perModemVolumes() -> some View {
        ForEach(Service.modems) { m in
            HStack {
                Text(m.title)
                Spacer()
                let inV = station.settings.inputVolumes[m.rawValue], outV = station.settings.outputVolumes[m.rawValue]
                if inV != nil || outV != nil {
                    Text("in \(inV.map { "\(Int(($0 * 100).rounded()))%" } ?? "-")  out \(outV.map { "\(Int(($0 * 100).rounded()))%" } ?? "-")")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Button("Clear") { station.clearVolumes(for: m) }
                } else {
                    Text("not set").foregroundStyle(.secondary)
                }
                Button("Save current volumes") { station.saveVolumes(for: m) }
            }
        }
        Text("Each modem wants its own levels: receive near -6 dBFS for VardeFM and about 50 for Direwolf, and its own transmit drive (Direwolf's only control is the output volume). Set the Input and Output sliders above while that modem runs, then save them here. The app applies both every time the modem starts. Needs a card whose volumes macOS can set.")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder func receiveLevel() -> some View {
        if let r = station.direwolfLevel {
            let db = Levels.dbfs(direwolf: r.value)
            ProgressView(value: min(Double(r.value), 200), total: 200) {
                Text("Level \(r.value) of 200 (about \(db.isFinite ? String(format: "%.0f", db) : "-inf") dBFS)")
            }.tint(r.value > 100 ? .red : (r.value >= 30 ? .green : .orange))
            Text(r.value > 100 ? "Too high: lower the input volume. Distortion costs decodes."
                 : r.value < 30 ? "Low: raise the input volume or the radio's audio output."
                 : "Good. Aim for most stations around 50.").font(.caption).foregroundStyle(.secondary)
        } else if station.isRunning(.direwolf) {
            Text(station.settings.direwolfStatsSeconds > 0 ? "Waiting for Direwolf's next statistics line…" : "Set a level readout interval in Direwolf's settings.")
                .foregroundStyle(.secondary)
        } else {
            Text("Start Direwolf to see its receive level. It updates every \(station.settings.direwolfStatsSeconds) seconds and on every decoded packet. 0 means no audio: raise the input volume and allow Microphone access.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder func tests() -> some View {
        Toggle("Allow transmitting tests (keys the radio; off at every launch)", isOn: $station.transmitTestsEnabled)
        Picker("Modem", selection: $setup.modem) {
            ForEach(Service.modems) { Text($0.title).tag($0) }
        }.onChange(of: setup.modem) { _, _ in setup.normalize() }
        if setup.kinds.count > 1 {
            Picker("Test", selection: $setup.kind) {
                ForEach(setup.kinds, id: \.self) { Text($0.rawValue).tag($0) }
            }.onChange(of: setup.kind) { _, _ in setup.normalize() }
        }
        Stepper("Length: \(setup.seconds) s", value: $setup.seconds, in: setup.range)
        if setup.kind == .tone && setup.modem == .direwolf {
            Picker("Tone", selection: $setup.tone) {
                Text("Alternating mark/space").tag(Launcher.DirewolfTone.alternating)
                Text("Mark only (1200 Hz)").tag(Launcher.DirewolfTone.mark)
                Text("Space only (2200 Hz)").tag(Launcher.DirewolfTone.space)
                Text("PTT only (silence: keys only if a PTT method is set)").tag(Launcher.DirewolfTone.pttOnly)
            }
        }
        if setup.kind == .tone && setup.modem == .vardefm {
            IntField("Tone frequency (Hz)", value: $setup.freq)
            DoubleField("Level (0 to 1; 1 = the modem's peak)", value: $setup.level)
        }
        Text(explanation).font(.caption).foregroundStyle(.secondary)
        HStack {
            Button("Transmit…") { setup.confirming = true }
                .buttonStyle(.borderedProminent)
                .disabled(!station.transmitTestsEnabled || station.test != .idle)
            Button("Stop now") { station.stopTest() }.disabled(station.test == .idle)
            if case .running(let what) = station.test { Text("Transmitting: \(what)").foregroundStyle(.red) }
        }
    }

    var explanation: String {
        switch (setup.modem, setup.kind) {
        case (.direwolf, _): "Direwolf's calibration tone, at the same level as its packets. Direwolf and the other modems must be stopped: the tone needs the sound card. Measure the deviation or level on a monitor."
        case (.vardefm, .tone): "VardeFM's own tone at its peak level (set the level below 1 to scale it). Stop all modems first."
        default: "Makes the running modem send its real connect frames, at its real level, to NOCALL. Nothing answers. Start the modem first. For a radio that reports ALC over CAT, turn on Watch ALC below to follow it."
        }
    }

    @ViewBuilder func alcSection() -> some View {
        let a = station.alc
        ProgressView(value: min(a.value, 1), total: 1) {
            Text(a.valid ? "ALC \(a.onRadioScale) of \(a.fullScale)" : "ALC: no reading")
        }.tint(a.value > 0.5 ? .red : .green)
        Text("Peak \(a.peakOnRadioScale) of \(a.fullScale)")
        if station.alcWatching {
            if let n = station.alcNote { Text(n).font(.caption).foregroundStyle(.secondary) }
            else if !station.alcSource.isEmpty { Text("Read through \(station.alcSource).").font(.caption).foregroundStyle(.secondary) }
        }
        Toggle("Watch ALC (reads the radio through rigctld)", isOn: Binding(
            get: { station.alcWatching },
            set: { $0 ? station.startALC() : station.stopALC() }))
        Text("On the radio's own scale (0 to 120 on an Icom, 0 to 30 on a Kenwood-type meter). Not every radio sends ALC over CAT: the FX-4CR does not, so read its own display. Watch it while a Mercury or Data2G transmit test runs, or during a real Pat session. It should barely move: if it climbs, lower the modem's tx gain or output volume, not the radio's mic gain. Needs Rig Control set up.")
            .font(.caption).foregroundStyle(.secondary)
    }

    func run() {
        switch setup.kind {
        case .tone: station.startTone(setup.modem, tone: setup.tone, seconds: setup.seconds, freqHz: setup.freq, level: setup.level)
        case .connect: station.startConnectTest(setup.modem, seconds: setup.seconds)
        }
    }
}

struct IntField: View {
    let title: String
    @Binding var value: Int
    init(_ title: String, value: Binding<Int>) { self.title = title; self._value = value }
    var body: some View { TextField(title, value: $value, format: .number.grouping(.never)) }
}

struct DoubleField: View {
    let title: String
    @Binding var value: Double
    init(_ title: String, value: Binding<Double>) { self.title = title; self._value = value }
    var body: some View { TextField(title, value: $value, format: .number.precision(.fractionLength(0...3)).grouping(.never)) }
}
