import MetalKit
import os
import SwiftUI

@main @MainActor struct StyleChecks {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let standalone = CommandLine.arguments.contains("--unbundled")
        try icons(output, standalone: standalone)
        if standalone { return }
        try palette()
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
        var images = Set<Data>()
        for style in OddotStyle.allCases {
            let url = Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: style.palette.iconDirectory)
            precondition((url == nil) == standalone, "Unexpected resource path for \(style)")
            let icon = OddotStyleIconManager.previewImage(for: style)
            precondition(icon.isValid && icon.size.width > 0 && !icon.representations.isEmpty)
            var rect = CGRect(x: 0, y: 0, width: 512, height: 512)
            guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            else { throw CocoaError(.fileReadCorruptFile) }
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
        let roles: [(Color, KeyPath<OddotStylePalette, OddotStylePalette.Pair>)] = [
            (Aizuri.paper, \.paper), (Aizuri.field, \.field), (Aizuri.surface, \.surface), (Aizuri.rail, \.rail),
            (Aizuri.well, \.well), (Aizuri.selected, \.selected), (Aizuri.gutter, \.gutter), (Aizuri.rule, \.rule),
            (Aizuri.outline, \.outline), (Aizuri.ink, \.ink), (Aizuri.secondary, \.secondary), (Aizuri.caption, \.caption),
            (Aizuri.accent, \.accent), (Aizuri.lake, \.lake), (Aizuri.slate, \.slate), (Aizuri.jade, \.jade),
            (Aizuri.moss, \.moss), (Aizuri.warning, \.warning), (Aizuri.danger, \.danger), (Aizuri.action, \.action),
            (Aizuri.onAction, \.onAction), (Aizuri.night, \.night), (Aizuri.daylight, \.daylight),
            (Aizuri.washi, \.washi), (Aizuri.pale, \.pale), (Aizuri.celadon, \.celadon),
            (Aizuri.azurite, \.azurite), (Aizuri.indigo, \.indigo), (Aizuri.seal, \.seal)
        ]
        // Retain AppKit colors across transitions, as an editor or sidebar does.
        let retained = roles.map { NSColor($0.0) }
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
            precondition(components(palette.paper.light) != components(palette.paper.dark))
            for name: NSAppearance.Name in [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
                let appearance = NSAppearance(named: name)!
                appearance.performAsCurrentDrawingAppearance {
                    for (index, role) in roles.enumerated() {
                        let expected = palette[keyPath: role.1].resolve(appearance)
                        precondition(components(retained[index]) == components(expected), "Wrong color for \(style) \(role.1) \(name)")
                    }
                    let base = palette.system.resolve(appearance)
                    let blended = base.blended(withFraction: 0.13, of: .controlAccentColor) ?? base
                    precondition(components(NSColor(Aizuri.system)) == components(blended))
                    for dark in [false, true] {
                        for (i, value) in [1, 20, 50, 100].enumerated() {
                            let color = Aizuri.heat(value, peak: 100, dark: dark)
                            precondition(components(NSColor(color)) == components(dark ? palette.heat[i].dark : palette.heat[i].light))
                        }
                        precondition(components(NSColor(Aizuri.heat(0, peak: 0, dark: dark))) == components(NSColor(Aizuri.well)))
                    }
                }
            }
        }
        precondition(changes.withLock { $0 } == Array(styles.dropFirst()) + [.aizuri])
        print("Style persistence, change notifications, \(roles.count) retained tokens, system accent and heat ramps passed")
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
