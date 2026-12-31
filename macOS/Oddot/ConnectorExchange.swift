import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

extension ConnectorInfo {
    // Fixed by the host. Manifest data cannot opt out.
    var thirdParty: Bool {id.hasPrefix("local-") || local != nil || id=="wechat" || openConnector != nil || ExtraSource.info(id)?.thirdParty == true}
}
struct ThirdPartyMark:View {
    @EnvironmentObject private var app:OddotStore
    var body:some View {
        Text(app.t("第三方","Third party")).font(.caption2.weight(.medium)).foregroundStyle(Aizuri.warning)
            .padding(.vertical,3).padding(.horizontal,7).background(Aizuri.warning.opacity(0.09),in:.rect(cornerRadius:4)).fixedSize()
    }
}
struct TrustTierBadge: View {
    @EnvironmentObject private var app: OddotStore
    let tier: ExtraSource.TrustTier
    private var tint: Color {
        switch tier {
        case .official: return Aizuri.jade
        case .localOffline: return Aizuri.lake
        case .community: return Aizuri.warning
        }
    }
    private var icon: String {
        switch tier {
        case .official: return "checkmark.seal.fill"
        case .localOffline: return "internaldrive.fill"
        case .community: return "person.2.fill"
        }
    }
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9))
            Text(tier.label(app.english))
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.vertical, 3)
        .padding(.horizontal, 7)
        .background(tint.opacity(0.11), in: .rect(cornerRadius: 4))
        .fixedSize()
    }
}
@MainActor final class ExchangeSearchBridge: ObservableObject {
    static let shared = ExchangeSearchBridge()
    @Published var pendingQuery: String = ""
}
struct SourceWarning: View {
    @EnvironmentObject private var app:OddotStore
    var body: some View {
        Label(app.t("来自第三方的连接器。请仔细甄别来源和权限，避免泄露个人信息。",
             "Third-party connector. Verify the publisher and permissions to protect your privacy."),systemImage:"exclamationmark.shield")
            .font(.callout).foregroundStyle(Aizuri.warning).fixedSize(horizontal:false,vertical:true)
            .padding(12).frame(maxWidth:.infinity,alignment:.leading).printSurface(Aizuri.field, radius: 8, edge: Aizuri.warning.opacity(0.52))
    }
}

/// Catalogs supply data only. Switching catalogs never moves a user's bindings or credentials.
enum ConnectorMarket: String, CaseIterable, Sendable {
    case oddot, legacy
    static let preference = "oddot.connectors.market.v1"

    var base: URL {
        let name = self == .oddot ? "oddot" : ProfileMigration.previousName.lowercased()
        return URL(string: "https://syhy.work/\(name)-connectors/")!
    }

    var format: String { self == .oddot ? LocalConnector.currentFormat : LocalConnector.previousFormat }

    func endpoint(_ path: String, submitting: Bool) throws -> URL {
        if submitting {
            guard self == .oddot, path == "share" else { throw URLError(.badURL) }
        } else {
            guard path == "index.json"
                || path == "index-v2.json"
                || path.range(of: #"^packages/[a-z0-9-]{1,40}\.json\z"#, options: .regularExpression) != nil
                || path.range(of: #"^packages/[a-z0-9-]{1,48}\.oddotpkg\z"#, options: .regularExpression) != nil
            else { throw URLError(.badURL) }
        }
        return base.appendingPathComponent(path)
    }
}

struct ExchangePackage: Codable, Identifiable, Sendable {
    let id,name,scope,sha256:String
    var signature:String? = nil
    var hasKit: Bool? = nil
    var builtin:ExtraSource? { ExtraSource.downloads.first{$0.id==id} }
    var valid:Bool {
        (builtin != nil || id.range(of:#"^community-[0-9a-f]{24}\z"#,options:.regularExpression) != nil)
        && sha256.range(of: #"^[0-9a-f]{64}\z"#, options: .regularExpression) != nil
        && (1...60).contains(name.count) && (1...90).contains(scope.count)
        && [name,scope].allSatisfy { $0.rangeOfCharacter(from: .controlCharacters) == nil }
    }
    var installedID:String {builtin?.id ?? "local-hub-"+id}
    static func shareURL(for id:String, market: ConnectorMarket = .oddot) -> URL? {
        guard id != "wechat" else { return nil }
        let key = String(id.hasPrefix("local-hub-") ? id.dropFirst("local-hub-".count) : id[...])
        guard ExtraSource.downloads.contains(where:{$0.id == key}) ||
              key.range(of:#"^community-[0-9a-f]{24}\z"#, options:.regularExpression) != nil else{return nil}
        return market.base.appendingPathComponent("packages/"+key+".zip")
    }
    func kitURL(in market: ConnectorMarket) -> URL? {
        guard hasKit == true else { return nil }
        return Self.shareURL(for: installedID, market: market)
    }
    static func index(_ data: Data) throws -> [Self] {
        let entries = try JSONDecoder().decode([Self].self, from: data)
        guard entries.allSatisfy(\.valid), Set(entries.map(\.id)).count == entries.count
        else { throw LocalConnector.Problem.invalid }
        return entries
    }
    static let retryKey="oddot.connectors.publicRetry.v1"
    static var retryDefault:Bool {
        UserDefaults.standard.object(forKey:ReleaseFeed.directRetryPreference) as? Bool ?? true
    }
    // Keep older servers usable while a newer generation of definitions is
    // published. Only include definitions pinned in this build or signed by
    // the configured publisher. Local community guides still use their own path.
    static func catalog(market: ConnectorMarket) async throws -> [ExchangePackage] {
        if market != .oddot { return try index(await request("index.json", market: market)) }
        let previous = try? index(await request("index.json", market: market))
        var rows = (previous ?? []).filter {
            $0.builtin == nil || sourceDigests[$0.id] == $0.sha256 || $0.signature != nil
        }
        let present = Set(rows.map(\.id))
        if !Set(sourceDigests.keys).isSubset(of: present) {
            let fallback = try? index(await transfer(registry.appendingPathComponent("index.json"),
                                                       post: nil, direct: false, timeout: 15))
            rows += (fallback ?? []).filter { !present.contains($0.id) && sourceDigests[$0.id] == $0.sha256 }
        }
        guard !rows.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
        return rows
    }
    static let registry = URL(string: "https://raw.githubusercontent.com/sheepyedu/Oddot-connectors/main/catalog/0.11-7/")!
    static func request(_ path:String, market: ConnectorMarket = .oddot, post:Data?=nil,directSubmission:Bool=false) async throws->Data {
        let url = try market.endpoint(path, submitting: post != nil)
        let retry = post == nil && (UserDefaults.standard.object(forKey:retryKey) as? Bool ?? retryDefault)
        do {
            return try await transfer(url, post:post, direct:post != nil && directSubmission, timeout:retry ? 5:20)
        } catch let error as URLError where error.code == .timedOut && retry {
            try Task.checkCancellation()
            return try await transfer(url,post:nil,direct:true,timeout:20)
        }
    }
    static func transfer(_ url:URL,post:Data?,direct:Bool,timeout:TimeInterval) async throws->Data {
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
        if let post {
            req.httpMethod="POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody=post
        }
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        if direct {config.connectionProxyDictionary=[:]}
        let session=URLSession(configuration:config,delegate:NoExchangeRedirect(),delegateQueue:nil)
        defer {session.finishTasksAndInvalidate()}
        let (bytes,response)=try await session.bytes(for:req)
        guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode),http.url==req.url else{throw URLError(.badServerResponse)}
        var data=Data()
        for try await byte in bytes {
            guard data.count < 1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
            data.append(byte)
        }
        return data
    }
    static func digest(_ data:Data)->String { SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined() }
    static func verify(_ data:Data,signature:String?)->Bool {
        guard let signature,let sig=Data(base64Encoded:signature.trimmingCharacters(in:.whitespacesAndNewlines)),
              let rawKey=Data(base64Encoded:sourceSigningPublicKey),
              let pub=try? Curve25519.Signing.PublicKey(rawRepresentation:rawKey) else{return false}
        return pub.isValidSignature(sig,for:data)
    }
    // A signature authenticates the bytes. Bind them to the selected reader as well.
    static func trusted(_ data:Data, for source:ExtraSource, signature:String?, market: ConnectorMarket = .oddot) -> Bool {
        guard source.thirdParty, data.count <= 262144,
              let package = try? LocalConnector.package(data, use: .catalog),
              package.id == "hub-" + source.id,
              package.format == market.format else { return false }
        if market == .oddot {
            let hash = digest(data)
            if sourceDigests[source.id] == hash { return true }
            // Previous official builds distributed these exact unsigned definitions. No wildcard for old or unsigned community kits.
            if source.id == "feishu-workspace"
                && (hash == "7b9d95eb63cc1732d2a7258fd617dce2adf2946e5985214457cd06a84e9123c4"
                    || hash == "0bb1efaf4b817c904528f3892a97dc1a35b9409cdbba7b4c1447b5aad03ea880") { return true }
            if source.id == "wechat-export"
                && hash == "7337841186c527c8bddeea6193018e226ab4bca4862ee173880cf2e6d9ae4822" { return true }
        }
        return verify(data, signature:signature)
    }
    static func sidecar(for file:URL, data:Data) -> String? {
        guard file.lastPathComponent == "connector.json",
              let bytes = try? LocalConnector.read(file.deletingLastPathComponent().appendingPathComponent("connector.sig"), max:1024),
              let signature = String(data:bytes,encoding:.utf8),
              verify(data,signature:signature) else { return nil }
        return signature
    }
    static func install(_ data:Data,source:ExtraSource,root:URL,signature:String?=nil, market: ConnectorMarket = .oddot)throws {
        guard ExtraSource.availableDownloads.contains(where: { $0.id == source.id }) else {
            throw LocalConnector.Problem.invalid
        }
        guard trusted(data,for:source,signature:signature,market:market) else { throw LocalConnector.Problem.mismatch }
        let folder=source.location(root)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {throw LocalConnector.Problem.invalid}
        // Keep the signed bytes untouched. Publish the definition only after the
        // signature is durable, so a failed first install cannot appear connected.
        if let signature, verify(data,signature:signature) {
            let bytes = Data(signature.trimmingCharacters(in:.whitespacesAndNewlines).utf8)
            try bytes.write(to:source.file(root,"definition.sig"),options:.atomic)
        }
        try data.write(to:source.file(root,"definition.json"),options:.atomic)
    }
    @MainActor func download(_ hub:ConnectorHub, from market: ConnectorMarket = .oddot) async throws->ConnectorInfo {
        guard valid, builtin == nil || ExtraSource.availableDownloads.contains(where: { $0.id == id })
        else { throw LocalConnector.Problem.invalid }
        let path = "packages/" + id + ".json"
        let data: Data
        if market == .oddot && sourceDigests[id] == sha256 {
            if let online = try? await Self.request(path, market: market), Self.digest(online) == sha256 {
                data = online
            } else {
                try Task.checkCancellation()
                data = try await Self.transfer(Self.registry.appendingPathComponent(path), post: nil, direct: false, timeout: 20)
            }
        } else { data = try await Self.request(path, market: market) }
        try Task.checkCancellation()
        return try await importDefinition(data, into: hub, from: market)
    }

    @MainActor func importDefinition(_ data: Data, into hub: ConnectorHub, from market: ConnectorMarket) async throws -> ConnectorInfo {
        guard valid, Self.digest(data) == sha256 else { throw LocalConnector.Problem.mismatch }
        if let builtin {
            try Self.install(data,source:builtin,root:hub.root,signature:signature,market:market)
            await hub.refreshAndWait()
            return builtin.item(hub.root)
        }
        // Community submissions can only install a local, data-free guide.
        let pack = try LocalConnector.package(data, use: .catalog)
        guard pack.format == market.format, "local-" + pack.id == installedID,
              pack.name == name, pack.scope == scope else { throw LocalConnector.Problem.mismatch }
        let row = try LocalConnector.checked(.init(id:installedID, name:pack.name, scope:pack.scope, guide:pack.guide, agent:pack.agent))
        try hub.updateLocal(row,adding:true)
        return row.info
    }
}
private final class NoExchangeRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}

@MainActor
final class OpenConnectorCatalogCache: ObservableObject {
    static let shared = OpenConnectorCatalogCache()

    @Published private(set) var v2Entries: [ExchangeV2Entry] = []
    @Published private(set) var loading = false
    @Published var stagingID: String?

    private var lastFetched: Date?

    func refresh(market: ConnectorMarket = .oddot, force: Bool = false) async {
        if !force, let lastFetched, Date().timeIntervalSince(lastFetched) < 300, !v2Entries.isEmpty {
            return
        }
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if let v2Data = try? await ExchangePackage.request("index-v2.json", market: market),
           let parsed = try? ExchangeV2Entry.decodeIndex(v2Data) {
            v2Entries = parsed.filter(\.isV2Package)
            lastFetched = Date()
        }
    }

    func update(
        for connector: OpenConnector,
        currentAppVersion: String = OpenConnector.currentAppVersion
    ) -> ExchangeV2Entry? {
        guard let entry = v2Entries.first(where: { $0.id == connector.slug && $0.isV2Package }),
              OpenConnector.compareSemVer(connector.manifest.version, entry.version) < 0,
              entry.isCompatibleWithCurrentApp(currentVersion: currentAppVersion)
        else { return nil }
        return entry
    }

    @discardableResult
    func stageV2Package(_ entry: ExchangeV2Entry, market: ConnectorMarket = .oddot) async -> Bool {
        guard entry.isV2Package, entry.isCompatibleWithCurrentApp() else { return false }
        guard stagingID == nil else { return false }
        stagingID = entry.id
        defer { stagingID = nil }
        do {
            let pkgURL = try entry.packageURL(in: market)
            let tempFile = try await OpenConnectorDeepLink.downloadBounded(pkgURL)
            defer { try? FileManager.default.removeItem(at: tempFile) }
            let raw = try Data(contentsOf: tempFile)
            guard ExchangePackage.digest(raw) == entry.sha256 else {
                return false
            }
            let verifiedSig = ExchangePackage.verify(raw, signature: entry.signature)
            // NEVER grant .officialVerified from unsigned catalog metadata; only .communityReviewed when Ed25519 verifies!
            guard verifiedSig else { return false }
            let trust: OpenConnectorTrustLevel = .communityReviewed
            let draft = try OpenConnector.parse(tempFile, trust: trust, verifiedSignature: verifiedSig)
            guard draft.manifest.id == entry.id,
                  draft.manifest.version == entry.version,
                  draft.manifest.isCompatibleWithCurrentApp()
            else {
                draft.cleanup()
                return false
            }
            OpenConnectorDeepLink.shared.stageDraft(draft)
            OpenConnectorDeepLink.shared.shouldOpenImports = true
            return true
        } catch {
            return false
        }
    }
}

struct ConnectorExchange:View {
    // Former catalog records remain readable on disk. The retired endpoint
    // must never be selected by a saved preference or a retry.
    private let market = ConnectorMarket.oddot
    @EnvironmentObject private var app:OddotStore
    @ObservedObject private var hub=ConnectorHub.shared
    @ObservedObject private var searchBridge = ExchangeSearchBridge.shared
    @ObservedObject private var catalogCache = OpenConnectorCatalogCache.shared
    @ObservedObject private var deepLink = OpenConnectorDeepLink.shared
    @AppStorage(ExchangePackage.retryKey) private var retry=ExchangePackage.retryDefault
    @State private var items:[ExchangePackage]=[]
    @State private var waiting=false
    @State private var downloading=false
    @State private var issue: Issue?
    @State private var approval:ExchangePackage?
    @State private var share:ConnectorInfo?
    @State private var searchQuery = ""
    @State private var selectedTier: ExtraSource.TrustTier? = nil
    @State private var selectedCategory: ExtraSource.CatalogCategory? = nil
    let open:(ConnectorInfo)->Void
    private enum Issue { case catalog, download }

    private func title(_ entry: ExchangePackage) -> String {
        entry.builtin.map { app.english ? $0.en : $0.zh } ?? entry.name
    }

    private func scope(_ entry: ExchangePackage) -> String {
        entry.builtin.map { app.english ? $0.english : $0.scope } ?? entry.scope
    }

    private func tier(for entry: ExchangePackage) -> ExtraSource.TrustTier {
        entry.builtin?.trustTier ?? .community
    }

    private var filteredV2Entries: [ExchangeV2Entry] {
        let term = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return catalogCache.v2Entries.filter { entry in
            if let selectedTier, entry.catalogTier != selectedTier { return false }
            if let selectedCategory, entry.catalogCategory != selectedCategory { return false }
            if !term.isEmpty {
                let hay = [entry.id, entry.name ?? "", entry.nameEn ?? "", entry.scope ?? "", entry.scopeEn ?? "", entry.author ?? ""]
                    .joined(separator: " ")
                return hay.localizedCaseInsensitiveContains(term)
            }
            return true
        }
    }

    private var filteredItems: [ExchangePackage] {
        let term = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { entry in
            if let selectedTier, tier(for: entry) != selectedTier { return false }
            if let selectedCategory {
                guard entry.builtin?.category == selectedCategory else { return false }
            }
            if !term.isEmpty {
                if let src = entry.builtin {
                    return src.matches(term) || entry.name.localizedCaseInsensitiveContains(term) || entry.scope.localizedCaseInsensitiveContains(term)
                }
                return [entry.id, entry.name, entry.scope].joined(separator: " ").localizedCaseInsensitiveContains(term)
            }
            return true
        }
    }

    @ViewBuilder
    private func filterPill(label: String, icon: String? = nil, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                Text(label).font(.caption.weight(active ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? app.accent.opacity(0.16) : Aizuri.well, in: .capsule)
            .foregroundStyle(active ? app.accent : Aizuri.ink)
            .overlay(Capsule().strokeBorder(active ? app.accent.opacity(0.45) : Aizuri.rule, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text(app.t("奇异点市场", "Oddot catalog")).font(.headline)
                    .accessibilityIdentifier("connectors.market")
                Spacer()
                Link(app.t("浏览网站","Open website"),destination:market.base)
                Button(app.t("刷新","Refresh"),systemImage:"arrow.clockwise"){Task{await refresh()}}
                    .disabled(waiting || downloading || catalogCache.stagingID != nil)
            }
            Text(app.t("分享已有连接", "Share connected sources")).font(.headline)
            if !hub.items.contains(where:\.connected) {
                Text(app.t("还没有已连接的来源。可以从下方下载，也可以导入本机文件。","No connected sources. Download below or import a local file."))
                    .font(.callout).foregroundStyle(Aizuri.secondary)
            }
            ForEach(hub.items.filter(\.connected)) { item in
                HStack {
                    ConnectorLogo(id:item.id,size:24)
                    Button(item.title(app.english)){open(item)}.buttonStyle(.plain)
                    if let extra = ExtraSource.info(item.id) {
                        TrustTierBadge(tier: extra.trustTier)
                    } else if let openConn = item.openConnector {
                        OpenConnectorTrustBadge(trust: openConn.trust)
                    } else if item.thirdParty {
                        ThirdPartyMark()
                    }
                    Spacer()
                    if let openConn = item.openConnector,
                       let update = catalogCache.update(for: openConn) {
                        Button(app.t("热更新 v\(update.version)", "Hot update v\(update.version)")) {
                            Task { await stageV2HotUpdate(update) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(downloading || catalogCache.stagingID != nil)
                    }
                    Button(app.t("分享","Share"),systemImage:"square.and.arrow.up"){share=item}
                }.padding(.horizontal,12).frame(height:44).printSurface(Aizuri.field, radius: 7)
            }
            HStack {
                Text(app.t("其他连接器","Other connectors")).font(.headline)
                Spacer()
                let totalCount = items.count + catalogCache.v2Entries.count
                let shownCount = filteredItems.count + filteredV2Entries.count
                if totalCount > 0 {
                    Text(app.t("显示 \(shownCount) / \(totalCount)", "Showing \(shownCount) / \(totalCount)"))
                        .font(.caption).foregroundStyle(Aizuri.secondary)
                }
            }.padding(.top,8)
            SourceWarning()

            // Search bar & trust-tier / category filters
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Aizuri.secondary)
                    TextField(
                        app.t("搜索市场连接器，如 淘宝 / 美团 / 12306 / 小红书 / 地图 / 笔记",
                              "Search catalog (e.g. Taobao, Meituan, 12306, maps, notes)"),
                        text: $searchQuery
                    )
                    .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Aizuri.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .printSurface(Aizuri.field, radius: 8)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterPill(label: app.t("全部", "All"), active: selectedTier == nil) {
                            selectedTier = nil
                        }
                        ForEach(ExtraSource.TrustTier.allCases, id: \.self) { tCase in
                            filterPill(label: tCase.label(app.english), active: selectedTier == tCase) {
                                selectedTier = (selectedTier == tCase) ? nil : tCase
                            }
                        }
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterPill(label: app.t("全部领域", "All categories"), active: selectedCategory == nil) {
                            selectedCategory = nil
                        }
                        ForEach(ExtraSource.CatalogCategory.allCases, id: \.self) { cat in
                            filterPill(label: cat.label(app.english), icon: cat.symbol, active: selectedCategory == cat) {
                                selectedCategory = (selectedCategory == cat) ? nil : cat
                            }
                        }
                    }
                }
            }

            Toggle(app.t("公开目录或下载超时时，允许直连网站重试一次","Allow one direct retry if public catalog or download requests time out"),isOn:$retry).font(.caption)
            if waiting || downloading || catalogCache.stagingID != nil {ProgressView().controlSize(.small)}
            if issue == .catalog {
                Text(app.t("连接器目录暂时不可用，请稍后点「刷新」。","The catalog is temporarily unavailable. Try Refresh again later."))
                    .foregroundStyle(Aizuri.warning)
            } else if issue == .download {
                Text(app.t("下载或校验失败，请刷新目录后重试。","Download or verification failed. Refresh the catalog and try again."))
                    .foregroundStyle(Aizuri.warning)
            }
            if !waiting && (!items.isEmpty || !catalogCache.v2Entries.isEmpty) && filteredItems.isEmpty && filteredV2Entries.isEmpty {
                HStack(spacing: 10) {
                    Text(app.t("没有符合当前筛选条件的连接器。", "No connectors match the current filter."))
                        .font(.callout).foregroundStyle(Aizuri.secondary)
                    Button(app.t("重置筛选", "Reset filters")) {
                        searchQuery = ""
                        selectedTier = nil
                        selectedCategory = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 6)
            }
            if !filteredV2Entries.isEmpty {
                Text(app.t("开放连接器包 (v2 · 一键安装)", "Open Connector Packages (v2 · 1-click install)"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Aizuri.secondary)
                    .padding(.top, 4)
                ForEach(filteredV2Entries) { entry in
                    let installed = hub.items.first(where: { $0.id == OpenConnector.runtimeID(entry.id) })
                    let hasUpdate = installed?.openConnector.map { OpenConnector.compareSemVer($0.manifest.version, entry.version) < 0 } ?? false
                    HStack(spacing: 12) {
                        ConnectorLogo(id: OpenConnector.runtimeID(entry.id), size: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(verbatim: entry.title(app.english)).fontWeight(.medium)
                                Text(verbatim: "v\(entry.version)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(Aizuri.secondary)
                                TrustTierBadge(tier: entry.catalogTier)
                                if let clicks = entry.estimatedClicks {
                                    Text(app.t("⚡ \(clicks) 步", "⚡ \(clicks) step(s)"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Aizuri.jade)
                                }
                            }
                            Text(verbatim: entry.detail(app.english)).font(.callout).foregroundStyle(Aizuri.secondary)
                        }
                        Spacer()
                        if let installed {
                            if hasUpdate && entry.isCompatibleWithCurrentApp() {
                                Button(app.t("热更新 v\(entry.version)", "Hot update v\(entry.version)")) {
                                    Task { await stageV2HotUpdate(entry) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(waiting || downloading || catalogCache.stagingID != nil)
                            }
                            Button(app.t("打开", "Open")) { open(installed) }
                        } else {
                            Button(app.t("一键安装", "1-click install")) {
                                Task { await stageV2HotUpdate(entry) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(waiting || downloading || catalogCache.stagingID != nil || !entry.isCompatibleWithCurrentApp())
                        }
                    }.padding(14).printSurface(Aizuri.field)
                }
            }
            ForEach(filteredItems) { entry in
                HStack(spacing:12) {
                    ConnectorLogo(id:entry.id,size:34)
                    VStack(alignment:.leading,spacing:4) {
                        HStack(spacing: 6) {
                            Text(verbatim:title(entry)).fontWeight(.medium)
                            TrustTierBadge(tier: tier(for: entry))
                            if entry.builtin == nil { ThirdPartyMark() }
                        }
                        Text(verbatim:scope(entry)).font(.callout).foregroundStyle(Aizuri.secondary)
                    }
                    Spacer()
                    if let url = entry.kitURL(in: market) {
                        Link(app.t("指南包","Guide ZIP"),destination:url)
                    }
                    if let saved=hub.items.first(where:{$0.id==entry.installedID}) {
                        Button(app.t("打开","Open")){open(saved)}
                    } else {Button(app.t("下载定义","Get definition")){approval=entry}.disabled(waiting || downloading)}
                }.padding(14).printSurface(Aizuri.field)
            }
        }.sheet(item:$share){item in
            ShareDefinition(item:item, hasKit:items.contains { $0.installedID == item.id && $0.hasKit == true })
        }
        .alert(app.t("下载第三方连接器？","Download third-party connector?"),isPresented:Binding(get:{approval != nil},set:{if !$0{approval=nil}}),presenting:approval){entry in
            Button(app.t("取消","Cancel"),role:.cancel){}
            Button(app.t("下载并导入","Download and import")){
                Task {
                    downloading=true;issue=nil;defer{downloading=false}
                    do {let result=try await entry.download(hub, from: market);open(result)}catch{issue = .download}
                }
            }
        }message:{entry in
            Text(title(entry)+" · "+scope(entry)+"\n"+app.t(
                "仅下载连接器定义和指南，不包含外部工具，也不会授予数据访问权限。",
                "This downloads the definition and guide only. External tools are separate. No data access is granted."))
        }
        .onAppear {
            if !searchBridge.pendingQuery.isEmpty {
                searchQuery = searchBridge.pendingQuery
                searchBridge.pendingQuery = ""
            }
            resolvePendingCatalogDeepLink()
        }
        .onChange(of: searchBridge.pendingQuery) { _, next in
            guard !next.isEmpty else { return }
            searchQuery = next
            selectedTier = nil
            selectedCategory = nil
            searchBridge.pendingQuery = ""
        }
        .onChange(of: deepLink.pendingCatalogID) { _, _ in
            resolvePendingCatalogDeepLink()
        }
        .task{await refresh()}
    }

    private func resolvePendingCatalogDeepLink() {
        guard let cid = deepLink.pendingCatalogID, !cid.isEmpty else { return }
        // 1. If already installed (built-in ExtraSource, v1 hub, or v2 OpenConnector), open directly!
        let openID = OpenConnector.runtimeID(cid)
        if let installed = hub.items.first(where: { $0.id == openID || $0.id == cid || $0.id == "local-hub-" + cid }) {
            deepLink.pendingCatalogID = nil
            open(installed)
            return
        }
        // 2. If v2 catalog entry matches, stage immediately for 1-click install!
        if let v2 = catalogCache.v2Entries.first(where: { $0.id == cid }) {
            deepLink.pendingCatalogID = nil
            Task { await stageV2HotUpdate(v2) }
            return
        }
        // 3. If v1 catalog entry matches, immediately show confirmation alert (zero scrolling)!
        if let v1 = items.first(where: { $0.id == cid }) {
            deepLink.pendingCatalogID = nil
            approval = v1
            return
        }
        // Otherwise wait for refresh() to finish populating items & v2Entries.
    }

    private func stageV2HotUpdate(_ entry: ExchangeV2Entry) async {
        guard !downloading else { return }
        downloading = true
        issue = nil
        defer { downloading = false }
        let ok = await catalogCache.stageV2Package(entry, market: market)
        if !ok {
            issue = .download
        }
    }

    func refresh() async {
        guard !waiting else{return}
        waiting=true;issue=nil;items=[];defer{waiting=false}
        do {
            let packages = try await ExchangePackage.catalog(market: market)
            try Task.checkCancellation()
            items = ExtraSource.availablePackages(packages)
        } catch {
            if !Task.isCancelled { issue = .catalog }
        }
        await catalogCache.refresh(market: market, force: true)
        resolvePendingCatalogDeepLink()
    }
}

struct ExchangeV2Entry: Codable, Identifiable, Sendable {
    let id: String
    let version: String
    let sha256: String
    var signature: String?
    var name: String?
    var nameEn: String?
    var scope: String?
    var scopeEn: String?
    var format: String?
    var runtime: String?
    var trustTier: String?
    var category: String?
    var author: String?
    var hasOddotPkg: Bool?
    var hasQuickHtml: Bool?
    var packagePath: String?
    var estimatedClicks: Int?
    var minAppVersion: String?

    private enum CodingKeys: String, CodingKey {
        case id, version, sha256, signature, name, scope, format, runtime, category, author
        case nameEn = "nameEn", nameEnSnake = "name_en"
        case scopeEn = "scopeEn", scopeEnSnake = "scope_en"
        case trustTier = "trust_tier", trustTierCamel = "trustTier"
        case hasOddotPkg = "hasOddotPkg", hasOddotPkgSnake = "has_oddot_pkg"
        case hasQuickHtml = "hasQuickHtml", hasQuickHtmlSnake = "has_quick_html"
        case packagePath = "package", packagePathCamel = "packagePath"
        case estimatedClicks = "estimatedClicks", estimatedClicksSnake = "estimated_clicks"
        case minAppVersion = "min_app_version", minAppVersionCamel = "minAppVersion"
        case hotUpdate = "hot_update", hotUpdateCamel = "hotUpdate"
    }

    init(
        id: String,
        version: String,
        sha256: String,
        signature: String? = nil,
        name: String? = nil,
        nameEn: String? = nil,
        scope: String? = nil,
        scopeEn: String? = nil,
        format: String? = OpenConnector.format,
        runtime: String? = nil,
        trustTier: String? = nil,
        category: String? = nil,
        author: String? = nil,
        hasOddotPkg: Bool? = true,
        hasQuickHtml: Bool? = nil,
        packagePath: String? = nil,
        estimatedClicks: Int? = nil,
        minAppVersion: String? = nil
    ) {
        self.id = id
        self.version = version
        self.sha256 = sha256
        self.signature = signature
        self.name = name
        self.nameEn = nameEn
        self.scope = scope
        self.scopeEn = scopeEn
        self.format = format
        self.runtime = runtime
        self.trustTier = trustTier
        self.category = category
        self.author = author
        self.hasOddotPkg = hasOddotPkg
        self.hasQuickHtml = hasQuickHtml
        self.packagePath = packagePath
        self.estimatedClicks = estimatedClicks
        self.minAppVersion = minAppVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = try c.decode(String.self, forKey: .version)
        sha256 = try c.decode(String.self, forKey: .sha256)
        signature = try c.decodeIfPresent(String.self, forKey: .signature)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        nameEn = try c.decodeIfPresent(String.self, forKey: .nameEn)
            ?? c.decodeIfPresent(String.self, forKey: .nameEnSnake)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        scopeEn = try c.decodeIfPresent(String.self, forKey: .scopeEn)
            ?? c.decodeIfPresent(String.self, forKey: .scopeEnSnake)
        format = try c.decodeIfPresent(String.self, forKey: .format)
        runtime = try c.decodeIfPresent(String.self, forKey: .runtime)
        trustTier = try c.decodeIfPresent(String.self, forKey: .trustTier)
            ?? c.decodeIfPresent(String.self, forKey: .trustTierCamel)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        hasOddotPkg = try c.decodeIfPresent(Bool.self, forKey: .hasOddotPkg)
            ?? c.decodeIfPresent(Bool.self, forKey: .hasOddotPkgSnake)
        hasQuickHtml = try c.decodeIfPresent(Bool.self, forKey: .hasQuickHtml)
            ?? c.decodeIfPresent(Bool.self, forKey: .hasQuickHtmlSnake)
        packagePath = try c.decodeIfPresent(String.self, forKey: .packagePathCamel)
            ?? c.decodeIfPresent(String.self, forKey: .packagePath)
        estimatedClicks = try c.decodeIfPresent(Int.self, forKey: .estimatedClicks)
            ?? c.decodeIfPresent(Int.self, forKey: .estimatedClicksSnake)
        let nestedHU = (try? c.decodeIfPresent(OpenConnectorManifest.HotUpdateConfig.self, forKey: .hotUpdate))
            ?? (try? c.decodeIfPresent(OpenConnectorManifest.HotUpdateConfig.self, forKey: .hotUpdateCamel))
        minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion)
            ?? c.decodeIfPresent(String.self, forKey: .minAppVersionCamel)
            ?? nestedHU?.minAppVersion
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(version, forKey: .version)
        try c.encode(sha256, forKey: .sha256)
        try c.encodeIfPresent(signature, forKey: .signature)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(nameEn, forKey: .nameEn)
        try c.encodeIfPresent(scope, forKey: .scope)
        try c.encodeIfPresent(scopeEn, forKey: .scopeEn)
        try c.encodeIfPresent(format, forKey: .format)
        try c.encodeIfPresent(runtime, forKey: .runtime)
        try c.encodeIfPresent(trustTier, forKey: .trustTier)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(hasOddotPkg, forKey: .hasOddotPkg)
        try c.encodeIfPresent(hasQuickHtml, forKey: .hasQuickHtml)
        try c.encodeIfPresent(packagePath, forKey: .packagePathCamel)
        try c.encodeIfPresent(estimatedClicks, forKey: .estimatedClicks)
        try c.encodeIfPresent(minAppVersion, forKey: .minAppVersion)
    }

    var isV2Package: Bool {
        if let format {
            guard format == OpenConnector.format else { return false }
            return hasOddotPkg == true
        }
        guard hasOddotPkg != false else { return false }
        let rel = packagePath ?? "packages/\(id).oddotpkg"
        return rel.hasSuffix(".oddotpkg")
    }

    func title(_ english: Bool) -> String {
        if english { return nameEn ?? name ?? id }
        return name ?? nameEn ?? id
    }

    func detail(_ english: Bool) -> String {
        if english { return scopeEn ?? scope ?? "" }
        return scope ?? scopeEn ?? ""
    }

    var catalogTier: ExtraSource.TrustTier {
        switch (trustTier ?? "").lowercased() {
        case "official": return .official
        case "localoffline", "local_offline": return .localOffline
        default: return .community
        }
    }

    var catalogCategory: ExtraSource.CatalogCategory? {
        guard let category else { return nil }
        return ExtraSource.CatalogCategory(rawValue: category)
    }

    func isCompatibleWithCurrentApp(currentVersion: String = OpenConnector.currentAppVersion) -> Bool {
        guard let minVer = minAppVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !minVer.isEmpty else {
            return true
        }
        return OpenConnector.compareSemVer(currentVersion, minVer) >= 0
    }

    var valid: Bool {
        OpenConnector.isValidSlug(id)
            && !version.isEmpty && version.count <= 32
            && sha256.range(of: #"^[0-9a-f]{64}\z"#, options: .regularExpression) != nil
    }

    func packageURL(in market: ConnectorMarket) throws -> URL {
        let rel = packagePath ?? "packages/\(id).oddotpkg"
        return try market.endpoint(rel, submitting: false)
    }

    static func decodeIndex(_ data: Data) throws -> [Self] {
        if let list = try? JSONDecoder().decode([Self].self, from: data) {
            return list.filter(\.valid)
        }
        struct Wrapper: Decodable { let connectors: [ExchangeV2Entry] }
        let wrapped = try JSONDecoder().decode(Wrapper.self, from: data)
        return wrapped.connectors.filter(\.valid)
    }
}

struct ShareDefinition:View {
    @EnvironmentObject private var app:OddotStore
    @Environment(\.dismiss) private var dismiss
    let item:ConnectorInfo
    let hasKit:Bool
    @State private var name=""
    @State private var scope=""
    @State private var guide=""
    @State private var consent=false
    @State private var status=""
    @State private var sending=false
    @State private var direct=false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {Text(app.t("分享连接器","Share connector")).font(.title2.bold());ThirdPartyMark();Spacer()
                Button(app.t("关闭","Close")){dismiss()}}
            if hasKit, let url=ExchangePackage.shareURL(for:item.id) {
                ShareLink(item:url) {
                    Label(app.t("分享目录中的完整包","Share the kit from the directory"),systemImage:"link")
                }
                Divider()
            }
            Text(app.t("只发布可复用的 JSON 快照模板。请填写首次接入步骤。以下三项文字会提交至 syhy.work 审核，不会上传绑定、凭证或同步记录。",
                "Publish a JSON snapshot template. Only the three public fields below go to syhy.work for review. Bindings, credentials and records stay local.")).font(.callout)
            TextField(app.t("名称","Name"),text:$name).insetField()
            TextField(app.t("读取范围","Scope"),text:$scope).insetField()
            if let local=item.local {
                Button(app.t("填入原接入说明，提交前请检查隐私","Use original instructions and check privacy before sharing")) {
                    guide=local.guide
                    consent=false
                }
            }
            TextEditor(text:$guide).scrollContentBackground(.hidden).padding(6).frame(height:140)
                .printSurface(Aizuri.well, radius: Aizuri.smallRadius)
            .onChange(of:[name,scope,guide]) { _,_ in consent=false }
            Toggle(app.t("本次直连 syhy.work 提交，跳过系统代理","Submit directly to syhy.work without the system proxy this time"),isOn:$direct).disabled(sending)
            Toggle(app.t("确认可以公开以上内容，已去除私密信息。","I removed private details and authorize publication."),isOn:$consent)
            HStack{Text(status).font(.caption);Spacer()
                Button(app.t("提交审核","Submit for review")){
                    Task{
                        sending=true; defer{sending=false}
                        do {
                            let data=try JSONSerialization.data(withJSONObject:["name":name,"scope":scope,"guide":guide])
                            let reply=try await ExchangePackage.request("share",post:data,directSubmission:direct)
                            guard let ticket=(try JSONSerialization.jsonObject(with:reply) as? [String:String])?["ticket"] else{throw LocalConnector.Problem.invalid}
                            status=app.t("已提交 · ","Submitted · ")+ticket;consent=false;direct=false
                        }catch{status=app.t("未提交，请检查敏感信息、字数或网络。","Check for sensitive text, length or connection issues.")}
                    }
                }.buttonStyle(.borderedProminent).disabled(!consent || sending || name.isEmpty || scope.isEmpty || guide.isEmpty || guide.count>4000)
            }
        }.padding(24).frame(width:530).sheetTint(Aizuri.jade).onAppear{
            name=String((item.title(app.english)+(item.local == nil ? app.t(" · 快照"," · Snapshot"):"")).prefix(50))
            scope=item.scope(app.english)
            guide=app.t("在来源应用中将获授权的内容导出为 JSON。文件顶层使用 records 数组，每条记录包含 title 和 summary 两项文字。在奇异点的详情页选择该文件并同步。","Export authorized data as a JSON records array with title and summary strings. Select the file in Oddot and sync.")
        }
    }
}
