import SwiftUI

/// One source for the Settings badges and live application icon. Call apply
/// on launch and after changing OddotStyle.stored. No relaunch is needed.
@MainActor enum OddotStyleIconManager {
    private static var images: [OddotStyle: NSImage] = [:]

    static func previewImage(for style: OddotStyle) -> NSImage {
        if let cached = images[style] { return cached }
        let directory = style.palette.iconDirectory
        let urls = [
            Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: directory),
            Bundle.main.url(forResource: "Oddot-512", withExtension: "png", subdirectory: directory)
        ]
        let image = urls.compactMap { $0 }.lazy.compactMap { NSImage(contentsOf: $0) }
            .first { $0.isValid && !$0.representations.isEmpty } ?? render(style)
        images[style] = image
        return image
    }

    // A plain swiftc executable has no Resources directory. Render the same
    // mark at full resolution without depending on the current app appearance.
    private static func render(_ style: OddotStyle) -> NSImage {
        let ribbon = style.palette.artwork == .ribbon
        let content = ZStack {
            if ribbon {
                RoundedRectangle(cornerRadius: 108, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.24, green: 0.37, blue: 1),
                                                  Color(red: 0.32, green: 0.17, blue: 0.92),
                                                  Color(red: 0.06, green: 0.08, blue: 0.32)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            Prism(icon: true, styleOverride: style).padding(ribbon ? 46 : 0)
        }.frame(width: 512, height: 512).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.nsImage ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    /// Pass false when only the running process should change. Finder updates
    /// run in order so a rapid switch back cannot leave the earlier icon behind.
    static func apply(_ style: OddotStyle, persistSystemIcon: Bool = true) {
        let icon = previewImage(for: style)
        NSApplication.shared.applicationIconImage = icon
        #if !ODDOT_SANDBOX && !ODDOT_PREVIEW && !ODDOT_MEMORY_TEST
        let bundle = Bundle.main.bundleURL
        let environment = ProcessInfo.processInfo.environment
        guard persistSystemIcon, bundle.path.hasSuffix(".app"),
              !bundle.pathComponents.contains("AppTranslocation"),
              environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              environment["XCTestConfigurationFilePath"] == nil,
              environment["XCTestBundlePath"] == nil,
              environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
              NSClassFromString("XCTestCase") == nil else { return }

        // Give the worker its own representation. AppKit can still be drawing
        // the cached preview on the main thread.
        let copy = icon.copy() as? NSImage
        systemQueue.async {
            let files = FileManager.default
            guard let copy, files.isWritableFile(atPath: bundle.path),
                  let volume = try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
                  volume.volumeIsReadOnly == false else { return }
            let directory = style.palette.iconDirectory
            let bundled = Bundle.main.url(forResource: "Oddot", withExtension: "icns")
            let asset = Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: directory)
            let embedded = bundled.flatMap { base in
                asset.map { files.contentsEqual(atPath: base.path, andPath: $0.path) }
            } ?? false
            NSWorkspace.shared.setIcon(embedded ? nil : copy, forFile: bundle.path, options: [])
        }
        #endif
    }

    private static let systemQueue = DispatchQueue(label: "OddotStyle.systemIcon", qos: .utility)
}
