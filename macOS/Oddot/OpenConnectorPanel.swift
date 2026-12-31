import AppKit
import Contacts
import EventKit
import Network
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - Wrapping Chip Flow Layout

private struct OpenChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let sz = subview.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            usedWidth = max(usedWidth, x + sz.width)
            lineHeight = max(lineHeight, sz.height)
            x += sz.width + spacing
        }
        return CGSize(width: usedWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let sz = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            lineHeight = max(lineHeight, sz.height)
            x += sz.width + spacing
        }
    }
}

// MARK: - Sandboxed JS-Disabled Visual Guide Sheet

private struct OpenConnectorVisualGuideContent: Identifiable {
    let id = UUID()
    let title: String
    let html: String
}

private struct SandboxedHTMLWebView: NSViewRepresentable {
    let html: String

    private static let strictCSPMeta = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; script-src 'none'; object-src 'none'; frame-src 'none'; connect-src 'none'; font-src 'none'; media-src 'none'; form-action 'none'; base-uri 'none';">"#

    private static let metaHttpEquivStripRegex = try! NSRegularExpression(
        pattern: #"<\s*meta\b[^<>]*http-equiv[^<>]*>"#,
        options: [.caseInsensitive]
    )

    private static let headOpenRegex = try! NSRegularExpression(
        pattern: #"<\s*head\b[^<>]*>"#,
        options: [.caseInsensitive]
    )

    private static let contentRuleListJSON = """
    [
      {
        "trigger": {
          "url-filter": ".*",
          "resource-type": ["image", "style-sheet", "script", "font", "raw", "svg-document", "media", "popup", "ping", "fetch"]
        },
        "action": { "type": "block" }
      },
      {
        "trigger": {
          "url-filter": "^data:image/(png|jpeg|jpg|gif|webp);base64,"
        },
        "action": { "type": "ignore-previous-rules" }
      }
    ]
    """

    static func hardenHTML(_ raw: String) -> String {
        let stripped = metaHttpEquivStripRegex.stringByReplacingMatches(
            in: raw,
            range: NSRange(raw.startIndex..., in: raw),
            withTemplate: ""
        )
        let ns = stripped as NSString
        if let match = headOpenRegex.firstMatch(in: stripped, range: NSRange(location: 0, length: ns.length)),
           let range = Range(match.range, in: stripped) {
            var out = stripped
            out.insert(contentsOf: "\n" + strictCSPMeta + "\n", at: range.upperBound)
            return out
        }
        return strictCSPMeta + "\n" + stripped
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            preferences: WKWebpagePreferences,
            decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
        ) {
            preferences.allowsContentJavaScript = false
            if navigationAction.navigationType == .other,
               navigationAction.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow, preferences)
                return
            }
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               url.scheme?.lowercased() == "https",
               let host = url.host,
               !OpenConnector.isBlockedOrNonPublicHost(host) {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel, preferences)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        let hardened = Self.hardenHTML(html)
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "oddot.open-connector.offline-guide.v1",
            encodedContentRuleList: Self.contentRuleListJSON
        ) { [weak webView] ruleList, _ in
            guard let webView else { return }
            if let ruleList {
                webView.configuration.userContentController.add(ruleList)
            }
            webView.loadHTMLString(hardened, baseURL: nil)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}

private struct OpenConnectorVisualGuideSheet: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.dismiss) private var dismiss
    let content: OpenConnectorVisualGuideContent

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "doc.richtext").foregroundStyle(app.accent)
                Text(verbatim: content.title).font(.headline).lineLimit(1)
                Spacer()
                Text(app.t("静态离线预览 · 禁用脚本", "Static offline preview · Scripts disabled"))
                    .font(.caption)
                    .foregroundStyle(Aizuri.secondary)
                Button(app.t("关闭", "Close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            Divider()
            SandboxedHTMLWebView(html: content.html)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 560)
    }
}

private func loadSafeVisualGuide(from url: URL, title: String) -> OpenConnectorVisualGuideContent? {
    guard let data = try? LocalConnector.read(url, max: OpenConnector.maxJSONBytes),
          let html = String(data: data, encoding: .utf8),
          (try? OpenConnector.validateStaticHTML(html)) != nil
    else { return nil }
    return OpenConnectorVisualGuideContent(title: title, html: html)
}

// MARK: - OpenConnector Logo (Dual-Theme Bundled Icon + App Bundle Icon + SF Symbol Fallback)

struct OpenConnectorLogo: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.oddotStyle) private var style
    let manifest: OpenConnectorManifest
    let packageDir: URL?
    var size: CGFloat = 42

    private var flow: Bool { style == .flow }

    private var bundledImage: NSImage? {
        guard let dir = packageDir else { return nil }
        let preferred = scheme == .dark
            ? [manifest.icons?.dark, manifest.icons?.light]
            : [manifest.icons?.light, manifest.icons?.dark]
        for rel in preferred {
            guard let url = OpenConnector.safePackageFile(in: dir, relative: rel),
                  let attrs = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  (attrs.fileSize ?? 0) <= OpenConnector.maxJSONBytes
            else { continue }
            let ext = url.pathExtension.lowercased()
            guard ["svg", "png", "jpg", "jpeg", "webp"].contains(ext) else { continue }
            if ext == "svg" {
                guard let data = try? Data(contentsOf: url),
                      let svgText = String(data: data, encoding: .utf8),
                      (try? OpenConnector.validateSVG(svgText)) != nil,
                      let img = NSImage(data: data)
                else { continue }
                return img
            }
            if let img = NSImage(contentsOf: url) {
                return img
            }
        }
        return nil
    }

    private var appBundleImage: NSImage? {
        guard let bundleIDs = manifest.icons?.appBundleIDs, !bundleIDs.isEmpty else { return nil }
        let ws = NSWorkspace.shared
        for bid in bundleIDs {
            if let appURL = ws.urlForApplication(withBundleIdentifier: bid) {
                return ws.icon(forFile: appURL.path)
            }
        }
        return nil
    }

    private var accentColor: Color {
        if let hex = manifest.icons?.accentHex, let parsed = Self.parseHexColor(hex) {
            return parsed
        }
        return flow ? Color(red: 0.24, green: 0.45, blue: 0.90) : Aizuri.azurite
    }

    private static func parseHexColor(_ raw: String) -> Color? {
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard hex.count == 6, let val = UInt32(hex, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    var body: some View {
        let radius = size * (flow ? 0.23 : 0.20)
        Group {
            if let img = bundledImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.12)
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(flow ? (scheme == .dark ? Color.white.opacity(0.08) : Color.white) : Aizuri.field)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(flow ? Color.primary.opacity(0.12) : Aizuri.outline.opacity(0.42), lineWidth: 0.75)
                    )
            } else if let appImg = appBundleImage {
                Image(nsImage: appImg)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .saturation(flow ? 1 : 0.65)
                    .frame(width: size, height: size)
            } else {
                let symbol = manifest.icons?.symbol ?? "puzzlepiece.extension.fill"
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(flow ? AnyShapeStyle(accentColor.gradient) : AnyShapeStyle(accentColor))
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.43, weight: .medium))
                            .foregroundStyle(flow ? Color.white : Aizuri.onAction)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(flow ? Color.clear : Aizuri.outline.opacity(0.35), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(flow ? 0.09 : 0), radius: 2, y: 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Trust Badge

struct OpenConnectorTrustBadge: View {
    @EnvironmentObject private var app: OddotStore
    let trust: OpenConnectorTrustLevel

    private var tint: Color {
        switch trust {
        case .officialVerified: return Aizuri.jade
        case .communityReviewed: return Aizuri.lake
        case .localDeveloper: return Aizuri.warning
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: trust.symbol).font(.system(size: 9))
            Text(trust.label(app.english))
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.vertical, 3)
        .padding(.horizontal, 7)
        .background(tint.opacity(0.11), in: .rect(cornerRadius: 4))
        .fixedSize()
    }
}

// MARK: - Permission Summary (with Live macOS TCC Status & System Settings Links)

struct OpenConnectorPermissionSummary: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var sysPerm = SystemPermissionStatus.shared
    let permissions: OpenConnectorPermissions
    var compact: Bool = false

    private func t(_ zh: String, _ en: String) -> String { app.t(zh, en) }

    private func tccInfo(_ key: String) -> (label: String, granted: Bool?, pane: String) {
        switch key.lowercased() {
        case "calendars", "calendar":
            let ok = EKEventStore.authorizationStatus(for: .event) == .fullAccess
            return (t("日历", "Calendars"), ok, "Calendars")
        case "reminders", "reminder":
            let ok = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
            return (t("提醒事项", "Reminders"), ok, "Reminders")
        case "contacts", "addressbook":
            let status = CNContactStore.authorizationStatus(for: .contacts)
            return (t("通讯录", "Contacts"), status == .authorized, "Contacts")
        case "full_disk_access", "allfiles", "disk":
            let ok = sysPerm.snapshot?.disk == .readable
            return (t("完全磁盘访问", "Full Disk Access"), ok, "AllFiles")
        case "downloads", "files":
            return (t("下载文件夹", "Downloads Folder"), nil, "FilesAndFolders")
        case "automation", "appleevents", "notes_apple_events":
            return (t("自动化控制", "Automation"), nil, "Automation")
        case "local_network":
            return (t("本地网络", "Local Network"), nil, "LocalNetwork")
        default:
            return (key, nil, "AllFiles")
        }
    }

    private func openSystemSettings(pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @ViewBuilder
    private func chip(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.caption2.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(tint.opacity(0.10), in: .rect(cornerRadius: 5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Core capability chips (neatly wrapped; suppress Offline chip when process_exec == true)
            OpenChipFlowLayout(spacing: 6) {
                if permissions.networkDomains.isEmpty && !permissions.localNetwork && !permissions.processExec {
                    chip(icon: "internaldrive", text: t("纯离线 · 零联网", "Offline · Zero network"), tint: Aizuri.jade)
                } else {
                    if !permissions.networkDomains.isEmpty {
                        chip(
                            icon: "globe",
                            text: t("联网域 \(permissions.networkDomains.count) 个", "\(permissions.networkDomains.count) domain(s)"),
                            tint: Aizuri.lake
                        )
                    }
                    if permissions.localNetwork {
                        chip(icon: "wifi.router", text: t("本机 / 局域网", "Local network"), tint: Aizuri.slate)
                    }
                }
                if !permissions.filesystem.isEmpty {
                    chip(icon: "folder", text: t("文件系统", "Filesystem"), tint: Aizuri.accent)
                }
                if permissions.clipboard {
                    chip(icon: "doc.on.clipboard", text: t("剪贴板", "Clipboard"), tint: Aizuri.accent)
                }
                if permissions.processExec {
                    chip(icon: "terminal.fill", text: t("本机进程执行 (process_exec)", "Local process exec"), tint: Aizuri.danger)
                }
                if permissions.writeTools {
                    chip(icon: "checkmark.shield", text: t("写操作每次强制确认", "Write confirmation gate"), tint: Aizuri.warning)
                }
            }

            if !compact {
                if !permissions.networkDomains.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t("允许访问的域名：", "Allowed network domains:"))
                            .font(.caption.weight(.medium)).foregroundStyle(Aizuri.secondary)
                        Text(verbatim: permissions.networkDomains.joined(separator: ", "))
                            .font(.caption.monospaced()).foregroundStyle(Aizuri.ink)
                            .textSelection(.enabled)
                    }
                }

                if !permissions.filesystem.isEmpty {
                    HStack(spacing: 6) {
                        Text(t("文件范围：", "Filesystem scope:"))
                            .font(.caption.weight(.medium)).foregroundStyle(Aizuri.secondary)
                        Text(verbatim: permissions.filesystem.joined(separator: ", "))
                            .font(.caption.monospaced()).foregroundStyle(Aizuri.ink)
                    }
                }

                if !permissions.macosTCC.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t("macOS 系统权限：", "macOS permissions:"))
                            .font(.caption.weight(.medium)).foregroundStyle(Aizuri.secondary)
                        ForEach(permissions.macosTCC, id: \.self) { tccKey in
                            let info = tccInfo(tccKey)
                            HStack(spacing: 8) {
                                Image(systemName: info.granted == true ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .font(.caption)
                                    .foregroundStyle(info.granted == true ? Aizuri.jade : Aizuri.warning)
                                Text(info.label).font(.caption)
                                if let granted = info.granted {
                                    Text(granted ? t("已授权", "Allowed") : t("待授权", "Needs access"))
                                        .font(.caption2)
                                        .foregroundStyle(granted ? Aizuri.jade : Aizuri.warning)
                                }
                                Spacer()
                                Button(t("打开系统设置", "Open System Settings")) {
                                    openSystemSettings(pane: info.pane)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Permission Review Card (Used in ConnectorImport for Fresh Install & Hot-Update)

struct OpenConnectorPermissionReview: View {
    @EnvironmentObject private var app: OddotStore
    let draft: OpenConnector.ImportDraft
    let existing: OpenConnector?
    let onCancel: () -> Void
    let onConfirm: () -> Void

    @State private var acknowledged = false
    @State private var visualGuide: OpenConnectorVisualGuideContent?

    private func t(_ zh: String, _ en: String) -> String { app.t(zh, en) }

    private var diff: OpenConnector.PermissionDiff? {
        guard let existing else { return nil }
        return OpenConnector.permissionDiff(from: existing.manifest, to: draft.manifest)
    }

    private var requiresExplicitAck: Bool {
        existing != nil
            ? (diff?.expanded == true)
            : (draft.manifest.permissions.processExec || draft.manifest.permissions.writeTools)
    }

    private var draftHTMLGuideURL: URL? {
        OpenConnector.safeQuickHTMLURL(in: draft.stagingDir, manifest: draft.manifest, english: app.english)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                OpenConnectorLogo(manifest: draft.manifest, packageDir: draft.stagingDir, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: draft.manifest.title(app.english)).font(.headline)
                        OpenConnectorTrustBadge(trust: draft.trust)
                        if let existing {
                            Text(verbatim: "v\(existing.manifest.version) → v\(draft.manifest.version)")
                                .font(.caption2.monospaced().weight(.medium))
                                .foregroundStyle(Aizuri.accent)
                                .padding(.vertical, 2)
                                .padding(.horizontal, 6)
                                .background(Aizuri.accent.opacity(0.10), in: .rect(cornerRadius: 4))
                        } else {
                            Text(verbatim: "v\(draft.manifest.version)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(Aizuri.secondary)
                        }
                        if let converted = draft.convertedFrom {
                            Text(verbatim: converted)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Aizuri.slate)
                                .padding(.vertical, 2)
                                .padding(.horizontal, 6)
                                .background(Aizuri.slate.opacity(0.10), in: .rect(cornerRadius: 4))
                        }
                    }
                    Text(verbatim: draft.sourceFilename)
                        .lineLimit(1).truncationMode(.middle)
                        .font(.caption).foregroundStyle(Aizuri.secondary)
                }
                Spacer()
                Button(t("取消", "Cancel"), action: onCancel)
                    .buttonStyle(QuietPill(compact: true))
                Button(
                    existing != nil
                        ? t("一键热更新", "Hot update")
                        : t("确认安装", "Install"),
                    action: onConfirm
                )
                .buttonStyle(ConnectorPrimary())
                .disabled(requiresExplicitAck && !acknowledged)
            }

            // Hot-Update permission diff banner
            if let diff {
                if !diff.expanded {
                    Label(
                        t(
                            "无新增权限。保留兼容的配置、密钥、同步计划与本地记录。新版不再使用的密钥会被清除。",
                            "No new permissions. Compatible settings, credentials, schedule and records are kept. Retired credentials are removed."
                        ),
                        systemImage: "checkmark.shield.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(Aizuri.jade)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .printSurface(Aizuri.field, radius: 8, edge: Aizuri.jade.opacity(0.45))
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            t("热更新权限扩张提醒：新版本请求了以下新增权限", "Permission expansion alert: this update requests new permissions"),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Aizuri.warning)
                        ForEach(diff.summaryItems(app.english), id: \.self) { line in
                            Text("• " + line).font(.caption).foregroundStyle(Aizuri.ink)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .printSurface(Aizuri.field, radius: 8, edge: Aizuri.warning.opacity(0.60))
                }
            }

            // Red warning banner if process_exec or write_tools is true
            if draft.manifest.permissions.processExec || draft.manifest.permissions.writeTools {
                VStack(alignment: .leading, spacing: 5) {
                    Label(
                        t("高权限提示：请务必确认包来源可信", "Elevated permissions: verify publisher trustworthiness"),
                        systemImage: "exclamationmark.octagon.fill"
                    )
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Aizuri.danger)
                    if draft.manifest.permissions.processExec {
                        Text(
                            t(
                                "• 允许执行本机进程 (process_exec)：仅应在信任该作者代码时安装。",
                                "• Local process execution (process_exec): install only if you trust the package author."
                            )
                        )
                        .font(.caption).foregroundStyle(Aizuri.ink)
                    }
                    if draft.manifest.permissions.writeTools {
                        Text(
                            t(
                                "• 包含外部写操作工具 (write_tools)：奇异点会在每次写入前强制弹窗要求你确认。",
                                "• Declares external write tools (write_tools): Oddot enforces explicit user confirmation before every write."
                            )
                        )
                        .font(.caption).foregroundStyle(Aizuri.ink)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .printSurface(Aizuri.field, radius: 8, edge: Aizuri.danger.opacity(0.55))
            } else if existing == nil {
                SourceWarning()
            }

            Text(verbatim: draft.manifest.scope(app.english))
                .foregroundStyle(Aizuri.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            OpenConnectorPermissionSummary(permissions: draft.manifest.permissions)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .printSurface(Aizuri.well, radius: 8)

            if requiresExplicitAck {
                Toggle(
                    t(
                        "我已核对来源与上述全部权限（含进程执行/写操作/新增权限），确认继续。",
                        "I reviewed the publisher and all requested permissions above and confirm installing."
                    ),
                    isOn: $acknowledged
                )
                .font(.callout)
            }

            if let htmlURL = draftHTMLGuideURL {
                HStack {
                    Button {
                        visualGuide = loadSafeVisualGuide(from: htmlURL, title: draft.manifest.title(app.english))
                    } label: {
                        Label(t("预览可视化指南", "Preview visual guide"), systemImage: "doc.richtext")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
            }

            DisclosureGroup(t("核对指南与说明", "Review guide")) {
                OpenConnectorMarkdownView(
                    markdown: app.english ? draft.guidePreviewEn : draft.guidePreviewZh,
                    packageDir: draft.stagingDir
                )
                .padding(.top, 4)
            }
        }
        .padding(18)
        .printSurface(Aizuri.field)
        .sheet(item: $visualGuide) { guideContent in
            OpenConnectorVisualGuideSheet(content: guideContent).environmentObject(app)
        }
    }
}

// MARK: - Smart Paste & Port Probe Utilities

enum OpenSmartPaste {
    struct Parsed {
        var secret: String?
        var endpoint: String?
    }

    private static let credentialNames: Set<String> = [
        "key", "ak", "access_token", "token", "api_key", "apikey", "api-key", "password", "secret", "auth", "authorization"
    ]

    static func hasCredentials(in value: String, queryKey: String? = nil) -> Bool {
        guard let url = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        return url.user != nil || url.password != nil || (url.queryItems ?? []).contains {
            credentialNames.contains($0.name.lowercased()) || $0.name.lowercased() == queryKey?.lowercased()
        }
    }

    static func parse(_ raw: String, queryKey: String? = nil) -> Parsed {
        var result = extract(raw)
        guard let endpoint = result.endpoint, var url = URLComponents(string: endpoint),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil else {
            return Parsed(secret: result.secret)
        }
        // Never copy query credentials into the visible URL, persisted scope or receipt.
        let items = url.queryItems ?? []
        let publicItems = items.filter { item in
            let name = item.name.lowercased()
            guard credentialNames.contains(name) || name == queryKey?.lowercased() else { return true }
            if result.secret == nil { result.secret = item.value }
            return false
        }
        if publicItems.count != items.count {
            url.queryItems = publicItems.isEmpty ? nil : publicItems
        }
        url.fragment = nil
        result.endpoint = url.string
        return result
    }

    private static func extract(_ raw: String) -> Parsed {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Parsed() }

        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var foundSecret: String?
            var foundURL: String?
            func scan(_ dict: [String: Any]) {
                if foundURL == nil {
                    for k in ["url", "serverUrl", "endpoint", "base_url", "baseUrl"] {
                        if let u = dict[k] as? String, !u.isEmpty { foundURL = u; break }
                    }
                }
                if let headers = dict["headers"] as? [String: Any] {
                    for (hk, hv) in headers {
                        guard let v = hv as? String, !v.isEmpty else { continue }
                        let low = hk.lowercased()
                        if foundSecret == nil && (low == "authorization" || low.contains("key") || low.contains("token")) {
                            foundSecret = stripBearer(v)
                        }
                    }
                }
                if let env = dict["env"] as? [String: Any] {
                    for (ek, ev) in env {
                        guard let v = ev as? String, !v.isEmpty else { continue }
                        let low = ek.lowercased()
                        if foundSecret == nil && (low.contains("key") || low.contains("token") || low.contains("secret")) {
                            foundSecret = v
                        }
                    }
                }
                for k in ["token", "api_key", "apiKey", "access_token", "secret", "key", "ak"] {
                    if foundSecret == nil, let v = dict[k] as? String, !v.isEmpty {
                        foundSecret = stripBearer(v)
                    }
                }
                if let servers = (dict["mcpServers"] as? [String: Any]) ?? (dict["mcp_servers"] as? [String: Any]) {
                    for (_, sub) in servers {
                        if let subDict = sub as? [String: Any] { scan(subDict) }
                    }
                }
            }
            scan(obj)
            if foundSecret != nil || foundURL != nil { return Parsed(secret: foundSecret, endpoint: foundURL) }
        }

        if trimmed.lowercased().contains("curl ") || trimmed.contains("-H ") || trimmed.contains("--header") {
            var foundSecret: String?
            var foundURL: String?
            if let regex = try? NSRegularExpression(pattern: #"(?:-H|--header)\s+['"]([^'"]+)['"]"#) {
                let ns = trimmed as NSString
                for m in regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                    let header = ns.substring(with: m.range(at: 1))
                    guard let colon = header.firstIndex(of: ":") else { continue }
                    let name = header[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if foundSecret == nil && (name == "authorization" || name.contains("key") || name.contains("token")) {
                        foundSecret = stripBearer(val)
                    }
                }
            }
            if let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s'"\\]+"#) {
                let ns = trimmed as NSString
                if let m = urlRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                    foundURL = ns.substring(with: m.range)
                }
            }
            if foundSecret != nil || foundURL != nil { return Parsed(secret: foundSecret, endpoint: foundURL) }
        }

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return Parsed(endpoint: trimmed)
        }

        let firstLine = trimmed.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmed
        return Parsed(secret: stripBearer(firstLine), endpoint: nil)
    }

    private static func stripBearer(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("bearer ") {
            return String(t.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t
    }

}

private enum OpenPortProbe {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private let connection: NWConnection
        private let continuation: CheckedContinuation<Bool, Never>

        init(connection: NWConnection, continuation: CheckedContinuation<Bool, Never>) {
            self.connection = connection
            self.continuation = continuation
        }

        func finish(_ ok: Bool) {
            lock.lock()
            let wasDone = done
            done = true
            lock.unlock()
            if !wasDone {
                connection.cancel()
                continuation.resume(returning: ok)
            }
        }
    }

    static func probe(_ port: UInt16, timeoutMs: Int = 200) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "oddot.open.probe.\(port)")
            let conn = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
            let gate = Gate(connection: conn, continuation: continuation)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: gate.finish(true)
                case .failed, .cancelled: gate.finish(false)
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
                gate.finish(false)
            }
        }
    }

    static func discover(_ targets: [OpenConnectorUserField.PortTarget]) async -> [OpenConnectorUserField.PortTarget] {
        guard !targets.isEmpty else { return [] }
        var found = [OpenConnectorUserField.PortTarget]()
        await withTaskGroup(of: (OpenConnectorUserField.PortTarget, Bool).self) { group in
            for target in targets {
                group.addTask { (target, await probe(target.port, timeoutMs: 200)) }
            }
            for await (target, ok) in group where ok {
                found.append(target)
            }
        }
        return found.sorted { $0.port < $1.port }
    }
}

// MARK: - Package Markdown Renderer (Supports Safe Relative Images in package/images/)

private struct OpenConnectorMarkdownView: View {
    let markdown: String
    let packageDir: URL

    private enum Segment: Identifiable {
        case text(Int, String)
        case image(Int, alt: String, path: String)

        var id: Int {
            switch self {
            case .text(let i, _): return i
            case .image(let i, _, _): return i
            }
        }
    }

    private var segments: [Segment] {
        let lines = markdown.components(separatedBy: "\n")
        var result = [Segment]()
        var buffer = [String]()
        var counter = 0
        let imgRegex = try? NSRegularExpression(pattern: #"^!\[([^\]]*)\]\(([^)]+)\)\s*$"#)

        func flushText() {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(.text(counter, joined))
                counter += 1
            }
            buffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let regex = imgRegex,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let altRange = Range(match.range(at: 1), in: trimmed),
               let pathRange = Range(match.range(at: 2), in: trimmed) {
                flushText()
                result.append(.image(counter, alt: String(trimmed[altRange]), path: String(trimmed[pathRange])))
                counter += 1
            } else {
                buffer.append(line)
            }
        }
        flushText()
        return result
    }

    private static func safeImage(at relPath: String, in packageDir: URL) -> NSImage? {
        guard let url = OpenConnector.safePackageFile(in: packageDir, relative: relPath),
              let attrs = try? url.resourceValues(forKeys: [.fileSizeKey]),
              (attrs.fileSize ?? 0) <= OpenConnector.maxJSONBytes
        else { return nil }
        let ext = url.pathExtension.lowercased()
        guard ["png", "jpg", "jpeg", "gif", "webp", "svg"].contains(ext) else { return nil }
        if ext == "svg" {
            guard let data = try? Data(contentsOf: url),
                  let svgText = String(data: data, encoding: .utf8),
                  (try? OpenConnector.validateSVG(svgText)) != nil
            else { return nil }
            return NSImage(data: data)
        }
        return NSImage(contentsOf: url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(segments) { segment in
                switch segment {
                case .text(_, let block):
                    ConnectorGuide(text: block, raw: false)
                case .image(_, let alt, let relPath):
                    if let img = Self.safeImage(at: relPath, in: packageDir) {
                        VStack(alignment: .leading, spacing: 4) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: 520, maxHeight: 280)
                                .clipShape(.rect(cornerRadius: 8))
                            if !alt.isEmpty {
                                Text(verbatim: alt).font(.caption).foregroundStyle(Aizuri.secondary)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - OpenConnectorPanel (Main Installed Connector Sheet)

struct OpenConnectorPanel: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var hub = ConnectorHub.shared
    @ObservedObject private var refresh = OpenConnectorRefresh.shared
    @ObservedObject private var catalogCache = OpenConnectorCatalogCache.shared

    let initial: OpenConnector

    @State private var tab = 0
    @State private var scopeText = ""
    @State private var fieldValues: [String: String] = [:]
    @State private var secretInputs: [String: String] = [:]
    @State private var savedSecretKeys = Set<String>()
    @State private var discoveredPorts: [String: [OpenConnectorUserField.PortTarget]] = [:]
    @State private var showPermissions = false
    @State private var recentEvents: [OpenConnector.SnapshotEvent] = []
    @State private var syncedTools: [LiveMCP.ToolRecord] = []
    @State private var statusMessage = ""
    @State private var removing = false
    @State private var disconnecting = false
    @State private var testing = false
    @State private var deletingKey: String?
    @State private var dropTargeted = false
    @State private var visualGuide: OpenConnectorVisualGuideContent?

    private func t(_ zh: String, _ en: String) -> String { app.t(zh, en) }

    private var item: ConnectorInfo {
        hub.items.first { $0.id == initial.id } ?? initial.info
    }

    private var connector: OpenConnector {
        item.openConnector ?? initial
    }

    private var manifest: OpenConnectorManifest { connector.manifest }
    private var packageDir: URL { OpenConnector.packageURL(root: hub.root, slug: connector.slug) }
    private var working: Bool { testing || refresh.active.contains(connector.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 12) {
                OpenConnectorLogo(manifest: manifest, packageDir: packageDir, size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: manifest.title(app.english)).font(.title2.bold()).lineLimit(1)
                        Text(verbatim: "v\(manifest.version)")
                            .font(.caption.monospaced())
                            .foregroundStyle(Aizuri.secondary)
                        OpenConnectorTrustBadge(trust: connector.trust)
                        if let update = catalogCache.update(for: connector) {
                            Button(t("热更新 v\(update.version)", "Hot update v\(update.version)")) {
                                Task {
                                    let ok = await catalogCache.stageV2Package(update)
                                    if ok { dismiss() }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            .disabled(catalogCache.stagingID != nil)
                        }
                    }
                    Text(verbatim: manifest.scope(app.english))
                        .font(.callout).foregroundStyle(Aizuri.secondary).lineLimit(1)
                }
                Spacer()
                if item.connected || !item.selected {
                    Toggle(
                        t("用于奇异点", "Use in Oddot"),
                        isOn: Binding(get: { item.selected }, set: { hub.setSelected(item.id, $0) })
                    ).toggleStyle(.switch)
                }
                Button(t("关闭", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }

            // Permissions Disclosure
            DisclosureGroup(isExpanded: $showPermissions) {
                OpenConnectorPermissionSummary(permissions: manifest.permissions)
                    .padding(.top, 6)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield").foregroundStyle(app.accent)
                    Text(t("权限与安全边界", "Permissions & security")).font(.callout.weight(.medium))
                    Spacer()
                    OpenConnectorPermissionSummary(permissions: manifest.permissions, compact: true)
                }
            }
            .padding(10)
            .printSurface(Aizuri.well, radius: 8)

            // Segmented tabs
            Picker(t("面板分页", "Panel tabs"), selection: $tab) {
                Text(t("配置与指南", "Setup & guide")).tag(0)
                Text(t("Agent / 工具", "Agent & tools")).tag(1)
                if item.enabled { Text(t("本机记录", "Records")).tag(2) }
                Text(t("同步计划", "Schedule")).tag(3)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case 0: setupAndGuideTab
                    case 1: agentAndToolsTab
                    case 2: recordsTab
                    default: scheduleTab
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 6)
            }

            if !statusMessage.isEmpty {
                Text(verbatim: statusMessage)
                    .font(.callout)
                    .foregroundStyle(item.issue ? Aizuri.warning : Aizuri.secondary)
                    .textSelection(.enabled)
                    .lineLimit(3)
            }

            Divider()

            // Footer
            HStack(spacing: 10) {
                Button(t("移除", "Remove"), role: .destructive) {
                    removing = true
                }
                .disabled(working)

                if item.connected {
                    Button(t("断开", "Disconnect")) {
                        disconnecting = true
                    }
                    .buttonStyle(QuietPill(compact: true))
                    .disabled(working)
                }

                Spacer()

                if working {
                    ProgressView().controlSize(.small)
                }

                Button(t("测试连接", "Test connection")) {
                    Task { await testConnection() }
                }
                .disabled(working || !item.selected)
                .help(t("按当前权限运行连接器，包括已授权的本机命令。本次配置、密钥和快照不会保存。",
                        "Runs the connector with its granted permissions, including approved local commands. Settings, credentials and snapshots are not saved."))

                Button(item.connected ? t("保存并同步", "Save & sync") : t("连接并同步", "Connect and sync")) {
                    Task { await runSync() }
                }
                .buttonStyle(SheetPrimary())
                .disabled(working || !item.selected)
            }
            .sheetControls()
        }
        .padding(23)
        .sheetBounds(width: 660, height: 640)
        .sheetTint(app.accent)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(app.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .padding(6)
                .opacity(dropTargeted ? 0.9 : 0)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .onAppear {
            loadState()
        }
        .onChange(of: item.enabled) { _, enabled in
            if !enabled && tab == 2 { tab = 0 }
            loadPreview()
        }
        .alert(t("删除已存密钥？", "Delete saved credential?"), isPresented: Binding(
            get: { deletingKey != nil }, set: { if !$0 { deletingKey = nil } }
        ), presenting: deletingKey) { key in
            Button(t("取消", "Cancel"), role: .cancel) {}
            Button(t("删除", "Delete"), role: .destructive) {
                do {
                    try OpenConnector.secret(root: hub.root, slug: connector.slug, key: key, remove: true)
                    secretInputs[key] = nil
                    savedSecretKeys.remove(key)
                    statusMessage = t("已从钥匙串删除密钥。", "Credential deleted from Keychain.")
                } catch {
                    statusMessage = OpenConnector.Problem.keychain.message(app.english)
                }
            }
        } message: { _ in
            Text(t("下次使用此凭据前需要重新输入。", "Enter this credential again before the next use."))
        }
        .sheet(item: $visualGuide) { guideContent in
            OpenConnectorVisualGuideSheet(content: guideContent).environmentObject(app)
        }
        .alert(t("断开此连接器？", "Disconnect this connector?"), isPresented: $disconnecting) {
            Button(t("取消", "Cancel"), role: .cancel) {}
            Button(t("断开", "Disconnect"), role: .destructive) {
                Task {
                    do {
                        try OpenConnector.disconnect(slug: connector.slug, root: hub.root)
                        secretInputs = [:]
                        await hub.refreshAndWait()
                        loadState()
                        statusMessage = t("已断开连接并清除凭据，安装包仍保留。", "Disconnected and cleared credentials. Installed package kept.")
                    } catch {
                        statusMessage = t("断开失败，请检查文件与钥匙串权限。", "Failed to disconnect. Check file and Keychain permissions.")
                    }
                }
            }
        } message: {
            Text(
                t(
                    "断开后清除密钥，隐藏本地记录。同一来源重新连接时继续同步。移除连接器才会清除保留的快照。",
                    "Clears credentials and hides local records. Reconnect the same source to continue. Remove to erase the saved snapshot."
                )
            )
        }
        .alert(t("移除这个开放连接器？", "Remove this open connector?"), isPresented: $removing) {
            Button(t("取消", "Cancel"), role: .cancel) {}
            Button(t("移除", "Remove"), role: .destructive) {
                do {
                    try hub.removeOpenConnector(connector)
                    dismiss()
                } catch {
                    statusMessage = t("移除失败，请检查文件与钥匙串权限。", "Failed to remove. Check file and Keychain permissions.")
                }
            }
        } message: {
            Text(
                t(
                    "将删除此连接器的包文件、本地缓存快照与专属钥匙串凭据。",
                    "Removes the connector package, local snapshot cache, and its isolated Keychain credentials."
                )
            )
        }
    }

    // MARK: - Tab 0: Quick-Connect Card + Dynamic user_config Form + Guide

    @ViewBuilder
    private var setupAndGuideTab: some View {
        quickConnectCard
        dynamicConfigForm.disabled(working)
        let guideText = connector.readGuide(agent: false, english: app.english)
        if !guideText.isEmpty {
            Divider()
            Text(t("使用指南", "User guide")).font(.headline)
            OpenConnectorMarkdownView(markdown: guideText, packageDir: packageDir)
        }
    }

    @ViewBuilder
    private var quickConnectCard: some View {
        let steps = manifest.quickSteps ?? []
        let htmlURL = connector.safeQuickHTMLURL(english: app.english)
        if !steps.isEmpty || manifest.estimatedClicks != nil || htmlURL != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill").foregroundStyle(app.accent)
                    Text(t("极速接入步骤", "Quick connect")).font(.headline)
                    if let clicks = manifest.estimatedClicks ?? (steps.isEmpty ? nil : steps.count) {
                        Text(t("⚡ \(clicks) 次点击", "⚡ \(clicks) clicks"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Aizuri.jade)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 7)
                            .background(Aizuri.jade.opacity(0.11), in: .capsule)
                    }
                    Spacer()
                    if let htmlURL {
                        Button {
                            visualGuide = loadSafeVisualGuide(from: htmlURL, title: manifest.title(app.english))
                        } label: {
                            Label(t("可视化指南", "Visual guide"), systemImage: "doc.richtext")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                ForEach(Array(steps.prefix(5).enumerated()), id: \.offset) { idx, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(idx + 1)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(app.accent)
                            .frame(width: 18, height: 18)
                            .background(app.accent.opacity(0.12), in: .rect(cornerRadius: 4))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: step.title(app.english)).font(.callout.weight(.medium))
                            let detail = step.detail(app.english)
                            if !detail.isEmpty {
                                Text(verbatim: detail).font(.caption).foregroundStyle(Aizuri.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        if let raw = step.actionUrl, let url = URL(string: raw), url.scheme?.lowercased() == "https" {
                            Link(destination: url) {
                                Label(step.actionLabel(app.english), systemImage: "arrow.up.right.square")
                                    .font(.caption)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .printSurface(Aizuri.field, radius: 9)
        }
    }

    @ViewBuilder
    private var dynamicConfigForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            if manifest.userConfig.isEmpty {
                if manifest.runtime.type == .remoteMCP && manifest.permissions.localNetwork {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("服务地址 / 范围", "Service URL / Scope")).font(.callout.weight(.medium))
                        TextField(t("例如 http://127.0.0.1:8080/mcp", "e.g. http://127.0.0.1:8080/mcp"), text: $scopeText)
                            .insetField()
                    }
                }
            } else {
                ForEach(manifest.userConfig) { field in
                    fieldView(for: field)
                }
            }
        }
    }

    @ViewBuilder
    private func fieldView(for field: OpenConnectorUserField) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: field.title(app.english)).font(.callout.weight(.medium))
                if field.required {
                    Text("*").foregroundStyle(Aizuri.warning).font(.callout.bold())
                }
                if field.sensitive && savedSecretKeys.contains(field.id) {
                    Text(t("已存入钥匙串", "Saved in Keychain"))
                        .font(.caption2)
                        .foregroundStyle(Aizuri.jade)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 6)
                        .background(Aizuri.jade.opacity(0.10), in: .rect(cornerRadius: 4))
                Button(t("删除密钥", "Delete credential"), role: .destructive) { deletingKey = field.id }
                    .controlSize(.small)
                }
                Spacer()
                if field.type == .toggle {
                    Toggle(
                        field.title(app.english),
                        isOn: Binding(
                            get: { (fieldValues[field.id] ?? field.defaultValue ?? "false").lowercased() == "true" },
                            set: { fieldValues[field.id] = $0 ? "true" : "false" }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                } else if let rawPortal = field.portalURL,
                   let portalURL = URL(string: rawPortal),
                   portalURL.scheme?.lowercased() == "https" {
                    Link(destination: portalURL) {
                        Label(field.portalLabel(app.english), systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                }
            }
            if let desc = field.detail(app.english), !desc.isEmpty {
                Text(verbatim: desc).font(.caption).foregroundStyle(Aizuri.secondary)
            }

            switch field.type {
            case .secret:
                HStack(spacing: 6) {
                    SecureField(
                        field.placeholder(app.english).isEmpty
                            ? t("输入密钥（仅存本机钥匙串）", "Enter secret (stored in Keychain)")
                            : field.placeholder(app.english),
                        text: Binding(
                            get: { secretInputs[field.id] ?? "" },
                            set: { secretInputs[field.id] = $0 }
                        )
                    )
                    .insetField()
                    Button {
                        smartPaste(into: field)
                    } label: {
                        Label(t("智能粘贴", "Smart paste"), systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .text, .url:
                HStack(spacing: 6) {
                    TextField(
                        field.placeholder(app.english),
                        text: Binding(
                            get: { fieldValues[field.id] ?? "" },
                            set: { fieldValues[field.id] = $0 }
                        )
                    )
                    .insetField()
                    if field.smartPaste == true {
                        Button {
                            smartPaste(into: field)
                        } label: {
                            Label(t("智能粘贴", "Smart paste"), systemImage: "sparkles")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

            case .file, .directory:
                HStack(spacing: 6) {
                    TextField(
                        field.placeholder(app.english).isEmpty
                            ? t("选择文件/目录，或直接拖入窗口", "Choose path or drop file here")
                            : field.placeholder(app.english),
                        text: Binding(
                            get: { fieldValues[field.id] ?? "" },
                            set: { fieldValues[field.id] = $0 }
                        )
                    )
                    .insetField()
                    Button(t("选择", "Choose")) {
                        choosePath(for: field)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button(t("导入目录", "Imports folder")) {
                        detectOddotImportsFolder(for: field)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(t("自动检测 ~/Documents/Oddot-Imports/\(connector.slug)/", "Auto-detect ~/Documents/Oddot-Imports/\(connector.slug)/"))
                    if field.type == .file {
                        Button(t("扫描「下载」", "Scan Downloads")) {
                            scanDownloads(for: field)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

            case .clipboard:
                HStack(spacing: 8) {
                    TextField(
                        field.placeholder(app.english).isEmpty
                            ? t("点击右侧按钮从剪贴板导入", "Click to import from clipboard")
                            : field.placeholder(app.english),
                        text: Binding(
                            get: { fieldValues[field.id] ?? "" },
                            set: { fieldValues[field.id] = $0 }
                        )
                    )
                    .insetField()
                    Button {
                        importClipboard(for: field)
                    } label: {
                        Label(t("从剪贴板导入", "Import clipboard"), systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .localPortProbe:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TextField(
                            field.placeholder(app.english).isEmpty
                                ? t("例如 http://127.0.0.1:8080/mcp", "e.g. http://127.0.0.1:8080/mcp")
                                : field.placeholder(app.english),
                            text: Binding(
                                get: { fieldValues[field.id] ?? "" },
                                set: { fieldValues[field.id] = $0 }
                            )
                        )
                        .insetField()
                        if manifest.permissions.localNetwork {
                            Button {
                                Task {
                                    let rawTargets = field.effectiveProbeTargets.isEmpty
                                        ? [
                                            OpenConnectorUserField.PortTarget(port: 8080, label: ":8080", url: "http://127.0.0.1:8080/mcp"),
                                            OpenConnectorUserField.PortTarget(port: 3000, label: ":3000", url: "http://127.0.0.1:3000/mcp"),
                                        ]
                                        : field.effectiveProbeTargets
                                    // Validate every candidate URL with LiveMCP.validateDynamicLocalEndpoint
                                    let safeTargets = rawTargets.filter { target in
                                        guard let u = URL(string: target.url) else { return false }
                                        return (try? LiveMCP.validateDynamicLocalEndpoint(u)) != nil
                                    }
                                    let found = await OpenPortProbe.discover(safeTargets)
                                    discoveredPorts[field.id] = found
                                    if found.isEmpty {
                                        statusMessage = t("未检测到运行中的本机目标端口。", "No matching local service ports responded.")
                                    } else {
                                        statusMessage = t("已发现 \(found.count) 个本机服务，点击下方标签即可填入。", "Found \(found.count) local service(s). Click a chip to fill.")
                                    }
                                }
                            } label: {
                                Label(t("探测本机端口", "Probe local ports"), systemImage: "dot.radiowaves.left.and.right")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    if !manifest.permissions.localNetwork {
                        Text(t("此连接器未声明本地网络权限，端口探测已禁用。", "Port probing is disabled because local_network permission is not declared."))
                            .font(.caption)
                            .foregroundStyle(Aizuri.secondary)
                    } else if let found = discoveredPorts[field.id], !found.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(found) { target in
                                Button(target.label) {
                                    if let u = URL(string: target.url),
                                       (try? LiveMCP.validateDynamicLocalEndpoint(u)) != nil {
                                        fieldValues[field.id] = target.url
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .tint(Aizuri.jade)
                            }
                        }
                    }
                }

            case .select:
                let opts = field.options ?? []
                Picker(
                    field.title(app.english),
                    selection: Binding(
                        get: { fieldValues[field.id] ?? opts.first?.value ?? "" },
                        set: { fieldValues[field.id] = $0 }
                    )
                ) {
                    ForEach(opts) { opt in
                        Text(verbatim: opt.label(app.english)).tag(opt.value)
                    }
                }
                .labelsHidden()

            case .toggle:
                EmptyView()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .printSurface(Aizuri.field, radius: 8)
    }

    // MARK: - Tab 1: Agent / Skill & Live MCP Tools

    @ViewBuilder
    private var agentAndToolsTab: some View {
        let agentText = connector.readGuide(agent: true, english: app.english)
        if !syncedTools.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("已同步的实时 MCP 工具 (\(syncedTools.count))", "Synced live MCP tools (\(syncedTools.count))"))
                    .font(.headline)
                ForEach(syncedTools, id: \.name) { tool in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: tool.name).font(.callout.monospaced().weight(.semibold))
                            if !tool.description.isEmpty {
                                Text(verbatim: tool.description).font(.caption).foregroundStyle(Aizuri.secondary).lineLimit(2)
                            }
                        }
                        Spacer()
                        let riskTint: Color = tool.risk == .read ? Aizuri.jade : (tool.risk == .mutating ? Aizuri.warning : Aizuri.danger)
                        Text(tool.risk == .read ? t("只读", "Read") : (tool.risk == .mutating ? t("写入 · 需确认", "Write · Confirm") : t("高危 · 需确认", "High risk")))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(riskTint)
                            .padding(.vertical, 2).padding(.horizontal, 6)
                            .background(riskTint.opacity(0.11), in: .rect(cornerRadius: 4))
                    }
                    .padding(9)
                    .printSurface(Aizuri.field, radius: 7)
                }
            }
        }
        if !agentText.isEmpty {
            Text(t("Agent / Skill 指引", "Agent / Skill guide")).font(.headline)
            OpenConnectorMarkdownView(markdown: agentText, packageDir: packageDir)
        } else if syncedTools.isEmpty {
            ContentUnavailableView(
                t("暂无 Agent 说明或已同步工具", "No agent guide or synced tools yet"),
                systemImage: "sparkles"
            )
        }
    }

    // MARK: - Tab 2: Recent Local Records

    @ViewBuilder
    private var recordsTab: some View {
        if recentEvents.isEmpty {
            ContentUnavailableView(
                item.connected
                    ? t("当前快照中无文本事件记录（MCP 工具请在「Agent / 工具」查看）", "No event records in snapshot (see Agent & tools for live MCP tools)")
                    : t("尚未同步。点击下方「连接并同步」开始读取。", "Not synced yet. Click Connect and sync below."),
                systemImage: "tray"
            )
        } else {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(recentEvents, id: \.id) { ev in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(verbatim: ev.title.isEmpty ? ev.id : ev.title).font(.headline).lineLimit(1)
                            Spacer()
                            if let ts = ev.ts {
                                Text(Date(timeIntervalSince1970: Double(ts) / 1000.0).formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(Aizuri.secondary)
                            }
                        }
                        if !ev.body.isEmpty {
                            Text(verbatim: ev.body).font(.callout).foregroundStyle(Aizuri.secondary).lineLimit(4)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .printSurface(Aizuri.field, radius: 7)
                }
            }
            .textSelection(.enabled)
        }
    }

    // MARK: - Tab 3: Schedule & Metadata

    @ViewBuilder
    private var scheduleTab: some View {
        if item.connected {
            TimingControl(hub: hub, item: item)
                .padding(12)
                .printSurface(Aizuri.well, radius: 8)
            if let rec = connector.receipt {
                Label(
                    "\(rec.count) " + t("条记录/工具", "records / tools") + " · " + rec.date.formatted(),
                    systemImage: "checkmark.circle"
                )
                .font(.callout)
                .foregroundStyle(Aizuri.secondary)
            }
        } else {
            Text(t("完成首次连接并同步后，可在此设置定时刷新频率。", "Complete your first sync to configure scheduled refreshes."))
                .font(.callout).foregroundStyle(Aizuri.secondary)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text(t("包元数据", "Package metadata")).font(.headline)
            LabeledContent(t("连接器 ID", "Connector ID"), value: connector.id)
            LabeledContent(t("运行模式", "Runtime"), value: manifest.runtime.type.rawValue)
            LabeledContent(t("版本", "Version"), value: manifest.version)
            if let author = manifest.author {
                LabeledContent(t("作者", "Author"), value: author.name)
            }
            if let license = manifest.license {
                LabeledContent(t("协议", "License"), value: license)
            }
            if let homepage = manifest.homepage, let url = URL(string: homepage), url.scheme?.lowercased() == "https" {
                Link(destination: url) {
                    Label(homepage, systemImage: "link").font(.caption)
                }
            }
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .printSurface(Aizuri.field, radius: 8)
    }

    // MARK: - Actions & Helpers

    private func loadState() {
        scopeText = connector.config.scope
        var vals = connector.config.values
        for field in manifest.userConfig {
            if !field.sensitive,
               field.type != .secret,
               field.type != .file,
               field.type != .directory,
               field.type != .clipboard,
               vals[field.id] == nil {
                vals[field.id] = field.defaultValue
                    ?? (field.type == .select ? field.options?.first?.value : nil)
                    ?? (field.type == .toggle ? "false" : nil)
            }
        }
        fieldValues = vals
        savedSecretKeys = Set(OpenConnector.allSecrets(root: hub.root, manifest: manifest).keys)
        loadPreview()
        if let code = connector.failureCode {
            statusMessage = OpenConnector.Problem.syncFailed(code).message(app.english)
        }
    }

    private func loadPreview() {
        recentEvents = item.enabled ? connector.readRecentEvents(limit: 20) : []
        syncedTools = item.enabled ? LiveMCP.loadSnapshotTools(root: hub.root, connector: connector.id) : []
    }

    private func testConnection() async {
        guard !working, item.selected else { return }
        testing = true
        defer { testing = false }
        let current = connector, values = fieldValues, secrets = secretInputs
        let scope = current.editedScope(scopeText, values: values)
        do {
            let result = try await Task.detached(priority: .utility) {
                try await current.sync(root: current.root, scope: scope, configValues: values,
                                       newSecrets: secrets, testOnly: true)
            }.value
            switch current.manifest.runtime.type {
            case .stdioMCP, .remoteMCP:
                statusMessage = t("已发现 \(result.count) 个工具，未调用工具或验证数据读取。未保存更改。",
                                  "Discovered \(result.count) tools. Data access was not tested. No changes saved.")
            case .syncCommand, .declarative:
                statusMessage = t("测试成功，共 \(result.count) 条记录。未保存更改。",
                                  "Test succeeded with \(result.count) records. Changes were not saved.")
            }
        } catch let problem as OpenConnector.Problem {
            statusMessage = problem.message(app.english)
        } catch {
            statusMessage = t("连接测试失败，请检查配置。", "Connection test failed. Check your settings.")
        }
    }

    private func runSync() async {
        guard !working, item.selected else { return }
        statusMessage = ""
        let effectiveScope = connector.editedScope(scopeText, values: fieldValues)
        let ok = await refresh.sync(
            connector,
            root: hub.root,
            scope: effectiveScope,
            configValues: fieldValues,
            newSecrets: secretInputs
        )
        if ok {
            secretInputs = [:]
        }
        await hub.refreshAndWait()
        if ok {
            loadState()
            statusMessage = t("同步完成。", "Sync completed.")
        } else {
            let code = refresh.errors[connector.id] ?? "sync"
            statusMessage = OpenConnector.Problem.syncFailed(code).message(app.english)
        }
    }

    private func smartPaste(into field: OpenConnectorUserField) {
        guard let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            statusMessage = t("剪贴板中没有文本。", "Clipboard has no text.")
            return
        }
        let parsed = OpenSmartPaste.parse(raw, queryKey: manifest.runtime.auth?.queryParam)
        var extracted = false
        switch field.type {
        case .secret:
            if let sec = parsed.secret, !sec.isEmpty {
                secretInputs[field.id] = sec
                extracted = true
            }
            if let ep = parsed.endpoint,
               let urlField = manifest.userConfig.first(where: { $0.type == .url || $0.type == .localPortProbe }),
               (fieldValues[urlField.id] ?? "").isEmpty {
                fieldValues[urlField.id] = ep
                extracted = true
            }
        case .url:
            if let ep = parsed.endpoint, !ep.isEmpty {
                fieldValues[field.id] = ep
                extracted = true
            }
            if let sec = parsed.secret, !sec.isEmpty,
               let secField = manifest.userConfig.first(where: { $0.type == .secret }),
               (secretInputs[secField.id] ?? "").isEmpty {
                secretInputs[secField.id] = sec
                extracted = true
            }
        default:
            if let value = parsed.endpoint, !value.isEmpty {
                fieldValues[field.id] = value
                extracted = true
            }
        }
        if extracted {
            statusMessage = t("已从剪贴板智能提取配置内容。", "Extracted value from clipboard.")
        } else {
            statusMessage = t("未能从剪贴板中识别到有效凭据或链接。", "No valid credential or URL could be extracted from clipboard.")
        }
    }

    private func normalizedAllowedExtensions(for field: OpenConnectorUserField) -> Set<String> {
        let raw = (field.allowedExtensions?.isEmpty == false ? field.allowedExtensions : nil)
            ?? manifest.runtime.fileExtensions
            ?? []
        return Set(
            raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: ".", with: "") }
                .filter { !$0.isEmpty }
        )
    }

    private func choosePath(for field: OpenConnectorUserField) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = field.type == .file
        panel.canChooseDirectories = field.type == .directory
        panel.allowsMultipleSelection = false
        let exts = normalizedAllowedExtensions(for: field)
        if field.type == .file, !exts.isEmpty {
            let types = exts.compactMap { UTType(filenameExtension: $0) }
            if !types.isEmpty { panel.allowedContentTypes = types }
        }
        if panel.runModal() == .OK, let url = panel.url {
            fieldValues[field.id] = url.path
            statusMessage = t("已选择：\(url.lastPathComponent)", "Selected: \(url.lastPathComponent)")
        }
    }

    private func detectOddotImportsFolder(for field: OpenConnectorUserField) {
        let fm = FileManager.default
        let importsRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents", isDirectory: true)
            .appendingPathComponent("Oddot-Imports", isDirectory: true)
        let slugFolder = importsRoot.appendingPathComponent(connector.slug, isDirectory: true)
        guard (try? importsRoot.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let vals = try? slugFolder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              vals.isDirectory == true, vals.isSymbolicLink != true
        else {
            statusMessage = t(
                "未找到 ~/Documents/Oddot-Imports/\(connector.slug)/，请先创建并放入导出文件。",
                "Folder ~/Documents/Oddot-Imports/\(connector.slug)/ not found."
            )
            return
        }
        if field.type == .directory {
            fieldValues[field.id] = slugFolder.path
            statusMessage = t("已自动填入导入目录：\(slugFolder.lastPathComponent)", "Detected imports folder: \(slugFolder.lastPathComponent)")
            return
        }
        let allowed = normalizedAllowedExtensions(for: field)
        guard let entries = try? fm.contentsOfDirectory(
            at: slugFolder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            statusMessage = t("无法读取导入目录。", "Could not read imports folder.")
            return
        }
        var best: (URL, Date)?
        for url in entries {
            guard let ev = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  ev.isRegularFile == true, ev.isSymbolicLink != true
            else { continue }
            if !allowed.isEmpty && !allowed.contains(url.pathExtension.lowercased()) { continue }
            let mod = ev.contentModificationDate ?? .distantPast
            if best == nil || mod > best!.1 { best = (url, mod) }
        }
        if let found = best?.0 {
            fieldValues[field.id] = found.path
            statusMessage = t("已在导入目录找到：\(found.lastPathComponent)", "Found in imports folder: \(found.lastPathComponent)")
        } else {
            statusMessage = t("导入目录中未找到匹配文件。", "No matching file found in imports folder.")
        }
    }

    private func scanDownloads(for field: OpenConnectorUserField) {
        let allowed = normalizedAllowedExtensions(for: field)
        guard !allowed.isEmpty else {
            statusMessage = t("该字段未声明允许的文件扩展名，请手动选择文件。", "No allowed file extensions declared. Please choose a file manually.")
            return
        }
        let fm = FileManager.default
        let downloads = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: downloads,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            statusMessage = t("无法读取「下载」目录。", "Could not read Downloads folder.")
            return
        }
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        var best: (URL, Date)?
        for url in entries {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  vals.isRegularFile == true, vals.isSymbolicLink != true
            else { continue }
            guard allowed.contains(url.pathExtension.lowercased()) else { continue }
            let mod = vals.contentModificationDate ?? .distantPast
            guard mod >= cutoff else { continue }
            if best == nil || mod > best!.1 { best = (url, mod) }
        }
        if let found = best?.0 {
            fieldValues[field.id] = found.path
            statusMessage = t("已在「下载」找到：\(found.lastPathComponent)", "Found in Downloads: \(found.lastPathComponent)")
        } else {
            statusMessage = t("「下载」目录近 30 天内未找到匹配文件。", "No matching file found in Downloads from the last 30 days.")
        }
    }

    private func importClipboard(for field: OpenConnectorUserField) {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else {
            statusMessage = t("剪贴板为空。", "Clipboard is empty.")
            return
        }
        fieldValues[field.id] = text
        statusMessage = t("已从剪贴板导入内容。", "Imported content from clipboard.")
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }),
              let targetField = manifest.userConfig.first(where: { $0.type == .file || $0.type == .directory })
        else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else if let direct = item as? URL { url = direct }
            else if let str = item as? String { url = URL(string: str) }
            else { url = nil }
            guard let url, url.isFileURL else { return }
            Task { @MainActor in
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    statusMessage = t("出于安全原因，不支持拖入符号链接。", "Symbolic links are not allowed.")
                    return
                }
                fieldValues[targetField.id] = url.path
                statusMessage = t("已拖入：\(url.lastPathComponent)", "Dropped: \(url.lastPathComponent)")
            }
        }
        return true
    }
}
