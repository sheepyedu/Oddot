import AppKit
import Combine
import SwiftUI
import SQLite3

@main struct ConnectorChecks {
    static func checkRemoteCodex(root: URL) throws {
        let database = root.appendingPathComponent("codex-remote/store.sqlite3")
        let settings = root.appendingPathComponent("remote/hosts-v1.json")
        for file in [database, settings] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let old = UUID().uuidString, current = UUID().uuidString, legacy = UUID().uuidString
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        precondition(sqlite3_open(database.path, &db) == SQLITE_OK)
        func execute(_ sql: String) {
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        func inspect() -> ConnectorInfo {
            ConnectorBridge.inspect(root: root, providerOnly: "codex-remote").first!
        }
        execute("""
            CREATE TABLE servers(server_id TEXT PRIMARY KEY, enabled INTEGER, last_ok TEXT, last_error TEXT,
                                 codex_dir TEXT, resolved_dir TEXT);
            INSERT INTO servers VALUES('\(legacy)',1,'1900000000','no_source','/legacy',NULL);
            """)
        // A CLI-only installation can predate both desktop settings and desktop_hosts.
        precondition(inspect().issue)
        execute("""
            CREATE TABLE desktop_hosts(server_id TEXT PRIMARY KEY, account TEXT);
            INSERT INTO desktop_hosts VALUES('\(old)',NULL),('\(current)',NULL);
            INSERT INTO servers VALUES('\(old)',1,NULL,'no_source','/old',NULL),
                                      ('\(current)',1,'1700000000',NULL,'/current','/resolved');
            """)
        precondition(Array(inspect().remoteCodexServers.keys) == [legacy])
        var host = RemoteServerProfile(id: current, label: "Fixture", hostname: "fixture.invalid",
                                       codexDataDir: "/current", syncRemoteCodex: true)
        func save(_ profiles: [RemoteServerProfile]) throws {
            try JSONEncoder().encode(profiles).write(to: settings, options: .atomic)
        }
        try save([host])
        let card = inspect()
        precondition(card.connected && !card.issue && card.lastSync == Date(timeIntervalSince1970: 1700000000))
        precondition(Array(card.remoteCodexServers.keys) == [current] && card.enScope.contains("1 server"))
        execute("UPDATE servers SET last_error='host_offline' WHERE server_id='\(current)'")
        precondition(inspect().issue)
        host.codexDataDir = "/changed"
        try save([host])
        let changed = inspect()
        precondition(!changed.issue && changed.lastSync == nil && changed.remoteCodexServers[current]?.directory == "/current")
        precondition(changed.currentRemoteCodexServers.isEmpty)
        host.codexDataDir = "/current"
        host.sshEnabled = false
        try save([host])
        precondition(!inspect().issue)
        host.sshEnabled = true
        host.syncRemoteCodex = false
        try save([host])
        precondition(inspect().currentRemoteCodexServers.isEmpty)
        try save([])
        let empty = inspect()
        precondition(!empty.connected && !empty.issue && empty.remoteCodexServers.isEmpty)
        try Data("invalid".utf8).write(to: settings)
        let invalid = inspect()
        precondition(invalid.issue && invalid.remoteCodexServers.isEmpty)
        precondition(ConnectorBridge.rows(database, "SELECT count(*) FROM servers") == [["3"]])
        print("PASS remote Codex status follows saved hosts without deleting cached receipts")
    }

    @MainActor static func checkMedia(root: URL, defaults: UserDefaults) async throws {
        let fm = FileManager.default
        let folder = root.appendingPathComponent("oddot")
        let file = folder.appendingPathComponent("multimodal.json")
        let database = folder.appendingPathComponent("media-queue-v1.sqlite3")
        let slot = "account-feishu-2"
        let legacy = "feishu@2"
        let partial = root.appendingPathComponent("partial")
        let partialPacks = partial.appendingPathComponent("oddot/media-v1")
        try fm.createDirectory(at: partialPacks, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "../connectors/open-platform/media/ocr.json"), to: partialPacks.appendingPathComponent("ocr.json"))
        precondition((try? MultimodalConfigStore.enableReady([], for: slot, root: partial)) == nil)
        precondition((try? MultimodalConfigStore.enableReady([.document], for: slot, root: partial)) == nil)
        precondition((try? MultimodalConfigStore.enableReady([.ocr], for: "wechat", root: partial)) == nil)
        precondition(!MultimodalConfigStore.isEnabled(slot, root: partial))
        try MultimodalConfigStore.enableReady([.ocr], for: legacy, root: partial)
        try fm.copyItem(at: URL(fileURLWithPath: "../connectors/open-platform/media/document.json"), to: partialPacks.appendingPathComponent("document.json"))
        precondition(MultimodalConfigStore.approvedPacks(slot, root: partial) == [.ocr])
        precondition(MultimodalConfigStore.approvedPacks("feishu", root: partial).isEmpty)
        try MultimodalConfigStore.setEnabled(false, for: legacy, root: partial)
        precondition(MultimodalConfigStore.approvedPacks(slot, root: partial).isEmpty)
        print("PASS explicit partial Feishu consent, no inherited or newly installed packs")

        let center = NotificationCenter.default
        var tokens = Set<AnyCancellable>()
        defer { tokens.removeAll() }
        var kicks = 0, changes = [String](), cleared = [String]()
        center.publisher(for: Notification.Name("oddot.mediaQueue.kick")).sink { _ in kicks += 1 }.store(in: &tokens)
        center.publisher(for: Notification.Name("oddot.multimodal.changed")).sink { note in
            let id = note.userInfo!["source"] as! String
            let enabled = note.userInfo!["enabled"] as! Bool
            precondition(enabled == MultimodalConfigStore.isEnabled(id, root: root))
            changes.append(id)
        }.store(in: &tokens)
        center.publisher(for: Notification.Name("oddot.mediaQueue.clearSource")).sink { note in
            cleared.append(note.userInfo!["source"] as! String)
        }.store(in: &tokens)

        precondition(!MultimodalConfigStore.isEnabled(slot, root: root))
        precondition(!fm.fileExists(atPath: folder.path))
        try MultimodalConfigStore.setEnabled(true, for: slot, root: root)
        let directoryMode = try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        let fileMode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        precondition(directoryMode == 0o700 && fileMode == 0o600)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        precondition(json["version"] as? Int == 1)
        precondition(json["sources"] as? [String: Bool] == [
            "feishu": false, "wechat": false, "wechat-export": false, "feishu-workspace": false, slot: true,
        ])
        try MultimodalConfigStore.setEnabled(true, for: "wechat-export", root: root)
        try MultimodalConfigStore.setEnabled(false, for: slot, root: root)
        precondition(!MultimodalConfigStore.isEnabled(slot, root: root))
        precondition(MultimodalConfigStore.isEnabled("wechat-export", root: root))
        precondition(changes == [slot, "wechat-export", slot] && kicks == 2 && cleared.isEmpty)
        precondition(MultimodalConfigStore.canonicalID(legacy) == slot && MultimodalConfigStore.supports(slot))
        for id in ["feishu@1", "feishu@0", "feishu@02", "feishu@-2", "account-feishu-1", "account-github-2"] {
            precondition(!MultimodalConfigStore.supports(id))
        }
        func writeSources(_ sources: [String: Bool]) throws {
            let data = try JSONSerialization.data(withJSONObject: ["version": 1, "sources": sources])
            try data.write(to: file)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        func readSources() throws -> [String: Bool] {
            let document = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            return document["sources"] as! [String: Bool]
        }
        try writeSources(["feishu": true, "wechat-export": true])
        precondition(!MultimodalConfigStore.isEnabled(legacy, root: root) && !MultimodalConfigStore.isEnabled(slot, root: root))
        try writeSources(["feishu": false, legacy: true, "wechat-export": true])
        precondition(MultimodalConfigStore.isEnabled(slot, root: root))
        try MultimodalConfigStore.setEnabled(false, for: legacy, root: root)
        let normalized = try readSources()
        precondition(normalized[slot] == false && normalized[legacy] == nil && changes.last == slot)
        try writeSources(["feishu": true, slot: false, legacy: true, "wechat-export": true])
        precondition(!MultimodalConfigStore.isEnabled(legacy, root: root))
        try MultimodalConfigStore.setEnabled(true, for: legacy, root: root)
        let migrated = try readSources()
        precondition(migrated[slot] == true && migrated[legacy] == nil && migrated["feishu"] == true)
        try MultimodalConfigStore.setEnabled(false, for: slot, root: root)
        precondition(!MultimodalConfigStore.isEnabled(legacy, root: root) && kicks == 3)

        func reject(_ path: URL) {
            precondition(!MultimodalConfigStore.isEnabled("wechat-export", root: path))
            precondition((try? MultimodalConfigStore.setEnabled(true, for: "wechat", root: path)) == nil)
        }
        let real = root.appendingPathComponent("original.json")
        let bytes = try Data(contentsOf: file)
        try fm.moveItem(at: file, to: real)
        try fm.createSymbolicLink(at: file, withDestinationURL: real)
        reject(root)
        let unchanged = try Data(contentsOf: real)
        precondition(bytes == unchanged && kicks == 3)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("missing"))
        reject(root)
        try fm.removeItem(at: file)
        try fm.moveItem(at: real, to: file)
        let alias = root.appendingPathComponent("alias")
        try fm.createDirectory(at: alias, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias.appendingPathComponent("oddot"), withDestinationURL: folder)
        reject(alias)
        print("PASS multimodal config schema, account isolation, permissions, symlink rejection and enable/disable notifications")

        func waitUntil(_ predicate: () -> Bool) async throws {
            for _ in 0..<250 {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("media update timed out")
        }
        let empty = Dictionary(uniqueKeysWithValues: MediaPack.allCases.map { ($0, PackQueueStats()) })
        precondition(MediaQueueObserver.read(root: root) == empty && !fm.fileExists(atPath: database.path))
        var db: OpaquePointer?
        precondition(sqlite3_open(database.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        precondition(MediaQueueObserver.read(root: root) == empty)
        let jobs = """
            CREATE TABLE jobs(pack TEXT, status TEXT);
            INSERT INTO jobs VALUES ('ocr','pending'),('ocr','pending'),('ocr','processing'),('frames','done'),
              ('document','failed'),('transcribe','pending'),('unknown','pending'),('ocr','skipped'),('ocr','denied');
            """
        precondition(sqlite3_exec(db, jobs, nil, nil, nil) == SQLITE_OK)
        let queue = MediaQueueObserver(root: root)
        queue.refresh(root: root)
        try await waitUntil { queue.totalPending == 3 }
        precondition(queue.stats[.ocr] == PackQueueStats(pending: 2, processing: 1, denied: 1, skipped: 1))
        precondition(queue.stats[.frames]?.done == 1 && queue.stats[.document]?.failed == 1)
        precondition(sqlite3_exec(db, "UPDATE jobs SET status='done' WHERE pack='ocr'", nil, nil, nil) == SQLITE_OK)
        center.post(name: Notification.Name("oddot.mediaQueue.updated"), object: nil)
        try await waitUntil { queue.totalPending == 1 && queue.stats[.ocr]?.done == 5 }
        let rootLink = root.appendingPathComponent("linked-profile")
        try fm.createSymbolicLink(at: rootLink, withDestinationURL: root)
        precondition(MediaQueueObserver.read(root: rootLink) == empty && MediaQueueObserver.read(root: alias) == empty)
        let dbLink = root.appendingPathComponent("linked-db")
        try fm.createDirectory(at: dbLink.appendingPathComponent("oddot"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: dbLink.appendingPathComponent("oddot/media-queue-v1.sqlite3"), withDestinationURL: database)
        precondition(MediaQueueObserver.read(root: dbLink) == empty)
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = URL(fileURLWithPath: database.path + suffix)
            try fm.createSymbolicLink(at: sidecar, withDestinationURL: root.appendingPathComponent("nonexistent"))
            precondition(MediaQueueObserver.read(root: root) == empty)
            try fm.removeItem(at: sidecar)
        }
        precondition(MediaQueueObserver.read(root: root)[.transcribe]?.pending == 1)
        precondition(sqlite3_exec(db, "PRAGMA journal_mode=WAL; INSERT INTO jobs VALUES ('frames', 'pending')",
                                  nil, nil, nil) == SQLITE_OK)
        precondition(MediaQueueObserver.read(root: root)[.frames]?.pending == 1)
        print("PASS queue counts and notifications, missing DB/table, linked root, directory, database and sidecars")

        // All installation and consent fixtures use this hub's disposable root.
        let packs = folder.appendingPathComponent("media-v1")
        try fm.createDirectory(at: packs, withIntermediateDirectories: true)
        func path(_ pack: MediaPack) -> URL { packs.appendingPathComponent(pack.rawValue + ".json") }
        func install(_ pack: MediaPack) throws {
            let fixture = URL(fileURLWithPath: "../connectors/open-platform/media/\(pack.rawValue).json")
            try fm.copyItem(at: fixture, to: path(pack))
        }
        var attempted = [MediaPack]()
        var failSpeech = true
        var failAfterWrite = false
        var pause: CheckedContinuation<Void, Never>?
        var suspendInstall = false
        let bridge = MediaNavigationBridge(root: root) { pack in
            attempted.append(pack)
            if pack == .transcribe && failSpeech { throw URLError(.timedOut) }
            try install(pack)
            if suspendInstall { await withCheckedContinuation { pause = $0 } }
            if failAfterWrite { throw CocoaError(.fileWriteUnknown) }
        }
        var enabled = [String]()
        func request(_ source: String) -> UUID {
            precondition(bridge.requestDownload(MediaPack.allCases, for: source))
            let token = bridge.pendingRequestID!
            precondition(!bridge.requestDownload([.ocr], for: "wechat"))
            bridge.consumeRequest { enabled.append($0) }
            return token
        }
        func noConsent() {
            precondition(bridge.pendingRequestID == nil && bridge.pendingAutoDownload.isEmpty && bridge.pendingEnableSource == nil)
            precondition(enabled.isEmpty && !MultimodalConfigStore.isEnabled(slot, root: root))
            precondition(kicks == 3)
        }
        let first = request(legacy)
        try await waitUntil { bridge.busy == nil }
        precondition(attempted == [.ocr, .frames, .transcribe] && bridge.ready.count == 2)
        precondition(bridge.result == .downloadFailed(.transcribe) && bridge.outcomes[.transcribe] == .failed)
        noConsent()
        failSpeech = false
        bridge.download(MediaPack.allCases)
        try await waitUntil { bridge.busy == nil }
        precondition(attempted.suffix(2) == [.transcribe, .document] && bridge.ready.count == 4)
        noConsent()

        // A prepare error is authoritative even if the file became valid before it threw.
        bridge.disable(.ocr)
        failAfterWrite = true
        let second = request(slot)
        try await waitUntil { bridge.busy == nil }
        precondition(first != second && bridge.ready.count == 4 && bridge.result == .downloadFailed(.ocr))
        noConsent()
        failAfterWrite = false
        bridge.disable(.document)
        suspendInstall = true
        let third = request(slot)
        try await waitUntil { pause != nil }
        bridge.cancelEnable(legacy)
        noConsent()
        pause?.resume()
        try await waitUntil { bridge.busy == nil }
        precondition(bridge.result == .cancelled && bridge.outcomes[.document] == .cancelled && bridge.ready.count == 4)
        noConsent()
        suspendInstall = false
        bridge.disable(.frames)
        let last = request(legacy)
        try await waitUntil { bridge.busy == nil }
        precondition(third != last && bridge.outcomes == [.frames: .verified] && bridge.pendingRequestID == nil)
        precondition(enabled == [slot] && bridge.result == .enabled(slot) && bridge.ready.count == 4 && kicks == 4)
        precondition(MultimodalConfigStore.isEnabled(slot, root: root))
        print("PASS isolated installs, unique requests, failed and cancelled batches, unrelated manual retry and explicit opt-in")

        let linkProfile = root.appendingPathComponent("pack-link")
        try fm.createDirectory(at: linkProfile.appendingPathComponent("oddot"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linkProfile.appendingPathComponent("oddot/media-v1"), withDestinationURL: packs)
        for profile in [rootLink, alias, linkProfile] {
            precondition(!MediaPack.ocr.installed(root: profile))
            let redirected = MediaNavigationBridge(root: profile)
            redirected.disable(.ocr)
            precondition(redirected.result == .disableFailed && MediaPack.ocr.installed(root: root))
        }
        let original = packs.appendingPathComponent("real-ocr.json")
        try fm.moveItem(at: path(.ocr), to: original)
        try fm.createSymbolicLink(at: path(.ocr), withDestinationURL: original)
        bridge.disable(.ocr)
        precondition(bridge.result == .disableFailed && !bridge.ready.contains(.ocr))
        let destination = try fm.destinationOfSymbolicLink(atPath: path(.ocr).path)
        precondition(destination == original.path && fm.fileExists(atPath: original.path))
        try fm.removeItem(at: path(.ocr))
        try fm.createDirectory(at: path(.ocr), withIntermediateDirectories: false)
        let sentinel = path(.ocr).appendingPathComponent("keep")
        try Data("keep".utf8).write(to: sentinel)
        bridge.disable(.ocr)
        precondition(bridge.result == .disableFailed && fm.fileExists(atPath: sentinel.path))
        print("PASS pack removal rejects linked ancestors, linked files and directories without recursive deletion")

        let hub = ConnectorHub(defaults: defaults, root: root)
        precondition(hub.mediaBridge.root == root && hub.mediaBridge !== MediaNavigationBridge.shared)
        let base = root.appendingPathComponent(ConnectorAccount.folder(slot))
        let receipt = base.appendingPathComponent("status.json")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: base.appendingPathComponent("settings.json"))
        try Data(#"{"time":100,"errors":[]}"#.utf8).write(to: receipt)
        await hub.refreshAndWait()
        try Data(#"{"time":200,"errors":[]}"#.utf8).write(to: receipt)
        await hub.refreshAndWait()
        precondition(kicks == 5)
        hub.setSelected(slot, false)
        await hub.refreshAndWait()
        precondition(cleared.isEmpty && MultimodalConfigStore.isEnabled(slot, root: root))
        let temporarilyUnavailable = root.appendingPathComponent("offline")
        try fm.moveItem(at: base, to: temporarilyUnavailable)
        await hub.refreshAndWait()
        precondition(!hub.items.contains { $0.id == slot && $0.connected })
        precondition(cleared.isEmpty && MultimodalConfigStore.isEnabled(slot, root: root))
        try fm.moveItem(at: temporarilyUnavailable, to: base)
        await hub.refreshAndWait()
        precondition(hub.items.contains { $0.id == slot && $0.connected } && cleared.isEmpty)
        try writeSources(["feishu": true, slot: true, legacy: true, "wechat-export": true])
        precondition(hub.mediaBridge.requestDownload([.ocr], for: slot))
        hub.mediaSourceDisconnected(legacy)
        let revoked = try readSources()
        precondition(revoked[slot] == nil && revoked[legacy] == nil && revoked["feishu"] == true)
        precondition(hub.mediaBridge.pendingEnableSource == nil && hub.mediaBridge.pendingAutoDownload.isEmpty)
        precondition(cleared == [slot] && !MultimodalConfigStore.isEnabled(legacy, root: root))
        precondition(MultimodalConfigStore.isEnabled("wechat-export", root: root))
        print("PASS scheduled kick, disable and transient scan omission preserve work, explicit removal revokes both spellings")

        let exports = LocalImportHelper.importDirectory(for: "wechat-export", root: hub.root)
        precondition(exports.path.hasPrefix(root.path + "/"))
        let media = exports.appendingPathComponent("media")
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        for name in ["media/voice.mp3", "media/metadata.json", "ignore.log"] {
            try Data().write(to: exports.appendingPathComponent(name))
        }
        func detect(_ id: String) -> (files: [URL], target: URL) {
            LocalImportHelper.detect(id, in: exports, extensions: LocalImportHelper.defaultExtensions(for: id)!)
        }
        precondition(detect("wechat-export").files.isEmpty)
        let archive = exports.appendingPathComponent("archive.zip")
        try Data().write(to: archive)
        // Directory enumeration expands the system /var alias to /private/var.
        precondition(detect("wechat-export").target.resolvingSymlinksInPath().path == archive.resolvingSymlinksInPath().path)
        let transcript = exports.appendingPathComponent("messages.jsonl")
        try Data().write(to: transcript)
        try fm.createSymbolicLink(at: exports.appendingPathComponent("redirect.jsonl"), withDestinationURL: transcript)
        let detected = detect("wechat-export")
        precondition(detected.files.map { $0.resolvingSymlinksInPath().path } == [transcript.resolvingSymlinksInPath().path])
        precondition(detected.target.path == exports.path)
        try Data().write(to: exports.appendingPathComponent("minutes-demo.mp3"))
        try Data().write(to: exports.appendingPathComponent("preview.heic"))
        let workspace = detect("feishu-workspace")
        precondition(Set(workspace.files.map(\.lastPathComponent)) == ["metadata.json", "messages.jsonl", "minutes-demo.mp3", "preview.heic"])
        precondition(workspace.target.path == exports.path)
        print("PASS profile-specific detection counts WeChat transcripts and supported Feishu inputs only")
    }

    @MainActor static func main() async throws {
        let suite = "local.oddot.groups." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let fm = FileManager.default
        let test = fm.temporaryDirectory.appendingPathComponent(suite)
        let root = test.appendingPathComponent("Library/Application Support/Oddot")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? fm.removeItem(at: test)
        }
        let mediaDefaults = UserDefaults(suiteName: suite + ".media")!
        defer { mediaDefaults.removePersistentDomain(forName: suite + ".media") }
        try checkRemoteCodex(root: test.appendingPathComponent("remote-codex-checks"))
        try await checkMedia(root: test.appendingPathComponent("media-checks"), defaults: mediaDefaults)
        for id in ["wechat", "messages", "browser"] {
            let base = root.appendingPathComponent(id)
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: base.appendingPathComponent("settings.json"))
            try Data(#"{"ok":true,"last_ok":1700000000,"sessions":2}"#.utf8)
                .write(to: base.appendingPathComponent("status.json"))
        }
        let agents = test.appendingPathComponent("Library/LaunchAgents")
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        let job: [String: Any] = [
            "Label": "local.oddot.connector.sync",
            "ProgramArguments": [
                "/usr/bin/open", "-ngjW", ConnectorInfo.helper.path, "--args", "--connector", "batch", "messages", "browser",
            ],
        ]
        try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            .write(to: agents.appendingPathComponent("local.oddot.connector.sync.plist"))
        precondition(!ConnectorBridge.binding(root,"notion",legacy:false))
        let receipt=root.appendingPathComponent("connectors/connections/notion:default.ref")
        try fm.createDirectory(at:receipt.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data(String(repeating:"b",count:32).utf8).write(to:receipt)
        precondition(ConnectorBridge.binding(root,"notion",legacy:false))
        try Data("off".utf8).write(to:receipt)
        precondition(!ConnectorBridge.binding(root,"notion",legacy:true))
        let hub = ConnectorHub(defaults: defaults, root: root)
        func finish(_ model: ConnectorHub) async throws {
            for _ in 0..<250 {
                if !model.refreshing { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("refresh timeout")
        }
        // The provider unlock survives app restarts, even when the initial CLI
        // profile is revoked and its last status file no longer records success.
        let separate = test.appendingPathComponent("milestone")
        let provider = separate.appendingPathComponent("github")
        try fm.createDirectory(at:provider,withIntermediateDirectories:true)
        try Data("{}".utf8).write(to:provider.appendingPathComponent("settings.json"))
        let milestoneReceipt = provider.appendingPathComponent("status.json")
        let profile = UserDefaults(suiteName:suite + ".milestone")!
        defer { profile.removePersistentDomain(forName:suite + ".milestone") }
        func checkUnlock(_ expected: Bool) async throws {
            let model = ConnectorHub(defaults:profile,root:separate)
            model.refresh()
            try await finish(model)
            precondition(model.items.contains { $0.id == "account-github-2" } == expected)
            precondition(!model.items.contains { $0.id == "account-feishu-2" })
        }
        try Data(#"{"time":123,"errors":["failed"]}"#.utf8).write(to:milestoneReceipt)
        try await checkUnlock(false)
        try Data(#"{"time":124,"errors":[]}"#.utf8).write(to:milestoneReceipt)
        try await checkUnlock(true)
        try Data(#"{"time":125,"errors":["failed"]}"#.utf8).write(to:milestoneReceipt)
        try await checkUnlock(true)
        try fm.removeItem(at:provider)
        try await checkUnlock(true)
        print("PASS provider unlock remains independent after failure, disconnect and restart")
        let audioRoot = test.appendingPathComponent("audio")
        let audioFolder = audioRoot.appendingPathComponent("just-press-record")
        try fm.createDirectory(at: audioFolder,withIntermediateDirectories:true)
        try Data("{}".utf8).write(to:audioFolder.appendingPathComponent("settings.json"))
        func recording(_ status:String) throws -> ConnectorInfo {
            try Data(status.utf8).write(to:audioFolder.appendingPathComponent("status.json"),options:.atomic)
            return ConnectorBridge.inspect(root:audioRoot).first { $0.id == "just-press-record" }!
        }
        let oldPause = try recording(#"{"errors":{"paused":1},"incomplete":1,"time":123,"completed":10,"files":14}"#)
        precondition(oldPause.recordingInterrupted && !oldPause.issue && oldPause.lastSync == nil && oldPause.timed)
        precondition(oldPause.skippedRecordings == 1)
        let resumed = try recording(#"{"errors":{},"paused":true,"last_ok":12,"time":99}"#)
        precondition(resumed.recordingInterrupted && !resumed.issue && resumed.lastSync?.timeIntervalSince1970 == 12)
        let both = try recording(#"{"errors":{"paused":1,"media_unavailable":1}}"#)
        precondition(both.issue && both.recordingInterrupted)
        let partial = try recording(#"{"errors":{},"incomplete":1,"last_partial":111,"time":120}"#)
        precondition(!partial.issue && !partial.recordingInterrupted && partial.lastSync?.timeIntervalSince1970 == 111)
        let audioLock = open(audioFolder.appendingPathComponent("sync.lock").path, O_CREAT | O_RDWR, 0o600)
        precondition(audioLock >= 0 && flock(audioLock,LOCK_EX | LOCK_NB) == 0)
        let activeAudio = try recording(#"{"running":true,"errors":{}}"#)
        precondition(activeAudio.recordingRunning && !activeAudio.recordingInterrupted && !activeAudio.issue)
        close(audioLock)
        let interrupted = try recording(#"{"running":true,"errors":{}}"#)
        precondition(!interrupted.recordingRunning && interrupted.recordingInterrupted && !interrupted.issue)
        print("PASS recording pause, resume, live writer, stale writer, partial scan and concurrent real failure")
        hub.refresh()
        try await finish(hub)
        let nativeIDs=Set(ExtraSource.native.map(\.id))
        let baseIDs=ConnectorInfo.managedSources.union(nativeIDs)
        precondition(nativeIDs==["apple-notes","apple-reminders","apple-weather","dida365","tencent-docs","wecom","weread"])
        precondition(hub.items.contains { $0.id == "wecom" && $0.matches("企业微信") && !$0.connected })
        precondition(hub.items.contains { $0.id == "oddot-pulse" && $0.matches("Oddot Pulse") && $0.matches("Apple Watch") && !$0.connected })
        precondition(Set(hub.items.map(\.id))==baseIDs && hub.items.count==baseIDs.count && hub.members.count==21)
        precondition(Set(hub.items.filter(\.enabled).map(\.id)) == ["messages","browser"])
        precondition(hub.items.allSatisfy { $0.id != "oddot" })
        precondition(hub.items.filter { $0.matches("Safari") }.map(\.id) == ["browser"])
        precondition(hub.items.filter { $0.group == .available }.count == baseIDs.count-2)
        precondition(hub.items.filter { $0.group == .active }.count == 2)
        precondition(!hub.items[0].enScope.contains("WeChat"))
        precondition(Set(hub.members.filter(\.scheduled).map(\.id)) == ["messages", "browser"])
        precondition(!hub.members.contains(where: \.legacySchedule))
        precondition(hub.setTiming("browser",ConnectorTiming(minutes:37)))
        precondition(!hub.setTiming("browser",ConnectorTiming(minutes:10081)))
        precondition(hub.setTiming("messages",ConnectorTiming(minutes:0)))
        hub.refresh()
        try await finish(hub)
        precondition(hub.items.first{$0.id=="messages"}?.timed==false)
        precondition(hub.items.first{$0.id=="browser"}?.syncInterval==2220)
        let copy=ConnectorHub(defaults:defaults,root:root)
        copy.refresh()
        try await finish(copy)
        precondition(copy.items.first{$0.id=="browser"}?.intervalMinutes==37)
        let store=MemoryStore(folder:test.appendingPathComponent("memory"))
        var person=MemoryRecord(title:"Original",body:"example",category:.people,state:4,contactKey:"demo")
        precondition(person.circle == .friends && PeopleGroup.allCases == [.friends, .family])
        precondition(store.save(person))
        person.title="Second"
        person.peopleGroup = .family
        precondition(store.save(person))
        var renamed=store.records.first{$0.id==person.id}!
        precondition(renamed.circle == .family && renamed.contactLabel=="Original" && renamed.contactKey=="demo")
        renamed.title="Third"
        precondition(store.save(renamed))
        let loaded=MemoryStore(folder:test.appendingPathComponent("memory")).records.first{$0.id==person.id}!
        precondition(loaded.circle == .family && loaded.title=="Third" && loaded.searchText(false).contains("Second") && loaded.contactLabel=="Original")
        print("PASS: independent custom/manual schedules survive restarts, two people groups, aliases and stable IDs")
        hub.setSelected("messages", false)
        let stopped=try ConnectorTiming.load(root)
        precondition(stopped["messages"]?.enabled==false && stopped["browser"]?.minutes==37)
        precondition(ConnectorGroup.allCases == [.active, .available, .media, .imports, .filter])
        precondition(ConnectorGroup.allCases.map { $0.title(true) } == ["In use", "Available", "Media", "Import", "Hook"])
        precondition(ConnectorGroup.allCases.map { $0.title(false) } == ["正在使用", "可使用", "媒体处理", "导入连接器", "Hook"])
        precondition(ConnectorGroup.media.pickerTitle(false, items: hub.items, pending: 0) == "媒体处理")
        precondition(ConnectorGroup.media.pickerTitle(true, items: hub.items, pending: 3) == "Media  3")
        precondition(ConnectorGroup.active.pickerTitle(true, items: hub.items, pending: 3) == "In use  3")
        precondition(ConnectorGroup.available.pickerTitle(true, items: hub.items, pending: 3) == "Available  \(baseIDs.count - 2)")
        precondition(ConnectorGroup.active.rows(in: hub.items).map(\.id) == ["browser", "messages"])
        var paused = ConnectorInfo.wechat
        paused.connected = true
        paused.paused = true
        precondition(!paused.enabled && !paused.canEditUsage && paused.group == .active)
        var archived = paused
        archived.paused = false
        archived.readOnlyArchive = true
        precondition(!archived.enabled && !archived.canEditUsage && archived.group == .active)
        precondition(ConnectorGroup.active.rows(in: [paused] + hub.items).map(\.id) == ["browser", "wechat", "messages"])
        hub.setSelected("browser", false)
        precondition(hub.items.filter { $0.group == .active }.count == 2 && !hub.items.contains(where: \.enabled))
        let archive = Bundle.main.executableURL!.deletingLastPathComponent()
            .appendingPathComponent("Oddot-WeChat.zip")
        let bad = test.appendingPathComponent("broken.zip")
        var bytes = try Data(contentsOf: archive)
        bytes[0] ^= 1
        try bytes.write(to: bad)
        precondition((try? LocalConnector.parse(bad)) == nil)
        guard case .wechat(let package) = try LocalConnector.parse(archive) else {
            preconditionFailure("invalid sample")
        }
        for key in ["zh-Hans-human.md", "zh-Hans-agent.md", "en-human.md", "en-agent.md"] {
            let expected = try String(contentsOfFile: "../connectors/packages/wechat/" + key, encoding: .utf8)
            precondition(package.guide(key) == expected)
        }
        precondition(!hub.items.contains { $0.id == "wechat" })
        try hub.importWeChat(package)
        try await finish(hub)
        precondition(Set(hub.items.map(\.id))==baseIDs.union(["wechat"]) && hub.members.count == 21)
        precondition(hub.items.first { $0.id == "wechat" }?.selected == false)
        precondition(hub.items.first { $0.id == "wechat" }?.intervalMinutes == 20)
        precondition(hub.items.first { $0.id == "wechat" }?.timed == false)
        precondition((try? hub.importWeChat(package)) == nil)
        hub.setSelected("wechat", true)
        let relaunch = ConnectorHub(defaults: defaults, root: root)
        relaunch.refresh()
        try await finish(relaunch)
        precondition(relaunch.items.filter(\.enabled).map(\.id) == ["wechat"])
        precondition(relaunch.items.first { $0.id == "wechat" }?.appRefreshable == true)
        try await WeChatSnapshotChecks.run(root: root, hub: relaunch)
        var wxRule = relaunch.items.first { $0.id == "wechat" }!.timing
        wxRule.minutes = 37
        precondition(relaunch.setTiming("wechat",wxRule))
        try MultimodalConfigStore.setEnabled(true, for: "wechat", root: root)
        var removals = [String]()
        let observer = NotificationCenter.default.publisher(for: Notification.Name("oddot.mediaQueue.clearSource"))
            .sink { event in removals.append(event.userInfo?["source"] as? String ?? "") }
        relaunch.refresh()
        try relaunch.removeWeChat()
        try await finish(relaunch)
        observer.cancel()
        precondition(removals == ["wechat"] && !MultimodalConfigStore.isEnabled("wechat", root: root))
        precondition(!relaunch.items.contains { $0.id == "wechat" })
        precondition(fm.fileExists(atPath: root.appendingPathComponent("wechat/status.json").path))
        try relaunch.importWeChat(package)
        try await finish(relaunch)
        precondition(!relaunch.items.contains(where: \.enabled))
        precondition(relaunch.items.first { $0.id == "wechat" }?.intervalMinutes == 37)
        precondition(relaunch.items.first { $0.id == "wechat" }?.timed == false)
        try bytes.write(to: WeChatPackage.path(root))
        relaunch.refresh()
        try await finish(relaunch)
        precondition(!relaunch.items.contains { $0.id == "wechat" })
        let sample = URL(fileURLWithPath: "../connectors/packages/wechat/example.chatlab.json")
        let hits = try WeChatQuery.searchArchive(sample, keyword: "展览")
        precondition(hits.count == 1 && hits[0].mine == false && hits[0].time == 1_766_210_400)
        let sent = try WeChatQuery.searchArchive(sample, keyword: "收到")
        precondition(sent.count == 1 && sent[0].mine == true)
        let none = try WeChatQuery.searchArchive(sample, keyword: "未命中")
        precondition(none.isEmpty)
        let invalid = test.appendingPathComponent("bad.json")
        let example = try String(contentsOf: sample, encoding: .utf8)
        for content in [
            example.replacingOccurrences(of: "wechat", with: "other"),
            example.replacingOccurrences(of: "1766210400", with: "1766210400000"), "{}",
        ] {
            try content.write(to: invalid, atomically: true, encoding: .utf8)
            precondition((try? WeChatQuery.searchArchive(invalid, keyword: "展览")) == nil)
        }
        try checkLocalConnectors(at: test, archive: archive)
        let catalog = archive.deletingLastPathComponent().appendingPathComponent("catalog")
        let imported = test.appendingPathComponent("catalog-data")
        for source in ExtraSource.downloads {
            let file = catalog.appendingPathComponent(source.id + ".json")
            let data = try Data(contentsOf: file)
            guard case .local(let entry) = try LocalConnector.parse(file) else { preconditionFailure() }
            precondition(entry.id == "local-hub-" + source.id && entry.sourcePath == nil)
            precondition(ExchangePackage.trusted(data, for: source, signature: nil))
            precondition(!ExchangePackage.trusted(data + Data([32]), for: source, signature: nil))
            try ExchangePackage.install(data, source: source, root: imported)
            precondition(source.installed(imported) && !source.item(imported).connected)
            for english in [false, true] {
                let guide = source.guide(imported, en: english)
                let original = ExtraSource.catalogGuide(entry.guide, agent: entry.agent, english: english)
                var expected = original
                if source.id == "feishu-workspace" {
                    // Previously signed catalogs described docs as also fetching full text.
                    // Only that sentence may differ from the distributed package.
                    let outdated = english ? "Drive listings include readable Docx text." : "其中 `docs` 读取云盘列表及可访问的 Docx 正文。"
                    let corrected = english
                        ? "Use docs for file listings, docs,bodies for text, or docs,bodies,images for text and images."
                        : "其中 `docs` 只读取文件列表。需要正文请加 `,bodies`，同时需要配图请选 `docs,bodies,images`。"
                    expected = original.replacingOccurrences(of: outdated, with: corrected)
                    precondition(guide.contains("docs,bodies,images") && !guide.contains(outdated))
                }
                precondition(!guide.isEmpty && guide == expected, "Unexpected catalog guide for " + source.id)
            }
        }
        print("PASS offline catalog pins, bilingual import, tampered package rejection and no implicit connection")
        try await WeChatSnapshotChecks.checkExport(root: imported)
        try await checkConnectorMarkets(at: test.appendingPathComponent("markets"), catalog: catalog)

        // Exercise a real due local snapshot refresh, including its persisted receipt.
        // No other fixture at this root can launch an external provider.
        let localRoot = test.appendingPathComponent("local-due/Library/Application Support/Oddot")
        let localHub = ConnectorHub(defaults: defaults, root: localRoot)
        let snapshot = test.appendingPathComponent("local-due.json")
        try Data(ConnectorImport.templateJSON.utf8).write(to: snapshot)
        let old = Date().addingTimeInterval(-1300)
        guard case .local(let card) = try LocalConnector.parse(snapshot,now:old) else { preconditionFailure() }
        try localHub.updateLocal(card,adding:true)
        localHub.refresh()
        try await finish(localHub)
        let appForSync = OddotStore(dataFolder:localRoot.appendingPathComponent("desktop"))
        let localSync = AdditionalRefresh()
        func localInfo() -> ConnectorInfo { localHub.items.first { $0.id == card.id }! }
        precondition(localInfo().appRefreshable && localInfo().syncInterval == 1200)
        try Data(#"{"records":[{"title":"One","summary":"demo"},{"title":"Two","summary":"demo"}]}"#.utf8).write(to:snapshot)
        precondition(localInfo().local?.count == 1)
        localHub.setSelected(card.id,false)
        await localSync.tick(hub:localHub,app:appForSync)
        precondition(localInfo().local?.count == 1)
        localHub.setSelected(card.id,true)
        precondition(localHub.setTiming(card.id,ConnectorTiming(minutes:0)))
        await localSync.tick(hub:localHub,app:appForSync)
        precondition(localInfo().local?.count == 1)
        precondition(localHub.setTiming(card.id,ConnectorTiming()))
        await localSync.tick(hub:localHub,app:appForSync)
        let synced = localInfo().lastSync
        precondition(localInfo().local?.count == 2 && synced! > old)
        try Data(#"{"records":[]}"#.utf8).write(to:snapshot)
        await localSync.tick(hub:localHub,app:appForSync)
        precondition(localInfo().local?.count == 2 && localInfo().lastSync == synced)
        precondition(LocalConnector.list(root:localRoot).first?.count == 2)
        print("PASS: imported JSON default, real scheduled refresh, no duplicate or unrequested read, retained custom ZIP interval")
        let probeHome = test.appendingPathComponent("permissions")
        precondition(DiskProbe.check(home: probeHome) == .unknown)
        let knowledge = probeHome.appendingPathComponent("Library/Application Support/Knowledge/knowledgeC.db")
        try fm.createDirectory(at: knowledge.deletingLastPathComponent(), withIntermediateDirectories:true)
        try Data().write(to:knowledge)
        precondition(DiskProbe.check(home:probeHome) == .readable)
        try fm.removeItem(at:knowledge)
        try fm.createSymbolicLink(at:knowledge,withDestinationURL:snapshot)
        precondition(DiskProbe.check(home:probeHome) == .unknown)
        try fm.removeItem(at:knowledge)
        let backup = probeHome.appendingPathComponent("Library/Messages/chat.db")
        try fm.createDirectory(at:backup.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data().write(to:backup)
        precondition(DiskProbe.check(home:probeHome) == .readable)
        let permission = Data(#"{"error":"usage_permission"}"#.utf8)
        precondition(ConnectorReadFailure.receipt(permission, for:"usage") == .access)
        precondition(ConnectorReadFailure.receipt(permission, for:"gmail") == nil)
        for id in ["gmail", "account-gmail-2", "imap"] {
            precondition(ConnectorReadFailure.receipt(Data(#"{"error":"SSLEOFError"}"#.utf8),for:id) == .mailNetwork)
            precondition(ConnectorReadFailure.classify("imap_login_rejected",for:id) == .mailLogin)
            precondition(ConnectorReadFailure.classify("SSLCertVerificationError",for:id) == .mailCertificate)
            precondition(ConnectorReadFailure.classify("SSLEOFError /private/path",for:id) == nil)
            precondition(ConnectorReadFailure.mailNetwork.settingsURL == nil)
        }
        precondition(ConnectorReadFailure.receipt(Data(#"{"error":"usage_permission /private/path"}"#.utf8), for:"usage") == nil)
        precondition(ConnectorReadFailure.receipt(Data(repeating:0,count:4097), for:"usage") == nil)
        for id in ["feishu", "account-feishu-2"] {
            precondition(ConnectorReadFailure.supports(id))
            let saved = SetupRequest(source:id,operation:"feishu_reauthorize",account:"unused",secret:"unused",selected:["unused"]).wireRequest()
            precondition(saved.source == "feishu" && saved.account.isEmpty && saved.secret.isEmpty && saved.selected.isEmpty)
            let renewal = Data(#"{"errors":["feishu_oauth_network","feishu_refresh_revoked"]}"#.utf8)
            precondition(ConnectorReadFailure.receipt(renewal, for:id) == .feishuRevoked)
            precondition(ConnectorReadFailure.receipt(renewal, for:"calendar") == nil)
            precondition(ConnectorReadFailure.classify("feishu_refresh_revoked /private/path", for:id) == nil)
            precondition(ConnectorReadFailure.fromStatus(["errors":["primary":"feishu_refresh_expired"]],for:id) == .feishuExpired)
            for code in ["feishu_refresh_revoked", "feishu_refresh_expired", "feishu_reauth_required", "feishu_client_invalid",
                         "feishu_oauth_network", "feishu_oauth_busy", "feishu_oauth_code_invalid", "feishu_token_error"] {
                let reason = ConnectorReadFailure.classify(code,for:id)!
                precondition(reason.requiresFeishuAuthorization == ["feishu_refresh_revoked", "feishu_refresh_expired", "feishu_reauth_required", "feishu_client_invalid"].contains(code))
                precondition(reason.settingsURL == nil)
                precondition(reason.hint("",english:true) != reason.hint("",english:false))
            }
        }
        precondition(ConnectorReadFailure.classify("reader_signature_invalid", for:"calendar") == .readerSignature)
        precondition(ConnectorReadFailure.readerSignature.settingsURL == nil)
        precondition(ConnectorReadFailure.classify("calendar_denied", for:"calendar")?.settingsURL != nil)
        let fixture = localRoot.appendingPathComponent("connectors/records.sqlite3")
        try fm.createDirectory(at:fixture.deletingLastPathComponent(),withIntermediateDirectories:true)
        func seed(_ sql: String) {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            precondition(sqlite3_open(fixture.path,&db) == SQLITE_OK)
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        }
        seed("""
        CREATE TABLE state(source TEXT,last_ok REAL,last_error TEXT);
        INSERT INTO state VALUES('usage:default',NULL,'OperationalError'),('calendar:default',NULL,'calendar_write_only');
        """)
        localHub.refresh()
        try await finish(localHub)
        func usageInfo() -> ConnectorInfo { localHub.items.first { $0.id == "usage" }! }
        precondition(usageInfo().issue && !usageInfo().connected)
        precondition(localHub.failureHint(for:usageInfo(),english:false)?.contains("应用使用") == true)
        seed("INSERT INTO state(source,last_ok,last_error) VALUES('gmail:default','2026-12-21T04:00:00Z','SSLEOFError')")
        localHub.refresh()
        try await finish(localHub)
        if let mail = localHub.items.first(where: { $0.id == "gmail" }) {
            precondition(mail.readFailure == .mailNetwork && mail.issue)
            precondition(localHub.failureHint(for:mail,english:false)?.contains("网络") == true)
            precondition(localHub.failureHint(for:mail,english:true)?.contains("network") == true)
        } else { preconditionFailure("missing Gmail") }
        seed("DELETE FROM state WHERE source='gmail:default'")
        precondition(localHub.errorSettingsURL(for:"usage")?.absoluteString.hasSuffix("Privacy_AllFiles") == true)
        precondition(localHub.errorSettingsURL(for:"calendar")?.absoluteString.hasSuffix("Privacy_Calendars") == true)
        seed("UPDATE state SET last_ok=1700000000,last_error='usage_busy' WHERE source='usage:default'")
        localHub.refresh()
        try await finish(localHub)
        precondition(usageInfo().issue && usageInfo().appRefreshable)
        precondition(localHub.failureHint(for:usageInfo(),english:true)?.contains("busy") == true)
        precondition(localHub.errorSettingsURL(for:"usage") == nil)
        seed("UPDATE state SET last_ok=1700000300,last_error=NULL WHERE source='usage:default'")
        localHub.refresh()
        try await finish(localHub)
        precondition(!usageInfo().issue && localHub.failureHint(for:usageInfo(),english:true) == nil)
        precondition(localHub.errorSettingsURL(for:"usage") == nil)
        print("PASS: detached local error codes, redaction, settings links, transient retry eligibility and disk fallback")

        let feishuFolder = localRoot.appendingPathComponent("feishu")
        try fm.createDirectory(at:feishuFolder,withIntermediateDirectories:true)
        try Data("{}".utf8).write(to:feishuFolder.appendingPathComponent("settings.json"))
        try Data().write(to:feishuFolder.appendingPathComponent("use-token"))
        try Data(#"{"time":9,"errors":["feishu_refresh_revoked"]}"#.utf8)
            .write(to:feishuFolder.appendingPathComponent("status.json"))
        try Data(#"{"time":10,"sources":{"feishu":{"ok":false,"error":"feishu_refresh_revoked"}}}"#.utf8)
            .write(to:localRoot.appendingPathComponent("oddot/background.json"))
        func feishuInfo() -> ConnectorInfo {
            ConnectorBridge.inspect(root:localRoot).first { $0.id == "feishu" }!
        }
        precondition(feishuInfo().readFailure == .feishuRevoked)
        try fm.removeItem(at:feishuFolder.appendingPathComponent("status.json"))
        try Data(#"{"time":11.5}"#.utf8).write(to:feishuFolder.appendingPathComponent("oauth-success.json"))
        let reauthorized = feishuInfo()
        precondition(reauthorized.connected && !reauthorized.issue && reauthorized.lastSync == nil)
        try Data(#"{"time":13,"errors":["feishu_oauth_network"]}"#.utf8)
            .write(to:feishuFolder.appendingPathComponent("status.json"))
        precondition(feishuInfo().readFailure == .feishuNetwork)
        try Data(#"{"time":14,"errors":[]}"#.utf8).write(to:feishuFolder.appendingPathComponent("status.json"))
        precondition(!feishuInfo().issue && feishuInfo().lastSync == Date(timeIntervalSince1970:14))
        let fence = feishuFolder.appendingPathComponent("oauth-error.json")
        try Data(#"{"error":"feishu_refresh_expired","expires":14}"#.utf8).write(to:fence)
        precondition(feishuInfo().readFailure == .feishuExpired && feishuInfo().issue)
        try fm.removeItem(at:fence)
        precondition(!feishuInfo().issue)
        print("PASS: Feishu receipt arrays, independent reauthorization and subsequent failure/recovery")

        let browserFolder = localRoot.appendingPathComponent("browser")
        try fm.createDirectory(at:browserFolder,withIntermediateDirectories:true)
        try Data(#"{"profiles":["chrome:Default"],"exclude":[]}"#.utf8)
            .write(to: browserFolder.appendingPathComponent("settings.json"))
        try Data(#"{"time":12,"errors":{"chrome:Default":"history_permission"}}"#.utf8)
            .write(to: browserFolder.appendingPathComponent("background.json"))
        try Data(#"{"time":11,"sources":{"browser":{"ok":false,"error":"profile_failure"}}}"#.utf8)
            .write(to: localRoot.appendingPathComponent("oddot/background.json"))
        func browserSeed(_ sql: String) {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            precondition(sqlite3_open(browserFolder.appendingPathComponent("visits.sqlite3").path,&db) == SQLITE_OK)
            precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        }
        browserSeed("""
            CREATE TABLE progress(profile TEXT,last_ok INTEGER,last_attempt INTEGER,error TEXT);
            INSERT INTO progress VALUES('chrome:Default',NULL,12,'history_permission');
            """)
        localHub.setSelected("browser",true)
        func browserInfo() async throws -> ConnectorInfo {
            localHub.refresh()
            try await finish(localHub)
            return localHub.items.first { $0.id == "browser" }!
        }
        let failedProfile = try await browserInfo()
        precondition(failedProfile.connected && failedProfile.issue && failedProfile.readFailure == .access)
        precondition(failedProfile.backgroundFailure == nil && failedProfile.lastSync == nil)
        precondition(localHub.errorSettingsURL(for:"browser")?.absoluteString.hasSuffix("AllFiles") == true)
        browserSeed("UPDATE progress SET last_attempt=13,error='busy_journal'")
        let busyProfile = try await browserInfo()
        precondition(localHub.failureHint(for:busyProfile,english:false)?.contains("完全退出") == true)
        precondition(localHub.errorSettingsURL(for:"browser") == nil)
        browserSeed("UPDATE progress SET last_ok=14,last_attempt=14,error=NULL")
        let fixedProfile = try await browserInfo()
        precondition(!fixedProfile.issue && fixedProfile.readFailure == nil && fixedProfile.backgroundFailure == nil)
        print("PASS: browser selection retained, permission and busy hints, no stale background sync status")

        print(
            "Passed: individual cards, direct search, independent switches, schedule, package integrity, import, removal, disabled on reimport, offline search and invalid data."
        )
        guard let out = CommandLine.arguments.dropFirst().first else { return }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let state = OddotStore(dataFolder: test)
        state.english = false
        let panel = NSHostingView(
            rootView: ConnectorsView(hub:hub).frame(width:900,height:600).environmentObject(state).background(Color.white).environment(
                \.colorScheme, .light))
        let bounds = panel.fittingSize
        let dialog = NSWindow(
            contentRect: NSRect(origin: .zero, size: bounds), styleMask: .borderless, backing: .buffered, defer: false
        )
        dialog.appearance = NSAppearance(named: .aqua)
        panel.frame = NSRect(origin: .zero, size: bounds)
        dialog.contentView = panel
        try await Task.sleep(for: .milliseconds(300))
        panel.layoutSubtreeIfNeeded()
        let rep = panel.bitmapImageRepForCachingDisplay(in: panel.bounds)!
        dialog.effectiveAppearance.performAsCurrentDrawingAppearance {
            panel.cacheDisplay(in: panel.bounds, to: rep)
        }
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    }
}
