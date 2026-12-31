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
        let enabled = hub.items.filter { $0.dreamEnabled && !$0.issue }.map(\.id)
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
            try check(!other.contains(key),"non-main exposure")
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
        app.homeAccess = .selected
        try check((try? await session().call(single))==nil,"revoke full access")
        print("PASS no-op, offline, timeout, busy, independent job ownership and narrowed access")
    }
}
