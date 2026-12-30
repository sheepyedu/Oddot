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

struct MediaPackageHint: View {
    @EnvironmentObject private var app: OddotStore
    @State private var show = false
    var body: some View {
        HStack {
            Label(app.t("可选增强 · 未开启时仅同步文字和附件说明。", "Optional · Text and attachment labels work without media packs."),
                  systemImage: "photo.on.rectangle").font(.callout).foregroundStyle(Aizuri.secondary)
            Spacer()
            Button(app.t("媒体处理", "Media")) { show = true }.buttonStyle(QuietPill(compact: true))
        }.sheet(isPresented: $show) { MediaPackagesView() }
    }
}

struct MediaPackagesView: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.dismiss) private var dismiss
    @State private var ready = Set(MediaPack.allCases.filter(\.installed))
    @State private var busy: MediaPack?
    @State private var message = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(app.t("媒体处理", "Media processing")).font(.title2.bold())
            Text(app.t("按需下载 Oddot 处理包。识别在本机完成，语音资源由 Apple 提供。关闭后保留已同步的内容。", "Download only what you need. Processing runs locally with speech resources from Apple. Disabling keeps existing text."))
                .foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(MediaPack.allCases) { pack in
                let enabled = ready.contains(pack)
                HStack(spacing: 12) {
                    Image(systemName: pack.name.2).foregroundStyle(app.accent).frame(width: 24)
                    Text(app.t(pack.name.0, pack.name.1)).font(.headline)
                    Spacer()
                    if busy == pack { ProgressView().controlSize(.small) }
                    Button(enabled ? app.t("已就绪 · 停用", "Ready · Disable") : app.t("下载并检查", "Download & check")) {
                        busy = pack
                        message = ""
                        Task {
                            defer { busy = nil }
                            do {
                                if enabled {
                                    try FileManager.default.removeItem(at: pack.file)
                                    ready.remove(pack)
                                } else {
                                    try await pack.enable()
                                    ready.insert(pack)
                                }
                            } catch {
                                message = app.t("操作未完成。请检查网络和系统语言资源，文字同步不受影响。", "Check your network and system language resources. Text sync remains available.")
                            }
                        }
                    }.disabled(busy != nil).buttonStyle(QuietPill(compact: true))
                        .accessibilityIdentifier("media." + pack.rawValue)
                }.padding(12).printSurface(Aizuri.field, radius: app.visualStyle == .flow ? 14 : 6)
            }
            if !message.isEmpty { Text(message).foregroundStyle(Aizuri.warning) }
            HStack {
                Spacer()
                Button(ready.isEmpty ? app.t("仅使用文字", "Text only") : app.t("完成", "Done")) {
                    dismiss()
                }.buttonStyle(SheetPrimary()).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 510).sheetTint(app.accent)
    }
}
