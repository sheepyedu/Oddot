import Combine
import Compression
import CryptoKit
import Darwin
import Foundation
import SQLite3
import Security

// MARK: - Trust Level

enum OpenConnectorTrustLevel: String, Codable, Sendable, Equatable, CaseIterable {
    case officialVerified = "official_verified"
    case communityReviewed = "community_reviewed"
    case localDeveloper = "local_developer"

    init(flexibleRaw: String) {
        switch flexibleRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "official", "official_verified", "official-verified":
            self = .officialVerified
        case "community", "community_reviewed", "community-reviewed",
             "localoffline", "local_offline", "local-offline":
            self = .communityReviewed
        default:
            self = .localDeveloper
        }
    }

    var rank: Int {
        switch self {
        case .localDeveloper: return 0
        case .communityReviewed: return 1
        case .officialVerified: return 2
        }
    }

    func label(_ english: Bool) -> String {
        switch self {
        case .officialVerified:
            return english ? "Official Verified" : "官方认证"
        case .communityReviewed:
            return english ? "Community Reviewed" : "社区审核"
        case .localDeveloper:
            return english ? "Local Developer Import" : "本地开发者导入"
        }
    }

    var symbol: String {
        switch self {
        case .officialVerified: return "checkmark.seal.fill"
        case .communityReviewed: return "person.2.fill"
        case .localDeveloper: return "wrench.and.screwdriver.fill"
        }
    }
}

// MARK: - Runtime Descriptor

struct OpenConnectorRuntime: Codable, Sendable, Equatable {
    enum RuntimeType: String, Codable, Sendable, Equatable {
        case remoteMCP = "remote_mcp"
        case stdioMCP = "stdio_mcp"
        case declarative = "declarative"
        case syncCommand = "sync_command"

        init?(flexibleRaw: String) {
            switch flexibleRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "remote_mcp", "mcp-remote", "remote-mcp", "http_mcp", "mcp_remote":
                self = .remoteMCP
            case "stdio_mcp", "mcp-stdio", "stdio-mcp", "mcp_stdio":
                self = .stdioMCP
            case "declarative", "declarative-http", "declarative_http", "local-file", "local_file":
                self = .declarative
            case "sync_command", "sync-command", "command":
                self = .syncCommand
            default:
                return nil
            }
        }
    }

    struct OAuthConfig: Codable, Sendable, Equatable {
        var authorizationURL: String
        var tokenURL: String
        var scopes: [String]
        var pkce: Bool?

        init(authorizationURL: String, tokenURL: String, scopes: [String] = [], pkce: Bool? = nil) {
            self.authorizationURL = authorizationURL
            self.tokenURL = tokenURL
            self.scopes = scopes
            self.pkce = pkce
        }

        private enum CodingKeys: String, CodingKey {
            case authorizationURL = "authorization_url", authorizationURLCamel = "authorizationUrl"
            case tokenURL = "token_url", tokenURLCamel = "tokenUrl"
            case scopes, pkce
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            authorizationURL = try c.decodeIfPresent(String.self, forKey: .authorizationURL)
                ?? c.decode(String.self, forKey: .authorizationURLCamel)
            tokenURL = try c.decodeIfPresent(String.self, forKey: .tokenURL)
                ?? c.decode(String.self, forKey: .tokenURLCamel)
            scopes = try c.decodeIfPresent([String].self, forKey: .scopes) ?? []
            pkce = try c.decodeIfPresent(Bool.self, forKey: .pkce)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(authorizationURL, forKey: .authorizationURL)
            try c.encode(tokenURL, forKey: .tokenURL)
            try c.encode(scopes, forKey: .scopes)
            try c.encodeIfPresent(pkce, forKey: .pkce)
        }
    }

    struct MCPAuth: Codable, Sendable, Equatable {
        var type: String
        var secretField: String?
        var headerName: String?
        var queryParam: String?
        var oauth: OAuthConfig?

        init(
            type: String = "none",
            secretField: String? = nil,
            headerName: String? = nil,
            queryParam: String? = nil,
            oauth: OAuthConfig? = nil
        ) {
            self.type = type
            self.secretField = secretField
            self.headerName = headerName
            self.queryParam = queryParam
            self.oauth = oauth
        }

        private enum CodingKeys: String, CodingKey {
            case type
            case secretField = "secret_field", secretFieldCamel = "secretField"
            case headerName = "header_name", headerNameCamel = "headerName"
            case queryParam = "query_param", queryParamCamel = "queryParam"
            case oauth
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = (try c.decodeIfPresent(String.self, forKey: .type) ?? "none")
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            secretField = try c.decodeIfPresent(String.self, forKey: .secretField)
                ?? c.decodeIfPresent(String.self, forKey: .secretFieldCamel)
            headerName = try c.decodeIfPresent(String.self, forKey: .headerName)
                ?? c.decodeIfPresent(String.self, forKey: .headerNameCamel)
            queryParam = try c.decodeIfPresent(String.self, forKey: .queryParam)
                ?? c.decodeIfPresent(String.self, forKey: .queryParamCamel)
            oauth = try c.decodeIfPresent(OAuthConfig.self, forKey: .oauth)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(type, forKey: .type)
            try c.encodeIfPresent(secretField, forKey: .secretField)
            try c.encodeIfPresent(headerName, forKey: .headerName)
            try c.encodeIfPresent(queryParam, forKey: .queryParam)
            try c.encodeIfPresent(oauth, forKey: .oauth)
        }
    }

    var type: RuntimeType
    var url: String?
    var transport: String?
    var auth: MCPAuth?
    // Legacy flat auth properties retained for backward-compatible reading/tests
    var authMode: String?
    var authHeader: String?
    var authQueryParam: String?
    var secretKey: String?
    var kind: String?
    var itemsPath: String?
    var query: [String: String]?
    var fileExtensions: [String]?
    var redaction: [String]?
    var runtimeHint: String?
    var timeoutS: Int?
    var cacheTTLS: Int?
    var defaultArgs: [String: LiveMCP.JSONValue]?
    var command: String?
    var args: [String]?
    var env: [String: String]?
    var cwd: String?
    var script: String?
    var method: String?
    var headers: [String: String]?
    var mapping: [String: String]?
    var disableSampling: Bool?
    var allowDynamicLocalEndpoint: Bool?
    var defaultLocalPath: String?

    var endpoint: String? {
        get { url }
        set { url = newValue }
    }

    var acceptedExtensions: [String]? {
        get { fileExtensions }
        set { fileExtensions = newValue }
    }

    var cacheTTL: Int? {
        get { cacheTTLS }
        set { cacheTTLS = newValue }
    }

    init(
        type: RuntimeType,
        url: String? = nil,
        endpoint: String? = nil,
        transport: String? = nil,
        auth: MCPAuth? = nil,
        authMode: String? = nil,
        authHeader: String? = nil,
        authQueryParam: String? = nil,
        secretKey: String? = nil,
        kind: String? = nil,
        itemsPath: String? = nil,
        query: [String: String]? = nil,
        fileExtensions: [String]? = nil,
        acceptedExtensions: [String]? = nil,
        redaction: [String]? = nil,
        runtimeHint: String? = nil,
        timeoutS: Int? = nil,
        cacheTTLS: Int? = nil,
        cacheTTL: Int? = nil,
        defaultArgs: [String: LiveMCP.JSONValue]? = nil,
        command: String? = nil,
        args: [String]? = nil,
        env: [String: String]? = nil,
        cwd: String? = nil,
        script: String? = nil,
        method: String? = nil,
        headers: [String: String]? = nil,
        mapping: [String: String]? = nil,
        disableSampling: Bool? = nil,
        allowDynamicLocalEndpoint: Bool? = nil,
        defaultLocalPath: String? = nil
    ) {
        self.type = type
        self.url = url ?? endpoint
        self.transport = transport
        self.auth = auth ?? Self.synthesizeAuth(
            type: type,
            authMode: authMode,
            authHeader: authHeader,
            authQueryParam: authQueryParam,
            secretKey: secretKey
        )
        self.authMode = authMode
        self.authHeader = authHeader
        self.authQueryParam = authQueryParam
        self.secretKey = secretKey ?? self.auth?.secretField
        self.kind = kind
        self.itemsPath = itemsPath
        self.query = query
        self.fileExtensions = Self.normalizeExtensions(fileExtensions ?? acceptedExtensions)
        self.redaction = redaction
        self.runtimeHint = runtimeHint
        self.timeoutS = timeoutS
        self.cacheTTLS = cacheTTLS ?? cacheTTL
        self.defaultArgs = defaultArgs
        self.command = command
        self.args = args
        self.env = env
        self.cwd = cwd
        self.script = script
        self.method = method
        self.headers = headers
        self.mapping = mapping
        self.disableSampling = disableSampling
        self.allowDynamicLocalEndpoint = allowDynamicLocalEndpoint
        self.defaultLocalPath = defaultLocalPath
    }

    private static func normalizeExtensions(_ raw: [String]?) -> [String]? {
        guard let raw else { return nil }
        let normalized = raw.compactMap { entry -> String? in
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { return nil }
            return trimmed.hasPrefix(".") ? trimmed : "." + trimmed
        }
        return normalized.isEmpty ? nil : normalized
    }

    private static func synthesizeAuth(
        type: RuntimeType,
        authMode: String?,
        authHeader: String?,
        authQueryParam: String?,
        secretKey: String?
    ) -> MCPAuth? {
        if let mode = authMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !mode.isEmpty {
            switch mode {
            case "none":
                return MCPAuth(type: "none")
            case "bearer", "optional_bearer":
                return MCPAuth(type: "bearer", secretField: secretKey)
            case "header", "raw_header", "api_key_or_bearer":
                return MCPAuth(type: "header", secretField: secretKey, headerName: authHeader ?? "Authorization")
            case "query", "query_param":
                return MCPAuth(type: "query", secretField: secretKey, queryParam: authQueryParam ?? "key")
            case "oauth2":
                return MCPAuth(type: "oauth2", secretField: secretKey)
            default:
                break
            }
        }
        if type == .remoteMCP {
            return MCPAuth(type: "none", secretField: secretKey)
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case type, mode, url, endpoint, transport, auth
        case authMode = "auth_mode", authModeCamel = "authMode"
        case authHeader = "auth_header", authHeaderCamel = "authHeader"
        case authQueryParam = "auth_query_param", authQueryParamCamel = "authQueryParam"
        case secretKey = "secret_key", secretKeyCamel = "secretKey"
        case kind
        case itemsPath = "items_path", itemsPathCamel = "itemsPath"
        case query
        case fileExtensions = "file_extensions", fileExtensionsCamel = "fileExtensions"
        case acceptedExtensions = "accepted_extensions", acceptedExtensionsCamel = "acceptedExtensions"
        case redaction
        case runtimeHint = "runtime_hint", runtimeHintCamel = "runtimeHint"
        case timeoutS = "timeout_s", timeoutSCamel = "timeoutS"
        case cacheTTLS = "cache_ttl_s", cacheTTLSCamel = "cacheTtlS"
        case cacheTTL = "cache_ttl", cacheTTLCamel = "cacheTTL"
        case defaultArgs = "default_args", defaultArgsCamel = "defaultArgs"
        case command, args, env, cwd, script, method, headers
        case mapping
        case disableSampling = "disable_sampling", disableSamplingCamel = "disableSampling"
        case allowDynamicLocalEndpoint = "allow_dynamic_local_endpoint"
        case allowDynamicLocalEndpointCamel = "allowDynamicLocalEndpoint"
        case defaultLocalPath = "default_local_path", defaultLocalPathCamel = "defaultLocalPath"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try c.decodeIfPresent(String.self, forKey: .type)
            ?? c.decodeIfPresent(String.self, forKey: .mode)
            ?? ""
        guard let parsedType = RuntimeType(flexibleRaw: rawType) else {
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unsupported runtime type")
        }
        type = parsedType
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? c.decodeIfPresent(String.self, forKey: .endpoint)
        let rawTransport = try c.decodeIfPresent(String.self, forKey: .transport)
        if let rt = rawTransport?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if rt == "streamable_http" || rt == "streamable-http" {
                transport = "streamable-http"
            } else {
                transport = rt
            }
        } else {
            transport = nil
        }
        authMode = try c.decodeIfPresent(String.self, forKey: .authMode) ?? c.decodeIfPresent(String.self, forKey: .authModeCamel)
        authHeader = try c.decodeIfPresent(String.self, forKey: .authHeader) ?? c.decodeIfPresent(String.self, forKey: .authHeaderCamel)
        authQueryParam = try c.decodeIfPresent(String.self, forKey: .authQueryParam) ?? c.decodeIfPresent(String.self, forKey: .authQueryParamCamel)
        secretKey = try c.decodeIfPresent(String.self, forKey: .secretKey) ?? c.decodeIfPresent(String.self, forKey: .secretKeyCamel)
        if let nestedAuth = try c.decodeIfPresent(MCPAuth.self, forKey: .auth) {
            auth = nestedAuth
            if secretKey == nil { secretKey = nestedAuth.secretField }
        } else {
            auth = Self.synthesizeAuth(
                type: parsedType,
                authMode: authMode,
                authHeader: authHeader,
                authQueryParam: authQueryParam,
                secretKey: secretKey
            )
        }
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        itemsPath = try c.decodeIfPresent(String.self, forKey: .itemsPath)
            ?? c.decodeIfPresent(String.self, forKey: .itemsPathCamel)
        query = try c.decodeIfPresent([String: String].self, forKey: .query)
        let rawExts = try c.decodeIfPresent([String].self, forKey: .fileExtensions)
            ?? c.decodeIfPresent([String].self, forKey: .fileExtensionsCamel)
            ?? c.decodeIfPresent([String].self, forKey: .acceptedExtensions)
            ?? c.decodeIfPresent([String].self, forKey: .acceptedExtensionsCamel)
        fileExtensions = Self.normalizeExtensions(rawExts)
        redaction = try c.decodeIfPresent([String].self, forKey: .redaction)
        runtimeHint = try c.decodeIfPresent(String.self, forKey: .runtimeHint)
            ?? c.decodeIfPresent(String.self, forKey: .runtimeHintCamel)
        timeoutS = try c.decodeIfPresent(Int.self, forKey: .timeoutS)
            ?? c.decodeIfPresent(Int.self, forKey: .timeoutSCamel)
        cacheTTLS = try c.decodeIfPresent(Int.self, forKey: .cacheTTLS)
            ?? c.decodeIfPresent(Int.self, forKey: .cacheTTLSCamel)
            ?? c.decodeIfPresent(Int.self, forKey: .cacheTTL)
            ?? c.decodeIfPresent(Int.self, forKey: .cacheTTLCamel)
        defaultArgs = try c.decodeIfPresent([String: LiveMCP.JSONValue].self, forKey: .defaultArgs)
            ?? c.decodeIfPresent([String: LiveMCP.JSONValue].self, forKey: .defaultArgsCamel)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        args = try c.decodeIfPresent([String].self, forKey: .args)
        env = try c.decodeIfPresent([String: String].self, forKey: .env)
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd)
        script = try c.decodeIfPresent(String.self, forKey: .script)
        method = try c.decodeIfPresent(String.self, forKey: .method)
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers)
        mapping = try c.decodeIfPresent([String: String].self, forKey: .mapping)
        disableSampling = try c.decodeIfPresent(Bool.self, forKey: .disableSampling)
            ?? c.decodeIfPresent(Bool.self, forKey: .disableSamplingCamel)
        allowDynamicLocalEndpoint = try c.decodeIfPresent(Bool.self, forKey: .allowDynamicLocalEndpoint)
            ?? c.decodeIfPresent(Bool.self, forKey: .allowDynamicLocalEndpointCamel)
        defaultLocalPath = try c.decodeIfPresent(String.self, forKey: .defaultLocalPath)
            ?? c.decodeIfPresent(String.self, forKey: .defaultLocalPathCamel)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type.rawValue, forKey: .type)
        try c.encodeIfPresent(url, forKey: .url)
        if type == .remoteMCP {
            let normalizedTransport = (transport?.lowercased() == "sse") ? "sse" : "streamable-http"
            try c.encode(normalizedTransport, forKey: .transport)
            let canonicalAuth = auth ?? Self.synthesizeAuth(
                type: type,
                authMode: authMode,
                authHeader: authHeader,
                authQueryParam: authQueryParam,
                secretKey: secretKey
            ) ?? MCPAuth(type: "none")
            try c.encode(canonicalAuth, forKey: .auth)
        } else if let transport, !transport.isEmpty, type != .stdioMCP {
            try c.encode(transport, forKey: .transport)
        }
        try c.encodeIfPresent(kind, forKey: .kind)
        try c.encodeIfPresent(itemsPath, forKey: .itemsPath)
        try c.encodeIfPresent(query, forKey: .query)
        try c.encodeIfPresent(Self.normalizeExtensions(fileExtensions), forKey: .fileExtensions)
        try c.encodeIfPresent(redaction, forKey: .redaction)
        try c.encodeIfPresent(runtimeHint, forKey: .runtimeHint)
        try c.encodeIfPresent(timeoutS, forKey: .timeoutS)
        try c.encodeIfPresent(cacheTTLS, forKey: .cacheTTLS)
        try c.encodeIfPresent(defaultArgs, forKey: .defaultArgs)
        try c.encodeIfPresent(command, forKey: .command)
        try c.encodeIfPresent(args, forKey: .args)
        try c.encodeIfPresent(env, forKey: .env)
        try c.encodeIfPresent(cwd, forKey: .cwd)
        try c.encodeIfPresent(script, forKey: .script)
        try c.encodeIfPresent(method, forKey: .method)
        try c.encodeIfPresent(headers, forKey: .headers)
        try c.encodeIfPresent(mapping, forKey: .mapping)
        try c.encodeIfPresent(disableSampling, forKey: .disableSampling)
        try c.encodeIfPresent(allowDynamicLocalEndpoint, forKey: .allowDynamicLocalEndpoint)
        try c.encodeIfPresent(defaultLocalPath, forKey: .defaultLocalPath)
    }
}

// MARK: - User Config Field

struct OpenConnectorUserField: Codable, Sendable, Equatable, Identifiable {
    enum FieldType: String, Codable, Sendable, Equatable {
        case secret
        case text
        case url
        case directory
        case file
        case clipboard
        case localPortProbe = "local_port_probe"
        case select
        case toggle

        init(flexibleRaw: String, sensitive: Bool = false) {
            if sensitive {
                self = .secret
                return
            }
            switch flexibleRaw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "secret", "password", "token": self = .secret
            case "url", "endpoint": self = .url
            case "directory", "folder": self = .directory
            case "file", "path": self = .file
            case "clipboard": self = .clipboard
            case "local_port_probe", "local-port-probe", "localportprobe": self = .localPortProbe
            case "select", "enum": self = .select
            case "toggle", "boolean", "bool": self = .toggle
            default: self = .text
            }
        }
    }

    struct SelectOption: Codable, Sendable, Equatable, Identifiable {
        var id: String { value }
        var value: String
        var labelZh: String
        var labelEn: String

        func label(_ english: Bool) -> String { english ? labelEn : labelZh }

        private enum CodingKeys: String, CodingKey {
            case value, label
            case labelZh = "label_zh", labelZhCamel = "labelZh"
            case labelEn = "label_en", labelEnCamel = "labelEn"
        }

        init(value: String, labelZh: String, labelEn: String) {
            self.value = value
            self.labelZh = labelZh
            self.labelEn = labelEn
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer().decode(String.self) {
                value = single
                labelZh = single
                labelEn = single
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            value = try c.decode(String.self, forKey: .value)
            let single = try c.decodeIfPresent(String.self, forKey: .label)
            labelZh = try c.decodeIfPresent(String.self, forKey: .labelZh)
                ?? c.decodeIfPresent(String.self, forKey: .labelZhCamel)
                ?? single ?? value
            labelEn = try c.decodeIfPresent(String.self, forKey: .labelEn)
                ?? c.decodeIfPresent(String.self, forKey: .labelEnCamel)
                ?? single ?? value
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(value, forKey: .value)
            try c.encode(labelZh, forKey: .labelZh)
            try c.encode(labelEn, forKey: .labelEn)
        }
    }

    struct PortTarget: Codable, Sendable, Equatable, Identifiable {
        var id: String { "\(port)-\(url)" }
        var port: UInt16
        var label: String
        var url: String
    }

    var id: String
    var type: FieldType
    var titleZh: String
    var titleEn: String
    var descriptionZh: String?
    var descriptionEn: String?
    var placeholderZh: String?
    var placeholderEn: String?
    var required: Bool
    var sensitive: Bool
    var defaultValue: String?
    var portalURL: String?
    var portalLabelZh: String?
    var portalLabelEn: String?
    var allowedExtensions: [String]?
    var options: [SelectOption]?
    var smartPaste: Bool?
    var probePorts: [Int]?
    var probePath: String?
    var probeTargets: [PortTarget]?

    var effectiveProbeTargets: [PortTarget] {
        if let explicit = probeTargets, !explicit.isEmpty {
            return explicit
        }
        guard let ports = probePorts, !ports.isEmpty else { return [] }
        let rawPath = (probePath ?? "/mcp").trimmingCharacters(in: .whitespacesAndNewlines)
        let path = rawPath.isEmpty ? "/mcp" : (rawPath.hasPrefix("/") ? rawPath : "/" + rawPath)
        return ports.compactMap { port -> PortTarget? in
            guard (1...65535).contains(port) else { return nil }
            let u16 = UInt16(port)
            return PortTarget(port: u16, label: ":\(u16)", url: "http://127.0.0.1:\(u16)\(path)")
        }
    }

    func title(_ english: Bool) -> String { english ? titleEn : titleZh }
    func detail(_ english: Bool) -> String? { english ? (descriptionEn ?? descriptionZh) : (descriptionZh ?? descriptionEn) }
    func placeholder(_ english: Bool) -> String {
        (english ? (placeholderEn ?? placeholderZh) : (placeholderZh ?? placeholderEn)) ?? ""
    }
    func portalLabel(_ english: Bool) -> String {
        (english ? (portalLabelEn ?? portalLabelZh) : (portalLabelZh ?? portalLabelEn))
            ?? (english ? "Open portal" : "前往获取")
    }

    init(
        id: String,
        type: FieldType,
        titleZh: String,
        titleEn: String,
        descriptionZh: String? = nil,
        descriptionEn: String? = nil,
        placeholderZh: String? = nil,
        placeholderEn: String? = nil,
        required: Bool = false,
        sensitive: Bool? = nil,
        defaultValue: String? = nil,
        portalURL: String? = nil,
        portalLabelZh: String? = nil,
        portalLabelEn: String? = nil,
        allowedExtensions: [String]? = nil,
        options: [SelectOption]? = nil,
        smartPaste: Bool? = nil,
        probePorts: [Int]? = nil,
        probePath: String? = nil,
        probeTargets: [PortTarget]? = nil
    ) {
        self.id = id
        self.type = type
        self.titleZh = titleZh
        self.titleEn = titleEn
        self.descriptionZh = descriptionZh
        self.descriptionEn = descriptionEn
        self.placeholderZh = placeholderZh
        self.placeholderEn = placeholderEn
        self.required = required
        self.sensitive = sensitive ?? (type == .secret)
        self.defaultValue = defaultValue
        self.portalURL = portalURL
        self.portalLabelZh = portalLabelZh
        self.portalLabelEn = portalLabelEn
        self.allowedExtensions = allowedExtensions
        self.options = options
        self.smartPaste = smartPaste
        self.probePorts = probePorts
        self.probePath = probePath
        self.probeTargets = probeTargets
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, type, title, label, description, help, placeholder, required, sensitive
        case labelZh = "label_zh", labelZhCamel = "labelZh"
        case labelEn = "label_en", labelEnCamel = "labelEn"
        case titleZh = "title_zh", titleZhCamel = "titleZh"
        case titleEn = "title_en", titleEnCamel = "titleEn"
        case helpZh = "help_zh", helpZhCamel = "helpZh"
        case helpEn = "help_en", helpEnCamel = "helpEn"
        case descriptionZh = "description_zh", descriptionZhCamel = "descriptionZh"
        case descriptionEn = "description_en", descriptionEnCamel = "descriptionEn"
        case placeholderZh = "placeholder_zh", placeholderZhCamel = "placeholderZh"
        case placeholderEn = "placeholder_en", placeholderEnCamel = "placeholderEn"
        case defaultValue = "default", defaultValueSnake = "default_value", defaultValueCamel = "defaultValue"
        case portalURL = "portal_url", portalURLCamel = "portalUrl"
        case portalLabelZh = "portal_label_zh", portalLabelZhCamel = "portalLabelZh"
        case portalLabelEn = "portal_label_en", portalLabelEnCamel = "portalLabelEn"
        case allowedExtensions = "allowed_extensions", allowedExtensionsCamel = "allowedExtensions"
        case options
        case smartPaste = "smart_paste", smartPasteCamel = "smartPaste"
        case probePorts = "probe_ports", probePortsCamel = "probePorts"
        case probePath = "probe_path", probePathCamel = "probePath"
        case probeTargets = "probe_targets", probeTargetsCamel = "probeTargets"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .key) ?? c.decode(String.self, forKey: .id)
        let rawType = try c.decodeIfPresent(String.self, forKey: .type) ?? "text"
        let sens = try c.decodeIfPresent(Bool.self, forKey: .sensitive) ?? (rawType.lowercased() == "secret")
        type = FieldType(flexibleRaw: rawType, sensitive: sens)
        sensitive = sens || type == .secret

        func firstString(_ keys: [CodingKeys]) throws -> String? {
            for k in keys {
                if let value = try c.decodeIfPresent(String.self, forKey: k) {
                    return value
                }
            }
            return nil
        }

        let singleLabel = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? (try? c.decodeIfPresent(String.self, forKey: .title))
        let bTitle = (try? c.decodeIfPresent([String: String].self, forKey: .label)) ?? (try? c.decodeIfPresent([String: String].self, forKey: .title))
        let decodedTitleZh = try firstString([.labelZh, .labelZhCamel, .titleZh, .titleZhCamel])
        titleZh = decodedTitleZh ?? bTitle?["zh"] ?? singleLabel ?? id
        let decodedTitleEn = try firstString([.labelEn, .labelEnCamel, .titleEn, .titleEnCamel])
        titleEn = decodedTitleEn ?? bTitle?["en"] ?? singleLabel ?? id

        let singleDesc = (try? c.decodeIfPresent(String.self, forKey: .help)) ?? (try? c.decodeIfPresent(String.self, forKey: .description))
        let bDesc = (try? c.decodeIfPresent([String: String].self, forKey: .help)) ?? (try? c.decodeIfPresent([String: String].self, forKey: .description))
        let decodedDescZh = try firstString([.helpZh, .helpZhCamel, .descriptionZh, .descriptionZhCamel])
        descriptionZh = decodedDescZh ?? bDesc?["zh"] ?? singleDesc
        let decodedDescEn = try firstString([.helpEn, .helpEnCamel, .descriptionEn, .descriptionEnCamel])
        descriptionEn = decodedDescEn ?? bDesc?["en"] ?? singleDesc

        let singlePh = try? c.decodeIfPresent(String.self, forKey: .placeholder)
        placeholderZh = try c.decodeIfPresent(String.self, forKey: .placeholderZh)
            ?? c.decodeIfPresent(String.self, forKey: .placeholderZhCamel) ?? singlePh
        placeholderEn = try c.decodeIfPresent(String.self, forKey: .placeholderEn)
            ?? c.decodeIfPresent(String.self, forKey: .placeholderEnCamel) ?? singlePh
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false

        func decodeFlexibleDefault(_ key: CodingKeys) -> String? {
            guard c.contains(key) else { return nil }
            if let s = try? c.decode(String.self, forKey: key) { return s }
            if let b = try? c.decode(Bool.self, forKey: key) { return b ? "true" : "false" }
            if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
            if let d = try? c.decode(Double.self, forKey: key), d.isFinite {
                return Int64(exactly: d).map(String.init) ?? String(d)
            }
            return nil
        }
        defaultValue = decodeFlexibleDefault(.defaultValueSnake)
            ?? decodeFlexibleDefault(.defaultValue)
            ?? decodeFlexibleDefault(.defaultValueCamel)

        portalURL = try c.decodeIfPresent(String.self, forKey: .portalURL)
            ?? c.decodeIfPresent(String.self, forKey: .portalURLCamel)
        portalLabelZh = try c.decodeIfPresent(String.self, forKey: .portalLabelZh)
            ?? c.decodeIfPresent(String.self, forKey: .portalLabelZhCamel)
        portalLabelEn = try c.decodeIfPresent(String.self, forKey: .portalLabelEn)
            ?? c.decodeIfPresent(String.self, forKey: .portalLabelEnCamel)
        allowedExtensions = try c.decodeIfPresent([String].self, forKey: .allowedExtensions)
            ?? c.decodeIfPresent([String].self, forKey: .allowedExtensionsCamel)
        options = try c.decodeIfPresent([SelectOption].self, forKey: .options)

        if let sp = try? c.decodeIfPresent(Bool.self, forKey: .smartPaste) {
            smartPaste = sp
        } else if let sp = try? c.decodeIfPresent(Bool.self, forKey: .smartPasteCamel) {
            smartPaste = sp
        } else if (try? c.decodeIfPresent(LiveMCP.JSONValue.self, forKey: .smartPaste))?.objectValue != nil
            || (try? c.decodeIfPresent(LiveMCP.JSONValue.self, forKey: .smartPasteCamel))?.objectValue != nil {
            smartPaste = true
        } else {
            smartPaste = nil
        }

        probePorts = try c.decodeIfPresent([Int].self, forKey: .probePorts)
            ?? c.decodeIfPresent([Int].self, forKey: .probePortsCamel)
        probePath = try c.decodeIfPresent(String.self, forKey: .probePath)
            ?? c.decodeIfPresent(String.self, forKey: .probePathCamel)
        let explicitTargets = try c.decodeIfPresent([PortTarget].self, forKey: .probeTargets)
            ?? c.decodeIfPresent([PortTarget].self, forKey: .probeTargetsCamel)
        if let explicitTargets, !explicitTargets.isEmpty {
            probeTargets = explicitTargets
        } else if let ports = probePorts, !ports.isEmpty {
            let rawPath = (probePath ?? "/mcp").trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedPath = rawPath.isEmpty ? "/mcp" : (rawPath.hasPrefix("/") ? rawPath : "/" + rawPath)
            probeTargets = ports.compactMap { p -> PortTarget? in
                guard (1...65535).contains(p) else { return nil }
                let u16 = UInt16(p)
                return PortTarget(port: u16, label: ":\(u16)", url: "http://127.0.0.1:\(u16)\(normalizedPath)")
            }
        } else {
            probeTargets = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .key)
        try c.encode(type.rawValue, forKey: .type)
        try c.encode(titleZh, forKey: .labelZh)
        try c.encode(titleEn, forKey: .labelEn)
        try c.encodeIfPresent(descriptionZh, forKey: .helpZh)
        try c.encodeIfPresent(descriptionEn, forKey: .helpEn)
        try c.encodeIfPresent(placeholderZh, forKey: .placeholderZh)
        try c.encodeIfPresent(placeholderEn, forKey: .placeholderEn)
        try c.encode(required, forKey: .required)
        try c.encodeIfPresent(defaultValue, forKey: .defaultValueSnake)
        try c.encodeIfPresent(portalURL, forKey: .portalURL)
        try c.encodeIfPresent(portalLabelZh, forKey: .portalLabelZh)
        try c.encodeIfPresent(portalLabelEn, forKey: .portalLabelEn)
        try c.encodeIfPresent(allowedExtensions, forKey: .allowedExtensions)
        try c.encodeIfPresent(options, forKey: .options)
        try c.encodeIfPresent(smartPaste, forKey: .smartPaste)
        if let probePorts, !probePorts.isEmpty {
            try c.encode(probePorts, forKey: .probePorts)
            try c.encodeIfPresent(probePath, forKey: .probePath)
        } else if let probeTargets, !probeTargets.isEmpty {
            try c.encode(probeTargets.map { Int($0.port) }, forKey: .probePorts)
            let inferredPath = probePath ?? (URL(string: probeTargets[0].url)?.path).flatMap { $0.isEmpty ? nil : $0 } ?? "/mcp"
            try c.encode(inferredPath, forKey: .probePath)
        }
    }
}

// MARK: - Permissions & Permission Diff

struct OpenConnectorPermissions: Codable, Sendable, Equatable {
    var networkDomains: [String]
    var localNetwork: Bool
    var filesystem: [String]
    var clipboard: Bool
    var macosTCC: [String]
    var processExec: Bool
    var writeTools: Bool
    var redaction: [String]
    var secrets: [String]

    init(
        networkDomains: [String] = [],
        localNetwork: Bool = false,
        filesystem: [String] = [],
        clipboard: Bool = false,
        macosTCC: [String] = [],
        processExec: Bool = false,
        writeTools: Bool = false,
        redaction: [String] = [],
        secrets: [String] = []
    ) {
        self.networkDomains = networkDomains
        self.localNetwork = localNetwork
        self.filesystem = filesystem
        self.clipboard = clipboard
        self.macosTCC = macosTCC
        self.processExec = processExec
        self.writeTools = writeTools
        self.redaction = redaction
        self.secrets = secrets
    }

    private enum CodingKeys: String, CodingKey {
        case networkDomains = "network_domains", networkDomainsCamel = "networkDomains", network
        case localNetwork = "local_network", localNetworkCamel = "localNetwork"
        case allowLoopback = "allowLoopback", allowLoopbackSnake = "allow_loopback"
        case filesystem
        case clipboard
        case macosTCC = "macos_tcc", macosTCCCamel = "macosTCC"
        case processExec = "process_exec", processExecCamel = "processExec"
        case writeTools = "write_tools", writeToolsCamel = "writeTools", writes
        case redaction
        case secrets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawDomains = try c.decodeIfPresent([String].self, forKey: .networkDomains)
            ?? c.decodeIfPresent([String].self, forKey: .networkDomainsCamel)
            ?? c.decodeIfPresent([String].self, forKey: .network)
            ?? []
        networkDomains = rawDomains.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        localNetwork = try c.decodeIfPresent(Bool.self, forKey: .localNetwork)
            ?? c.decodeIfPresent(Bool.self, forKey: .localNetworkCamel)
            ?? c.decodeIfPresent(Bool.self, forKey: .allowLoopback)
            ?? c.decodeIfPresent(Bool.self, forKey: .allowLoopbackSnake)
            ?? false
        if let arr = try? c.decodeIfPresent([String].self, forKey: .filesystem) {
            filesystem = arr.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.lowercased() != "none" }
        } else if let str = try? c.decodeIfPresent(String.self, forKey: .filesystem) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            filesystem = (trimmed.isEmpty || trimmed.lowercased() == "none") ? [] : [trimmed]
        } else {
            filesystem = []
        }
        clipboard = try c.decodeIfPresent(Bool.self, forKey: .clipboard) ?? false
        macosTCC = (try c.decodeIfPresent([String].self, forKey: .macosTCC)
            ?? c.decodeIfPresent([String].self, forKey: .macosTCCCamel)
            ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        processExec = try c.decodeIfPresent(Bool.self, forKey: .processExec)
            ?? c.decodeIfPresent(Bool.self, forKey: .processExecCamel)
            ?? false
        writeTools = try c.decodeIfPresent(Bool.self, forKey: .writeTools)
            ?? c.decodeIfPresent(Bool.self, forKey: .writeToolsCamel)
            ?? c.decodeIfPresent(Bool.self, forKey: .writes)
            ?? false
        redaction = (try c.decodeIfPresent([String].self, forKey: .redaction) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        secrets = try c.decodeIfPresent([String].self, forKey: .secrets) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(networkDomains, forKey: .networkDomains)
        try c.encode(localNetwork, forKey: .localNetwork)
        try c.encode(filesystem, forKey: .filesystem)
        try c.encode(clipboard, forKey: .clipboard)
        try c.encode(macosTCC, forKey: .macosTCC)
        try c.encode(processExec, forKey: .processExec)
        try c.encode(writeTools, forKey: .writeTools)
        try c.encode(redaction, forKey: .redaction)
        if !secrets.isEmpty { try c.encode(secrets, forKey: .secrets) }
    }
}

// MARK: - Manifest

struct OpenConnectorManifest: Codable, Sendable, Equatable {
    struct QuickStep: Codable, Sendable, Equatable, Identifiable {
        var id: String { "\(titleEn)|\(titleZh)|\(detailEn)" }
        var titleZh: String
        var titleEn: String
        var detailZh: String
        var detailEn: String
        var actionUrl: String?
        var actionLabelZh: String?
        var actionLabelEn: String?

        func title(_ english: Bool) -> String { english ? titleEn : titleZh }
        func detail(_ english: Bool) -> String { english ? detailEn : detailZh }
        func actionLabel(_ english: Bool) -> String {
            (english ? (actionLabelEn ?? actionLabelZh) : (actionLabelZh ?? actionLabelEn))
                ?? (english ? "Open" : "打开")
        }

        init(
            titleZh: String,
            titleEn: String,
            detailZh: String = "",
            detailEn: String = "",
            actionUrl: String? = nil,
            actionLabelZh: String? = nil,
            actionLabelEn: String? = nil
        ) {
            self.titleZh = titleZh
            self.titleEn = titleEn
            self.detailZh = detailZh
            self.detailEn = detailEn
            self.actionUrl = actionUrl
            self.actionLabelZh = actionLabelZh
            self.actionLabelEn = actionLabelEn
        }

        private enum CodingKeys: String, CodingKey {
            case titleZh = "title_zh", titleZhCamel = "titleZh", title
            case titleEn = "title_en", titleEnCamel = "titleEn"
            case detailZh = "detail_zh", detailZhCamel = "detailZh", detail
            case detailEn = "detail_en", detailEnCamel = "detailEn"
            case actionUrl = "action_url", actionUrlCamel = "actionUrl"
            case actionLabelZh = "action_label_zh", actionLabelZhCamel = "actionLabelZh"
            case actionLabelEn = "action_label_en", actionLabelEnCamel = "actionLabelEn"
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer().decode(String.self) {
                titleZh = single
                titleEn = single
                detailZh = ""
                detailEn = ""
                actionUrl = nil
                actionLabelZh = nil
                actionLabelEn = nil
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let fallbackTitle = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            titleZh = try c.decodeIfPresent(String.self, forKey: .titleZh)
                ?? c.decodeIfPresent(String.self, forKey: .titleZhCamel)
                ?? fallbackTitle
            titleEn = try c.decodeIfPresent(String.self, forKey: .titleEn)
                ?? c.decodeIfPresent(String.self, forKey: .titleEnCamel)
                ?? fallbackTitle
            let fallbackDetail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
            detailZh = try c.decodeIfPresent(String.self, forKey: .detailZh)
                ?? c.decodeIfPresent(String.self, forKey: .detailZhCamel)
                ?? fallbackDetail
            detailEn = try c.decodeIfPresent(String.self, forKey: .detailEn)
                ?? c.decodeIfPresent(String.self, forKey: .detailEnCamel)
                ?? fallbackDetail
            actionUrl = try c.decodeIfPresent(String.self, forKey: .actionUrl)
                ?? c.decodeIfPresent(String.self, forKey: .actionUrlCamel)
            actionLabelZh = try c.decodeIfPresent(String.self, forKey: .actionLabelZh)
                ?? c.decodeIfPresent(String.self, forKey: .actionLabelZhCamel)
            actionLabelEn = try c.decodeIfPresent(String.self, forKey: .actionLabelEn)
                ?? c.decodeIfPresent(String.self, forKey: .actionLabelEnCamel)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(titleZh, forKey: .titleZh)
            try c.encode(titleEn, forKey: .titleEn)
            try c.encode(detailZh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? titleZh : detailZh, forKey: .detailZh)
            try c.encode(detailEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? titleEn : detailEn, forKey: .detailEn)
            try c.encodeIfPresent(actionUrl, forKey: .actionUrl)
            try c.encodeIfPresent(actionLabelZh, forKey: .actionLabelZh)
            try c.encodeIfPresent(actionLabelEn, forKey: .actionLabelEn)
        }
    }

    struct HotUpdateConfig: Codable, Sendable, Equatable {
        var channel: String?
        var minAppVersion: String?

        init(channel: String? = nil, minAppVersion: String? = nil) {
            self.channel = channel
            self.minAppVersion = minAppVersion
        }

        private enum CodingKeys: String, CodingKey {
            case channel
            case minAppVersion = "min_app_version", minAppVersionCamel = "minAppVersion"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            channel = try c.decodeIfPresent(String.self, forKey: .channel)
            minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion)
                ?? c.decodeIfPresent(String.self, forKey: .minAppVersionCamel)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(channel, forKey: .channel)
            try c.encodeIfPresent(minAppVersion, forKey: .minAppVersion)
        }
    }

    struct Guides: Codable, Sendable, Equatable {
        var humanZh: String?
        var humanEn: String?
        var agentZh: String?
        var agentEn: String?
        var skill: String?
        var quickHtmlZh: String?
        var quickHtmlEn: String?

        init(
            humanZh: String? = nil,
            humanEn: String? = nil,
            agentZh: String? = nil,
            agentEn: String? = nil,
            skill: String? = nil,
            quickHtmlZh: String? = nil,
            quickHtmlEn: String? = nil
        ) {
            self.humanZh = humanZh
            self.humanEn = humanEn
            self.agentZh = agentZh
            self.agentEn = agentEn
            self.skill = skill
            self.quickHtmlZh = quickHtmlZh
            self.quickHtmlEn = quickHtmlEn
        }

        private enum CodingKeys: String, CodingKey {
            case humanZh = "human_zh", humanZhCamel = "humanZh", readmeZh = "readme_zh"
            case humanEn = "human_en", humanEnCamel = "humanEn", readmeEn = "readme_en"
            case agentZh = "agent_zh", agentZhCamel = "agentZh", agent
            case agentEn = "agent_en", agentEnCamel = "agentEn"
            case skill
            case quickHtmlZh = "quick_html_zh", quickHtmlZhCamel = "quickHtmlZh"
            case quickHtmlEn = "quick_html_en", quickHtmlEnCamel = "quickHtmlEn"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            humanZh = try c.decodeIfPresent(String.self, forKey: .humanZh)
                ?? c.decodeIfPresent(String.self, forKey: .humanZhCamel)
                ?? c.decodeIfPresent(String.self, forKey: .readmeZh)
            humanEn = try c.decodeIfPresent(String.self, forKey: .humanEn)
                ?? c.decodeIfPresent(String.self, forKey: .humanEnCamel)
                ?? c.decodeIfPresent(String.self, forKey: .readmeEn)
            let fallbackAgent = try c.decodeIfPresent(String.self, forKey: .agent)
            agentZh = try c.decodeIfPresent(String.self, forKey: .agentZh)
                ?? c.decodeIfPresent(String.self, forKey: .agentZhCamel)
                ?? fallbackAgent
            agentEn = try c.decodeIfPresent(String.self, forKey: .agentEn)
                ?? c.decodeIfPresent(String.self, forKey: .agentEnCamel)
                ?? fallbackAgent
            skill = try c.decodeIfPresent(String.self, forKey: .skill)
            quickHtmlZh = try c.decodeIfPresent(String.self, forKey: .quickHtmlZh)
                ?? c.decodeIfPresent(String.self, forKey: .quickHtmlZhCamel)
            quickHtmlEn = try c.decodeIfPresent(String.self, forKey: .quickHtmlEn)
                ?? c.decodeIfPresent(String.self, forKey: .quickHtmlEnCamel)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(humanZh, forKey: .humanZh)
            try c.encodeIfPresent(humanEn, forKey: .humanEn)
            try c.encodeIfPresent(agentZh, forKey: .agentZh)
            try c.encodeIfPresent(agentEn, forKey: .agentEn)
            try c.encodeIfPresent(skill, forKey: .skill)
            try c.encodeIfPresent(quickHtmlZh, forKey: .quickHtmlZh)
            try c.encodeIfPresent(quickHtmlEn, forKey: .quickHtmlEn)
        }
    }

    struct Icons: Codable, Sendable, Equatable {
        var light: String?
        var dark: String?
        var symbol: String?
        var accentHex: String?
        var appBundleIDs: [String]?

        init(
            light: String? = nil,
            dark: String? = nil,
            symbol: String? = nil,
            accentHex: String? = nil,
            appBundleIDs: [String]? = nil
        ) {
            self.light = light
            self.dark = dark
            self.symbol = symbol
            self.accentHex = accentHex
            self.appBundleIDs = appBundleIDs
        }

        private enum CodingKeys: String, CodingKey {
            case light, dark, symbol
            case accentHex = "accent_hex", accentHexCamel = "accentHex", accentColor = "accent_color"
            case appBundleIDs = "app_bundle_ids", appBundleIDsCamel = "appBundleIDs"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            light = try c.decodeIfPresent(String.self, forKey: .light)
            dark = try c.decodeIfPresent(String.self, forKey: .dark)
            symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
            accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
                ?? c.decodeIfPresent(String.self, forKey: .accentHexCamel)
                ?? c.decodeIfPresent(String.self, forKey: .accentColor)
            appBundleIDs = try c.decodeIfPresent([String].self, forKey: .appBundleIDs)
                ?? c.decodeIfPresent([String].self, forKey: .appBundleIDsCamel)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(light, forKey: .light)
            try c.encodeIfPresent(dark, forKey: .dark)
            try c.encodeIfPresent(symbol, forKey: .symbol)
            try c.encodeIfPresent(accentHex, forKey: .accentHex)
            try c.encodeIfPresent(appBundleIDs, forKey: .appBundleIDs)
        }
    }

    struct Author: Codable, Sendable, Equatable {
        var name: String
        var github: String?
        var url: String?

        private enum CodingKeys: String, CodingKey {
            case name, github, url
        }

        init(name: String, github: String? = nil, url: String? = nil) {
            self.name = name
            self.github = github
            self.url = url
        }

        init(from decoder: Decoder) throws {
            if let str = try? decoder.singleValueContainer().decode(String.self) {
                name = str
                github = nil
                url = nil
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            github = try c.decodeIfPresent(String.self, forKey: .github)
            url = try c.decodeIfPresent(String.self, forKey: .url)
        }
    }

    struct DeclaredTool: Codable, Sendable, Equatable {
        var name: String
        var description: String
        var access: String?
        var requiresConfirmation: Bool?
        var inputSchema: LiveMCP.JSONValue?

        private enum CodingKeys: String, CodingKey {
            case name, description, access
            case requiresConfirmation = "requires_confirmation", requiresConfirmationCamel = "requiresConfirmation"
            case inputSchema = "input_schema", inputSchemaCamel = "inputSchema"
        }

        init(
            name: String,
            description: String = "",
            access: String? = nil,
            requiresConfirmation: Bool? = nil,
            inputSchema: LiveMCP.JSONValue? = nil
        ) {
            self.name = name
            self.description = description
            self.access = access
            self.requiresConfirmation = requiresConfirmation
            self.inputSchema = inputSchema
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
            access = try c.decodeIfPresent(String.self, forKey: .access)
            requiresConfirmation = try c.decodeIfPresent(Bool.self, forKey: .requiresConfirmation)
                ?? c.decodeIfPresent(Bool.self, forKey: .requiresConfirmationCamel)
            inputSchema = try c.decodeIfPresent(LiveMCP.JSONValue.self, forKey: .inputSchema)
                ?? c.decodeIfPresent(LiveMCP.JSONValue.self, forKey: .inputSchemaCamel)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encode(description, forKey: .description)
            try c.encodeIfPresent(access, forKey: .access)
            try c.encodeIfPresent(requiresConfirmation, forKey: .requiresConfirmation)
            try c.encodeIfPresent(inputSchema, forKey: .inputSchema)
        }
    }

    static let validCategories: Set<String> = [
        "office", "mapsTravel", "commerceLife", "socialMedia", "financeBills", "smartHealth",
    ]
    static let validDeclaredTiers: Set<String> = [
        "official", "localOffline", "community",
    ]

    static func canonicalCategory(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              validCategories.contains(trimmed)
        else { return "office" }
        return trimmed
    }

    static func canonicalDeclaredTier(_ raw: String?) -> String {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              validDeclaredTiers.contains(trimmed)
        else { return "community" }
        return trimmed
    }

    var format: String
    var schemaVersion: Int
    var id: String
    var version: String
    var nameZh: String
    var nameEn: String
    var scopeZh: String
    var scopeEn: String
    var declaredTier: String
    var category: String?
    var author: Author?
    var license: String?
    var homepage: String?
    var repository: String?
    var keywords: [String]?
    var upgradesFrom: [String]?
    var icons: Icons?
    var guides: Guides?
    var runtime: OpenConnectorRuntime
    var userConfig: [OpenConnectorUserField]
    var permissions: OpenConnectorPermissions
    var tools: [DeclaredTool]?
    var estimatedClicks: Int?
    var quickSteps: [QuickStep]?
    var hotUpdate: HotUpdateConfig?
    var sourceFormat: String?

    func title(_ english: Bool) -> String { english ? nameEn : nameZh }
    func scope(_ english: Bool) -> String { english ? scopeEn : scopeZh }

    func isCompatibleWithCurrentApp(currentVersion: String = OpenConnector.currentAppVersion) -> Bool {
        guard let minVer = hotUpdate?.minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !minVer.isEmpty
        else { return true }
        return OpenConnector.compareSemVer(currentVersion, minVer) >= 0
    }

    init(
        format: String = OpenConnector.format,
        schemaVersion: Int = 2,
        id: String,
        version: String = "1.0.0",
        nameZh: String,
        nameEn: String,
        scopeZh: String,
        scopeEn: String,
        declaredTier: String = "community",
        category: String? = "office",
        author: Author? = nil,
        license: String? = nil,
        homepage: String? = nil,
        repository: String? = nil,
        keywords: [String]? = nil,
        upgradesFrom: [String]? = nil,
        icons: Icons? = nil,
        guides: Guides? = nil,
        runtime: OpenConnectorRuntime,
        userConfig: [OpenConnectorUserField] = [],
        permissions: OpenConnectorPermissions = OpenConnectorPermissions(),
        tools: [DeclaredTool]? = nil,
        estimatedClicks: Int? = nil,
        quickSteps: [QuickStep]? = nil,
        hotUpdate: HotUpdateConfig? = nil,
        sourceFormat: String? = nil
    ) {
        self.format = format
        self.schemaVersion = schemaVersion
        self.id = id
        self.version = version
        self.nameZh = nameZh
        self.nameEn = nameEn
        self.scopeZh = scopeZh
        self.scopeEn = scopeEn
        self.declaredTier = Self.canonicalDeclaredTier(declaredTier)
        self.category = Self.canonicalCategory(category)
        self.author = author
        self.license = license
        self.homepage = homepage
        self.repository = repository
        self.keywords = keywords
        self.upgradesFrom = upgradesFrom
        self.icons = icons
        self.guides = guides
        self.runtime = runtime
        self.userConfig = userConfig
        self.permissions = permissions
        self.tools = tools
        self.estimatedClicks = estimatedClicks
        self.quickSteps = quickSteps
        self.hotUpdate = hotUpdate
        self.sourceFormat = sourceFormat
    }

    private enum CodingKeys: String, CodingKey {
        case format, id, version, name, scope, category, author, license, homepage, repository, keywords
        case schemaVersion = "schema_version", schemaVersionCamel = "schemaVersion"
        case declaredTier = "declared_tier", declaredTierCamel = "declaredTier", trustTier
        case repoUrl, repoUrlSnake = "repo_url"
        case upgradesFrom = "upgrades_from", upgradesFromCamel = "upgradesFrom"
        case nameZh = "name_zh", nameZhCamel = "nameZh"
        case nameEn = "name_en", nameEnCamel = "nameEn"
        case scopeZh = "scope_zh", scopeZhCamel = "scopeZh"
        case scopeEn = "scope_en", scopeEnCamel = "scopeEn"
        case icons, icon, guides, runtime
        case userConfig = "user_config", userConfigCamel = "userConfig"
        case permissions, tools
        case estimatedClicks = "estimated_clicks", estimatedClicksCamel = "estimatedClicks"
        case quickSteps = "quick_steps", quickStepsCamel = "quickSteps"
        case hotUpdate = "hot_update", hotUpdateCamel = "hotUpdate"
        case sourceFormat = "source_format", sourceFormatCamel = "sourceFormat"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? c.decodeIfPresent(Int.self, forKey: .schemaVersionCamel)
            ?? 2
        id = try c.decode(String.self, forKey: .id)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.0.0"

        let singleName = try? c.decodeIfPresent(String.self, forKey: .name)
        let bName = try? c.decodeIfPresent([String: String].self, forKey: .name)
        nameZh = try c.decodeIfPresent(String.self, forKey: .nameZh)
            ?? c.decodeIfPresent(String.self, forKey: .nameZhCamel)
            ?? bName?["zh"] ?? singleName ?? id
        nameEn = try c.decodeIfPresent(String.self, forKey: .nameEn)
            ?? c.decodeIfPresent(String.self, forKey: .nameEnCamel)
            ?? bName?["en"] ?? singleName ?? nameZh

        let singleScope = try? c.decodeIfPresent(String.self, forKey: .scope)
        let bScope = try? c.decodeIfPresent([String: String].self, forKey: .scope)
        scopeZh = try c.decodeIfPresent(String.self, forKey: .scopeZh)
            ?? c.decodeIfPresent(String.self, forKey: .scopeZhCamel)
            ?? bScope?["zh"] ?? singleScope ?? nameZh
        scopeEn = try c.decodeIfPresent(String.self, forKey: .scopeEn)
            ?? c.decodeIfPresent(String.self, forKey: .scopeEnCamel)
            ?? bScope?["en"] ?? singleScope ?? nameEn

        let rawTier = try c.decodeIfPresent(String.self, forKey: .declaredTier)
            ?? c.decodeIfPresent(String.self, forKey: .declaredTierCamel)
            ?? c.decodeIfPresent(String.self, forKey: .trustTier)
        declaredTier = Self.canonicalDeclaredTier(rawTier)

        let rawCat = try c.decodeIfPresent(String.self, forKey: .category)
        category = Self.canonicalCategory(rawCat)

        author = try c.decodeIfPresent(Author.self, forKey: .author)
        license = try c.decodeIfPresent(String.self, forKey: .license)
        homepage = try c.decodeIfPresent(String.self, forKey: .homepage)
        repository = try c.decodeIfPresent(String.self, forKey: .repository)
            ?? c.decodeIfPresent(String.self, forKey: .repoUrl)
            ?? c.decodeIfPresent(String.self, forKey: .repoUrlSnake)
        keywords = try c.decodeIfPresent([String].self, forKey: .keywords)
        upgradesFrom = try c.decodeIfPresent([String].self, forKey: .upgradesFrom)
            ?? c.decodeIfPresent([String].self, forKey: .upgradesFromCamel)

        if let parsedIcons = try c.decodeIfPresent(Icons.self, forKey: .icons) {
            icons = parsedIcons
        } else if let iconPath = try c.decodeIfPresent(String.self, forKey: .icon) {
            icons = Icons(light: iconPath, dark: iconPath)
        } else {
            icons = nil
        }

        guides = try c.decodeIfPresent(Guides.self, forKey: .guides)
        runtime = try c.decode(OpenConnectorRuntime.self, forKey: .runtime)

        // Never swallow user_config decode errors silently!
        if c.contains(.userConfig) {
            userConfig = try c.decodeIfPresent([OpenConnectorUserField].self, forKey: .userConfig) ?? []
        } else if c.contains(.userConfigCamel) {
            userConfig = try c.decodeIfPresent([OpenConnectorUserField].self, forKey: .userConfigCamel) ?? []
        } else {
            userConfig = []
        }

        permissions = try c.decodeIfPresent(OpenConnectorPermissions.self, forKey: .permissions)
            ?? OpenConnectorPermissions()
        tools = try c.decodeIfPresent([DeclaredTool].self, forKey: .tools)
        estimatedClicks = try c.decodeIfPresent(Int.self, forKey: .estimatedClicks)
            ?? c.decodeIfPresent(Int.self, forKey: .estimatedClicksCamel)
        quickSteps = try c.decodeIfPresent([QuickStep].self, forKey: .quickSteps)
            ?? c.decodeIfPresent([QuickStep].self, forKey: .quickStepsCamel)
        hotUpdate = try c.decodeIfPresent(HotUpdateConfig.self, forKey: .hotUpdate)
            ?? c.decodeIfPresent(HotUpdateConfig.self, forKey: .hotUpdateCamel)
        sourceFormat = try c.decodeIfPresent(String.self, forKey: .sourceFormat)
            ?? c.decodeIfPresent(String.self, forKey: .sourceFormatCamel)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(format, forKey: .format)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(id, forKey: .id)
        try c.encode(version, forKey: .version)
        try c.encode(nameZh, forKey: .name)
        try c.encode(nameEn, forKey: .nameEn)
        try c.encode(scopeZh, forKey: .scope)
        try c.encode(scopeEn, forKey: .scopeEn)
        try c.encode(Self.canonicalDeclaredTier(declaredTier), forKey: .declaredTier)
        try c.encode(Self.canonicalCategory(category), forKey: .category)
        try c.encode(author ?? Author(name: "Oddot Community"), forKey: .author)
        try c.encodeIfPresent(license, forKey: .license)
        try c.encodeIfPresent(homepage, forKey: .homepage)
        try c.encodeIfPresent(repository, forKey: .repository)
        if let keywords, !keywords.isEmpty { try c.encode(keywords, forKey: .keywords) }
        if let upgradesFrom, !upgradesFrom.isEmpty { try c.encode(upgradesFrom, forKey: .upgradesFrom) }
        try c.encodeIfPresent(icons, forKey: .icons)
        try c.encodeIfPresent(guides, forKey: .guides)
        try c.encode(runtime, forKey: .runtime)
        try c.encode(userConfig, forKey: .userConfig)
        try c.encode(permissions, forKey: .permissions)
        try c.encodeIfPresent(tools, forKey: .tools)
        try c.encodeIfPresent(estimatedClicks, forKey: .estimatedClicks)
        if let quickSteps, !quickSteps.isEmpty {
            try c.encode(Array(quickSteps.prefix(4)), forKey: .quickSteps)
        }
        try c.encodeIfPresent(hotUpdate, forKey: .hotUpdate)
        try c.encodeIfPresent(sourceFormat, forKey: .sourceFormat)
    }
}

// MARK: - Installed OpenConnector Record & Platform Engine

struct OpenConnector: Identifiable, Sendable, Equatable {
    static let format = "oddot.connector.v2"
    static let runtimePrefix = "open-"
    static let storageFolder = "open-connectors"
    static let keychainService = OddotEdition.keychainPrefix + ".open-connector"
    static let maxPackageBytes = 25 * 1024 * 1024
    static let maxPackageFiles = 200
    static let maxJSONBytes = 2 * 1024 * 1024

    struct Config: Codable, Sendable, Equatable {
        var scope: String
        var values: [String: String]
        var trust: String?

        init(scope: String = "", values: [String: String] = [:], trust: String? = nil) {
            self.scope = scope
            self.values = values
            self.trust = trust
        }
    }

    struct Receipt: Codable, Sendable, Equatable {
        var scope: String
        var count: Int
        var date: Date
        var cursor: String?
        var trust: String?

        init(scope: String, count: Int, date: Date, cursor: String? = nil, trust: String? = nil) {
            self.scope = scope
            self.count = count
            self.date = date
            self.cursor = cursor
            self.trust = trust
        }
    }

    static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            ?? "1.0.0"
    }

    struct PermissionDiff: Sendable, Equatable {
        let addedDomains: [String]
        let addedLocalNetwork: Bool
        let addedProcessExec: Bool
        let addedWriteTools: Bool
        let addedTCC: [String]
        let addedFilesystem: [String]
        let addedClipboard: Bool
        let addedSecrets: [String]
        let removedRedaction: [String]
        let runtimeChanged: Bool
        let execCommandChanged: Bool
        let addedDynamicLocalEndpoint: Bool

        var expanded: Bool {
            !addedDomains.isEmpty
                || addedLocalNetwork
                || addedProcessExec
                || addedWriteTools
                || !addedTCC.isEmpty
                || !addedFilesystem.isEmpty
                || addedClipboard
                || !addedSecrets.isEmpty
                || !removedRedaction.isEmpty
                || runtimeChanged
                || execCommandChanged
                || addedDynamicLocalEndpoint
        }

        func summaryItems(_ english: Bool) -> [String] {
            var items = [String]()
            if runtimeChanged {
                items.append(english ? "Runtime execution mode changed" : "运行模式发生变更")
            }
            if execCommandChanged {
                items.append(english ? "Local command, arguments, or script changed" : "本机执行命令、参数或脚本发生变更")
            }
            if !addedDomains.isEmpty {
                let joined = addedDomains.joined(separator: ", ")
                items.append(english ? "New network domains: \(joined)" : "新增联网域名：\(joined)")
            }
            if addedLocalNetwork || addedDynamicLocalEndpoint {
                items.append(english ? "Local network / loopback access" : "新增本机或局域网访问")
            }
            if addedProcessExec {
                items.append(english ? "Local process execution (process_exec)" : "新增本机进程执行权限 (process_exec)")
            }
            if addedWriteTools {
                items.append(english ? "External write tools (requires confirmation)" : "新增外部写操作工具（每次强制确认）")
            }
            if !addedTCC.isEmpty {
                let joined = addedTCC.joined(separator: ", ")
                items.append(english ? "New macOS permissions: \(joined)" : "新增 macOS 系统权限：\(joined)")
            }
            if !addedFilesystem.isEmpty {
                let joined = addedFilesystem.joined(separator: ", ")
                items.append(english ? "New filesystem access: \(joined)" : "新增文件系统访问：\(joined)")
            }
            if addedClipboard {
                items.append(english ? "Clipboard read access" : "新增剪贴板读取权限")
            }
            if !addedSecrets.isEmpty {
                let joined = addedSecrets.joined(separator: ", ")
                items.append(english ? "New secret fields requested: \(joined)" : "新增密钥字段请求：\(joined)")
            }
            if !removedRedaction.isEmpty {
                let joined = removedRedaction.joined(separator: ", ")
                items.append(english ? "Removed privacy redaction rules: \(joined)" : "移除了隐私脱敏规则：\(joined)")
            }
            return items
        }
    }

    struct ImportDraft: Sendable {
        let manifest: OpenConnectorManifest
        let stagingDir: URL
        let trust: OpenConnectorTrustLevel
        let verifiedSignature: Bool
        let sourceFilename: String
        let convertedFrom: String?
        let guidePreviewZh: String
        let guidePreviewEn: String

        init(
            manifest: OpenConnectorManifest,
            stagingDir: URL,
            trust: OpenConnectorTrustLevel,
            verifiedSignature: Bool = false,
            sourceFilename: String,
            convertedFrom: String?,
            guidePreviewZh: String,
            guidePreviewEn: String
        ) {
            self.manifest = manifest
            self.stagingDir = stagingDir
            self.trust = trust
            self.verifiedSignature = verifiedSignature
            self.sourceFilename = sourceFilename
            self.convertedFrom = convertedFrom
            self.guidePreviewZh = guidePreviewZh
            self.guidePreviewEn = guidePreviewEn
        }

        func existingConnector(in root: URL) -> OpenConnector? {
            OpenConnector.load(slug: manifest.id, root: root)
        }

        func permissionDiff(in root: URL) -> PermissionDiff? {
            guard let existing = existingConnector(in: root) else { return nil }
            return OpenConnector.permissionDiff(from: existing.manifest, to: manifest)
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: stagingDir)
        }
    }

    enum Problem: Error, Equatable {
        case invalid
        case size
        case tooManyFiles
        case unsafeArchive
        case symlinkRejected
        case sensitive
        case unsafeHTML
        case unsafeSVG
        case unsafeEndpoint
        case permissionDenied
        case incompatibleAppVersion
        case duplicate
        case missing
        case keychain
        case runnerUnavailable
        case syncFailed(String)
        case downloadFailed
        case httpsRequired

        func message(_ en: Bool) -> String {
            switch self {
            case .invalid:
                return en
                    ? "Invalid connector package or manifest. Expected .oddotpkg, .mcpb, .dxt, or a valid v2/Codex/MCP Registry JSON."
                    : "连接器包或清单格式无效。请选择有效的 .oddotpkg、.mcpb、.dxt 或 v2 / Codex / MCP Registry JSON 文件。"
            case .size:
                return en
                    ? "Package exceeds the 25 MB safety limit."
                    : "连接器包体积超过 25 MB 安全上限。"
            case .tooManyFiles:
                return en
                    ? "Package contains more than 200 files."
                    : "连接器包内文件数量超过 200 个上限。"
            case .unsafeArchive:
                return en
                    ? "Rejected unsafe archive entry (path traversal or unsupported compression)."
                    : "已拦截不安全的压缩包路径或格式（禁止越界路径）。"
            case .symlinkRejected:
                return en
                    ? "Symbolic links are not allowed inside connector packages."
                    : "出于安全原因，连接器包内禁止包含符号链接。"
            case .sensitive:
                return en
                    ? "Remove credentials from the package, URL or plain text fields. Use a dedicated credential field."
                    : "请移除包、地址或普通文本字段中的凭据，改用专用密钥字段。"
            case .unsafeHTML:
                return en
                    ? "Bundled HTML guide failed static safety check (scripts, forms, iframes, external sources, or inline event handlers are forbidden)."
                    : "内置 HTML 指南未通过静态安全校验（禁止脚本、表单、iframe、外部资源或内联事件处理器）。"
            case .unsafeSVG:
                return en
                    ? "Bundled SVG icon failed safety check (scripts, entities, event handlers, or external references are forbidden)."
                    : "内置 SVG 图标未通过安全校验（禁止脚本、实体声明、事件处理器或外部链接）。"
            case .unsafeEndpoint:
                return en
                    ? "Connector endpoint violates HTTPS or network allowlist security rules."
                    : "连接器服务地址不符合 HTTPS 或域名白名单安全规则。"
            case .permissionDenied:
                return en
                    ? "Connector runtime requires permissions not declared in its manifest (e.g. process_exec)."
                    : "连接器运行模式缺少清单中声明的必需权限（如 process_exec）。"
            case .incompatibleAppVersion:
                return en
                    ? "This connector version requires a newer version of Oddot."
                    : "此连接器版本需要更新的奇异点应用版本。"
            case .duplicate:
                return en
                    ? "A connector with this ID already exists."
                    : "已存在同 ID 的连接器。"
            case .missing:
                return en
                    ? "Could not read the connector file or installation folder."
                    : "无法读取连接器文件或安装目录。"
            case .keychain:
                return en
                    ? "Could not access macOS Keychain for this connector."
                    : "无法读写此连接器的系统钥匙串。"
            case .runnerUnavailable:
                return en
                    ? "Open connector runner is unavailable in this installation."
                    : "当前安装中未找到开放连接器运行组件。"
            case .syncFailed("invalid_source_path"):
                return en ? "Select an existing, readable file or folder of the requested type, not a symbolic link."
                          : "所选文件或文件夹不可用。请重新选择类型匹配、可读取的原始文件或目录。"
            case .syncFailed("certificate_error"):
                return en ? "The source certificate could not be verified. Check the server certificate and system clock."
                          : "无法验证来源的 HTTPS 证书。请检查服务端证书和系统时间。"
            case .syncFailed("tls_error"):
                return en ? "TLS handshake failed. Check connectivity to the source." : "TLS 握手失败，请检查当前网络能否直接访问该来源。"
            case .syncFailed(let code):
                return en
                    ? "Connector sync failed (\(code)). Check configuration, credentials, and permissions."
                    : "连接器同步失败（\(code)）。请检查配置、凭据与权限。"
            case .downloadFailed:
                return en
                    ? "Could not download the connector package from the remote URL."
                    : "无法从远程链接下载连接器包。"
            case .httpsRequired:
                return en
                    ? "Remote connector imports must use a valid public HTTPS URL."
                    : "远程导入连接器必须使用合法的公网 HTTPS 链接。"
            }
        }
    }

    let slug: String
    let manifest: OpenConnectorManifest
    let trust: OpenConnectorTrustLevel
    var config: Config
    var receipt: Receipt?
    var failureCode: String?
    let root: URL

    var id: String { Self.runtimeID(slug) }

    var primarySecretKey: String {
        if let authField = manifest.runtime.auth?.secretField?.trimmingCharacters(in: .whitespacesAndNewlines),
           !authField.isEmpty {
            return authField
        }
        if let explicit = manifest.runtime.secretKey, !explicit.isEmpty { return explicit }
        if let first = manifest.userConfig.first(where: { $0.sensitive || $0.type == .secret }) {
            return first.id
        }
        if let declared = manifest.permissions.secrets.first, !declared.isEmpty {
            return declared
        }
        return "primary"
    }

    var info: ConnectorInfo {
        var item = ConnectorInfo(
            id,
            manifest.nameZh,
            manifest.nameEn,
            manifest.scopeZh,
            manifest.scopeEn
        )
        item.openConnector = self
        let snapshotExists = FileManager.default.fileExists(atPath: Self.snapshotURL(root: root, slug: slug).path)
        item.connected = receipt != nil && snapshotExists
        item.lastSync = receipt?.date
        item.issue = failureCode != nil
        return item
    }

    // MARK: - Identifiers & Paths

    private static let reservedSlugs: Set<String> = [
        "oddot", "wechat", "system", "local", "default", "open", "account", "accounts",
    ]

    static func isValidSlug(_ slug: String) -> Bool {
        guard slug.range(of: #"^[a-z][a-z0-9-]{1,47}\z"#, options: .regularExpression) != nil else { return false }
        guard !reservedSlugs.contains(slug), !slug.hasPrefix("open-"), !slug.hasPrefix("local-"), !slug.hasPrefix("account-") else {
            return false
        }
        return true
    }

    static func runtimeID(_ slug: String) -> String {
        runtimePrefix + slug
    }

    static func isValidRuntimeID(_ id: String) -> Bool {
        slug(fromRuntimeID: id) != nil
    }

    static func slug(fromRuntimeID id: String) -> String? {
        guard id.hasPrefix(runtimePrefix) else { return nil }
        let candidate = String(id.dropFirst(runtimePrefix.count))
        return isValidSlug(candidate) ? candidate : nil
    }

    static func baseFolder(root: URL) -> URL {
        root.appendingPathComponent(storageFolder, isDirectory: true)
    }

    static func folder(root: URL, slug: String) -> URL {
        baseFolder(root: root).appendingPathComponent(slug, isDirectory: true)
    }

    static func packageURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("package", isDirectory: true)
    }

    static func manifestURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("manifest.json")
    }

    static func configURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("config.json")
    }

    static func receiptURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("receipt.json")
    }

    static func snapshotURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("snapshot.sqlite3")
    }

    static func failureURL(root: URL, slug: String) -> URL {
        folder(root: root, slug: slug).appendingPathComponent("failure")
    }

    // MARK: - SemVer Comparison & Permission Diff

    static func compareSemVer(_ lhs: String, _ rhs: String) -> Int {
        func parts(_ version: String) -> [Int] {
            let clean = version.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^[vV]"#, with: "", options: .regularExpression)
                .split(separator: "-", maxSplits: 1).first.map(String.init) ?? "0"
            return clean.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parts(lhs)
        let b = parts(rhs)
        let count = max(a.count, b.count)
        for idx in 0..<count {
            let av = idx < a.count ? a[idx] : 0
            let bv = idx < b.count ? b[idx] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }

    private static func domainCoveredByOld(_ domain: String, oldDomains: [String]) -> Bool {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let oldSet = Set(oldDomains.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) })
        if oldSet.contains(d) { return true }
        if d.hasPrefix("*.") { return false }
        return hostMatchesAllowlist(d, allowlist: Array(oldSet))
    }

    static func permissionDiff(from old: OpenConnectorManifest, to new: OpenConnectorManifest) -> PermissionDiff {
        let oldP = old.permissions
        let newP = new.permissions
        let oldDomains = oldP.networkDomains.map { $0.lowercased() }
        let newDomains = newP.networkDomains.map { $0.lowercased() }
        let addedDomains = Array(Set(newDomains.filter { !domainCoveredByOld($0, oldDomains: oldDomains) })).sorted()
        let oldTCC = Set(oldP.macosTCC.map { $0.lowercased() })
        let newTCC = Set(newP.macosTCC.map { $0.lowercased() })
        let oldFS = Set(oldP.filesystem.map { $0.lowercased() })
        let newFS = Set(newP.filesystem.map { $0.lowercased() })

        let oldSecrets = secretKeys(old)
        let newSecrets = secretKeys(new)
        let addedSecrets = newSecrets.subtracting(oldSecrets).sorted()

        let oldRedaction = Set(oldP.redaction.map { $0.lowercased() })
            .union((old.runtime.redaction ?? []).map { $0.lowercased() })
        let newRedaction = Set(newP.redaction.map { $0.lowercased() })
            .union((new.runtime.redaction ?? []).map { $0.lowercased() })
        let removedRedaction = oldRedaction.subtracting(newRedaction).sorted()

        let runtimeChanged = (old.runtime.type != new.runtime.type)
            || (old.runtime.type == .declarative && (old.runtime.kind ?? "") != (new.runtime.kind ?? ""))
        let execCommandChanged = (old.runtime.command ?? "") != (new.runtime.command ?? "")
            || (old.runtime.args ?? []) != (new.runtime.args ?? [])
            || (old.runtime.cwd ?? "") != (new.runtime.cwd ?? "")
            || (old.runtime.script ?? "") != (new.runtime.script ?? "")
        let addedDynamicLocalEndpoint = (old.runtime.allowDynamicLocalEndpoint != true)
            && (new.runtime.allowDynamicLocalEndpoint == true)

        return PermissionDiff(
            addedDomains: addedDomains,
            addedLocalNetwork: !oldP.localNetwork && newP.localNetwork,
            addedProcessExec: !oldP.processExec && newP.processExec,
            addedWriteTools: !oldP.writeTools && newP.writeTools,
            addedTCC: newTCC.subtracting(oldTCC).sorted(),
            addedFilesystem: newFS.subtracting(oldFS).sorted(),
            addedClipboard: !oldP.clipboard && newP.clipboard,
            addedSecrets: addedSecrets,
            removedRedaction: removedRedaction,
            runtimeChanged: runtimeChanged,
            execCommandChanged: execCommandChanged,
            addedDynamicLocalEndpoint: addedDynamicLocalEndpoint
        )
    }

    // MARK: - Security Scanners

    private static let secretPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:gh[pousr]_|github_pat_|sk-[A-Za-z0-9]|ntn_|ya29\.|xox[baprs]-|AKIA[0-9A-Z]{12})[A-Za-z0-9_\-]{8,}"#, options: []),
        try! NSRegularExpression(pattern: #"(?:password|passwd|secret|token|api[_-]?key|access[_-]?token)["']?\s*[:=]\s*["']?(?!\$\{)[A-Za-z0-9_\-\.]{12,}"#, options: [.caseInsensitive]),
    ]

    private static let hexEntityRegex = try! NSRegularExpression(pattern: #"&#[xX]([0-9A-Fa-f]{1,6});?"#)
    private static let decEntityRegex = try! NSRegularExpression(pattern: #"&#([0-9]{1,7});?"#)
    private static let namedEntities: [(String, String)] = [
        ("&colon;", ":"), ("&tab;", "\t"), ("&newline;", "\n"),
        ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"),
        ("&sol;", "/"), ("&bsol;", "\\"), ("&lpar;", "("), ("&rpar;", ")"),
        ("&amp;", "&"),
    ]

    private static func decodeHTMLEntities(_ text: String) -> String {
        var current = text
        for _ in 0..<2 {
            var next = current
            // Hex entities
            let hexMatches = hexEntityRegex.matches(in: next, range: NSRange(next.startIndex..., in: next)).reversed()
            for m in hexMatches {
                guard let fullRange = Range(m.range, in: next),
                      let valRange = Range(m.range(at: 1), in: next),
                      let code = UInt32(next[valRange], radix: 16),
                      let scalar = UnicodeScalar(code)
                else { continue }
                next.replaceSubrange(fullRange, with: String(scalar))
            }
            // Decimal entities
            let decMatches = decEntityRegex.matches(in: next, range: NSRange(next.startIndex..., in: next)).reversed()
            for m in decMatches {
                guard let fullRange = Range(m.range, in: next),
                      let valRange = Range(m.range(at: 1), in: next),
                      let code = UInt32(next[valRange], radix: 10),
                      let scalar = UnicodeScalar(code)
                else { continue }
                next.replaceSubrange(fullRange, with: String(scalar))
            }
            // Named entities (case-insensitive)
            for (entity, replacement) in namedEntities {
                next = next.replacingOccurrences(of: entity, with: replacement, options: .caseInsensitive)
            }
            if next == current { break }
            current = next
        }
        return current
    }

    private static let unsafeHTMLPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"<\s*(?:script|svg|math|form|base|iframe|object|embed|link|applet|video|audio|source|picture|track)\b"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\bon[a-z0-9_-]+\s*="#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"(?:java|vb)script\s*:"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"data\s*:\s*text/html"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"data\s*:\s*image/svg\+xml"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:srcset|poster|background|ping)\s*="#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:url|image-set|-webkit-image-set|expression)\s*\("#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"@import\b"#, options: [.caseInsensitive]),
    ]

    private static let cssCommentRegex = try! NSRegularExpression(pattern: #"/\*.*?\*/"#, options: [.dotMatchesLineSeparators])
    private static let cssHexEscapeRegex = try! NSRegularExpression(pattern: #"\\([0-9a-fA-F]{1,6})[ \t\r\n\f]?"#)
    private static let cssCharEscapeRegex = try! NSRegularExpression(pattern: #"\\([^\r\n\f0-9a-fA-F])"#)
    private static let cssForbiddenScanRegex = try! NSRegularExpression(
        pattern: #"(?:\b(?:url|image-set|-webkit-image-set|expression)\s*\(|@import\b|(?:https?|javascript|vbscript)\s*:)"#,
        options: [.caseInsensitive]
    )
    private static let styleBlockRegex = try! NSRegularExpression(
        pattern: #"<\s*style\b[^>]*>(.*?)<\s*/\s*style\s*>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let styleAttrRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9_-])style\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )
    private static let metaHttpEquivAttrRegex = try! NSRegularExpression(
        pattern: #"\bhttp-equiv\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )
    private static let metaTagRegex = try! NSRegularExpression(
        pattern: #"<\s*meta\b(?:"[^"]*"|'[^']*'|[^>"'])*>"#,
        options: [.caseInsensitive]
    )
    private static let metaContentAttrRegex = try! NSRegularExpression(
        pattern: #"\bcontent\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )

    private static func normalizeCSSForSafety(_ raw: String) -> String {
        var current = raw
        for _ in 0..<4 {
            var next = cssCommentRegex.stringByReplacingMatches(
                in: current,
                range: NSRange(current.startIndex..., in: current),
                withTemplate: ""
            )
            // Decode CSS hex escapes (e.g. \75rl or \000075 rl)
            let hexMatches = cssHexEscapeRegex.matches(in: next, range: NSRange(next.startIndex..., in: next)).reversed()
            for m in hexMatches {
                guard let full = Range(m.range, in: next),
                      let val = Range(m.range(at: 1), in: next),
                      let code = UInt32(next[val], radix: 16),
                      code != 0,
                      let scalar = UnicodeScalar(code)
                else { continue }
                next.replaceSubrange(full, with: String(scalar))
            }
            // Decode single-character CSS backslash escapes (e.g. u\rl)
            next = cssCharEscapeRegex.stringByReplacingMatches(
                in: next,
                range: NSRange(next.startIndex..., in: next),
                withTemplate: "$1"
            )
            if next == current { break }
            current = next
        }
        return current
    }

    private static let htmlSrcAttrRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9_-])src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )

    private static let unsafeSVGPatterns: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"<!\s*ENTITY\b"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"<!\s*DOCTYPE\b"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"<\s*(?:script|iframe|object|embed|applet|foreignObject|animate|set)\b"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\bon[a-z0-9_-]+\s*="#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"(?:java|vb)script\s*:"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"data\s*:\s*text/html"#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\burl\s*\("#, options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"@import\b"#, options: [.caseInsensitive]),
    ]

    private static let svgHrefAttrRegex = try! NSRegularExpression(
        pattern: #"(?<![a-z0-9_-])(?:xlink:)?href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )

    private static let schemeBypassRegex = try! NSRegularExpression(
        pattern: #"(?:javascript|vbscript):|data:text/html|data:image/svg\+xml"#,
        options: [.caseInsensitive]
    )

    static func containsSensitiveSecret(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return secretPatterns.contains { $0.firstMatch(in: text, range: range) != nil }
    }

    static func validateStaticHTML(_ html: String) throws {
        guard !html.contains("\0") else { throw Problem.unsafeHTML }
        let decoded = decodeHTMLEntities(html)
        for sample in [html, decoded] {
            let range = NSRange(sample.startIndex..., in: sample)
            for regex in unsafeHTMLPatterns {
                if regex.firstMatch(in: sample, range: range) != nil {
                    throw Problem.unsafeHTML
                }
            }
            // Strip ASCII whitespace/control chars to catch j\tava\nscript: obfuscation
            let compact = String(sample.unicodeScalars.filter { $0.value > 0x20 })
            let compactRange = NSRange(compact.startIndex..., in: compact)
            if schemeBypassRegex.firstMatch(in: compact, range: compactRange) != nil {
                throw Problem.unsafeHTML
            }
            // Validate CSS blocks and inline style attributes after comment/escape normalization
            for m in styleBlockRegex.matches(in: sample, range: range) {
                guard let r = Range(m.range(at: 1), in: sample) else { continue }
                let css = normalizeCSSForSafety(String(sample[r]))
                let cssRange = NSRange(css.startIndex..., in: css)
                if cssForbiddenScanRegex.firstMatch(in: css, range: cssRange) != nil {
                    throw Problem.unsafeHTML
                }
            }
            for m in styleAttrRegex.matches(in: sample, range: range) {
                let rawCSS: String
                if let r = Range(m.range(at: 1), in: sample) { rawCSS = String(sample[r]) }
                else if let r = Range(m.range(at: 2), in: sample) { rawCSS = String(sample[r]) }
                else if let r = Range(m.range(at: 3), in: sample) { rawCSS = String(sample[r]) }
                else { rawCSS = "" }
                let css = normalizeCSSForSafety(decodeHTMLEntities(rawCSS))
                let cssRange = NSRange(css.startIndex..., in: css)
                if cssForbiddenScanRegex.firstMatch(in: css, range: cssRange) != nil {
                    throw Problem.unsafeHTML
                }
            }
            // Validate every http-equiv attribute (independent of fragile [^>]* matching)
            for m in metaHttpEquivAttrRegex.matches(in: sample, range: range) {
                let rawVal: String
                if let r = Range(m.range(at: 1), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(m.range(at: 2), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(m.range(at: 3), in: sample) { rawVal = String(sample[r]) }
                else { rawVal = "" }
                let he = String(decodeHTMLEntities(rawVal).unicodeScalars.filter { $0.value > 0x20 }).lowercased()
                guard he == "content-security-policy" || he == "content-type" else {
                    throw Problem.unsafeHTML
                }
            }
            // For any <meta http-equiv="content-security-policy">, enforce strict no-network/no-script policy
            for m in metaTagRegex.matches(in: sample, range: range) {
                guard let r = Range(m.range, in: sample) else { continue }
                let tag = String(sample[r])
                let tagRange = NSRange(tag.startIndex..., in: tag)
                guard let heMatch = metaHttpEquivAttrRegex.firstMatch(in: tag, range: tagRange) else { continue }
                let rawHE: String
                if let hr = Range(heMatch.range(at: 1), in: tag) { rawHE = String(tag[hr]) }
                else if let hr = Range(heMatch.range(at: 2), in: tag) { rawHE = String(tag[hr]) }
                else if let hr = Range(heMatch.range(at: 3), in: tag) { rawHE = String(tag[hr]) }
                else { rawHE = "" }
                let he = String(decodeHTMLEntities(rawHE).unicodeScalars.filter { $0.value > 0x20 }).lowercased()
                guard he == "content-security-policy" else { continue }
                let contentVal: String
                if let cm = metaContentAttrRegex.firstMatch(in: tag, range: tagRange) {
                    if let cr = Range(cm.range(at: 1), in: tag) { contentVal = String(tag[cr]) }
                    else if let cr = Range(cm.range(at: 2), in: tag) { contentVal = String(tag[cr]) }
                    else if let cr = Range(cm.range(at: 3), in: tag) { contentVal = String(tag[cr]) }
                    else { contentVal = "" }
                } else {
                    contentVal = ""
                }
                let cspLower = decodeHTMLEntities(contentVal).lowercased()
                if !cspLower.contains("default-src 'none'")
                    || cspLower.contains("http:")
                    || cspLower.contains("https:")
                    || cspLower.contains("//")
                    || cspLower.contains("unsafe-eval")
                    || (cspLower.contains("script-src") && !cspLower.contains("script-src 'none'")) {
                    throw Problem.unsafeHTML
                }
            }
            // Validate every src=... attribute: ONLY allow safe non-SVG data:image/
            for match in htmlSrcAttrRegex.matches(in: sample, range: range) {
                let rawVal: String
                if let r = Range(match.range(at: 1), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(match.range(at: 2), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(match.range(at: 3), in: sample) { rawVal = String(sample[r]) }
                else { rawVal = "" }
                let val = decodeHTMLEntities(rawVal)
                    .unicodeScalars.filter { $0.value > 0x20 }
                let normalized = String(val).lowercased()
                let isAllowedDataImage = normalized.hasPrefix("data:image/")
                    && !normalized.hasPrefix("data:image/svg")
                if !isAllowedDataImage {
                    throw Problem.unsafeHTML
                }
            }
        }
    }

    static func validateSVG(_ svg: String) throws {
        guard !svg.contains("\0") else { throw Problem.unsafeSVG }
        let decoded = decodeHTMLEntities(svg)
        for sample in [svg, decoded] {
            let range = NSRange(sample.startIndex..., in: sample)
            for regex in unsafeSVGPatterns {
                if regex.firstMatch(in: sample, range: range) != nil {
                    throw Problem.unsafeSVG
                }
            }
            let compact = String(sample.unicodeScalars.filter { $0.value > 0x20 })
            let compactRange = NSRange(compact.startIndex..., in: compact)
            if schemeBypassRegex.firstMatch(in: compact, range: compactRange) != nil {
                throw Problem.unsafeSVG
            }
            for match in svgHrefAttrRegex.matches(in: sample, range: range) {
                let rawVal: String
                if let r = Range(match.range(at: 1), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(match.range(at: 2), in: sample) { rawVal = String(sample[r]) }
                else if let r = Range(match.range(at: 3), in: sample) { rawVal = String(sample[r]) }
                else { rawVal = "" }
                let normalized = String(decodeHTMLEntities(rawVal).unicodeScalars.filter { $0.value > 0x20 }).lowercased()
                // Only local fragment anchors (#id) are permitted in SVG href
                if !normalized.hasPrefix("#") {
                    throw Problem.unsafeSVG
                }
            }
        }
    }

    private static func sanitizeRelativePath(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !trimmed.hasPrefix("/"), !trimmed.contains("\\"), !trimmed.contains("\0") else {
            throw Problem.unsafeArchive
        }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.contains(".."), !parts.contains(".") else {
            throw Problem.unsafeArchive
        }
        return trimmed
    }

    // MARK: - Strict Public Domain, Wildcard Allowlist & SSRF Validators

    private static let blockedMetadataHostnames: Set<String> = [
        "localhost",
        "metadata",
        "metadata.google.internal",
        "metadata.goog",
        "metadata.tencentyun.com",
        "metadata.aliyun.com",
        "metadata.azure.com",
        "metadata.azure.internal",
        "instance-data",
        "instance-data.ec2.internal",
        "169.254.169.254",
        "100.100.100.200",
        "fd00:ec2::254",
    ]

    private static func stripBracketsAndDot(_ raw: String) -> String? {
        var h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !h.isEmpty else { return nil }
        if h.hasPrefix("[") && h.hasSuffix("]") && h.count >= 2 {
            h = String(h.dropFirst().dropLast())
        }
        if h.hasSuffix(".") { h = String(h.dropLast()) }
        guard !h.isEmpty,
              !h.contains("%"),
              h.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F })
        else { return nil }
        return h
    }

    private static func looksLikeNumericOrObfuscatedIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return false }
        return parts.allSatisfy { part in
            guard !part.isEmpty else { return false }
            if part.hasPrefix("0x") {
                let hex = part.dropFirst(2)
                return !hex.isEmpty && hex.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
            }
            return part.allSatisfy { ("0"..."9").contains($0) }
        }
    }

    private static func parseCanonicalIPv4(_ host: String) -> (UInt8, UInt8, UInt8, UInt8)? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets = [UInt8]()
        octets.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let val = UInt8(part) else { return nil }
            octets.append(val)
        }
        return (octets[0], octets[1], octets[2], octets[3])
    }

    private static func isNonGlobalIPv4(_ ip: (UInt8, UInt8, UInt8, UInt8)) -> Bool {
        if ip.0 == 0 { return true }                                        // 0.0.0.0/8
        if ip.0 == 10 { return true }                                       // 10.0.0.0/8 RFC1918
        if ip.0 == 100 && (64...127).contains(ip.1) { return true }         // 100.64.0.0/10 CGNAT + Alibaba metadata
        if ip.0 == 127 { return true }                                      // 127.0.0.0/8 loopback
        if ip.0 == 169 && ip.1 == 254 { return true }                       // 169.254.0.0/16 link-local / cloud metadata
        if ip.0 == 172 && (16...31).contains(ip.1) { return true }          // 172.16.0.0/12 RFC1918
        if ip.0 == 192 && ip.1 == 0 && (ip.2 == 0 || ip.2 == 2) { return true }
        if ip.0 == 192 && ip.1 == 168 { return true }                       // 192.168.0.0/16 RFC1918
        if ip.0 == 198 && (ip.1 == 18 || ip.1 == 19) { return true }        // 198.18.0.0/15 benchmark
        if ip.0 == 198 && ip.1 == 51 && ip.2 == 100 { return true }
        if ip.0 == 203 && ip.1 == 0 && ip.2 == 113 { return true }
        if ip.0 >= 224 { return true }                                      // multicast / reserved / broadcast
        return false
    }

    private static func parseIPv6(_ host: String) -> [UInt8]? {
        guard host.contains(":") else { return nil }
        var addr = in6_addr()
        let ok = host.withCString { inet_pton(AF_INET6, $0, &addr) }
        guard ok == 1 else { return nil }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func isNonGlobalIPv6(_ v6: [UInt8]) -> Bool {
        guard v6.count == 16 else { return true }
        if v6.allSatisfy({ $0 == 0 }) { return true }                                         // ::
        if v6[0..<15].allSatisfy({ $0 == 0 }) && v6[15] == 1 { return true }                  // ::1 loopback
        if v6[0] == 0xFE && (v6[1] & 0xC0) == 0x80 { return true }                            // fe80::/10 link-local
        if v6[0] == 0xFE && (v6[1] & 0xC0) == 0xC0 { return true }                            // fec0::/10 site-local
        if (v6[0] & 0xFE) == 0xFC { return true }                                             // fc00::/7 ULA (incl. fd00:ec2::254)
        if v6[0] == 0xFF { return true }                                                      // ff00::/8 multicast
        // Block ALL IPv4-mapped (::ffff:...) and IPv4-compatible IPv6 addresses
        if v6[0..<10].allSatisfy({ $0 == 0 }) && v6[10] == 0xFF && v6[11] == 0xFF { return true }
        if v6[0..<12].allSatisfy({ $0 == 0 }) { return true }
        // NAT64 well-known prefix 64:ff9b::/96 and documentation 2001:db8::/32
        if v6[0] == 0x00 && v6[1] == 0x64 && v6[2] == 0xFF && v6[3] == 0x9B { return true }
        if v6[0] == 0x20 && v6[1] == 0x01 && v6[2] == 0x0D && v6[3] == 0xB8 { return true }
        return false
    }

    private static func isValidDNSLabel(_ label: Substring) -> Bool {
        guard !label.isEmpty, label.count <= 63,
              label.first != "-", label.last != "-",
              label.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" })
        else { return false }
        return true
    }

    static func isBlockedOrNonPublicHost(_ rawHost: String) -> Bool {
        guard let host = stripBracketsAndDot(rawHost) else { return true }
        if blockedMetadataHostnames.contains(host)
            || host.hasSuffix(".local")
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".internal")
            || host.hasPrefix("metadata.azure.")
            || host.hasSuffix(".arpa") {
            return true
        }
        if host.contains(":") {
            guard let v6 = parseIPv6(host) else { return true }
            return isNonGlobalIPv6(v6)
        }
        if let v4 = parseCanonicalIPv4(host) {
            return isNonGlobalIPv4(v4)
        }
        if looksLikeNumericOrObfuscatedIPv4(host) {
            return true
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy(isValidDNSLabel) else {
            return true
        }
        return false
    }

    static func isValidDomainAllowlistEntry(_ domain: String) -> Bool {
        let d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !d.isEmpty, d.count <= 253,
              !d.contains("/"), !d.contains(" "), !d.contains("\\"),
              !d.contains(":"), !d.contains("@"), !d.contains("?"), !d.contains("#"),
              !d.hasSuffix(".")
        else { return false }

        let base: String
        if d.hasPrefix("*.") {
            base = String(d.dropFirst(2))
            guard !base.isEmpty, !base.contains("*") else { return false }
        } else {
            guard !d.contains("*") else { return false }
            base = d
        }
        // Forbid IP literals & numeric-obfuscated IPs in domain allowlists
        if parseCanonicalIPv4(base) != nil || looksLikeNumericOrObfuscatedIPv4(base) || parseIPv6(base) != nil {
            return false
        }
        // Require >= 2 valid DNS labels (forbids `*`, `*.com`, single-label hosts)
        let labels = base.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy(isValidDNSLabel) else { return false }
        guard !isBlockedOrNonPublicHost(base) else { return false }
        return true
    }

    static func hostMatchesAllowlist(_ host: String, allowlist: [String]) -> Bool {
        guard let normalized = stripBracketsAndDot(host),
              !isBlockedOrNonPublicHost(normalized)
        else { return false }
        for rawEntry in allowlist {
            let entry = rawEntry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard isValidDomainAllowlistEntry(entry) else { continue }
            if entry == normalized { return true }
            if entry.hasPrefix("*.") {
                let suffix = String(entry.dropFirst(1)) // ".example.com"
                if normalized.hasSuffix(suffix), normalized.count > suffix.count {
                    let sub = normalized.dropLast(suffix.count)
                    if !sub.contains("."), isValidDNSLabel(sub) {
                        return true
                    }
                }
            }
        }
        return false
    }

    private static let configTemplateRegex = try! NSRegularExpression(
        pattern: #"\$\{config\.([A-Za-z][A-Za-z0-9_-]*)\}"#
    )

    private static func validateManifest(_ manifest: OpenConnectorManifest, packageDir: URL) throws {
        guard manifest.format == Self.format, manifest.schemaVersion == 2, isValidSlug(manifest.id),
              Set(manifest.userConfig.map(\.id)).count == manifest.userConfig.count,
              manifest.userConfig.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw Problem.invalid
        }
        guard !manifest.userConfig.contains(where: {
            ($0.type == .secret || $0.sensitive) && $0.defaultValue?.isEmpty == false
        }) else { throw Problem.sensitive }
        for label in [manifest.nameZh, manifest.nameEn, manifest.scopeZh, manifest.scopeEn, manifest.version] {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  trimmed.count <= 180,
                  trimmed.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw Problem.invalid }
        }
        if (manifest.runtime.type == .stdioMCP || manifest.runtime.type == .syncCommand),
           !manifest.permissions.processExec {
            throw Problem.permissionDenied
        }
        if manifest.runtime.type == .remoteMCP,
           manifest.permissions.networkDomains.isEmpty && !manifest.permissions.localNetwork {
            throw Problem.unsafeEndpoint
        }
        for domain in manifest.permissions.networkDomains {
            guard isValidDomainAllowlistEntry(domain) else { throw Problem.unsafeEndpoint }
        }
        if let endpointStr = manifest.runtime.url?.trimmingCharacters(in: .whitespacesAndNewlines),
           !endpointStr.isEmpty {
            let range = NSRange(endpointStr.startIndex..., in: endpointStr)
            let hasConfigTemplate = configTemplateRegex.firstMatch(in: endpointStr, range: range) != nil
            if hasConfigTemplate {
                // Allow ${config.*} templates ONLY when networkDomains or localNetwork is declared
                guard !manifest.permissions.networkDomains.isEmpty || manifest.permissions.localNetwork else {
                    throw Problem.unsafeEndpoint
                }
                if endpointStr.contains("${secret.") || endpointStr.contains("${secret:") {
                    throw Problem.unsafeEndpoint
                }
            } else {
                guard let url = URL(string: endpointStr),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "https" || scheme == "http",
                      url.user == nil, url.password == nil, url.fragment == nil,
                      let host = url.host?.lowercased(), !host.isEmpty
                else {
                    throw Problem.unsafeEndpoint
                }
                if (try? LiveMCP.validateDynamicLocalEndpoint(url)) != nil {
                    // Local / LAN endpoints require permissions.localNetwork == true
                    guard manifest.permissions.localNetwork else {
                        throw Problem.unsafeEndpoint
                    }
                } else {
                    // Public endpoints MUST be HTTPS, non-blocked, and explicitly matched by networkDomains
                    guard scheme == "https",
                          !isBlockedOrNonPublicHost(host),
                          !manifest.permissions.networkDomains.isEmpty,
                          hostMatchesAllowlist(host, allowlist: manifest.permissions.networkDomains)
                    else {
                        throw Problem.unsafeEndpoint
                    }
                }
            }
        }
        // Validate relative paths referenced by manifest
        let relPaths: [String?] = [
            manifest.icons?.light, manifest.icons?.dark,
            manifest.guides?.humanZh, manifest.guides?.humanEn,
            manifest.guides?.agentZh, manifest.guides?.agentEn,
            manifest.guides?.skill,
            manifest.guides?.quickHtmlZh, manifest.guides?.quickHtmlEn,
            manifest.runtime.script,
            manifest.runtime.cwd,
        ]
        for rawPath in relPaths {
            _ = try sanitizeRelativePath(rawPath)
        }
        // Scan serialized manifest for hardcoded secrets
        let encoded = try JSONEncoder().encode(manifest)
        let manifestString = String(decoding: encoded, as: UTF8.self)
        if containsSensitiveSecret(manifestString) {
            throw Problem.sensitive
        }
        // Walk packageDir: reject symlinks, validate HTML, SVG, and text secrets
        try auditDirectory(packageDir)
    }

    private static func auditDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        let resolvedRoot = dir.resolvingSymlinksInPath().path
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else { return }
        var fileCount = 0
        var totalSize = 0
        for case let item as URL in enumerator {
            let values = try item.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if values.isSymbolicLink == true {
                throw Problem.symlinkRejected
            }
            let resolvedItem = item.resolvingSymlinksInPath().path
            guard resolvedItem == resolvedRoot || resolvedItem.hasPrefix(resolvedRoot + "/") else {
                throw Problem.unsafeArchive
            }
            if values.isRegularFile == true {
                fileCount += 1
                guard fileCount <= maxPackageFiles else { throw Problem.tooManyFiles }
                let size = values.fileSize ?? 0
                totalSize += size
                guard totalSize <= maxPackageBytes else { throw Problem.size }
                let ext = item.pathExtension.lowercased()
                if ["html", "htm"].contains(ext) {
                    guard size <= maxJSONBytes, let data = try? Data(contentsOf: item),
                          let text = String(data: data, encoding: .utf8)
                    else { throw Problem.unsafeHTML }
                    try validateStaticHTML(text)
                    if containsSensitiveSecret(text) { throw Problem.sensitive }
                } else if ext == "svg" {
                    guard size <= maxJSONBytes, let data = try? Data(contentsOf: item),
                          let text = String(data: data, encoding: .utf8)
                    else { throw Problem.unsafeSVG }
                    try validateSVG(text)
                    if containsSensitiveSecret(text) { throw Problem.sensitive }
                } else if ["md", "markdown", "json", "txt", "yaml", "yml", "toml"].contains(ext), size <= maxJSONBytes {
                    if let data = try? Data(contentsOf: item),
                       let text = String(data: data, encoding: .utf8) {
                        if text.contains("\0") { throw Problem.invalid }
                        if containsSensitiveSecret(text) { throw Problem.sensitive }
                    }
                }
            }
        }
    }

    // MARK: - Pure Swift Safe ZIP Extractor

    private static let crc32Table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { throw Problem.unsafeArchive }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { throw Problem.unsafeArchive }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func inflateRawDeflate(_ compressed: Data, maxOutputBytes: Int) throws -> Data {
        if compressed.isEmpty { return Data() }
        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }
        var stream = compression_stream(
            dst_ptr: dummy,
            dst_size: 0,
            src_ptr: UnsafePointer(dummy),
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw Problem.unsafeArchive
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { outBuffer.deallocate() }

        var output = Data()
        try compressed.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            stream.src_ptr = base
            stream.src_size = compressed.count
            while true {
                stream.dst_ptr = outBuffer
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    guard output.count + produced <= maxOutputBytes else { throw Problem.size }
                    output.append(outBuffer, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_OK {
                    if produced == 0 && stream.src_size == 0 {
                        throw Problem.unsafeArchive
                    }
                } else {
                    throw Problem.unsafeArchive
                }
            }
        }
        return output
    }

    static func extractSafeZIP(_ archiveURL: URL, to destination: URL) throws {
        let data = try LocalConnector.read(archiveURL, max: maxPackageBytes)
        guard data.count >= 22 else { throw Problem.unsafeArchive }

        // Locate End of Central Directory (0x06054b50)
        let minOffset = max(0, data.count - 65_557)
        var eocdOffset: Int?
        var pos = data.count - 22
        while pos >= minOffset {
            if data[pos] == 0x50, data[pos + 1] == 0x4B, data[pos + 2] == 0x05, data[pos + 3] == 0x06 {
                let commentLen = Int(try readUInt16LE(data, at: pos + 20))
                if pos + 22 + commentLen == data.count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }
        guard let eocd = eocdOffset else { throw Problem.unsafeArchive }

        let totalEntries = Int(try readUInt16LE(data, at: eocd + 10))
        let cdSize = Int(try readUInt32LE(data, at: eocd + 12))
        let cdOffset = Int(try readUInt32LE(data, at: eocd + 16))
        guard totalEntries > 0, totalEntries <= maxPackageFiles * 2,
              cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= eocd
        else { throw Problem.unsafeArchive }

        struct Entry {
            let name: String
            let isDirectory: Bool
            let isExecutable: Bool
            let method: UInt16
            let expectedCRC: UInt32
            let compressedSize: Int
            let uncompressedSize: Int
            let localHeaderOffset: Int
        }

        var entries = [Entry]()
        var cursor = cdOffset
        var declaredUncompressedTotal = 0
        var regularCount = 0

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdOffset + cdSize else { throw Problem.unsafeArchive }
            let sig = try readUInt32LE(data, at: cursor)
            guard sig == 0x02014b50 else { throw Problem.unsafeArchive }

            let flags = try readUInt16LE(data, at: cursor + 8)
            guard (flags & 0x0001) == 0 else { throw Problem.unsafeArchive } // reject encrypted
            let method = try readUInt16LE(data, at: cursor + 10)
            guard method == 0 || method == 8 else { throw Problem.unsafeArchive }
            let expectedCRC = try readUInt32LE(data, at: cursor + 16)
            let compressedSize = Int(try readUInt32LE(data, at: cursor + 20))
            let uncompressedSize = Int(try readUInt32LE(data, at: cursor + 24))
            let nameLen = Int(try readUInt16LE(data, at: cursor + 28))
            let extraLen = Int(try readUInt16LE(data, at: cursor + 30))
            let commentLen = Int(try readUInt16LE(data, at: cursor + 32))
            let externalAttr = try readUInt32LE(data, at: cursor + 38)
            let localHeaderOffset = Int(try readUInt32LE(data, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= cdOffset + cdSize else { throw Problem.unsafeArchive }
            guard let rawName = String(data: data[nameStart..<nameEnd], encoding: .utf8),
                  !rawName.isEmpty, !rawName.contains("\0")
            else { throw Problem.unsafeArchive }

            // Check UNIX file mode in upper 16 bits of external attributes
            let unixMode = (externalAttr >> 16) & 0o170000
            let isExecutable = ((externalAttr >> 16) & 0o111) != 0
            if unixMode == 0o120000 { // S_IFLNK
                throw Problem.symlinkRejected
            }
            if unixMode != 0 && unixMode != 0o100000 && unixMode != 0o040000 {
                throw Problem.unsafeArchive
            }

            // Validate entry path against traversal
            guard !rawName.hasPrefix("/"), !rawName.contains("\\"), !rawName.contains(":") else {
                throw Problem.unsafeArchive
            }
            let isDir = rawName.hasSuffix("/") || unixMode == 0o040000
            let trimmed = isDir ? String(rawName.dropLast(rawName.hasSuffix("/") ? 1 : 0)) : rawName
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            if !trimmed.isEmpty {
                guard !parts.contains(".."), !parts.contains("."), !parts.contains("") else {
                    throw Problem.unsafeArchive
                }
            }

            // Ignore macOS AppleDouble junk directories cleanly
            if parts.first == "__MACOSX" || parts.last == ".DS_Store" {
                cursor = nameEnd + extraLen + commentLen
                continue
            }

            if !isDir {
                regularCount += 1
                guard regularCount <= maxPackageFiles else { throw Problem.tooManyFiles }
                declaredUncompressedTotal += uncompressedSize
                guard declaredUncompressedTotal <= maxPackageBytes else { throw Problem.size }
            }

            entries.append(Entry(
                name: trimmed,
                isDirectory: isDir,
                isExecutable: isExecutable,
                method: method,
                expectedCRC: expectedCRC,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            ))
            cursor = nameEnd + extraLen + commentLen
        }

        // Detect optional single top-level wrapper folder containing manifest.json
        let nonEmpty = entries.filter { !$0.name.isEmpty }
        let topFolders = Set(nonEmpty.compactMap { $0.name.split(separator: "/").first.map(String.init) })
        let stripPrefix: String?
        if topFolders.count == 1, let sole = topFolders.first,
           nonEmpty.contains(where: { $0.name == "\(sole)/manifest.json" }) {
            stripPrefix = sole + "/"
        } else {
            stripPrefix = nil
        }

        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let resolvedDest = destination.resolvingSymlinksInPath().path
        var actualTotalBytes = 0
        var seenFiles = Set<String>()

        for entry in nonEmpty {
            let relative: String
            if let prefix = stripPrefix {
                if entry.name == String(prefix.dropLast()) { continue }
                guard entry.name.hasPrefix(prefix) else { throw Problem.unsafeArchive }
                relative = String(entry.name.dropFirst(prefix.count))
            } else {
                relative = entry.name
            }
            guard !relative.isEmpty else { continue }
            let target = destination.appendingPathComponent(relative)
            let resolvedTarget = target.resolvingSymlinksInPath().path
            guard resolvedTarget.hasPrefix(resolvedDest + "/") else {
                throw Problem.unsafeArchive
            }

            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                continue
            }

            // APFS case-insensitive deduplication
            guard seenFiles.insert(relative.lowercased()).inserted else { throw Problem.unsafeArchive }

            // Parse local file header
            let lh = entry.localHeaderOffset
            guard lh >= 0, lh + 30 <= cdOffset else { throw Problem.unsafeArchive }
            guard try readUInt32LE(data, at: lh) == 0x04034b50 else { throw Problem.unsafeArchive }
            let lhNameLen = Int(try readUInt16LE(data, at: lh + 26))
            let lhExtraLen = Int(try readUInt16LE(data, at: lh + 28))
            let payloadStart = lh + 30 + lhNameLen + lhExtraLen
            let payloadEnd = payloadStart + entry.compressedSize
            guard payloadEnd <= cdOffset else { throw Problem.unsafeArchive }
            let compressedSlice = Data(data[payloadStart..<payloadEnd])

            let remainingBudget = maxPackageBytes - actualTotalBytes
            guard remainingBudget >= 0 else { throw Problem.size }

            let plain: Data
            if entry.method == 0 {
                guard compressedSlice.count <= remainingBudget else { throw Problem.size }
                plain = compressedSlice
            } else {
                plain = try inflateRawDeflate(compressedSlice, maxOutputBytes: remainingBudget)
            }
            guard plain.count == entry.uncompressedSize else { throw Problem.unsafeArchive }
            guard crc32(plain) == entry.expectedCRC else { throw Problem.unsafeArchive }
            actualTotalBytes += plain.count
            guard actualTotalBytes <= maxPackageBytes else { throw Problem.size }

            try fm.createDirectory(
                at: target.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try plain.write(to: target, options: .atomic)
            try fm.setAttributes([.posixPermissions: entry.isExecutable ? 0o700 : 0o600], ofItemAtPath: target.path)
        }
    }

    // MARK: - Multi-Format Importer

    private static func findSiblingCodexMCP(for pluginURL: URL) -> URL? {
        let parent = pluginURL.deletingLastPathComponent()
        var candidates = [
            parent.appendingPathComponent("mcp.json"),
            parent.appendingPathComponent(".mcp.json"),
        ]
        if parent.lastPathComponent == ".codex-plugin" {
            let grand = parent.deletingLastPathComponent()
            candidates.append(grand.appendingPathComponent("mcp.json"))
            candidates.append(grand.appendingPathComponent(".mcp.json"))
        }
        let fm = FileManager.default
        for cand in candidates {
            guard fm.fileExists(atPath: cand.path),
                  (try? cand.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                      $0.isRegularFile == true && $0.isSymbolicLink != true
                  }) == true,
                  let bytes = try? LocalConnector.read(cand, max: maxJSONBytes),
                  let obj = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  (obj["mcpServers"] as? [String: Any])?.isEmpty == false
                    || (obj["mcp_servers"] as? [String: Any])?.isEmpty == false
            else { continue }
            return cand
        }
        return nil
    }

    static func canParse(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "oddotpkg" || ext == "mcpb" || ext == "dxt" {
            return true
        }
        guard ext == "json",
              let data = try? LocalConnector.read(url, max: maxJSONBytes),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        if let format = obj["format"] as? String {
            if format == Self.format { return true }
            // Never intercept v1 or legacy v1 formats.
            if format == LocalConnector.currentFormat || format == LocalConnector.previousFormat { return false }
        }
        if let servers = obj["mcpServers"] as? [String: Any], !servers.isEmpty { return true }
        if let servers = obj["mcp_servers"] as? [String: Any], !servers.isEmpty { return true }
        if let name = obj["name"] as? String, !name.isEmpty,
           (obj["remotes"] is [Any] || obj["packages"] is [Any]) {
            return true
        }
        if url.lastPathComponent.lowercased() == "plugin.json",
           findSiblingCodexMCP(for: url) != nil {
            return true
        }
        return false
    }

    static func normalizeSlug(_ raw: String) -> String {
        let lower = raw.lowercased()
        let lastComponent = lower.split(separator: "/").last.map(String.init) ?? lower
        var cleaned = lastComponent.replacingOccurrences(of: #"[^a-z0-9-]+"#, with: "-", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"-{2,}"#, with: "-", options: .regularExpression)
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if let first = cleaned.first, !first.isLetter {
            cleaned = "c-" + cleaned
        }
        if cleaned.count < 2 {
            let digest = SHA256.hash(data: Data(raw.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            cleaned = "conn-" + digest
        }
        if cleaned.count > 48 {
            cleaned = String(cleaned.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        }
        if reservedSlugs.contains(cleaned) || cleaned.hasPrefix("open-") || cleaned.hasPrefix("local-") || cleaned.hasPrefix("account-") {
            cleaned = "ext-" + String(cleaned.prefix(43))
        }
        return cleaned
    }

    private static func isValidNativeV2Dict(_ obj: [String: Any]) -> Bool {
        guard obj["format"] as? String == Self.format,
              let sv = obj["schema_version"] as? Int, sv == 2,
              let name = obj["name"] as? String, !name.isEmpty,
              let nameEn = obj["name_en"] as? String, !nameEn.isEmpty,
              let scope = obj["scope"] as? String, !scope.isEmpty,
              let scopeEn = obj["scope_en"] as? String, !scopeEn.isEmpty,
              let perms = obj["permissions"] as? [String: Any],
              perms["redaction"] is [Any]
        else { return false }
        return true
    }

    static func parse(
        _ url: URL,
        trust: OpenConnectorTrustLevel = .localDeveloper,
        verifiedSignature: Bool = false
    ) throws -> ImportDraft {
        let ext = url.pathExtension.lowercased()
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("oddot-open-draft-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            switch ext {
            case "oddotpkg":
                try extractSafeZIP(url, to: staging)
                let manifestFile = staging.appendingPathComponent("manifest.json")
                let data = try LocalConnector.read(manifestFile, max: maxJSONBytes)
                let manifest = try JSONDecoder().decode(OpenConnectorManifest.self, from: data)
                try validateManifest(manifest, packageDir: staging)
                // Keep original package/manifest.json verbatim!
                return buildDraft(
                    manifest: manifest,
                    staging: staging,
                    trust: trust,
                    verifiedSignature: verifiedSignature,
                    filename: url.lastPathComponent,
                    convertedFrom: nil
                )

            case "mcpb", "dxt":
                try extractSafeZIP(url, to: staging)
                let manifestFile = staging.appendingPathComponent("manifest.json")
                let data = try LocalConnector.read(manifestFile, max: maxJSONBytes)
                let manifest = try convertMCPBManifest(data, staging: staging)
                let canonical = try encodeCanonicalManifest(manifest)
                try canonical.write(to: manifestFile, options: .atomic)
                try validateManifest(manifest, packageDir: staging)
                return buildDraft(
                    manifest: manifest,
                    staging: staging,
                    trust: trust,
                    verifiedSignature: verifiedSignature,
                    filename: url.lastPathComponent,
                    convertedFrom: ext == "dxt" ? "DXT" : "MCPB"
                )

            case "json":
                let data = try LocalConnector.read(url, max: maxJSONBytes)
                guard let rawText = String(data: data, encoding: .utf8), !rawText.contains("\0") else {
                    throw Problem.invalid
                }
                if containsSensitiveSecret(rawText) {
                    throw Problem.sensitive
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw Problem.invalid
                }
                let manifest: OpenConnectorManifest
                let convertedFrom: String?
                var keepVerbatim = false
                if obj["format"] as? String == Self.format {
                    manifest = try JSONDecoder().decode(OpenConnectorManifest.self, from: data)
                    convertedFrom = nil
                    keepVerbatim = isValidNativeV2Dict(obj)
                } else if obj["mcpServers"] is [String: Any] || obj["mcp_servers"] is [String: Any] {
                    manifest = try convertCodexMCP(obj, filename: url.deletingPathExtension().lastPathComponent)
                    convertedFrom = "Codex mcp.json"
                } else if url.lastPathComponent.lowercased() == "plugin.json",
                          let siblingURL = findSiblingCodexMCP(for: url) {
                    let sibData = try LocalConnector.read(siblingURL, max: maxJSONBytes)
                    guard let sibText = String(data: sibData, encoding: .utf8), !sibText.contains("\0") else {
                        throw Problem.invalid
                    }
                    if containsSensitiveSecret(sibText) { throw Problem.sensitive }
                    guard var sibObj = try? JSONSerialization.jsonObject(with: sibData) as? [String: Any] else {
                        throw Problem.invalid
                    }
                    if let pName = obj["name"] as? String, !pName.isEmpty { sibObj["name"] = pName }
                    if let pDesc = obj["description"] as? String, !pDesc.isEmpty { sibObj["description"] = pDesc }
                    if let pVer = obj["version"] as? String, !pVer.isEmpty { sibObj["version"] = pVer }
                    manifest = try convertCodexMCP(sibObj, filename: url.deletingLastPathComponent().lastPathComponent)
                    convertedFrom = "Codex plugin.json"
                } else if obj["name"] is String && (obj["remotes"] is [Any] || obj["packages"] is [Any]) {
                    manifest = try convertMCPRegistryServer(obj)
                    convertedFrom = "MCP Registry server.json"
                } else {
                    throw Problem.invalid
                }
                let outBytes = keepVerbatim ? data : try encodeCanonicalManifest(manifest)
                try outBytes.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
                try validateManifest(manifest, packageDir: staging)
                return buildDraft(
                    manifest: manifest,
                    staging: staging,
                    trust: trust,
                    verifiedSignature: verifiedSignature,
                    filename: url.lastPathComponent,
                    convertedFrom: convertedFrom
                )

            default:
                throw Problem.invalid
            }
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func buildDraft(
        manifest: OpenConnectorManifest,
        staging: URL,
        trust: OpenConnectorTrustLevel,
        verifiedSignature: Bool = false,
        filename: String,
        convertedFrom: String?
    ) -> ImportDraft {
        let zh = readGuideFromPackage(staging, manifest: manifest, agent: false, english: false)
        let en = readGuideFromPackage(staging, manifest: manifest, agent: false, english: true)
        return ImportDraft(
            manifest: manifest,
            stagingDir: staging,
            trust: trust,
            verifiedSignature: verifiedSignature,
            sourceFilename: filename,
            convertedFrom: convertedFrom,
            guidePreviewZh: zh.isEmpty ? manifest.scopeZh : zh,
            guidePreviewEn: en.isEmpty ? manifest.scopeEn : en
        )
    }

    private static func inferStdioRuntimeHint(command: String) -> String {
        let base = URL(fileURLWithPath: command).lastPathComponent.lowercased()
        if base.hasPrefix("python") { return "python" }
        if base == "node" { return "node" }
        if base == "npx" { return "npx" }
        if base == "uvx" { return "uvx" }
        return "binary"
    }

    private static let mcpbUserConfigPlaceholderRegex = try! NSRegularExpression(
        pattern: #"\$\{user_config\.([A-Za-z][A-Za-z0-9_-]*)\}"#
    )

    private static func rewriteMCPBPlaceholders(_ raw: String, secretKeys: Set<String>) -> String {
        var out = raw
            .replacingOccurrences(of: "${__dirname}/", with: "")
            .replacingOccurrences(of: "${__dirname}", with: ".")
        let matches = mcpbUserConfigPlaceholderRegex.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed()
        for m in matches {
            guard let fullRange = Range(m.range, in: out),
                  let keyRange = Range(m.range(at: 1), in: out)
            else { continue }
            let key = String(out[keyRange])
            let replacement = secretKeys.contains(key) ? "${secret.\(key)}" : "${config.\(key)}"
            out.replaceSubrange(fullRange, with: replacement)
        }
        return out
    }

    private static func convertMCPBManifest(_ data: Data, staging: URL) throws -> OpenConnectorManifest {
        guard let rawText = String(data: data, encoding: .utf8), !rawText.contains("\0") else {
            throw Problem.invalid
        }
        if containsSensitiveSecret(rawText) { throw Problem.sensitive }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem.invalid
        }
        guard obj["manifest_version"] != nil || obj["mcpb_version"] != nil || obj["dxt_version"] != nil else {
            throw Problem.invalid
        }
        guard let rawName = obj["name"] as? String, !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.invalid
        }
        let slug = normalizeSlug(rawName)
        let displayName = (obj["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? rawName
        let version = (obj["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.0.0"
        let desc = (obj["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? displayName

        guard let server = obj["server"] as? [String: Any] else { throw Problem.invalid }

        var fields = [OpenConnectorUserField]()
        var fsPerms = [String]()
        var secretKeys = [String]()
        if let rawConfig = obj["user_config"] as? [String: Any] {
            for key in rawConfig.keys.sorted() {
                guard let spec = rawConfig[key] as? [String: Any] else { continue }
                let typeStr = (spec["type"] as? String) ?? "string"
                let isSensitive = (spec["sensitive"] as? Bool) ?? false
                let fieldType = OpenConnectorUserField.FieldType(flexibleRaw: typeStr, sensitive: isSensitive)
                let title = (spec["title"] as? String) ?? key
                let detail = spec["description"] as? String
                let required = (spec["required"] as? Bool) ?? false
                let defVal: String?
                if fieldType == .file || fieldType == .directory {
                    defVal = nil
                    fsPerms.append("user_selected")
                } else if let s = spec["default"] as? String {
                    defVal = s
                } else if let b = spec["default"] as? Bool {
                    defVal = b ? "true" : "false"
                } else if let n = spec["default"] as? NSNumber {
                    defVal = n.stringValue
                } else {
                    defVal = nil
                }
                if fieldType == .secret {
                    secretKeys.append(key)
                }
                fields.append(OpenConnectorUserField(
                    id: key,
                    type: fieldType,
                    titleZh: title,
                    titleEn: title,
                    descriptionZh: detail,
                    descriptionEn: detail,
                    required: required,
                    sensitive: fieldType == .secret,
                    defaultValue: defVal
                ))
            }
        }
        let secretKeySet = Set(secretKeys)

        let entryPoint = (server["entry_point"] as? String)
            .map { $0.replacingOccurrences(of: "${__dirname}/", with: "") }
        let mcpConfig = server["mcp_config"] as? [String: Any] ?? [:]
        let rawCommand = (mcpConfig["command"] as? String) ?? (server["type"] as? String == "python" ? "python3" : "node")
        let command = rewriteMCPBPlaceholders(rawCommand, secretKeys: secretKeySet)
        let rawArgs = (mcpConfig["args"] as? [String]) ?? (entryPoint.map { [$0] } ?? [])
        let args = rawArgs.map { rewriteMCPBPlaceholders($0, secretKeys: secretKeySet) }
        var env = [String: String]()
        if let rawEnv = mcpConfig["env"] as? [String: Any] {
            for (k, v) in rawEnv {
                if let str = v as? String {
                    env[k] = rewriteMCPBPlaceholders(str, secretKeys: secretKeySet)
                }
            }
        }

        var declaredTools = [OpenConnectorManifest.DeclaredTool]()
        var hasWriteTools = false
        if let rawTools = obj["tools"] as? [[String: Any]] {
            for t in rawTools {
                guard let tName = t["name"] as? String, !tName.isEmpty else { continue }
                let tDesc = (t["description"] as? String) ?? ""
                let risk = LiveMCP.classifyRisk(connector: runtimeID(slug), tool: tName, description: tDesc, annotations: nil)
                if risk != .read { hasWriteTools = true }
                declaredTools.append(.init(
                    name: tName,
                    description: tDesc,
                    access: risk == .read ? "read" : "write",
                    requiresConfirmation: risk != .read
                ))
            }
        }

        var author: OpenConnectorManifest.Author?
        if let authorDict = obj["author"] as? [String: Any], let aName = authorDict["name"] as? String, !aName.isEmpty {
            let aUrl = (authorDict["url"] as? String).flatMap { $0.hasPrefix("https://") ? $0 : nil }
            author = .init(name: aName, url: aUrl)
        } else if let aStr = obj["author"] as? String, !aStr.isEmpty {
            author = .init(name: aStr)
        }

        var icons: OpenConnectorManifest.Icons?
        if let iconRel = obj["icon"] as? String, !iconRel.isEmpty {
            icons = .init(light: iconRel, dark: iconRel, symbol: "shippingbox.fill")
        }

        let runtime = OpenConnectorRuntime(
            type: .stdioMCP,
            secretKey: secretKeys.first,
            runtimeHint: inferStdioRuntimeHint(command: command),
            command: command,
            args: args,
            env: env.isEmpty ? nil : env,
            script: entryPoint
        )
        let permissions = OpenConnectorPermissions(
            networkDomains: [],
            localNetwork: false,
            filesystem: Array(Set(fsPerms)).sorted(),
            clipboard: false,
            macosTCC: [],
            processExec: true,
            writeTools: hasWriteTools,
            redaction: ["secrets"],
            secrets: secretKeys
        )
        let safeHomepage = (obj["homepage"] as? String).flatMap { $0.hasPrefix("https://") ? $0 : nil }
        return OpenConnectorManifest(
            format: Self.format,
            schemaVersion: 2,
            id: slug,
            version: version,
            nameZh: String(displayName.prefix(60)),
            nameEn: String(displayName.prefix(60)),
            scopeZh: String(desc.prefix(90)),
            scopeEn: String(desc.prefix(90)),
            declaredTier: "localOffline",
            category: "office",
            author: author ?? .init(name: "MCPB Developer"),
            license: obj["license"] as? String,
            homepage: safeHomepage,
            icons: icons,
            runtime: runtime,
            userConfig: fields,
            permissions: permissions,
            tools: declaredTools.isEmpty ? nil : declaredTools,
            estimatedClicks: min(10, max(1, fields.count + 1)),
            quickSteps: [
                .init(
                    titleZh: "核对本机进程执行权限并安装",
                    titleEn: "Review local process execution permission and install",
                    detailZh: "此连接器通过本机 Stdio MCP 运行，请确认信任包来源后安装。",
                    detailEn: "Runs locally via Stdio MCP. Confirm you trust the package before installing."
                ),
                .init(
                    titleZh: "填写配置并点击「连接并同步」",
                    titleEn: "Complete setup and click Connect and sync",
                    detailZh: "完成参数填写后同步工具列表，写操作每次执行前均会弹窗确认。",
                    detailEn: "Fill required fields and sync tools. Write tools always require confirmation."
                ),
            ],
            sourceFormat: "mcpb"
        )
    }

    private static func convertCodexMCP(_ obj: [String: Any], filename: String) throws -> OpenConnectorManifest {
        let servers = (obj["mcpServers"] as? [String: Any]) ?? (obj["mcp_servers"] as? [String: Any]) ?? [:]
        guard let serverKey = servers.keys.sorted().first,
              let spec = servers[serverKey] as? [String: Any]
        else { throw Problem.invalid }

        let rawTitle = String(((obj["name"] as? String) ?? serverKey).prefix(60))
        let slug = normalizeSlug(serverKey.isEmpty ? filename : serverKey)
        let desc = String(((obj["description"] as? String) ?? "Imported MCP server (\(serverKey))").prefix(90))
        let version = (obj["version"] as? String) ?? "1.0.0"

        if let rawURL = (spec["url"] as? String) ?? (spec["serverUrl"] as? String),
           !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmedURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedURL = URL(string: trimmedURL), let host = parsedURL.host?.lowercased(), !host.isEmpty else {
                throw Problem.unsafeEndpoint
            }
            let isLocal = (try? LiveMCP.validateDynamicLocalEndpoint(parsedURL)) != nil
            if !isLocal {
                guard parsedURL.scheme?.lowercased() == "https",
                      !isBlockedOrNonPublicHost(host)
                else { throw Problem.unsafeEndpoint }
            }

            var auth = OpenConnectorRuntime.MCPAuth(type: "none")
            var fields = [OpenConnectorUserField]()
            var secretKeys = [String]()
            if let headers = spec["headers"] as? [String: Any] {
                for (hk, hv) in headers.sorted(by: { $0.key < $1.key }) {
                    let low = hk.lowercased()
                    let valStr = (hv as? String) ?? ""
                    if low == "authorization" || low.contains("key") || low.contains("token") {
                        let keyName = normalizeSlug(hk).replacingOccurrences(of: "-", with: "_")
                        secretKeys.append(keyName)
                        if low == "authorization" && valStr.lowercased().contains("bearer") {
                            auth = OpenConnectorRuntime.MCPAuth(type: "bearer", secretField: keyName)
                        } else if low == "authorization" {
                            auth = OpenConnectorRuntime.MCPAuth(type: "bearer", secretField: keyName)
                        } else {
                            auth = OpenConnectorRuntime.MCPAuth(type: "header", secretField: keyName, headerName: hk)
                        }
                        fields.append(OpenConnectorUserField(
                            id: keyName,
                            type: .secret,
                            titleZh: "\(hk) 凭据",
                            titleEn: "\(hk) credential",
                            required: true,
                            sensitive: true,
                            smartPaste: true
                        ))
                    }
                }
            }
            let runtime = OpenConnectorRuntime(
                type: .remoteMCP,
                url: trimmedURL,
                transport: trimmedURL.lowercased().hasSuffix("/sse") ? "sse" : "streamable-http",
                auth: auth,
                secretKey: secretKeys.first
            )
            let permissions = OpenConnectorPermissions(
                networkDomains: isLocal ? [] : [host],
                localNetwork: isLocal,
                filesystem: [],
                clipboard: false,
                macosTCC: [],
                processExec: false,
                writeTools: false,
                redaction: ["secrets"],
                secrets: secretKeys
            )
            return OpenConnectorManifest(
                format: Self.format,
                schemaVersion: 2,
                id: slug,
                version: version,
                nameZh: rawTitle,
                nameEn: rawTitle,
                scopeZh: desc,
                scopeEn: desc,
                declaredTier: isLocal ? "localOffline" : "community",
                category: "office",
                author: .init(name: "Codex MCP"),
                icons: .init(symbol: "network"),
                runtime: runtime,
                userConfig: fields,
                permissions: permissions,
                estimatedClicks: fields.isEmpty ? 1 : 2,
                quickSteps: [
                    .init(
                        titleZh: "核对远程 MCP 域名权限",
                        titleEn: "Verify remote MCP domain permissions",
                        detailZh: "确认远程服务域名符合预期，仅会访问声明的域名白名单。",
                        detailEn: "Confirm the remote host matches your expectations before connecting."
                    ),
                    .init(
                        titleZh: fields.isEmpty ? "点击「连接并同步」拉取工具目录" : "粘贴认证密钥并点击「连接并同步」",
                        titleEn: fields.isEmpty ? "Click Connect and sync to fetch tools" : "Paste your credential and click Connect and sync",
                        detailZh: "凭据仅加密保存在 macOS 钥匙串中，不写入明文配置文件。",
                        detailEn: "Credentials are stored exclusively in macOS Keychain."
                    ),
                ],
                sourceFormat: "codex.mcp"
            )
        }

        guard let command = spec["command"] as? String, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.invalid
        }
        let args = (spec["args"] as? [String]) ?? []
        var env = [String: String]()
        var fields = [OpenConnectorUserField]()
        var secretKeys = [String]()
        if let rawEnv = spec["env"] as? [String: Any] {
            for k in rawEnv.keys.sorted() {
                guard let v = rawEnv[k] as? String else { continue }
                let low = k.lowercased()
                let looksSecret = low.contains("key") || low.contains("token") || low.contains("secret") || low.contains("pass")
                if v.isEmpty || v.contains("${") || looksSecret {
                    let fieldKey = normalizeSlug(k).replacingOccurrences(of: "-", with: "_")
                    env[k] = looksSecret ? "${secret.\(fieldKey)}" : "${config.\(fieldKey)}"
                    if looksSecret {
                        secretKeys.append(fieldKey)
                    }
                    fields.append(OpenConnectorUserField(
                        id: fieldKey,
                        type: looksSecret ? .secret : .text,
                        titleZh: k,
                        titleEn: k,
                        required: true,
                        sensitive: looksSecret
                    ))
                } else {
                    env[k] = v
                }
            }
        }
        let runtime = OpenConnectorRuntime(
            type: .stdioMCP,
            secretKey: secretKeys.first,
            runtimeHint: inferStdioRuntimeHint(command: command),
            command: command,
            args: args,
            env: env.isEmpty ? nil : env
        )
        let permissions = OpenConnectorPermissions(
            networkDomains: [],
            localNetwork: false,
            filesystem: [],
            clipboard: false,
            macosTCC: [],
            processExec: true,
            writeTools: false,
            redaction: ["secrets"],
            secrets: secretKeys
        )
        return OpenConnectorManifest(
            format: Self.format,
            schemaVersion: 2,
            id: slug,
            version: version,
            nameZh: rawTitle,
            nameEn: rawTitle,
            scopeZh: desc,
            scopeEn: desc,
            declaredTier: "localOffline",
            category: "office",
            author: .init(name: "Codex MCP"),
            icons: .init(symbol: "terminal.fill"),
            runtime: runtime,
            userConfig: fields,
            permissions: permissions,
            estimatedClicks: min(10, max(1, fields.count + 1)),
            quickSteps: [
                .init(
                    titleZh: "核对本机 Stdio 进程执行权限",
                    titleEn: "Verify local stdio process execution permission",
                    detailZh: "此连接器将在本机启动 Stdio MCP 子进程，请确认来源可信。",
                    detailEn: "Spawns a local stdio MCP process. Verify the command before installing."
                ),
                .init(
                    titleZh: "填写环境变量并点击「连接并同步」",
                    titleEn: "Fill required environment variables and click Connect and sync",
                    detailZh: "同步后即可在奇异点中使用只读工具，写操作强制弹窗确认。",
                    detailEn: "Sync to discover tools. Write operations require explicit confirmation."
                ),
            ],
            sourceFormat: "codex.mcp"
        )
    }

    private static func convertMCPRegistryServer(_ obj: [String: Any]) throws -> OpenConnectorManifest {
        guard let rawName = obj["name"] as? String, !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem.invalid
        }
        let slug = normalizeSlug(rawName)
        let shortTitle = String((rawName.split(separator: "/").last.map(String.init) ?? rawName).prefix(60))
        let version = (obj["version"] as? String) ?? "1.0.0"
        let desc = String(((obj["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? shortTitle).prefix(90))
        let repoURL = ((obj["repository"] as? [String: Any])?["url"] as? String).flatMap { $0.hasPrefix("https://") ? $0 : nil }

        if let remotes = obj["remotes"] as? [[String: Any]], let remote = remotes.first,
           let rawURL = remote["url"] as? String,
           let parsedURL = URL(string: rawURL), let host = parsedURL.host?.lowercased(), !host.isEmpty {
            guard parsedURL.scheme?.lowercased() == "https", !isBlockedOrNonPublicHost(host) else {
                throw Problem.unsafeEndpoint
            }
            var auth = OpenConnectorRuntime.MCPAuth(type: "none")
            var fields = [OpenConnectorUserField]()
            var secretKeys = [String]()
            if let headers = remote["headers"] as? [[String: Any]] {
                for h in headers {
                    guard let hName = h["name"] as? String, !hName.isEmpty else { continue }
                    let isSecret = (h["isSecret"] as? Bool) ?? (h["is_secret"] as? Bool) ?? hName.lowercased().contains("auth")
                    let isRequired = (h["isRequired"] as? Bool) ?? (h["is_required"] as? Bool) ?? false
                    let fieldKey = normalizeSlug(hName).replacingOccurrences(of: "-", with: "_")
                    if isSecret {
                        secretKeys.append(fieldKey)
                        if hName.lowercased() == "authorization" {
                            auth = OpenConnectorRuntime.MCPAuth(type: "bearer", secretField: fieldKey)
                        } else {
                            auth = OpenConnectorRuntime.MCPAuth(type: "header", secretField: fieldKey, headerName: hName)
                        }
                    }
                    fields.append(OpenConnectorUserField(
                        id: fieldKey,
                        type: isSecret ? .secret : .text,
                        titleZh: hName,
                        titleEn: hName,
                        descriptionZh: h["description"] as? String,
                        descriptionEn: h["description"] as? String,
                        required: isRequired,
                        sensitive: isSecret,
                        smartPaste: isSecret ? true : nil
                    ))
                }
            }
            let rawTransport = (remote["type"] as? String ?? "streamable-http").lowercased()
            let runtime = OpenConnectorRuntime(
                type: .remoteMCP,
                url: rawURL,
                transport: rawTransport.contains("sse") ? "sse" : "streamable-http",
                auth: auth,
                secretKey: secretKeys.first
            )
            let permissions = OpenConnectorPermissions(
                networkDomains: [host],
                localNetwork: false,
                filesystem: [],
                clipboard: false,
                macosTCC: [],
                processExec: false,
                writeTools: false,
                redaction: ["secrets"],
                secrets: secretKeys
            )
            return OpenConnectorManifest(
                format: Self.format,
                schemaVersion: 2,
                id: slug,
                version: version,
                nameZh: shortTitle,
                nameEn: shortTitle,
                scopeZh: desc,
                scopeEn: desc,
                declaredTier: "community",
                category: "office",
                author: .init(name: "MCP Registry"),
                homepage: repoURL,
                repository: repoURL,
                icons: .init(symbol: "globe"),
                runtime: runtime,
                userConfig: fields,
                permissions: permissions,
                estimatedClicks: fields.isEmpty ? 1 : 2,
                quickSteps: [
                    .init(
                        titleZh: "核对官方 MCP Registry 远程域名",
                        titleEn: "Review MCP Registry remote host",
                        detailZh: "仅向清单中声明的 HTTPS 域名发起请求。",
                        detailEn: "Only connects to the HTTPS domain declared in this manifest."
                    ),
                    .init(
                        titleZh: "配置鉴权后点击「连接并同步」",
                        titleEn: "Configure auth and click Connect and sync",
                        detailZh: "填写凭据后同步工具列表，密钥仅保存在本机钥匙串。",
                        detailEn: "Enter credentials and sync tools. Secrets remain in macOS Keychain."
                    ),
                ],
                sourceFormat: "mcp.registry"
            )
        }

        if let packages = obj["packages"] as? [[String: Any]], let pkg = packages.first,
           let identifier = pkg["identifier"] as? String, !identifier.isEmpty {
            let registryType = ((pkg["registryType"] as? String) ?? (pkg["registry_type"] as? String) ?? "npm").lowercased()
            let command: String
            let args: [String]
            let runtimeHint: String
            switch registryType {
            case "pypi", "python":
                command = "uvx"
                args = [identifier]
                runtimeHint = "uvx"
            default:
                command = "npx"
                args = ["-y", identifier]
                runtimeHint = "npx"
            }
            var env = [String: String]()
            var fields = [OpenConnectorUserField]()
            var secretKeys = [String]()
            let envVars = (pkg["environmentVariables"] as? [[String: Any]]) ?? (pkg["environment_variables"] as? [[String: Any]]) ?? []
            for ev in envVars {
                guard let eName = ev["name"] as? String, !eName.isEmpty else { continue }
                let isSecret = (ev["isSecret"] as? Bool) ?? (ev["is_secret"] as? Bool) ?? false
                let isRequired = (ev["isRequired"] as? Bool) ?? (ev["is_required"] as? Bool) ?? false
                let fieldKey = normalizeSlug(eName).replacingOccurrences(of: "-", with: "_")
                env[eName] = isSecret ? "${secret.\(fieldKey)}" : "${config.\(fieldKey)}"
                if isSecret { secretKeys.append(fieldKey) }
                fields.append(OpenConnectorUserField(
                    id: fieldKey,
                    type: isSecret ? .secret : .text,
                    titleZh: eName,
                    titleEn: eName,
                    descriptionZh: ev["description"] as? String,
                    descriptionEn: ev["description"] as? String,
                    required: isRequired,
                    sensitive: isSecret
                ))
            }
            let runtime = OpenConnectorRuntime(
                type: .stdioMCP,
                secretKey: secretKeys.first,
                runtimeHint: runtimeHint,
                command: command,
                args: args,
                env: env.isEmpty ? nil : env
            )
            let permissions = OpenConnectorPermissions(
                networkDomains: [],
                localNetwork: false,
                filesystem: [],
                clipboard: false,
                macosTCC: [],
                processExec: true,
                writeTools: false,
                redaction: ["secrets"],
                secrets: secretKeys
            )
            return OpenConnectorManifest(
                format: Self.format,
                schemaVersion: 2,
                id: slug,
                version: version,
                nameZh: shortTitle,
                nameEn: shortTitle,
                scopeZh: desc,
                scopeEn: desc,
                declaredTier: "community",
                category: "office",
                author: .init(name: "MCP Registry"),
                homepage: repoURL,
                repository: repoURL,
                icons: .init(symbol: "terminal.fill"),
                runtime: runtime,
                userConfig: fields,
                permissions: permissions,
                estimatedClicks: min(10, max(1, fields.count + 1)),
                quickSteps: [
                    .init(
                        titleZh: "核对本机包运行权限 (\(command))",
                        titleEn: "Review local runtime permission (\(command))",
                        detailZh: "将在本机通过 \(command) 启动 MCP 工具服务，请确认包名可信。",
                        detailEn: "Launches the MCP server locally via \(command). Verify the package identifier."
                    ),
                    .init(
                        titleZh: "配置参数并点击「连接并同步」",
                        titleEn: "Complete parameters and click Connect and sync",
                        detailZh: "填写必要环境变量后同步工具目录。",
                        detailEn: "Provide required environment variables and sync the tool catalog."
                    ),
                ],
                sourceFormat: "mcp.registry"
            )
        }

        throw Problem.invalid
    }

    private static func encodeCanonicalManifest(_ manifest: OpenConnectorManifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(manifest)
    }

    // MARK: - Isolated Per-Connector Keychain

    static func keychainAccount(root: URL, slug: String, key: String) -> String {
        WorkLaunch.digest([root.standardizedFileURL.path, slug, key])
    }

    #if ODDOT_MEMORY_TEST
    // A temporary HOME does not isolate the login Keychain. Exercise the same
    // account derivation and credential lifecycle without opening system UI.
    private static var testCredentials = [String: String]()
    #endif

    @discardableResult
    static func secret(
        root: URL,
        slug: String,
        key: String,
        value: String? = nil,
        remove: Bool = false,
        allowMissing: Bool = false
    ) throws -> String {
        guard isValidSlug(slug), !key.isEmpty else { throw Problem.invalid }
        #if ODDOT_SANDBOX
        throw Problem.keychain
        #elseif ODDOT_MEMORY_TEST
        let account = keychainAccount(root: root, slug: slug, key: key)
        return try overrideLock.withLock {
            if remove { testCredentials[account] = nil; return "" }
            if let value { testCredentials[account] = value; return value }
            if let existing = testCredentials[account] { return existing }
            if allowMissing { return "" }
            throw Problem.keychain
        }
        #else
        let account = keychainAccount(root: root, slug: slug, key: key)
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService,
            kSecAttrAccount as String: account,
        ]
        if remove {
            let rc = SecItemDelete(query as CFDictionary)
            guard rc == errSecSuccess || rc == errSecItemNotFound else { throw Problem.keychain }
            return ""
        }
        if let value {
            let changes = [kSecValueData as String: Data(value.utf8)]
            var rc = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
            if rc == errSecItemNotFound {
                rc = SecItemAdd(query.merging(changes) { _, v in v } as CFDictionary, nil)
            }
            guard rc == errSecSuccess else { throw Problem.keychain }
            return value
        }
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if allowMissing && status == errSecItemNotFound { return "" }
        guard status == errSecSuccess,
              let data = result as? Data
        else { throw Problem.keychain }
        return String(decoding: data, as: UTF8.self)
        #endif
    }

    private static func secretKeys(_ manifest: OpenConnectorManifest) -> Set<String> {
        var keys = Set(manifest.userConfig.filter { $0.sensitive || $0.type == .secret }.map(\.id))
        keys.formUnion(manifest.permissions.secrets)
        if let authField = manifest.runtime.auth?.secretField, !authField.isEmpty { keys.insert(authField) }
        if let explicit = manifest.runtime.secretKey, !explicit.isEmpty { keys.insert(explicit) }
        return keys
    }

    static func allSecrets(root: URL, manifest: OpenConnectorManifest) -> [String: String] {
        var result = [String: String]()
        for k in secretKeys(manifest).union(["primary"]) {
            if let value = try? secret(root: root, slug: manifest.id, key: k), !value.isEmpty {
                result[k] = value
            }
        }
        return result
    }

    private static func deleteAllSecrets(root: URL, manifest: OpenConnectorManifest) throws {
        #if !ODDOT_SANDBOX
        for k in secretKeys(manifest).union(["primary"]) {
            try secret(root: root, slug: manifest.id, key: k, remove: true)
        }
        #endif
    }

    // A failed write must not silently pair new credentials with the old snapshot.
    private static func withCredentialChanges(
        root: URL, slug: String, changes: [String: String], publish: () throws -> Void
    ) throws {
        var previous = [String: String]()
        do {
            for (key, value) in changes {
                let old = try secret(root: root, slug: slug, key: key, allowMissing: true)
                guard old != value else { continue }
                try secret(root: root, slug: slug, key: key, value: value, remove: value.isEmpty)
                previous[key] = old
            }
            try publish()
        } catch {
            for (key, old) in previous {
                _ = try? secret(root: root, slug: slug, key: key, value: old, remove: old.isEmpty)
            }
            throw error
        }
    }

    // MARK: - Persistence: List, Load, Install, Hot-Update, Upgrade v1->v2, Disconnect, Remove

    private static func assertNotSymlink(_ url: URL) throws {
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw Problem.symlinkRejected
        }
    }

    private static func safeCopyDirectory(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        try assertNotSymlink(source)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try assertNotSymlink(destination)
        let resolvedSource = source.resolvingSymlinksInPath().path
        guard let enumerator = fm.enumerator(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        ) else { return }
        for case let item as URL in enumerator {
            let vals = try item.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if vals.isSymbolicLink == true { throw Problem.symlinkRejected }
            let resolvedItem = item.resolvingSymlinksInPath().path
            guard resolvedItem.hasPrefix(resolvedSource + "/") else { throw Problem.unsafeArchive }
            let rel = String(resolvedItem.dropFirst(resolvedSource.count + 1))
            let target = destination.appendingPathComponent(rel)
            if vals.isDirectory == true {
                try fm.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } else if vals.isRegularFile == true {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let srcPerms = (try? fm.attributesOfItem(atPath: item.path)[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o600
                let dstPerms: Int = (srcPerms & 0o111) != 0 ? 0o700 : 0o600
                let bytes = try Data(contentsOf: item)
                try bytes.write(to: target, options: .atomic)
                try fm.setAttributes([.posixPermissions: dstPerms], ofItemAtPath: target.path)
            }
        }
    }

    static func list(root: URL) -> [OpenConnector] {
        let base = baseFolder(root: root)
        guard (try? base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: base,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              )
        else { return [] }
        return entries.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  vals.isDirectory == true, vals.isSymbolicLink != true,
                  isValidSlug(url.lastPathComponent)
            else { return nil }
            return load(slug: url.lastPathComponent, root: root)
        }
    }

    static func load(slug: String, root: URL) -> OpenConnector? {
        guard isValidSlug(slug) else { return nil }
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        guard (try? base.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let manifestBytes = try? LocalConnector.read(manifestURL(root: root, slug: slug), max: maxJSONBytes),
              let manifest = try? JSONDecoder().decode(OpenConnectorManifest.self, from: manifestBytes),
              manifest.format == Self.format, manifest.id == slug
        else { return nil }

        let config: Config
        if let cfgBytes = try? LocalConnector.read(configURL(root: root, slug: slug), max: 262_144),
           let decoded = try? JSONDecoder().decode(Config.self, from: cfgBytes) {
            config = decoded
        } else {
            config = Config()
        }

        let receipt: Receipt?
        if let recBytes = try? LocalConnector.read(receiptURL(root: root, slug: slug), max: 65_536),
           let decoded = try? JSONDecoder().decode(Receipt.self, from: recBytes) {
            receipt = decoded
        } else {
            receipt = nil
        }

        let trustRaw = config.trust ?? receipt?.trust ?? OpenConnectorTrustLevel.localDeveloper.rawValue
        // No v2 installation path grants official trust, including legacy editable receipts.
        let trust: OpenConnectorTrustLevel = OpenConnectorTrustLevel(flexibleRaw: trustRaw) == .communityReviewed
            ? .communityReviewed : .localDeveloper

        let fail: String?
        if let failBytes = try? LocalConnector.read(failureURL(root: root, slug: slug), max: 128),
           let code = String(data: failBytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !code.isEmpty,
           code.utf8.allSatisfy({ (97...122).contains($0) || $0 == 95 || (48...57).contains($0) }) {
            fail = code
        } else {
            fail = nil
        }

        return OpenConnector(
            slug: slug,
            manifest: manifest,
            trust: trust,
            config: config,
            receipt: receipt,
            failureCode: fail,
            root: root
        )
    }

    private static func sanitizedPersistedValues(_ values: [String: String], manifest: OpenConnectorManifest) -> [String: String] {
        let excludedKeys = secretKeys(manifest).union(manifest.userConfig.filter { $0.type == .clipboard }.map(\.id))
        return values.filter { !excludedKeys.contains($0.key) }
    }

    static func install(_ draft: ImportDraft, root: URL) throws -> OpenConnector {
        let slug = draft.manifest.id
        guard isValidSlug(slug) else { throw Problem.invalid }
        guard draft.manifest.isCompatibleWithCurrentApp() else { throw Problem.incompatibleAppVersion }
        guard !ConnectorInfo.managedSources.contains(slug), !ExtraSource.ids.contains(slug) else {
            throw Problem.duplicate
        }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        try fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try assertNotSymlink(base)

        let dir = folder(root: root, slug: slug)
        guard !fm.fileExists(atPath: dir.path) else { throw Problem.duplicate }
        try validateManifest(draft.manifest, packageDir: draft.stagingDir)

        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try safeCopyDirectory(from: draft.stagingDir, to: packageURL(root: root, slug: slug))
            let manifestBytes = try encodeCanonicalManifest(draft.manifest)
            let mPath = manifestURL(root: root, slug: slug)
            try manifestBytes.write(to: mPath, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mPath.path)

            // Never copy defaultValue into config.json for .file, .directory, .clipboard, or .secret fields!
            var defaultValues = [String: String]()
            for field in draft.manifest.userConfig {
                if !field.sensitive,
                   field.type != .secret,
                   field.type != .file,
                   field.type != .directory,
                   field.type != .clipboard,
                   let def = field.defaultValue {
                    defaultValues[field.id] = def
                }
            }

            // A package's upgrades_from is a hint, never a file grant. Only the
            // explicit upgradeFromLocal action may copy a v1 path and schedule.
            let effectiveTrust: OpenConnectorTrustLevel = draft.verifiedSignature
                ? (draft.trust == .officialVerified ? .communityReviewed : draft.trust)
                : .localDeveloper
            let initialConfig = Config(values: defaultValues, trust: effectiveTrust.rawValue)
            try saveConfig(initialConfig, slug: slug, root: root, manifest: draft.manifest)
            draft.cleanup()
            guard let installed = load(slug: slug, root: root) else { throw Problem.missing }
            return installed
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    /// Atomically swaps `package/` and `manifest.json` while preserving `config.json`,
    /// Keychain secrets, `receipt.json`, `snapshot.sqlite3`, and `ConnectorTiming`.
    static func hotUpdate(_ draft: ImportDraft, root: URL) throws -> OpenConnector {
        let slug = draft.manifest.id
        guard isValidSlug(slug) else { throw Problem.missing }
        guard draft.manifest.isCompatibleWithCurrentApp() else {
            throw Problem.incompatibleAppVersion
        }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        try assertNotSymlink(base)
        let lock = try lockWriter(dir)
        defer { close(lock) }
        guard let existing = load(slug: slug, root: root) else { throw Problem.missing }
        guard compareSemVer(existing.manifest.version, draft.manifest.version) < 0,
              existing.trust == .localDeveloper || draft.verifiedSignature else {
            throw Problem.permissionDenied
        }
        let currentPackage = packageURL(root: root, slug: slug)
        let currentManifest = manifestURL(root: root, slug: slug)
        try assertNotSymlink(dir)
        try assertNotSymlink(currentPackage)
        try assertNotSymlink(currentManifest)
        try assertNotSymlink(configURL(root: root, slug: slug))
        try assertNotSymlink(receiptURL(root: root, slug: slug))
        try assertNotSymlink(snapshotURL(root: root, slug: slug))
        try validateManifest(draft.manifest, packageDir: draft.stagingDir)

        let token = UUID().uuidString
        let nextPackage = dir.appendingPathComponent(".package-next-\(token)", isDirectory: true)
        let backupPackage = dir.appendingPathComponent(".package-prev-\(token)", isDirectory: true)
        let nextManifest = dir.appendingPathComponent(".manifest-next-\(token).json")
        let nextConfig = dir.appendingPathComponent(".config-next-\(token).json")
        let backupManifest = dir.appendingPathComponent(".manifest-prev-\(token).json")
        defer {
            try? fm.removeItem(at: nextPackage)
            try? fm.removeItem(at: nextManifest)
            try? fm.removeItem(at: nextConfig)
            try? fm.removeItem(at: backupManifest)
        }

        try safeCopyDirectory(from: draft.stagingDir, to: nextPackage)
        let manifestBytes = try encodeCanonicalManifest(draft.manifest)
        guard fm.createFile(atPath: nextManifest.path, contents: manifestBytes, attributes: [.posixPermissions: 0o600]) else {
            throw Problem.missing
        }
        // Even when trust is unchanged, a plain field may now be a credential
        // or clipboard input. Never carry its old value into the new config.
        var preserved = existing.config
        preserved.trust = (draft.verifiedSignature && draft.trust != .localDeveloper
            ? OpenConnectorTrustLevel.communityReviewed : .localDeveloper).rawValue
        let configBytes = try encodedConfig(preserved, manifest: draft.manifest)
        guard fm.createFile(atPath: nextConfig.path, contents: configBytes, attributes: [.posixPermissions: 0o600]) else {
            throw Problem.missing
        }
        try fm.linkItem(at: currentManifest, to: backupManifest)

        var movedOld = false
        var replacedManifest = false
        do {
            if fm.fileExists(atPath: currentPackage.path) {
                try fm.moveItem(at: currentPackage, to: backupPackage)
                movedOld = true
            }
            try fm.moveItem(at: nextPackage, to: currentPackage)
            guard rename(nextManifest.path, currentManifest.path) == 0 else {
                throw Problem.missing
            }
            replacedManifest = true
            let retired = secretKeys(existing.manifest).subtracting(secretKeys(draft.manifest))
            let removals = Dictionary(uniqueKeysWithValues: retired.map { ($0, "") })
            try withCredentialChanges(root: root, slug: slug, changes: removals) {
                guard rename(nextConfig.path, configURL(root: root, slug: slug).path) == 0 else {
                    throw Problem.missing
                }
            }
            if movedOld { try? fm.removeItem(at: backupPackage) }
        } catch {
            if replacedManifest { _ = rename(backupManifest.path, currentManifest.path) }
            if movedOld && fm.fileExists(atPath: backupPackage.path) {
                try? fm.removeItem(at: currentPackage)
                try? fm.moveItem(at: backupPackage, to: currentPackage)
            }
            throw error
        }

        try? fm.removeItem(at: failureURL(root: root, slug: slug))
        draft.cleanup()

        guard let updated = load(slug: slug, root: root) else { throw Problem.missing }
        return updated
    }

    /// Non-destructive 1-click upgrade from a v1 `LocalConnector` to a v2 `OpenConnector`.
    static func upgradeFromLocal(_ local: LocalConnector, root: URL) throws -> OpenConnector {
        let rawBase = local.id.hasPrefix("local-") ? String(local.id.dropFirst("local-".count)) : local.id
        var slug = normalizeSlug(rawBase)
        let fm = FileManager.default
        if ConnectorInfo.managedSources.contains(slug)
            || ExtraSource.ids.contains(slug)
            || fm.fileExists(atPath: folder(root: root, slug: slug).path) {
            let suffix = "-v2"
            slug = String(slug.prefix(48 - suffix.count)) + suffix
            if fm.fileExists(atPath: folder(root: root, slug: slug).path) {
                let hash = SHA256.hash(data: Data((local.id + UUID().uuidString).utf8))
                    .prefix(3).map { String(format: "%02x", $0) }.joined()
                slug = String(slug.prefix(41)) + "-" + hash
            }
        }
        guard isValidSlug(slug) else { throw Problem.invalid }

        let upgradeFromSlug = isValidSlug(rawBase) ? [rawBase] : nil
        let manifest = OpenConnectorManifest(
            format: Self.format,
            schemaVersion: 2,
            id: slug,
            version: "1.0.0",
            nameZh: String(local.name.prefix(60)),
            nameEn: String(local.name.prefix(60)),
            scopeZh: String(local.scope.prefix(90)),
            scopeEn: String(local.scope.prefix(90)),
            declaredTier: "localOffline",
            category: "office",
            author: .init(name: "Local User"),
            upgradesFrom: upgradeFromSlug,
            icons: .init(symbol: "doc.text.fill"),
            guides: .init(humanZh: "README.md", humanEn: "README.md", agentZh: "AGENT.md", agentEn: "AGENT.md"),
            runtime: OpenConnectorRuntime(
                type: .declarative,
                kind: "local_file",
                itemsPath: "records",
                fileExtensions: [".json"],
                redaction: ["secrets"],
                mapping: ["id": "title", "title": "title", "body": "summary"]
            ),
            userConfig: [
                OpenConnectorUserField(
                    id: "source_file",
                    type: .file,
                    titleZh: "JSON 快照文件",
                    titleEn: "JSON snapshot file",
                    descriptionZh: "保留自 v1 连接器的本地只读 JSON 记录文件。",
                    descriptionEn: "Local read-only JSON records file preserved from v1 connector.",
                    required: true,
                    sensitive: false,
                    defaultValue: nil,
                    allowedExtensions: [".json"]
                )
            ],
            permissions: OpenConnectorPermissions(
                networkDomains: [],
                localNetwork: false,
                filesystem: ["user_selected"],
                clipboard: false,
                macosTCC: [],
                processExec: false,
                writeTools: false,
                redaction: ["secrets"]
            ),
            estimatedClicks: 1,
            quickSteps: [
                .init(
                    titleZh: "已从 v1 连接器无损迁移配置与指南",
                    titleEn: "Migrated config and guides losslessly from v1 connector",
                    detailZh: "原 v1 连接器与源文件均保持不变，配置和计划已自动继承。",
                    detailEn: "Your v1 entry and source file remain intact; config and schedule are preserved."
                ),
                .init(
                    titleZh: "点击「立即同步」即可刷新本地快照供记忆检索",
                    titleEn: "Click Sync now to refresh the local snapshot for Memory search",
                    detailZh: "全程在本机读取 JSON 快照，零网络请求。",
                    detailEn: "Reads your local JSON snapshot offline with zero network calls."
                ),
            ],
            sourceFormat: "v1.upgraded"
        )

        let staging = fm.temporaryDirectory.appendingPathComponent("oddot-upgrade-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        try Data(local.guide.utf8).write(to: staging.appendingPathComponent("README.md"), options: .atomic)
        try Data(local.agent.utf8).write(to: staging.appendingPathComponent("AGENT.md"), options: .atomic)
        try encodeCanonicalManifest(manifest).write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)

        let draft = ImportDraft(
            manifest: manifest,
            stagingDir: staging,
            trust: .localDeveloper,
            verifiedSignature: false,
            sourceFilename: local.id + ".json",
            convertedFrom: "v1",
            guidePreviewZh: local.guide,
            guidePreviewEn: local.guide
        )
        let installed = try install(draft, root: root)

        let preservedScope = local.sourcePath ?? ""
        let preservedValues = local.sourcePath.map { ["source_file": $0] } ?? [:]
        try saveConfig(
            Config(scope: preservedScope, values: preservedValues, trust: OpenConnectorTrustLevel.localDeveloper.rawValue),
            slug: slug,
            root: root,
            manifest: manifest
        )

        // Preserve timing schedule if configured for the v1 connector
        if var rules = try? ConnectorTiming.load(root), let existingTiming = rules[local.id] {
            rules[installed.id] = existingTiming
            try? ConnectorTiming.save(rules, root: root)
        }

        // If v1 source file is readable right now, materialize snapshot.sqlite3 + receipt.json immediately
        if let path = local.sourcePath, !path.isEmpty {
            let fileURL = URL(fileURLWithPath: path)
            if let rows = try? local.records(at: fileURL) {
                let ts = Int64((local.synced ?? Date()).timeIntervalSince1970 * 1000)
                let events = rows.enumerated().map { idx, row in
                    SnapshotEvent(id: "v1-\(idx)", ts: ts, mine: nil, title: row.title, body: row.summary)
                }
                let snapPath = snapshotURL(root: root, slug: slug)
                try assertNotSymlink(baseFolder(root: root))
                try assertNotSymlink(folder(root: root, slug: slug))
                try writeSnapshotSQLite(to: snapPath, events: events, tools: [])
                let receipt = Receipt(
                    scope: path,
                    count: events.count,
                    date: local.synced ?? Date(),
                    trust: OpenConnectorTrustLevel.localDeveloper.rawValue
                )
                let recBytes = try JSONEncoder().encode(receipt)
                let recPath = receiptURL(root: root, slug: slug)
                try assertNotSymlink(recPath)
                try recBytes.write(to: recPath, options: .atomic)
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recPath.path)
            }
        }

        return load(slug: slug, root: root) ?? installed
    }

    static func saveConfig(_ config: Config, slug: String, root: URL, manifest: OpenConnectorManifest? = nil) throws {
        guard isValidSlug(slug) else { throw Problem.invalid }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        try assertNotSymlink(base)
        try assertNotSymlink(dir)
        let path = configURL(root: root, slug: slug)
        try assertNotSymlink(path)
        guard let effectiveManifest = manifest ?? load(slug: slug, root: root)?.manifest,
              effectiveManifest.id == slug else { throw Problem.missing }
        let bytes = try encodedConfig(config, manifest: effectiveManifest)
        try bytes.write(to: path, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }

    private static func encodedConfig(_ config: Config, manifest: OpenConnectorManifest) throws -> Data {
        var cleaned = config
        cleaned.values = sanitizedPersistedValues(config.values, manifest: manifest)
        if manifest.runtime.kind == "clipboard" { cleaned.scope = "" }
        for value in [cleaned.scope] + Array(cleaned.values.values) {
            guard !containsSensitiveSecret(value),
                  !OpenSmartPaste.hasCredentials(in: value, queryKey: manifest.runtime.auth?.queryParam)
            else { throw Problem.sensitive }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(cleaned)
        guard bytes.count <= 262_144 else { throw Problem.size }
        return bytes
    }

    // One writer per installed source, including cross-process updates. Readers never
    // wait for network I/O and always see a complete, atomically renamed database.
    private static func lockWriter(_ dir: URL) throws -> Int32 {
        try assertNotSymlink(dir)
        let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Problem.missing }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Problem.syncFailed("sync_busy")
        }
        return fd
    }

    /// Disconnected data is excluded from query paths. Remove erases it too.
    static func disconnect(slug: String, root: URL) throws {
        guard isValidSlug(slug) else { throw Problem.invalid }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        try assertNotSymlink(base)
        try assertNotSymlink(dir)
        let lock = try lockWriter(dir)
        defer { close(lock) }
        guard let existing = load(slug: slug, root: root) else { throw Problem.missing }
        try deleteAllSecrets(root: root, manifest: existing.manifest)
        let active = snapshotURL(root: root, slug: slug)
        let dormant = dir.appendingPathComponent("resume.sqlite3")
        if fm.fileExists(atPath: active.path) {
            try assertNotSymlink(active)
            try assertNotSymlink(dormant)
            guard rename(active.path, dormant.path) == 0 else { throw Problem.syncFailed("suspend") }
        }
        for file in [receiptURL(root: root, slug: slug), failureURL(root: root, slug: slug)] {
            if fm.fileExists(atPath: file.path) {
                try assertNotSymlink(file)
                try fm.removeItem(at: file)
            }
        }
    }

    static func remove(slug: String, root: URL) throws {
        guard isValidSlug(slug) else { throw Problem.invalid }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        try assertNotSymlink(base)
        let lock = try lockWriter(dir)
        defer { close(lock) }
        guard let existing = load(slug: slug, root: root) else { throw Problem.missing }
        try deleteAllSecrets(root: root, manifest: existing.manifest)
        var rules = try ConnectorTiming.load(root)
        if rules.removeValue(forKey: runtimeID(slug)) != nil {
            try ConnectorTiming.save(rules, root: root)
        }
        if fm.fileExists(atPath: dir.path) {
            try assertNotSymlink(dir)
            try fm.removeItem(at: dir)
        }
    }

    static func writeFailureCode(_ code: String, slug: String, root: URL) {
        guard isValidSlug(slug) else { return }
        let fm = FileManager.default
        let base = baseFolder(root: root)
        let dir = folder(root: root, slug: slug)
        let target = failureURL(root: root, slug: slug)
        guard (try? assertNotSymlink(base)) != nil,
              (try? assertNotSymlink(dir)) != nil,
              (try? assertNotSymlink(target)) != nil,
              fm.fileExists(atPath: dir.path)
        else { return }
        try? Data(code.utf8).write(to: target, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    // MARK: - Package Asset Helpers (Icons, Guides, Static HTML, Recent Records)

    func safePackageFile(relative: String?) -> URL? {
        Self.safePackageFile(in: Self.packageURL(root: root, slug: slug), relative: relative)
    }

    static func safePackageFile(in packageDir: URL, relative: String?) -> URL? {
        guard let rel = try? sanitizeRelativePath(relative), !rel.isEmpty else { return nil }
        let candidate = packageDir.appendingPathComponent(rel)
        let fm = FileManager.default
        guard fm.fileExists(atPath: candidate.path),
              (try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                  $0.isRegularFile == true && $0.isSymbolicLink != true
              }) == true
        else { return nil }
        let resolvedBase = packageDir.resolvingSymlinksInPath().path
        let resolvedFile = candidate.resolvingSymlinksInPath().path
        guard resolvedFile.hasPrefix(resolvedBase + "/") else { return nil }
        return candidate
    }

    static func safeQuickHTMLURL(in packageDir: URL, manifest: OpenConnectorManifest, english: Bool) -> URL? {
        let candidates = english
            ? [manifest.guides?.quickHtmlEn, manifest.guides?.quickHtmlZh, "guide-en.html", "guide.html"]
            : [manifest.guides?.quickHtmlZh, manifest.guides?.quickHtmlEn, "guide.html", "guide-en.html"]
        for rel in candidates {
            guard let url = safePackageFile(in: packageDir, relative: rel),
                  let data = try? LocalConnector.read(url, max: Self.maxJSONBytes),
                  let html = String(data: data, encoding: .utf8),
                  (try? Self.validateStaticHTML(html)) != nil
            else { continue }
            return url
        }
        return nil
    }

    func safeQuickHTMLURL(english: Bool) -> URL? {
        Self.safeQuickHTMLURL(in: Self.packageURL(root: root, slug: slug), manifest: manifest, english: english)
    }

    func readGuide(agent: Bool, english: Bool) -> String {
        Self.readGuideFromPackage(Self.packageURL(root: root, slug: slug), manifest: manifest, agent: agent, english: english)
    }

    static func readGuideFromPackage(
        _ packageDir: URL,
        manifest: OpenConnectorManifest,
        agent: Bool,
        english: Bool
    ) -> String {
        let candidates: [String?]
        if agent {
            candidates = english
                ? [manifest.guides?.agentEn, manifest.guides?.agentZh, manifest.guides?.skill, "AGENT-en.md", "AGENT.md", "SKILL.md"]
                : [manifest.guides?.agentZh, manifest.guides?.agentEn, manifest.guides?.skill, "AGENT.md", "SKILL.md", "AGENT-en.md"]
        } else {
            candidates = english
                ? [manifest.guides?.humanEn, manifest.guides?.humanZh, "README-en.md", "README.en.md", "README.md"]
                : [manifest.guides?.humanZh, manifest.guides?.humanEn, "README.md", "README-en.md", "README.en.md"]
        }
        for rel in candidates {
            guard let url = safePackageFile(in: packageDir, relative: rel),
                  let data = try? LocalConnector.read(url, max: 262_144),
                  let text = String(data: data, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            return text
        }
        return ""
    }

    struct SnapshotEvent: Sendable, Equatable {
        let id: String
        let ts: Int64?
        let mine: Int?
        let title: String
        let body: String
    }

    private static func resolvedSQLitePath(for url: URL) throws -> String {
        let parent = url.deletingLastPathComponent()
        let grandParent = parent.deletingLastPathComponent()
        try assertNotSymlink(grandParent)
        try assertNotSymlink(parent)
        try assertNotSymlink(url)
        guard let absParent = realpath(parent.path, nil) else {
            throw Problem.syncFailed("sqlite_open")
        }
        defer { free(absParent) }
        return String(cString: absParent) + "/" + url.lastPathComponent
    }

    func readRecentEvents(limit: Int = 20) -> [SnapshotEvent] {
        let dbPath = Self.snapshotURL(root: root, slug: slug)
        guard FileManager.default.isReadableFile(atPath: dbPath.path),
              let safePath = try? Self.resolvedSQLitePath(for: dbPath)
        else { return [] }
        var conn: OpaquePointer?
        defer { sqlite3_close(conn) }
        guard sqlite3_open_v2(safePath, &conn, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let db = conn
        else { return [] }
        sqlite3_busy_timeout(db, 300)
        _ = sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;", nil, nil, nil)
        let sql = "SELECT id, ts, mine, COALESCE(title,''), COALESCE(body,'') FROM events ORDER BY ts DESC, id ASC LIMIT ?1"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let query = stmt else { return [] }
        sqlite3_bind_int(query, 1, Int32(max(1, min(limit, 100))))
        var rows = [SnapshotEvent]()
        while sqlite3_step(query) == SQLITE_ROW {
            let id = sqlite3_column_text(query, 0).map { String(cString: $0) } ?? ""
            let ts: Int64? = sqlite3_column_type(query, 1) == SQLITE_INTEGER ? sqlite3_column_int64(query, 1) : nil
            let mine: Int? = sqlite3_column_type(query, 2) == SQLITE_INTEGER ? Int(sqlite3_column_int(query, 2)) : nil
            let title = sqlite3_column_text(query, 3).map { String(cString: $0) } ?? ""
            let body = sqlite3_column_text(query, 4).map { String(cString: $0) } ?? ""
            rows.append(SnapshotEvent(id: id, ts: ts, mine: mine, title: title, body: body))
        }
        return rows
    }

    static func writeSnapshotSQLite(to path: URL, events: [SnapshotEvent], tools: [LiveMCP.ToolRecord]) throws {
        let safePath = try resolvedSQLitePath(for: path)
        var conn: OpaquePointer?
        defer { sqlite3_close(conn) }
        guard sqlite3_open_v2(
            safePath,
            &conn,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW,
            nil
        ) == SQLITE_OK, let db = conn else {
            throw Problem.syncFailed("sqlite_open")
        }
        let schemaSQL = """
            CREATE TABLE IF NOT EXISTS events (
                id TEXT PRIMARY KEY,
                ts INTEGER,
                mine INTEGER,
                title TEXT,
                body TEXT
            );
            CREATE TABLE IF NOT EXISTS mcp_tools (
                name TEXT PRIMARY KEY,
                description TEXT NOT NULL DEFAULT '',
                input_schema TEXT NOT NULL DEFAULT '{}',
                annotations TEXT NOT NULL DEFAULT '{}',
                risk TEXT NOT NULL DEFAULT 'read',
                digest TEXT NOT NULL,
                updated_at INTEGER NOT NULL DEFAULT 0
            );
            DELETE FROM events;
            DELETE FROM mcp_tools;
            """
        guard sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK else {
            throw Problem.syncFailed("sqlite_schema")
        }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if !events.isEmpty {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO events(id, ts, mine, title, body) VALUES(?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK,
                  let insert = stmt
            else { throw Problem.syncFailed("sqlite_insert") }
            for ev in events {
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                sqlite3_bind_text(insert, 1, ev.id, -1, transient)
                if let ts = ev.ts { sqlite3_bind_int64(insert, 2, ts) } else { sqlite3_bind_null(insert, 2) }
                if let mine = ev.mine { sqlite3_bind_int(insert, 3, Int32(mine)) } else { sqlite3_bind_null(insert, 3) }
                sqlite3_bind_text(insert, 4, ev.title, -1, transient)
                sqlite3_bind_text(insert, 5, ev.body, -1, transient)
                guard sqlite3_step(insert) == SQLITE_DONE else { throw Problem.syncFailed("sqlite_step") }
            }
        }
        if !tools.isEmpty {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(
                db,
                "INSERT OR REPLACE INTO mcp_tools(name, description, input_schema, annotations, risk, digest, updated_at) VALUES(?,?,?,?,?,?,?)",
                -1, &stmt, nil
            ) == SQLITE_OK, let insert = stmt else { throw Problem.syncFailed("sqlite_tools") }
            let stamp = Int64(Date().timeIntervalSince1970 * 1000)
            for tool in tools {
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                let schemaJSON = LiveMCP.canonicalJSON(tool.inputSchema)
                let annJSON = (try? JSONEncoder().encode(tool.annotations)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                sqlite3_bind_text(insert, 1, tool.name, -1, transient)
                sqlite3_bind_text(insert, 2, tool.description, -1, transient)
                sqlite3_bind_text(insert, 3, schemaJSON, -1, transient)
                sqlite3_bind_text(insert, 4, annJSON, -1, transient)
                sqlite3_bind_text(insert, 5, tool.risk.rawValue, -1, transient)
                sqlite3_bind_text(insert, 6, tool.digest, -1, transient)
                sqlite3_bind_int64(insert, 7, stamp)
                guard sqlite3_step(insert) == SQLITE_DONE else { throw Problem.syncFailed("sqlite_tools_step") }
            }
        }
    }

    // MARK: - Runner Execution (open_connector_runner.py)

    private static let overrideLock = NSLock()
    private static var _runnerScriptOverride: URL?
    static var runnerScriptOverride: URL? {
        get { overrideLock.withLock { _runnerScriptOverride } }
        set { overrideLock.withLock { _runnerScriptOverride = newValue } }
    }

    static func resolveRunnerPython() -> String {
        let bundled = ConnectorRuntime.resources.appendingPathComponent("python/bin/python3.12").path
        if FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        return "/usr/bin/python3"
    }

    static func resolveRunnerScript() -> URL? {
        if let custom = runnerScriptOverride, FileManager.default.isReadableFile(atPath: custom.path) {
            return custom
        }
        if let res = Bundle.main.resourceURL?.appendingPathComponent("OddotID/open_connector_runner.py"),
           FileManager.default.isReadableFile(atPath: res.path) {
            return res
        }
        return nil
    }

    private static func executeRunnerProcess(_ path: String, _ args: [String], input: Data, seconds: Double) throws -> Data {
        let proc = Process()
        let out = Pipe()
        let stream = Pipe()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = stream.fileHandleForReading
        var env: [String: String] = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
            "HOME": NSHomeDirectory(),
            "LC_ALL": "en_US.UTF-8",
            "PYTHONDONTWRITEBYTECODE": "1",
        ]
        if let tmp = ProcessInfo.processInfo.environment["TMPDIR"], !tmp.isEmpty {
            env["TMPDIR"] = tmp
        }
        env.merge(OddotEdition.connectorEnvironment) { _, isolated in isolated }
        proc.environment = env
        try proc.run()
        let timeout = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timeout)
        defer { timeout.cancel() }
        DispatchQueue.global().async {
            try? stream.fileHandleForWriting.write(contentsOf: input)
            try? stream.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard data.count <= 64 * 1024 * 1024 else { throw Problem.size }
        guard proc.terminationStatus == 0 else { throw Problem.syncFailed("runner_exec") }
        return data
    }

    static func runRunner(payload: [String: Any], seconds: Double = 90) throws -> [String: Any] {
        guard let script = resolveRunnerScript() else { throw Problem.runnerUnavailable }
        let input = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        let python = resolveRunnerPython()
        let out: Data
        do {
            out = try executeRunnerProcess(python, ["-I", "-S", "-B", script.path], input: input, seconds: seconds)
        } catch let problem as Problem {
            throw problem
        } catch {
            throw Problem.syncFailed("runner_exec")
        }
        guard let json = try? JSONSerialization.jsonObject(with: out) as? [String: Any] else {
            throw Problem.syncFailed("runner_output")
        }
        if json["ok"] as? Bool != true {
            let errCode = (json["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "runner_failed"
            throw Problem.syncFailed(errCode)
        }
        return json
    }

    private static func manifestDict(_ manifest: OpenConnectorManifest) throws -> [String: Any] {
        let data = try encodeCanonicalManifest(manifest)
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem.invalid
        }
        return dict
    }

    private static func hasValidNativePackageManifest(slug: String, root: URL) -> Bool {
        let pkgDir = packageURL(root: root, slug: slug)
        guard let mURL = safePackageFile(in: pkgDir, relative: "manifest.json"),
              let bytes = try? LocalConnector.read(mURL, max: maxJSONBytes),
              let obj = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
        else { return false }
        return isValidNativeV2Dict(obj)
    }

    static func runStdioList(
        slug: String,
        root: URL,
        configOverride: [String: String]? = nil,
        secretsOverride: [String: String]? = nil
    ) throws -> [LiveMCP.ToolRecord] {
        guard let connector = load(slug: slug, root: root) else { throw Problem.missing }
        guard connector.manifest.runtime.type == .stdioMCP, connector.manifest.permissions.processExec else {
            throw Problem.permissionDenied
        }
        let secrets = secretsOverride ?? allSecrets(root: root, manifest: connector.manifest)
        var payload: [String: Any] = [
            "action": "stdio_list",
            "package_dir": packageURL(root: root, slug: slug).path,
            "config": configOverride ?? connector.config.values,
            "secrets": secrets,
        ]
        if !hasValidNativePackageManifest(slug: slug, root: root) {
            payload["manifest"] = try manifestDict(connector.manifest)
        }
        let response = try runRunner(payload: payload, seconds: 60)
        guard let rawTools = response["tools"] as? [[String: Any]] else {
            throw Problem.syncFailed("stdio_tools")
        }
        let runtimeID = connector.id
        return rawTools.compactMap { entry -> LiveMCP.ToolRecord? in
            guard let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty
            else { return nil }
            let desc = (entry["description"] as? String) ?? ""
            let schema = entry["inputSchema"].flatMap { LiveMCP.JSONValue.from($0) } ?? .object([:])
            let ann = LiveMCP.ToolAnnotations.from(entry["annotations"].flatMap { LiveMCP.JSONValue.from($0) })
            let riskStr = (entry["risk"] as? String)?.lowercased() ?? ""
            let declaredRisk: LiveMCP.RiskLevel?
            if riskStr == "financial" { declaredRisk = .financial }
            else if riskStr == "mutating" || riskStr == "write" { declaredRisk = .mutating }
            else if let declared = connector.manifest.tools?.first(where: { $0.name == name }),
                    declared.access == "write" || declared.requiresConfirmation == true {
                declaredRisk = .mutating
            } else {
                declaredRisk = nil
            }
            return LiveMCP.ToolRecord(
                connector: runtimeID,
                name: name,
                description: desc,
                inputSchema: schema,
                annotations: ann,
                risk: declaredRisk
            )
        }
    }

    static func runStdioCall(
        slug: String,
        root: URL,
        tool: String,
        arguments: [String: LiveMCP.JSONValue],
        secretsOverride: [String: String]? = nil
    ) throws -> (text: String, isError: Bool) {
        guard let connector = load(slug: slug, root: root) else { throw Problem.missing }
        guard connector.manifest.runtime.type == .stdioMCP, connector.manifest.permissions.processExec else {
            throw Problem.permissionDenied
        }
        let secrets = secretsOverride ?? allSecrets(root: root, manifest: connector.manifest)
        var payload: [String: Any] = [
            "action": "stdio_call",
            "package_dir": packageURL(root: root, slug: slug).path,
            "config": connector.config.values,
            "secrets": secrets,
            "tool": tool,
            "arguments": arguments.mapValues { $0.toAny() },
        ]
        if !hasValidNativePackageManifest(slug: slug, root: root) {
            payload["manifest"] = try manifestDict(connector.manifest)
        }
        let response = try runRunner(payload: payload, seconds: 90)
        guard let result = response["result"] else { return ("{}", false) }
        if let str = result as? String {
            return (LiveMCP.redact(str, secrets: Array(secrets.values)), false)
        }
        if let value = LiveMCP.JSONValue.from(result) {
            if let obj = value.objectValue {
                let isError = obj["isError"]?.boolValue ?? false
                let text = LiveMCP.Client.extractToolText(from: obj)
                return (LiveMCP.redact(text, secrets: Array(secrets.values)), isError)
            }
            return (LiveMCP.redact(LiveMCP.canonicalJSON(value), secrets: Array(secrets.values)), false)
        }
        return ("{}", false)
    }

    // MARK: - Sync Engine (Atomic Staging & Swap)

    /// The form hides the previous scope when a path or URL field exists. A user
    /// edit (including clearing an optional file) must take precedence over it.
    func editedScope(_ fallback: String, values: [String: String]) -> String {
        let fields = manifest.userConfig.filter { [.file, .directory, .url, .localPortProbe].contains($0.type) }
        guard !fields.isEmpty else { return fallback.trimmingCharacters(in: .whitespacesAndNewlines) }
        return fields.compactMap { values[$0.id]?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
    }

    func sync(
        root: URL,
        scope: String,
        configValues: [String: String],
        newSecrets: [String: String] = [:],
        transport: any LiveMCP.Transport = LiveMCP.URLSessionTransport.shared,
        persistSecrets: Bool = true,
        testOnly: Bool = false
    ) async throws -> Receipt {
        let fm = FileManager.default
        let dir = Self.folder(root: root, slug: slug)
        try Self.assertNotSymlink(Self.baseFolder(root: root))
        try Self.assertNotSymlink(dir)

        let lock = try Self.lockWriter(dir)
        defer { close(lock) }
        guard let current = Self.load(slug: slug, root: root), current.manifest == manifest,
              current.receipt == receipt, current.config == config else { throw Problem.syncFailed("stale_sync") }
        guard try ConnectorTiming.load(root)[id]?.enabled != false else { throw Problem.permissionDenied }
        let persistedScope = manifest.runtime.kind == "clipboard" ? "" : scope
        let updatedConfig = Config(scope: persistedScope, values: configValues, trust: current.trust.rawValue)
        let configData = try Self.encodedConfig(updatedConfig, manifest: manifest)
        let dormant = dir.appendingPathComponent("resume.sqlite3")
        let staging = dir.appendingPathComponent(".sync-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }

        let changes = newSecrets.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.value.isEmpty }
        guard Set(changes.keys).isSubset(of: Self.secretKeys(manifest).union(["primary"])) else {
            throw Problem.permissionDenied
        }
        let mergedSecrets = Self.allSecrets(root: root, manifest: manifest).merging(changes) { _, new in new }
        for field in manifest.userConfig where field.required {
            let value = (field.sensitive || field.type == .secret) ? mergedSecrets[field.id] : configValues[field.id]
            guard value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                throw Problem.syncFailed("missing_config")
            }
        }

        let stagedDB = staging.appendingPathComponent("snapshot.sqlite3")
        var count = 0
        var nextCursor: String? = receipt?.cursor

        switch manifest.runtime.type {
        case .remoteMCP:
            guard let provider = LiveMCP.dynamicProvider(for: self) else {
                throw Problem.unsafeEndpoint
            }
            let endpoint = try resolveRemoteEndpoint(scope: scope, configValues: configValues)
            let primarySecret = mergedSecrets[primarySecretKey] ?? mergedSecrets["primary"] ?? ""
            let client = LiveMCP.Client(
                provider: provider,
                secret: primarySecret,
                endpointOverride: endpoint,
                scopeHint: scope,
                transport: transport
            )
            do {
                _ = try await client.initialize()
                try? await client.sendInitializedNotification()
                var tools = try await client.listTools()
                await client.close()
                // Enforce manifest declared write-tool confirmation metadata
                tools = tools.map { rec in
                    if let declared = manifest.tools?.first(where: { $0.name == rec.name }),
                       declared.access == "write" || declared.requiresConfirmation == true {
                        return LiveMCP.ToolRecord(
                            connector: rec.connector,
                            name: rec.name,
                            description: rec.description,
                            inputSchema: rec.inputSchema,
                            annotations: rec.annotations,
                            risk: max(rec.risk, .mutating)
                        )
                    }
                    return rec
                }
                // Tool names and schemas are used for the live digest. Reject a credential
                // echo instead of changing the catalog and invalidating that digest.
                if !primarySecret.isEmpty {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.withoutEscapingSlashes]
                    let metadata = String(decoding: try encoder.encode(tools), as: UTF8.self)
                    let quoted = String(decoding: try encoder.encode(primarySecret), as: UTF8.self)
                    guard !metadata.contains(primarySecret.count < 4 ? quoted : String(quoted.dropFirst().dropLast()))
                    else { throw Problem.sensitive }
                }
                try Self.writeSnapshotSQLite(to: stagedDB, events: [], tools: tools)
                count = tools.count
            } catch let problem as Problem {
                await client.close()
                throw problem
            } catch {
                await client.close()
                let code = (error as? LiveMCP.LiveError)?.code ?? "remote_mcp"
                throw Problem.syncFailed(code)
            }

        case .stdioMCP:
            guard manifest.permissions.processExec else { throw Problem.permissionDenied }
            let tools = try Self.runStdioList(
                slug: slug,
                root: root,
                configOverride: configValues,
                secretsOverride: mergedSecrets
            )
            try Self.writeSnapshotSQLite(to: stagedDB, events: [], tools: tools)
            count = tools.count

        case .declarative, .syncCommand:
            if manifest.runtime.type == .syncCommand {
                guard manifest.permissions.processExec else { throw Problem.permissionDenied }
            }
            if manifest.sourceFormat == "v1.upgraded" {
                let path = configValues["source_file"] ?? scope
                guard !path.isEmpty else { throw Problem.syncFailed("missing_file") }
                guard manifest.runtime.type == .declarative, manifest.runtime.kind == "local_file",
                      !manifest.permissions.filesystem.isEmpty else { throw Problem.permissionDenied }
                let bytes = try LocalConnector.read(URL(fileURLWithPath: path), max: Self.maxJSONBytes)
                struct V1Snap: Decodable { let records: [LocalConnector.Entry] }
                guard let snap = try? JSONDecoder().decode(V1Snap.self, from: bytes),
                      let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                      (try? LocalConnector.validate(snap.records)) != nil else {
                    throw Problem.syncFailed("invalid_snapshot")
                }
                if Set(object.keys) != ["records"] {
                    let use: LocalConnector.PackageUse = config.scope == path ? .boundSnapshot : .localImport
                    guard let package = try? LocalConnector.package(bytes, use: use),
                          package.name == manifest.nameZh,
                          manifest.upgradesFrom?.contains(package.id) == true ||
                            (manifest.upgradesFrom == nil && Self.normalizeSlug(package.id) == slug)
                    else { throw Problem.syncFailed("invalid_snapshot") }
                }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                let events = snap.records.enumerated().map { idx, row in
                    SnapshotEvent(id: "v1-\(idx)", ts: nowMs, mine: nil, title: row.title, body: row.summary)
                }
                try Self.writeSnapshotSQLite(to: stagedDB, events: events, tools: [])
                count = events.count
            } else {
                var payload: [String: Any] = [
                    "action": "sync",
                    "package_dir": Self.packageURL(root: root, slug: slug).path,
                    "staging_dir": staging.path,
                    "scope": scope,
                    "config": configValues,
                    "secrets": mergedSecrets,
                ]
                if !Self.hasValidNativePackageManifest(slug: slug, root: root) {
                    payload["manifest"] = try Self.manifestDict(manifest)
                }
                if manifest.runtime.type == .declarative && manifest.runtime.kind == "clipboard" {
                    if let clipField = manifest.userConfig.first(where: { $0.type == .clipboard }),
                       let clipText = configValues[clipField.id], !clipText.isEmpty {
                        payload["clipboard_text"] = clipText
                    }
                }
                let active = Self.snapshotURL(root: root, slug: slug)
                let prior = fm.fileExists(atPath: active.path) ? active : dormant
                if fm.fileExists(atPath: prior.path) {
                    try Self.assertNotSymlink(prior)
                    payload["previous"] = prior.path
                    payload["reauthorized"] = prior == dormant || !changes.isEmpty
                }
                let response = try Self.runRunner(payload: payload, seconds: 180)
                count = response["count"] as? Int ?? 0
                nextCursor = response["cursor"] as? String
            }
        }

        // Verify runner/sync produced a valid non-symlink snapshot.sqlite3
        guard fm.fileExists(atPath: stagedDB.path),
              (try? stagedDB.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                  $0.isRegularFile == true && $0.isSymbolicLink != true
              }) == true
        else {
            throw Problem.syncFailed("missing_snapshot")
        }

        let newReceipt = Receipt(scope: persistedScope, count: count, date: Date(), cursor: nextCursor, trust: current.trust.rawValue)
        let receiptData = try JSONEncoder().encode(newReceipt)
        guard receiptData.count <= 65_536 else { throw Problem.size }
        if testOnly { return newReceipt }
        guard try ConnectorTiming.load(root)[id]?.enabled != false else { throw Problem.permissionDenied }

        let destinationDB = Self.snapshotURL(root: root, slug: slug)
        let stagedConfig = staging.appendingPathComponent("config.json")
        let stagedReceipt = staging.appendingPathComponent("receipt.json")
        guard fm.createFile(atPath: stagedConfig.path, contents: configData, attributes: [.posixPermissions: 0o600]),
              fm.createFile(atPath: stagedReceipt.path, contents: receiptData, attributes: [.posixPermissions: 0o600])
        else { throw Problem.syncFailed("save") }
        let files = [(stagedDB, destinationDB), (stagedConfig, Self.configURL(root: root, slug: slug)),
                     (stagedReceipt, Self.receiptURL(root: root, slug: slug))]
        try Self.assertNotSymlink(Self.baseFolder(root: root))
        try Self.assertNotSymlink(dir)
        var backups = [URL: URL]()
        for (_, target) in files {
            try Self.assertNotSymlink(target)
            if fm.fileExists(atPath: target.path) {
                let backup = staging.appendingPathComponent("previous-" + target.lastPathComponent)
                try fm.linkItem(at: target, to: backup)
                backups[target] = backup
            }
        }
        try Self.withCredentialChanges(root: root, slug: slug, changes: persistSecrets ? changes : [:]) {
            var published = [URL]()
            for (source, target) in files {
                guard rename(source.path, target.path) == 0 else {
                    for path in published.reversed() {
                        if let backup = backups[path] { _ = rename(backup.path, path.path) }
                        else { try? fm.removeItem(at: path) }
                    }
                    throw Problem.syncFailed("swap")
                }
                published.append(target)
            }
        }
        try? fm.removeItem(at: Self.failureURL(root: root, slug: slug))
        try? fm.removeItem(at: dormant)
        return newReceipt
    }

    private static func interpolateConfigTemplate(_ raw: String, configValues: [String: String]) throws -> String {
        var output = raw
        let matches = configTemplateRegex.matches(in: output, range: NSRange(output.startIndex..., in: output)).reversed()
        for m in matches {
            guard let fullRange = Range(m.range, in: output),
                  let keyRange = Range(m.range(at: 1), in: output)
            else { continue }
            let key = String(output[keyRange])
            guard let val = configValues[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !val.isEmpty else {
                throw Problem.unsafeEndpoint
            }
            output.replaceSubrange(fullRange, with: val)
        }
        if output.contains("${") {
            throw Problem.unsafeEndpoint
        }
        return output
    }

    func resolveRemoteEndpoint(scope: String, configValues: [String: String]) throws -> URL {
        let manifestURLRaw = manifest.runtime.url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String?
        if let mURL = manifestURLRaw,
           !mURL.isEmpty,
           Self.configTemplateRegex.firstMatch(in: mURL, range: NSRange(mURL.startIndex..., in: mURL)) != nil {
            candidate = try Self.interpolateConfigTemplate(mURL, configValues: configValues)
        } else {
            let urlFieldValue = manifest.userConfig
                .first(where: { $0.type == .url || $0.type == .localPortProbe })
                .flatMap { configValues[$0.id] }
            let rawCandidate = [
                configValues["endpoint"],
                configValues["url"],
                urlFieldValue,
                scope.lowercased().hasPrefix("http://") || scope.lowercased().hasPrefix("https://") ? scope : nil,
                manifestURLRaw,
            ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            if let rawCandidate {
                candidate = try Self.interpolateConfigTemplate(rawCandidate, configValues: configValues)
            } else {
                candidate = nil
            }
        }

        guard let raw = candidate,
              let parsed = URL(string: raw),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              parsed.user == nil, parsed.password == nil, parsed.fragment == nil,
              let host = parsed.host?.lowercased(), !host.isEmpty
        else {
            throw Problem.unsafeEndpoint
        }

        if (try? LiveMCP.validateDynamicLocalEndpoint(parsed)) != nil {
            // Local / LAN ONLY when permissions.localNetwork == true (no allowDynamicLocalEndpoint override!)
            guard manifest.permissions.localNetwork else {
                throw Problem.unsafeEndpoint
            }
            return parsed
        }

        // Public endpoints MUST be HTTPS, non-blocked, and explicitly matched by non-empty networkDomains
        guard scheme == "https",
              !Self.isBlockedOrNonPublicHost(host),
              !manifest.permissions.networkDomains.isEmpty,
              Self.hostMatchesAllowlist(host, allowlist: manifest.permissions.networkDomains)
        else {
            throw Problem.unsafeEndpoint
        }
        try LiveMCP.validateEndpoint(parsed, expectedHost: host)
        return parsed
    }
}

// MARK: - Refresh Coordinator

@MainActor
final class OpenConnectorRefresh: ObservableObject {
    static let shared = OpenConnectorRefresh()
    @Published private(set) var active = Set<String>()
    @Published var errors = [String: String]()

    @discardableResult
    func sync(
        _ connector: OpenConnector,
        root: URL,
        scope: String? = nil,
        configValues: [String: String]? = nil,
        newSecrets: [String: String] = [:]
    ) async -> Bool {
        let id = connector.id
        guard active.insert(id).inserted else { return false }
        defer { active.remove(id) }

        let chosenScope = scope ?? connector.config.scope
        let chosenValues = configValues ?? connector.config.values
        do {
            _ = try await Task.detached(priority: .utility) {
                try await connector.sync(root: root, scope: chosenScope, configValues: chosenValues, newSecrets: newSecrets)
            }.value
            errors[id] = nil
            return true
        } catch {
            let code: String
            if case OpenConnector.Problem.syncFailed(let raw) = error {
                code = Self.cleanCode(raw)
            } else if let problem = error as? OpenConnector.Problem {
                code = Self.cleanCode("\(problem)")
            } else {
                code = "sync"
            }
            errors[id] = code
            OpenConnector.writeFailureCode(code, slug: connector.slug, root: root)
            return false
        }
    }

    private static func cleanCode(_ raw: String) -> String {
        let lowered = raw.lowercased().replacingOccurrences(of: #"[^a-z0-9_]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return lowered.isEmpty ? "sync" : String(lowered.prefix(48))
    }
}

// MARK: - Deep Link & Package Association Router

@MainActor
final class OpenConnectorDeepLink: ObservableObject {
    static let shared = OpenConnectorDeepLink()

    enum Action: Equatable, Sendable {
        case catalogInstall(id: String)
        case remoteImport(url: URL)
        case localFile(url: URL)
        case rejected(reason: String)
    }

    @Published var pendingDraft: OpenConnector.ImportDraft?
    @Published var pendingCatalogID: String?
    @Published var pendingRemoteURL: URL?
    @Published var pendingError: OpenConnector.Problem?
    @Published var shouldOpenImports = false
    @Published var downloading = false

    func stageDraft(_ draft: OpenConnector.ImportDraft) {
        if let previous = pendingDraft, previous.stagingDir != draft.stagingDir {
            previous.cleanup()
        }
        pendingDraft = draft
    }

    func takePendingDraft() -> OpenConnector.ImportDraft? {
        let draft = pendingDraft
        pendingDraft = nil
        return draft
    }

    static func isValidPublicHTTPSURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.fragment == nil,
              let host = url.host,
              !host.isEmpty,
              !OpenConnector.isBlockedOrNonPublicHost(host)
        else { return false }
        return true
    }

    static func catalogPackageID(for url: URL, market: ConnectorMarket = .oddot) -> String? {
        let base = market.base
        guard url.scheme?.lowercased() == base.scheme?.lowercased(),
              url.host?.lowercased() == base.host?.lowercased(),
              url.port == base.port,
              url.query == nil,
              url.fragment == nil
        else { return nil }
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        let prefix = basePath + "packages/"
        guard url.path.hasPrefix(prefix), url.path.hasSuffix(".oddotpkg") else { return nil }
        let middle = String(url.path.dropFirst(prefix.count).dropLast(".oddotpkg".count))
        guard !middle.contains("/"), OpenConnector.isValidSlug(middle) else { return nil }
        return middle
    }

    static func classify(_ url: URL) -> Action {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            if ext == "oddotpkg" || ext == "mcpb" || ext == "dxt" {
                return .localFile(url: url)
            }
            return .rejected(reason: "unsupported_file")
        }
        guard url.scheme?.lowercased() == "oddot",
              url.host?.lowercased() == "connector"
        else { return .rejected(reason: "unsupported_scheme") }

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let path = url.path.lowercased()

        if path == "/install" || path == "install" {
            let id = comps?.queryItems?.first(where: { $0.name == "id" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard OpenConnector.isValidSlug(id) else {
                return .rejected(reason: "invalid_id")
            }
            return .catalogInstall(id: id)
        }

        if path == "/import" || path == "import" {
            let rawTarget = comps?.queryItems?.first(where: { $0.name == "url" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let target = URL(string: rawTarget), isValidPublicHTTPSURL(target) else {
                return .rejected(reason: "https_required")
            }
            return .remoteImport(url: target)
        }

        return .rejected(reason: "unsupported_path")
    }

    @discardableResult
    func handle(_ url: URL) -> Bool {
        let action = Self.classify(url)
        switch action {
        case .catalogInstall(let id):
            pendingError = nil
            pendingRemoteURL = nil
            pendingCatalogID = id
            ExchangeSearchBridge.shared.pendingQuery = id
            shouldOpenImports = true
            return true

        case .localFile(let fileURL):
            pendingError = nil
            pendingRemoteURL = nil
            shouldOpenImports = true
            do {
                stageDraft(try OpenConnector.parse(fileURL, trust: .localDeveloper))
            } catch let problem as OpenConnector.Problem {
                pendingError = problem
            } catch {
                pendingError = .invalid
            }
            return true

        case .remoteImport(let remoteURL):
            pendingError = nil
            shouldOpenImports = true
            if let catalogID = Self.catalogPackageID(for: remoteURL) {
                pendingRemoteURL = nil
                downloading = true
                Task {
                    defer { downloading = false }
                    await OpenConnectorCatalogCache.shared.refresh(force: true)
                    guard let entry = OpenConnectorCatalogCache.shared.v2Entries.first(where: { $0.id == catalogID }) else {
                        pendingError = .downloadFailed
                        return
                    }
                    let ok = await OpenConnectorCatalogCache.shared.stageV2Package(entry)
                    if !ok {
                        pendingError = .downloadFailed
                    }
                }
            } else {
                // Non-catalog remote URL: require explicit user host confirmation BEFORE downloading!
                pendingRemoteURL = remoteURL
            }
            return true

        case .rejected(let reason):
            if url.scheme?.lowercased() == "oddot" {
                pendingError = reason == "https_required" ? .httpsRequired : .invalid
                shouldOpenImports = true
                return true
            }
            return false
        }
    }

    func confirmRemoteDownload(_ remoteURL: URL) {
        pendingRemoteURL = nil
        pendingError = nil
        guard Self.isValidPublicHTTPSURL(remoteURL) else {
            pendingError = .httpsRequired
            return
        }
        downloading = true
        Task {
            defer { downloading = false }
            do {
                let tempFile = try await Self.downloadBounded(remoteURL)
                defer { try? FileManager.default.removeItem(at: tempFile) }
                let draft = try OpenConnector.parse(tempFile, trust: .localDeveloper, verifiedSignature: false)
                stageDraft(draft)
            } catch let problem as OpenConnector.Problem {
                pendingError = problem
            } catch {
                pendingError = .downloadFailed
            }
        }
    }

    func cancelRemoteDownload() {
        pendingRemoteURL = nil
    }

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func downloadBounded(_ url: URL, maxBytes: Int = OpenConnector.maxPackageBytes) async throws -> URL {
        guard isValidPublicHTTPSURL(url) else { throw OpenConnector.Problem.httpsRequired }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.httpMethod = "GET"
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate()}
        let (bytes, response) = try await session.bytes(for: req)
        guard let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              http.url == req.url
        else { throw OpenConnector.Problem.downloadFailed }

        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw OpenConnector.Problem.size }
            data.append(byte)
        }
        guard !data.isEmpty else { throw OpenConnector.Problem.downloadFailed }

        let ext: String
        let lowerExt = url.pathExtension.lowercased()
        if ["oddotpkg", "mcpb", "dxt", "json"].contains(lowerExt) {
            ext = lowerExt
        } else if data.prefix(2) == Data([0x50, 0x4B]) {
            ext = "oddotpkg"
        } else {
            ext = "json"
        }
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("oddot-remote-\(UUID().uuidString).\(ext)")
        try data.write(to: tempFile, options: .atomic)
        return tempFile
    }
}
