import Foundation

#if ODDOT_EDITION_CODEX && ODDOT_EDITION_DEEPSEEK
#error("Select only one Oddot build configuration")
#endif

/// Internal build edition contract shared across engine, connector catalog, and settings layers.
/// User-facing UI must never expose edition or regional labels; the product is always "Oddot" / "奇异点".
enum OddotEdition: String, Sendable {
    case codex
    case deepseek

    static var current: OddotEdition {
        #if ODDOT_EDITION_DEEPSEEK
        return .deepseek
        #else
        return .codex
        #endif
    }

    static var isDeepSeek: Bool { current == .deepseek }
    static var displayName: String { isDeepSeek ? "奇异点" : "Oddot" }
    static var isCodex: Bool { current == .codex }

    // Resolve storage and service namespaces before any profile or resource read.
    // A missing resource must never route one installation to the other's data.
    static var bundleID: String { isDeepSeek ? "local.oddot.desktop.deepseek" : "local.oddot.desktop" }
    private var supportName: String { self == .deepseek ? "Oddot-DeepSeek" : "Oddot" }
    static var appSupportDirectoryName: String { current.supportName }
    static var otherSupportURL: URL {
        let other: Self = isDeepSeek ? .codex : .deepseek
        return appSupportURL.deletingLastPathComponent().appendingPathComponent(other.supportName, isDirectory: true)
    }
    static var filterPort: Int { isDeepSeek ? 47891 : 47890 }
    static var mobilePort: UInt16 { isDeepSeek ? 47911 : 47910 }
    static var feishuProfile: String { isDeepSeek ? "oddot-deepseek" : "oddot" }
    static var releasesDirectoryName: String { appSupportDirectoryName + "-Releases" }
    static var keychainPrefix: String { isDeepSeek ? "local.oddot.deepseek" : "local.oddot" }
    static var launchdPrefix: String { isDeepSeek ? "local.oddot.deepseek" : "local.oddot" }
    static var mcpMemoryServerName: String { isDeepSeek ? "oddot_ds_memory" : "oddot_memory" }
    static var mcpDreamServerName: String { isDeepSeek ? "oddot_ds_dream" : "oddot_dream" }
    static var mcpPeerPrefix: String { isDeepSeek ? "oddot_ds_peer_" : "oddot_peer_" }
    static var tempDirPrefix: String { isDeepSeek ? "Oddot-DS" : "Oddot" }
    static var appSupportURL: URL {
        appSupportURL(in: FileManager.default.homeDirectoryForCurrentUser)
    }
    static func appSupportURL(in home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/\(appSupportDirectoryName)", isDirectory: true)
    }
    static var connectorEnvironment: [String: String] {
        ["ODDOT_DATA_HOME": appSupportURL.path, "ODDOT_BUNDLE_ID": bundleID,
         "ODDOT_KEYCHAIN_PREFIX": keychainPrefix, "ODDOT_LAUNCHD_PREFIX": launchdPrefix]
    }

    struct Catalog: Decodable, Sendable {
        let id: String
        let bundleID: String
        let builtInConnectorIDs: [String]
        let extraSourceIDs: [String]
        let supportsWeChatImport: Bool
    }

    // Each app carries just its signed manifest. A missing or mismatched resource must
    // never enable new sources. Existing bindings are discovered independently on disk.
    private static let bundled: Catalog? = {
        guard let url = Bundle.main.url(forResource: current.rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data),
              catalog.id == current.rawValue, catalog.bundleID == bundleID else { return nil }
        return catalog
    }()

    // Standalone connector checks also compile the shared sources without an app bundle.
    #if ODDOT_MEMORY_TEST || ODDOT_SANDBOX || (!ODDOT_EDITION_CODEX && !ODDOT_EDITION_DEEPSEEK)
    static let usesFullCatalog = true
    #else
    static let usesFullCatalog = false
    #endif

    private var catalog: Catalog? { self == Self.current ? Self.bundled : nil }
    var builtInConnectorIDs: [String] { catalog?.builtInConnectorIDs ?? [] }
    var extraSourceIDs: [String] { catalog?.extraSourceIDs ?? [] }
    var supportsWeChatImport: Bool { Self.usesFullCatalog || catalog?.supportsWeChatImport == true }
}
