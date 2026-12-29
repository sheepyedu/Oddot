import Foundation
import LocalAuthentication
import Security

enum DeepSeekWireFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case anthropicMessages, openaiResponses, openaiChat
    var id: Self { self }
    var title: String {
        switch self {
        case .anthropicMessages: "Anthropic Messages"
        case .openaiResponses: "OpenAI Responses"
        case .openaiChat: "OpenAI Chat Completions"
        }
    }
    var badge: String {
        switch self {
        case .anthropicMessages: "Messages"
        case .openaiResponses: "Responses"
        case .openaiChat: "Chat"
        }
    }
    private var route: String {
        switch self {
        case .anthropicMessages: "/messages"
        case .openaiResponses: "/responses"
        case .openaiChat: "/chat/completions"
        }
    }

    // Accept a copied endpoint, a versioned base (including Ark /api/v3), or a bare host.
    func base(_ raw: String) throws -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        guard let parts = URLComponents(string: value), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.url != nil, parts.scheme == "https" ||
                (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw DeepSeekProfileError.endpoint }
        if value.hasSuffix(route) { value.removeLast(route.count) }
        if self == .anthropicMessages && value.hasSuffix("/v1") { value.removeLast(3) }
        guard var canonical = URLComponents(string: value) else { throw DeepSeekProfileError.endpoint }
        canonical.host = host.lowercased()
        if canonical.port == (canonical.scheme == "https" ? 443 : 80) { canonical.port = nil }
        guard let base = canonical.string else { throw DeepSeekProfileError.endpoint }
        return base
    }

    func endpoint(_ raw: String) throws -> URL {
        let value = try base(raw)
        let version = self == .anthropicMessages || URL(string: value)?.path.isEmpty == true ? "/v1" : ""
        guard let url = URL(string: value + version + route) else { throw DeepSeekProfileError.endpoint }
        return url
    }

    func request(baseURL: String, apiKey: String, body: [String: Any]) throws -> URLRequest {
        guard DeepSeekProviderStore.usableKey(apiKey) != nil else { throw DeepSeekProfileError.key }
        var request = URLRequest(url: try endpoint(baseURL))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        if self == .anthropicMessages {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

enum DeepSeekKeySource: String, Codable, CaseIterable, Sendable {
    case official, custom, imported
    func title(_ en: Bool) -> String {
        switch self {
        case .official: en ? "Official API key" : "官方 API Key"
        case .custom: en ? "Custom / third-party key" : "自填 / 第三方 API Key"
        case .imported: en ? "Local import" : "从本机 AI 配置导入"
        }
    }
}

struct DeepSeekProviderProfile: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var presetID: String?
    var baseURL: String
    var wireFormat: DeepSeekWireFormat
    var keySource: DeepSeekKeySource = .official
    var model = DeepSeekHarness.defaultModel1214
    var importedOrigin: String?
    var createdAt = Date()
    var updatedAt = Date()
    // Opaque revision, unrelated to the credential bytes. Legacy records start at nil.
    var credentialRevision: UUID?

    mutating func selectWire(_ next: DeepSeekWireFormat) {
        defer { wireFormat = next }
        guard let presetID, let preset = DeepSeekPreset(rawValue: presetID), preset != .custom else { return }
        func defaultURL(_ wire: DeepSeekWireFormat) -> String {
            let ark = preset == .ark || preset == .responses
            return (ark ? (wire == .anthropicMessages ? DeepSeekPreset.ark : .responses)
                        : (wire == .anthropicMessages ? DeepSeekPreset.deepseek : .chat)).profile().baseURL
        }
        if baseURL == defaultURL(wireFormat) { baseURL = defaultURL(next) }
    }
}

enum DeepSeekPreset: String, CaseIterable, Identifiable {
    case ark, deepseek, chat, responses, custom
    var id: Self { self }
    func profile(_ en: Bool = false) -> DeepSeekProviderProfile {
        let name: String, base: String, wire: DeepSeekWireFormat
        switch self {
        case .ark:
            name = en ? "Volcengine Ark" : "火山方舟"
            base = DeepSeekHarness.defaultAnthropicBaseURL
            wire = .anthropicMessages
        case .deepseek:
            name = en ? "DeepSeek · Messages" : "DeepSeek 官方 · Messages"
            base = "https://api.deepseek.com/anthropic"
            wire = .anthropicMessages
        case .chat:
            name = en ? "DeepSeek · Chat" : "DeepSeek 官方 · Chat"
            base = "https://api.deepseek.com/v1"
            wire = .openaiChat
        case .responses:
            name = en ? "Responses compatible" : "OpenAI Responses 兼容端点"
            base = "https://ark.cn-beijing.volces.com/api/v3"
            wire = .openaiResponses
        case .custom:
            name = en ? "Custom endpoint" : "自定义端点"
            base = ""
            wire = .anthropicMessages
        }
        return .init(name: name, presetID: rawValue, baseURL: base, wireFormat: wire,
                     keySource: self == .custom ? .custom : .official)
    }
}

struct DeepSeekModel: Identifiable {
    let id: String
    let title: String
    var recommended = false
    static let choices: [Self] = [
        .init(id: DeepSeekHarness.defaultModel1214, title: "DeepSeek 1214", recommended: true),
        .init(id: DeepSeekHarness.defaultModel1017, title: "DeepSeek 1017"),
        .init(id: "deepseek-chat", title: "deepseek-chat"),
        .init(id: "deepseek-reasoner", title: "deepseek-reasoner")
    ]
}

enum DeepSeekProfileError: Error {
    case key, endpoint, invalid, missing, keychain
    func message(_ en: Bool) -> String {
        switch self {
        case .key: en ? "Enter a valid API key for this endpoint." : "请输入该端点的有效 API Key。"
        case .endpoint: en ? "Use HTTPS or a loopback HTTP address without credentials or query parameters." : "请使用 HTTPS 或本机回环 HTTP 地址，不含凭据和查询参数。"
        case .invalid: en ? "Check the name and model ID. Keep secrets in the key field only." : "请检查名称和模型 ID。密钥只能填写在密钥栏。"
        case .missing: en ? "Profile no longer exists." : "配置已不存在。"
        case .keychain: en ? "Could not access Keychain. Check its permissions." : "无法读写钥匙串，请检查访问权限。"
        }
    }
}

/// No Codable conformance. The secret only moves from this short-lived value to the vault.
struct DiscoveredAPIConfig: Identifiable, Sendable, CustomStringConvertible {
    let id = UUID()
    let source: String
    let baseURL: String
    let wireFormat: DeepSeekWireFormat
    let model: String
    fileprivate let key: String
    var maskedKey: String { key.count > 12 ? "\(key.prefix(7))••••\(key.suffix(4))" : "••••••••" }
    var description: String { source + " · " + maskedKey }
}

final class DeepSeekProviderStore: @unchecked Sendable {
    #if ODDOT_MEMORY_TEST
    // cfprefsd can reuse an executable's preferences even across different HOME
    // and CFFIXED_USER_HOME values. Keep fixture metadata with its process-only vault.
    static let isolatedDomain = "local.oddot.deepseek.fixture." + UUID().uuidString
    static let profileDefaults = UserDefaults(suiteName: isolatedDomain)!
    #else
    // The sandbox overlay already scopes standard defaults to its private world.
    static let profileDefaults = UserDefaults.standard
    #endif
    static let shared = DeepSeekProviderStore()
    static let changed = Notification.Name("OddotDeepSeekProviderChanged")
    private func notify() { NotificationCenter.default.post(name: Self.changed, object: self) }
    static let service = OddotEdition.keychainPrefix + ".profiles.v1"
    static let metadataKey = "oddot.deepseek.profiles.v1"
    struct Snapshot: Codable, Sendable {
        var profiles = [DeepSeekProviderProfile]()
        var activeID: UUID?
        var active: DeepSeekProviderProfile? { profiles.first { $0.id == activeID } }
    }
    private let lock = NSLock()
    private let defaults: UserDefaults
    #if ODDOT_SANDBOX || ODDOT_MEMORY_TEST
    private var keys = [UUID: String]()
    #endif

    init(defaults: UserDefaults = DeepSeekProviderStore.profileDefaults) { self.defaults = defaults }

    private func load() -> Snapshot {
        guard let data = defaults.data(forKey: Self.metadataKey) else { return Snapshot() }
        return (try? JSONDecoder().decode(Snapshot.self, from: data)) ?? Snapshot()
    }
    var snapshot: Snapshot { lock.withLock { load() } }

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
         kSecAttrAccount as String: id.uuidString]
    }
    private func read(_ id: UUID) throws -> String {
        #if ODDOT_SANDBOX || ODDOT_MEMORY_TEST
        guard let key = keys[id] else { throw DeepSeekProfileError.key }
        return key
        #else
        var lookup = query(id)
        let context = LAContext()
        context.interactionNotAllowed = true
        lookup[kSecUseAuthenticationContext as String] = context
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { throw DeepSeekProfileError.keychain }
        return key
        #endif
    }
    private func write(_ key: String?, for id: UUID) throws {
        #if ODDOT_SANDBOX || ODDOT_MEMORY_TEST
        keys[id] = key
        #else
        let lookup = query(id)
        if let key {
            let data = [kSecValueData as String: Data(key.utf8)]
            var status = SecItemUpdate(lookup as CFDictionary, data as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(lookup.merging(data) { _, new in new } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw DeepSeekProfileError.keychain }
        } else {
            let status = SecItemDelete(lookup as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw DeepSeekProfileError.keychain }
        }
        #endif
    }

    func activeCredentials() throws -> (DeepSeekProviderProfile, String)? {
        try lock.withLock {
            guard let profile = load().active else { return nil }
            return (profile, try read(profile.id))
        }
    }

    static func usableKey(_ value: String?) -> String? {
        guard let key = value?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              !["PROXY_MANAGED", "NULL", "~"].contains(key.uppercased()), !key.hasPrefix("$"),
              !key.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains)
        else { return nil }
        return key
    }

    // Never reuse a saved credential for a different destination on edit or test.
    private func credential(_ profile: DeepSeekProviderProfile, _ replacement: String?) throws -> String {
        if let replacement, !replacement.isEmpty {
            guard let key = Self.usableKey(replacement) else { throw DeepSeekProfileError.key }
            return key
        }
        guard let saved = load().profiles.first(where: { $0.id == profile.id }),
              saved.baseURL == profile.baseURL else { throw DeepSeekProfileError.key }
        return try read(profile.id)
    }

    @discardableResult
    func save(_ input: DeepSeekProviderProfile, apiKey: String? = nil, activate: Bool = false,
              importing: Bool = false) throws -> DeepSeekProviderProfile {
        let saved = try lock.withLock { () -> DeepSeekProviderProfile in
            var profile = input
            profile.name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.model = input.model.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.baseURL = try input.wireFormat.base(input.baseURL)
            profile.updatedAt = Date()
            let key = try credential(profile, apiKey)
            guard !profile.name.isEmpty, WorkOptions.valid(profile.model),
                  ![profile.name, profile.model, profile.baseURL, profile.presetID ?? "", profile.importedOrigin ?? ""]
                    .contains(where: { $0.contains(key) })
            else { throw DeepSeekProfileError.invalid }
            var state = load()
            let firstManualProfile = state.profiles.isEmpty && !importing
            if importing, let existing = state.profiles.first(where: {
                $0.importedOrigin == profile.importedOrigin && $0.wireFormat == profile.wireFormat
                    && (try? $0.wireFormat.base($0.baseURL)) == profile.baseURL && $0.model == profile.model
            }) { return existing }
            profile.credentialRevision = apiKey?.isEmpty == false ? UUID()
                : state.profiles.first(where: { $0.id == profile.id })?.credentialRevision
            if let index = state.profiles.firstIndex(where: { $0.id == profile.id }) {
                profile.createdAt = state.profiles[index].createdAt
                state.profiles[index] = profile
            } else {
                state.profiles.append(profile)
            }
            if firstManualProfile || activate { state.activeID = profile.id }
            let data = try JSONEncoder().encode(state)
            if apiKey?.isEmpty == false { try write(key, for: profile.id) }
            defaults.set(data, forKey: Self.metadataKey)
            return profile
        }
        notify()
        return saved
    }
    func activate(_ id: UUID) throws {
        try lock.withLock {
            var state = load()
            guard state.profiles.contains(where: { $0.id == id }) else { throw DeepSeekProfileError.missing }
            _ = try read(id)
            state.activeID = id
            defaults.set(try JSONEncoder().encode(state), forKey: Self.metadataKey)
        }
        notify()
    }
    @discardableResult
    func duplicate(_ id: UUID, english: Bool = false) throws -> DeepSeekProviderProfile {
        var (copy, key) = try lock.withLock {
            guard let profile = load().profiles.first(where: { $0.id == id }) else { throw DeepSeekProfileError.missing }
            return (profile, try read(id))
        }
        copy.id = UUID()
        copy.createdAt = Date()
        copy.name += english ? " · Copy" : " · 副本"
        return try save(copy, apiKey: key)
    }
    func delete(_ id: UUID) throws {
        try lock.withLock {
            var state = load()
            guard let index = state.profiles.firstIndex(where: { $0.id == id }) else { throw DeepSeekProfileError.missing }
            state.profiles.remove(at: index)
            if state.activeID == id { state.activeID = nil }
            let data = try JSONEncoder().encode(state)
            try write(nil, for: id)
            defaults.set(data, forKey: Self.metadataKey)
        }
        notify()
    }
    func alreadyImported(_ value: DiscoveredAPIConfig) -> Bool {
        snapshot.profiles.contains { $0.importedOrigin == value.source && $0.wireFormat == value.wireFormat
            && (try? $0.wireFormat.base($0.baseURL)) == value.baseURL && $0.model == value.model }
    }
    func importConfig(_ value: DiscoveredAPIConfig) throws {
        try save(.init(name: value.source, baseURL: value.baseURL, wireFormat: value.wireFormat,
                       keySource: .imported, model: value.model, importedOrigin: value.source), apiKey: value.key, importing: true)
    }
}

extension DeepSeekProviderStore {
    // Test and sandbox builds only read explicitly supplied fixture directories.
    static var localHome: URL? {
        #if ODDOT_MEMORY_TEST || ODDOT_SANDBOX
        return nil
        #else
        return FileManager.default.homeDirectoryForCurrentUser
        #endif
    }

    // Parse only scalar assignments. Never evaluate interpolation, commands, or referenced files.
    private static func assignment(_ line: String, separator: Character) -> (String, String)? {
        let parts = line.split(separator: separator, maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let key = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        let raw = parts[1].trimmingCharacters(in: .whitespaces)
        guard !key.hasPrefix("#"), let first = raw.first else { return nil }
        if first == "'" || first == "\"" {
            guard let end = raw.dropFirst().lastIndex(of: first) else { return nil }
            return (key, String(raw[raw.index(after: raw.startIndex)..<end]))
        }
        return (key, String(raw.prefix { $0 != "#" }).trimmingCharacters(in: .whitespaces))
    }

    static func dshValues(home: URL) -> [String: String] {
        guard let text = try? String(contentsOf: home.appendingPathComponent(".dsh/.credentials.yaml"), encoding: .utf8)
        else { return [:] }
        var values = [String: String]()
        for line in text.split(whereSeparator: \.isNewline) {
            if let (key, value) = assignment(String(line), separator: ":") { values[key] = value }
        }
        return values
    }

    func discoverLocalConfigs(home: URL? = DeepSeekProviderStore.localHome,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> [DiscoveredAPIConfig] {
        var found = [DiscoveredAPIConfig]()
        func append(_ source: String, _ raw: String?, _ base: String, _ wire: DeepSeekWireFormat, _ model: String?) {
            guard let key = Self.usableKey(raw), let url = try? wire.base(base),
                  !url.contains(key), !source.contains(key), model?.contains(key) != true else { return }
            let selected = model.flatMap { WorkOptions.valid($0) ? $0 : nil } ?? DeepSeekHarness.defaultModel1214
            found.append(.init(source: source, baseURL: url, wireFormat: wire, model: selected, key: key))
        }
        func scan(_ values: [String: String], source: String) {
            for name in ["ODDOT_DEEPSEEK_API_KEY", "VOLCENGINE_API_KEY", "DEEPSEEK_API_KEY",
                         "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY", "OPENAI_API_KEY"] {
                let base: String, wire: DeepSeekWireFormat, model: String?
                switch name {
                case "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY":
                    base = values["ANTHROPIC_BASE_URL"] ?? "https://api.anthropic.com"
                    wire = .anthropicMessages
                    model = values["ANTHROPIC_MODEL"]
                case "OPENAI_API_KEY":
                    base = values["OPENAI_BASE_URL"] ?? "https://api.openai.com/v1"
                    wire = .openaiResponses
                    model = values["OPENAI_MODEL"]
                case "DEEPSEEK_API_KEY":
                    base = values["DEEPSEEK_BASE_URL"] ?? "https://api.deepseek.com/v1"
                    wire = base.hasSuffix("/anthropic") ? .anthropicMessages : .openaiChat
                    model = values["DEEPSEEK_MODEL"]
                default:
                    let prefix = name == "VOLCENGINE_API_KEY" ? "VOLCENGINE" : "ODDOT_DEEPSEEK"
                    base = values[prefix + "_BASE_URL"] ?? DeepSeekHarness.defaultAnthropicBaseURL
                    wire = .anthropicMessages
                    model = values[prefix + "_MODEL"]
                }
                append(source + " · " + name, values[name], base, wire, model)
            }
        }

        if let home {
            func json(_ path: String) -> [String: Any] {
                guard let data = try? Data(contentsOf: home.appendingPathComponent(path)),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
                return obj
            }
            scan(Self.dshValues(home: home), source: "DSH")
            if let env = json(".claude/settings.json")["env"] as? [String: Any] {
                scan(env.compactMapValues { $0 as? String }, source: "Claude Code")
            }
            let auth = json(".codex/auth.json")["OPENAI_API_KEY"] as? String
            let toml = (try? String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)) ?? ""
            var sections = [String: [String: String]](), section = ""
            for raw in toml.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
                    section = String(line.dropFirst().prefix(upTo: end)).replacingOccurrences(of: "\"", with: "")
                        .replacingOccurrences(of: "'", with: "")
                } else if let (key, value) = Self.assignment(line, separator: "=") {
                    sections[section, default: [:]][key] = value
                }
            }
            let active = sections[""]?["model_provider"]
            var usedAuth = false
            for name in sections.keys.sorted() where name.hasPrefix("model_providers.") && name.split(separator: ".").count == 2 {
                guard let provider = sections[name], let url = provider["base_url"] else { continue }
                let id = String(name.dropFirst("model_providers.".count))
                let wire: DeepSeekWireFormat
                switch provider["wire_api"]?.lowercased() {
                case "chat", "chat_completions", "chat/completions": wire = .openaiChat
                case "messages", "anthropic", "anthropic-messages": wire = .anthropicMessages
                default: wire = .openaiResponses
                }
                let explicit = provider["experimental_bearer_token"] ?? provider["env_key"].flatMap { environment[$0] }
                let key = explicit ?? (active == id ? auth : nil)
                let before = found.count
                append("Codex · " + id, key, url, wire, provider["model"] ?? sections[""]?["model"])
                if found.count > before && key == auth { usedAuth = true }
            }
            if !usedAuth {
                append("Codex · auth.json", auth, "https://api.openai.com/v1", .openaiResponses, sections[""]?["model"])
            }
        }
        scan(environment, source: "ENV")
        return found
    }
}

/// Avoid forwarding credentials on redirects or persisting requests in a URL cache.
final class DeepSeekHTTP: NSObject, URLSessionTaskDelegate {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: DeepSeekHTTP(), delegateQueue: nil)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct DeepSeekConnectionResult: Sendable {
    enum Status { case success, authorization, model, network, endpoint, rateLimit, response, key }
    let status: Status
    let httpStatus: Int?
    let latencyMS: Int
    var passed: Bool { status == .success }
    func message(_ en: Bool) -> String {
        let summary = switch status {
        case .success: en ? "API returned model text" : "API 已返回模型正文"
        case .authorization: en ? "Check key and permissions" : "认证失败，请检查密钥或权限"
        case .model: en ? "Check model ID and access" : "模型不可用，请检查模型 ID 和权限"
        case .network: en ? "Check network or timeout" : "网络异常或连接超时"
        case .endpoint: en ? "Check endpoint and protocol" : "请检查端点与协议"
        case .rateLimit: en ? "Check quota or try later" : "额度不足或请求受限"
        case .response: en ? "Unexpected response" : "服务返回异常，请检查协议"
        case .key: en ? "Enter a valid key" : "请填写有效密钥"
        }
        return [summary, httpStatus.map { "HTTP \($0)" }, "\(latencyMS) ms"].compactMap { $0 }.joined(separator: " · ")
    }
}

extension DeepSeekProviderStore {
    func testConnection(profile: DeepSeekProviderProfile, apiKey: String? = nil) async -> DeepSeekConnectionResult {
        let start = DispatchTime.now().uptimeNanoseconds
        func result(_ status: DeepSeekConnectionResult.Status, _ http: Int? = nil) -> DeepSeekConnectionResult {
            .init(status: status, httpStatus: http, latencyMS: Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
        }
        do {
            guard WorkOptions.valid(profile.model) else { return result(.model) }
            let key = try lock.withLock { try credential(profile, apiKey) }
            let responses = profile.wireFormat == .openaiResponses
            var body: [String: Any] = ["model": profile.model, "stream": false]
            body[responses ? "max_output_tokens" : "max_tokens"] = 16
            body[responses ? "input" : "messages"] = [["role": "user", "content": "ping"]]
            var request = try profile.wireFormat.request(baseURL: profile.baseURL, apiKey: key, body: body)
            request.timeoutInterval = 20
            let session = DeepSeekHTTP.session()
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            guard let http = (response as? HTTPURLResponse)?.statusCode else { return result(.network) }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = String(decoding: data.prefix(8192), as: UTF8.self).lowercased()
            if http == 401 || http == 403 { return result(.authorization, http) }
            if http == 429 { return result(.rateLimit, http) }
            if !(200..<300).contains(http) || json?["error"] is [String: Any] {
                if detail.contains("model") || detail.contains("模型") { return result(.model, http) }
                return result([400, 404, 405, 422].contains(http) ? .endpoint : .response, http)
            }
            typealias Object = [String: Any]
            func nonempty(_ value: Any?) -> Bool {
                (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }
            let valid: Bool
            switch profile.wireFormat {
            case .anthropicMessages:
                valid = ["end_turn", "stop_sequence", "max_tokens"].contains(json?["stop_reason"] as? String ?? "")
                    && (json?["content"] as? [Object])?.contains { $0["type"] as? String == "text" && nonempty($0["text"]) } == true
            case .openaiResponses:
                valid = json?["status"] as? String == "completed" && (json?["output"] as? [Object])?.contains {
                    ($0["content"] as? [Object])?.contains { $0["type"] as? String == "output_text" && nonempty($0["text"]) } == true
                } == true
            case .openaiChat:
                valid = (json?["choices"] as? [Object])?.contains {
                    ["stop", "length"].contains($0["finish_reason"] as? String ?? "")
                        && nonempty(($0["message"] as? Object)?["content"])
                } == true
            }
            return result(valid ? .success : .response, http)
        } catch DeepSeekProfileError.endpoint { return result(.endpoint) }
        catch is DeepSeekProfileError { return result(.key) }
        catch { return result(.network) }
    }
}
