import Combine
import Darwin
import Foundation
import SwiftUI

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
    private var directory: URL { OddotEdition.appSupportURL.appendingPathComponent("oddot/media-v1") }
    var file: URL { directory.appendingPathComponent(rawValue + ".json") }
    var installed: Bool {
        guard let data = try? LocalConnector.read(file, max: 4096) else { return false }
        return ExchangePackage.digest(data) == pin
    }
    func enable() async throws {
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
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        for path in [directory.deletingLastPathComponent(), directory] {
            guard try path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        try data.write(to: file, options: .atomic)
    }
}

// Store consent per instance. An additional Feishu account never inherits the primary grant.
enum MultimodalConfigStore {
    private static let name = "multimodal.json"
    private static let sources = ["feishu", "feishu-workspace", "wechat", "wechat-export"]
    private static let limit = 1 << 20

    private struct Config: Codable {
        var version = 1
        var sources = Dictionary(uniqueKeysWithValues: MultimodalConfigStore.sources.map { ($0, false) })
    }

    static func supports(_ sourceID: String) -> Bool {
        sources.contains(ConnectorAccount.provider(sourceID))
    }

    static func isEnabled(_ sourceID: String, root: URL = OddotEdition.appSupportURL) -> Bool {
        guard supports(sourceID), let dir = try? directory(root, create: false) else { return false }
        defer { close(dir) }
        return (try? load(dir).sources[sourceID]) == true
    }

    static func setEnabled(_ enabled: Bool, for sourceID: String, root: URL = OddotEdition.appSupportURL) throws {
        guard supports(sourceID) else { throw CocoaError(.fileWriteInvalidFileName) }
        try update(enabled, sourceID: sourceID, root: root)
        NotificationCenter.default.post(name: Notification.Name("oddot.multimodal.changed"), object: nil,
                                        userInfo: ["source": sourceID, "enabled": enabled])
        if enabled { NotificationCenter.default.post(name: Notification.Name("oddot.mediaQueue.kick"), object: nil) }
    }

    // Pin both directories and stage replacements in the same directory. A missing file
    // is the only reason to start over with defaults, even for a dangling symlink.
    private static func directory(_ root: URL, create: Bool) throws -> Int32 {
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        let parent = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(parent) }
        if create, mkdirat(parent, "oddot", 0o700) != 0, errno != EEXIST {
            throw CocoaError(.fileWriteNoPermission)
        }
        let dir = openat(parent, "oddot", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        var info = stat()
        guard dir >= 0, fstat(dir, &info) == 0, info.st_uid == geteuid(),
              !create || (fchmod(dir, 0o700) == 0 && flock(dir, LOCK_EX | LOCK_NB) == 0) else {
            if dir >= 0 { close(dir) }
            throw CocoaError(.fileReadNoPermission)
        }
        return dir
    }

    private static func load(_ dir: Int32) throws -> Config {
        let fd = openat(dir, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if fd == -1 && errno == ENOENT { return Config() }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, info.st_mode & 0o777 == 0o600, info.st_size <= limit,
              let bytes = try handle.read(upToCount: limit + 1), bytes.count == info.st_size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let config = try JSONDecoder().decode(Config.self, from: bytes)
        guard config.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return config
    }

    private static func update(_ enabled: Bool, sourceID: String, root: URL) throws {
        let dir = try directory(root, create: true)
        defer { close(dir) }
        var config = try load(dir)
        config.sources[sourceID] = enabled
        let bytes = try JSONEncoder().encode(config)
        guard bytes.count <= limit else { throw CocoaError(.fileWriteOutOfSpace) }
        let temp = "." + UUID().uuidString
        let fd = openat(dir, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { unlinkat(dir, temp, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        try handle.close()
        guard renameat(dir, temp, dir, name) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

struct PackQueueStats: Equatable, Sendable {
    var pending = 0
    var processing = 0
    var done = 0
    var failed = 0
}

@MainActor final class MediaQueueObserver: ObservableObject {
    static let shared = MediaQueueObserver()
    @Published private(set) var stats: [MediaPack: PackQueueStats] = [:]
    @Published private(set) var totalPending = 0
    private var root = OddotEdition.appSupportURL
    private var reading = false
    private var requested = false
    private var updates: AnyCancellable?

    init() {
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
        let dir = root.appendingPathComponent("oddot")
        let file = dir.appendingPathComponent("media-queue-v1.sqlite3")
        guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink == false else { return result }
        // ConnectorBridge.rows opens an existing database with SQLITE_OPEN_READONLY and query_only.
        for row in ConnectorBridge.rows(file, "SELECT pack, status, COUNT(*) FROM jobs GROUP BY pack, status") {
            guard row.count == 3, let pack = MediaPack(rawValue: row[0]), let count = Int(row[2]) else { continue }
            switch row[1] {
            case "pending": result[pack]?.pending = count
            case "processing": result[pack]?.processing = count
            case "done": result[pack]?.done = count
            case "failed": result[pack]?.failed = count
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
    @Published var openMediaTab = false
    @Published var pendingAutoDownload: [MediaPack] = []
    @Published var pendingEnableSource: String? = nil

    enum Result: Equatable {
        case enabled(String), downloadFailed, disableFailed, configFailed
    }
    @Published private(set) var ready = Set(MediaPack.allCases.filter(\.installed))
    @Published private(set) var busy: MediaPack?
    @Published private(set) var result: Result?
    private(set) var step = 0
    private(set) var count = 0
    private let prepare: (MediaPack) async throws -> Void

    init(prepare: @escaping (MediaPack) async throws -> Void = { try await $0.enable() }) {
        self.prepare = prepare
    }

    func reload() {
        ready = Set(MediaPack.allCases.filter(\.installed))
    }

    func cancelEnable(_ id: String) {
        if pendingEnableSource == id { pendingEnableSource = nil }
        if result == .enabled(id) { result = nil }
    }

    func disable(_ pack: MediaPack) {
        guard busy == nil else { return }
        do {
            try FileManager.default.removeItem(at: pack.file)
            pendingEnableSource = nil
            result = nil
        } catch {
            result = .disableFailed
        }
        reload()
    }

    func consumeRequest(root: URL, onEnabled: @escaping (String) -> Void) {
        guard !pendingAutoDownload.isEmpty, busy == nil else { return }
        let packs = pendingAutoDownload
        pendingAutoDownload = []
        download(packs, root: root, onEnabled: onEnabled)
    }

    func download(_ packs: [MediaPack], root: URL, onEnabled: @escaping (String) -> Void) {
        guard busy == nil else { return }
        let missing = packs.filter { !$0.installed }
        result = nil
        count = missing.count
        step = 1
        busy = missing.first
        Task {
            await install(missing, root: root, onEnabled: onEnabled)
            consumeRequest(root: root, onEnabled: onEnabled)
        }
    }

    private func install(_ packs: [MediaPack], root: URL, onEnabled: (String) -> Void) async {
        defer { busy = nil }
        for (index, pack) in packs.enumerated() {
            step = index + 1
            busy = pack
            do {
                try await prepare(pack)
                guard pack.installed else { throw CocoaError(.fileReadCorruptFile) }
            } catch {
                result = .downloadFailed
            }
            reload()
        }
        if packs.isEmpty { reload() }
        guard ready.count == MediaPack.allCases.count, let source = pendingEnableSource else { return }
        pendingEnableSource = nil
        do {
            try MultimodalConfigStore.setEnabled(true, for: source, root: root)
            result = .enabled(source)
            onEnabled(source)
        } catch {
            result = .configFailed
        }
    }
}

struct MultimodalToggleCard: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var bridge = MediaNavigationBridge.shared
    let sourceID: String
    var dismissParent: (() -> Void)? = nil
    @State private var enabled = false
    @State private var missing: [MediaPack] = []
    @State private var saveFailed = false

    private func toggle() {
        saveFailed = false
        missing = enabled ? [] : MediaPack.allCases.filter { !$0.installed }
        guard missing.isEmpty else { return }
        do {
            let next = !enabled
            try MultimodalConfigStore.setEnabled(next, for: sourceID)
            enabled = next
            bridge.cancelEnable(sourceID)
        } catch {
            saveFailed = true
        }
    }

    private var status: String {
        if enabled {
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
            if !missing.isEmpty {
                Divider()
                let names = missing.map { app.t($0.name.0, $0.name.1) }.joined(separator: app.english ? ", " : "、")
                Text(app.t("尚未下载：\(names)", "Missing packs: \(names)"))
                    .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Text(app.t("全部就绪后将自动为此来源开启多模态。", "Multimodal will turn on for this source when all packs are ready."))
                    .font(.callout).foregroundStyle(Aizuri.secondary)
                HStack {
                    Button(app.t("开始下载", "Start download")) {
                        bridge.pendingAutoDownload = missing
                        bridge.pendingEnableSource = sourceID
                        bridge.openMediaTab = true
                        dismissParent?()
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
            enabled = MultimodalConfigStore.isEnabled(id)
            missing = []
            saveFailed = false
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("oddot.multimodal.changed"))) { note in
            guard note.userInfo?["source"] as? String == sourceID else { return }
            enabled = MultimodalConfigStore.isEnabled(sourceID)
            missing = []
        }
    }
}

struct MediaProcessingTabView: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var bridge = MediaNavigationBridge.shared
    @ObservedObject private var queue = MediaQueueObserver.shared
    var root = OddotEdition.appSupportURL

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
        let name = ConnectorHub.shared.items.first { $0.id == id }?.title(app.english) ?? id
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
                        bridge.download(MediaPack.allCases, root: root, onEnabled: flashEnabled)
                    }.buttonStyle(SheetPrimary()).accessibilityIdentifier("media.downloadAll")
                }
            }
            .monospacedDigit()
            if let source = bridge.pendingEnableSource {
                let name = ConnectorHub.shared.items.first { $0.id == source }?.title(app.english) ?? source
                HStack {
                    Text(app.t("全部就绪后将为\(name)开启多模态。", "Multimodal will turn on for \(name) when all packs are ready."))
                    Spacer()
                    Button(app.t("取消自动开启", "Cancel auto-enable")) { bridge.cancelEnable(source) }.buttonStyle(.link)
                }.font(.callout)
            }
            switch bridge.result {
            case .enabled(let id):
                Label(enabledMessage(id), systemImage: "checkmark.circle.fill").foregroundStyle(Aizuri.jade)
            case .downloadFailed:
                Text(app.t("部分处理包未就绪。请检查网络和系统语言资源后重试，文字同步不受影响。",
                           "Some packs are still missing. Check your network and system language resources, then retry. Text sync is unaffected."))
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
                else { bridge.download([pack], root: root, onEnabled: flashEnabled) }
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
            bridge.consumeRequest(root: root, onEnabled: flashEnabled)
        }
        .task(id: root) {
            while !Task.isCancelled {
                queue.refresh(root: root)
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
