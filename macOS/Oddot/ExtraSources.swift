import AppKit
import EventKit
import Foundation
import Security
import SwiftUI

struct ExtraSource:Identifiable,Sendable {
    let id:String
    let zh:String
    let en:String
    let scope:String
    let english:String
    static let native = [
        Self(id:"wecom",zh:"企业微信",en:"WeCom",scope:"待办、日程、会议、文档索引与机器人会话",english:"To-dos, calendar, meetings, document index and bot sessions"),
        Self(id:"weread",zh:"微信读书",en:"WeRead",scope:"书架、划线、想法与文档导入",english:"Bookshelf, highlights, notes and import"),
        Self(id:"dida365",zh:"滴答清单",en:"Dida365 / TickTick",scope:"项目清单、收集箱、任务与截止时间",english:"Projects, inbox, tasks and due dates"),
        Self(id:"tencent-docs",zh:"腾讯文档",en:"Tencent Docs",scope:"近期文档索引与官方远程 MCP",english:"Recent documents and official remote MCP"),
        Self(id:"apple-reminders",zh:"提醒事项",en:"Reminders",scope:"Apple · 所选列表",english:"Apple · Selected lists"),
        Self(id:"apple-notes",zh:"备忘录",en:"Notes",scope:"Apple · 所选文件夹",english:"Apple · Selected folders"),
        Self(id:"apple-weather",zh:"天气",en:"Weather",scope:"城市天气直连或快捷指令",english:"Direct city weather or Shortcuts")]
    static let downloads = [
        Self(id:"google-workspace",zh:"Google Workspace",en:"Google Workspace",scope:"云端硬盘、日历或 Gmail",english:"Drive, Calendar or Gmail"),
        Self(id:"ms-teams",zh:"Microsoft Teams",en:"Microsoft Teams",scope:"指定频道或聊天",english:"One channel or chat"),
        Self(id:"linear",zh:"Linear",en:"Linear",scope:"可访问的议题与进度",english:"Accessible issues and status"),
        Self(id:"slack",zh:"Slack",en:"Slack",scope:"指定频道的消息",english:"Selected channel history"),
        Self(id:"wechat-export",zh:"微信",en:"WeChat",scope:"本地桥接自动同步或明文导入",english:"Local bridge sync or plaintext import"),
        Self(id:"amap-maps",zh:"高德地图",en:"Amap Maps",scope:"实时路线、周边地点与导航唤端",english:"Live routes, places and navigation links"),
        Self(id:"caiyun-weather",zh:"彩云天气",en:"Caiyun Weather",scope:"实时气象、空气质量与灾害预警",english:"Live weather, air quality and alerts"),
        Self(id:"mcdonalds",zh:"麦当劳",en:"McDonald's",scope:"附近门店、菜单领券算价与点餐",english:"Stores, menus, coupons and ordering"),
        Self(id:"variflight",zh:"飞常准",en:"VariFlight",scope:"实时航班动态、准点率与空铁联运",english:"Live flight status and rail-air trips"),
        Self(id:"rollinggo-hotel",zh:"RollingGo 酒店",en:"RollingGo Hotel",scope:"全球酒店实时查价与房型政策",english:"Live hotel prices and room policies"),
        Self(id:"cn-bills",zh:"账单与订阅体检",en:"Bills & Subscriptions",scope:"微信与支付宝本地账单离线解析与涨价体检",english:"Offline WeChat & Alipay bill and renewal audit"),
        Self(id:"rail-12306",zh:"12306 高铁余票",en:"12306 Rail Tickets",scope:"匿名只读查车次、余票与参考票价",english:"Anonymous read-only train schedules and seats"),
        Self(id:"didi-ride",zh:"滴滴打车",en:"Didi Ride",scope:"实时叫车、车型预估与路线规划",english:"Live ride hailing, estimates and routes"),
        Self(id:"luckin-coffee",zh:"瑞幸咖啡",en:"Luckin Coffee",scope:"到店自提门店查询、菜单算价与下单",english:"Pickup store lookup, menu pricing and ordering"),
        Self(id:"kuaidi100",zh:"快递 100",en:"Kuaidi100",scope:"实时物流轨迹、时效预估与取件码解析",english:"Live parcel tracking, estimates and pickup SMS"),
        Self(id:"eastmoney",zh:"东方财富妙想",en:"Eastmoney Miaoxiang",scope:"股市基金债券、选股研报与公告",english:"Equities, funds, research and filings"),
        Self(id:"futu-cloud",zh:"富途云端",en:"Futu Cloud",scope:"实时行情、自选股与持仓查询",english:"Live market quotes, watchlists and holdings"),
        Self(id:"qichacha",zh:"企查查",en:"Qichacha",scope:"企业工商、风险司法、知产与董监高查询",english:"Company registry, risk, IP and executive lookup"),
        Self(id:"tianyancha",zh:"天眼查",en:"Tianyancha",scope:"企业图谱、股权穿透与合规尽调",english:"Company graph, ownership and due diligence"),
        Self(id:"aqara-home",zh:"绿米 Aqara",en:"Aqara Home",scope:"家庭设备状态、场景执行与能耗",english:"Smart home devices, scenes and energy"),
        Self(id:"hellobike-hitch",zh:"哈啰顺风车",en:"Hellobike Hitch",scope:"同城与跨城顺风车匹配与路线",english:"Local and intercity carpool matching"),
        Self(id:"ctrip-wendao",zh:"携程问道",en:"Ctrip Wendao",scope:"个人授权码只读查机票、酒店与行程攻略",english:"Read-only flight, hotel and itinerary search"),
        Self(id:"qweather",zh:"和风天气",en:"QWeather",scope:"专属 Host 实时气象、预警与生活指数",english:"Dedicated host live weather, alerts and indices"),
        Self(id:"zhihu-open",zh:"知乎开放平台",en:"Zhihu Open",scope:"问答检索、热榜与公开内容只读",english:"Read-only Q&A search and trending topics"),
        Self(id:"yuque",zh:"语雀",en:"Yuque",scope:"付费或企业空间知识库、文档与小记",english:"Knowledge bases, docs and notes via API token"),
        Self(id:"cubox",zh:"Cubox",en:"Cubox",scope:"网页收藏、高亮标注导入与稍后读保存",english:"Bookmarks, highlights import and read-later save"),
        Self(id:"neodb",zh:"NeoDB",en:"NeoDB",scope:"书影音游播客个人记录官方 REST 同步",english:"Books, movies, music, games and podcasts via REST API"),
        Self(id:"dingtalk",zh:"钉钉",en:"DingTalk",scope:"组织待办、日程与企业文档索引",english:"Organization tasks, calendar and document index"),
        Self(id:"wps365",zh:"WPS 365",en:"WPS 365",scope:"企业云文档索引与协作日程",english:"Enterprise cloud document index and calendar"),
        Self(id:"home-assistant",zh:"Home Assistant 全屋智能",en:"Home Assistant",scope:"经本机 HA 统一控米家、涂鸦、美的、海尔与 Matter",english:"Local smart home hub via Home Assistant and ha-mcp"),
        Self(id:"ezbookkeeping",zh:"个人记账中枢",en:"Personal Ledger",scope:"连接本机自托管 ezBookkeeping 等 MCP 账本",english:"Self-hosted ezBookkeeping or local MCP ledger"),
        Self(id:"health-phr",zh:"健康与体检 PHR",en:"Health & PHR",scope:"本机 Mirobody、Apple Health 与 Garmin 健康档案",english:"Local Mirobody, Apple Health and Garmin archive"),
        Self(id:"webdav-drives",zh:"多网盘只读挂载",en:"WebDAV Drives",scope:"经本机 OpenList 或夸克 WebDAV 只读检索",english:"Read-only search via local OpenList or Quark WebDAV"),
        Self(id:"cn-invoices",zh:"数电与 OFD 发票归档",en:"Invoices & OFD",scope:"离线解析 OFD/数电发票、20 位票号防重与报销汇总",english:"Offline OFD and e-invoice dedup and summary"),
        Self(id:"bilibili-shelf",zh:"B 站收藏快照",en:"Bilibili Shelf",scope:"离线导入 BiliShelf 导出的本地视频收藏清单",english:"Offline BiliShelf favorites snapshot import"),
        Self(id:"xiaoyuzhou-podcast",zh:"小宇宙播客笔记",en:"Xiaoyuzhou Podcast",scope:"免登录解析单集大纲、时间戳章节与热评",english:"Tokenless episode show notes, chapters and comments"),
        Self(id:"social-snapshots",zh:"社交购物与旧笔记快照",en:"Personal Archives",scope:"豆瓣、小红书、京东订单与 Evernote/有道离线导入",english:"Offline Douban, XHS, JD, Evernote and Youdao import"),
        Self(id:"rss-feeds",zh:"通用 RSS / Atom 订阅",en:"RSS & Atom Feeds",scope:"公网 HTTPS 订阅与自建本机私有 RSSHub",english:"Public HTTPS feeds and self-hosted RSSHub"),
        Self(id:"finance-local",zh:"本地多源行情",en:"Local Market MCP",scope:"连接本机 FinanceMCP 或 AKShare-One MCP",english:"Local FinanceMCP or AKShare-One read-only bridge"),
        Self(id:"state-grid",zh:"国网电费",en:"State Grid Power",scope:"本地用电账单快照与周期电量汇总",english:"Offline electricity bill and periodic usage snapshot")]
    static let all=native+downloads
    // The complete registries above also back signature validation and profile migration.
    static let available = OddotEdition.usesFullCatalog ? all :
        OddotEdition.current.extraSourceIDs.compactMap { info($0) }
    static var availableDownloads: [Self] { available.filter(\.thirdParty) }
    static func visibleItems(_ root: URL) -> [ConnectorInfo] {
        let legacy = all.compactMap { source -> ConnectorInfo? in
            guard !available.contains(where: { $0.id == source.id }) else { return nil }
            var row = source.item(root)
            guard row.connected else { return nil }
            // Migration can preserve a receipt and snapshot without the signed
            // definition. Such a receipt never grants the reader access.
            row.readOnlyArchive = !source.installed(root)
            return row
        }
        return available.filter { $0.installed(root) }.map { $0.item(root) } + legacy
    }

    // Validate the entire signed index before curating it. Community guides have
    // no built-in reader and keep their original order after the supported readers.
    static func availablePackages(_ entries: [ExchangePackage]) -> [ExchangePackage] {
        availableDownloads.compactMap { source in entries.first { $0.id == source.id } }
            + entries.filter { $0.builtin == nil }
    }
    static let requiredTokenBacked: Set<String> = [
        "google-workspace", "ms-teams", "linear", "slack",
        "weread", "dida365", "tencent-docs",
        "amap-maps", "caiyun-weather", "mcdonalds", "variflight", "rollinggo-hotel",
        "didi-ride", "luckin-coffee", "kuaidi100", "eastmoney", "futu-cloud",
        "qichacha", "tianyancha", "aqara-home", "hellobike-hitch",
        "ctrip-wendao", "qweather", "zhihu-open", "yuque", "neodb",
    ]
    static let optionalTokenBacked: Set<String> = [
        "cubox", "dingtalk", "wps365",
        "home-assistant", "ezbookkeeping", "health-phr", "webdav-drives", "finance-local",
    ]
    static let tokenBacked: Set<String> = requiredTokenBacked.union(optionalTokenBacked)
    static var ids:Set<String> {Set(all.map(\.id))}
    var thirdParty:Bool {Self.downloads.contains{$0.id==id}}
    var cloud:Bool {Self.tokenBacked.contains(id)}
    var requiresSecret:Bool {Self.requiredTokenBacked.contains(id)}
    static func info(_ id:String)->Self? {all.first{$0.id==id}}
    func location(_ root:URL)->URL {root.appendingPathComponent(id,isDirectory:true)}
    func file(_ root:URL,_ name:String)->URL {location(root).appendingPathComponent(name)}
    struct Receipt:Codable {
        var scope:String
        var count:Int
        var date:Date
        var wechatScope: WeChatImportScope?
    }
    func receipt(_ root:URL)->Receipt? {
        let limit = id == "wechat-export" ? WeChatImportScope.maxBytes : 65536
        guard let bytes=try? LocalConnector.read(file(root,"receipt.json"),max:limit) else{return nil}
        return try? JSONDecoder().decode(Receipt.self,from:bytes)
    }
    func installed(_ root:URL)->Bool {
        if !thirdParty {return true}
        guard let data=try? LocalConnector.read(file(root,"definition.json"),max:262144) else{return false}
        if ExchangePackage.digest(data)==sourceDigests[id] {return true}
        if let sigBytes=try? LocalConnector.read(file(root,"definition.sig"),max:1024),
           let sig=String(data:sigBytes,encoding:.utf8) {
            // A local install belongs to its original schema even after the user switches catalogs.
            return ConnectorMarket.allCases.contains { ExchangePackage.trusted(data, for:self, signature:sig, market:$0) }
        }
        return false
    }
    // Only persist/read compact codes. Never put process output in the UI.
    func failureCode(_ root:URL) -> String? {
        guard let data=try? LocalConnector.read(file(root,"failure"),max:128),
              let code=String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines),
              !code.isEmpty, code.utf8.allSatisfy({ (97...122).contains($0) || $0==95 || (48...57).contains($0) }) else {return nil}
        return code
    }
    func item(_ root:URL)->ConnectorInfo {
        let record=receipt(root)
        var item=ConnectorInfo(id,zh,en,scope,english)
        item.connected=record != nil && FileManager.default.fileExists(atPath:file(root,"snapshot.sqlite3").path)
        item.lastSync=record?.date
        item.issue=FileManager.default.fileExists(atPath:file(root,"failure").path)
        return item
    }
    // Only verified catalog definitions use guide/agent as the Chinese/English pair.
    // Local imports can contain arbitrary user-authored instructions in either field.
    static func catalogGuide(_ guide: String, agent: String, english: Bool) -> String {
        // Localize presentation only. The signed file, helper names and paths must remain intact.
        let previous = NSRegularExpression.escapedPattern(for: ProfileMigration.previousName)
        let text = (english ? agent : guide).replacingOccurrences(
            of: #"(?<![/\w-])\#(previous)(?![\w-])"#, with: "Oddot", options: .regularExpression)
        return OddotLanguage.guide(text, english: english)
    }
    func guide(_ root:URL, en:Bool)->String {
        if thirdParty,installed(root),let data=try? LocalConnector.read(file(root,"definition.json"),max:262144),
           let pkg=try? JSONDecoder().decode(LocalConnector.Package.self,from:data) {
            return Self.catalogGuide(pkg.guide, agent: pkg.agent, english: en)
        }
        guard let dir=Bundle.main.resourceURL else{return ""}
        let text = (try? String(contentsOf:dir.appendingPathComponent("SourceGuides/"+id+"/"+(en ? "en":"zh-Hans")+"-human.md"),encoding:.utf8)) ?? ""
        return OddotLanguage.guide(text, english: en)
    }
    static let keychainService = OddotEdition.keychainPrefix + ".source"
    func keychain(_ root:URL,_ value:String?=nil,remove:Bool=false)throws->String {
        #if ODDOT_SANDBOX
        throw Failure("keychain")
        #else
        let account=WorkLaunch.digest([root.standardizedFileURL.path,id])
        var q:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:Self.keychainService,kSecAttrAccount as String:account]
        if remove {
            let rc=SecItemDelete(q as CFDictionary)
            guard rc==errSecSuccess || rc==errSecItemNotFound else {throw Failure("keychain")}
            return ""
        }
        if let value {
            let changes=[kSecValueData as String:Data(value.utf8)]
            var rc=SecItemUpdate(q as CFDictionary,changes as CFDictionary)
            if rc==errSecItemNotFound {rc=SecItemAdd(q.merging(changes){_,v in v} as CFDictionary,nil)}
            guard rc==errSecSuccess else{throw Failure("keychain")}
            return value
        }
        q[kSecReturnData as String]=true
        var data:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&data)==errSecSuccess,let data=data as? Data else{throw Failure("auth")}
        return String(decoding:data,as:UTF8.self)
        #endif
    }
    struct Failure:Error {
        let code:String
        init(_ code:String){self.code=code}
    }
    // Never consume code, server URLs or process arguments from a downloaded package.
    static func execute(_ path:String,_ args:[String],input:Data?=nil,seconds:Double=90)throws->Data {
        let proc=Process(),out=Pipe(),stream=Pipe()
        proc.executableURL=URL(fileURLWithPath:path)
        proc.arguments=args
        proc.standardOutput=out
        proc.standardError=FileHandle.nullDevice
        proc.standardInput=input == nil ? FileHandle.nullDevice : stream.fileHandleForReading
        proc.environment=["PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"LC_ALL":"en_US.UTF-8"]
            .merging(OddotEdition.connectorEnvironment) { _, isolated in isolated }
        try proc.run()
        let timeout=DispatchWorkItem { if proc.isRunning {proc.terminate()} }
        DispatchQueue.global().asyncAfter(deadline:.now()+seconds,execute:timeout)
        defer { timeout.cancel() }
        if let input {
            DispatchQueue.global().async {
                try? stream.fileHandleForWriting.write(contentsOf:input)
                try? stream.fileHandleForWriting.close()
            }
        }
        let data=out.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard data.count<=64*1024*1024 else {throw Failure("size")}
        guard proc.terminationStatus==0 else {throw Failure("source_read")}
        return data
    }
    static let notesScript = """
    function run(argv) {
      const Notes=Application('Notes'), filter=argv[0], out=[];
      const list=Notes.notes();
      for (const n of list) {
        if (n.passwordProtected()) continue;
        if (filter && n.container().name() !== filter) continue;
        out.push({id:n.id(),time:n.modificationDate().toISOString(),title:n.name(),body:n.plaintext().slice(0,12000)});
      }
      return JSON.stringify(out);
    }
    """
    static func reminders(_ selection:String,interactive:Bool) async throws->[[String:Any]] {
        let db=EKEventStore()
        if EKEventStore.authorizationStatus(for:.reminder) != .fullAccess {
            guard interactive,try await db.requestFullAccessToReminders() else{throw Failure("permission")}
        }
        let calendars=db.calendars(for:.reminder).filter{selection.isEmpty || $0.title==selection}
        guard !calendars.isEmpty else {throw Failure("scope")}
        let predicate=db.predicateForReminders(in:calendars)
        return try await withCheckedThrowingContinuation { result in
            db.fetchReminders(matching:predicate){ [db] items in
                _=db
                guard let items else {
                    let denied=EKEventStore.authorizationStatus(for:.reminder) != .fullAccess
                    result.resume(throwing:Failure(denied ? "permission":"reminders_read"))
                    return
                }
                let rows:[[String:Any]]=items.map { task in
                    let due=task.dueDateComponents.flatMap{Calendar.current.date(from:$0)}?.formatted() ?? ""
                    return ["id":task.calendarItemIdentifier,"time":(task.lastModifiedDate ?? task.creationDate ?? Date()).timeIntervalSince1970,
                            "title":task.title ?? "", "body":[task.isCompleted ? "✓":"○",task.calendar.title,due,task.notes ?? ""].joined(separator:" ")]
                }
                result.resume(returning:rows)
            }
        }
    }
    func authorizeOAuth(clientID:String,clientSecret:String,clientJSON:String,scope:String,tenant:String="organizations") async throws->String {
        guard ["google-workspace","ms-teams","dida365"].contains(id),let resources=Bundle.main.resourceURL else{throw Failure("source")}
        let request:[String:Any]=[
            "action":"oauth","kind":id,"client_id":clientID,"client_secret":clientSecret,
            "client_json":clientJSON,"scope":scope,"tenant":tenant
        ]
        let input=try JSONSerialization.data(withJSONObject:request)
        let data=try Self.execute(ConnectorRuntime.resources.appendingPathComponent("python/bin/python3.12").path,
            ["-I","-S","-B",resources.appendingPathComponent("OddotID/connector_sources.py").path],
            input:input,seconds:300)
        guard let response=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let secret=response["secret"] as? String,!secret.isEmpty else {
            throw Failure((try? JSONSerialization.jsonObject(with:data) as? [String:Any])?["error"] as? String ?? "auth")
        }
        return secret
    }
    static func wechatConversations(path: String) throws -> [WeChatConversation] {
        guard let resources = Bundle.main.resourceURL else { throw Failure("source") }
        let input = ["kind": "wechat-export", "scope": path, "action": "list_chats"]
        let data = try execute(ConnectorRuntime.resources.appendingPathComponent("python/bin/python3.12").path,
            ["-I", "-S", "-B", resources.appendingPathComponent("OddotID/connector_sources.py").path],
            input: try JSONEncoder().encode(input), seconds: 60)
        struct ListResult: Decodable { let chats: [WeChatConversation] }
        return try JSONDecoder().decode(ListResult.self, from: data).chats
    }

    func sync(_ root:URL, scope:String, secret:String, interactive:Bool,
              wechatScope: WeChatImportScope? = nil) async throws {
        guard installed(root),let resources=Bundle.main.resourceURL else {throw Failure("source")}
        let dir=location(root)
        let fm=FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        guard try dir.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {throw Failure("destination")}
        // A failed import never replaces a last-known-good snapshot.
        let staging=dir.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:staging)}
        var request:[String:Any]=["kind":id,"root":staging.path,"scope":scope]
        if requiresSecret {
            request["secret"]=try secret.isEmpty ? keychain(root) : secret
        } else if cloud {
            request["secret"]=secret.isEmpty ? ((try? keychain(root)) ?? "") : secret
        }
        if id=="apple-reminders" {request["rows"]=try await Self.reminders(scope,interactive:interactive)}
        if id=="apple-notes" {
            let data=try Self.execute("/usr/bin/osascript",["-l","JavaScript","-e",Self.notesScript,scope])
            guard let rows=try JSONSerialization.jsonObject(with:data) as? [[String:Any]], scope.isEmpty || !rows.isEmpty else {throw Failure("scope")}
            request["rows"]=rows
        }
        if id=="apple-weather" {
            let trimmed=scope.trimmingCharacters(in:.whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.lowercased()=="shortcut" || trimmed.lowercased().hasPrefix("shortcut:") {
                let output=staging.appendingPathComponent("forecast.txt")
                _=try Self.execute("/usr/bin/shortcuts",["run","Oddot Weather","--output-path",output.path],seconds:35)
                let text=String(decoding:try LocalConnector.read(output,max:100000),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
                guard !text.isEmpty else{throw Failure("empty")}
                let now=Date()
                request["rows"]=[["id":"forecast","time":now.timeIntervalSince1970,"title":"Apple Weather","body":text] as [String:Any]]
            }
        }
        if OddotHookRegistry.shared.hasHandlers(.connectorBeforeStore) {
            let body = try JSONSerialization.data(withJSONObject: request)
            let hooked = try await OddotHookRegistry.shared.run(
                point: .connectorBeforeStore,
                payload: OddotHookPayload(source: id, scope: scope, metadata: ["kind": id], body: body))
            if let replaced = try? JSONSerialization.jsonObject(with: hooked.body) as? [String: Any] {
                request = replaced
            }
        }
        // Enforce the chosen scope after hooks. Timed refreshes reuse the
        // last successful selection, including a deliberately empty allowlist.
        var applied: WeChatImportScope?
        if id == "wechat-export" {
            let last = receipt(root)
            guard request["kind"] as? String == id, request["root"] as? String == staging.path,
                  request["scope"] as? String == scope, request["action"] == nil else { throw Failure("wechat_scope") }
            if wechatScope == nil && last == nil && fm.fileExists(atPath: file(root, "receipt.json").path) {
                throw Failure("wechat_scope")
            }
            let rules = wechatScope ?? last?.wechatScope ?? WeChatImportScope()
            applied = rules
            request["wechatScope"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules))
        }
        let data=try Self.execute(ConnectorRuntime.resources.appendingPathComponent("python/bin/python3.12").path,
            ["-I","-S","-B",resources.appendingPathComponent("OddotID/connector_sources.py").path],
            input:try JSONSerialization.data(withJSONObject:request),seconds:180)
        guard let response=try JSONSerialization.jsonObject(with:data) as? [String:Any],let count=response["count"] as? Int else {
            throw Failure((try? JSONSerialization.jsonObject(with:data) as? [String:Any])?["error"] as? String ?? "format")
        }
        if cloud,let credential=response["updated"] as? String ?? (secret.isEmpty ? nil:secret),!credential.isEmpty {_=try keychain(root,credential)}
        try Task.checkCancellation()
        let source=staging.appendingPathComponent(id+"/snapshot.sqlite3")
        let receiptData = try JSONEncoder().encode(Receipt(scope:scope,count:count,date:Date(),wechatScope:applied))
        let destination = file(root,"snapshot.sqlite3")
        let previous = staging.appendingPathComponent("previous.sqlite3")
        if applied != nil {
            guard receiptData.count <= WeChatImportScope.maxBytes else { throw Failure("size") }
            if fm.fileExists(atPath: destination.path) { try fm.linkItem(at: destination, to: previous) }
        }
        guard rename(source.path,destination.path)==0 else{throw Failure("save")}
        do {
            try receiptData.write(to:file(root,"receipt.json"),options:.atomic)
        } catch {
            if applied != nil {
                if fm.fileExists(atPath: previous.path) { _ = rename(previous.path, destination.path) }
                else { try? fm.removeItem(at: destination) }
            }
            throw Failure("save")
        }
        try? fm.removeItem(at:file(root,"failure"))
        await OddotHookRegistry.shared.emit(
            point: .connectorAfterSync,
            payload: OddotHookPayload(source: id, scope: scope, metadata: ["count": String(count)]))
    }
}
@MainActor final class SourceRefresh:ObservableObject {
    static let shared=SourceRefresh()
    @Published private(set) var active=Set<String>()
    @Published var errors=[String:String]()
    func authorizeWeCom(root:URL,display:@escaping (NSImage)->Void) async throws {
        guard active.insert("wecom").inserted else {throw ExtraSource.Failure("wecom_busy")}
        defer {active.remove("wecom")}
        try await WeComConnection.authorize(root:root,display:display)
        errors["wecom"]=nil
    }
    @discardableResult func refresh(_ source:ExtraSource,root:URL,selection:String?=nil,secret:String="",
                                    wechatScope: WeChatImportScope? = nil) async ->Bool {
        let id=source.id
        guard active.insert(id).inserted else{return false}
        defer {active.remove(id)}
        guard let scope=selection ?? source.receipt(root)?.scope else{return false}
        do {
            try await Task.detached(priority:.utility){
                try await source.sync(root,scope:scope,secret:secret,interactive:selection != nil,wechatScope:wechatScope)
            }.value
            errors[id]=nil
            return true
        } catch {
            let code=(error as? ExtraSource.Failure)?.code ?? "sync"
            errors[id]=code
            try? Data(code.utf8).write(to:source.file(root,"failure"),options:.atomic)
            return false
        }
    }
}
