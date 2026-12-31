import SwiftUI
import Darwin

/// One source for the Settings badges and live application icon. Call apply
/// on launch and after changing OddotStyle.stored. No relaunch is needed.
@MainActor final class OddotStyleIconManager: ObservableObject {
    static let shared = OddotStyleIconManager()
    nonisolated static let managedSystemIconKey = "oddot.managedSystemIconStyle.v1"
    enum Notice { case unavailable, customIcon }
    @Published private(set) var systemIconNotice: Notice?
    private static var request = 0
    private init() {}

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
        }
        .padding(512 * AizuriPlate.macIconInset / AizuriPlate.side)
        .frame(width: 512, height: 512).environment(\.colorScheme, .light)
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
        guard persistSystemIcon else { return }
        let bundle = Bundle.main.bundleURL
        let environment = ProcessInfo.processInfo.environment
        guard bundle.pathExtension == "app",
              environment["XCTestConfigurationFilePath"] == nil,
              environment["XCTestBundlePath"] == nil,
              environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1",
              NSClassFromString("XCTestCase") == nil else { return }

        request &+= 1
        let ticket = request
        systemQueue.async {
            let notice = updateSystemIcon(style, at: bundle)
            DispatchQueue.main.async {
                if ticket == request { shared.systemIconNotice = notice }
            }
        }
        #endif
    }

    private static let systemQueue = DispatchQueue(label: "OddotStyle.systemIcon", qos: .utility)
    private enum IconError: Error { case unavailable }

    // Finder stores an ICNS resource on a zero-length, invisible file. Read
    // just this resource, never a linked file or an arbitrary user image.
    nonisolated static func customIconData(at bundle: URL) -> Data? {
        let path = bundle.appendingPathComponent("Icon\r").path
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == 0, info.st_nlink == 1 else { return nil }
        let size = getxattr(path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
        guard size >= 32, size <= 8 * 1024 * 1024 else { return nil }
        var fork = Data(count: size)
        let read = fork.withUnsafeMutableBytes {
            getxattr(path, "com.apple.ResourceFork", $0.baseAddress, size, 0, XATTR_NOFOLLOW)
        }
        guard read == size else { return nil }
        func integer(_ offset: Int) -> Int {
            fork[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
        }
        let offset = integer(0), length = integer(8)
        guard offset >= 16, length >= 12, offset + length <= size,
              integer(offset) == length - 4, integer(offset + 4) == 0x69636e73,
              integer(offset + 8) == length - 4 else { return nil }
        return fork.subdata(in: (offset + 4)..<(offset + length))
    }

    private nonisolated static func asset(_ style: OddotStyle) -> URL? {
        Bundle.main.url(forResource: "Oddot", withExtension: "icns", subdirectory: style.palette.iconDirectory)
    }

    // Finder may reorder representations and omit iconutil's "info"
    // metadata. Match the complete set of image chunks, including old
    // installations that predate the managed-style preference.
    private nonisolated static func representations(_ bytes: Data) -> [UInt32: Data]? {
        func integer(_ offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        guard bytes.count >= 8, integer(0) == 0x69636e73, integer(4) == bytes.count else { return nil }
        var start = 8
        var icons = [UInt32: Data]()
        while start < bytes.count {
            guard bytes.count - start >= 8 else { return nil }
            let type = integer(start), length = Int(integer(start + 4))
            guard length > 8, length <= bytes.count - start, icons.count < 64, icons[type] == nil else { return nil }
            if type != 0x696e666f { icons[type] = bytes[(start + 8)..<(start + length)] }
            start += length
        }
        return icons.isEmpty ? nil : icons
    }

    private nonisolated static func managedStyle(of bytes: Data, at bundle: URL) -> OddotStyle? {
        guard let images = representations(bytes) else { return nil }
        return OddotStyle.allCases.first { style in
            // After RENAME_SWAP the old artwork travels with the backup,
            // even if the successor ships a different version of the icon.
            let local = bundle.appendingPathComponent("Contents/Resources")
                .appendingPathComponent(style.palette.iconDirectory).appendingPathComponent("Oddot.icns")
            let source = FileManager.default.fileExists(atPath: local.path) ? local : asset(style)
            guard let source, source.resolvingSymlinksInPath().path == source.standardizedFileURL.path,
                  let icon = try? Data(contentsOf: source, options: .mappedIfSafe) else { return false }
            return representations(icon) == images
        }
    }

    private nonisolated static func managedStyle(at bundle: URL) -> OddotStyle? {
        customIconData(at: bundle).flatMap { managedStyle(of: $0, at: bundle) }
    }

    nonisolated static func hasManagedCustomIcon(at bundleURL: URL) -> Bool {
        managedStyle(at: bundleURL) != nil
    }

    // Called from the serial writer and the isolated style harness. A stale
    // preference alone is never permission to replace a hand-picked icon.
    nonisolated static func updateSystemIcon(_ style: OddotStyle, at bundle: URL) -> Notice? {
        let files = FileManager.default
        let defaults = UserDefaults.standard
        let custom = bundle.appendingPathComponent("Icon\r")
        let embedded = bundle.appendingPathComponent("Contents/Resources/Oddot.icns")
        guard let url = asset(style) else { return .unavailable }
        let useEmbedded = files.contentsEqual(atPath: embedded.path, andPath: url.path)
        let existing = managedStyle(at: bundle)
        var info = stat()
        if lstat(custom.path, &info) == 0 && existing == nil { return .customIcon }
        let desired = useEmbedded ? nil : style
        if existing != desired {
            guard !bundle.pathComponents.contains("AppTranslocation"),
                  ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
                  files.isWritableFile(atPath: bundle.path),
                  (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == false,
                  let image = NSImage(contentsOf: url),
                  NSWorkspace.shared.setIcon(useEmbedded ? nil : image, forFile: bundle.path, options: []),
                  useEmbedded ? !files.fileExists(atPath: custom.path) :
                    managedStyle(at: bundle) == style
            else { return .unavailable }
        }
        if defaults.string(forKey: managedSystemIconKey) != style.rawValue {
            defaults.set(style.rawValue, forKey: managedSystemIconKey)
        }
        return nil
    }

    // Only ever used for an installed bundle or its rollback copy. Unknown
    // files stay in place so strict verification still rejects them.
    nonisolated static func temporarilyStripCustomIcon(at bundleURL: URL) throws -> Data? {
        guard let data = customIconData(at: bundleURL), managedStyle(of: data, at: bundleURL) != nil else { return nil }
        guard NSWorkspace.shared.setIcon(nil, forFile: bundleURL.path, options: []) else {
            try restoreCustomIcon(data, at: bundleURL)
            throw IconError.unavailable
        }
        return data
    }

    // Finder may recompress the bitmap in setIcon. Rebuild only a single
    // standard custom-icon resource (type icns, ID -16455), never the source
    // file's other resources, Finder metadata, attributes or reserved bytes.
    private nonisolated static func finderFork(_ icon: Data) -> Data {
        func integer(_ value: Int) -> Data {
            var word = UInt32(value).bigEndian
            return withUnsafeBytes(of: &word) { Data($0) }
        }
        let length = 4 + icon.count
        let header = integer(256) + integer(256 + length) + integer(length) + integer(50)
        var result = header
        result.append(Data(count: 240))
        result.append(integer(icon.count))
        result.append(icon)
        result.append(header)
        result.append(Data(count: 8))
        // Type list at 28, empty name list at 50, one type and one reference.
        result.append(contentsOf: [0, 28, 0, 50, 0, 0, 0x69, 0x63, 0x6e, 0x73,
                                   0, 0, 0, 10, 0xbf, 0xb9, 0xff, 0xff])
        result.append(Data(count: 8))
        return result
    }

    nonisolated static func restoreCustomIcon(_ data: Data?, at bundleURL: URL) throws {
        guard let data else { return }
        var root = stat()
        guard bundleURL.isFileURL, bundleURL.resolvingSymlinksInPath().path == bundleURL.path,
              lstat(bundleURL.path, &root) == 0, root.st_mode & S_IFMT == S_IFDIR,
              root.st_uid == getuid() else { throw IconError.unavailable }
        if customIconData(at: bundleURL) == data { return }
        let file = bundleURL.appendingPathComponent("Icon\r")
        var info = stat()
        guard data.count <= 8 * 1024 * 1024 - 310, representations(data) != nil,
              lstat(file.path, &info) != 0, errno == ENOENT,
              let icon = NSImage(data: data), icon.isValid,
              NSWorkspace.shared.setIcon(icon, forFile: bundleURL.path, options: []),
              let generated = customIconData(at: bundleURL),
              lstat(file.path, &info) == 0 else { throw IconError.unavailable }
        if generated == data { return }
        // This is the newly generated marker. Never open an existing user's
        // icon for writing or follow a link. Resource-fork writes do not shrink
        // an existing fork, so remove the generated fork before rebuilding it.
        let fd = open(file.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw IconError.unavailable }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, opened.st_dev == info.st_dev, opened.st_ino == info.st_ino,
              opened.st_mode & S_IFMT == S_IFREG, opened.st_nlink == 1,
              opened.st_size == 0, opened.st_uid == getuid(),
              customIconData(at: bundleURL) == generated else { throw IconError.unavailable }
        let fork = finderFork(data)
        let attribute = "com.apple.ResourceFork"
        guard fremovexattr(fd, attribute, 0) == 0 else { throw IconError.unavailable }
        let written = fork.withUnsafeBytes {
            fsetxattr(fd, attribute, $0.baseAddress, fork.count, 0, XATTR_CREATE)
        }
        guard written == 0, fgetxattr(fd, attribute, nil, 0, 0, 0) == fork.count,
              customIconData(at: bundleURL) == data else {
            // A failed write (e.g. full disk) must not leave an empty marker
            // that prevents the new bundle from passing rollback verification.
            var remaining = stat()
            if fgetxattr(fd, attribute, nil, 0, 0, 0) <= 0,
               lstat(file.path, &remaining) == 0, remaining.st_dev == opened.st_dev,
               remaining.st_ino == opened.st_ino, remaining.st_nlink == 1 {
                _ = NSWorkspace.shared.setIcon(nil, forFile: bundleURL.path, options: [])
            }
            throw IconError.unavailable
        }
    }

    // Restore before returning (even for cancellation and signature errors).
    // The subsequent atomic swap carries the original icon with the backup.
    nonisolated static func withCustomIconStripped<T>(at bundle: URL, verify: () throws -> T) throws -> T {
        let saved = try temporarilyStripCustomIcon(at: bundle)
        let result = Result { try verify() }
        try restoreCustomIcon(saved, at: bundle)
        return try result.get()
    }
}
