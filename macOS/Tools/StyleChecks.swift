import MetalKit
import os
import SwiftUI

#if ODDOT_LIVE_STYLE_PROBE
@MainActor private final class ProbeStore: ObservableObject {
    @Published var visualStyle = OddotStyle.stored {
        didSet {
            OddotStyle.stored = visualStyle
            for window in NSApp.windows {
                window.viewsNeedDisplay = true
                window.contentView?.needsDisplay = true
                window.displayIfNeeded()
            }
        }
    }
}

private struct RailProbe: View {
    @EnvironmentObject var app: ProbeStore
    var body: some View {
        let _ = app.visualStyle
        Color.clear.background { Aizuri.rail }
    }
}

private struct ButtonProbe: View {
    var body: some View {
        Button(action: {}) { Color.clear.frame(width: 20, height: 12) }.buttonStyle(SheetPrimary())
    }
}

private struct PaintProbe: View {
    @ObservedObject var app: ProbeStore
    var body: some View {
        HStack(spacing: 0) {
            DeskBackground().frame(width: 50)
            RailProbe().frame(width: 50)
            ButtonProbe().frame(width: 50)
            Rectangle().fill(Tone.blue.color).frame(width: 50)
        }
        .frame(width: 200, height: 50)
        .environmentObject(app).environment(\.oddotStyle, app.visualStyle).environment(\.colorScheme, .light)
    }
}

@main @MainActor struct LiveStyleProbe {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        OddotStyle.stored = .aizuri
        let store = ProbeStore()
        let host = NSHostingView(rootView: PaintProbe(app: store))
        let window = NSWindow(contentRect: NSRect(x: -8000, y: -8000, width: 200, height: 50),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        func sample() -> [String] {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            return (0..<4).map { index in
                let color = rep.colorAt(x: rep.pixelsWide * (index * 2 + 1) / 8, y: rep.pixelsHigh / 2)!
                    .usingColorSpace(.sRGB)!
                precondition(color.alphaComponent > 0.99)
                return [color.redComponent, color.greenComponent, color.blueComponent]
                    .map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
            }
        }
        let original = sample()
        store.visualStyle = .flow
        let flow = sample()
        store.visualStyle = .aizuri
        let restored = sample()
        precondition(zip(original, flow).allSatisfy { $0 != $1 } && restored == original,
                     "Stale live pixels: \(original) -> \(flow) -> \(restored)")
        print("PASS single-window desk, rail, button and Tone.blue RGB:", original, "->", flow, "->", restored)
    }
}
#else
@main @MainActor struct StyleChecks {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let standalone = CommandLine.arguments.contains("--unbundled")
        try icons(output, standalone: standalone)
        if standalone { return }
        try palette()
        try liveRepaint()
        try signedIcon()
        try selection()
        try shaders(output)
        for style in OddotStyle.allCases {
            OddotStyle.stored = style
            let dir = output.appendingPathComponent(style.rawValue)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try SkyChecks.run(dir)
            for dark in [false, true] {
                try settings(dir, style: style, dark: dark, english: true)
                try settings(dir, style: style, dark: dark, english: false)
                try illustrations(dir, style: style, dark: dark)
            }
        }
        print("Settings and illustrations passed for both appearances and languages")
    }

    static func save(_ image: CGImage, at url: URL) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: url)
    }

    static func icons(_ out: URL, standalone: Bool) throws {
        func checkMargins(_ cg: CGImage) {
            let bitmap = NSBitmapImageRep(cgImage: cg)
            let side = cg.width
            precondition(side == cg.height)
            let expected = CGFloat(side) * 90 / 1024
            for vertical in [false, true] {
                let span = (0..<side).filter { index in
                    let pixel = bitmap.colorAt(x: vertical ? side / 2 : index, y: vertical ? index : side / 2)
                    return (pixel?.alphaComponent ?? 0) > 0.5
                }
                guard let first = span.first, let last = span.last else { preconditionFailure("Empty icon") }
                for edge in [first, side - 1 - last] {
                    precondition(abs(CGFloat(edge) - expected) <= 1, "Incorrect Dock inset at \(side) px")
                }
            }
        }
        var images = Set<Data>()
        for style in OddotStyle.allCases {
            let url = Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: style.palette.iconDirectory)
            precondition((url == nil) == standalone, "Unexpected resource path for \(style)")
            if let url {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw CocoaError(.fileReadCorruptFile) }
                var sizes = Set<Int>()
                for index in 0..<CGImageSourceGetCount(source) {
                    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw CocoaError(.fileReadCorruptFile) }
                    checkMargins(image)
                    sizes.insert(image.width)
                }
                precondition(sizes == [16, 32, 64, 128, 256, 512, 1024])
            }
            let icon = OddotStyleIconManager.previewImage(for: style)
            precondition(icon.isValid && icon.size.width > 0 && !icon.representations.isEmpty)
            var rect = CGRect(x: 0, y: 0, width: 512, height: 512)
            guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            checkMargins(cg)
            let pixels = NSBitmapImageRep(cgImage: cg)
            var colors = Set<String>()
            for y in 1..<16 {
                for x in 1..<16 {
                    if let color = pixels.colorAt(x: x * cg.width / 16, y: y * cg.height / 16), color.alphaComponent > 0.5 {
                        colors.insert(color.description)
                    }
                }
            }
            precondition(colors.count >= 5, "Empty or flat \(style) icon")
            images.insert(cg.dataProvider!.data! as Data)
            try save(cg, at: out.appendingPathComponent("\(style.rawValue)-\(standalone ? "fallback" : "bundle").png"))
            OddotStyleIconManager.apply(style, persistSystemIcon: false)
            precondition(NSApp.applicationIconImage?.isValid == true)
        }
        precondition(images.count == OddotStyle.allCases.count)
        print("Distinct \(standalone ? "rendered fallback" : "bundled") icons passed, including the live application icon")
    }

    static func components(_ color: NSColor) -> [Int] {
        let rgb = color.usingColorSpace(.sRGB)!
        return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
            .map { Int(($0 * 255).rounded()) }
    }

    static func palette() throws {
        UserDefaults.standard.set("unknown-style", forKey: OddotStyle.storageKey)
        precondition(OddotStyle.active == .aizuri)
        var roles: [(Color, KeyPath<OddotStylePalette, OddotStylePalette.Pair>)] { [
            (Aizuri.paper, \.paper), (Aizuri.field, \.field), (Aizuri.surface, \.surface), (Aizuri.rail, \.rail),
            (Aizuri.well, \.well), (Aizuri.selected, \.selected), (Aizuri.gutter, \.gutter), (Aizuri.rule, \.rule),
            (Aizuri.outline, \.outline), (Aizuri.ink, \.ink), (Aizuri.secondary, \.secondary), (Aizuri.caption, \.caption),
            (Aizuri.accent, \.accent), (Aizuri.lake, \.lake), (Aizuri.slate, \.slate), (Aizuri.jade, \.jade),
            (Aizuri.moss, \.moss), (Aizuri.warning, \.warning), (Aizuri.danger, \.danger), (Aizuri.action, \.action),
            (Aizuri.onAction, \.onAction), (Aizuri.night, \.night), (Aizuri.daylight, \.daylight),
            (Aizuri.washi, \.washi), (Aizuri.pale, \.pale), (Aizuri.celadon, \.celadon),
            (Aizuri.azurite, \.azurite), (Aizuri.indigo, \.indigo), (Aizuri.seal, \.seal)
        ] }
        let original = roles.map(\.0)
        let changes = OSAllocatedUnfairLock(initialState: [OddotStyle]())
        let observer = NotificationCenter.default.addObserver(forName: OddotStyle.didChange, object: nil, queue: nil) { note in
            if let style = note.object as? OddotStyle { changes.withLock { $0.append(style) } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let styles = OddotStyle.allCases
        for english in [false, true] {
            precondition(Set(styles.map { $0.title(english) }).count == styles.count)
            precondition(styles.allSatisfy { !$0.title(english).isEmpty && !$0.subtitle(english).isEmpty })
        }
        for dark in [false, true] {
            let papers = Set(styles.map { components(dark ? $0.palette.paper.dark : $0.palette.paper.light) })
            precondition(papers.count == styles.count)
        }
        for style in styles + [.aizuri] {
            OddotStyle.stored = style
            OddotStyle.stored = style
            precondition(OddotStyle.stored == style && OddotStyle.active == style)
            precondition(UserDefaults.standard.string(forKey: OddotStyle.storageKey) == style.rawValue)
            let palette = style.palette
            let corners = [CGFloat(6), 10, 13].map(style.surfaceRadius)
            precondition(corners == (style == .flow ? [11, 14, 18] : [6, 10, 13]))
            let active = roles
            precondition(active.map(\.0) == roles.map(\.0))
            precondition(zip(original, active).allSatisfy { ($0 == $1.0) == (style == .aizuri) })
            let retained = active.map { NSColor($0.0) }
            precondition(components(palette.paper.light) != components(palette.paper.dark))
            for name: NSAppearance.Name in [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
                let appearance = NSAppearance(named: name)!
                appearance.performAsCurrentDrawingAppearance {
                    for (index, role) in active.enumerated() {
                        let expected = palette[keyPath: role.1].resolve(appearance)
                        precondition(components(retained[index]) == components(expected), "Wrong color for \(style) \(role.1) \(name)")
                    }
                    for tone in Tone.allCases {
                        let rgb = NSColor(style.nativeTint(tone.color)).usingColorSpace(.sRGB)!
                        func channel(_ x: CGFloat) -> CGFloat {
                            x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
                        }
                        let light = 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent)
                            + 0.0722 * channel(rgb.blueComponent)
                        precondition(1.05 / (light + 0.05) >= 4.5, "White label contrast \(style) \(tone) \(name)")
                    }
                    let base = palette.system.resolve(appearance)
                    let blended = base.blended(withFraction: 0.13, of: .controlAccentColor) ?? base
                    precondition(components(NSColor(Aizuri.system)) == components(blended))
                    for dark in [false, true] {
                        for (i, value) in [1, 20, 50, 100].enumerated() {
                            let color = Aizuri.heat(value, peak: 100, dark: dark)
                            precondition(components(NSColor(color)) == components(palette.heat[i].resolve(appearance)))
                        }
                        precondition(components(NSColor(Aizuri.heat(0, peak: 0, dark: dark))) == components(NSColor(Aizuri.well)))
                    }
                }
            }
        }
        precondition(changes.withLock { $0 } == Array(styles.dropFirst()) + [.aizuri])
        print("Style persistence, change notifications, \(roles.count) style-specific tokens, control geometry, white label contrast, system accent and heat ramps passed")
    }

    // check-styles.sh's isolated module only extracts Appearance and
    // MemoryCategory. Compile the small live test with the real Tone enum
    // rather than duplicating the store's accent mapping in the test.
    static func liveRepaint() throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let process = Process()
        process.environment = ProcessInfo.processInfo.environment.merging(["TMPDIR": scratch.path + "/"]) { _, new in new }
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-ec", #"""
        export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
        { echo 'import SwiftUI'; sed -n '/^enum Tone:/,/^}/p' Oddot/OddotStore.swift; } > "$TMPDIR/Tone.swift"
        xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
            -warnings-as-errors -D ODDOT_LIVE_STYLE_PROBE Oddot/{OddotStyle,Orb,SheetDesign}.swift \
            Tools/StyleChecks.swift "$TMPDIR/Tone.swift" -o "$TMPDIR/LiveStyleProbe"
        "$TMPDIR/LiveStyleProbe"
        """#]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0, "Single-window repaint test failed")
    }

    static func signedIcon() throws {
        let fm = FileManager.default
        let app = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString + ".app")
        let contents = app.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/StyleProbe")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: app) }
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let info = ["CFBundleIdentifier": "local.oddot.style-probe", "CFBundleExecutable": "StyleProbe",
                    "CFBundlePackageType": "APPL", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let resources = contents.appendingPathComponent("Resources")
        try fm.createDirectory(at: resources, withIntermediateDirectories: false)
        let embedded = Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: "Styles/Aizuri")!
        try fm.copyItem(at: embedded, to: resources.appendingPathComponent("Oddot.icns"))
        try fm.copyItem(at: embedded.deletingLastPathComponent().deletingLastPathComponent(),
                        to: resources.appendingPathComponent("Styles"))
        func codesign(_ arguments: [String]) throws -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            process.arguments = arguments + [app.path]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        let strict = ["--verify", "--deep", "--strict"]
        let sign = try codesign(["--force", "--sign", "-"])
        let before = try codesign(strict)
        precondition(sign.0 == 0 && before.0 == 0, sign.1 + before.1)
        typealias Manager = OddotStyleIconManager
        let readOnly = fm.temporaryDirectory.appendingPathComponent("AppTranslocation").appendingPathComponent(app.lastPathComponent)
        precondition(Manager.updateSystemIcon(.flow, at: readOnly) == .unavailable)
        precondition(Manager.updateSystemIcon(.flow, at: app) == nil)
        precondition(UserDefaults.standard.string(forKey: Manager.managedSystemIconKey) == OddotStyle.flow.rawValue)
        precondition(Manager.hasManagedCustomIcon(at: app))
        // Resource-map bookkeeping changes on each Finder write. Compare
        // the entire embedded ICNS payload, including every representation.
        let original = Manager.customIconData(at: app)!
        let raw = try codesign(strict)
        precondition(raw.0 != 0 && raw.1.contains("resource fork"), raw.1)
        let verified = try Manager.withCustomIconStripped(at: app) { try codesign(strict) }
        precondition(verified.0 == 0, verified.1)
        let restored = Manager.customIconData(at: app)
        precondition(restored == original && Manager.hasManagedCustomIcon(at: app))
        do {
            try Manager.withCustomIconStripped(at: app) { throw CancellationError() }
            preconditionFailure("Expected cancellation")
        } catch is CancellationError {}
        let cancelled = Manager.customIconData(at: app)
        precondition(cancelled == original)
        precondition(Manager.updateSystemIcon(.aizuri, at: app) == nil)
        let cleared = try codesign(strict)
        precondition(cleared.0 == 0 && !Manager.hasManagedCustomIcon(at: app))
        precondition(Manager.updateSystemIcon(.flow, at: app) == nil)
        precondition(NSWorkspace.shared.setIcon(nil, forFile: app.path, options: []))
        precondition(Manager.updateSystemIcon(.flow, at: app) == nil && Manager.hasManagedCustomIcon(at: app))
        let unexpected = resources.appendingPathComponent("unexpected.txt")
        try Data("fixture".utf8).write(to: unexpected)
        let tampered = try Manager.withCustomIconStripped(at: app) { try codesign(strict) }
        precondition(tampered.0 != 0 && Manager.customIconData(at: app) == original)
        try fm.removeItem(at: unexpected)
        let userIcon = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)!
        precondition(NSWorkspace.shared.setIcon(userIcon, forFile: app.path, options: []))
        let userData = Manager.customIconData(at: app)
        precondition(!Manager.hasManagedCustomIcon(at: app))
        precondition(Manager.updateSystemIcon(.flow, at: app) == .customIcon)
        precondition(Manager.customIconData(at: app) == userData)
        // Finder may re-encode hand-drawn icons on a second setIcon. Verify
        // migration into a fresh bundle retains the exact original ICNS bytes.
        let painted = NSImage(size: NSSize(width: 128, height: 128))
        painted.lockFocus()
        NSColor.systemPurple.setFill()
        NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 124, height: 124), xRadius: 25, yRadius: 25).fill()
        userIcon.draw(in: NSRect(x: 20, y: 20, width: 88, height: 88))
        painted.unlockFocus()
        precondition(NSWorkspace.shared.setIcon(painted, forFile: app.path, options: []))
        let handDrawn = Manager.customIconData(at: app)!
        let candidate = app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".app")
        try fm.createDirectory(at: candidate, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: candidate) }
        try Manager.restoreCustomIcon(handDrawn, at: candidate)
        precondition(Manager.customIconData(at: candidate) == handDrawn && Manager.customIconData(at: app) == handDrawn)
        do {
            try Manager.restoreCustomIcon(original, at: candidate)
            preconditionFailure("An existing user icon was overwritten")
        } catch {}
        precondition(Manager.customIconData(at: candidate) == handDrawn)
        print("PASS signed Finder icon: raw strict rejected, guarded strict passed, Flow restored on success/cancel/failure, Aizuri cleared, launch repaired, manual icon preserved")
    }

    /// Exercise the buttons in a private hosting view, with no global events
    /// or Accessibility permission. Both buttons must fit in a single row.
    static func selection() throws {
        var choice = OddotStyle.aizuri
        var callbacks = [OddotStyle]()
        let binding = Binding(get: { choice }, set: { choice = $0 })
        let view = StyleSettingsView(selection: binding, appearance: .system, english: false) {
            callbacks.append($0)
        }
        let host = NSHostingView(rootView: view.frame(width: 532))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 532, height: 270),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        for style in [OddotStyle.flow, .flow, .aizuri] {
            let x = host.bounds.width * (style == .flow ? 0.75 : 0.25)
            let point = host.convert(.init(x: x, y: host.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil,
                                                      eventNumber: 1, clickCount: 1, pressure: 1),
                      event.window === window else { throw CocoaError(.featureUnsupported) }
                window.sendEvent(event)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.04))
            precondition(choice == style, "Settings did not select \(style)")
        }
        precondition(callbacks == [.flow, .aizuri])
        print("Native Settings buttons changed the binding and called onSelect exactly once per selection")
    }

    static func shaders(_ out: URL) throws {
        try checkAurora(out)
        let gpu = try AuroraGPU()
        let styles = OddotStyle.allCases
        precondition(Set(styles.map { $0.palette.shader }).count == styles.count)
        let width = 720, height = 480
        let size = CGSize(width: width, height: height)
        let spec = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        spec.storageMode = .shared
        spec.usage = .renderTarget
        let texture = gpu.device.makeTexture(descriptor: spec)!
        let surface = AuroraSurface(gpu)
        for dark in [false, true] {
            var frames = Set<Data>()
            for style in styles {
                surface.configure(dark: dark, active: false, reduced: true, editing: false, count: 0, dreaming: false, style: style)
                precondition(surface.style == style)
                var samples = Set<Data>()
                for (time, focus, dream) in [(1.0, 0.0, false), (3, 0, false), (3, 1, false), (3, 0, true)] {
                    let frame = AuroraFrame(size: size, time: time, dark: dark, focus: focus, typing: 0.4, dreaming: dream)
                    let command = gpu.queue.makeCommandBuffer()!
                    gpu.draw(to: texture, frame: frame, style: style, on: command)
                    command.commit()
                    command.waitUntilCompleted()
                    if let error = command.error { throw error }
                    precondition(command.status == .completed)
                    var pixels = [UInt32](repeating: 0, count: width * height)
                    texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                    precondition(Set(pixels).count > 100 && pixels.allSatisfy { $0 >> 24 == 255 }, "Blank or transparent Metal output")
                    let data = pixels.withUnsafeBytes { Data($0) }
                    samples.insert(data)
                    if focus == 1 {
                        let paper = components(dark ? style.palette.paper.dark : style.palette.paper.light)
                        precondition([Int(data[2]), Int(data[1]), Int(data[0]), Int(data[3])] == paper)
                    } else if time == 1 {
                        frames.insert(data)
                        OddotStyle.stored = style
                        let snapshot = try gpu.snapshot(size, frame)
                        precondition(snapshot.dataProvider!.data! as Data == data, "Default style differs from explicit pipeline")
                        try save(snapshot, at: out.appendingPathComponent("\(style.rawValue)-\(dark ? "dark" : "light").png"))
                    }
                }
                precondition(samples.count == 4)
                print("\(gpu.device.name) rendered \(style.palette.shader.rawValue) \(dark ? "dark" : "light") idle, moving, folded and Dream")
            }
            precondition(frames.count == styles.count)
        }
    }

    static func settings(_ dir: URL, style: OddotStyle, dark: Bool, english: Bool) throws {
        let width: CGFloat = english ? 644 : 578
        let content = StyleSettingsView(selection: .constant(style), appearance: dark ? .dark : .light, english: english)
            .padding(.horizontal, 23).padding(.vertical, 8).frame(width: width)
            .sheetTint().environment(\.oddotStyle, style).environment(\.colorScheme, dark ? .dark : .light)
        let render = ImageRenderer(content: content)
        render.scale = 2
        guard let image = render.cgImage else { throw CocoaError(.fileWriteUnknown) }
        precondition(image.width == Int(width * 2) && (460...580).contains(image.height), "Settings cards wrapped or collapsed")
        try save(image, at: dir.appendingPathComponent("settings-\(english ? "en" : "zh")-\(dark ? "dark" : "light").png"))
    }

    static func illustrations(_ dir: URL, style: OddotStyle, dark: Bool) throws {
        let art = VStack(spacing: 12) {
            HStack(spacing: 24) {
                MemoryIllustration(category: nil)
                BriefingListArt()
                BriefingInboxArt()
            }
            BriefingAction(label: "Preview", running: false) {}
            HStack(spacing: 24) {
                ForEach(MemoryCategory.allCases) { category in
                    MemoryMotif(type: category).frame(width: 64, height: 64)
                }
                Prism().frame(width: 64, height: 64)
            }
        }
        .padding(20).background(Aizuri.paper)
        .environment(\.oddotStyle, style).environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: art)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        try save(image, at: dir.appendingPathComponent("art-\(dark ? "dark" : "light").png"))
    }
}
#endif
