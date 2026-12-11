import XCTest
import SwiftUI
import AppKit
import ModemControlCore
@testable import ModemControlUI

/// Renders each panel offscreen into a PNG. CI uploads them (SCREENSHOT_DIR) so every change can be seen,
/// and each render is checked not to be blank.
@MainActor
final class ScreenshotTests: XCTestCase {
    func render<V: View>(_ view: V, size: CGSize) -> NSBitmapImageRep {
        _ = NSApplication.shared
        let dark = NSAppearance(named: .darkAqua)!
        // The app is used in dark mode. Force it at the SwiftUI level and on the AppKit view and window, since
        // AppKit-backed pieces (the tab view) otherwise draw light when rendered offscreen.
        // A window paints its own background; an offscreen render does not, so views with a transparent background
        // (the service header and log) would draw white text on a white canvas. Paint it here.
        let host = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .preferredColorScheme(.dark))
        host.appearance = dark
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = dark
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI run its first pass (onAppear loads the model and port lists) before drawing.
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        dark.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        return rep
    }

    /// A render with real content has many distinct colours; a blank or failed one has very few.
    func distinctColours(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        let w = rep.pixelsWide, h = rep.pixelsHigh
        for yi in 0..<24 {
            for xi in 0..<32 {
                guard let c = rep.colorAt(x: xi * (w - 1) / 31, y: yi * (h - 1) / 23)?.usingColorSpace(.sRGB) else { continue }
                let r = UInt32(c.redComponent * 15), g = UInt32(c.greenComponent * 15), b = UInt32(c.blueComponent * 15)
                seen.insert(r << 8 | g << 4 | b)
            }
        }
        return seen.count
    }

    func shoot<V: View>(_ name: String, _ view: V, size: CGSize = CGSize(width: 980, height: 660)) throws {
        let rep = render(view, size: size)
        XCTAssertGreaterThan(distinctColours(rep), 5, "\(name) rendered blank")
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func seeded() async throws -> Station {
        let st = uiStation(arguments: ["-c", "echo 'Starting HTTP service (http://localhost:8080)...'; echo 'Listening for incoming traffic on varafm...'; sleep 30"])
        st.settings.rigDevice = "/dev/cu.usbserial-1"
        st.settings.rigModel = 2031
        st.settings.rigBaud = 115200
        st.settings.direwolfV20Calls = "W4KIB-15"
        st.start(.pat)
        try await Task.sleep(nanoseconds: 500_000_000)
        st.refreshPresence()
        return st
    }

    // Whole windows. (Without a painted background the transparent detail pane rendered white with white text,
    // which looked like a tab view problem but was the missing window background: see render().)
    func testWholeWindowOnEachPanel() async throws {
        let st = try await seeded()
        try shoot("window-pat", ContentView(initial: .service(.pat)).environmentObject(st))
        try shoot("window-rig-control", ContentView(initial: .service(.rigctld)).environmentObject(st))
        try shoot("window-audio", ContentView(initial: .audio).environmentObject(st))
        try shoot("window-levels", ContentView(initial: .levels).environmentObject(st), size: CGSize(width: 980, height: 900))
        st.stopAll()
    }

    /// What the Log tab shows: the service header (status and Start/Stop) above its log.
    func testServiceHeaderAndLog() async throws {
        let st = try await seeded()
        for s: Service in [.pat, .rigctld, .direwolf] {
            let content = VStack(spacing: 0) {
                ServiceHeader(service: s)
                Divider()
                LogView(service: s)
            }.environmentObject(st)
            try shoot("log-\(s.rawValue)", content, size: CGSize(width: 760, height: 420))
        }
        st.stopAll()
    }

    func testServiceSettingsPanels() async throws {
        let st = try await seeded()
        for s: Service in [.direwolf, .vardefm, .mercury, .data2g, .rigctld, .pat] {
            let panel = Form { ServiceSettings(service: s) }.formStyle(.grouped).environmentObject(st)
            try shoot("settings-\(s.rawValue)", panel, size: CGSize(width: 760, height: 760))
        }
        st.stopAll()
    }

    func testSidebarWithStatesShown() async throws {
        let st = try await seeded()
        st.settings.rigDevice = "/dev/cu.gone"
        st.refreshPresence()
        try shoot("sidebar-states", SidebarView(selection: .constant(.service(.pat))).environmentObject(st),
                  size: CGSize(width: 260, height: 460))
        st.stopAll()
    }
}
