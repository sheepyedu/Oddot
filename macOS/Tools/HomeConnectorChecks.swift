import Foundation

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Only use check-home-connectors.sh")
#endif
@main @MainActor enum HomeConnectorChecks {
    typealias Object = [String:Any]
    struct Failure:Error { let label:String }
    static func check(_ value:Bool,_ label:String) throws {
        if !value { throw Failure(label:label) }
    }
    static func main() async {
        MemoryTools.runIfRequested()
        do {
            let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            guard home.deletingLastPathComponent().lastPathComponent.hasPrefix("OddotHomeSync."),
                  home.lastPathComponent.hasPrefix("profile-") else { throw Failure(label:"isolation") }
            try await exercise(home.appendingPathComponent("fixture"))
            print("PASS", OddotEdition.bundleID, "Home connector sync")
        } catch { print("FAIL",error); exit(1) }
    }

    static func capabilities(_ root: URL, items: [ConnectorInfo]) throws {
        struct Case: Decodable {
            let id: String
            let connected, selected, paused, issue, enabled, home, dreaming: Bool
        }
        guard let project = ProcessInfo.processInfo.environment["ODDOT_PROJECT_ROOT"] else {
            throw Failure(label: "missing fixture project")
        }
        let file = URL(fileURLWithPath: project).appendingPathComponent("connector-cases.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        try check(!cases.isEmpty, "empty connector contract")
        func connected(_ id: String) -> ConnectorInfo {
            var row = ConnectorInfo(id, id, id, "", "")
            row.connected = true
            return row
        }
        for fixture in cases {
            var row = connected(fixture.id)
            row.connected = fixture.connected
            row.selected = fixture.selected
            row.paused = fixture.paused
            row.issue = fixture.issue
            let c = row.capabilities
            try check(c.enabled == fixture.enabled && c.home == fixture.home && c.dreaming == fixture.dreaming,
                      "shared capability contract " + row.id)
        }
        let old = try JSONDecoder().decode(ConnectorTiming.self, from: Data(#"{"minutes":20}"#.utf8))
        for id in ConnectorTiming.agentChats.subtracting(["dsh"]) {
            var r = connected(id)
            r.timing = old
            if id == "orca" { r.timing.orcaLink = true }
            try check(r.capabilities.home && !r.dreamEnabled && !r.capabilities.dreaming && r.timing.sessionAccess == nil,
                      "legacy must not grant transcript access or automatic AI import")
            r.timing.sessionAccess = UUID()
            try check(!r.capabilities.dreaming && DreamImports([r],root:root).revisions[id] == nil,"lookup-only")
            r.timing.participatesInDream = true
            r.lastSync = Date()
            try check(r.dreamEnabled && r.capabilities.dreaming && DreamImports([r],root:root).revisions[id] != nil,"opt-in")
            r.timing.participatesInDream = false
            try check(!r.capabilities.dreaming && r.capabilities.home && r.timing.sessionAccess != nil &&
                DreamImports([r],root:root).revisions[id] == nil, "disabling Dream keeps sync and search")
            let data = try JSONEncoder().encode(r.timing)
            try check(try JSONDecoder().decode(ConnectorTiming.self,from:data) == r.timing, "persist independent access")
        }
        let allIDs = Set(ConnectorInfo.allCatalog.map(\.id))
        let previous = Set(ConnectorInfo.catalog.map(\.id)).union(ConnectorInfo.legacyCatalog.map(\.id))
        try check(ConnectorInfo.managedSources == allIDs && allIDs == previous, "all existing source IDs retained")
        for id in allIDs {
            let c = connected(id).capabilities
            try check(c.cache == .managed && MemoryTools.projection(id) != nil, "missing managed cache " + id)
        }
        for id in ["oddot", "local-example", "unknown", "account-feishu-02", "account-zoom-2", "open-../x"] {
            let c = connected(id).capabilities
            try check(c.cache == .none && !c.home && !c.work && !c.dreaming && c.homeSync == .manualImport,
                      "unsupported source " + id)
        }
        let slot = connected("account-feishu-2")
        try check(slot.capabilities.work && slot.capabilities.homeSync == .onDemand &&
                  slot.capabilities.mediaID == slot.id && connected("account-gmail-2").capabilities.mediaID == nil,
                  "additional account capability and media isolation")
        var broken = slot
        broken.issue = true
        try check(!broken.capabilities.home && broken.capabilities.homeSync == .onDemand &&
                  broken.capabilities.work && broken.capabilities.dreaming, "partial cache can be repaired")
        broken.timing.enabled = false
        try check(!broken.enabled && broken.capabilities.homeSync == .disabled, "revoked timing")
        var archive = connected("wechat-export")
        try check(archive.capabilities.cache == .extra && archive.capabilities.mediaID == archive.id &&
                  !archive.capabilities.work && archive.capabilities.homeSync == .onDemand, "installed extra")
        archive.readOnlyArchive = true
        try check(!archive.enabled && archive.capabilities.homeSync == .manualImport, "cross-catalog archive")
        try check(connected("x").capabilities.homeSync == .manualImport &&
                  connected("eml").capabilities.homeSync == .setupRequired &&
                  !connected("orca").enabled, "manual import and required setup")
        for id in RecordingSync.allIDs {
            try check(connected(id).capabilities.homeSync == .interactiveOnly, "recordings require interaction")
        }
        let manifest = OpenConnectorManifest(id: "example", nameZh: "", nameEn: "", scopeZh: "", scopeEn: "",
                                             runtime: .init(type: .declarative, kind: "clipboard"))
        var clipboard = connected("open-example")
        clipboard.openConnector = OpenConnector(slug: "example", manifest: manifest, trust: .localDeveloper,
                                                config: .init(), receipt: nil, failureCode: nil, root: root)
        try check(clipboard.capabilities.homeSync == .interactiveOnly && !clipboard.capabilities.work,
                  "clipboard requires interaction")
        guard var wx = items.first(where: { $0.id == "wechat" }) else { throw Failure(label: "missing WeChat fixture") }
        try check(wx.capabilities.work && wx.capabilities.home && wx.capabilities.dreaming, "authorized snapshot")
        wx.issue = true
        try check(!wx.capabilities.work && !wx.capabilities.home && !wx.capabilities.dreaming &&
                  wx.capabilities.homeSync == .onDemand, "snapshot recovery only")
        wx.wechatDreaming = false
        try check(!wx.capabilities.homeAuthorized && wx.capabilities.homeSync == .wechatAccessRequired,
                  "revoked snapshot")
        let ids = [slot.id, "gmail", "wechat", "wechat-export", "open-example", "oddot", "local-example"]
        for access in [HomeAccess.memory, .full] {
            var chat = HomeChat(access: access, sources: ids, directory: root)
            chat.fixture = root
            let allowed = access == .full ? ids.prefix(5) : ids.prefix(2)
            try check(try chat.memoryArguments().contains("--sources=" + allowed.sorted().joined(separator: ",")),
                      "private scope filter")
        }
        print("PASS", cases.count, "shared cases and macOS cache, sync, media, account and access checks")
    }

    static func rebinding(_ root: URL) throws {
        let fm = FileManager.default
        let ids: Set<String> = ["feishu", "account-feishu-2"]
        for id in ids {
            let folder = root.appendingPathComponent(ConnectorAccount.folder(id))
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("settings.json"))
            try Data().write(to: folder.appendingPathComponent("messages.sqlite3"))
        }
        let legacy = MemoryTools(root: root, includePrivate: true, sources: ids)
        try check(legacy.allowedDatabases == ids, "old Feishu cache")
        for id in ids {
            let folder = root.appendingPathComponent(ConnectorAccount.folder(id))
            let file = folder.appendingPathComponent("global-cli.json")
            let revoked = folder.appendingPathComponent("cli-disconnected")
            let rest = ids.subtracting([id])
            func home() -> String? { HomeConnectorSync.scope(id, root: root) }
            func work() -> WorkSourceScope? { WorkSourceScope.snapshot([id], root: root)[id] }
            let original = home()
            try Data(#"{"profile":"sample","app":"fixture","user":"one"}"#.utf8).write(to: file)
            let pinned = MemoryTools(root: root, includePrivate: true, sources: ids)
            let a = home(), b = work()
            try check(original != nil && a != nil && original != a && b != nil &&
                      legacy.allowedDatabases == rest && pinned.allowedDatabases == ids, "CLI migration " + id)
            try Data(#"{"user":"one","app":"fixture","profile":"sample"}"#.utf8).write(to: file)
            try check(a == home() && b == work(), "stable CLI marker")
            try Data(#"{"profile":"sample","app":"fixture","user":"two"}"#.utf8).write(to: file)
            try check(a != home() && b != work() && pinned.allowedDatabases == rest, "CLI rebind " + id)
            let renewed = MemoryTools(root: root, includePrivate: true, sources: ids)
            try Data().write(to: revoked)
            try check(home() == nil && work() == nil && renewed.allowedDatabases == rest &&
                      MemoryTools.readableProjection(id, root: root) == nil, "CLI disconnect " + id)
            try fm.removeItem(at: revoked)
            for invalid in ["{}", #"{"profile":"-flag","app":"fixture","user":"one"}"#,
                            #"{"profile":"bad\nname","app":"fixture","user":"one"}"#] {
                try Data(invalid.utf8).write(to: file)
                try check(home() == nil && work() == nil, "invalid CLI marker")
            }
            let ref = folder.deletingLastPathComponent().appendingPathComponent("connectors/connections/feishu:default.ref")
            let token = folder.appendingPathComponent("use-token")
            try fm.createDirectory(at: ref.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 97, count: 32).write(to: ref)
            try Data().write(to: token)
            let tokenReader = MemoryTools(root: root, includePrivate: true, sources: ids)
            let tokenScope = work(), firstToken = home()
            try check(home() != nil && tokenScope != nil && tokenReader.allowedDatabases == ids,
                      "valid token ignores obsolete CLI marker")
            try Data(repeating: 98, count: 32).write(to: ref, options: .atomic)
            try check(tokenReader.allowedDatabases == rest && work() == tokenScope && firstToken != home(),
                      "OAuth rotation revokes unsynced reads without changing Work history " + id)
            try Data().write(to: revoked)
            try check(home() == nil && work() == nil, "disconnect precedes token")
            try fm.removeItem(at: revoked)
            try fm.removeItem(at: token)
            try fm.removeItem(at: ref)
            try fm.removeItem(at: file)
            try check(legacy.allowedDatabases == ids && original == home(), "legacy compatibility")
        }
        print("PASS legacy, primary and secondary Feishu binding changes and disconnects")
    }

    static func exercise(_ root:URL) async throws {
        let domain = "fixture." + UUID().uuidString
        let prefs = UserDefaults(suiteName:domain)!
        defer { prefs.removePersistentDomain(forName:domain) }
        let app = OddotStore(dataFolder:root.appendingPathComponent("desktop"),sidebarDefaults:prefs)
        app.homeAccess = .full
        let library = MemoryStore(folder:root.appendingPathComponent("memory"))
        try HomeSyncFixtures.seed(root:root,defaults:prefs)
        let hub = ConnectorHub(defaults:prefs,root:root)
        await hub.refreshAndWait()
        try capabilities(root, items: hub.items)
        try rebinding(root.appendingPathComponent("transition"))
        let enabled = hub.items.filter(\.capabilities.home).map(\.id)
        try check(Set(["feishu","wechat"]).isSubset(of:enabled), "synthetic grants \(enabled)")
        let key = HomeConnectorSync.name
        let channel = AssistantChannel(root:root,id:UUID())
        try channel.open(readPrivateTasks:true)
        defer { channel.close() }
        var calls = [String]()
        hub.homeRefreshFixture = { id in
            calls.append(id)
            do { try HomeSyncFixtures.publish(id,root:root); return nil }
            catch { return "fixture_error" }
        }
        var main = HomeChat(access:.full,sources:[],directory:root)
        main.channelID = channel.id; main.fixture = root; main.mainChat = true
        let approval = "mcp_servers.\(OddotEdition.mcpMemoryServerName).tools.\(key).approval_mode=\"approve\""
        try check(try main.arguments().contains(approval),"noninteractive Home approval")
        let host = try ChatHost(main)
        let list = host.tools!.definitions
        let names = list.compactMap { $0["name"] as? String }
        try check(names.contains(SessionLookup.name),"full-access Home lookup")
        for query: [String:Any] in [["query":"审批"],["source":"claude"],["day":"2026-12-30"],["cursor":UUID().uuidString],
            ["ref":"codex:"+UUID().uuidString+":"+String(repeating:"a",count:24),"around":1]] {
            try SessionLookup.validate(query)
        }
        for query: [String:Any] in [[:],["source":"wechat"],["file":"/tmp"],["source":"../codex"],["exact":true],
            ["ref":"guess"],["around":true],["cursor":UUID().uuidString,"day":"2026-12-30"],["query":String(repeating:"x",count:201)]] {
            try check((try? SessionLookup.validate(query)) == nil, "reject invalid session query")
        }
        let noGrant = try await SessionLookup().call(["query":"demo"],root:root) { [:] }
        try check(noGrant["status"] as? String == "denied", "lookup requires independent consent")
        try check(names.contains(key) && Set(names).count == names.count && Set(names).isDisjoint(with:LiveMCP.toolNames),"tool name collision")
        let prompt = try main.prompt(question:"请查刚才飞书和微信的通知",history:[],attachments:[],english:false)
        try check(prompt.components(separatedBy:key).count == 2,"single policy hint")
        let hint = prompt.split(separator:"\n").first { $0.contains(key) }!
        let schemaBytes = try JSONSerialization.data(withJSONObject:HomeConnectorSync.definition).count
        try check(hint.utf8.count <= 280 && schemaBytes <= 660,"prompt and tool budget")
        print("PASS policy bytes",hint.utf8.count,"tool schema bytes",schemaBytes,"total Home tools",names.count)
        for level in [HomeAccess.selected,.memory,.full] {
            var outside = HomeChat(access:level,sources:[],directory:root)
            outside.fixture=root; outside.channelID=channel.id
            try check(try !outside.arguments().contains(approval),"outside Home approval")
            let regular = try ChatHost(outside)
            let other = regular.tools?.definitions.compactMap {$0["name"] as? String} ?? []
            try check(!other.contains(key) && !other.contains(SessionLookup.name),"non-main exposure")
            let context=try outside.prompt(question:"1+1",history:[],attachments:[],english:true)
            try check(!context.contains(key),"unrelated policy")
        }
        var limited=host.tools!
        limited.memoryOnly=true
        try check(!limited.definitions.contains { $0["name"] as? String == key },"memory panel")
        limited.memoryOnly=false; limited.callbackOnly=true
        try check(!limited.definitions.contains { $0["name"] as? String == key },"work callback")
        for bad:Object in [["sources":[]],["sources":"wechat"],["sources":["../wechat"]],["sources":[false]],
                           ["sources":["feishu"],"job_id":"other"],["job_id":"../"],["all":true],["offset":true],["offset":-1],
                           ["sources":Array(repeating:"feishu",count:9)],["sources":["*"]],["sources":["wechat; whoami"]]] {
            try check((try? AssistantChannel.validate(key,bad)) == nil,"malformed request")
        }
        print("PASS scopes, invalid inputs, no network or sync on tool discovery")
        let server=Task { await channel.serve(app:app,memories:library,connectorHub:hub) { true } }
        defer {server.cancel()}
        let child=try ChannelChecks.Client(root:root,channel:channel.id,full:true,mainChat:true)
        defer {child.stop()}
        try check(try await child.tools().contains(key),"missing stdio tool")
        let status=try await child.call(key,[:])
        let empty = try await child.call(key,["offset":5000])
        try check((empty["sources"] as? [Object])?.isEmpty == true,"catalog pagination")
        let catalog=status["sources"] as? [Object] ?? []
        try check(calls.isEmpty && catalog.filter { $0["can_sync"] as? Bool==true && $0["last_sync"] is String }.count==2,"connected catalog")
        let packet = String(decoding:try JSONSerialization.data(withJSONObject:status),as:UTF8.self)
        try check(!packet.contains("oddot_old") && !packet.contains("peer") && !packet.contains(root.path),"metadata only")
        let batch:Object=["sources":["feishu","wechat","wechat","unknown"]]
        var receipt=try await child.call(key,batch)
        if receipt["status"] as? String == "running" {
            receipt=try await child.call(key,["job_id":receipt["job_id"]!])
        }
        let rows = receipt["results"] as? [Object] ?? []
        try check(receipt["status"] as? String=="partial" && rows.compactMap { $0["status"] as? String } == ["synced","synced","failed"]
                  && calls==["feishu","wechat"],"batch \(receipt)")
        try check(receipt["_scopes"] == nil, "internal scope exposed")
        _ = try await child.call(key,batch)
        try check(calls.count==2,"duplicate submission")
        for source in ["feishu","wechat"] {
            let result=try await child.call("database_search",["source":source,"query":"oddot_fresh_7391"])
            try check(String(describing:result).contains("oddot_fresh_7391"),"same turn search "+source)
        }
        print("PASS stdio discovery, mixed success, deduplication, same-turn Feishu + WeChat database_search")
        func dynamic(_ name:String,_ args:Object) async throws -> Object {
            let response=await Task.detached { await host.invokeAsync(name,args) }.value
            return try JSONSerialization.jsonObject(with:Data(response.0.utf8)) as? Object ?? [:]
        }
        let sync = try await dynamic(key,["sources":["feishu"]])
        try check(sync["status"] as? String=="synced","dynamic single")
        let match=try await dynamic("database_search",["source":"feishu","query":"oddot_fresh_7391"])
        try check(String(describing:match).contains("oddot_fresh_7391"),"dynamic search")
        let settings = root.appendingPathComponent("feishu/settings.json")
        let original = try Data(contentsOf:settings)
        try Data(#"{"ids":["demo"],"uid":"other"}"#.utf8).write(to:settings,options:.atomic)
        _ = try await child.call("database_search",["source":"feishu","query":"oddot_fresh_7391"],error:"source_unavailable")
        try check(try await dynamic(key,["sources":["feishu"]])["error"] != nil,"account switch")
        try original.write(to:settings,options:.atomic)
        let grant = root.appendingPathComponent("connectors/connections/feishu:default.ref")
        let binding = try Data(contentsOf:grant)
        try Data(repeating:98,count:32).write(to:grant,options:.atomic)
        _ = try await child.call("database_search",["source":"feishu","query":"oddot_fresh_7391"],error:"source_unavailable")
        try binding.write(to:grant,options:.atomic)
        hub.setSelected("feishu",false)
        _ = try await child.call("database_search",["source":"feishu","query":"oddot_fresh_7391"],error:"source_unavailable")
        try check(try await dynamic(key,["sources":["feishu"]])["error"] != nil,"cached receipt must expire")
        hub.setSelected("feishu",true)
        print("PASS dynamic tools, revocation and stale receipt rejection")
        func session() -> HomeConnectorSync { HomeConnectorSync(hub:hub,app:app,active:{true}) }
        let single:Object=["sources":["feishu"]]
        func failure(_ r:Object) -> String? { (r["results"] as? [Object])?.first?["reason"] as? String }
        hub.homeRefreshFixture = { _ in nil }
        try check(failure(try await session().call(single))=="no_fresh_receipt","unchanged receipt")
        let offline = session()
        var attempts = 0
        hub.homeRefreshFixture = { _ in attempts += 1; return "network" }
        for _ in 0..<3 { try check(failure(try await offline.call(single))=="network","network failure") }
        try check(attempts == 2,"only one explicit retry")
        hub.homeRefreshFixture = { _ in throw WeChatQuery.Failure.timeout }
        let wx:Object = ["sources":["wechat"]]
        try check(failure(try await session().call(wx))=="timeout","native WeChat timeout")
        hub.homeRefreshFixture = { _ in try? await Task.sleep(for:.milliseconds(2450));return "timeout" }
        let slow=session()
        let pending=try await slow.call(single)
        try check(pending["status"] as? String=="running","missing wait state")
        try check(failure(try await session().call(single))=="busy","parallel refresh")
        let poll:Object=["job_id":pending["job_id"]!]
        try check(try await session().call(poll)["error"] as? String=="unknown_job","cross-turn job")
        try check(failure(try await slow.call(poll))=="timeout","poll timeout")
        hub.homeRefreshFixture = { id in
            try? HomeSyncFixtures.publish(id, root:root)
            try? Data("invalid".utf8).write(to:settings,options:.atomic)
            return nil
        }
        var initial = MemoryTools(root:root,includePrivate:true,sources:["feishu"])
        initial.channel = channel
        initial.mainChat = true
        try check(initial.allowedDatabases.contains("feishu"),"originally available")
        var changed = try await session().call(single)
        try check(failure(changed)=="access_changed","damaged selection")
        initial.synced.record(&changed)
        try check(!initial.allowedDatabases.contains("feishu"),"failed refresh must revoke launch scope")
        try original.write(to:settings,options:.atomic)
        var started = [String]()
        let cancelled = session()
        hub.homeRefreshFixture = { id in
            started.append(id)
            cancelled.cancel()
            return nil
        }
        _ = try await cancelled.call(batch)
        try check(started == ["feishu"],"cancellation must stop the rest of the batch")
        if FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("session-runtime/run.py").path) {
            try HomeSyncFixtures.session(root)
            await hub.refreshAndWait()
            let name = SessionLookup.name
            var policy = ConnectorTiming()
            policy.sessionAccess = UUID()
            try check(hub.setTiming("codex",policy), "session consent")
            let fresh = AssistantChannel(root:root,id:UUID())
            try fresh.open(readPrivateTasks:true)
            defer { fresh.close() }
            let hostTask = Task { await fresh.serve(app:app,memories:library,connectorHub:hub) { true } }
            defer { hostTask.cancel() }
            let lookup = try ChannelChecks.Client(root:root,channel:fresh.id,full:true,mainChat:true)
            defer { lookup.stop() }
            let reply = try await lookup.call(name,["source":"codex","query":"Project"])
            guard let entry = (reply["items"] as? [Object])?.first, let ref = entry["ref"] as? String else {
                throw Failure(label:"session lookup stdio failed \(reply["error"] ?? "no results")")
            }
            try check((entry["preview"] as? [String:String])?["assistant"] == "test answer","rolling preview")
            let read = try await lookup.call(name,["ref":ref])
            try check((read["items"] as? [Object])?.compactMap{$0["role"] as? String} == ["user","assistant"],"session original")
            let file = root.appendingPathComponent("filter/config-v1.json")
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            var filter = ConnectorFilterConfig()
            filter.enabled = true
            filter.enabledSources = ["codex"]
            try JSONEncoder().encode(filter).write(to:file)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            try check(try ConnectorFilterConfig.load(root:root).allowsOriginal("claude"),"unfiltered source")
            let blocked = try await lookup.call(name,["ref":ref],error:"session_access_required")
            try check(blocked["items"] == nil, "filter must not expose original")
            let batch = try DreamInputs.userMessages(root:root,sources:["codex"],start:.distantPast,end:.distantFuture)
            try check(batch.rows.isEmpty && batch.unavailable.isEmpty,"no native read through index filter")
            try FileManager.default.removeItem(at:file)
            policy.sessionAccess = nil
            try check(hub.setTiming("codex",policy),"revoke")
            let denied = try await lookup.call(name,["ref":ref],error:"session_access_required")
            try check(denied["status"] as? String == "denied" && denied["items"] == nil,"reject stale transcript")
            print("PASS Home stdio → live channel → isolated Python → preview and transcript, revoked on same turn")
        }
        app.homeAccess = .selected
        try check((try? await session().call(single))==nil,"revoke full access")
        print("PASS no-op, offline, timeout, busy, independent job ownership and narrowed access")
    }
}
