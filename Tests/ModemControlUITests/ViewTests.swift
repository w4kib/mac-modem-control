import XCTest
import SwiftUI
import ViewInspector
import ModemControlCore
@testable import ModemControlUI

/// Wiring checks on the real views: what they show for a given Station.
@MainActor
final class ViewTests: XCTestCase {
    func texts<V: View>(_ view: V) throws -> [String] {
        try view.inspect().findAll(ViewType.Text.self).compactMap { try? $0.string() }
    }

    func buttonLabels<V: View>(_ view: V) throws -> [String] {
        try view.inspect().findAll(ViewType.Button.self).compactMap { try? $0.labelView().text().string() }
    }

    func testLogViewOffersCopyAndClear() throws {
        let labels = try buttonLabels(LogView(service: .pat).environmentObject(uiStation()))
        XCTAssertTrue(labels.contains("Copy last 200 lines"), "\(labels)")
        XCTAssertTrue(labels.contains("Copy all"), "\(labels)")
        XCTAssertTrue(labels.contains("Clear"), "\(labels)")
    }

    func testAudioPanelWarnsWhenACardIsMissing() throws {
        let st = uiStation(cards: (["MacBook Air Microphone"], ["MacBook Air Speakers"]))
        st.refreshPresence()
        let t = try texts(AudioSettingsView().environmentObject(st))
        XCTAssertTrue(t.contains { $0.contains("Not connected") && $0.contains("USB Audio Device") }, "\(t)")
    }

    func testAudioPanelHasNoWarningWhenCardsArePresent() throws {
        let st = uiStation()
        st.refreshPresence()
        let t = try texts(AudioSettingsView().environmentObject(st))
        XCTAssertFalse(t.contains { $0.contains("Not connected") }, "\(t)")
    }

    func testRigPanelShowsThePortWarning() throws {
        let st = uiStation(ports: [])
        st.settings.rigDevice = "/dev/cu.usbserial-gone"
        st.refreshPresence()
        let t = try texts(RigSettings().environmentObject(st))
        XCTAssertTrue(t.contains { $0.contains("Not connected: /dev/cu.usbserial-gone") }, "\(t)")
    }

    func testRigPanelExplainsWhenSwitchedOff() throws {
        let st = uiStation()
        st.setRigControlEnabled(false)
        let t = try texts(RigSettings().environmentObject(st))
        XCTAssertTrue(t.contains { $0.contains("the sidebar row is greyed out") }, "\(t)")
    }

    // The pickers list what the Station says is plugged in, the same source as the sidebar's red check.
    func testRigPortPickerAgreesWithTheStation() throws {
        let present = uiStation(ports: ["/dev/cu.usbserial-1"])
        present.settings.rigDevice = "/dev/cu.usbserial-1"
        let t1 = try texts(RigSettings().environmentObject(present))
        XCTAssertTrue(t1.contains("/dev/cu.usbserial-1"), "\(t1)")
        XCTAssertFalse(t1.contains { $0.contains("(not connected)") }, "a present port must not read as missing: \(t1)")

        let gone = uiStation(ports: [])
        gone.settings.rigDevice = "/dev/cu.usbserial-gone"
        let t2 = try texts(RigSettings().environmentObject(gone))
        XCTAssertTrue(t2.contains("/dev/cu.usbserial-gone (not connected)"), "\(t2)")
    }

    func testSoundCardPickersAgreeWithTheStation() throws {
        let present = uiStation()
        let t1 = try texts(AudioSettingsView().environmentObject(present))
        XCTAssertTrue(t1.contains("MacBook Air Microphone") && t1.contains("MacBook Air Speakers"), "\(t1)")
        XCTAssertFalse(t1.contains { $0.contains("(not connected)") }, "\(t1)")

        let missing = uiStation(cards: (["MacBook Air Microphone"], ["MacBook Air Speakers"]))
        let t2 = try texts(AudioSettingsView().environmentObject(missing))
        XCTAssertTrue(t2.contains("USB Audio Device (not connected)"), "\(t2)")
    }

    func testRigPanelOffersCustomBaudOnlyForUncommonRates() throws {
        let common = uiStation()
        common.settings.rigBaud = 115200
        XCTAssertFalse(try texts(RigSettings().environmentObject(common)).contains("Custom baud rate"))
        let odd = uiStation()
        odd.settings.rigBaud = 31250
        let labels = try RigSettings().environmentObject(odd).inspect()
            .findAll(ViewType.TextField.self).compactMap { try? $0.labelView().text().string() }
        XCTAssertTrue(labels.contains("Custom baud rate"), "\(labels)")
    }
}
