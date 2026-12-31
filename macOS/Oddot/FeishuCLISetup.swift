import AppKit
import Darwin
import SwiftUI

/// The CLI owns the credentials. The setup pipe only returns display metadata,
/// a proof of the selected identity, and short-lived links for this operation.
struct FeishuCLIStatus: Decodable, Sendable {
    let state: String
    let version, name, profile, appID, stamp: String?
    let profiles, missing: [String]?
    let bound: Bool?
}

struct FeishuCLIEvent: Decodable, Sendable {
    let ok: Bool?
    let phase, page, error: String?
    let feishu: FeishuCLIStatus?

    static func authorizationURL(_ raw: String) -> URL? {
        let hosts = ["open.feishu.cn", "accounts.feishu.cn", "open.larksuite.com", "accounts.larksuite.com"]
        guard raw.utf8.count <= 8192, let url = URL(string: raw, encodingInvalidCharacters: false),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host(percentEncoded: true)?.lowercased(), hosts.contains(host) else { return nil }
        return url
    }
}

struct FeishuCLISetup: View {
    @EnvironmentObject private var app: OddotStore
    let instance: String
    let root: URL
    let usesToken, configured, hasChoices, syncing: Bool
    @Binding var running: Bool
    let resetSelection: () -> Void
    let loadLegacy: () -> Void
    let showOAuth: () -> Void
    let connected: () -> Void
    let disconnected: () -> Void

    @State private var info: FeishuCLIStatus?
    @State private var failure = ""
    @State private var page: URL?
    @State private var phase = ""
    @State private var task: Task<Void, Never>?
    @State private var process: Process?
    @State private var requestID: UUID?
    @State private var confirmDisconnect = false

    private func t(_ zh: String, _ en: String) -> String { app.t(zh, en) }
    private var folder: URL { root.appendingPathComponent(ConnectorAccount.folder(instance)) }
    private var bound: Bool { ConnectorBridge.feishuCLIBound(folder) }
    private var legacy: Bool {
        let fm = FileManager.default
        return configured && !usesToken &&
            !fm.fileExists(atPath: folder.appendingPathComponent("global-cli.json").path) &&
            !fm.fileExists(atPath: folder.appendingPathComponent("cli-disconnected").path) &&
            [folder, root.appendingPathComponent("feishu")].contains {
                fm.isExecutableFile(atPath: $0.appendingPathComponent("lark-cli").path)
            }
    }
    private var needsInstall: Bool {
        ["install_cli_first", "cli_incompatible", "cli_install_failed"].contains(failure)
    }
    private var needsOriginalApp: Bool {
        usesToken && ((failure.isEmpty && (info?.state == "setup" || info?.state == "changed"))
                      || ["account_changed", "wrong_profile"].contains(failure))
    }
    private var console: URL {
        let base = URL(string: "https://open.feishu.cn/app")!
        guard let id = info?.appID, id.range(of: #"^cli_[a-zA-Z0-9]+$"#, options: .regularExpression) != nil else { return base }
        return base.appendingPathComponent(id).appendingPathComponent("auth")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if running {
                progress
            } else {
                if let info, info.state != "disconnected" { identity(info) }
                if needsOriginalApp {
                    Text(t("未找到匹配的飞书应用或账号。请选择原应用的 CLI 配置，或继续使用原授权。若要使用新应用，请单独添加飞书账号。",
                           "Choose a CLI profile for the original app and account, or keep your previous authorization. To use a new app, add a separate Feishu account."))
                        .fixedSize(horizontal: false, vertical: true)
                    Button(t("返回浏览器授权", "Back to Browser OAuth")) { showOAuth() }
                } else if usesToken {
                    Text(t("请使用原飞书应用和账号。确认后才会切换到 CLI，原凭据保留在本机。",
                           "Use the original Feishu app and account. Confirm to switch to CLI. Saved credentials stay on this Mac."))
                        .font(.callout).foregroundStyle(Aizuri.secondary)
                }
                if !failure.isEmpty && failure != "install_cli_first" && !needsOriginalApp {
                    Label(feedback, systemImage: failure == "disconnected" ? "link.badge.plus" : "exclamationmark.circle")
                        .foregroundStyle(failure == "disconnected" ? Aizuri.secondary : Aizuri.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if needsInstall {
                    Text(t("奇异点会从 GitHub 下载并校验飞书官方 CLI，仅安装到本应用目录。随后在浏览器完成授权，再选择要同步的会话。",
                           "Oddot downloads and verifies the official Feishu CLI from GitHub for this app only. Authorize in your browser, then choose chats to sync."))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if ["missing_scope", "invalid_scope"].contains(failure) || info?.state == "permission" {
                    Link(t("在飞书开放平台检查权限", "Check permissions in Feishu"), destination: console)
                }
                actions
            }
        }
        .onAppear {
            #if ODDOT_MEMORY_TEST || ODDOT_PREVIEW || ODDOT_ASSISTANT_FIXTURE
            failure = "install_cli_first"
            #else
            start("status")
            #endif
        }
        .onDisappear { cancel() }
        .alert(t("断开此飞书账号？", "Disconnect this Feishu account?"), isPresented: $confirmDisconnect) {
            Button(t("取消", "Cancel"), role: .cancel) {}
            Button(t("断开连接", "Disconnect"), role: .destructive) { start("disconnect") }
        } message: {
            Text(t("停止此账号的同步和多模态处理。保留本机聊天缓存和 CLI 登录，重新连接前不会自动切回旧授权。",
                   "Stop sync and media processing for this account. Cached chats and the CLI login stay on this Mac. Previous credentials won't be reactivated automatically."))
        }
    }

    @ViewBuilder private func identity(_ status: FeishuCLIStatus) -> some View {
        let profiles = status.profiles ?? []
        let current = status.profile ?? ""
        HStack {
            if let name = status.name, !name.isEmpty, !hasChoices {
                Label(name, systemImage: "person.crop.circle").font(.headline).lineLimit(1)
            }
            if status.bound == true && bound {
                Label(t("已连接", "Connected"), systemImage: "checkmark.circle").foregroundStyle(Aizuri.jade)
            }
            Spacer()
            if let version = status.version { Text(verbatim: "lark-cli \(version)").font(.caption.monospaced()).foregroundStyle(Aizuri.secondary) }
        }
        if profiles.count > 1 || (!profiles.isEmpty && !profiles.contains(current)) {
            Picker(t("CLI 配置", "CLI profile"), selection: Binding(get: { current }, set: {
                start("status", profile: $0)
            })) {
                if !profiles.contains(current) {
                    Text(current.isEmpty ? t("选择配置", "Select a profile") : current).tag(current)
                }
                ForEach(profiles, id: \.self) { value in Text(verbatim: value).tag(value) }
            }
        } else if !current.isEmpty && !hasChoices {
            Text(verbatim: current).font(.caption.monospaced()).foregroundStyle(Aizuri.secondary)
        }
        if usesToken, let appID = status.appID, !appID.isEmpty {
            Text(verbatim: "App ID · \(appID)").font(.caption.monospaced()).textSelection(.enabled)
        }
        if !hasChoices && failure.isEmpty && !needsOriginalApp {
            switch status.state {
            case "changed":
                Text(t("与原飞书账号或应用不符。请切换到原配置，其他账号请单独添加。",
                       "This account or app has changed. Restore the original profile or add a separate account.")).foregroundStyle(Aizuri.warning)
            case "setup":
                Text(t("按浏览器提示创建飞书应用并登录，授权后即可选择要同步的会话。",
                       "Follow the browser prompts to create a Feishu app and sign in, then choose chats to sync."))
            case "login":
                Text(t("请在浏览器登录飞书并授权读取会话。", "Sign in to Feishu in your browser and allow chat access."))
            case "permission":
                Text(t("读取会话需要补充授权，原有权限也会一并申请。", "Chat access requires additional permissions. Existing permissions will be requested again."))
            case "ready" where status.bound != true:
                Text(t("请核对飞书账号。确认后将读取会话列表，只同步你保存的会话。",
                       "Check the account before loading chats. Only chats you select and save will sync."))
            default: EmptyView()
            }
        }
        if let missing = status.missing, !missing.isEmpty {
            DisclosureGroup(t("查看所需权限（\(missing.count)）", "Review required permissions (\(missing.count))")) {
                Text(verbatim: missing.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if needsInstall {
                    Button(t("安装并连接飞书", "Install and connect Feishu")) { start("install") }
                        .buttonStyle(.borderedProminent).disabled(syncing)
                } else if !hasChoices, !needsOriginalApp, let info, ["ready", "connected", "setup", "login", "permission"].contains(info.state) {
                    Button(actionTitle(info)) { start("connect", profile: info.profile) }
                        .buttonStyle(.borderedProminent).disabled(syncing)
                }
                if !hasChoices {
                    Button(t("重新检测", "Check again")) { start("status") }
                }
                Spacer()
                if bound {
                    Button(t("断开连接", "Disconnect"), role: .destructive) { confirmDisconnect = true }
                        .buttonStyle(.link).disabled(syncing)
                }
            }
            if !hasChoices && !usesToken && !bound {
                if legacy {
                    Button(t("用原 CLI 配置读取会话", "Load chats with previous CLI")) {
                        failure = ""
                        loadLegacy()
                    }
                } else if ConnectorAccount(instance) != nil, info?.version != nil, !needsInstall, info?.state != "setup" {
                    Button(t("为其他账号新建独立配置", "Create a separate profile for another account")) {
                        start("connect", newProfile: true)
                    }.disabled(syncing)
                }
            }
        }
    }

    private func actionTitle(_ status: FeishuCLIStatus) -> String {
        switch status.state {
        case "setup": return t("配置并连接飞书", "Set up and connect Feishu")
        case "login": return t("登录并授权飞书", "Sign in to Feishu")
        case "permission": return t("补充授权并继续", "Grant access and continue")
        default:
            if status.bound == true && bound { return t("读取会话", "Load chats") }
            return usesToken ? t("确认账号并切换到 CLI", "Confirm and switch to CLI") : t("确认账号并读取会话", "Confirm and load chats")
        }
    }

    private var progress: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(progressLabel).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let page {
                Button(t("重新打开", "Reopen")) { open(page) }
            }
            Button(t("取消", "Cancel")) { cancel() }
        }
    }

    private var progressLabel: String {
        switch phase {
        case "install": return t("正在下载并校验飞书 CLI…", "Downloading and verifying Feishu CLI…")
        case "setup": return t("请在浏览器配置飞书应用", "Set up the app in your browser")
        case "login": return t("等待飞书授权…", "Waiting for authorization…")
        case "sync_wait": return t("账号已验证。正在等本轮同步结束，随后自动继续…", "Account verified. Waiting for sync to finish before continuing…")
        case "browser": return t("浏览器打开失败，请重试", "Could not open browser. Try again.")
        case "disconnect": return t("正在断开连接…", "Disconnecting…")
        default: return t("正在检查飞书连接…", "Checking Feishu…")
        }
    }

    private var feedback: String {
        switch failure {
        case "cli_incompatible": return t("当前飞书 CLI 版本不兼容。", "This Feishu CLI version is incompatible.")
        case "cli_install_failed": return t("未能下载、校验或安装飞书 CLI。请检查网络与可用空间后重试。",
                                           "Installation or verification failed. Check network and disk space, then retry.")
        case "missing_scope", "invalid_scope": return t("请确认飞书应用已开通并发布所需权限，再重新授权。",
                                                       "Enable and publish the requested permissions in Feishu, then authorize again.")
        case "account_changed", "wrong_profile", "source_changed":
            return t("账号或应用与原记录不符。请选择原配置，其他账号请单独添加。",
                     "Select the original account and app. Add a separate connection for another account.")
        case "sync_busy": return t("飞书正在同步或授权，请稍后重试。", "Feishu is syncing or authorizing. Retry shortly.")
        case "timeout": return t("连接超时，请重试。", "Connection timed out. Retry.")
        case "cancelled": return t("已取消，可重新检测后继续。", "Cancelled. Check again to continue.")
        case "feishu_oauth_denied", "access_denied": return t("授权已取消或被拒绝，可重新连接。", "Authorization cancelled or denied. You can reconnect.")
        case "disconnected": return t("已断开此账号的连接。", "This account is disconnected.")
        case "unsafe_page": return t("授权地址无法验证，已停止连接。请重新检测。", "The authorization URL could not be verified. Check again.")
        case "runtime": return t("无法启动飞书连接。请检查奇异点安装是否完整。", "Could not start Feishu setup. Check your Oddot installation.")
        default:
            if let reason = ConnectorReadFailure.classify(failure, for: instance) {
                return reason.hint(t("飞书", "Feishu"), english: app.english)
            }
            return t("未能完成连接，请检查飞书授权和网络后重试。", "Check Feishu access and your network, then retry.")
        }
    }

    private func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) { phase = "browser" }
        else if phase == "browser" { phase = "login" }
    }

    private func cancel(_ reason: String = "cancelled") {
        guard let task else { return }
        task.cancel()
        if let process { Self.stop(process) }
        finish()
        failure = reason
    }

    private static func stop(_ child: Process) {
        guard child.isRunning else { return }
        // The signed launcher forwards SIGTERM to the connector. A cancellation
        // during startup may precede the installation of that signal handler.
        child.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if child.isRunning { child.terminate() }
        }
    }

    private func finish() {
        requestID = nil
        task = nil
        process = nil
        running = false
        page = nil
    }

    private func start(_ action: String, profile: String? = nil, newProfile: Bool = false) {
        guard task == nil, !running, action == "status" || !syncing else { return }
        let request = SetupRequest(source: instance, operation: "feishu_cli_" + action, purpose: "chat",
                                   profile: newProfile ? nil : profile, stamp: action == "connect" && !newProfile ? info?.stamp : nil,
                                   newProfile: newProfile ? true : nil)
        phase = action
        failure = ""
        page = nil
        if action == "install" || newProfile || (action == "status" && profile == nil) { info = nil }
        if action != "status" || profile != nil || !hasChoices { resetSelection() }
        running = true
        let id = UUID()
        requestID = id
        task = Task { @MainActor in
            let timeout = Task { @MainActor in
                try? await Task.sleep(for: .seconds(action == "status" ? 45 : 900))
                if !Task.isCancelled && requestID == id { cancel("timeout") }
            }
            defer { timeout.cancel() }
            guard !Task.isCancelled else { return }
            do {
                let reply = try await run(request, allowBrowser: action == "install" || action == "connect")
                try Task.checkCancellation()
                finish()
                guard reply.ok == true, let status = reply.feishu else {
                    failure = reply.error ?? "runtime"
                    return
                }
                info = status
                if action == "disconnect" && status.state == "disconnected" {
                    failure = "disconnected"
                    disconnected()
                } else if (action == "connect" || action == "install") && status.state == "connected" {
                    connected()
                }
            } catch {
                guard !Task.isCancelled else { return }
                finish()
                failure = error is InvalidPage ? "unsafe_page" : "runtime"
            }
        }
    }

    private struct InvalidPage: Error {}

    /// Wait for the final reply and a clean launcher exit before starting a
    /// second operation. Neither status checks nor errors may open a browser.
    private func run(_ request: SetupRequest, allowBrowser: Bool) async throws -> FeishuCLIEvent {
        let data = try JSONEncoder().encode(request.wireRequest())
        guard data.count <= 8192, let (child, writer, reader) = request.setupProcess(root: root) else {
            throw CocoaError(.fileReadUnknown)
        }
        try child.run()
        process = child
        defer {
            try? writer.close()
            try? reader.close()
            if !Task.isCancelled { Self.stop(child) }
        }
        try writer.write(contentsOf: data)
        try writer.close()
        var final: FeishuCLIEvent?
        for try await line in reader.bytes.lines {
            try Task.checkCancellation()
            guard line.utf8.count <= 131072, final == nil else { throw CocoaError(.fileReadCorruptFile) }
            let event = try JSONDecoder().decode(FeishuCLIEvent.self, from: Data(line.utf8))
            if event.ok == false || event.feishu != nil || event.error != nil {
                final = event
            } else if let link = event.page {
                guard allowBrowser, let target = FeishuCLIEvent.authorizationURL(link) else { throw InvalidPage() }
                phase = event.phase ?? "login"
                if page != target {
                    page = target
                    open(target)
                }
            } else if let progress = event.phase {
                if progress == "sync_wait" { page = nil }
                phase = progress
            } else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        try Task.checkCancellation()
        await Task.detached { child.waitUntilExit() }.value
        guard let final, child.terminationStatus == 0 || final.ok == false else { throw CocoaError(.fileReadUnknown) }
        return final
    }
}
