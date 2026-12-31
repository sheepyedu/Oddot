import AppKit
import CryptoKit
import Network
import SQLite3
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Local File Scanner, Smart Paste & Loopback Discovery Helpers

enum LocalImportHelper {
    static let wechatFiles = ["csv", "json", "jsonl", "ndjson", "txt", "zip"]
    static let recordings = ["m4a", "ogg", "wav", "mp3", "aac", "flac", "mp4", "mov", "m4v", "webm"]
    static let feishuFiles = [
        "json", "jsonl", "ndjson", "png", "jpg", "jpeg", "webp", "heic", "pdf", "docx", "xlsx", "pptx",
    ] + recordings
    static let downloadsScanIDs: Set<String> = [
        "cn-bills", "cn-invoices", "health-phr", "huawei-health", "keep-fitness",
        "state-grid", "flomo", "air-china", "china-southern",
        "taobao", "jd-orders", "pinduoduo",
    ]

    static let clipboardImportIDs: Set<String> = [
        "sf-express", "cainiao", "dianping", "xiaohongshu-community", "douyin",
        "bilibili-community", "xiaoyuzhou-podcast", "kuaishou", "toutiao",
        "meituan", "dida-chuxing",
    ]

    static let inlineClipboardIDs: Set<String> = [
        "sf-express", "cainiao", "xiaoyuzhou-podcast",
    ]

    static func home(for root: URL) -> URL {
        if root == OddotEdition.appSupportURL { return FileManager.default.homeDirectoryForCurrentUser }
        let library = root.deletingLastPathComponent().deletingLastPathComponent()
        return library.lastPathComponent == "Library" ? library.deletingLastPathComponent() : root
    }

    static func importDirectory(for sourceID: String, root: URL = OddotEdition.appSupportURL) -> URL {
        home(for: root).appendingPathComponent("Documents/Oddot-Imports/\(sourceID)", isDirectory: true)
    }

    // Match the readers: WeChat takes root-level transcripts, never files in
    // media/. Feishu also accepts one level of subfolders and named recordings.
    static func detect(_ id: String, in dir: URL, extensions: [String]) -> (files: [URL], target: URL) {
        let wechat = id == "wechat-export"
        let feishu = id == "feishu-workspace"
        let files = collectSafeFiles(in: dir, allowedExtensions: extensions,
                                     maxDepth: wechat ? 0 : (feishu ? 1 : 2), strict: wechat || feishu)
        if wechat {
            let transcripts = files.filter { $0.pathExtension.lowercased() != "zip" }
            if !transcripts.isEmpty { return (transcripts, dir) }
            // ZIP is a single-file input. Never silently choose one of several archives.
            if files.count != 1 { return ([], dir) }
        }
        if files.count == 1 { return (files, files[0]) }
        if feishu {
            let inputs = files.prefix(200).filter {
                let stem = $0.deletingPathExtension().lastPathComponent.lowercased()
                return !recordings.contains($0.pathExtension.lowercased()) || stem.hasPrefix("minutes-") || stem.hasPrefix("vc-")
            }
            return (inputs, dir)
        }
        return (files, dir)
    }

    /// Recursively scans up to `maxDepth` (default 2) levels inside `dir`, skipping symlinks and hidden files.
    static func collectSafeFiles(in dir: URL, allowedExtensions: [String], maxDepth: Int = 2, strict: Bool = false) -> [URL] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
              (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        else { return [] }

        let allowed = Set(allowedExtensions.map { $0.lowercased() })
        var allRegular = [URL]()

        func walk(_ current: URL, depth: Int) {
            guard depth <= maxDepth, allRegular.count < 500,
                  let entries = try? fm.contentsOfDirectory(
                      at: current,
                      includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
                      options: [.skipsHiddenFiles]
                  )
            else { return }
            for url in strict ? entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) : entries {
                guard allRegular.count < 500,
                      let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]),
                      vals.isSymbolicLink != true
                else { continue }
                if vals.isRegularFile == true {
                    if !strict || allowed.contains(url.pathExtension.lowercased()) { allRegular.append(url) }
                } else if vals.isDirectory == true, depth < maxDepth {
                    walk(url, depth: depth + 1)
                }
            }
        }

        walk(dir, depth: 0)
        guard !allowed.isEmpty else { return allRegular }
        let preferred = allRegular.filter { allowed.contains($0.pathExtension.lowercased()) }
        return preferred.isEmpty ? allRegular : preferred
    }

    static func scanRecentDownloads(allowedExtensions: [String], days: Int = 30) -> URL? {
        let fm = FileManager.default
        let downloads = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: downloads,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let allowed = Set(allowedExtensions.map { $0.lowercased() })
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        var best: (url: URL, date: Date)?
        for url in entries {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                  vals.isRegularFile == true,
                  vals.isSymbolicLink != true
            else { continue }
            if !allowed.isEmpty && !allowed.contains(url.pathExtension.lowercased()) { continue }
            let mod = vals.contentModificationDate ?? .distantPast
            guard mod >= cutoff else { continue }
            if best == nil || mod > best!.date {
                best = (url, mod)
            }
        }
        return best?.url
    }

    static func appendClipboardInbox(for sourceID: String, text: String) throws -> URL {
        let fm = FileManager.default
        let dir = importDirectory(for: sourceID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw ExtraSource.Failure("size")
        }
        let target = dir.appendingPathComponent("clipboard-inbox.txt")
        if fm.fileExists(atPath: target.path),
           try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
            throw ExtraSource.Failure("size")
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\n--- \(stamp) ---\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        if fm.fileExists(atPath: target.path) {
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(entry.utf8))
        } else {
            try Data(entry.trimmingCharacters(in: .newlines).appending("\n").utf8).write(to: target, options: .atomic)
        }
        return target
    }

    static func defaultExtensions(for sourceID: String) -> [String]? {
        switch sourceID {
        case "cn-bills": return ["xlsx", "csv", "json", "jsonl", "ndjson"]
        case "cubox": return ["json", "jsonl", "ndjson", "csv", "html", "htm", "md"]
        case "feishu-workspace": return feishuFiles
        case "dingtalk", "wps365", "tencent-meeting-mcp", "zhihu-mcp",
             "fliggy", "flight-master", "baidu-netdisk", "qq-music":
            return ["json", "jsonl", "ndjson"]
        case "health-phr": return ["xml", "csv", "json", "jsonl", "ndjson", "zip", "md"]
        case "cn-invoices": return ["ofd", "xml", "json", "jsonl", "csv"]
        case "bilibili-shelf", "social-snapshots": return ["json", "jsonl", "ndjson", "csv", "enex", "md", "xml"]
        case "state-grid": return ["json", "jsonl", "ndjson", "csv", "xlsx", "sqlite", "db"]
        case "xiaoyuzhou-podcast": return ["opml", "txt", "json", "jsonl"]
        case "rss-feeds": return ["opml", "xml", "txt"]
        case "flomo": return ["html", "htm", "zip", "json", "jsonl"]
        case "smzdm", "weibo": return ["json", "jsonl", "csv"]
        case "huawei-health": return ["json", "jsonl", "csv", "zip"]
        case "tongcheng", "qunar": return ["eml", "html", "htm", "json", "jsonl", "csv", "txt"]
        case "douyin", "xiaohongshu-community", "toutiao", "bilibili-community",
             "xianyu", "meituan", "eleme", "dianping", "dewu", "freshippo", "suning", "kuaishou":
            return ["json", "jsonl", "csv", "xlsx", "txt", "md"]
        case "ximalaya": return ["json", "jsonl", "csv", "opml"]
        case "netease-music", "qq-music-community": return ["json", "jsonl", "csv", "m3u8", "m3u"]
        case "rail-12306-trips": return ["eml", "txt", "json", "jsonl", "csv"]
        case "ctrip-trips": return ["eml", "html", "htm", "json", "jsonl", "csv"]
        case "douban-community": return ["csv", "xlsx", "json", "jsonl"]
        case "taobao", "jd-orders", "pinduoduo", "vipshop": return ["csv", "xlsx", "json", "jsonl", "ndjson"]
        case "sf-express", "cainiao", "dida-chuxing": return ["json", "jsonl", "csv", "txt"]
        case "umetrip": return ["ics", "json", "jsonl", "csv"]
        case "air-china", "china-southern": return ["ofd", "xml", "eml", "json", "jsonl", "csv", "txt"]
        case "keep-fitness": return ["gpx", "json", "jsonl", "csv"]
        case "wechat-export": return wechatFiles
        default: return nil
        }
    }
}

private enum SmartPasteExtractor {
    struct Result {
        var secret: String?
        var endpoint: String?
        var host: String?
        var tenantID: String?
        var summaryZh: String
        var summaryEn: String
    }

    static func parse(_ raw: String) -> Result {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Result(summaryZh: "剪贴板为空。", summaryEn: "Clipboard is empty.")
        }

        // 1. JSON block (mcpServers config or flat JSON with url/token/key/headers)
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var foundSecret: String?
            var foundURL: String?
            var foundTenant: String?

            func inspect(_ dict: [String: Any]) {
                if foundURL == nil {
                    for k in ["url", "serverUrl", "endpoint", "baseUrl", "base_url"] {
                        if let u = dict[k] as? String, !u.isEmpty { foundURL = u; break }
                    }
                }
                if let headers = dict["headers"] as? [String: Any] {
                    for (hk, hv) in headers {
                        guard let str = hv as? String, !str.isEmpty else { continue }
                        let low = hk.lowercased()
                        if low == "x-tmc-tenant-id" {
                            foundTenant = str
                        } else if foundSecret == nil && (low == "authorization" || low.contains("key") || low.contains("token")) {
                            foundSecret = str
                        }
                    }
                }
                if let env = dict["env"] as? [String: Any] {
                    for (ek, ev) in env {
                        guard let str = ev as? String, !str.isEmpty else { continue }
                        let low = ek.lowercased()
                        if foundSecret == nil && (low.contains("key") || low.contains("token") || low.contains("secret")) {
                            foundSecret = str
                        }
                    }
                }
                for k in ["token", "api_key", "apiKey", "access_token", "secret", "key", "ak"] {
                    if foundSecret == nil, let v = dict[k] as? String, !v.isEmpty {
                        foundSecret = v
                    }
                }
                for k in ["tenant_id", "tenantId", "corp_id"] {
                    if foundTenant == nil, let v = dict[k] as? String, !v.isEmpty {
                        foundTenant = v
                    }
                }
                if let servers = dict["mcpServers"] as? [String: Any] {
                    for (_, sub) in servers {
                        if let subDict = sub as? [String: Any] { inspect(subDict) }
                    }
                }
            }
            inspect(obj)
            if let u = foundURL, foundSecret == nil, let q = extractQuerySecret(from: u) {
                foundSecret = q
            }
            if foundSecret != nil || foundURL != nil || foundTenant != nil {
                return Result(
                    secret: foundSecret,
                    endpoint: foundURL,
                    host: foundURL.flatMap { URL(string: $0)?.host },
                    tenantID: foundTenant,
                    summaryZh: "已从 MCP / JSON 配置自动提取凭据与地址。",
                    summaryEn: "Extracted credentials and endpoint from MCP / JSON snippet."
                )
            }
        }

        // 2. curl command extraction
        if trimmed.lowercased().contains("curl ") || trimmed.contains("-H ") || trimmed.contains("--header") {
            var foundSecret: String?
            var foundURL: String?
            var foundTenant: String?
            if let headerRegex = try? NSRegularExpression(pattern: #"(?:-H|--header)\s+['"]([^'"]+)['"]"#) {
                let ns = trimmed as NSString
                for match in headerRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                    let header = ns.substring(with: match.range(at: 1))
                    guard let colon = header.firstIndex(of: ":") else { continue }
                    let name = header[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    if name == "x-tmc-tenant-id" {
                        foundTenant = val
                    } else if foundSecret == nil && (name == "authorization" || name.contains("key") || name.contains("token")) {
                        foundSecret = val
                    }
                }
            }
            if let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s'"\\]+"#) {
                let ns = trimmed as NSString
                if let m = urlRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                    foundURL = ns.substring(with: m.range)
                }
            }
            if let u = foundURL, foundSecret == nil, let q = extractQuerySecret(from: u) {
                foundSecret = q
            }
            if foundSecret != nil || foundURL != nil {
                return Result(
                    secret: foundSecret,
                    endpoint: foundURL,
                    host: foundURL.flatMap { URL(string: $0)?.host },
                    tenantID: foundTenant,
                    summaryZh: "已从 curl 命令自动提取凭据。",
                    summaryEn: "Extracted credentials from curl command."
                )
            }
        }

        // 3. URL with ?key= / ?ak= / ?access_token= / ?token= or QWeather host
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let querySecret = extractQuerySecret(from: trimmed)
            return Result(
                secret: querySecret,
                endpoint: trimmed,
                host: url.host,
                tenantID: nil,
                summaryZh: querySecret != nil ? "已从链接自动提取密钥。" : "已从链接提取服务地址。",
                summaryEn: querySecret != nil ? "Extracted key from URL." : "Extracted endpoint URL."
            )
        }

        // 4. Plain single-line token fallback
        let singleLine = trimmed.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmed
        return Result(
            secret: singleLine,
            endpoint: nil,
            host: nil,
            tenantID: nil,
            summaryZh: "已从剪贴板填入访问令牌。",
            summaryEn: "Pasted token from clipboard."
        )
    }

    private static func extractQuerySecret(from rawURL: String) -> String? {
        guard let comps = URLComponents(string: rawURL), let items = comps.queryItems else { return nil }
        for key in ["key", "ak", "access_token", "token", "api_key", "apikey"] {
            if let value = items.first(where: { $0.name.lowercased() == key })?.value, !value.isEmpty {
                return value
            }
        }
        return nil
    }
}

private enum LocalPortProbe {
    struct Target: Identifiable, Sendable {
        var id: String { url }
        let port: UInt16
        let label: String
        let url: String
    }

    static func targets(for sourceID: String) -> [Target] {
        switch sourceID {
        case "home-assistant":
            return [
                Target(port: 8123, label: "Home Assistant :8123", url: "http://127.0.0.1:8123/api/mcp"),
                Target(port: 8086, label: "ha-mcp :8086", url: "http://127.0.0.1:8086/mcp"),
            ]
        case "ezbookkeeping":
            return [Target(port: 8080, label: "ezBookkeeping :8080", url: "http://127.0.0.1:8080/mcp")]
        case "health-phr":
            return [Target(port: 8080, label: "Mirobody :8080", url: "http://127.0.0.1:8080/mcp")]
        case "webdav-drives":
            return [Target(port: 5244, label: "OpenList :5244", url: "http://127.0.0.1:5244/dav/")]
        case "finance-local":
            return [
                Target(port: 3000, label: "FinanceMCP :3000", url: "http://127.0.0.1:3000/mcp"),
                Target(port: 8081, label: "AKShare-One :8081", url: "http://127.0.0.1:8081/mcp"),
                Target(port: 8000, label: "Local MCP :8000", url: "http://127.0.0.1:8000/mcp"),
            ]
        case "rss-feeds":
            return [Target(port: 1200, label: "RSSHub :1200", url: "http://127.0.0.1:1200/")]
        default:
            return []
        }
    }

    private final class ProbeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        private let connection: NWConnection
        private let continuation: CheckedContinuation<Bool, Never>

        init(connection: NWConnection, continuation: CheckedContinuation<Bool, Never>) {
            self.connection = connection
            self.continuation = continuation
        }

        func finish(_ ok: Bool) {
            lock.lock()
            let already = finished
            finished = true
            lock.unlock()
            if !already {
                connection.cancel()
                continuation.resume(returning: ok)
            }
        }
    }

    static func probePort(_ port: UInt16, timeoutMs: Int = 200) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "oddot.portprobe.\(port)")
            let connection = NWConnection(host: NWEndpoint.Host("127.0.0.1"), port: nwPort, using: .tcp)
            let gate = ProbeGate(connection: connection, continuation: continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    gate.finish(true)
                case .failed, .cancelled:
                    gate.finish(false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMs)) {
                gate.finish(false)
            }
        }
    }

    static func discover(for sourceID: String) async -> [Target] {
        let candidates = targets(for: sourceID)
        guard !candidates.isEmpty else { return [] }
        var found = [Target]()
        await withTaskGroup(of: (Target, Bool).self) { group in
            for target in candidates {
                group.addTask {
                    let up = await probePort(target.port, timeoutMs: 200)
                    return (target, up)
                }
            }
            for await (target, up) in group where up {
                found.append(target)
            }
        }
        return found.sorted { $0.port < $1.port }
    }
}

private enum Ed25519KeypairPEM {
    static func generate() -> (privatePEM: String, publicPEM: String) {
        let priv = Curve25519.Signing.PrivateKey()
        let pub = priv.publicKey
        // RFC 8410 PKCS#8 header for Ed25519 private key (16 bytes) + 32-byte raw key
        let pkcs8Prefix: [UInt8] = [
            0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06,
            0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
        ]
        // RFC 8410 SubjectPublicKeyInfo header for Ed25519 public key (12 bytes) + 32-byte raw key
        let spkiPrefix: [UInt8] = [
            0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65,
            0x70, 0x03, 0x21, 0x00,
        ]
        let privDER = Data(pkcs8Prefix) + priv.rawRepresentation
        let pubDER = Data(spkiPrefix) + pub.rawRepresentation
        let privPEM = "-----BEGIN PRIVATE KEY-----\n\(privDER.base64EncodedString())\n-----END PRIVATE KEY-----"
        let pubPEM = "-----BEGIN PUBLIC KEY-----\n\(pubDER.base64EncodedString())\n-----END PUBLIC KEY-----"
        return (privPEM, pubPEM)
    }
}

// MARK: - LocalImportBar

private struct LocalImportBar: View {
    let source: ExtraSource
    @Binding var scope: String
    @Binding var consent: Bool
    @Binding var result: String
    let english: Bool
    let allowedExtensions: [String]
    var allowDirectories: Bool = true
    var showKitLink: Bool = true
    var root = OddotEdition.appSupportURL

    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }

    private var importDirectoryURL: URL {
        LocalImportHelper.importDirectory(for: source.id, root: root)
    }

    private var isLocalPathSelected: Bool {
        let trimmed = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") || trimmed.hasPrefix("~")
    }

    private var showDownloadsScan: Bool {
        LocalImportHelper.downloadsScanIDs.contains(source.id)
    }

    private var showClipboardImport: Bool {
        LocalImportHelper.clipboardImportIDs.contains(source.id)
    }

    private func autoDetect() {
        let fm = FileManager.default
        let dir = importDirectoryURL
        let (matched, target) = LocalImportHelper.detect(source.id, in: dir, extensions: allowedExtensions)
        if !matched.isEmpty {
            let targetPath: String
            if allowDirectories || matched.count == 1 {
                targetPath = target.path
            } else {
                let newest = matched.max { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return da < db
                }
                targetPath = (newest ?? matched[0]).path
            }
            scope = targetPath
            consent = false
            let label = URL(fileURLWithPath: targetPath).lastPathComponent
            result = t(
                "已检测到 \(matched.count) 个导入文件（\(label)）。请核对下方确认项后点击「连接并同步」。",
                "Detected \(matched.count) import file(s) (\(label)). Confirm below and click Connect and sync."
            )
            return
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        result = t(
            "已准备好导入目录 ~/Documents/Oddot-Imports/\(source.id)/。请拖入导出文件，或双击指南包中的一键 .command 脚本生成。",
            "Import folder ~/Documents/Oddot-Imports/\(source.id)/ is ready. Drop exported files there or double-click the .command helper script from the guide kit."
        )
    }

    private func scanDownloads() {
        if let found = LocalImportHelper.scanRecentDownloads(allowedExtensions: allowedExtensions, days: 30) {
            scope = found.path
            consent = false
            result = t(
                "已在「下载」找到近 30 天内的匹配文件：\(found.lastPathComponent)。请核对后点击「连接并同步」。",
                "Found matching file from the last 30 days in Downloads: \(found.lastPathComponent). Review and click Connect and sync."
            )
        } else {
            result = t(
                "「下载」目录近 30 天内未找到匹配格式的文件（\(allowedExtensions.joined(separator: "/"))）。",
                "No matching file (\(allowedExtensions.joined(separator: "/"))) found in Downloads from the last 30 days."
            )
        }
    }

    private func importClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            result = t("剪贴板为空，请先复制短信、运单号或分享文本。", "Clipboard is empty. Copy an SMS, tracking number or share text first.")
            return
        }
        if LocalImportHelper.inlineClipboardIDs.contains(source.id),
           !raw.contains("\n"),
           raw.count <= 500 {
            scope = raw
            consent = false
            result = t("已从剪贴板填入内容，请点击「连接并同步」。", "Filled from clipboard. Click Connect and sync.")
            return
        }
        do {
            let file = try LocalImportHelper.appendClipboardInbox(for: source.id, text: raw)
            scope = file.path
            consent = false
            result = t(
                "已将剪贴板内容保存到 \(file.lastPathComponent)，请核对后点击「连接并同步」。",
                "Saved clipboard text to \(file.lastPathComponent). Review and click Connect and sync."
            )
        } catch {
            result = t("写入剪贴板导入文件失败，请检查导入目录权限。", "Failed to save clipboard text. Check import folder permissions.")
        }
    }

    private func openImportFolder() {
        let dir = importDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private func chooseFileOrFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowDirectories
        panel.allowsMultipleSelection = false
        let types = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        if !types.isEmpty {
            panel.allowedContentTypes = allowDirectories ? types + [.folder] : types
        }
        if FileManager.default.fileExists(atPath: importDirectoryURL.path) {
            panel.directoryURL = importDirectoryURL
        }
        if panel.runModal() == .OK, let path = panel.url?.path {
            scope = path
            consent = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    autoDetect()
                } label: {
                    Label(t("自动检测目录", "Auto-detect"), systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    openImportFolder()
                } label: {
                    Label(t("打开文件夹", "Open folder"), systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    chooseFileOrFolder()
                } label: {
                    Label(
                        allowDirectories ? t("选择文件/目录", "Choose") : t("选择文件", "Choose file"),
                        systemImage: "doc.badge.plus"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if showDownloadsScan {
                    Button {
                        scanDownloads()
                    } label: {
                        Label(t("扫描「下载」", "Scan Downloads"), systemImage: "arrow.down.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if showClipboardImport {
                    Button {
                        importClipboard()
                    } label: {
                        Label(t("从剪贴板导入", "Import clipboard"), systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack(spacing: 10) {
                if showKitLink, source.thirdParty, let kitURL = ExchangePackage.shareURL(for: source.id) {
                    Link(destination: kitURL) {
                        Label(t("下载一键脚本指南包", "Download guide & script kit"), systemImage: "arrow.down.circle")
                            .font(.caption)
                    }
                }
                if isLocalPathSelected {
                    let displayName = URL(fileURLWithPath: (scope as NSString).expandingTildeInPath).lastPathComponent
                    HStack(spacing: 4) {
                        Image(systemName: "doc.text")
                            .font(.caption2)
                            .foregroundStyle(Aizuri.jade)
                        Text(displayName)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(scope)
                        Button {
                            scope = ""
                            consent = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(Aizuri.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(t("清除所选路径", "Clear selected path"))
                    }
                }
            }
        }
    }
}

// MARK: - ExtraSourcePanel

struct ExtraSourcePanel: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject var hub = ConnectorHub.shared
    @ObservedObject private var refresh = SourceRefresh.shared
    @Environment(\.dismiss) private var dismiss
    let source: ExtraSource
    @State private var secret = ""
    @State private var scope = ""
    @State private var wechatScope = WeChatImportScope()
    @State private var consent = false
    @State private var disconnect = false
    @State private var result = ""
    @State private var loaded = false
    @State private var rows: [String] = []
    @State private var oauthMode = 0
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var tenantID = ""
    @State private var clientJSONPath = ""
    @State private var authorizing = false
    @State private var weatherMode = 0
    @State private var wecomLogin = false
    @State private var wecomConfigured = false
    @State private var wecomBound = false

    // QWeather split inputs & Ed25519 JWT builder
    @State private var qweatherHost = ""
    @State private var qweatherCity = ""
    @State private var qweatherAuthMode = 0
    @State private var qweatherSub = ""
    @State private var qweatherKid = ""
    @State private var qweatherPEM = ""

    // WeRead & Baidu Maps collapsible advanced sections
    @State private var wereadAdvanced = false
    @State private var baiduMapsAdvanced = false

    // DingTalk / WPS365 / Tongcheng / Douban structured modes
    @State private var dingtalkMode = 0 // 0 = cloud, 1 = local export, 2 = local MCP bridge
    @State private var dingtalkUnionID = ""
    @State private var dingtalkModule = "todo"
    @State private var wpsMode = 0 // 0 = docs, 1 = docs+calendar, 2 = local export
    @State private var tongchengMode = 0 // 0 = personal offline, 1 = enterprise TMC MCP
    @State private var tongchengTenantID = ""
    @State private var tongchengToken = ""
    @State private var doubanLocalPath = ""
    @State private var doubanRSSURL = ""

    // Auto-detect, Drag-and-Drop, Loopback Auto-Discovery & Umetrip Calendar Scan
    @State private var autoDetectedFilesCount = 0
    @State private var detectedPath = ""
    @State private var dropTargeted = false
    @State private var discoveredLocalServices: [LocalPortProbe.Target] = []
    @State private var scanningUmetripCalendar = false

    var item: ConnectorInfo { hub.items.first { $0.id == source.id } ?? source.item(hub.root) }
    var working: Bool { refresh.active.contains(source.id) || authorizing || scanningUmetripCalendar }

    private static let strictScopeIDs: Set<String> = [
        "ms-teams", "slack", "wechat-export", "wecom", "cn-bills", "qweather",
        "home-assistant", "ezbookkeeping", "health-phr", "webdav-drives",
        "cn-invoices", "bilibili-shelf", "social-snapshots",
        "rss-feeds", "finance-local", "state-grid",
        "qq-music-community", "rail-12306-trips", "ctrip-trips",
        "douban-community", "xiaohongshu-community",
        "taobao", "jd-orders", "pinduoduo", "xianyu", "vipshop",
        "meituan", "eleme", "dianping", "dewu", "freshippo", "suning",
        "qunar", "tongcheng", "umetrip", "dida-chuxing", "air-china", "china-southern",
        "kuaishou", "toutiao", "keep-fitness", "bilibili-community",
    ]

    private static let hybridScopeOrSecretIDs: Set<String> = [
        "cubox", "dingtalk", "wps365",
        "flomo", "tencent-meeting-mcp", "feishu-workspace", "zhihu-mcp",
        "fliggy", "flight-master", "weibo", "qq-music",
        "douyin", "ximalaya", "baidu-netdisk", "netease-music",
        "smzdm", "huawei-health",
    ]

    private static let localOrLanBridgeIDs: Set<String> = [
        "home-assistant", "ezbookkeeping", "webdav-drives", "finance-local",
        "health-phr", "rail-12306-trips", "xiaohongshu-community", "tongcheng",
        "toutiao", "baidu-netdisk", "flight-master", "tencent-meeting-mcp", "dingtalk",
    ]

    var needsScope: Bool {
        Self.strictScopeIDs.contains(source.id)
        || (source.id == "apple-weather" && weatherMode == 0)
    }

    private var needsScopeOrSecret: Bool {
        Self.hybridScopeOrSecretIDs.contains(source.id)
    }

    private var trimmedScope: String {
        scope.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedSecret: String {
        secret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var disabledReason: String? {
        if working { return nil }
        if item.readOnlyArchive { return t("只读", "Read only") }
        if item.paused { return t("已暂停", "Paused") }
        if source.id == "wecom" && !wecomConfigured {
            return t("请先完成企业微信扫码", "Scan with WeCom first")
        }
        if source.id == "qweather" {
            if qweatherHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return t("请填写和风天气专属 Host（.qweatherapi.com）", "Enter your dedicated QWeather host (.qweatherapi.com)")
            }
            if qweatherCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return t("请填写默认城市或经纬度（必填）", "Enter a default city or lon,lat (required)")
            }
        }
        if source.id == "dida365" && oauthMode == 0 && !item.connected && trimmedSecret.isEmpty {
            return t("请先填写 Client ID / Secret 并点击「在浏览器授权」", "Enter Client ID & Secret, then click Authorize in browser")
        }
        if ["google-workspace", "ms-teams"].contains(source.id) && oauthMode == 0 && !item.connected && trimmedSecret.isEmpty {
            return t("请先点击上方「在浏览器授权」完成登录", "Click Authorize in browser above first")
        }
        if source.id == "dingtalk" && dingtalkMode == 0 && !item.connected {
            if dingtalkUnionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || trimmedSecret.isEmpty {
                return t("请填写组织 unionId 和访问令牌", "Enter organization unionId and access token")
            }
        }
        if source.requiresSecret && !item.connected && trimmedSecret.isEmpty {
            if source.id == "qweather" && qweatherAuthMode == 1 {
                return t("请填写完整的 Project ID、Credential ID 与私钥 PEM", "Fill in Project ID, Credential ID and Private Key PEM")
            }
            return t("请填写访问令牌", "Enter your access token")
        }
        if needsScope && trimmedScope.isEmpty {
            return t("请先选择导入文件或填写范围", "Choose an import file or enter a scope first")
        }
        if needsScopeOrSecret && !item.connected && trimmedScope.isEmpty && trimmedSecret.isEmpty {
            if source.id == "fliggy" && autoDetectedFilesCount > 0 {
                // Local CLI files are ready in ~/Documents/Oddot-Imports/fliggy/
            } else {
                return t("请先选择导入文件或填写访问令牌", "Choose a local export file or enter an access token")
            }
        }
        if source.thirdParty && !consent {
            return t("请先勾选上方第三方确认", "Check the third-party confirmation above")
        }
        return nil
    }

    private var luckinRenewalWarning: Int? {
        guard source.id == "luckin-coffee", item.connected, let last = item.lastSync else { return nil }
        let days = Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0
        return days >= 25 ? days : nil
    }

    func t(_ zh: String, _ en: String) -> String { app.t(zh, en) }

    private func syncQWeatherScope() {
        let host = qweatherHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = qweatherCity.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.isEmpty {
            scope = ""
        } else if city.isEmpty {
            scope = host
        } else {
            scope = "\(host)|\(city)"
        }
    }

    private func syncQWeatherJWT() {
        guard qweatherAuthMode == 1 else { return }
        let sub = qweatherSub.trimmingCharacters(in: .whitespacesAndNewlines)
        let kid = qweatherKid.trimmingCharacters(in: .whitespacesAndNewlines)
        let pem = qweatherPEM.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sub.isEmpty, !kid.isEmpty, !pem.isEmpty else {
            secret = ""
            return
        }
        let payload: [String: String] = ["sub": sub, "kid": kid, "private_key": pem]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            secret = json
        }
    }

    private func syncDingTalkScope() {
        guard dingtalkMode == 0 else { return }
        let uid = dingtalkUnionID.trimmingCharacters(in: .whitespacesAndNewlines)
        scope = uid.isEmpty ? "" : "\(uid)|\(dingtalkModule)"
    }

    private func syncTongchengSecret() {
        guard tongchengMode == 1 else { return }
        let tid = tongchengTenantID.trimmingCharacters(in: .whitespacesAndNewlines)
        let tok = tongchengToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if tok.isEmpty {
            secret = ""
        } else if tid.isEmpty {
            secret = tok
        } else {
            secret = "\(tid):\(tok)"
        }
    }

    private func syncDoubanScope() {
        let lp = doubanLocalPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let rss = doubanRSSURL.trimmingCharacters(in: .whitespacesAndNewlines)
        scope = [lp, rss].filter { !$0.isEmpty }.joined(separator: "|")
    }

    private func runSmartPaste() {
        guard let raw = NSPasteboard.general.string(forType: .string) else {
            result = t("剪贴板中没有文本内容。", "Clipboard does not contain text.")
            return
        }
        let extracted = SmartPasteExtractor.parse(raw)
        if let sec = extracted.secret, !sec.isEmpty {
            if source.id == "tongcheng" && tongchengMode == 1 {
                tongchengToken = sec
                if let tid = extracted.tenantID, !tid.isEmpty {
                    tongchengTenantID = tid
                }
                syncTongchengSecret()
            } else {
                secret = sec
            }
        }
        if source.id == "qweather", let host = extracted.host, host.lowercased().hasSuffix(".qweatherapi.com") {
            qweatherHost = host
            syncQWeatherScope()
        } else if let ep = extracted.endpoint, Self.localOrLanBridgeIDs.contains(source.id), trimmedScope.isEmpty {
            scope = ep
            consent = false
        }
        result = t(extracted.summaryZh, extracted.summaryEn)
    }

    private func handleDroppedURLs(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else if let str = item as? String {
                url = URL(string: str)
            } else {
                url = nil
            }
            guard let url, url.isFileURL else { return }
            Task { @MainActor in
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    result = t("出于安全原因，不支持拖入符号链接文件或目录。", "Symbolic links are not supported for security reasons.")
                    return
                }
                if source.id == "douban-community" {
                    doubanLocalPath = url.path
                    syncDoubanScope()
                } else {
                    scope = url.path
                }
                consent = false
                result = t(
                    "已拖入：\(url.lastPathComponent)。请核对确认后点击「连接并同步」。",
                    "Dropped: \(url.lastPathComponent). Review and click Connect and sync."
                )
            }
        }
        return true
    }

    @ViewBuilder
    private func presetButtons(_ presets: [(String, String)]) -> some View {
        HStack(spacing: 6) {
            Text(t("常用地址：", "Presets:")).font(.caption).foregroundStyle(Aizuri.secondary)
            ForEach(presets, id: \.1) { label, url in
                Button(label) {
                    scope = url
                    consent = false
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(url)
            }
        }
    }

    @ViewBuilder
    private var discoveredLocalServicesBar: some View {
        if !discoveredLocalServices.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Aizuri.jade)
                Text(t("已在本机运行 · 一键填入：", "Running locally · 1-click fill:"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Aizuri.jade)
                ForEach(discoveredLocalServices) { svc in
                    Button(svc.label) {
                        scope = svc.url
                        consent = false
                        result = t("已填入本机服务地址：\(svc.url)", "Filled local service URL: \(svc.url)")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(Aizuri.jade)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(Aizuri.jade.opacity(0.08), in: .rect(cornerRadius: 6))
        }
    }

    @ViewBuilder
    private func kitLinkRow(portalTitle: String? = nil, portalURL: String? = nil) -> some View {
        HStack(spacing: 12) {
            if let portalTitle, let portalURL, let dest = URL(string: portalURL) {
                Link(destination: dest) {
                    Label(portalTitle, systemImage: "arrow.up.right.square")
                        .font(.callout)
                }
            }
            Spacer()
            if source.thirdParty, let kitURL = ExchangePackage.shareURL(for: source.id) {
                Link(destination: kitURL) {
                    Label(t("下载一键脚本指南包", "Download guide & script kit"), systemImage: "arrow.down.circle")
                        .font(.caption)
                }
            }
        }
    }

    @ViewBuilder
    private var trustBanner: some View {
        switch source.trustTier {
        case .official:
            if source.thirdParty {
                Label(
                    t(
                        "官方通道连接器：直连对应服务的官方 API / MCP 或官方 CLI 导出，密钥仅保存于本机钥匙串。",
                        "Official channel: uses the provider’s official API, MCP or CLI export. Credentials stay in Keychain."
                    ),
                    systemImage: "checkmark.shield"
                )
                .font(.callout).foregroundStyle(Aizuri.jade).fixedSize(horizontal: false, vertical: true)
                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .printSurface(Aizuri.field, radius: 8, edge: Aizuri.jade.opacity(0.42))
            }
        case .localOffline:
            Label(
                t(
                    "纯本地离线解析：零联网、零账号登录、零平台风控，仅读取你主动选择的本地文件或目录。",
                    "100% local offline parser: zero network, zero login, zero account risk. Reads only files you choose."
                ),
                systemImage: "internaldrive"
            )
            .font(.callout).foregroundStyle(Aizuri.lake).fixedSize(horizontal: false, vertical: true)
            .padding(11).frame(maxWidth: .infinity, alignment: .leading)
            .printSurface(Aizuri.field, radius: 8, edge: Aizuri.lake.opacity(0.42))
        case .community:
            SourceWarning()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                ConnectorLogo(id: source.id, size: 38)
                Text(item.title(app.english)).font(.title2.bold())
                TrustTierBadge(tier: source.trustTier)
                Spacer()
                if item.connected {
                    Toggle(
                        t("用于奇异点", "Use in Oddot"),
                        isOn: Binding(get: { item.enabled }, set: { hub.setSelected(item.id, $0) })
                    ).toggleStyle(.switch).disabled(!item.canEditUsage)
                }
                Button(t("关闭", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            trustBanner
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if ["wechat-export", "feishu-workspace"].contains(source.id) {
                        MultimodalToggleCard(sourceID: source.id, hub: hub, dismissParent: { dismiss() })
                            .disabled(!item.canEditUsage)
                    }
                    if item.connected {
                        TimingControl(hub: hub, item: item).disabled(!item.canEditUsage)
                        if let rec = source.receipt(hub.root) {
                            Label(
                                "\(rec.count) " + t("条记录", "records") + " · " + rec.date.formatted(),
                                systemImage: "checkmark.circle"
                            ).foregroundStyle(Aizuri.secondary)
                        }
                        if let days = luckinRenewalWarning {
                            Label(
                                t(
                                    "距离上次瑞幸 Token 同步已满 \(days) 天，官方个人 MCP Token 约 30 天过期，建议尽快前往开放平台重新领取。",
                                    "It has been \(days) days since your last Luckin sync. Personal MCP tokens expire roughly every 30 days; consider renewing it soon."
                                ),
                                systemImage: "clock.badge.exclamationmark"
                            )
                            .font(.caption)
                            .foregroundStyle(Aizuri.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        if item.enabled {
                            DisclosureGroup(t("最近的本机记录", "Recent local records"), isExpanded: $loaded) {
                                ForEach(rows.indices, id: \.self) { i in
                                    Text(verbatim: rows[i])
                                        .lineLimit(3)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(5)
                                }
                            }.task(id: loaded) { if loaded { await preview() } }
                        }
                    }
                    let showAutoDetectedBanner = autoDetectedFilesCount > 0
                        && (!MultimodalConfigStore.supports(source.id) || detectedPath == scope)
                        && !(source.id == "dingtalk" && dingtalkMode != 1)
                        && !(source.id == "wps365" && wpsMode != 2)
                    if showAutoDetectedBanner {
                        Label(
                            t(
                                "已自动检测到导入目录（\(autoDetectedFilesCount) 个文件），可直接核对并同步。",
                                "Auto-detected import folder (\(autoDetectedFilesCount) file(s)) — ready to review and sync."
                            ),
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Aizuri.jade)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 9)
                        .background(Aizuri.jade.opacity(0.09), in: .rect(cornerRadius: 6))
                    }
                    fields.disabled(working || !item.canEditUsage).onChange(of: scope) { _, _ in consent = false }
                    if source.thirdParty {
                        Toggle(
                            t("我已核对第三方来源和读取范围。", "I verified the third-party source and access scope."),
                            isOn: $consent
                        )
                    }
                    // The standalone Markdown includes the same notice shown above.
                    let guide = source.guide(hub.root, en: app.english).components(separatedBy: "\n").filter {
                        !$0.hasPrefix("来自第三方的连接器。") && !$0.hasPrefix("Third-party connector.")
                    }.joined(separator: "\n")
                    if !guide.isEmpty {
                        ConnectorGuide(text: guide, raw: false, source: source.id)
                    } else {
                        Text(item.scope(app.english))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            }
            Divider()
            if !result.isEmpty {
                ScrollView {
                    Text(result).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 48)
            }
            HStack(spacing: 10) {
                if item.connected || source.thirdParty || wecomBound {
                    Button(
                        item.connected || wecomBound ? t("断开", "Disconnect") : t("移除下载", "Remove download"),
                        role: .destructive
                    ) { disconnect = true }.disabled(working)
                }
                Spacer()
                if working {
                    ProgressView().controlSize(.small)
                } else if let hint = disabledReason {
                    Text(hint)
                        .font(.caption)
                        .foregroundStyle(Aizuri.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Button(item.connected ? t("立即同步", "Sync now") : t("连接并同步", "Connect and sync")) {
                    Task {
                        let ok = await refresh.refresh(
                            source,
                            root: hub.root,
                            selection: trimmedScope,
                            secret: secret,
                            wechatScope: source.id == "wechat-export" ? wechatScope : nil
                        )
                        // Preserve credentials on failed sync so the user can fix a typo or retry cleanly.
                        if ok {
                            hub.mediaSyncFinished(source.id)
                            secret = ""
                            if source.id == "qweather" && qweatherAuthMode == 1 {
                                qweatherPEM = ""
                            }
                            if source.id == "tongcheng" && tongchengMode == 1 {
                                tongchengToken = ""
                            }
                        }
                        loaded = false
                        rows = []
                        await hub.refreshAndWait()
                        if source.id == "wechat-export" {
                            if ok, let receipt = source.receipt(hub.root) {
                                result = t("已按所选范围同步 \(receipt.count) 条消息。", "Synced \(receipt.count) messages in the selected scope.")
                            } else {
                                result = message(refresh.errors[source.id]) + t(" 本次范围未生效。", " The new scope was not applied.")
                            }
                        } else if ok, source.id == "wecom", let receipt = source.receipt(hub.root) {
                            result = receipt.count > 0
                                ? t("已同步 \(receipt.count) 条记录。", "Synced \(receipt.count) records.")
                                : t("已验证连接，所选范围在本次时间窗内没有记录。", "Connection verified. No records in the selected time window.")
                        } else {
                            let errCode = refresh.errors[source.id]
                            if !ok, source.id == "weread", errCode == "weread_upgrade" {
                                wereadAdvanced = true
                            }
                            result = ok ? t("同步完成", "Synced") : message(errCode)
                            if !ok, source.id == "wecom", let prior = source.receipt(hub.root), prior.scope != scope {
                                scope = prior.scope
                                result += "\n" + WeComConnection.retainedScope(prior.scope, english: app.english)
                            }
                        }
                    }
                }.buttonStyle(SheetPrimary()).disabled(working || disabledReason != nil)
            }.sheetControls()
        }.padding(23).sheetBounds(width: 650, height: 645).sheetTint(app.accent)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(app.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(6)
                    .opacity(dropTargeted ? 0.9 : 0)
                    .allowsHitTesting(false)
            )
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                handleDroppedURLs(providers)
            }
            .onAppear {
                scope = source.receipt(hub.root)?.scope ?? (source.id == "google-workspace" ? "drive" : source.id == "dida365" ? "dida365.com" : "")
                if source.id == "wechat-export" {
                    wechatScope = source.receipt(hub.root)?.wechatScope ?? .init()
                }
                if source.id == "wecom" {
                    if scope.isEmpty { scope = "todo" }
                    wecomConfigured = WeComConnection.configured(hub.root)
                    wecomBound = WeComConnection.hasBinding(hub.root)
                }
                if source.id == "apple-weather" {
                    weatherMode = scope.lowercased() == "shortcut" ? 1 : 0
                }
                if source.id == "qweather" {
                    let parts = scope.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    qweatherHost = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    qweatherCity = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                }
                if source.id == "aqara-home" {
                    scope = scope.lowercased().contains("agent.aqara.com") || scope.lowercased() == "global" ? "agent.aqara.com" : ""
                }
                if source.id == "rollinggo-hotel" {
                    scope = scope.lowercased().contains("mcp.rollinggo.ai") ? "https://mcp.rollinggo.ai/mcp" : ""
                }
                if source.id == "dingtalk" {
                    if scope.lowercased().hasPrefix("http://") || scope.lowercased().hasPrefix("https://") {
                        dingtalkMode = 2
                    } else if scope.hasPrefix("/") || scope.hasPrefix("~") {
                        dingtalkMode = 1
                    } else {
                        dingtalkMode = 0
                        let parts = scope.split(separator: "|", maxSplits: 1).map(String.init)
                        dingtalkUnionID = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        let mod = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : "todo"
                        dingtalkModule = ["todo", "calendar", "all"].contains(mod) ? mod : "todo"
                    }
                }
                if source.id == "wps365" {
                    if scope.hasPrefix("/") || scope.hasPrefix("~") {
                        wpsMode = 2
                    } else if scope.lowercased().contains("calendar") || scope.lowercased().contains("all") {
                        wpsMode = 1
                    } else {
                        wpsMode = 0
                    }
                }
                if source.id == "tongcheng" {
                    tongchengMode = scope.lowercased().hasPrefix("http://") || scope.lowercased().hasPrefix("https://") ? 1 : 0
                }
                if source.id == "douban-community" {
                    let parts = scope.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    for part in parts {
                        if part.lowercased().hasPrefix("http://") || part.lowercased().hasPrefix("https://") {
                            doubanRSSURL = part
                        } else if !part.isEmpty {
                            doubanLocalPath = part
                        }
                    }
                }
                if source.id == "weread" {
                    let failCode = refresh.errors[source.id] ?? source.failureCode(hub.root)
                    if failCode == "weread_upgrade" || !scope.isEmpty {
                        wereadAdvanced = true
                    }
                }
                if source.id == "baidu-maps", !scope.isEmpty {
                    baiduMapsAdvanced = true
                }
                // Auto-detect pre-populated ~/Documents/Oddot-Imports/<id>/ folder on open (cuts 2 clicks!).
                if trimmedScope.isEmpty, let exts = LocalImportHelper.defaultExtensions(for: source.id) {
                    let dir = LocalImportHelper.importDirectory(for: source.id, root: hub.root)
                    let (found, target) = LocalImportHelper.detect(source.id, in: dir, extensions: exts)
                    if !found.isEmpty {
                        autoDetectedFilesCount = found.count
                        let resolved = target.path
                        detectedPath = resolved
                        if source.id == "douban-community" {
                            doubanLocalPath = resolved
                            syncDoubanScope()
                        } else if source.id != "dingtalk" && source.id != "wps365" && source.id != "tongcheng" {
                            scope = resolved
                        } else if source.id == "tongcheng" && tongchengMode == 0 {
                            scope = resolved
                        }
                    }
                }
                if item.issue {
                    result = message(refresh.errors[source.id] ?? source.failureCode(hub.root))
                }
            }
            .task(id: source.id) {
                discoveredLocalServices = await LocalPortProbe.discover(for: source.id)
            }
            .onChange(of: refresh.active.contains(source.id)) { active, nowActive in
                guard active, !nowActive, source.id.hasPrefix("apple-") else { return }
                if let code = refresh.errors[source.id] { result = message(code) }
                else { result = t("同步完成", "Synced") }
            }
            .sheet(isPresented: $wecomLogin, onDismiss: {
                wecomBound = WeComConnection.hasBinding(hub.root)
                wecomConfigured = WeComConnection.configured(hub.root)
            }) {
                WeComLoginSheet(root: hub.root, english: app.english) {
                    wecomConfigured = true
                    wecomBound = true
                    result = t("授权已保存。请核对读取范围，再点击同步。", "Authorization saved. Check the selected scopes, then sync.")
                }
            }
            .alert(t("清除本机连接与缓存？", "Remove the local connection and cache?"), isPresented: $disconnect) {
                Button(t("取消", "Cancel"), role: .cancel) {}
                Button(t("确认移除", "Remove"), role: .destructive) {
                    do {
                        guard !working else { return }
                        if source.cloud { _ = try source.keychain(hub.root, remove: true) }
                        if source.id == "wecom" { try WeComConnection.forget(hub.root) }
                        let files = item.connected || source.id == "wecom" ? ["receipt.json", "snapshot.sqlite3", "failure"] : ["definition.json", "definition.sig", "failure"]
                        for name in files {
                            let file = source.file(hub.root, name)
                            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
                        }
                        hub.mediaSourceDisconnected(source.id)
                        hub.refresh()
                        dismiss()
                    } catch {
                        result = t("移除失败，请检查本机权限。", "Check file and Keychain access.")
                    }
                }
            }
    }

    @ViewBuilder var fields: some View {
        switch source.id {
        case "wecom":
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(
                        wecomConfigured ? t("已保存授权", "Authorization saved") : t("需要扫码授权", "Authorization required"),
                        systemImage: wecomConfigured ? "checkmark.shield.fill" : "qrcode.viewfinder"
                    )
                    .font(.headline).foregroundStyle(wecomConfigured ? Aizuri.jade : Aizuri.secondary)
                    Spacer()
                    if wecomBound || item.connected {
                        Text(t("如需重新扫码，请先断开。", "Disconnect before scanning again."))
                            .font(.caption).foregroundStyle(Aizuri.secondary)
                    } else {
                        Button(t("企业微信扫码", "Scan with WeCom")) {
                            wecomLogin = true
                        }.accessibilityIdentifier("wecom.authorize")
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 164), alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(WeComConnection.scopes, id: \.0) { option in
                        Toggle(t(option.1, option.2), isOn: Binding(
                            get: { scope.split(separator: ",").contains(Substring(option.0)) },
                            set: { enabled in
                                var selected = Set(scope.split(separator: ",").map(String.init))
                                if enabled { selected.insert(option.0) } else { selected.remove(option.0) }
                                scope = selected.sorted().joined(separator: ",")
                            }
                        )).toggleStyle(.checkbox).accessibilityIdentifier("wecom." + option.0)
                    }
                }
                Text(t(
                    "只读所选项目，不含聊天正文。扫码将绑定智能机器人，官方工具随请求向企业微信提供调用链进程名。",
                    "Selected scopes only, no chat text. Scanning pairs a bot. The official client reports calling process names to WeCom."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                if wecomConfigured, let days = WeComConnection.authorizationAgeDays(hub.root), days >= 6 {
                    Label(
                        t(
                            "本次授权已满 \(days) 天，企业微信机器人能力约每 7 天需在后台续期或重新扫码。",
                            "This authorization is \(days) days old. WeCom bot permissions typically expire every 7 days and require renewal or re-scanning."
                        ),
                        systemImage: "clock.badge.exclamationmark"
                    )
                    .font(.caption).foregroundStyle(Aizuri.warning).fixedSize(horizontal: false, vertical: true)
                }
            }.sheetInset()

        case "weread":
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Link(t("前往微信读书生成 API Key", "Get WeRead API key"), destination: URL(string: "https://weread.qq.com/r/weread-skills")!)
                    Spacer()
                }
                DisclosureGroup(t("高级选项 / 网关版本", "Advanced / gateway version"), isExpanded: $wereadAdvanced) {
                    TextField(
                        t("留空使用默认版本；若网关提示升级请填 version=1.0.8", "Leave blank for default; enter version=1.0.8 if required"),
                        text: $scope
                    ).insetField().padding(.top, 4)
                }
                .font(.caption)
                Text(t(
                    "免费个人账号扫码即可获取 wrk- 密钥，同步书架、划线与想法（不含加密书全文），也可在首页按需确认导入 Markdown 到书架。",
                    "Scan with a free account to get a wrk- key. Syncs bookshelf, highlights and notes (no DRM book text), and supports confirmed Markdown import."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "dida365":
            VStack(alignment: .leading, spacing: 8) {
                Picker(t("服务域名", "Service host"), selection: $scope) {
                    Text("dida365.com").tag("dida365.com")
                    Text("ticktick.com").tag("ticktick.com")
                }.pickerStyle(.segmented)
                Picker("", selection: $oauthMode) {
                    Text(t("浏览器一键授权（推荐）", "Browser OAuth")).tag(0)
                    Text(t("手动粘贴访问令牌", "Manual access token")).tag(1)
                }.labelsHidden().pickerStyle(.segmented)
                if oauthMode == 0 {
                    TextField("Client ID", text: $clientID).insetField()
                    SecureField("Client Secret", text: $clientSecret).insetField()
                    HStack(spacing: 8) {
                        Text(t("回调地址（Redirect URI）：", "Redirect URI:")).font(.caption).foregroundStyle(Aizuri.secondary)
                        Text(verbatim: "http://127.0.0.1:18765/callback").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        Button(t("复制", "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("http://127.0.0.1:18765/callback", forType: .string)
                        }.buttonStyle(.link).font(.caption)
                    }
                    HStack {
                        Button(t("在浏览器授权", "Authorize in browser")) {
                            Task {
                                authorizing = true; defer { authorizing = false }
                                do {
                                    secret = try await source.authorizeOAuth(
                                        clientID: clientID.trimmingCharacters(in: .whitespaces),
                                        clientSecret: clientSecret.trimmingCharacters(in: .whitespaces),
                                        clientJSON: "",
                                        scope: scope.isEmpty ? "dida365.com" : scope
                                    )
                                    result = t("已获取授权，请点击「连接并同步」。", "Authorization ready. Click Connect and sync.")
                                } catch {
                                    result = message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(
                            clientID.trimmingCharacters(in: .whitespaces).isEmpty
                            || clientSecret.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                        Spacer()
                        Link(
                            t("打开开发者后台", "Open developer portal"),
                            destination: URL(string: scope == "ticktick.com" ? "https://developer.ticktick.com/manage" : "https://developer.dida365.com/manage")!
                        )
                    }
                    Text(t(
                        "使用官方 OpenAPI v1 同步项目、收集箱任务与截止时间；也可切换上方「手动粘贴访问令牌」，在网页端「设置 → 账号 → API Token」直接复制个人令牌免建应用。",
                        "Syncs projects, inbox and due dates via official OpenAPI v1. For a faster path, switch to Manual access token and copy your token from Web Settings → Account → API Token."
                    ))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(t(
                        "快捷入口：登录网页端滴答清单 / TickTick，前往「设置 → 账号 → API Token」生成个人令牌并粘贴到下方。",
                        "Shortcut: in Dida365 / TickTick web, open Settings → Account → API Token and paste it below."
                    ))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

        case "tencent-docs":
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Link(t("前往腾讯文档生成个人 MCP Token", "Get Tencent Docs MCP token"), destination: URL(string: "https://docs.qq.com/open/auth/mcp.html")!)
                    Spacer()
                }
                Text(t(
                    "直连官方远程 MCP（docs.qq.com），定时同步近期文档索引，并在首页支持按需读写文档、表格、脑图与流程图。",
                    "Connects directly to the official remote MCP (docs.qq.com) for recent document sync and on-demand home tools."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "amap-maps", "caiyun-weather", "mcdonalds", "variflight", "rollinggo-hotel":
            VStack(alignment: .leading, spacing: 8) {
                let portal: (String, String, String) = switch source.id {
                case "amap-maps": ("前往高德开放平台申请 Web 服务 Key", "Open Amap developer console", "https://lbs.amap.com")
                case "caiyun-weather": ("前往彩云开放平台获取 API Key", "Open Caiyun developer portal", "https://platform.caiyunapp.com")
                case "mcdonalds": ("前往麦当劳开放平台获取免费 MCP Token", "Get free McDonald's MCP token", "https://open.mcd.cn/mcp")
                case "variflight": ("前往飞友 AI 开放平台获取 API Key", "Open VariFlight AI portal", "https://ai.variflight.com")
                default: ("申请 RollingGo 免费 API Key", "Apply for RollingGo API key", "https://rollinggo.store/apply")
                }
                kitLinkRow(portalTitle: t(portal.0, portal.1), portalURL: portal.2)
                if source.id == "rollinggo-hotel" {
                    Picker(t("服务节点", "Service endpoint"), selection: $scope) {
                        Text(t("中国大陆节点 (mcp.rollinggo.cn)", "Mainland (mcp.rollinggo.cn)")).tag("")
                        Text(t("其他地区节点 (mcp.rollinggo.ai)", "Other regions (mcp.rollinggo.ai)")).tag("https://mcp.rollinggo.ai/mcp")
                    }.pickerStyle(.segmented)
                }
                Text(
                    source.id == "mcdonalds"
                        ? t(
                            "连接后会校验并缓存官方工具目录；首页仅查询自动放行，领券/兑换积分/建单前均会强制弹窗由你确认，付款跳转麦当劳 App 完成。",
                            "Verifies and caches the official tool catalog. Queries run directly; coupon claims, point redemptions and order creation always require explicit confirmation."
                        )
                        : source.id == "variflight"
                        ? t(
                            "直连飞常准官方远程 MCP；首页查询默认按工具 Schema 附加条数与摘要限制以节省体验额度，仅只读查询不支持订票。",
                            "Connects to the official VariFlight remote MCP with schema-checked summary limits to protect quota. Read-only queries only."
                        )
                        : t(
                            "直连官方远程 Streamable HTTP MCP。连接后自动缓存官方工具目录供首页实时按需调用，密钥仅存在本机钥匙串。",
                            "Connects directly to the official Streamable HTTP MCP. Caches verified tool schemas for on-demand home tools; keys stay in Keychain."
                        )
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "baidu-maps", "tencent-maps":
            VStack(alignment: .leading, spacing: 8) {
                let portal: (String, String, String) = source.id == "baidu-maps"
                    ? ("前往百度地图开放平台获取服务端 AK / Token", "Open Baidu Maps LBS Console", "https://lbsyun.baidu.com/apiconsole/key")
                    : ("前往腾讯位置服务控制台申请 WebService Key", "Open Tencent Location Service Console", "https://lbs.qq.com/dev/console/application/mine")
                kitLinkRow(portalTitle: t(portal.0, portal.1), portalURL: portal.2)
                if source.id == "baidu-maps" {
                    DisclosureGroup(t("高级选项（鉴权方式提示）", "Advanced options (auth hint)"), isExpanded: $baiduMapsAdvanced) {
                        TextField(
                            t("留空默认按 ?ak= 发送（Bearer / JWT 自动识别）；也可显式填 ak 或 bearer", "Blank defaults to ?ak= (auto-detects Bearer / JWT); or enter ak / bearer"),
                            text: $scope
                        ).insetField().padding(.top, 4)
                    }
                    .font(.caption)
                } else {
                    TextField(
                        t("可选鉴权提示（留空默认 Query Key；使用 Bearer 可填 bearer）", "Optional auth hint (blank uses Query Key; or enter bearer)"),
                        text: $scope
                    ).insetField()
                }
                Text(
                    source.id == "baidu-maps"
                        ? t(
                            "直连百度地图官方远程 MCP（mcp.map.baidu.com），默认支持服务端 AK 与 Map Agent Plan Token，查询参数自动脱敏且绝不推断家庭住址。",
                            "Connects directly to official Baidu Maps MCP (mcp.map.baidu.com) with Server AK or Map Agent token. Query secrets are redacted."
                        )
                        : t(
                            "直连腾讯位置服务官方远程 MCP（mcp.map.qq.com，自动附带 format=0），支持地点检索与正逆地理编码，仅只读查询。",
                            "Connects directly to official Tencent Location MCP (mcp.map.qq.com with format=0) for read-only place search and geocoding."
                        )
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "cn-bills":
            VStack(alignment: .leading, spacing: 8) {
                Text(t(
                    "纯本地离线解析微信账单（.xlsx）与支付宝账单（.csv），零联网、零账号登录、零封号风险；自动识别周期订阅与涨价项。",
                    "Offline local parser for WeChat (.xlsx) and Alipay (.csv) statements. No network, no account login; automatically audits recurring subscriptions and price hikes."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: ["xlsx", "csv", "json", "jsonl", "ndjson"], allowDirectories: true
                )
            }

        case "rail-12306":
            VStack(alignment: .leading, spacing: 8) {
                TextField(
                    t("可选常用路线（如 北京-上海, 杭州-深圳；留空也可直接在首页实时查票）", "Optional favorite routes (e.g. Beijing-Shanghai; or leave blank for live home queries)"),
                    text: $scope
                ).insetField()
                Text(t(
                    "纯匿名只读查询车次、余票与参考耗时，不登录 12306 个人账号，不支持订票或抢票。",
                    "Anonymous read-only schedule and seat lookup. Never logs into a personal 12306 account and never books tickets."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "didi-ride", "luckin-coffee", "kuaidi100", "eastmoney", "futu-cloud", "qichacha", "tianyancha", "aqara-home", "hellobike-hitch", "ctrip-wendao", "zhihu-open", "neodb":
            VStack(alignment: .leading, spacing: 8) {
                let aqaraPortalURL = scope == "agent.aqara.com" ? "https://agent.aqara.com/login" : "https://developer.aqara.com"
                let portal: (String, String, String) = switch source.id {
                case "didi-ride": ("前往滴滴开放平台获取个人 MCP Key", "Get Didi MCP key", "https://mcp.didichuxing.com")
                case "luckin-coffee": ("前往瑞幸开放平台获取个人 MCP Token", "Get Luckin MCP token", "https://open.lkcoffee.com/mcp")
                case "kuaidi100": ("前往百递云开放平台获取 API Key", "Open Kuaidi100 portal", "https://api.kuaidi100.com")
                case "eastmoney": ("前往东方财富妙想复制 em_api_key", "Get Eastmoney API key", "https://ai.eastmoney.com/skills")
                case "futu-cloud": ("前往富途云端 MCP 授权页", "Open Futu Cloud MCP", "https://mcp.futunn.com/mcp")
                case "qichacha": ("前往企查查开放平台获取 Token", "Open Qichacha portal", "https://agent.qcc.com")
                case "tianyancha": ("前往天眼查开放平台获取 Token", "Open Tianyancha portal", "https://open.tianyancha.com")
                case "aqara-home": ("前往绿米 Aqara 开放页生成 Key", "Open Aqara portal", aqaraPortalURL)
                case "hellobike-hitch": ("前往哈啰开放平台申请 Key", "Open Hellobike portal", "https://open.hellobike.com")
                case "ctrip-wendao": ("前往携程问道领取个人授权码", "Get Ctrip Wendao token", "https://www.ctrip.com/wendao/openclaw")
                case "zhihu-open": ("前往知乎开放平台申请 Access Secret", "Open Zhihu developer portal", "https://openapi.zhihu.com")
                default: ("前往 NeoDB 设置生成个人令牌", "Open NeoDB settings", "https://neodb.social/developer/")
                }
                kitLinkRow(portalTitle: t(portal.0, portal.1), portalURL: portal.2)
                if source.id == "aqara-home" {
                    Picker(t("服务节点", "Service region"), selection: $scope) {
                        Text(t("中国节点 (ai-echo.aqara.cn)", "China (ai-echo.aqara.cn)")).tag("")
                        Text(t("其他地区节点 (agent.aqara.com)", "Other regions (agent.aqara.com)")).tag("agent.aqara.com")
                    }.pickerStyle(.segmented)
                } else if source.id == "qichacha" {
                    TextField(
                        t("可选子端点（留空默认 /mcp/company/stream；可选 /mcp/risk/stream 等）", "Optional sub-endpoint (blank uses /mcp/company/stream; e.g. /mcp/risk/stream)"),
                        text: $scope
                    ).insetField()
                    presetButtons([
                        (t("企业工商", "Company"), "/mcp/company/stream"),
                        (t("风险司法", "Risk"), "/mcp/risk/stream"),
                        (t("知识产权", "IPR"), "/mcp/ipr/stream"),
                        (t("经营信息", "Operation"), "/mcp/operation/stream"),
                    ])
                } else if source.id == "tianyancha" {
                    TextField(
                        t("留空使用 OAuth /mcp；静态 API Key 请填 /v1", "Blank uses OAuth /mcp; enter /v1 for static API Key"),
                        text: $scope
                    ).insetField()
                    presetButtons([("OAuth (/mcp)", ""), ("API Key (/v1)", "/v1")])
                } else if source.id == "zhihu-open" {
                    TextField(t("可选检索关键词（留空同步知乎热榜）", "Optional search keyword (blank syncs trending list)"), text: $scope).insetField()
                }
                Text(
                    source.id == "didi-ride"
                        ? t("叫车和取消订单涉及真实扣款（含免密支付），奇异点会在执行前强制弹窗由你确认，Key 仅存钥匙串绝不进入对话提示词。", "Ride booking and cancellation can incur charges. Oddot always asks for explicit confirmation; keys stay in Keychain.")
                        : source.id == "luckin-coffee"
                        ? t("仅支持到店自提（不支持外卖），Token 约 30 天需重新领取；奇异点已自动禁用 sampling 协商兼容，下单前强制确认。", "Supports store pickup only; tokens refresh about every 30 days. Sampling is disabled for compatibility and orders require confirmation.")
                        : source.id == "futu-cloud"
                        ? t("建议授权时先仅勾选只读行情与持仓权限（quote:read / trade:read）；任何交易写工具均须二次强确认。", "Grant read-only scopes (quote:read, trade:read) first. Any trade or order action requires explicit confirmation.")
                        : source.id == "hellobike-hitch"
                        ? t("顺风车预估价与订单查询自动放行；任何发布行程、邀请、确认约车或取消行程操作均须强制确认。", "Price estimates and order queries run directly; publishing, inviting, confirming or cancelling carpool trips always requires explicit confirmation.")
                        : source.id == "ctrip-wendao"
                        ? t("100% 纯只读行程攻略与机酒查询，不支持预订、支付或读取私人携程订单。", "Strictly read-only itinerary, flight and hotel queries. Does not book, pay or read private orders.")
                        : source.id == "zhihu-open"
                        ? t("轻量开放平台热榜与关键词检索 REST 接口（适合仅查知乎热榜/问答）；如需官方远程 SSE MCP 与公开收藏夹核验请使用「知乎 MCP 与公开收藏夹」。", "Lightweight OpenAPI REST search & trending list. For official remote SSE MCP and public collection sync, use Zhihu MCP & Collections.")
                        : source.id == "aqara-home"
                        ? t("请确保所选服务节点与 Aqara 账号注册区域一致（区域不匹配会返回 401 鉴权失败）；门锁、安防、车库与固件升级强制确认。", "Ensure the selected region matches your Aqara account region (mismatched regions return 401). Locks, alarms, garage and firmware actions require confirmation.")
                        : t("直连官方 HTTPS 端点。密钥仅保存在本机钥匙串，写入或高风险操作均须人工确认。", "Connects directly to the official HTTPS endpoint. Credentials stay in Keychain and mutating actions require confirmation.")
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "qweather":
            VStack(alignment: .leading, spacing: 8) {
                kitLinkRow(portalTitle: t("打开和风天气控制台", "Open QWeather console"), portalURL: "https://console.qweather.com")
                TextField(
                    t("专属 Host（必填，如 abc123.re.qweatherapi.com）", "Dedicated host (required, e.g. abc123.re.qweatherapi.com)"),
                    text: $qweatherHost
                )
                .insetField()
                .onChange(of: qweatherHost) { _, _ in syncQWeatherScope() }
                TextField(
                    t("默认城市或经纬度（必填，如 北京 或 116.41,39.92）", "Default city or lon,lat (required, e.g. Beijing or 116.41,39.92)"),
                    text: $qweatherCity
                )
                .insetField()
                .onChange(of: qweatherCity) { _, _ in syncQWeatherScope() }
                Picker(t("鉴权方式", "Authentication"), selection: $qweatherAuthMode) {
                    Text("API Key").tag(0)
                    Text("Ed25519 JWT").tag(1)
                }
                .pickerStyle(.segmented)
                .onChange(of: qweatherAuthMode) { _, next in
                    if next == 1 { syncQWeatherJWT() } else { secret = "" }
                }
                if qweatherAuthMode == 1 {
                    HStack {
                        Button {
                            let pair = Ed25519KeypairPEM.generate()
                            qweatherPEM = pair.privatePEM
                            syncQWeatherJWT()
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pair.publicPEM, forType: .string)
                            result = t(
                                "已生成 Ed25519 密钥对：私钥已填入下方，公钥 PEM 已复制到剪贴板，请直接粘贴到和风天气控制台创建凭据。",
                                "Generated Ed25519 keypair: private key filled below and public key PEM copied to clipboard for the QWeather console."
                            )
                        } label: {
                            Label(t("一键生成 Ed25519 密钥对", "Generate Ed25519 keypair"), systemImage: "key.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                    TextField("Project ID (sub)", text: $qweatherSub)
                        .insetField()
                        .onChange(of: qweatherSub) { _, _ in syncQWeatherJWT() }
                    TextField("Credential ID (kid)", text: $qweatherKid)
                        .insetField()
                        .onChange(of: qweatherKid) { _, _ in syncQWeatherJWT() }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("私钥 PEM（-----BEGIN PRIVATE KEY-----...，仅存本机钥匙串）", "Private Key PEM (-----BEGIN PRIVATE KEY-----..., stored in Keychain)"))
                            .font(.caption2).foregroundStyle(Aizuri.secondary)
                        TextEditor(text: $qweatherPEM)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(height: 68)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                            .onChange(of: qweatherPEM) { _, _ in syncQWeatherJWT() }
                    }
                }
                Text(t(
                    "必须使用控制台分配的 .qweatherapi.com 专属域名（旧公共域名已停用）。支持直接粘贴 API Key 或一键生成 Ed25519 JWT 密钥对。",
                    "Requires your console .qweatherapi.com dedicated host (legacy public hosts are disabled). Supports API Key or 1-click Ed25519 JWT keypair generation."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "yuque":
            VStack(alignment: .leading, spacing: 8) {
                TextField(t("可选企业空间域名（留空默认 www.yuque.com，如 myteam.yuque.com）", "Optional team space host (blank uses www.yuque.com)"), text: $scope).insetField()
                kitLinkRow(portalTitle: t("前往语雀生成个人/团队 Token", "Create Yuque API token"), portalURL: "https://www.yuque.com/settings/tokens")
                Text(t("语雀平台要求个人付费会员或企业空间团队 Token 方可调用 OpenAPI。", "Yuque requires a paid personal plan or enterprise team token for OpenAPI access."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "cubox":
            VStack(alignment: .leading, spacing: 8) {
                TextField(
                    t("填 cubox.pro / cubox.cc，或选择本地导出文件", "Enter cubox.pro / cubox.cc, or choose a local export file"),
                    text: $scope
                ).insetField()
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: ["json", "jsonl", "ndjson", "csv", "html", "htm", "md"], allowDirectories: true
                )
                Text(t(
                    "完整 API 需 Cubox Pro 会员（Save API 使用 URL 路径 Token，限 500 次/天）；也可直接导入本地 JSON/HTML/Markdown 收藏文件（本地导入模式下方令牌留空）。",
                    "Full API requires Cubox Pro (Save API uses a URL-path token, 500 calls/day). You can also import local JSON, HTML or Markdown exports with the token left blank."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "dingtalk":
            VStack(alignment: .leading, spacing: 8) {
                kitLinkRow(portalTitle: t("打开钉钉开放平台", "Open DingTalk Platform"), portalURL: "https://open-dev.dingtalk.com")
                Picker("", selection: $dingtalkMode) {
                    Text(t("云端 OpenAPI", "Cloud OpenAPI")).tag(0)
                    Text(t("本地导出文件", "Local export")).tag(1)
                    Text(t("本机 MCP 桥接", "Local MCP bridge")).tag(2)
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: dingtalkMode) { _, next in
                    if next == 0 {
                        syncDingTalkScope()
                    } else if next == 1 {
                        if !scope.hasPrefix("/") { scope = "" }
                    } else {
                        if !scope.lowercased().hasPrefix("http") { scope = "http://127.0.0.1:8080/mcp" }
                    }
                }
                if dingtalkMode == 0 {
                    TextField(t("组织 unionId（必填）", "Organization unionId (required)"), text: $dingtalkUnionID)
                        .insetField()
                        .onChange(of: dingtalkUnionID) { _, _ in syncDingTalkScope() }
                    Picker(t("同步范围", "Sync scope"), selection: $dingtalkModule) {
                        Text(t("待办", "To-dos")).tag("todo")
                        Text(t("日程", "Calendar")).tag("calendar")
                        Text(t("全部", "All")).tag("all")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: dingtalkModule) { _, _ in syncDingTalkScope() }
                } else if dingtalkMode == 1 {
                    LocalImportBar(
                        source: source, scope: $scope, consent: $consent, result: $result,
                        english: app.english, allowedExtensions: ["json", "jsonl", "ndjson"], allowDirectories: true, showKitLink: false
                    )
                } else {
                    TextField(t("本机或局域网钉钉 MCP 地址（如 http://127.0.0.1:8080/mcp）", "Local or LAN DingTalk MCP URL (e.g. http://127.0.0.1:8080/mcp)"), text: $scope).insetField()
                    presetButtons([("本机 MCP :8080/mcp", "http://127.0.0.1:8080/mcp")])
                }
                Text(t(
                    "支持官方组织访问令牌直连、本机 MCP 桥接，或导入本地离线 JSON/JSONL 快照（本地文件模式下方令牌留空）。",
                    "Supports official organization tokens, local MCP bridge, or local offline JSON/JSONL snapshots (leave token blank for local files)."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "wps365":
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $wpsMode) {
                    Text(t("云文档", "Cloud Docs")).tag(0)
                    Text(t("云文档 + 日程", "Docs + Calendar")).tag(1)
                    Text(t("本地导出文件", "Local export")).tag(2)
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: wpsMode) { _, next in
                    if next == 0 { scope = "" }
                    else if next == 1 { scope = "calendar" }
                    else if !scope.hasPrefix("/") { scope = "" }
                }
                if wpsMode == 2 {
                    LocalImportBar(
                        source: source, scope: $scope, consent: $consent, result: $result,
                        english: app.english, allowedExtensions: ["json", "jsonl", "ndjson"], allowDirectories: true
                    )
                }
                Text(t(
                    "支持官方组织令牌同步近期云文档与日程，或导入 wps365-cli 本地导出的 JSON/JSONL 文件（本地模式下方令牌留空）。",
                    "Supports official tokens for recent cloud docs and calendar, or local wps365-cli JSON/JSONL exports (leave token blank for local files)."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "home-assistant", "ezbookkeeping", "webdav-drives", "finance-local":
            VStack(alignment: .leading, spacing: 8) {
                if source.id == "home-assistant" {
                    kitLinkRow(portalTitle: t("查看 Home Assistant MCP 文档", "Open HA MCP docs"), portalURL: "https://www.home-assistant.io/integrations/mcp_server/")
                } else if source.id == "ezbookkeeping" {
                    kitLinkRow(portalTitle: t("查看 ezBookkeeping 项目", "Open ezBookkeeping GitHub"), portalURL: "https://github.com/mayswind/ezbookkeeping")
                }
                discoveredLocalServicesBar
                TextField(
                    source.id == "home-assistant"
                        ? t("本机或局域网 HA 地址（如 http://homeassistant.local:8123）", "Local or LAN Home Assistant URL (e.g. http://homeassistant.local:8123)")
                        : source.id == "ezbookkeeping"
                        ? t("本机或局域网账本地址（如 http://127.0.0.1:8080/mcp）", "Local or LAN ledger URL (e.g. http://127.0.0.1:8080/mcp)")
                        : source.id == "webdav-drives"
                        ? t("本机或局域网 WebDAV 地址（如 http://127.0.0.1:5244/dav/）", "Local or LAN WebDAV URL (e.g. http://127.0.0.1:5244/dav/)")
                        : t("本机或局域网行情 MCP 地址（如 http://127.0.0.1:3000/mcp）", "Local or LAN market MCP URL (e.g. http://127.0.0.1:3000/mcp)"),
                    text: $scope
                ).insetField()
                let presets: [(String, String)] = switch source.id {
                case "home-assistant": [("homeassistant.local:8123", "http://homeassistant.local:8123/api/mcp"), ("127.0.0.1:8123", "http://127.0.0.1:8123/api/mcp"), ("ha-mcp :8086", "http://127.0.0.1:8086/mcp")]
                case "ezbookkeeping": [("127.0.0.1:8080/mcp", "http://127.0.0.1:8080/mcp")]
                case "webdav-drives": [("OpenList :5244/dav/", "http://127.0.0.1:5244/dav/")]
                default: [("FinanceMCP :3000/mcp", "http://127.0.0.1:3000/mcp"), ("AKShare-One :8081/mcp", "http://127.0.0.1:8081/mcp"), ("Local :8000/mcp", "http://127.0.0.1:8000/mcp")]
                }
                presetButtons(presets)
                Text(
                    source.id == "home-assistant"
                        ? t("通过你自建的本机 Home Assistant（自动兼容 /mcp_server/sse → /api/mcp，建议 ha-mcp 开启 redact_secrets=true）统一控制设备；门锁/安防/车库/阀门操作强制确认。", "Connects to your local Home Assistant (rewrites legacy /mcp_server/sse → /api/mcp); locks, alarms, garage and valves require confirmation.")
                        : source.id == "webdav-drives"
                        ? t("仅连接本机或局域网 OpenList / 夸克 WebDAV，奇异点严格只读目录与小文本，绝不执行写入或删除。下方凭据可填 用户名:密码（无密码留空）。", "Connects only to local or LAN OpenList / Quark WebDAV in strict read-only mode. Enter user:password below if required.")
                        : t("仅允许本机回环、私网局域网或 .local 端点（自动拦截公网非可信地址与云元数据 IP）；下方令牌按自托管服务需要选填。", "Allows loopback, private LAN or .local endpoints only (blocks public hosts and cloud metadata IPs). Token below is optional unless required by your server.")
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "health-phr":
            VStack(alignment: .leading, spacing: 8) {
                discoveredLocalServicesBar
                TextField(t("本地 Apple Health export.xml / ZIP / Markdown / CSV 路径，或本机 Mirobody/Garmin MCP 地址", "Local Apple Health export.xml / ZIP / Markdown / CSV path, or local Mirobody/Garmin MCP URL"), text: $scope).insetField()
                presetButtons([("Mirobody :8080/mcp", "http://127.0.0.1:8080/mcp")])
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: ["xml", "csv", "json", "jsonl", "ndjson", "zip", "md"], allowDirectories: true
                )
                Text(t(
                    "健康与体检数据 100% 留在本地（严格保留本地时区偏移，默认不进入 Work）；仅供个人健康整理，不构成医疗诊断。",
                    "Health records stay 100% local with original timezone offsets preserved and isolated from Work. For personal tracking only, not medical advice."
                ))
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "cn-invoices", "bilibili-shelf", "social-snapshots", "state-grid":
            VStack(alignment: .leading, spacing: 8) {
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english,
                    allowedExtensions: source.id == "cn-invoices"
                        ? ["ofd", "xml", "json", "jsonl", "csv"]
                        : source.id == "state-grid"
                        ? ["json", "jsonl", "ndjson", "csv", "xlsx", "sqlite", "db"]
                        : ["json", "jsonl", "ndjson", "csv", "enex", "md", "xml"],
                    allowDirectories: true
                )
                Text(
                    source.id == "cn-invoices"
                        ? t("纯本地离线解析 .ofd 电子发票与 Invoice-Manager 导出文件，按 20 位发票号自动防重并汇总月度报销总额。", "Offline parser for .ofd e-invoices and Invoice-Manager exports with 20-digit deduplication and monthly summaries.")
                        : source.id == "bilibili-shelf"
                        ? t("离线导入 BiliShelf 导出的本地 JSON/CSV 视频收藏清单，零账号登录、零 412 风控。", "Offline import for BiliShelf JSON/CSV exports with no account login or rate-limit risk.")
                        : source.id == "social-snapshots"
                        ? t("离线导入豆瓣备份、小红书被动收藏 JSON、京东脱敏订单、Evernote .enex 或有道云笔记 Markdown 目录，零封号风险。", "Offline import for Douban, XHS passive JSON, JD sanitized orders, Evernote .enex or Markdown folders with zero ban risk.")
                        : t("纯本地离线导入国网电费 CSV/XLSX/JSON/SQLite 快照汇总电量与余额，不保存明文密码、不运行爬虫。", "Offline import for State Grid CSV/XLSX/JSON/SQLite statements. Never stores passwords or runs scrapers.")
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "xiaoyuzhou-podcast", "rss-feeds":
            VStack(alignment: .leading, spacing: 8) {
                if source.id == "rss-feeds" {
                    discoveredLocalServicesBar
                }
                TextField(
                    source.id == "xiaoyuzhou-podcast"
                        ? t("直接粘贴小宇宙 App 分享文本或单集链接（也支持下方导入 .opml/.txt；留空可启用首页按需解析）", "Paste Xiaoyuzhou App share text or episode URLs (or import .opml/.txt below; blank enables on-demand mode)")
                        : t("RSS / Atom 订阅链接（逗号分隔，支持公网 HTTPS、本机私有 RSSHub 或下方导入 .opml）", "RSS / Atom feed URLs (comma-separated HTTPS, local RSSHub, or import .opml below)"),
                    text: $scope
                ).insetField()
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english,
                    allowedExtensions: source.id == "xiaoyuzhou-podcast" ? ["opml", "txt", "json", "jsonl"] : ["opml", "xml", "txt"],
                    allowDirectories: false
                )
                Text(
                    source.id == "xiaoyuzhou-podcast"
                        ? t("免登录解析单集大纲、时间戳章节与热评，零账号风险；留空可直接连接并在首页按需解析新单集链接。", "Tokenless public episode notes, chapters and top comments with zero account risk. Leave blank to connect in on-demand mode.")
                        : t("纯标准 RSS 2.0 / Atom 1.0 只读聚合，支持导入 .opml 与自建私有 RSSHub（私有实例可在下方钥匙串栏选填 Access Key），最多订阅 20 个源。", "Standard read-only RSS 2.0 / Atom 1.0 reader supporting .opml imports and up to 20 feeds including self-hosted RSSHub (optional Keychain access key below).")
                )
                .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        // MARK: Tongcheng Split Personal vs Enterprise TMC Mode
        case "tongcheng":
            VStack(alignment: .leading, spacing: 8) {
                kitLinkRow(portalTitle: t("前往同程商旅 / 同程订单页", "Open Tongcheng TMC / Orders"), portalURL: "https://tmc.ly.com")
                Picker("", selection: $tongchengMode) {
                    Text(t("个人行程离线导入", "Personal offline import")).tag(0)
                    Text(t("企业同程商旅 TMC MCP（仅企业客户）", "Enterprise TMC MCP (Enterprise only)")).tag(1)
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: tongchengMode) { _, next in
                    if next == 1 {
                        if !scope.lowercased().hasPrefix("http") { scope = "https://tmc.ly.com/mcp" }
                        syncTongchengSecret()
                    } else {
                        if scope.lowercased().hasPrefix("http") { scope = "" }
                        secret = ""
                    }
                }
                if tongchengMode == 0 {
                    LocalImportBar(
                        source: source, scope: $scope, consent: $consent, result: $result,
                        english: app.english, allowedExtensions: ["eml", "html", "htm", "json", "jsonl", "csv", "txt"],
                        allowDirectories: true, showKitLink: false
                    )
                    Text(t(
                        "个人行程纯离线导入：解析机票/酒店/火车确认单并按取消状态优先合并，无需企业 TMC 账号，零联网零风控。",
                        "Personal offline mode: parses flight/hotel/train confirmations with cancel-first merge. No Enterprise TMC account needed."
                    ))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    TextField(t("企业商旅 MCP 地址（如 https://tmc.ly.com/mcp）", "Enterprise TMC MCP URL (e.g. https://tmc.ly.com/mcp)"), text: $scope).insetField()
                    presetButtons([("官方商旅 MCP", "https://tmc.ly.com/mcp"), ("备用端点", "https://open.tmc.ly.com/mcp"), ("本机代理 :8088", "http://127.0.0.1:8088/mcp")])
                    HStack(spacing: 8) {
                        TextField(t("企业 Tenant ID（选填，将附带 X-TMC-Tenant-Id）", "Enterprise Tenant ID (optional X-TMC-Tenant-Id)"), text: $tongchengTenantID)
                            .insetField()
                            .onChange(of: tongchengTenantID) { _, _ in syncTongchengSecret() }
                        Button(t("智能粘贴", "Smart paste")) { runSmartPaste() }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                    SecureField(
                        item.connected ? t("留空沿用钥匙串中的商旅 Token", "Leave blank to reuse Keychain token") : t("企业商旅 Bearer Token（存在本机钥匙串）", "Enterprise TMC Bearer Token (saved to Keychain)"),
                        text: $tongchengToken
                    )
                    .insetField()
                    .onChange(of: tongchengToken) { _, _ in syncTongchengSecret() }
                    Text(t(
                        "仅面向已开通同程商旅 TMC 开放能力的企业客户；商旅下单、出票、审批与支付类工具强制弹窗确认。",
                        "For Enterprise Tongcheng TMC accounts only. Booking, ticketing, approval and payment actions always require confirmation."
                    ))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

        // MARK: Hybrid Official MCP / API + Local Kit Connectors
        case "flomo", "tencent-meeting-mcp", "feishu-workspace", "zhihu-mcp", "fliggy", "flight-master", "baidu-netdisk", "smzdm", "huawei-health":
            VStack(alignment: .leading, spacing: 8) {
                let meta: (portalZh: String, portalEn: String, portalURL: String, placeholderZh: String, placeholderEn: String, noteZh: String, noteEn: String, exts: [String], presets: [(String, String)]) = switch source.id {
                case "flomo":
                    ("打开 flomo 导出与官方 MCP", "Open flomo Export & Official MCP", "https://v.flomoapp.com/mine/?source=export",
                     "选择本地 HTML/ZIP/JSON 导出文件，或留空使用官方 MCP（需填下方 Token）", "Choose local HTML/ZIP/JSON export, or leave blank for official MCP (with token)",
                     "支持免费本地 HTML/ZIP/JSON 导出解析（自动去重）与官方远程 MCP（flomoapp.com/mcp）；新建或编辑浮墨卡片将强制确认。",
                     "Supports free local HTML/ZIP/JSON export parsing with deduplication and official remote MCP (flomoapp.com/mcp); creating or editing memos requires confirmation.",
                     ["html", "htm", "zip", "json", "jsonl"], [])
                case "tencent-meeting-mcp":
                    ("前往腾讯会议 AI Skill 平台", "Open Tencent Meeting AI Skill", "https://meeting.tencent.com/ai-skill/",
                     "官方远程 MCP 地址、本机代理地址，或本地会议纪要快照文件", "Official remote MCP URL, local proxy URL, or local meeting snapshot file",
                     "与内置本地腾讯会议互补：支持官方远程 MCP（X-Tencent-Meeting-Token 或 Bearer）与周期会议快照；预约/修改/取消会议强制确认。",
                     "Complements built-in local Tencent Meeting with official remote MCP (X-Tencent-Meeting-Token or Bearer) and snapshots; booking, modifying or cancelling meetings requires confirmation.",
                     ["json", "jsonl", "ndjson"], [("官方远程 MCP", "https://mcp.meeting.tencent.com/mcp"), ("Open v1", "https://mcp.meeting.tencent.com/mcp/wemeet-open/v1"), ("本机代理 :8080", "http://127.0.0.1:8080/mcp")])
                case "feishu-workspace":
                    ("前往飞书开放平台", "Open Feishu Open Platform", "https://open.feishu.cn/app",
                     "选择本地导出、图片、音视频、PDF 或 DOCX，或填写模块范围（需令牌）", "Choose a local export, image, audio, video, PDF or DOCX, or enter scopes with a token",
                     "支持日历、任务、云文档正文和会议记录。可按需填写 docx=文档标识、wiki=节点标识、minutes=妙记标识、vc=会议ID，用逗号分隔。",
                     "Read calendars, tasks, document text and meeting records. Select items with docx=ID, wiki=NODE, minutes=TOKEN or vc=MEETING_ID, separated by commas.",
                     LocalImportHelper.feishuFiles, [])
                case "zhihu-mcp":
                    ("前往知乎开发者中心", "Open Zhihu Developer Profile", "https://developer.zhihu.com/profile",
                     "留空连接官方远程 SSE MCP、填 collections 同步公开收藏夹，或选本地快照", "Blank for official remote SSE MCP, enter collections for public collections, or choose local file",
                     "官方远程 SSE MCP（developer.zhihu.com）+ 公开收藏夹分页核验 + 本地快照（区别于轻量 REST 版「知乎开放平台」热榜/搜索）。",
                     "Official remote SSE MCP (developer.zhihu.com) + public collection pagination check + local snapshots (distinct from lightweight REST Zhihu Open).",
                     ["json", "jsonl", "ndjson"], [])
                case "fliggy":
                    ("前往飞猪 FlyAI 开放平台", "Open Fliggy FlyAI Platform", "https://open.fly.ai",
                     "选择 flyai CLI 本地快照，或留空直连官方远程 MCP（需下方 API Key）", "Choose local flyai CLI snapshot, or leave blank for official remote MCP (with key)",
                     "严格只读机票/酒店/景点比价与官方跳转链接，内置 HTTP 451/429 熔断保护；任何订票或支付类工具均强制确认。",
                     "Strictly read-only flight, hotel and attraction comparison with verified official links and 451/429 circuit breaker; booking tools require confirmation.",
                     ["json", "jsonl", "ndjson"], [("FlyAI 官方 MCP", "https://flyai.open.fliggy.com/mcp"), ("备用 MCP", "https://mcp.fliggy.com/mcp")])
                case "flight-master":
                    ("前往航班管家 DAST 密钥控制台", "Open Flight Master DAST Console", "https://dast.133.cn",
                     "留空直连官方 DAST MCP，或填本机代理地址 / 本地航班快照", "Blank for official DAST MCP, or enter local proxy URL / flight JSON snapshot",
                     "直连官方 DAST MCP（fly.huoli.com/mcp/dast_mcp），查询实时航班动态、延误预测、准点率与机场气象并附来源时间戳。",
                     "Connects to official DAST MCP (fly.huoli.com/mcp/dast_mcp) for live flight status, delay predictions, on-time rates and airport weather.",
                     ["json", "jsonl", "ndjson"], [("官方 DAST MCP", "https://fly.huoli.com/mcp/dast_mcp"), ("本机代理 :8080", "http://127.0.0.1:8080/mcp")])
                case "baidu-netdisk":
                    ("前往百度网盘开放平台", "Open Baidu Netdisk MCP Docs", "https://pan.baidu.com/union/doc/",
                     "填官方 SSE / 本机 MCP 地址、指定目录（如 /学习资料），或选本地清单", "Enter official SSE / local MCP URL, folder path (e.g. /Docs), or choose local snapshot",
                     "仅放行官方 9 个只读检索工具（file_list / file_meta / file_keyword_search 等）；上传、新建、分享、移动、改名与删除一律拦截确认。",
                     "Only the 9 official read-only tools run automatically; upload, create, share, move, rename and delete tools are strictly write-gated.",
                     ["json", "jsonl", "ndjson"], [("官方远程 SSE", "https://mcp-pan.baidu.com/sse"), ("本机代理 :8080/mcp", "http://127.0.0.1:8080/mcp")])
                case "smzdm":
                    ("前往什么值得买海纳 Skills", "Open SMZDM Haina Skills", "https://ai.zhidemai.com/skills",
                     "选择本地好价关注清单，或留空直连海纳官方 MCP（x-api-key → gw-openapi.zhidemai.com）", "Choose local deal watchlist, or leave blank for official Haina MCP (x-api-key)",
                     "直连海纳官方 Streamable MCP（gw-openapi.zhidemai.com，使用 x-api-key 鉴权），分开保留标价、优惠券门槛与预估到手价。",
                     "Connects to official Haina Streamable MCP (gw-openapi.zhidemai.com via x-api-key), preserving page price, coupon terms and final price separately.",
                     ["json", "jsonl", "csv"], [])
                default: // huawei-health
                    ("了解华为 Health Kit 开放平台", "Open Huawei Health Kit Portal", "https://developer.huawei.com/consumer/cn/hms/huawei-healthkit/",
                     "选择本地华为健康隐私导出包（JSON/CSV/ZIP），或留空填官方 HMS Token", "Choose local Huawei Health privacy export (JSON/CSV/ZIP), or leave blank for HMS token",
                     "按（本地日期 + 设备）聚合步数防止多设备重复累加，严格保留原始本地时区；若导出 ZIP 加密请先用密码解压后再导入。",
                     "Aggregates daily steps by (local date, device) to prevent double-counting. If your privacy ZIP is password-encrypted, unzip it first.",
                     ["json", "jsonl", "csv", "zip"], [])
                }
                kitLinkRow(portalTitle: t(meta.portalZh, meta.portalEn), portalURL: meta.portalURL)
                TextField(t(meta.placeholderZh, meta.placeholderEn), text: $scope).insetField()
                if !meta.presets.isEmpty {
                    presetButtons(meta.presets)
                }
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: meta.exts, allowDirectories: true, showKitLink: false, root: hub.root
                )
                Text(t(meta.noteZh, meta.noteEn))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        // MARK: Official CLI + Local Kit Connectors
        case "weibo", "qq-music", "douyin", "ximalaya", "netease-music":
            VStack(alignment: .leading, spacing: 8) {
                let meta: (portalZh: String, portalEn: String, portalURL: String, placeholderZh: String, placeholderEn: String, noteZh: String, noteEn: String, exts: [String]) = switch source.id {
                case "weibo":
                    ("前往微博开放平台 weibo-cli", "Open Weibo CLI & OpenAPI", "https://open.weibo.com/cli",
                     "选择 weibo-cli 本地导出目录/文件，或填检索词配合下方开放平台令牌", "Choose local weibo-cli export, or enter query with OpenAPI token below",
                     "严格只读（不含发博、转发、评论、点赞写工具），推荐双击指南包中的一键脚本导出至导入目录。",
                     "Strictly read-only (no post, repost, comment or like tools). Use the one-click .command script in the guide kit to export locally.",
                     ["json", "jsonl", "csv"])
                case "qq-music":
                    ("前往 QQ 音乐官方技能页", "Open Official QQ Music Skills", "https://y.qq.com/n/ryqq_v2/qqmusic_skills",
                     "选择本地技能导出文件，或留空直连官方技能 API（需下方 API Key）", "Choose local skills export, or leave blank for official Skills API (with key)",
                     "使用腾讯音乐官方技能 API Key，严格区分聚合听歌统计、个性化推荐与歌单元数据，不编造单曲播放日志。",
                     "Uses official Tencent Music Skills API key; clearly separates listening stats, recommendations and playlist metadata.",
                     ["json", "jsonl"])
                case "douyin":
                    ("前往抖音开放平台 CLI 文档", "Open Douyin Open Platform CLI", "https://developer.open-douyin.com",
                     "选择 douyin-open-cli 导出文件或本地分享链接清单", "Choose douyin-open-cli export or local shared-video list",
                     "导入官方 douyin-open-cli 作品与字幕导出，或整理个人分享链接（按 aweme_id 去重），零爬虫、绝不绕过反爬验证。",
                     "Imports official douyin-open-cli exports/transcripts or local shared video links (deduplicated by aweme_id) with zero scraping.",
                     ["json", "jsonl", "csv", "txt", "md"])
                case "ximalaya":
                    ("前往喜马拉雅小雅技能页", "Open Ximalaya Xiaoya Skill", "https://www.ximalaya.com/xiaoya-skill/index.html",
                     "选择本地播客清单（JSON/CSV/OPML），或留空填小雅开放 API Key", "Choose local podcast export (JSON/CSV/OPML), or leave blank for Xiaoya API key",
                     "通过小雅开放密钥只读同步订阅与收听历史，或离线导入播客单集清单；仅记录真实返回的收听进度。",
                     "Syncs subscriptions and listening history via official Xiaoya API key or local JSON/CSV/OPML imports without fabricating progress.",
                     ["json", "jsonl", "csv", "opml"])
                default: // netease-music
                    ("查看官方 NetEase/skills (ncm-cli)", "View official NetEase/skills (ncm-cli)", "https://github.com/NetEase/skills",
                     "选择 ncm-cli 导出文件或标准 CSV/JSON/M3U8 歌单", "Choose ncm-cli export or standard CSV/JSON/M3U8 playlist",
                     "支持官方 ncm-cli 歌单与日推导出，以及标准 CSV/JSON/M3U8 歌单离线导入；仅只读不控制播放或修改歌单。",
                     "Supports official ncm-cli exports and standard CSV/JSON/M3U8 playlist imports in strict read-only mode.",
                     ["json", "jsonl", "csv", "m3u8", "m3u"])
                }
                kitLinkRow(portalTitle: t(meta.portalZh, meta.portalEn), portalURL: meta.portalURL)
                TextField(t(meta.placeholderZh, meta.placeholderEn), text: $scope).insetField()
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: meta.exts, allowDirectories: true, showKitLink: false
                )
                Text(t(meta.noteZh, meta.noteEn))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        // MARK: Douban Community (Split Local Archive + Optional Public RSS Joined with "|")
        case "douban-community":
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    t(
                        "第三方社区版：支持本地历史备份与公开豆瓣 RSS 增量合并，永不删除既有本地记录，不登录豆瓣账号。",
                        "Third-party community connector: merges local Douban archives with optional public RSS without deleting history or logging in."
                    ),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(Aizuri.warning)
                .fixedSize(horizontal: false, vertical: true)
                .sheetInset()
                kitLinkRow(portalTitle: t("查看社区 douban-sync-skill 说明", "View community douban-sync-skill"), portalURL: "https://github.com/cosformula/douban-sync-skill")
                TextField(
                    t("本地归档路径（CSV / XLSX / JSON 文件或目录）", "Local archive path (CSV / XLSX / JSON file or folder)"),
                    text: $doubanLocalPath
                )
                .insetField()
                .onChange(of: doubanLocalPath) { _, _ in syncDoubanScope() }
                TextField(
                    t("可选：公开豆瓣 RSS 链接（如 https://www.douban.com/feed/people/你的ID/interests）", "Optional: public Douban RSS URL (e.g. https://www.douban.com/feed/people/<uid>/interests)"),
                    text: $doubanRSSURL
                )
                .insetField()
                .onChange(of: doubanRSSURL) { _, _ in syncDoubanScope() }
                LocalImportBar(
                    source: source,
                    scope: Binding(
                        get: { doubanLocalPath },
                        set: { doubanLocalPath = $0; syncDoubanScope() }
                    ),
                    consent: $consent,
                    result: $result,
                    english: app.english,
                    allowedExtensions: ["csv", "xlsx", "json", "jsonl"],
                    allowDirectories: true,
                    showKitLink: false
                )
            }

        // MARK: Community Dual / Bridge Connectors (Explicit Third-Party & Risk Notice)
        case "qq-music-community", "rail-12306-trips", "xiaohongshu-community", "toutiao", "bilibili-community":
            VStack(alignment: .leading, spacing: 8) {
                let meta: (portalZh: String, portalEn: String, portalURL: String, placeholderZh: String, placeholderEn: String, warningZh: String, warningEn: String, exts: [String], presets: [(String, String)]) = switch source.id {
                case "qq-music-community":
                    ("查看社区项目 qq-music-cli", "View community qq-music-cli", "https://github.com/jinhuang712/qq-music-cli",
                     "选择社区 qq-music-cli 导出的本地歌单文件或目录", "Choose local playlist export from community qq-music-cli",
                     "第三方社区版：依赖用户自行在奇异点外运行的非官方开源工具导出本地文件，奇异点仅做离线只读解析与去重。",
                     "Third-party community connector: imports local files exported outside Oddot via an unofficial tool; Oddot performs offline read-only parsing only.",
                     ["json", "jsonl", "csv", "m3u8"], [])
                case "rail-12306-trips":
                    ("查看社区项目 12306-mcp", "View community 12306-mcp", "https://github.com/Joooook/12306-mcp",
                     "选择 12306 通知邮件/文本目录，或填本机 12306-mcp 地址", "Choose 12306 ticket email folder/files, or enter local 12306-mcp URL",
                     "推荐模式 1 离线导入通知邮件（零风控，退票优先合并并自动脱敏）；可选模式 2 仅连接本机/局域网社区只读 MCP 桥接。",
                     "Mode 1 offline email import has zero account risk (refund-precedence merge & PII masking). Optional Mode 2 connects only to a local/LAN read-only MCP bridge.",
                     ["eml", "txt", "json", "jsonl", "csv"], [("本机 12306-mcp :8080", "http://127.0.0.1:8080/mcp")])
                case "xiaohongshu-community":
                    ("查看社区桥接说明与风险提示", "View community bridge & risk notice", "https://github.com/xpzouying/xiaohongshu-mcp",
                     "推荐选择本地分享链接/笔记目录（零风控）；或选填本机只读 MCP 桥接地址", "Recommended: local shared links/notes folder (zero risk); or optional local read-only MCP URL",
                     "风险提示：默认推荐本地离线导入（零封号风险）。若启用社区本机 MCP 桥接，涉及第三方非官方会话风险，请自担平台风控；所有发帖/评论/点赞/收藏/关注/登录/Cookie 工具均被强锁为写入确认态。",
                     "Risk notice: Offline local import is zero-risk and strongly recommended. Optional community MCP bridges carry platform account risk; all publish/comment/like/collect/follow/login/cookie tools are strictly write-gated.",
                     ["json", "jsonl", "txt", "md", "csv"], [("本机 xhs-mcp :18060", "http://127.0.0.1:18060/mcp")])
                case "toutiao":
                    ("查看社区 ai-news-mcp 桥接说明", "View community ai-news-mcp docs", "https://github.com/xiedeming/ai-news-mcp",
                     "选择个人分享文章/阅读备注文件，或填本机只读热榜 MCP 地址", "Choose personal shared articles/notes, or enter local read-only hot-news MCP URL",
                     "个人阅读笔记与公共热榜严格隔离标记，不会将热榜热点混充为你的个人阅读历史。",
                     "Personal reading notes and public hot-news feeds are strictly isolated so trending headlines are never confused with your personal reading history.",
                     ["json", "jsonl", "txt", "md", "csv"], [("本机热榜 MCP :8080", "http://127.0.0.1:8080/mcp")])
                default: // bilibili-community
                    ("查看官方 bilibili/toy 与创作者文档", "View official bilibili/toy docs", "https://github.com/bilibili/toy",
                     "选择本地 B 站分享链接清单（含 ?p= 与 ?t=）或创作者 OpenAPI 导出", "Choose local Bilibili share links (?p=&t=) or approved creator export",
                     "与 B 站收藏快照互补：纯本地离线解析带分 P 与时间戳的分享链接，以及已获批的 bilibili/toy 创作者数据导出，零风控。",
                     "Complements Bilibili Shelf: offline parser for share links with ?p= / ?t= bookmarks and approved bilibili/toy creator exports with zero rate-limit risk.",
                     ["json", "jsonl", "csv", "txt", "md"], [])
                }
                Label(t(meta.warningZh, meta.warningEn), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Aizuri.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .sheetInset()
                kitLinkRow(portalTitle: t(meta.portalZh, meta.portalEn), portalURL: meta.portalURL)
                TextField(t(meta.placeholderZh, meta.placeholderEn), text: $scope).insetField()
                if !meta.presets.isEmpty {
                    presetButtons(meta.presets)
                }
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: meta.exts, allowDirectories: true, showKitLink: false
                )
            }

        // MARK: Pure Local Offline Import Connectors (21 connectors)
        case "ctrip-trips", "taobao", "jd-orders", "pinduoduo", "xianyu", "vipshop",
             "meituan", "eleme", "dianping", "dewu", "freshippo", "suning",
             "sf-express", "cainiao", "qunar", "umetrip", "dida-chuxing",
             "air-china", "china-southern", "kuaishou", "keep-fitness":
            VStack(alignment: .leading, spacing: 8) {
                let meta: (portalZh: String, portalEn: String, portalURL: String, noteZh: String, noteEn: String, exts: [String]) = switch source.id {
                case "ctrip-trips":
                    ("前往携程查看个人确认单", "Open Ctrip personal orders", "https://my.ctrip.com",
                     "纯离线解析携程机票、酒店与火车确认单（.eml/.html/.json/.csv），订单尾号自动脱敏并按取消优先合并退改状态。",
                     "100% offline parser for Ctrip flight, hotel and train confirmations with order masking and cancel-first status merge.",
                     ["eml", "html", "htm", "json", "jsonl", "csv"])
                case "taobao":
                    ("前往淘宝「已买到的宝贝」", "Open Taobao Orders", "https://buyertrade.taobao.com/trade/itemlist/list_bought_items.htm",
                     "100% 离线导入淘宝/天猫订单与退款明细（兼容 CSV/XLSX/JSON 与 Reflow 导出），按主子订单去重并脱敏展示订单号。",
                     "100% offline importer for Taobao/Tmall orders & refunds (CSV/XLSX/JSON/Reflow) with parent/sub-order dedup and ID masking.",
                     ["csv", "xlsx", "json", "jsonl", "ndjson"])
                case "jd-orders":
                    ("前往京东订单中心", "Open JD Order Center", "https://order.jd.com/center/list.action",
                     "100% 离线导入京东订单、拆单包裹、电子发票号与 SKU 保修入口（兼容 CSV/XLSX/JSON/Reflow），零账号登录。",
                     "100% offline importer for JD orders, split packages, e-invoice numbers and warranty links with zero account login.",
                     ["csv", "xlsx", "json", "jsonl", "ndjson"])
                case "pinduoduo":
                    ("查看 Reflow 本地导出说明", "View Reflow local export guide", "https://github.com/FaustDream/Reflow",
                     "100% 离线导入拼多多拼单订单与退款（精确到分），若不同导出文件存在金额冲突将自动保留待核对而绝不静默覆盖。",
                     "100% offline importer for Pinduoduo orders & refunds; preserves conflicting paid amounts for review instead of overwriting.",
                     ["csv", "xlsx", "json", "jsonl", "ndjson"])
                case "xianyu":
                    ("了解闲鱼本地记录整理方式", "View Xianyu offline guide", "https://www.goofish.com/",
                     "严格遵循平台合规要求：零爬虫、零自动登录、零联网；纯离线整理你的个人挂单、询价与成交记录并计算本地比价区间。",
                     "Strictly offline compliance: zero scraping, zero login, zero network. Organizes your personal listings, quotes and trade logs with local price stats.",
                     ["json", "jsonl", "csv", "txt", "md"])
                case "vipshop":
                    ("前往唯品会「我的订单」", "Open Vipshop Orders", "https://order.vip.com/order/orderlist",
                     "100% 离线导入唯品会订单与售后记录，清晰区分整单退款与部分退货，绝不凭空推断源文件中不存在的退货截止日期。",
                     "100% offline importer for Vipshop orders separating full refunds from partial returns without fabricating missing return deadlines.",
                     ["csv", "xlsx", "json", "jsonl", "ndjson"])
                case "meituan":
                    ("打开美团整理小票与发票", "Open Meituan", "https://www.meituan.com",
                     "100% 离线导入美团外卖小票、团购券与电子发票；所有团购核销码与券码均自动脱敏隐藏，零联网零爬虫。",
                     "100% offline importer for Meituan receipts, vouchers and invoices; all redemption and voucher codes are automatically masked.",
                     ["json", "jsonl", "csv", "xlsx", "txt", "md"])
                case "eleme":
                    ("打开饿了么整理外卖订单", "Open Ele.me", "https://www.ele.me",
                     "100% 离线导入饿了么与淘宝闪购订单，明确标注渠道并自动提示跨渠道 1 元 / 10 分钟内的疑似重复单。",
                     "100% offline importer for Ele.me and Taobao Flash orders; labels channels and flags cross-channel near-duplicate orders.",
                     ["json", "jsonl", "csv", "xlsx", "txt", "md"])
                case "dianping":
                    ("打开大众点评整理探店清单", "Open Dianping", "https://www.dianping.com",
                     "100% 离线整理你个人分享的探店门店、地址、原始链接与品鉴笔记，按（城市 + 门店）自动去重，零评论抓取。",
                     "100% offline organizer for your shared Dianping stores, addresses, original links and tasting notes with zero review scraping.",
                     ["json", "jsonl", "csv", "xlsx", "txt", "md"])
                case "dewu":
                    ("打开得物整理订单与鉴别证书", "Open Dewu", "https://www.dewu.com",
                     "100% 离线归档得物潮品订单与原版鉴别证书，按（货号 + 尺码 + 购买时间）关联并原样引用原始证书结论。",
                     "100% offline archive for Dewu orders and verbatim authentication certificates linked by SKU, size and purchase time.",
                     ["json", "jsonl", "csv", "txt", "md"])
                case "freshippo":
                    ("打开盒马整理电子小票", "Open Freshippo", "https://www.freshippo.com",
                     "100% 离线解析盒马电子小票与称重商品，自动将 g/kg/斤/两/ml/L 换算为统一 元/500g 或 元/L 单价方便比价。",
                     "100% offline Freshippo receipt parser automatically computing unified per-500g and per-L unit prices for comparison.",
                     ["json", "jsonl", "csv", "txt", "md"])
                case "suning":
                    ("打开苏宁整理家电与保修单", "Open Suning", "https://www.suning.com",
                     "100% 离线归档苏宁家电订单、发票与保修凭证；未在凭证中出现的保修期或安装日期将明确标出「缺项待补充」。",
                     "100% offline archive for Suning appliance orders, invoices and warranty docs; explicitly marks missing warranty fields.",
                     ["json", "jsonl", "csv", "xlsx", "txt", "md"])
                case "sf-express":
                    ("前往顺丰速运官网查件页", "Open Official SF Tracking", "https://www.sf-express.com/chn/sc/waybill",
                     "100% 离线解析顺丰运单号（SF+12-15位）与收寄通知，11 位手机号自动脱敏为 138****8000 并附官网查件链接；留空亦可开启首页按需解析。",
                     "100% offline SF waybill & SMS parser masking 11-digit phones and providing official tracking links; leave blank for on-demand mode.",
                     ["json", "jsonl", "csv", "txt"])
                case "cainiao":
                    ("前往菜鸟官网了解驿站服务", "Open Official Cainiao Website", "https://www.cainiao.com",
                     "100% 离线解析菜鸟到件通知与取件时限；取件码默认脱敏隐藏，已取件/已签收包裹自动彻底清除取件码；留空亦可开启首页按需解析。",
                     "100% offline Cainiao arrival notice parser; masks pickup codes by default and wipes codes once picked up; leave blank for on-demand mode.",
                     ["json", "jsonl", "csv", "txt"])
                case "qunar":
                    ("前往去哪儿查看个人确认单", "Open Qunar personal orders", "https://www.qunar.com",
                     "100% 离线导入去哪儿机票与酒店确认单（.eml/.html/.json/.csv/.txt），脱敏订单号并严格执行取消状态优先合并。",
                     "100% offline parser for Qunar flight & hotel confirmations with masked order IDs and monotonic cancel-first merge.",
                     ["eml", "html", "htm", "json", "jsonl", "csv", "txt"])
                case "umetrip":
                    ("了解航旅纵横日历行程导出", "View Umetrip calendar export guide", "https://www.umetrip.com",
                     "100% 离线解析航旅纵横官方「添加到日历」导出的 .ics 与 JSON/CSV 航班行程（也支持上方一键扫描 Apple 日历），不编造实时延误。",
                     "100% offline parser for Umetrip calendar .ics, JSON and CSV itineraries (or 1-click Apple Calendar scan below); never fabricates live delays.",
                     ["ics", "json", "jsonl", "csv"])
                case "dida-chuxing":
                    ("了解嘀嗒出行行程归档说明", "View Dida Chuxing archive guide", "https://www.didachuxing.com",
                     "100% 离线归档自选嘀嗒行程与费用记录，所有车牌号与手机号在结构化字段和正文中均自动强脱敏。",
                     "100% offline archive for selected Dida Chuxing trips & fares; automatically redacts all license plates and phone numbers.",
                     ["json", "jsonl", "csv", "txt"])
                case "air-china":
                    ("前往中国国航官网下载行程单", "Open Air China e-itineraries", "https://www.airchina.com.cn",
                     "100% 离线解析国航出票通知与电子客票行程单（支持 .ofd/.xml/.eml/.json），999 票号自动脱敏并关联改签新旧票链。",
                     "100% offline parser for Air China notices & OFD/XML e-itineraries with 999-ticket masking and reissue chain linking.",
                     ["ofd", "xml", "eml", "json", "jsonl", "csv", "txt"])
                case "china-southern":
                    ("前往南方航空官网下载行程单", "Open China Southern e-itineraries", "https://www.csair.com",
                     "100% 离线解析南航出票通知与 784 电子行程单（支持 .ofd/.xml/.eml/.json），明确标记代理出票与国际客票。",
                     "100% offline parser for China Southern notices & 784 OFD/XML e-itineraries; flags agency-issued and international tickets.",
                     ["ofd", "xml", "eml", "json", "jsonl", "csv", "txt"])
                case "kuaishou":
                    ("了解快手开放平台与创作者导出", "Open Kuaishou Open Platform", "https://open.kuaishou.com",
                     "100% 离线整理个人分享的快手视频、标签笔记与获批创作者 OpenAPI 导出，按作品 ID 去重，零爬虫。",
                     "100% offline organizer for shared Kuaishou videos, tags and approved creator OpenAPI exports with zero scraping.",
                     ["json", "jsonl", "csv", "txt", "md"])
                default: // keep-fitness
                    ("了解 Keep 运动记录与 GPX 导出", "Learn about Keep GPX exports", "https://www.gotokeep.com",
                     "100% 离线解析 Keep GPX 轨迹与运动摘要：在内存中计算里程后彻底剥离全部 GPS 经纬度坐标，保护你的常去路线隐私。",
                     "100% offline Keep GPX & workout parser: computes distance in memory and strips all GPS latitude/longitude coordinates before storage.",
                     ["gpx", "json", "jsonl", "csv"])
                }
                kitLinkRow(portalTitle: t(meta.portalZh, meta.portalEn), portalURL: meta.portalURL)
                if source.id == "sf-express" || source.id == "cainiao" {
                    TextField(
                        source.id == "sf-express"
                            ? t("可选：直接粘贴顺丰运单号/通知短信，或选本地文件；留空启用首页按需解析", "Optional: paste SF waybill/SMS, choose a file, or leave blank for on-demand mode")
                            : t("可选：直接粘贴菜鸟到件通知短信，或选本地文件；留空启用首页按需解析", "Optional: paste Cainiao notice SMS, choose a file, or leave blank for on-demand mode"),
                        text: $scope
                    ).insetField()
                }
                if source.id == "umetrip" {
                    Button {
                        Task {
                            scanningUmetripCalendar = true
                            defer { scanningUmetripCalendar = false }
                            do {
                                let events = try await ExtraSource.umetripCalendarEvents(interactive: true)
                                guard !events.isEmpty else {
                                    result = t("Apple 日历中近 180 天至未来 1 年未找到航班或航旅纵横日程。", "No flight or Umetrip events found in Apple Calendar (-180d to +365d).")
                                    return
                                }
                                let dir = LocalImportHelper.importDirectory(for: "umetrip")
                                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                                let outFile = dir.appendingPathComponent("apple-calendar-umetrip.json")
                                let payload = try JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted, .sortedKeys])
                                try payload.write(to: outFile, options: .atomic)
                                scope = outFile.path
                                consent = false
                                result = t(
                                    "已从 Apple 日历扫描到 \(events.count) 条航班行程并保存到 apple-calendar-umetrip.json。请勾选确认后点击「连接并同步」。",
                                    "Found \(events.count) flight event(s) in Apple Calendar and saved to apple-calendar-umetrip.json. Confirm below and click Connect and sync."
                                )
                            } catch {
                                result = message((error as? ExtraSource.Failure)?.code ?? "permission")
                            }
                        }
                    } label: {
                        Label(
                            t("从 Apple 日历扫描航旅纵横航班", "Scan Apple Calendar for Umetrip flights"),
                            systemImage: "calendar.badge.clock"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(working)
                }
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: meta.exts, allowDirectories: true, showKitLink: false
                )
                Text(t(meta.noteZh, meta.noteEn))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
            }

        case "apple-reminders", "apple-notes":
            TextField(
                source.id == "apple-notes"
                    ? t("文件夹名称（支持逗号分隔多个文件夹；留空读取所有未锁定笔记，自动跳过最近删除）", "Folder name(s), comma-separated · blank includes all unlocked notes (excludes Recently Deleted)")
                    : t("列表名称（支持逗号分隔多个列表；留空读取全部未完成与近 90 天已完成项）", "List name(s), comma-separated · blank includes all incomplete and recent 90-day completed reminders"),
                text: $scope
            ).insetField()

        case "google-workspace":
            Picker(t("服务", "Service"), selection: $scope) {
                Text("Drive").tag("drive")
                Text("Gmail").tag("gmail")
                Text("Calendar").tag("calendar")
            }.pickerStyle(.segmented)

        case "apple-weather":
            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $weatherMode) {
                    Text(t("城市直连（免配置）", "City weather (Zero setup)")).tag(0)
                    Text(t("Apple 快捷指令", "Apple Shortcuts")).tag(1)
                }.labelsHidden().pickerStyle(.segmented).onChange(of: weatherMode) { _, next in
                    scope = next == 1 ? "shortcut" : (scope == "shortcut" ? "" : scope)
                }
                if weatherMode == 0 {
                    TextField(t("输入城市名（如 北京、上海、San Francisco）", "City name (e.g. Beijing, Tokyo, San Francisco)"), text: $scope).insetField()
                    HStack(spacing: 8) {
                        ForEach(["北京", "上海", "深圳", "杭州", "San Francisco"], id: \.self) { city in
                            Button(city) { scope = city }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    Text(t("直接通过 Open-Meteo 获取实时天气与未来 3 日预报，输入城市名即可使用。", "Fetches current conditions and a 3-day forecast via Open-Meteo—just enter a city name.")).font(.caption).foregroundStyle(Aizuri.secondary)
                } else {
                    HStack {
                        Button(t("打开快捷指令", "Open Shortcuts")) { NSWorkspace.shared.open(URL(string: "shortcuts://")!) }
                        Text(t("运行名为 Oddot Weather 的快捷指令并读取文本输出。", "Runs the shortcut named Oddot Weather and reads its text output.")).font(.caption).foregroundStyle(Aizuri.secondary)
                    }
                }
            }

        case "ms-teams":
            VStack(alignment: .leading, spacing: 8) {
                TextField(t("聊天或频道链接、聊天 ID 或 团队 ID/频道 ID", "Chat/channel link, Chat ID or Team ID/Channel ID"), text: $scope).insetField()
                Picker("", selection: $oauthMode) {
                    Text(t("浏览器一键授权（推荐）", "Browser OAuth")).tag(0)
                    Text(t("手动粘贴令牌 / JSON", "Manual token / JSON")).tag(1)
                }.labelsHidden().pickerStyle(.segmented)
                if oauthMode == 0 {
                    TextField("Microsoft Entra Client ID", text: $clientID).insetField()
                    TextField(t("Tenant ID（可选，留空默认 organizations）", "Tenant ID (optional, defaults to organizations)"), text: $tenantID).insetField()
                    HStack(spacing: 8) {
                        Text(t("重定向 URI：", "Redirect URI:")).font(.caption).foregroundStyle(Aizuri.secondary)
                        Text(verbatim: "http://localhost").font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        Button(t("复制", "Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("http://localhost", forType: .string)
                        }.buttonStyle(.link).font(.caption)
                    }
                    HStack {
                        Button(t("在浏览器授权 Microsoft", "Authorize with Microsoft")) {
                            Task {
                                authorizing = true; defer { authorizing = false }
                                do {
                                    let chosenTenant = tenantID.trimmingCharacters(in: .whitespaces)
                                    secret = try await source.authorizeOAuth(
                                        clientID: clientID.trimmingCharacters(in: .whitespaces),
                                        clientSecret: "",
                                        clientJSON: "",
                                        scope: trimmedScope,
                                        tenant: chosenTenant.isEmpty ? "organizations" : chosenTenant
                                    )
                                    result = t("已获取自动续期授权，请勾选下方确认后点「连接并同步」。", "Authorization ready. Confirm below and click Connect and sync.")
                                } catch {
                                    result = message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                        Link(t("打开 Microsoft Entra", "Open Microsoft Entra"), destination: URL(string: "https://entra.microsoft.com/")!)
                    }
                }
            }

        case "linear":
            HStack {
                Link(t("前往 Linear 生成 API Key", "Create Linear API key"), destination: URL(string: "https://linear.app/settings/api")!)
                Spacer()
            }

        case "slack":
            VStack(alignment: .leading, spacing: 6) {
                TextField(t("频道链接或 ID", "Channel link or ID"), text: $scope).insetField()
                Link(t("打开 Slack 应用管理", "Open Slack apps"), destination: URL(string: "https://api.slack.com/apps")!)
            }

        case "wechat-export":
            VStack(alignment: .leading, spacing: 8) {
                Text(t(
                    "选择或拖入你有权读取的 CSV、JSON、JSONL、微信 TXT、ZIP 文件（最大 64 MB），或包含 JSONL 和同级 media/ 的导出目录。同步前请核对会话范围。",
                    "Choose or drop an authorized CSV, JSON, JSONL, WeChat TXT or ZIP file (up to 64 MB), or an export folder containing JSONL alongside media/. Review the chats before syncing."
                )).font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(t("使用桥接文件", "Use bridge file")) {
                        let bridge = LocalImportHelper.home(for: hub.root)
                            .appendingPathComponent(".local/share/oddot-wechat-bridge/messages.jsonl").path
                        if FileManager.default.fileExists(atPath: bridge) {
                            scope = bridge
                            consent = false
                            result = t("已选中本地桥接文件，请勾选下方确认后点「连接并同步」。", "Local bridge file selected. Confirm below and click Connect and sync.")
                        } else {
                            result = t("未找到本地桥接文件。请在下方选择导出文件或目录。", "No local bridge file was found. Choose an export file or folder below.")
                        }
                    }.buttonStyle(.bordered).controlSize(.small)
                }
                LocalImportBar(
                    source: source, scope: $scope, consent: $consent, result: $result,
                    english: app.english, allowedExtensions: LocalImportHelper.wechatFiles, allowDirectories: true, root: hub.root
                )
                HStack(spacing: 14) {
                    Link(t("浏览连接器市场", "Open connector catalog"), destination: ConnectorMarket.oddot.base)
                    Link(t("打开完全磁盘访问", "Open Full Disk Access"), destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }.font(.caption)
                WeChatScopeControl(root: hub.root, exportPath: scope, scope: wechatScope) { selection in
                    wechatScope = selection
                    consent = false
                    result = ""
                }
            }

        default:
            EmptyView()
        }

        if source.id == "google-workspace" {
            Picker("", selection: $oauthMode) {
                Text(t("浏览器一键授权（推荐）", "Browser OAuth")).tag(0)
                Text(t("手动粘贴令牌 / JSON", "Manual token / JSON")).tag(1)
            }.labelsHidden().pickerStyle(.segmented)
            if oauthMode == 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button(t("选择 Google 桌面 JSON", "Choose Google Desktop JSON")) {
                            let p = NSOpenPanel()
                            p.allowedContentTypes = [.json]
                            if p.runModal() == .OK, let path = p.url?.path { clientJSONPath = path }
                        }
                        if !clientJSONPath.isEmpty {
                            Text(URL(fileURLWithPath: clientJSONPath).lastPathComponent).lineLimit(1).font(.caption)
                        }
                        Spacer()
                        Link(t("打开 Google 客户端管理", "Open Google clients"), destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
                    }
                    HStack {
                        TextField(t("或填 Client ID（可选）", "Or Client ID (optional)"), text: $clientID).insetField()
                        SecureField(t("Client Secret（可选）", "Client Secret (optional)"), text: $clientSecret).insetField()
                    }
                    HStack {
                        Button(t("在浏览器授权 Google", "Authorize with Google")) {
                            Task {
                                authorizing = true; defer { authorizing = false }
                                do {
                                    secret = try await source.authorizeOAuth(
                                        clientID: clientID.trimmingCharacters(in: .whitespaces),
                                        clientSecret: clientSecret.trimmingCharacters(in: .whitespaces),
                                        clientJSON: clientJSONPath,
                                        scope: scope
                                    )
                                    result = t("已获取自动续期授权，请勾选下方确认后点「连接并同步」。", "Authorization ready. Confirm below and click Connect and sync.")
                                } catch {
                                    result = message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(clientJSONPath.isEmpty && clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text(t("在 Google Auth Platform 的「受众」页点「发布应用」可避免测试态 7 天过期。", "Publish the app under Audience in Google Auth Platform to avoid 7-day test expiry.")).font(.caption).foregroundStyle(Aizuri.secondary)
                }
            }
        }

        let showSecretField = source.cloud
            && (!["google-workspace", "ms-teams", "dida365"].contains(source.id) || oauthMode == 1)
            && !(source.id == "qweather" && qweatherAuthMode == 1)
            && !(source.id == "dingtalk" && dingtalkMode == 1)
            && !(source.id == "wps365" && wpsMode == 2)
            && source.id != "tongcheng"
        if showSecretField {
            let isLocalOrOptional = !source.requiresSecret || Self.localOrLanBridgeIDs.contains(source.id)
            let placeholder: String = {
                if item.connected {
                    return t("留空沿用钥匙串中的授权", "Leave blank to reuse Keychain authorization")
                }
                if source.id == "rss-feeds" {
                    return t("选填：私有 RSSHub Access Key · 存在本机钥匙串（公开源留空）", "Optional: private RSSHub access key · saved to Keychain (leave blank for public feeds)")
                }
                if isLocalOrOptional {
                    return t("选填：访问令牌或凭据（本地导入/免密桥接请留空）", "Optional: access token or credential (leave blank for local import)")
                }
                return t("访问令牌或授权 JSON · 存在本机钥匙串", "Access token or OAuth JSON · saved to Keychain")
            }()
            let caption: String = {
                if source.id == "rss-feeds" {
                    return t("仅在你订阅自建私有 RSSHub 时需要填写；公开 HTTPS RSS 订阅可完全留空。", "Only needed for self-hosted private RSSHub instances; leave blank for public HTTPS feeds.")
                }
                if Self.localOrLanBridgeIDs.contains(source.id) || isLocalOrOptional {
                    return t(
                        "选填：仅发送至你填写的本机/局域网服务或对应官方接口（如 WebDAV 可填 用户名:密码；本地导出模式留空）。",
                        "Optional: sent only to your configured local/LAN server or official API (e.g. user:password for WebDAV; leave blank for local exports)."
                    )
                }
                return t("仅向对应服务的官方接口发送授权。短期令牌到期后需重新授权。", "Credentials go only to the selected provider. Temporary tokens expire.")
            }()
            HStack(spacing: 8) {
                SecureField(placeholder, text: $secret).insetField()
                Button {
                    runSmartPaste()
                } label: {
                    Label(t("智能粘贴", "Smart paste"), systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(t("从剪贴板自动识别 MCP JSON、curl 命令、带参数 URL 或纯令牌", "Auto-extract token/endpoint from MCP JSON, curl, URL or raw key"))
            }
            Text(caption).font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func message(_ code: String?) -> String {
        Self.message(code, source: source.id, english: app.english)
    }

    static func message(_ code: String?, source: String, english: Bool) -> String {
        func t(_ zh: String, _ en: String) -> String { english ? en : zh }
        return switch code {
        case "permission" where source == "apple-reminders":
            t("上次未能读取提醒事项。请在「系统设置 → 隐私与安全性 → 提醒事项」允许奇异点访问，然后重新同步。",
              "Oddot couldn’t read reminders. In System Settings → Privacy & Security → Reminders, allow Oddot access, then sync again.")
        case "permission" where source == "umetrip":
            t("未能读取 Apple 日历。请在「系统设置 → 隐私与安全性 → 日历」允许奇异点访问后再扫描。",
              "Oddot couldn’t read Apple Calendar. Allow Calendar access in System Settings → Privacy & Security → Calendars and try again.")
        case "reminders_read":
            t("暂时无法读取提醒事项，请在提醒事项中确认列表可见后重试。",
              "Couldn’t load reminders. Check that the list is visible in Reminders and retry.")
        case "permission", "source_read":
            switch source {
            case "apple-notes": t("请检查「系统设置 → 隐私与安全性 → 自动化 → 奇异点」中的备忘录权限，然后重试。", "Check Notes access under System Settings → Privacy & Security → Automation → Oddot and retry.")
            case "apple-weather": t("请确认「Oddot Weather」快捷指令可运行，或改用城市名。", "Check that the Oddot Weather shortcut runs, or use a city name.")
            default: t("无法读取来源，请核对访问权限后重试。", "Couldn’t read the source. Check access and retry.")
            }
        case "scope" where source == "apple-reminders":
            t("未找到可见列表，请在提醒事项中核对列表名称。", "No matching visible list. Check the list name in Reminders.")
        case "zip_encrypted":
            t("导出压缩包受密码保护，奇异点不会存储压缩包密码。请先在「访达」中用密码解压，再选择解压后的目录或 JSON/CSV 文件导入。",
              "The ZIP archive is password-encrypted. Unzip it first in Finder, then select the extracted folder or JSON/CSV files.")
        case "auth" where source == "aqara-home":
            t("Aqara 鉴权失败（401）。请核对令牌有效性，并确认上方「服务节点」（中国 / 其他地区）与 Aqara 账号注册区域一致。",
              "Aqara authentication failed (401). Verify your token and make sure the selected service region matches your Aqara account region.")
        case "destination":
            t("目标地址不在允许范围或格式无效（如旧公共域名、非本地 HTTP 或非官方域名），请核对指南后重试。",
              "Destination address is not allowed or invalid (e.g. legacy public host, non-local HTTP, or unofficial domain). Check the guide and retry.")
        case "save":
            t("无法保存同步结果，请检查本机存储空间和目录权限。", "Couldn’t save the results. Check available space and folder permissions.")
        case "api":
            t("上游服务返回异常或接口拒绝请求，请核对参数与账号权限后重试。", "The upstream service returned an error or rejected the request. Check parameters and permissions.")
        case "redirect":
            t("检测到不安全的重定向，奇异点已主动拦截以保护凭据，请核对目标地址。", "Unsafe redirect was blocked to protect your credentials. Check the endpoint URL.")
        case "cursor":
            t("分页游标异常或数据未完整返回，原有记录已保留，请缩小范围后重试。", "Pagination cursor failed or returned incomplete data. Previous records were retained.")
        case "captcha":
            t("触发了平台人机验证，奇异点不会自动绕过验证码。请改用官方导出或本地导入模式。", "Platform CAPTCHA triggered. Oddot never bypasses CAPTCHAs; please use official export or local import.")
        case "verification":
            t("平台要求额外身份核验，奇异点已停止同步并保留原有缓存，请在官方客户端完成核验后再试。", "Additional verification is required by the platform. Sync stopped cleanly and prior cache was preserved.")
        case "permission_denied":
            t("账号或令牌缺少该接口所需的开放平台权限，请在开发者后台核对授权范围。", "Account or token lacks required API permissions. Review scopes in the developer console.")
        case "wecom_auth": t("授权已失效。请先断开，再重新扫码并在企业微信确认。", "Authorization expired. Disconnect, then scan again and confirm in WeCom.")
        case "wecom_account": t("检测到不同的机器人。请先断开旧连接再更换，避免混入其他企业的数据。", "Different bot detected. Disconnect first to avoid mixing organizations.")
        case "wecom_scope": t("请在企业微信核对机器人权限，或减少所选项目后重试。", "Check the bot’s permissions or try fewer scopes.")
        case "wecom_missing": t("缺少内置企业微信工具，请重新安装奇异点。", "Bundled WeCom tool missing. Reinstall Oddot.")
        case "wecom_identity": t("无法验证文档授权人。请核对身份读取权限或取消文档索引。", "Cannot identify the document user. Check identity permissions or deselect Documents.")
        case "wecom_cursor": t("本次数据未读完，已保留原有记录。请减少所选项目后重试。", "Incomplete result. The last snapshot was retained. Try a narrower selection.")
        case "network": t("无法连接服务，请确认网络后重试。", "Cannot reach the service. Check your network and retry.")
        case "filter_unavailable": t("请检查本机过滤服务。原有记录已保留。", "Check the local privacy filter. Previous records were retained.")
        case "auth", "keychain": t("检查授权范围、令牌有效期和钥匙串访问。", "Check scopes, token expiration and Keychain access.")
        case "rate", "rate_limit": t("服务暂时限频，请稍后同步。", "Rate limited. Try again later.")
        case "scope": t("未找到该范围，请核对名称或 ID。", "Check the selected name or ID.")
        case "weread_upgrade": t("微信读书网关已要求更新版本号。请在上方高级选项填入新版本号（如 version=1.0.8）或升级奇异点后重试。", "WeRead gateway requested a newer skill version. Expand Advanced above and enter version=1.0.8 or update Oddot.")
        case "doubao_account_blocked": t("检测到扫码账号被策略拦截（21001）。请改用飞书账号扫码，勿使用同手机号的其他关联账号。", "Authorization blocked by policy (21001). Scan with your Feishu account instead of a linked non-Feishu account.")
        case "wechat_scope": t("请重新选择微信导入范围。", "Please select the WeChat import scope again.")
        case "size": t("文件超出大小上限（单文件最大 64 MB）或包含不受支持的符号链接，请核对后重试。", "File exceeds the 64 MB limit or contains an unsupported symbolic link. Check the file and retry.")
        case "format", "empty": t("请核对文件格式或服务返回的内容（当前未解析出有效记录）。", "Check the file format or service response.")
        default: t("同步未完成，请核对指南中的授权和来源。", "Sync did not complete. Review setup and access.")
        }
    }

    func preview() async {
        let root = hub.root, id = source.id
        rows = await Task.detached(priority: .utility) {
            (try? MemoryTools.withCache(root: root, file: id + "/snapshot") { db in
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                var samples = [String]()
                if sqlite3_prepare_v2(db, "SELECT title,substr(body,1,160) FROM events ORDER BY ts DESC LIMIT 5", -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        samples.append(String(cString: sqlite3_column_text(stmt, 0)) + " · " + String(cString: sqlite3_column_text(stmt, 1)))
                    }
                }
                return samples
            }) ?? []
        }.value
    }
}
