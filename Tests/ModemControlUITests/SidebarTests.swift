import XCTest
import SwiftUI
import ModemControlCore
@testable import ModemControlUI

/// The sidebar's rules, tested on the plain model the view draws from.
@MainActor
final class SidebarTests: XCTestCase {
    func row(_ sections: [SidebarSection], _ panel: Panel) -> SidebarRow? {
        sections.flatMap(\.rows).first { $0.panel == panel }
    }

    func testFourSectionsInOrder() {
        let s = Sidebar.sections(for: uiStation())
        XCTAssertEqual(s.map(\.title), ["Services", "Modems", "Rig Control", "Audio"])
        XCTAssertEqual(s[0].rows.map(\.title), ["Pat"])
        XCTAssertEqual(s[1].rows.map(\.title), ["Direwolf (packet)", "VardeFM", "Mercury (HF)", "Data2G (HF)"])
        XCTAssertEqual(s[2].rows.map(\.title), ["Rig Control (rigctld)"])
        XCTAssertEqual(s[3].rows.map(\.title), ["Sound card (all modems)", "Levels and test tones"])
    }

    func testRigctldIsNotListedUnderModems() {
        let modems = Sidebar.sections(for: uiStation())[1]
        XCTAssertFalse(modems.rows.contains { $0.panel == .service(.rigctld) })
    }

    func testEveryRowHasAnIconAndAllModemsShareOne() {
        let s = Sidebar.sections(for: uiStation())
        XCTAssertTrue(s.flatMap(\.rows).allSatisfy { !$0.symbol.isEmpty })
        XCTAssertEqual(Set(s[1].rows.map(\.symbol)), ["dot.radiowaves.left.and.right"])
    }

    func testServiceIconsFollowRunState() async throws {
        let st = uiStation()
        XCTAssertTrue(row(Sidebar.sections(for: st), .service(.pat))?.tint == Color.gray, "stopped is gray")
        st.start(.pat)
        XCTAssertTrue(row(Sidebar.sections(for: st), .service(.pat))?.tint == Color.green, "running is green")
        st.stopAll()
        try await Task.sleep(nanoseconds: 700_000_000)

        let bad = uiStation(executable: "/nonexistent/binary", arguments: [])
        bad.start(.pat)
        XCTAssertTrue(row(Sidebar.sections(for: bad), .service(.pat))?.tint == Color.red, "failed is red")
    }

    func testRigControlRowIsRedWhenItsPortIsMissing() {
        let st = uiStation(ports: [])
        st.settings.rigDevice = "/dev/cu.usbserial-gone"
        st.refreshPresence()
        let r = row(Sidebar.sections(for: st), .service(.rigctld))
        XCTAssertTrue(r?.tint == Color.red)
        XCTAssertEqual(r?.help.contains("not connected"), true)
    }

    func testRigControlRowIsDimmedAndNotRedWhenSwitchedOff() {
        let st = uiStation(ports: [])
        st.settings.rigDevice = "/dev/cu.usbserial-gone"
        st.setRigControlEnabled(false)
        let s = Sidebar.sections(for: st)
        let r = row(s, .service(.rigctld))
        XCTAssertEqual(r?.dimmed, true)
        XCTAssertTrue(r?.tint != Color.red, "a switched-off rig is not an error")
        XCTAssertEqual(r?.help, "Rig control is turned off")
        XCTAssertTrue(s[1].rows.allSatisfy { !$0.dimmed }, "modems are never dimmed")
    }

    func testSoundCardRowIsRedWhenTheSelectedCardIsMissing() {
        let st = uiStation(cards: (["MacBook Air Microphone"], ["MacBook Air Speakers"]))
        st.refreshPresence()
        let r = row(Sidebar.sections(for: st), .audio)
        XCTAssertTrue(r?.tint == Color.red)
        XCTAssertEqual(r?.help.contains("USB Audio Device"), true)
    }

    func testSoundCardRowIsNeutralWhenTheCardIsPresent() {
        let st = uiStation()
        st.refreshPresence()
        XCTAssertTrue(row(Sidebar.sections(for: st), .audio)?.tint != Color.red)
    }
}
