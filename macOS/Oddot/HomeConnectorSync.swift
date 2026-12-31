import EventKit
import Foundation
import Synchronization

// One instance per MemoryTools server, never shared between turns, roots or editions.
// Only an app-confirmed receipt can restore a source that was unhealthy at launch.
final class HomeSyncedSources: Sendable {
    private enum Receipt { case synced(String), unavailable }
    private let values = Mutex([String:Receipt]())

    // Pending or failed refreshes also supersede a grant issued at launch.
    // Keep account fingerprints inside the app/MCP boundary.
    func record(_ reply: inout [String:Any]) {
        let pins = reply.removeValue(forKey:"_scopes") as? [String:String] ?? [:]
        for row in reply["results"] as? [[String:Any]] ?? [] {
            guard let id = row["id"] as? String else { continue }
            let pin = row["status"] as? String == "synced" ? pins[id] : nil
            values.withLock { $0[id] = pin.map(Receipt.synced) ?? .unavailable }
        }
    }

    func allowed(_ original:Set<String>, root:URL) -> Set<String> {
        var result = original
        for (id, receipt) in values.withLock({ $0 }) {
            if case .synced(let pin) = receipt, HomeConnectorSync.scope(id, root:root) == pin {
                result.insert(id)
            } else {
                result.remove(id)
            }
        }
        return result
    }
}

/// Home has exactly one job at a time. The assistant-turn channel owns it:
/// no listener, durable queue, background scheduler or model-supplied command.
@MainActor final class HomeConnectorSync {
    typealias Object = [String:Any]
    nonisolated static let name = "connector_sync"
    nonisolated static var definition: Object {
        ["name": name,
         "description": "List IDs and last sync with {} (page via offset). Refresh chosen sources. Poll job_id while running. Check per-source results. Success is reused this turn and need not mean new data.",
         "inputSchema": ["type":"object", "additionalProperties":false, "properties":[
             "sources":["type":"array", "items":["type":"string"], "minItems":1, "maxItems":8] as Object,
             "job_id":["type":"string"], "offset":["type":"integer","minimum":0] as Object
         ]] as Object,
         "annotations":["readOnlyHint":false,"destructiveHint":false,"openWorldHint":true]]
    }

    enum Request {
        case list(Int), start([String]), poll(UUID)
        init(_ args:Object) throws {
            if args.isEmpty { self = .list(0); return }
            if args.count == 1, let raw = args["offset"], let n = raw as? Int, n >= 0, n <= 10_000_000,
               CFGetTypeID(raw as CFTypeRef) != CFBooleanGetTypeID() {
                self = .list(n); return
            }
            if args.count == 1, let raw = args["job_id"] as? String, let job = UUID(uuidString:raw) {
                self = .poll(job); return
            }
            guard args.count == 1, let ids = args["sources"] as? [String], (1...8).contains(ids.count),
                  ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 && $0.utf8.allSatisfy {
                      (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
                  } }) else { throw MemoryTools.Issue.invalidArguments }
            var unique = Set<String>()
            self = .start(ids.filter { unique.insert($0).inserted })
        }
    }

    private let hub: ConnectorHub
    private let app: OddotStore
    private let active: @MainActor () -> Bool
    private var granted: Set<String>?
    private var job: UUID?
    private var requested = [String]()
    private var retried = Set<String>()
    private var scopes = [String:String]()
    private var receipts = [String:Object]()
    private var task: Task<Void,Never>?

    init(hub:ConnectorHub, app:OddotStore, active:@escaping @MainActor () -> Bool) {
        self.hub = hub
        self.app = app
        self.active = active
        if hub.lastRefresh != nil { granted = Self.authorized(hub.items) }
    }

    private var valid: Bool {
        active() && !Task.isCancelled && app.effectiveHomeAccess == .full && !app.storageProblem
    }
    func cancel() { task?.cancel() }

    private static func authorized(_ items:[ConnectorInfo]) -> Set<String> {
        Set(items.filter { $0.enabled && ($0.id != "wechat" || ($0.wechatDreaming && $0.wechatPackage != nil)) }.map(\.id))
    }

    private static func block(_ item:ConnectorInfo) -> String? {
        guard item.connected else { return "not_connected" }
        if item.readOnlyArchive || item.id == "x" || item.id == "oddot" { return "manual_import" }
        if item.paused { return "paused" }
        guard item.enabled, item.timing.enabled else { return "disabled" }
        if item.id == "wechat", !item.wechatDreaming || item.wechatPackage == nil { return "wechat_access_required" }
        if item.awaitingSelection || item.needsSyncLocation { return "setup_required" }
        // Never read arbitrary clipboard data or initiate a transcription purchase.
        if item.openConnector?.manifest.runtime.kind == "clipboard" || RecordingSync.isRecordingSource(item.id) {
            return "interactive_only"
        }
        if item.local != nil || (item.id == "eml" && item.timing.file == nil) { return "manual_import" }
        if item.openConnector != nil || ExtraSource.info(item.id) != nil
            || item.id == "eml" || item.manualSyncArguments != nil { return nil }
        return "manual_import"
    }

    private func item(_ id:String) -> ConnectorInfo? {
        let matches = hub.items.filter { $0.id == id && $0.connected }
        return matches.count == 1 ? matches[0] : nil
    }

    private func describe(_ row:ConnectorInfo) -> Object {
        let reason = Self.block(row) ?? (granted?.contains(row.id) == true ? nil : "new_turn_required")
        var entry:Object = ["id":row.id, "can_sync":reason == nil, "issue":row.issue]
        entry["last_sync"] = row.lastSync.map(MemoryTools.iso) ?? NSNull() as Any
        if row.local == nil && row.openConnector == nil { entry["name"] = row.title(app.english) }
        entry["reason"] = reason
        return entry
    }

    func call(_ args:Object) async throws -> Object {
        guard valid else { throw MemoryTools.Issue.unavailable }
        let request = try Request(args)
        if granted == nil {
            if hub.lastRefresh == nil { await hub.refreshAndWait() }
            guard valid else { throw MemoryTools.Issue.unavailable }
            granted = Self.authorized(hub.items)
        }
        switch request {
        case .list(let offset):
            let rows = hub.items.filter(\.connected).dropFirst(offset)
            var page:Object = ["sources":rows.prefix(48).map(describe), "scanning":hub.refreshing || hub.lastRefresh == nil]
            if rows.count > 48 { page["next_offset"] = offset + 48 }
            return page
        case .poll(let id):
            guard id == job else { return ["error":"unknown_job"] }
        case .start(let ids):
            if let job, task != nil {
                guard ids == requested else { return ["error":"busy", "job_id":job.uuidString] }
            } else {
                // Only a new request can retry a transient failure, once. Polling never dispatches.
                for id in ids {
                    if let reason = receipts[id]?["reason"] as? String, ["busy","network","timeout"].contains(reason),
                       retried.insert(id).inserted { receipts[id] = nil }
                }
                let newIDs = ids.filter { receipts[$0] == nil }
                if ids != requested || !newIDs.isEmpty { job = UUID() }
                requested = ids
                if !newIDs.isEmpty { task = Task { await run(newIDs) } }
            }
        }
        // Keep every individual request well inside AssistantChannel's 35 s limit.
        let deadline = ContinuousClock.now + (args["job_id"] == nil ? .seconds(2) : .seconds(8))
        while task != nil && valid && ContinuousClock.now < deadline { try await Task.sleep(for:.milliseconds(90)) }
        guard valid, let job else { throw MemoryTools.Issue.unavailable }
        let running = task != nil, records = receipts, root = hub.root
        let ids = requested, pins = scopes.filter { requested.contains($0.key) }
        let current = await Task.detached { Self.snapshot(Array(pins.keys),root:root) }.value
        guard valid else { throw MemoryTools.Issue.unavailable }
        let results: [Object] = ids.map { id in
            guard let result = records[id] else {
                return running ? ["id":id,"status":"pending"] : ["id":id,"status":"failed","reason":"cancelled"]
            }
            if result["status"] as? String == "synced",
               current[id] != pins[id] || item(id).map({ Self.block($0) == nil && !$0.issue }) != true {
                return ["id":id,"status":"failed","reason":"access_changed"]
            }
            return result
        }
        let ok = results.filter { $0["status"] as? String == "synced" }.count
        let state = running ? "running" : ok == results.count ? "synced" : ok == 0 ? "failed" : "partial"
        var reply:Object = ["job_id":job.uuidString, "status":state, "results":results]
        reply["_scopes"] = pins
        if state == "failed" { reply["error"] = "sync_failed" }
        return reply
    }

    private func run(_ ids:[String]) async {
        defer { task = nil }
        let root = hub.root
        let allowed = ids.filter { granted?.contains($0) == true }
        let pins = await Task.detached { Self.snapshot(allowed, root:root) }.value
        for id in ids {
            guard valid else { return }
            let result = await refresh(id, scope:pins[id])
            guard valid else { return }
            receipts[id] = result
        }
    }

    private func refresh(_ id:String, scope:String?) async -> Object {
        func failed(_ reason:String) -> Object { ["id":id, "status":"failed", "reason":reason] }
        guard let row = item(id) else { return failed("not_connected") }
        if let reason = Self.block(row) { return failed(reason) }
        guard granted?.contains(id) == true else { return failed("new_turn_required") }
        guard let scope, scopes[id] == nil || scopes[id] == scope else { return failed("access_changed") }
        scopes[id] = scope
        let root = hub.root
        let began = Date()
        let error = await hub.withHomeRefresh(id) {
            let (before, file) = await Task.detached { (Self.scope(id, root:root), Self.receiptFile(id, root)) }.value
            guard before == scope, valid, let current = item(id), Self.block(current) == nil else { return "access_changed" }
            let issue:String?
            do {
                #if ODDOT_MEMORY_TEST
                guard let simulate = hub.homeRefreshFixture else { return "fixture_required" }
                issue = try await simulate(id)
                #else
                issue = try await perform(current)
                #endif
            } catch let failure as WeChatQuery.Failure {
                issue = failure.rawValue
            } catch { issue = "sync_failed" }
            await hub.refreshAndWait()
            let (latest, updated) = await Task.detached { (Self.scope(id, root:root), Self.receiptFile(id, root)) }.value
            guard valid, latest == scope, let after = item(id), Self.block(after) == nil else { return "access_changed" }
            if let issue, issue != "sync_failed" || updated == file { return issue }
            if issue != nil || after.issue {
                if id == "wechat", let code = after.wechatError, let failure = WeChatQuery.Failure(rawValue:code) {
                    return failure.rawValue
                }
                if let error = after.readFailure { return Self.reason(error) }
                return issue ?? "sync_failed"
            }
            guard let stamp = after.lastSync,
                  stamp > (current.lastSync ?? .distantPast) || (stamp == current.lastSync && updated != nil && updated != file),
                  stamp >= began.addingTimeInterval(-2), stamp <= Date().addingTimeInterval(2)
            else { return "no_fresh_receipt" }
            if id == "codex-remote", after.currentRemoteCodexServers.values.contains(where: {
                $0.failed || ($0.lastSync ?? .distantPast) < began.addingTimeInterval(-2)
            }) { return "partial_remote_sync" }
            hub.markManual(id, alreadyPublished: stamp != current.lastSync)
            return nil
        }
        if let error { return failed(error) }
        guard let stamp = item(id)?.lastSync else { return failed("access_changed") }
        return ["id":id, "status":"synced", "last_sync":MemoryTools.iso(stamp)]
    }

    // These sources atomically replace a success receipt with second precision.
    private nonisolated static func receiptFile(_ id:String, _ root:URL) -> Date? {
        guard ["feishu","github","wechat","messages","whatsapp"].contains(ConnectorAccount.provider(id)) else { return nil }
        let url = root.appendingPathComponent(ConnectorAccount.folder(id) + "/status.json")
        return try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
    }

    private nonisolated static func snapshot(_ ids:[String], root:URL) -> [String:String] {
        var pins = [String:String]()
        for id in ids { pins[id] = scope(id, root:root) }
        return pins
    }

    // No credentials or user-defined options enter the model response.
    nonisolated static func scope(_ id:String, root:URL) -> String? {
        guard let rules = try? ConnectorTiming.load(root), rules[id]?.enabled != false,
              ConnectorAccount(id)?.readable(root) != false else { return nil }
        if id == "wechat", !WeChatSnapshot.permitted(root) { return nil }
        if id == "feishu" || id == "github" {
            let folder = root.appendingPathComponent(id)
            let fm = FileManager.default
            guard fm.fileExists(atPath:folder.appendingPathComponent("settings.json").path),
                  !fm.fileExists(atPath:folder.appendingPathComponent("paused").path),
                  !fm.fileExists(atPath:folder.appendingPathComponent("use-token").path)
                    || ConnectorBridge.binding(root,id,legacy:true) else { return nil }
        }
        let selection = WorkSourceScope.snapshot([id],root:root,dreaming:true)[id]?.signature
        if ConnectorInfo.managedSources.contains(id) || id == "wechat" || ConnectorAccount(id) != nil {
            guard selection != nil else { return nil }
        }
        if ["gmail","imap","notion"].contains(id), !ConnectorBridge.binding(root,id,legacy:true) { return nil }
        let extra = ExtraSource.info(id)?.receipt(root)?.scope
        let chat = WeChatImportScope.dreamScope(id,root:root)
        guard chat != "unreadable" else { return nil }
        var fields = [id, selection ?? "", extra ?? "", chat ?? "", rules[id]?.file ?? ""]
        if let slug = OpenConnector.slug(fromRuntimeID:id) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard let open = OpenConnector.load(slug:slug, root:root), let config = try? encoder.encode(open.config) else { return nil }
            fields.append(config.base64EncodedString())
        }
        let account = ConnectorAccount(id)
        let binding = (account?.directory(root) ?? root)
            .appendingPathComponent("connectors/connections/\(account?.provider ?? id):default.ref")
        if FileManager.default.fileExists(atPath:binding.path) {
            guard let ref = try? LocalConnector.read(binding,max:64) else { return nil }
            fields.append(ref.base64EncodedString())
        }
        return WorkLaunch.digest(fields)
    }

    private static func reason(_ failure:ConnectorReadFailure?) -> String {
        switch failure {
        case .feishuRevoked,.feishuExpired,.feishuLogin,.feishuToken,.mailLogin,.binding: "reauthorize"
        case .access,.calendar: "permission_required"
        case .mailNetwork,.feishuNetwork: "network"
        case .busy,.feishuBusy: "busy"
        case .storage,.damaged,.cache,.schema: "cache_error"
        case .remoteFolder,.remoteEnvironment,.remoteIdentity,.remoteProfileChanged: "check_remote"
        default: "sync_failed"
        }
    }

    private func perform(_ row:ConnectorInfo) async throws -> String? {
        let id = row.id
        if let source = ExtraSource.info(id) {
            guard !SourceRefresh.shared.active.contains(id) else { return "busy" }
            return await SourceRefresh.shared.refresh(source, root:hub.root) ? nil : "source_refresh_failed"
        }
        if let open = row.openConnector {
            guard !OpenConnectorRefresh.shared.active.contains(id) else { return "busy" }
            return await OpenConnectorRefresh.shared.sync(open, root:hub.root) ? nil : "extension_refresh_failed"
        }
        if id == "calendar", EKEventStore.authorizationStatus(for:.event) != .fullAccess { return "permission_required" }
        let action: ConnectorAction
        if id == "eml", let path = row.timing.file { action = .eml(URL(fileURLWithPath:path)) }
        else if let args = row.manualSyncArguments { action = .refresh(args) }
        else { return "manual_import" }
        let (ok,failure) = try await hub.runConfigured(action, id:id, project:app.projectRoot)
        if ok { return nil }
        return Self.reason(failure)
    }
}
