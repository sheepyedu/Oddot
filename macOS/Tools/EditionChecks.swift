import Foundation
import SQLite3

/// Run in a temporary profile. Only synthetic status files, public fixture
/// definitions and local SQLite metadata are needed to exercise both catalogs.
@main @MainActor enum EditionChecks {
    static func main() async throws {
        let edition = CommandLine.arguments[1]
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let source = URL(fileURLWithPath: "../editions/\(edition).json")
        let manifest = try JSONDecoder().decode(OddotEdition.Catalog.self, from: Data(contentsOf: source))
        try checkIsolation(edition, manifest: manifest, fixtures: fixtures)
        let builtins = manifest.builtInConnectorIDs
        let extras = manifest.extraSourceIDs
        precondition(OddotEdition.current.rawValue == edition && manifest.id == edition)
        precondition(OddotEdition.isCodex == (edition == "codex") && OddotEdition.isDeepSeek == (edition == "deepseek"))
        // Application names follow the installed edition, even after a language change.
        let name = edition == "codex" ? "Oddot" : "奇异点"
        precondition(OddotEdition.displayName == name)
        for english in [false, true] {
            precondition(SectionID.oddot.title(english) == name)
            precondition(TimelineEvent.source(ProfileMigration.previousName.lowercased(), english) == name)
            let guide = ExtraSource.catalogGuide("在 Oddot 中打开 Oddot Weather",
                agent: "Open Oddot Weather in Oddot", english: english)
            let zh = edition == "codex" ? "在 Oddot 中打开 Oddot Weather" : "在奇异点中打开 Oddot Weather"
            precondition(guide == (english ? "Open Oddot Weather in \(name)" : zh))
        }
        precondition(!OddotEdition.usesFullCatalog)
        precondition(manifest.supportsWeChatImport == OddotEdition.isDeepSeek)
        precondition(OddotEdition.current.supportsWeChatImport == manifest.supportsWeChatImport)
        precondition(ConnectorImport.fileExtensions.contains("zip") == manifest.supportsWeChatImport)
        precondition(ConnectorInfo.catalog.map(\.id) == builtins)
        precondition(ExtraSource.available.map(\.id) == extras)
        precondition(Set(builtins).count == builtins.count && Set(extras).count == extras.count)
        precondition(ConnectorInfo.managedSources == Set(ConnectorInfo.allCatalog.map(\.id)))
        // The complete registry is shared, while each product ships its own ordered subset.
        let otherEdition = edition == "codex" ? "deepseek" : "codex"
        let otherURL = source.deletingLastPathComponent().appendingPathComponent(otherEdition + ".json")
        let other = try JSONDecoder().decode(OddotEdition.Catalog.self, from: Data(contentsOf: otherURL))
        precondition(ConnectorInfo.allCatalog.count == ConnectorInfo.managedSources.count)
        precondition(ExtraSource.all.count == ExtraSource.ids.count)
        precondition(ConnectorInfo.managedSources == Set(builtins).union(other.builtInConnectorIDs))
        precondition(ExtraSource.ids == Set(extras).union(other.extraSourceIDs))
        print("PASS \(edition): \(builtins.count) built-ins, \(extras.count) extras in manifest order, WeChat import \(manifest.supportsWeChatImport)")

        let fm = FileManager.default
        let suite = "local.oddot.edition-check." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = OddotEdition.appSupportURL
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        func write(_ data: Data, _ relative: String) throws {
            let url = root.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let hub = ConnectorHub(defaults: defaults, root: root)
        precondition(hub.items.map(\.id) == builtins)
        await hub.refreshAndWait()
        let native = extras.filter { ExtraSource.info($0)?.thirdParty == false }
        precondition(hub.items.map(\.id) == builtins + native)
        precondition(hub.items.allSatisfy { $0.group == .available })

        let community = "community-" + String(repeating: "a", count: 24)
        let entries = ([community] + ExtraSource.downloads.reversed().map(\.id)).map {
            ExchangePackage(id: $0, name: $0, scope: "fixture", sha256: String(repeating: "0", count: 64))
        }
        let verified = try ExchangePackage.index(JSONEncoder().encode(entries))
        let downloads = extras.filter { ExtraSource.info($0)?.thirdParty == true }
        precondition(ExtraSource.availablePackages(verified).map(\.id) == downloads + [community])
        let invalid = try JSONEncoder().encode(entries + [entries[0]])
        precondition((try? ExchangePackage.index(invalid)) == nil)
        for source in ExtraSource.downloads {
            let file = fixtures.appendingPathComponent("definitions/\(source.id).json")
            let data = try Data(contentsOf: file)
            precondition(ExchangePackage.trusted(data, for: source, signature: nil))
            let allowed = downloads.contains(source.id)
            precondition(((try? ConnectorImport.parseImport(file)) != nil) == allowed)
            if allowed {
                try ExchangePackage.install(data, source: source, root: root)
            } else {
                precondition((try? ExchangePackage.install(data, source: source, root: root)) == nil)
                precondition(!fm.fileExists(atPath: source.location(root).path))
                try write(data, "\(source.id)/definition.json") // Old install, not yet connected.
            }
        }
        await hub.refreshAndWait()
        precondition(hub.items.map(\.id) == builtins + extras)
        print("PASS \(edition): validated index, community guides, manual imports, install guards and fresh hub order")

        let archive = fixtures.appendingPathComponent("Oddot-WeChat.zip")
        let package = try WeChatPackage(archive)
        precondition(((try? ConnectorImport.parseImport(archive)) != nil) == manifest.supportsWeChatImport)
        if manifest.supportsWeChatImport {
            try hub.importWeChat(package)
            await hub.refreshAndWait()
            precondition(hub.items.contains { $0.id == "wechat" && !$0.selected && !$0.connected })
        } else {
            precondition((try? hub.importWeChat(package)) == nil)
            precondition(!fm.fileExists(atPath: WeChatPackage.path(root).path))
            try write(Data(#"{"last_ok":1700000000,"sessions":2,"messages":5}"#.utf8), "wechat/status.json")
            await hub.refreshAndWait()
            precondition(hub.items.contains { $0.readOnlyArchive && $0.id == "wechat" && $0.wechatPackage == nil })
            try package.install(root: root)
            defaults.set(package.digest, forKey: "oddot.connector.wechat.package.v1")
            await hub.refreshAndWait()
            hub.setSelected("wechat", true)
            precondition(hub.items.contains { $0.id == "wechat" && $0.connected && $0.readOnlyArchive &&
                !$0.selected && !$0.timed && !$0.dreamEnabled && $0.wechatPackage?.digest == package.digest })
            precondition((try? hub.removeWeChat()) == nil && !hub.setTiming("wechat", ConnectorTiming()))
            let retained = try WeChatPackage(WeChatPackage.path(root))
            precondition(retained.digest == package.digest)
        }

        // Populate every omitted provider with its actual receipt format. A secondary
        // account must survive on its own, without unlocking a fresh account tile.
        let omitted = ConnectorInfo.managedSources.subtracting(builtins)
        let extraOmitted = ExtraSource.ids.subtracting(extras)
        if OddotEdition.isDeepSeek {
            try write(Data("{}".utf8), "whatsapp/settings.json")
            try write(Data(#"{"account":"fixture","archive_at":1700000000}"#.utf8), "x/settings.json")
            try write(Data(), "x/events.sqlite3")
            try write(Data(String(repeating: "a", count: 32).utf8), "Accounts/account-gmail-2/connectors/connections/gmail:default.ref")
            await hub.refreshAndWait()
            precondition(hub.items.contains { $0.id == "account-gmail-2" && $0.connected })
            precondition(!hub.items.contains { $0.id == "gmail" })
            precondition(ConnectorAccount("account-gmail-2")?.info?.provider == "gmail")
        }
        let db = root.appendingPathComponent("connectors/records.sqlite3")
        try fm.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeReceipts(db, providers: omitted.intersection(["gmail", "zoom", "tencent-meeting"]))
        for id in extraOmitted {
            let receipt = ExtraSource.Receipt(scope: "fixture", count: 1, date: Date())
            try write(try JSONEncoder().encode(receipt), "\(id)/receipt.json")
            try write(Data("synthetic".utf8), "\(id)/snapshot.sqlite3")
        }
        await hub.refreshAndWait()
        precondition(Set(hub.items.map(\.id)).count == hub.items.count)
        precondition(Set(hub.members.map(\.provider)) == ConnectorInfo.managedSources)
        for id in omitted.union(extraOmitted) {
            precondition(hub.items.contains { $0.id == id && $0.connected && $0.group != .available }, id)
        }
        precondition(!hub.items.contains { omitted.contains($0.provider) && !$0.connected })
        precondition(hub.items.filter { $0.group == .available && $0.id != "wechat" }.map(\.id) == builtins + extras)
        // A migrated snapshot alone may display its receipt, never access data.
        for id in extraOmitted where ExtraSource.info(id)?.thirdParty == true {
            try fm.removeItem(at: root.appendingPathComponent("\(id)/definition.json"))
            await hub.refreshAndWait()
            precondition(hub.items.contains { $0.id == id && $0.readOnlyArchive && $0.connected && !$0.enabled })
            let snapshot = try Data(contentsOf: root.appendingPathComponent("\(id)/snapshot.sqlite3"))
            precondition(snapshot == Data("synthetic".utf8))
        }
        print("PASS \(edition): \(omitted.count) legacy built-ins, \(extraOmitted.count) extra sources, package and receipt safety")
    }

    private static func checkIsolation(_ edition: String, manifest: OddotEdition.Catalog, fixtures: URL) throws {
        let ids = [OddotEdition.bundleID, OddotEdition.appSupportDirectoryName, OddotEdition.releasesDirectoryName,
                   OddotEdition.keychainPrefix, OddotEdition.launchdPrefix, OddotEdition.mcpMemoryServerName,
                   OddotEdition.mcpDreamServerName, OddotEdition.mcpPeerPrefix, OddotEdition.tempDirPrefix]
        let codex = ["local.oddot.desktop", "Oddot", "Oddot-Releases", "local.oddot", "local.oddot",
                     "oddot_memory", "oddot_dream", "oddot_peer_", "Oddot"]
        let deepseek = ["local.oddot.desktop.deepseek", "Oddot-DeepSeek", "Oddot-DeepSeek-Releases",
                        "local.oddot.deepseek", "local.oddot.deepseek", "oddot_ds_memory", "oddot_ds_dream",
                        "oddot_ds_peer_", "Oddot-DS"]
        precondition(ids == (edition == "codex" ? codex : deepseek))
        precondition(zip(ids, edition == "codex" ? deepseek : codex).allSatisfy { $0 != $1 })
        precondition(manifest.bundleID == ids[0])
        let home = fixtures.appendingPathComponent(edition + "/home", isDirectory: true)
        let expected = home.appendingPathComponent("Library/Application Support/" + ids[1], isDirectory: true)
        precondition(OddotEdition.appSupportURL.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path)
        precondition(ConnectorBridge.home == OddotEdition.appSupportURL)
        let environment = ["ODDOT_DATA_HOME": ConnectorBridge.home.path, "ODDOT_BUNDLE_ID": ids[0],
                           "ODDOT_KEYCHAIN_PREFIX": ids[3], "ODDOT_LAUNCHD_PREFIX": ids[4]]
        precondition(OddotEdition.connectorEnvironment == environment)
        let child = try ExtraSource.execute("/usr/bin/env", [])
        let values = Set(String(decoding: child, as: UTF8.self).components(separatedBy: "\n"))
        for (name, value) in environment { precondition(values.contains(name + "=" + value)) }
        for prefix in [codex[4], deepseek[4]] {
            let job: [String: Any] = ["Label": prefix + ".connector.sync",
                                      "ProgramArguments": [ConnectorInfo.helper.appendingPathComponent("Contents/MacOS/Oddot").path,
                                                           "--connector", "timed", "messages"]]
            let file = home.appendingPathComponent("job.plist")
            try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0).write(to: file)
            precondition(ConnectorBridge.unifiedSchedule(file) == (prefix == ids[4] ? ["messages"] : []))
        }
        print("PASS \(edition): isolated bundle, data, releases, Keychain, launchd, MCP, temp and child environment")
    }

    private static func makeReceipts(_ file: URL, providers: Set<String>) throws {
        var db: OpaquePointer?
        defer { if let db { sqlite3_close(db) } }
        guard sqlite3_open(file.path, &db) == SQLITE_OK,
              sqlite3_exec(db, "CREATE TABLE state (source TEXT, last_ok INTEGER, last_error TEXT, account TEXT)", nil, nil, nil) == SQLITE_OK
        else { throw CocoaError(.fileWriteUnknown) }
        for provider in providers {
            let statement = "INSERT INTO state VALUES ('\(provider):default', 1700000000, NULL, 'fixture')"
            precondition(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
        }
    }
}
