import Combine
import Darwin
import Foundation
import SwiftUI

// Never traverse links at the profile root, in the media directories, or at a
// file being replaced. Keep directory descriptors open until the operation ends.
private enum MediaStorage {
    static func directory(_ root: URL, packs: Bool = false, create: Bool = false) throws -> Int32 {
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let parent = open(root.path, flags)
        guard parent >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(parent) }

        func child(_ name: String, in fd: Int32) throws -> Int32 {
            if create, mkdirat(fd, name, 0o700) != 0, errno != EEXIST {
                throw CocoaError(.fileWriteNoPermission)
            }
            let dir = openat(fd, name, flags)
            var info = stat()
            guard dir >= 0, fstat(dir, &info) == 0, info.st_uid == geteuid(),
                  !create || fchmod(dir, 0o700) == 0 else {
                if dir >= 0 { close(dir) }
                throw CocoaError(.fileReadNoPermission)
            }
            return dir
        }
        let dir = try child("oddot", in: parent)
        guard packs else { return dir }
        defer { close(dir) }
        return try child("media-v1", in: dir)
    }

    static func regular(_ name: String, in dir: Int32, allowMissing: Bool = false) -> Bool {
        var info = stat()
        if fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) != 0 { return allowMissing && errno == ENOENT }
        return info.st_mode & S_IFMT == S_IFREG && info.st_uid == geteuid() && info.st_nlink == 1
    }

    static func read(_ name: String, in dir: Int32, limit: Int, privateFile: Bool = false) throws -> Data? {
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if fd == -1 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, !privateFile || info.st_mode & 0o777 == 0o600, info.st_size <= limit,
              let bytes = try handle.read(upToCount: limit + 1), bytes.count == info.st_size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes
    }

    static func write(_ bytes: Data, name: String, in dir: Int32) throws {
        let temp = "." + UUID().uuidString
        let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { unlinkat(dir, temp, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        try handle.close()
        guard regular(name, in: dir, allowMissing: true), renameat(dir, temp, dir, name) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

// Only signed app code runs. Downloadable profiles contain data and limits.
// These same bytes are verified again by the background connector runtime.
enum MediaPack: String, CaseIterable, Identifiable, Sendable {
    case ocr, frames, transcribe, document
    var id: String { rawValue }
    var name: (String, String, String) {
        switch self {
        case .ocr: ("图片文字识别", "Text recognition", "text.viewfinder")
        case .frames: ("视频抽帧", "Video frames", "film")
        case .transcribe: ("语音转写", "Transcription", "waveform")
        case .document: ("富消息与文档", "Rich messages & files", "doc.richtext")
        }
    }
    var pin: String {
        switch self {
        case .ocr: "0924852745343c731e1f7a6ff16920bc99aff1ec34a8a9ce4820fc1ddeb77655"
        case .frames: "71810416b944aac2cce046e35c828308d90736a4455d520d17074b4bb812d92b"
        case .transcribe: "97637180ccf6d518ae4e20f2b3abd2823ec44f5929e6293bdf407fecdc0c7944"
        case .document: "e23838fb89d49dd1bd2ee1ee3067560fbe372d68ef91a3f1c6f16180ab7b729f"
        }
    }
    private var filename: String { rawValue + ".json" }

    func installed(root: URL) -> Bool {
        guard let dir = try? MediaStorage.directory(root, packs: true) else { return false }
        defer { close(dir) }
        guard let data = try? MediaStorage.read(filename, in: dir, limit: 4096) else { return false }
        return ExchangePackage.digest(data) == pin
    }

    func disable(root: URL) throws {
        let dir = try MediaStorage.directory(root, packs: true)
        defer { close(dir) }
        guard MediaStorage.regular(filename, in: dir), unlinkat(dir, filename, 0) == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func enable(root: URL) async throws {
        let url = URL(string: "https://raw.githubusercontent.com/sheepyedu/Oddot-connectors/main/connectors/open-platform/media/\(rawValue).json")!
        let data = try await ExchangePackage.transfer(url, post: nil, direct: false, timeout: 25)
        guard data.count <= 4096, ExchangePackage.digest(data) == pin else { throw URLError(.cannotDecodeContentData) }
        guard let helper = Bundle.main.resourceURL?.appendingPathComponent("Connector/modules/oddot_connectors/feishu/feishu-media") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let task = Process()
        task.executableURL = helper
        task.arguments = ["prepare", rawValue]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        defer { if task.isRunning { task.terminate() } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(300))
        while task.isRunning {
            try await Task.sleep(for: .milliseconds(120))
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
        }
        guard task.terminationStatus == 0 else { throw CocoaError(.featureUnsupported) }
        try Task.checkCancellation()
        let dir = try MediaStorage.directory(root, packs: true, create: true)
        defer { close(dir) }
        try MediaStorage.write(data, name: filename, in: dir)
    }
}

// Store consent per instance. An additional Feishu account never inherits the primary grant.
enum MultimodalConfigStore {
    private static let name = "multimodal.json"
    private static let sources = ["feishu", "feishu-workspace", "wechat", "wechat-export"]
    private static let limit = 65536

    private struct Config: Codable {
        var version = 1
        var sources = Dictionary(uniqueKeysWithValues: MultimodalConfigStore.sources.map { ($0, false) })
        var limitedPacks: [String: [String]]?
    }

    static func canonicalID(_ sourceID: String) -> String? {
        if sources.contains(sourceID) { return sourceID }
        let prefix = "feishu@"
        let id = sourceID.hasPrefix(prefix) ? "account-feishu-" + sourceID.dropFirst(prefix.count) : sourceID
        guard let account = ConnectorAccount(id), account.provider == "feishu" else { return nil }
        return account.id
    }

    static func supports(_ sourceID: String) -> Bool { canonicalID(sourceID) != nil }

    private static func legacyID(_ canonical: String) -> String? {
        ConnectorAccount(canonical).map { "feishu@\($0.number)" }
    }

    static func isEnabled(_ sourceID: String, root: URL = OddotEdition.appSupportURL) -> Bool {
        guard let id = canonicalID(sourceID), let dir = try? MediaStorage.directory(root) else { return false }
        defer { close(dir) }
        guard let config = try? load(dir) else { return false }
        // An explicit canonical false wins over an older true alias.
        return config.sources[id] ?? legacyID(id).flatMap { config.sources[$0] } ?? false
    }

    static func approvedPacks(_ sourceID: String, root: URL) -> Set<MediaPack> {
        guard let id = canonicalID(sourceID), let dir = try? MediaStorage.directory(root) else { return [] }
        defer { close(dir) }
        guard let config = try? load(dir),
              config.sources[id] ?? legacyID(id).flatMap({ config.sources[$0] }) ?? false else { return [] }
        if let names = config.limitedPacks?[id] { return Set(names.compactMap(MediaPack.init(rawValue:))) }
        return Set(MediaPack.allCases)
    }

    static func enableReady(_ packs: Set<MediaPack>, for sourceID: String, root: URL) throws {
        guard let id = canonicalID(sourceID), ["feishu", "feishu-workspace"].contains(ConnectorAccount.provider(id)),
              !packs.isEmpty, packs.allSatisfy({ $0.installed(root: root) }) else {
            throw CocoaError(.fileReadNoPermission)
        }
        try update(true, id: id, root: root, disconnect: false, limited: packs)
        notify(id, enabled: true)
    }

    static func setEnabled(_ enabled: Bool, for sourceID: String, root: URL = OddotEdition.appSupportURL) throws {
        guard let id = canonicalID(sourceID) else { throw CocoaError(.fileWriteInvalidFileName) }
        try update(enabled, id: id, root: root, disconnect: false)
        notify(id, enabled: enabled)
    }

    static func revoke(_ sourceID: String, root: URL) throws {
        guard let id = canonicalID(sourceID) else { return }
        try update(false, id: id, root: root, disconnect: true)
        notify(id, enabled: false)
    }

    private static func notify(_ id: String, enabled: Bool) {
        NotificationCenter.default.post(name: Notification.Name("oddot.multimodal.changed"), object: nil,
                                        userInfo: ["source": id, "enabled": enabled])
        if enabled { NotificationCenter.default.post(name: Notification.Name("oddot.mediaQueue.kick"), object: nil) }
    }

    private static func load(_ dir: Int32) throws -> Config {
        guard let bytes = try MediaStorage.read(name, in: dir, limit: limit, privateFile: true) else { return Config() }
        let config = try JSONDecoder().decode(Config.self, from: bytes)
        guard config.version == 1, config.limitedPacks?.values.allSatisfy({ names in
            !names.isEmpty && names.allSatisfy { MediaPack(rawValue: $0) != nil }
        }) != false else { throw CocoaError(.fileReadCorruptFile) }
        return config
    }

    private static func update(_ enabled: Bool, id: String, root: URL, disconnect: Bool,
                               limited: Set<MediaPack>? = nil) throws {
        let dir = try MediaStorage.directory(root, create: true)
        defer { close(dir) }
        guard flock(dir, LOCK_EX | LOCK_NB) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        var config = try load(dir)
        if let legacy = legacyID(id) {
            config.sources.removeValue(forKey: legacy)
            if disconnect { config.sources.removeValue(forKey: id) }
            else { config.sources[id] = enabled }
        } else {
            config.sources[id] = enabled
        }
        var restrictions = config.limitedPacks ?? [:]
        restrictions[id] = limited?.map(\.rawValue).sorted()
        config.limitedPacks = restrictions.isEmpty ? nil : restrictions
        let bytes = try JSONEncoder().encode(config)
        guard bytes.count <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
        try MediaStorage.write(bytes, name: name, in: dir)
    }
}

struct PackQueueStats: Equatable, Sendable {
    var pending = 0
    var processing = 0
    var done = 0
    var failed = 0
    var denied = 0
    var skipped = 0
}

@MainActor final class MediaQueueObserver: ObservableObject {
    static let shared = MediaQueueObserver()
    @Published private(set) var stats: [MediaPack: PackQueueStats] = [:]
    @Published private(set) var totalPending = 0
    private var root: URL
    private var reading = false
    private var requested = false
    private var updates: AnyCancellable?

    init(root: URL = OddotEdition.appSupportURL) {
        self.root = root
        updates = NotificationCenter.default.publisher(for: Notification.Name("oddot.mediaQueue.updated"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refresh(root: self.root)
            }
    }

    func refresh(root: URL = OddotEdition.appSupportURL) {
        self.root = root
        requested = true
        guard !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            // Coalesce bursts of job updates into one follow-up read.
            while requested {
                requested = false
                let current = self.root
                let next = await Task.detached(priority: .utility) { Self.read(root: current) }.value
                guard current == self.root, next != stats else { continue }
                stats = next
                let total = next.values.reduce(0) { $0 + $1.pending }
                if totalPending != total { totalPending = total }
            }
        }
    }

    nonisolated static func read(root: URL) -> [MediaPack: PackQueueStats] {
        var result = Dictionary(uniqueKeysWithValues: MediaPack.allCases.map { ($0, PackQueueStats()) })
        guard let dir = try? MediaStorage.directory(root) else { return result }
        defer { close(dir) }
        let name = "media-queue-v1.sqlite3"
        guard MediaStorage.regular(name, in: dir),
              ["-wal", "-shm", "-journal"].allSatisfy({ MediaStorage.regular(name + $0, in: dir, allowMissing: true) })
        else { return result }
        // Use the verified directory's real path (including the system /var alias)
        // so SQLite can also reject symlinks in its own read-only open.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(dir, F_GETPATH, &path) == 0 else { return result }
        let file = URL(fileURLWithPath: String(cString: path)).appendingPathComponent(name)
        let query = "SELECT pack, status, COUNT(*) FROM jobs GROUP BY pack, status"
        for row in ConnectorBridge.rows(file, query, noFollow: true) {
            guard row.count == 3, let pack = MediaPack(rawValue: row[0]), let count = Int(row[2]) else { continue }
            switch row[1] {
            case "pending": result[pack]?.pending = count
            case "processing": result[pack]?.processing = count
            case "done": result[pack]?.done = count
            case "failed": result[pack]?.failed = count
            case "denied": result[pack]?.denied = count
            case "skipped": result[pack]?.skipped = count
            default: continue
            }
        }
        return result
    }
}

// This object owns the in-flight batch so switching tabs cannot start a second
// installer or lose the original source while speech resources are prepared.
@MainActor final class MediaNavigationBridge: ObservableObject {
    static let shared = MediaNavigationBridge()
    let root: URL
    @Published var openMediaTab = false
    @Published private(set) var pendingAutoDownload: [MediaPack] = []
    @Published private(set) var pendingEnableSource: String?
    @Published private(set) var pendingRequestID: UUID?

    enum Result: Equatable {
        case enabled(String), downloadFailed(MediaPack), cancelled, disableFailed, configFailed
    }
    enum Outcome { case verified, failed, cancelled }
    @Published private(set) var ready = Set<MediaPack>()
    @Published private(set) var busy: MediaPack?
    @Published private(set) var result: Result?
    private(set) var outcomes = [MediaPack: Outcome]()
    private(set) var step = 0
    private(set) var count = 0
    private let prepare: (MediaPack) async throws -> Void
    private var task: Task<Void, Never>?

    init(root: URL = OddotEdition.appSupportURL, prepare: ((MediaPack) async throws -> Void)? = nil) {
        self.root = root
        self.prepare = prepare ?? { try await $0.enable(root: root) }
    }

    func reload() {
        ready = Set(MediaPack.allCases.filter { $0.installed(root: root) })
    }

    @discardableResult
    func requestDownload(_ packs: [MediaPack], for source: String) -> Bool {
        guard task == nil, pendingRequestID == nil, !packs.isEmpty,
              let id = MultimodalConfigStore.canonicalID(source) else { return false }
        pendingRequestID = UUID()
        pendingEnableSource = id
        pendingAutoDownload = packs
        openMediaTab = true
        return true
    }

    private func clearRequest() {
        pendingRequestID = nil
        pendingEnableSource = nil
        pendingAutoDownload = []
    }

    func cancelEnable(_ source: String) {
        guard let id = MultimodalConfigStore.canonicalID(source) else { return }
        if pendingEnableSource == id {
            task?.cancel()
            clearRequest()
            openMediaTab = false
            result = .cancelled
        }
        if result == .enabled(id) { result = nil }
    }

    func disable(_ pack: MediaPack) {
        guard task == nil, pendingRequestID == nil else { return }
        do {
            try pack.disable(root: root)
            result = nil
        } catch {
            result = .disableFailed
        }
        reload()
    }

    func consumeRequest(onEnabled: @escaping (String) -> Void) {
        guard task == nil, let token = pendingRequestID, let source = pendingEnableSource,
              !pendingAutoDownload.isEmpty else { return }
        let packs = pendingAutoDownload
        pendingAutoDownload = []
        start(packs, consent: (token, source), onEnabled: onEnabled)
    }

    // A manual install never consumes consent, even after a failed automatic install.
    func download(_ packs: [MediaPack]) {
        guard task == nil, pendingRequestID == nil else { return }
        start(packs, consent: nil, onEnabled: { _ in })
    }

    private func start(_ packs: [MediaPack], consent: (token: UUID, source: String)?,
                       onEnabled: @escaping (String) -> Void) {
        let missing = packs.filter { !$0.installed(root: root) }
        result = nil
        outcomes = [:]
        count = missing.count
        step = 1
        busy = missing.first
        task = Task {
            defer {
                if let consent, pendingRequestID == consent.token { clearRequest() }
                busy = nil
                task = nil
            }
            for (index, pack) in missing.enumerated() {
                step = index + 1
                busy = pack
                do {
                    try Task.checkCancellation()
                    try await prepare(pack)
                    try Task.checkCancellation()
                    guard pack.installed(root: root) else { throw CocoaError(.fileReadCorruptFile) }
                    outcomes[pack] = .verified
                } catch {
                    let cancelled = Task.isCancelled || error is CancellationError
                    outcomes[pack] = cancelled ? .cancelled : .failed
                    result = cancelled ? .cancelled : .downloadFailed(pack)
                    reload()
                    return
                }
                reload()
            }
            reload()
            guard let consent, !Task.isCancelled, pendingRequestID == consent.token,
                  pendingEnableSource == consent.source, missing.allSatisfy({ outcomes[$0] == .verified }) else { return }
            if let missingPack = MediaPack.allCases.first(where: { !ready.contains($0) }) {
                result = .downloadFailed(missingPack)
                return
            }
            clearRequest()
            do {
                try MultimodalConfigStore.setEnabled(true, for: consent.source, root: root)
                result = .enabled(consent.source)
                onEnabled(consent.source)
            } catch {
                result = .configFailed
            }
        }
    }
}

struct MultimodalToggleCard: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var bridge: MediaNavigationBridge
    let sourceID: String
    var dismissParent: (() -> Void)?

    init(sourceID: String, hub: ConnectorHub? = nil, dismissParent: (() -> Void)? = nil) {
        self.sourceID = MultimodalConfigStore.canonicalID(sourceID) ?? sourceID
        self.dismissParent = dismissParent
        _bridge = ObservedObject(wrappedValue: (hub ?? .shared).mediaBridge)
    }
    @State private var enabled = false
    @State private var missing: [MediaPack] = []
    @State private var saveFailed = false

    private var feishu: Bool {
        ["feishu", "feishu-workspace"].contains(ConnectorAccount.provider(sourceID))
    }

    private func names(_ packs: [MediaPack]) -> String {
        packs.map { app.t($0.name.0, $0.name.1) }.joined(separator: app.english ? ", " : "、")
    }

    private func enableReady(_ packs: [MediaPack]) {
        saveFailed = false
        do {
            try MultimodalConfigStore.enableReady(Set(packs), for: sourceID, root: bridge.root)
            enabled = true
            missing = []
            bridge.cancelEnable(sourceID)
        } catch {
            saveFailed = true
        }
    }

    private func toggle() {
        saveFailed = false
        bridge.reload()
        missing = enabled ? [] : MediaPack.allCases.filter { !$0.installed(root: bridge.root) }
        guard missing.isEmpty else { return }
        do {
            let next = !enabled
            try MultimodalConfigStore.setEnabled(next, for: sourceID, root: bridge.root)
            enabled = next
            bridge.cancelEnable(sourceID)
        } catch {
            saveFailed = true
        }
    }

    private var status: String {
        if enabled {
            if feishu {
                let approved = MultimodalConfigStore.approvedPacks(sourceID, root: bridge.root)
                let ready = MediaPack.allCases.filter { approved.contains($0) && bridge.ready.contains($0) }
                let omitted = MediaPack.allCases.filter { !ready.contains($0) }
                if !omitted.isEmpty {
                    let active = ready.isEmpty ? app.t("暂无", "None") : names(ready)
                    return app.t("已可用：\(active)。未启用或未就绪：\(names(omitted))。下次同步时补查已授权的媒体。",
                                 "Available: \(active). Off or unavailable: \(names(omitted)). Authorized media will be checked on the next sync.")
                }
            }
            return app.t("图片、视频、语音和文档会在本机排队转为文字。默认不保存原文件。",
                         "Images, video, speech and documents are queued for local text extraction. Originals are not saved by default.")
        }
        return app.t("仅同步文字和附件说明。关闭后保留已提取的文字。",
                     "Sync text and attachment labels only. Turning this off keeps previously extracted text.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Label(enabled ? app.t("已开启多模态", "Multimodal on") : app.t("多模态已关闭", "Multimodal off"),
                      systemImage: enabled ? "checkmark.circle.fill" : "photo.on.rectangle")
                    .font(.headline).foregroundStyle(enabled ? Aizuri.jade : Aizuri.ink)
                Spacer()
                Button(enabled ? app.t("关闭多模态", "Disable multimodal") : app.t("开启多模态", "Enable multimodal"),
                       action: toggle)
                    .buttonStyle(QuietPill(compact: true))
                    .accessibilityIdentifier("multimodal.toggle." + sourceID)
            }
            Text(status).font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            if enabled && feishu {
                let available = MediaPack.allCases.filter { bridge.ready.contains($0) }
                let approved = MultimodalConfigStore.approvedPacks(sourceID, root: bridge.root)
                if !Set(available).isSubset(of: approved) {
                    Button(app.t("启用全部已就绪能力", "Enable all ready packs")) { enableReady(available) }
                        .buttonStyle(QuietPill(compact: true)).disabled(bridge.busy != nil)
                }
            }
            if !missing.isEmpty {
                Divider()
                let absent = names(missing)
                Text(app.t("尚未下载：\(absent)", "Missing packs: \(absent)"))
                    .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                let ready = MediaPack.allCases.filter { !missing.contains($0) }
                if feishu && !ready.isEmpty {
                    Text(app.t("仅授权当前已就绪的\(names(ready))。以后安装的其他能力需另行启用。",
                               "Only \(names(ready)) will be enabled. Other packs will need separate approval."))
                        .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(app.t("仅使用已就绪能力", "Use ready packs only")) { enableReady(ready) }
                        .buttonStyle(QuietPill(compact: true)).disabled(bridge.busy != nil)
                        .accessibilityIdentifier("multimodal.readyOnly." + sourceID)
                }
                Text(app.t("选择「开始下载」后，全部就绪时自动为此来源开启多模态。", "Start download to enable this source automatically once all packs are ready."))
                    .font(.callout).foregroundStyle(Aizuri.secondary)
                HStack {
                    Button(app.t("开始下载", "Start download")) {
                        if bridge.requestDownload(missing, for: sourceID) { dismissParent?() }
                    }.buttonStyle(SheetPrimary()).disabled(bridge.busy != nil)
                        .accessibilityIdentifier("multimodal.download." + sourceID)
                    Button(app.t("取消", "Cancel")) { missing = [] }.buttonStyle(QuietPill(compact: true))
                    if bridge.busy != nil {
                        Text(app.t("其他处理包正在下载", "Another download is in progress")).font(.caption)
                    }
                }
            }
            if saveFailed {
                Text(app.t("无法保存多模态设置，请检查本机数据目录权限。", "Could not save multimodal settings. Check access to the local data folder."))
                    .foregroundStyle(Aizuri.warning)
            }
        }
        .padding(14).printSurface(Aizuri.field, radius: app.visualStyle == .flow ? 16 : 7)
        .onChange(of: sourceID, initial: true) { _, id in
            bridge.reload()
            enabled = MultimodalConfigStore.isEnabled(id, root: bridge.root)
            missing = []
            saveFailed = false
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("oddot.multimodal.changed"))) { note in
            guard let id = note.userInfo?["source"] as? String,
                  MultimodalConfigStore.canonicalID(id) == sourceID else { return }
            enabled = MultimodalConfigStore.isEnabled(sourceID, root: bridge.root)
            missing = []
        }
    }
}

struct MediaProcessingTabView: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var hub: ConnectorHub
    @ObservedObject private var bridge: MediaNavigationBridge
    @ObservedObject private var queue: MediaQueueObserver

    init(hub: ConnectorHub? = nil) {
        let hub = hub ?? .shared
        _hub = ObservedObject(wrappedValue: hub)
        _bridge = ObservedObject(wrappedValue: hub.mediaBridge)
        _queue = ObservedObject(wrappedValue: hub.mediaQueue)
    }

    private var radius: CGFloat { app.visualStyle == .flow ? 16 : 8 }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(app.t("媒体处理", "Media processing")).font(.title2.bold()).foregroundStyle(Aizuri.ink)
            Text(app.t("四个处理包都在这台 Mac 上运行。Oddot 默认只保存脱敏后的文字，不保存原始图片、音频或视频。",
                       "All four packs run locally on macOS. By default, Oddot keeps only redacted text and stores no original images, audio or video."))
            Text(app.t("为飞书或微信开启多模态后，同步的媒体会自动排队，逐个处理。结果会在后台分批合并，供检索和 Dreaming 使用，避免每条消息都触发整理。",
                       "With multimodal on for Feishu or WeChat, synced media joins a local queue and runs one job at a time. Results are merged quietly in batches for search and Dreaming to avoid repeated processing."))
            Text(app.t("未下载处理包或未开启多模态时，文字同步与检索照常可用。",
                       "Text sync and search work even with no packs installed or multimodal turned off."))
                .fontWeight(.medium)
        }
        .font(.callout).foregroundStyle(Aizuri.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func enabledMessage(_ id: String) -> String {
        let name = hub.items.first { $0.id == id }?.title(app.english) ?? id
        return app.t("\(name) 已开启多模态", "Multimodal enabled for \(name)")
    }

    private func flashEnabled(_ id: String) { app.flash(enabledMessage(id)) }

    private var status: some View {
        let installed = bridge.ready.count
        let count = MediaPack.allCases.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Label(app.t("已就绪 \(installed) / \(count)", "\(installed) / \(count) ready"),
                      systemImage: "checkmark.circle").font(.headline).foregroundStyle(app.accent)
                Text(app.t("待处理 \(queue.totalPending) 项", "\(queue.totalPending) pending"))
                    .foregroundStyle(Aizuri.secondary)
                Spacer(minLength: 0)
                if let pack = bridge.busy {
                    ProgressView().controlSize(.small)
                    Text(app.t("\(bridge.step) / \(bridge.count) · 正在检查\(pack.name.0)",
                               "\(bridge.step) / \(bridge.count) · Checking \(pack.name.1)")).font(.callout)
                } else if installed < count {
                    Button(app.t("一键下载全部缺失包", "Download all missing packs")) {
                        bridge.download(MediaPack.allCases)
                    }.buttonStyle(SheetPrimary()).accessibilityIdentifier("media.downloadAll")
                }
            }
            .monospacedDigit()
            if let source = bridge.pendingEnableSource {
                let name = hub.items.first { $0.id == source }?.title(app.english) ?? source
                HStack {
                    Text(app.t("全部就绪后将为\(name)开启多模态。", "Multimodal will turn on for \(name) when all packs are ready."))
                    Spacer()
                    Button(app.t("取消下载和自动开启", "Cancel download and auto-enable")) { bridge.cancelEnable(source) }.buttonStyle(.link)
                }.font(.callout)
            }
            switch bridge.result {
            case .enabled(let id):
                Label(enabledMessage(id), systemImage: "checkmark.circle.fill").foregroundStyle(Aizuri.jade)
            case .downloadFailed(let pack):
                Text(app.t("「\(pack.name.0)」下载或检查失败，已停止自动开启。请检查网络和系统语言资源，回到来源重新点击「开启多模态」。",
                           "Download or verification failed for \(pack.name.1). Auto-enable stopped. Check your network and system language resources, then select Enable multimodal again in the source."))
                    .foregroundStyle(Aizuri.warning)
            case .cancelled:
                Text(app.t("下载已取消。若要重试，请回到来源重新点击「开启多模态」。",
                           "Download cancelled. To retry, select Enable multimodal again in the source."))
                    .foregroundStyle(Aizuri.warning)
            case .disableFailed:
                Text(app.t("无法停用处理包，请检查文件权限。", "Could not disable the pack. Check file permissions."))
                    .foregroundStyle(Aizuri.warning)
            case .configFailed:
                Text(app.t("处理包已就绪，但未能保存设置。请检查文件权限，再到来源中开启多模态。",
                           "Packs are ready, but the setting could not be saved. Check permissions and enable multimodal in the source."))
                    .foregroundStyle(Aizuri.warning)
            case nil: EmptyView()
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .printSurface(Aizuri.well, radius: radius)
    }

    private func description(_ pack: MediaPack) -> String {
        switch pack {
        case .ocr: app.t("用 OCR 识别照片和截图中的文字。", "Read text in photos and screenshots with OCR.")
        case .frames: app.t("从视频中抽取画面，识别屏幕文字。", "Sample video frames to read on-screen text.")
        case .transcribe: app.t("将语音消息和录音转为文字。", "Transcribe voice messages and recordings.")
        case .document: app.t("提取富消息、PDF 和 Word 文档中的文字。", "Extract text from rich messages, PDFs and Word files.")
        }
    }

    private func queueLabel(_ pack: MediaPack) -> some View {
        let stats = queue.stats[pack] ?? PackQueueStats()
        var parts = [app.t("待处理队列：\(stats.pending) 项", "Queue: \(stats.pending) pending")]
        if stats.processing > 0 { parts.append(app.t("处理中 \(stats.processing)", "\(stats.processing) running")) }
        if stats.done > 0 { parts.append(app.t("已完成 \(stats.done)", "\(stats.done) completed")) }
        if stats.failed > 0 { parts.append(app.t("失败 \(stats.failed)", "\(stats.failed) failed")) }
        if stats.denied > 0 { parts.append(app.t("无权读取 \(stats.denied)", "\(stats.denied) denied")) }
        if stats.skipped > 0 { parts.append(app.t("已跳过 \(stats.skipped)", "\(stats.skipped) skipped")) }
        return Label(parts.joined(separator: " · "), systemImage: stats.processing > 0 ? "play.circle.fill" : "list.bullet")
            .font(.caption.monospacedDigit()).foregroundStyle(stats.processing > 0 ? app.accent : Aizuri.secondary)
            .accessibilityIdentifier("media.queue." + pack.rawValue)
    }

    private func card(_ pack: MediaPack) -> some View {
        let ready = bridge.ready.contains(pack)
        let color = ready ? Aizuri.jade : Aizuri.secondary
        return HStack(spacing: 14) {
            Image(systemName: pack.name.2).font(.title2).foregroundStyle(app.accent)
                .frame(width: 38, height: 38)
                .background(app.accent.opacity(0.09), in: .rect(cornerRadius: radius * 0.8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(app.t(pack.name.0, pack.name.1)).font(.headline)
                    Text(ready ? app.t("已就绪", "Ready") : app.t("未下载", "Not installed"))
                        .font(.caption.weight(.medium)).foregroundStyle(color)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(color.opacity(0.1), in: .capsule)
                }
                Text(description(pack)).font(.callout).foregroundStyle(Aizuri.secondary)
                queueLabel(pack)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if bridge.busy == pack { ProgressView().controlSize(.small) }
            Button(ready ? app.t("已就绪 · 停用", "Ready · Disable") : app.t("下载并检查", "Download & check")) {
                if ready { bridge.disable(pack) }
                else { bridge.download([pack]) }
            }
            .buttonStyle(QuietPill(compact: true)).fixedSize().disabled(bridge.busy != nil)
            .accessibilityIdentifier("media." + pack.rawValue)
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .printSurface(Aizuri.field, radius: radius)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header.padding(.bottom, 4)
                status
                ForEach(MediaPack.allCases) { pack in card(pack) }
            }
            .padding(.horizontal, 2).padding(.bottom, 12)
        }
        .onAppear { bridge.reload() }
        .onChange(of: bridge.pendingAutoDownload, initial: true) { _, _ in
            bridge.consumeRequest(onEnabled: flashEnabled)
        }
        .task(id: hub.root) {
            while !Task.isCancelled {
                queue.refresh(root: hub.root)
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }
}

struct MediaPackagesView: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 14) {
            MediaProcessingTabView()
            HStack {
                Spacer()
                Button(app.t("完成", "Done")) { dismiss() }
                    .buttonStyle(SheetPrimary()).keyboardShortcut(.defaultAction)
            }
        }.padding(22).sheetBounds(width: 650, height: 670).sheetTint(app.accent)
    }
}
