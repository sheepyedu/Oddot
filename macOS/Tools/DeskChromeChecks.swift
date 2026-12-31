import AppKit
import SwiftUI

private func fail(_ message: String, line: UInt = #line) -> Never {
    FileHandle.standardError.write(Data("DeskChromeChecks:\(line) \(message)\n".utf8))
    exit(1)
}

/// Local-window events only. No production profile, desktop input or network.
@main struct DeskChromeChecks: App {
    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { fail("Desk chrome checks timed out") }
    }

    var body: some Scene {
        Window("Desk chrome checks", id: "desk-chrome-checks") {
            DeskChromeFixture().modifier(DeskWindowChrome())
        }
        .defaultSize(width: 1210, height: 780)
        .windowStyle(.hiddenTitleBar)
    }
}

private struct DeskChromeFixture: View {
    @State private var collapsed = false
    @State private var dark = false
    @State private var lines = 100

    var body: some View {
        HStack(spacing: 0) {
            if !collapsed {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 43)
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(0..<lines, id: \.self) { index in
                                    Text(verbatim: "Row \(index)").frame(height: 40)
                                }
                            }.frame(maxWidth: .infinity)
                        }
                        .modifier(WorkScrollFollow(proxy: proxy, target: "end", revision: lines, en: true))
                    }
                }
                .frame(width: DeskSurface.defaultRailWidth)
            }
            VStack(spacing: 0) {
                Text("Chat").frame(maxWidth: .infinity).frame(height: TopBar.height)
                Spacer()
            }
        }
        .frame(minWidth: 1020, minHeight: 670)
        .preferredColorScheme(dark ? .dark : .light)
        .task { await check() }
    }

    @MainActor private func check() async {
        guard let window = NSApp.windows.first(where: { $0.title == "Desk chrome checks" }),
              let host = window.contentView else { fail("Missing fixture window") }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await wait { window.isKeyWindow && scroll(in: host) != nil }
        checkButtons(window, host)
        guard let view = scroll(in: host) else { fail("Missing scroll view") }
        guard !view.hasVerticalScroller, view.verticalScroller == nil else { fail("Duplicate native scroller") }
        let clip = view.contentView
        let track = view.convert(view.bounds, to: nil)
        guard abs(track.height + 43 - host.bounds.height) < 1 else { fail("Unexpected title inset") }
        @MainActor func send(_ type: NSEvent.EventType, _ y: CGFloat) {
            let point = NSPoint(x: track.maxX - OddotScrollerMetrics.hitWidth / 2, y: y)
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1), event.window === window
            else { fail("Invalid local mouse event") }
            window.sendEvent(event)
        }
        @MainActor func at(_ y: CGFloat) -> Bool { abs(clip.bounds.minY - y) < 1 }
        await wait { at(4000 - track.height) }
        lines += 1
        await wait { at(4040 - track.height) }
        clip.scroll(to: NSPoint(x: 0, y: 2300))
        view.reflectScrolledClipView(clip)
        await wait { at(2300) }
        lines += 1
        await wait { view.documentView?.bounds.height == 4080 }
        guard at(2300) else { fail("Streaming interrupted TextKit selection") }

        send(.leftMouseDown, track.maxY - 2)
        send(.leftMouseUp, track.maxY - 2)
        await wait { at(0) }
        let height = track.height
        send(.leftMouseDown, track.maxY - height * height / 4080 / 2)
        await wait { at(0) }
        send(.leftMouseDragged, track.midY)
        await wait { at((4080 - height) / 2) }
        lines = 200
        await wait { view.documentView?.bounds.height == 8000 }
        send(.leftMouseDragged, track.midY - 1)
        await wait { at((8000 - height) * 0.5 + 8000 / height) }
        lines = 280
        await wait { view.documentView?.bounds.height == 11200 }
        send(.leftMouseUp, track.midY - 1)
        await wait { at((11200 - height) * 0.5 + 11200 / height) }
        send(.leftMouseDown, track.minY + 8)
        send(.leftMouseUp, track.minY + 8)
        await wait { at(11200 - height) }
        lines += 1
        await wait { at(11240 - height) }
        print("PASS single scrollbar, drag, live resizing, release, TextKit scrolling and stream follow")

        dark = true
        await wait { window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        checkButtons(window, host)
        window.setContentSize(NSSize(width: 1020, height: 670))
        await wait { host.bounds.width == 1020 }
        checkButtons(window, host)
        collapsed = true
        await wait { scroll(in: host) == nil }
        checkButtons(window, host)
        print("PASS native window controls, no title gap, dark/light, narrow and collapsed")
        exit(0)
    }

    @MainActor private func wait(line: UInt = #line, _ ready: () -> Bool) async {
        try? await Task.sleep(for: .milliseconds(120))
        for _ in 0..<80 {
            if ready() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        fail("Fixture did not settle", line: line)
    }

    @MainActor private func scroll(in view: NSView) -> NSScrollView? {
        if let scroller = view as? NSScrollView { return scroller }
        for subview in view.subviews {
            if let match = scroll(in: subview) { return match }
        }
        return nil
    }

    @MainActor private func checkButtons(_ window: NSWindow, _ host: NSView) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type),
                  !button.isHiddenOrHasHiddenAncestor, button.isEnabled else { fail("Missing window button") }
            let rect = button.convert(button.bounds, to: nil)
            guard rect.minY > host.bounds.height - 43, rect.maxX < 100 else { fail("Misplaced window button") }
        }
    }
}
