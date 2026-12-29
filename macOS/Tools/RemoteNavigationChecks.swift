import AppKit
import Combine
import SQLite3
import SwiftUI

/// Dispatch clicks only to this fixture's own invisible windows. The background
/// probes have no actions and do not participate in hit testing.
@main @MainActor enum RemoteNavigationChecks {
    enum Failure: Error { case failed(String) }

    static func main() {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        let env = ProcessInfo.processInfo.environment
        let outside = home.deletingLastPathComponent().appendingPathComponent("outside")
        guard CommandLine.arguments.count == 2, ["zh", "en"].contains(CommandLine.arguments[1]),
              home.lastPathComponent == "profile", home.path == env["HOME"], home.path == env["CFFIXED_USER_HOME"],
              fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path,
              open(outside.path, O_RDONLY) == -1, errno == EPERM || errno == EACCES
        else { print("FAIL missing isolated profile or sandbox"); exit(1) }

        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        _ = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            if let w = note.object as? NSWindow, w.alphaValue != 0 {
                w.alphaValue = 0
                w.ignoresMouseEvents = true
            }
        }
        Task { @MainActor in
            do {
                try await run(english: CommandLine.arguments[1] == "en")
                exit(0)
            } catch {
                print("FAIL remote navigation", error)
                exit(1)
            }
        }
        application.run()
    }

    private static func require(_ ok: Bool, _ name: String) throws {
        guard ok else { throw Failure.failed(name) }
        print("PASS", name)
        fflush(stdout)
    }

    private static func wait(_ name: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(7)
        while !ready() {
            guard ContinuousClock.now < deadline else {
                for window in NSApp.windows where window.isVisible {
                    print("Mounted targets", targets(window).compactMap { $0.identifier?.rawValue })
                }
                throw Failure.failed("Timed out: " + name)
            }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    private static func targets(_ window: NSWindow) -> [NavigationTarget] {
        guard let content = window.contentView else { return [] }
        content.layoutSubtreeIfNeeded()
        var nodes = [NavigationTarget]()
        func visit(_ view: NSView) {
            guard !view.isHidden else { return }
            if let target = view as? NavigationTarget, !target.bounds.isEmpty { nodes.append(target) }
            for child in view.subviews { visit(child) }
        }
        visit(content)
        return nodes
    }

    private static func target(_ id: String, in window: NSWindow) -> NavigationTarget? {
        targets(window).first { $0.identifier?.rawValue == id }
    }

    private static func press(_ window: NSWindow, id: String) async throws {
        var lastFrame = NSRect.zero
        var since = ContinuousClock.now
        try await wait(id) {
            guard window.isVisible, let marker = target(id, in: window) else { return false }
            let frame = marker.convert(marker.bounds, to: nil)
            if lastFrame != frame {
                lastFrame = frame
                since = .now
            }
            return since.duration(to: .now) >= .milliseconds(350)
        }
        guard !NSApp.isActive, window.alphaValue == 0, window.windowNumber > 0,
              let content = window.contentView, let marker = target(id, in: window), marker.window === window
        else { throw Failure.failed("Missing isolated target " + id) }
        // The first-use tip points to the segmented control above the list and
        // may cover the middle of its first row. Use the open button's trailing edge.
        let x = id.hasPrefix("connectors.open.") ? marker.bounds.maxX - 18 : marker.bounds.midX
        let point = marker.convert(CGPoint(x: x, y: marker.bounds.midY), to: nil)
        let local = content.convert(point, from: nil)
        guard content.bounds.contains(local), marker.visibleRect.contains(marker.convert(point, from: nil)) else {
            throw Failure.failed("Target outside visible area: " + id)
        }
        func event(_ kind: NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1), event.window === window
            else { throw Failure.failed("Invalid event for " + id) }
            return event
        }
        let down = try event(.leftMouseDown)
        let up = try event(.leftMouseUp)
        // Native buttons can synchronously track mouse-up during mouse-down.
        var hit = content.hitTest(content.convert(local, to: content.superview))
        while let view = hit, !(view is NSControl) { hit = view.superview }
        if hit != nil { NSApp.postEvent(up, atStart: true) }
        window.sendEvent(down)
        if hit == nil { window.sendEvent(up) }
        print("Clicked", id)
        fflush(stdout)
    }

    private static func seed() throws -> RemoteServerProfile {
        var host = RemoteServerProfile(id: UUID().uuidString)
        host.label = "Fixture Server"
        host.hostname = "fixture.invalid"
        host.sshEnabled = false
        host.codexDataDir = "/configured/team/active-codex"
        host.defaultWorkDir = "/workspace/project-only"
        host.resolvedCodexHome = "/stale/old-codex-home"
        let folder = OddotEdition.appSupportURL.appendingPathComponent("codex-remote")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = RemoteHostStore.shared
        try require(store.profiles.isEmpty && store.save(host), "Isolated host with divergent configured and resolved folders")
        var db: OpaquePointer?
        defer { if let db { sqlite3_close(db) } }
        let sql = """
        CREATE TABLE servers(server_id TEXT PRIMARY KEY, enabled INTEGER, last_ok TEXT, last_error TEXT,
                             codex_dir TEXT, resolved_dir TEXT);
        INSERT INTO servers VALUES('\(host.id)',1,'2026-12-27T12:00:00Z',NULL,'/prior/config','/prior/resolved');
        """
        try require(sqlite3_open(folder.appendingPathComponent("store.sqlite3").path, &db) == SQLITE_OK &&
                    sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "Synthetic receipt uses the previous configuration")
        return host
    }

    private static func run(english: Bool) async throws {
        print("Testing", OddotEdition.current.rawValue, english ? "English" : "Chinese with first-use guide")
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: "oddot.profile.github.disabled")
        defaults.set(english ? "finished" : "available", forKey: "oddot.tour.connectors.v1")
        SystemPermissionStatus.shared = SystemPermissionStatus(probe: {
            .init(notifications: false, disk: .denied, calendar: false, accessibility: false)
        })
        let host = try seed()
        let root = OddotEdition.appSupportURL
        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"), sidebarDefaults: defaults)
        let library = MemoryStore(folder: root.appendingPathComponent("memory"))
        app.english = english
        app.firstDream = DreamSetup(stage: .selecting)
        app.section = .connectors
        let hub = ConnectorHub.shared
        await hub.refreshAndWait()
        let remote = hub.items.first { $0.id == "codex-remote" }
        try require(remote?.enabled == true && remote?.remoteCodexServers[host.id]?.directory == "/prior/config",
                    "Remote Codex is active and the stale receipt was loaded")

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1210, height: 780),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentView = nil }
        let content = RootDesk().environmentObject(app).environmentObject(library)
            .environment(\.locale, app.locale).environment(\.oddotStyle, app.visualStyle)
        window.contentView = NSHostingView(rootView: content)
        var settingsEvents = [Bool]()
        let observer = app.$showSettings.removeDuplicates().dropFirst().sink { settingsEvents.append($0) }
        defer { observer.cancel() }
        window.orderFrontRegardless()
        if !english {
            try await wait("first-use connector tour") { app.tour.step == .available }
        }

        let manage = "codexRemote.manageServers"
        let folderID = "codexRemote.directory." + host.id
        func openDetail() async throws -> NSWindow {
            try await press(window, id: "connectors.open.codex-remote")
            try await wait("Remote Codex detail") {
                guard let sheet = window.attachedSheet else { return false }
                return target(manage, in: sheet) != nil
            }
            guard let sheet = window.attachedSheet else { throw Failure.failed("missing detail sheet") }
            try await wait("configured directory label") {
                target(folderID, in: sheet) != nil && target("folder.text", in: sheet)?.value?.contains(host.codexDataDir) == true
            }
            let visible = targets(sheet).compactMap(\.value).joined(separator: "\n")
            try require(!visible.contains(host.resolvedCodexHome!) && !visible.contains("/prior/resolved")
                        && !visible.contains("/prior/config") && !visible.contains(host.defaultWorkDir),
                        "Configured sync folder shown without stale server, receipt or Work paths")
            return sheet
        }
        func assertClosed(_ name: String) async throws {
            try await wait(name) { window.attachedSheet == nil && !app.showSettings }
            // Keep observing past the next tour eligibility check and any queued sheet handoff.
            let until = ContinuousClock.now + .seconds(1)
            while ContinuousClock.now < until {
                guard window.attachedSheet == nil, !app.showSettings, !RemoteHostStore.shared.openSettings,
                      !RemoteHostStore.shared.addOnOpen, settingsEvents == [true, false]
                else { throw Failure.failed(name + " reopened a sheet") }
                try await Task.sleep(for: .milliseconds(30))
            }
            try require(app.section == .connectors && hub.busyID == nil, name)
        }

        let details = try await openDetail()
        try require(settingsEvents.isEmpty, "Opening details alone leaves Settings closed")
        try await press(details, id: manage)
        try await wait("direct Remote Servers settings without Done") {
            guard app.showSettings, let settings = window.attachedSheet, settings.attachedSheet == nil else { return false }
            return target(manage, in: settings) == nil && target("settings.remote", in: settings) != nil
                && target("settings.host", in: settings)?.value == host.label
        }
        try require(settingsEvents == [true] && !RemoteHostStore.shared.openSettings && !RemoteHostStore.shared.addOnOpen,
                    "One click opened the Remote Servers page, without an add-server sheet")
        guard let settings = window.attachedSheet else { throw Failure.failed("missing Settings") }
        try await press(settings, id: "settings.done")
        try await assertClosed("Closing Settings returns to Connectors without reopening")
        let second = try await openDetail()
        try await press(second, id: "connector.done")
        try await assertClosed("Ordinary Done closes the connector without opening Settings")
        if !english {
            try require(app.tour.pending(.connectors) == .available, "The first-use guide kept its pending step")
        }
        try require(RemoteHostStore.shared.profiles == [host], "Navigation did not modify the server profile")
    }
}
