import XCTest
import SwiftUI
import AppKit
import ModemControlCore
@testable import ModemControlUI

/// A Station wired to fakes: no hardware, no real sound cards, no real ports.
@MainActor
func uiStation(executable: String = "/bin/sh", arguments: [String] = ["-c", "sleep 30"],
               cards: (inputs: [String], outputs: [String]) = (["USB Audio Device", "MacBook Air Microphone"],
                                                               ["USB Audio Device", "MacBook Air Speakers"]),
               ports: [String] = ["/dev/cu.usbserial-1"]) -> Station {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
    let st = Station(store: SettingsStore(file: f), writeConfigs: { _, _ in },
                     makeSpec: { _, _ in LaunchSpec(executable: executable, arguments: arguments) },
                     cardLevels: .init(get: { _, _ in 0.5 }, set: { _, _, _ in true }),
                     presentCards: { cards }, presentPorts: { ports },
                     rigListening: { _ in true }, rigResponds: { _ in true })
    st.settings.callsign = "W4KIB"
    st.settings.audioInput = "USB Audio Device"
    st.settings.audioOutput = "USB Audio Device"
    return st
}
