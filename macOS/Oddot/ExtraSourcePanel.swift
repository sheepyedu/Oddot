import SwiftUI
import UniformTypeIdentifiers
import SQLite3

struct ExtraSourcePanel:View {
    @EnvironmentObject private var app:OddotStore
    @ObservedObject private var hub=ConnectorHub.shared
    @ObservedObject private var refresh=SourceRefresh.shared
    @Environment(\.dismiss) private var dismiss
    let source:ExtraSource
    @State private var secret=""
    @State private var scope=""
    @State private var wechatScope = WeChatImportScope()
    @State private var consent=false
    @State private var disconnect=false
    @State private var result=""
    @State private var loaded=false
    @State private var rows:[String]=[]
    @State private var oauthMode=0
    @State private var clientID=""
    @State private var clientSecret=""
    @State private var clientJSONPath=""
    @State private var authorizing=false
    @State private var weatherMode=0
    @State private var wecomLogin=false
    @State private var wecomConfigured=false
    @State private var wecomBound=false
    var item:ConnectorInfo {hub.items.first{$0.id==source.id} ?? source.item(hub.root)}
    var working:Bool {refresh.active.contains(source.id) || authorizing}
    var needsScope:Bool {
        ["ms-teams","slack","wechat-export","wecom","cn-bills","qweather",
         "home-assistant","ezbookkeeping","health-phr","webdav-drives",
         "cn-invoices","bilibili-shelf","xiaoyuzhou-podcast","social-snapshots",
         "rss-feeds","finance-local","state-grid"].contains(source.id)
        || (source.id=="apple-weather" && weatherMode==0)
    }
    func t(_ zh:String,_ en:String)->String {app.t(zh,en)}
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                ConnectorLogo(id:source.id,size:38)
                Text(item.title(app.english)).font(.title2.bold())
                if source.thirdParty {ThirdPartyMark()}
                Spacer()
                if item.connected {
                    Toggle(t("用于奇异点","Use in Oddot"),isOn:Binding(get:{item.selected},set:{hub.setSelected(item.id,$0)})).toggleStyle(.switch)
                }
                Button(t("关闭","Close")){dismiss()}.keyboardShortcut(.cancelAction)
            }
            if source.thirdParty {SourceWarning()}
            ScrollView {
                VStack(alignment:.leading,spacing:12){
                    if item.connected {
                        TimingControl(hub:hub,item:item)
                        if let rec=source.receipt(hub.root){
                            Label("\(rec.count) "+t("条记录","records")+" · "+rec.date.formatted(),systemImage:"checkmark.circle").foregroundStyle(Aizuri.secondary)
                        }
                        if item.enabled {
                            DisclosureGroup(t("最近的本机记录","Recent local records"),isExpanded:$loaded) {
                                ForEach(rows.indices,id:\.self){ i in Text(verbatim:rows[i]).lineLimit(3).frame(maxWidth:.infinity,alignment:.leading).padding(5)}
                            }.task(id:loaded){ if loaded {await preview()} }
                        }
                    }
                    fields.disabled(working).onChange(of:scope){ _,_ in consent=false }
                    if source.thirdParty {
                        Toggle(t("我已核对第三方来源和读取范围。","I verified the third-party source and access scope."),isOn:$consent)
                    }
                    // The standalone Markdown includes the same notice shown above.
                    let guide=source.guide(hub.root,en:app.english).components(separatedBy:"\n").filter {
                        !$0.hasPrefix("来自第三方的连接器。") && !$0.hasPrefix("Third-party connector.")
                    }.joined(separator:"\n")
                    if !guide.isEmpty {
                        ConnectorGuide(text:guide,raw:false,source:source.id)
                    } else {Text(item.scope(app.english))}
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8)
            }
            Divider()
            if !result.isEmpty {
                ScrollView { Text(result).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 48)
            }
            HStack {
                if item.connected || source.thirdParty || wecomBound {
                    Button(item.connected || wecomBound ? t("断开","Disconnect"):t("移除下载","Remove download"),role:.destructive){disconnect=true}.disabled(working)
                }
                Spacer()
                if working {ProgressView().controlSize(.small)}
                Button(item.connected ? t("立即同步","Sync now"):t("连接并同步","Connect and sync")){
                    Task {
                        let ok=await refresh.refresh(source,root:hub.root,selection:scope.trimmingCharacters(in:.whitespacesAndNewlines),
                                                     secret:secret,wechatScope:source.id=="wechat-export" ? wechatScope : nil)
                        secret="";loaded=false;rows=[]
                        await hub.refreshAndWait()
                        if source.id == "wechat-export" {
                            if ok, let receipt = source.receipt(hub.root) {
                                result = t("已按所选范围同步 \(receipt.count) 条消息。", "Synced \(receipt.count) messages in the selected scope.")
                            } else {
                                result = message(refresh.errors[source.id]) + t(" 本次范围未生效。", " The new scope was not applied.")
                            }
                        } else if ok, source.id=="wecom", let receipt=source.receipt(hub.root) {
                            result=receipt.count>0
                                ? t("已同步 \(receipt.count) 条记录。","Synced \(receipt.count) records.")
                                : t("已验证连接，所选范围在本次时间窗内没有记录。","Connection verified. No records in the selected time window.")
                        } else {
                            result=ok ? t("同步完成","Synced"):message(refresh.errors[source.id])
                            if !ok, source.id=="wecom", let prior=source.receipt(hub.root), prior.scope != scope {
                                scope=prior.scope
                                result+="\n"+WeComConnection.retainedScope(prior.scope,english:app.english)
                            }
                        }
                    }
                }.buttonStyle(SheetPrimary()).disabled(working || (source.thirdParty && !consent) || (source.requiresSecret && !item.connected && secret.isEmpty) || (needsScope && scope.isEmpty) || (source.id=="wecom" && !wecomConfigured))
            }.sheetControls()
        }.padding(23).sheetBounds(width: 650, height: 645).sheetTint(app.accent)
            .onAppear {
                scope=source.receipt(hub.root)?.scope ?? (source.id=="google-workspace" ? "drive" : source.id=="dida365" ? "dida365.com" : "")
                if source.id == "wechat-export" {
                    wechatScope = source.receipt(hub.root)?.wechatScope ?? .init()
                }
                if source.id=="wecom" {
                    if scope.isEmpty { scope="todo" }
                    wecomConfigured=WeComConnection.configured(hub.root)
                    wecomBound=WeComConnection.hasBinding(hub.root)
                }
                if source.id=="apple-weather" {
                    if scope.lowercased()=="shortcut" { weatherMode=1 }
                    else { weatherMode=0 }
                }
                if item.issue {result=message(refresh.errors[source.id] ?? source.failureCode(hub.root))}
            }
            .onChange(of:refresh.active.contains(source.id)) { active,nowActive in
                guard active, !nowActive, source.id.hasPrefix("apple-") else {return}
                if let code=refresh.errors[source.id] { result=message(code) }
                else { result=t("同步完成","Synced") }
            }
            .sheet(isPresented:$wecomLogin,onDismiss:{
                wecomBound=WeComConnection.hasBinding(hub.root)
                wecomConfigured=WeComConnection.configured(hub.root)
            }) {
                WeComLoginSheet(root:hub.root,english:app.english) {
                    wecomConfigured=true
                    wecomBound=true
                    result=t("授权已保存。请核对读取范围，再点击同步。","Authorization saved. Check the selected scopes, then sync.")
                }
            }
            .alert(t("清除本机连接与缓存？","Remove the local connection and cache?"),isPresented:$disconnect) {
                Button(t("取消","Cancel"),role:.cancel){}
                Button(t("确认移除","Remove"),role:.destructive){
                    do{
                        guard !working else{return}
                        if source.cloud {_=try source.keychain(hub.root,remove:true)}
                        if source.id=="wecom" { try WeComConnection.forget(hub.root) }
                        let files=item.connected || source.id=="wecom" ? ["receipt.json","snapshot.sqlite3","failure"] : ["definition.json","definition.sig","failure"]
                        for name in files {
                            let file=source.file(hub.root,name)
                            if FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
                        }
                        hub.refresh()
                        dismiss()
                    }catch{result=t("移除失败，请检查本机权限。","Check file and Keychain access.")}
                }
            }
    }
    @ViewBuilder var fields:some View {
        switch source.id {
        case "wecom":
            VStack(alignment:.leading,spacing:9){
                HStack {
                    Label(wecomConfigured ? t("已保存授权","Authorization saved") : t("需要扫码授权","Authorization required"),
                          systemImage:wecomConfigured ? "checkmark.shield.fill":"qrcode.viewfinder")
                        .font(.headline).foregroundStyle(wecomConfigured ? Aizuri.jade : Aizuri.secondary)
                    Spacer()
                    if wecomBound || item.connected {
                        Text(t("如需重新扫码，请先断开。","Disconnect before scanning again."))
                            .font(.caption).foregroundStyle(Aizuri.secondary)
                    } else {
                        Button(t("企业微信扫码","Scan with WeCom")){
                            wecomLogin=true
                        }.accessibilityIdentifier("wecom.authorize")
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 164), alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(WeComConnection.scopes, id:\.0){ option in
                        Toggle(t(option.1,option.2), isOn: Binding(
                            get: { scope.split(separator:",").contains(Substring(option.0)) },
                            set: { enabled in
                                var selected=Set(scope.split(separator:",").map(String.init))
                                if enabled { selected.insert(option.0) } else { selected.remove(option.0) }
                                scope=selected.sorted().joined(separator:",")
                            }
                        )).toggleStyle(.checkbox).accessibilityIdentifier("wecom."+option.0)
                    }
                }
                Text(t("只读所选项目，不含聊天正文。扫码将绑定智能机器人，官方工具随请求向企业微信提供调用链进程名。",
                       "Selected scopes only, no chat text. Scanning pairs a bot. The official client reports calling process names to WeCom."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
                if wecomConfigured, let days = WeComConnection.authorizationAgeDays(hub.root), days >= 6 {
                    Label(t("本次授权已满 \(days) 天，企业微信机器人能力约每 7 天需在后台续期或重新扫码。",
                            "This authorization is \(days) days old. WeCom bot permissions typically expire every 7 days and require renewal or re-scanning."),
                          systemImage: "clock.badge.exclamationmark")
                        .font(.caption).foregroundStyle(Aizuri.warning).fixedSize(horizontal:false,vertical:true)
                }
            }.sheetInset()
        case "weread":
            VStack(alignment:.leading,spacing:8){
                HStack {
                    Link(t("前往微信读书生成 API Key","Get WeRead API key"),destination:URL(string:"https://weread.qq.com/r/weread-skills")!)
                    Spacer()
                }
                TextField(t("可选参数（留空即可；升级网关版本时可填 version=1.0.8）","Optional scope (leave blank; or set version=1.0.8 if required)"),text:$scope).insetField()
                Text(t("免费个人账号扫码即可获取 wrk- 密钥，同步书架、划线与想法（不含加密书全文），也可在首页按需确认导入 Markdown 到书架。",
                       "Scan with a free account to get a wrk- key. Syncs bookshelf, highlights and notes (no DRM book text), and supports confirmed Markdown import."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "dida365":
            VStack(alignment:.leading,spacing:8){
                Picker(t("服务域名","Service host"),selection:$scope){
                    Text("dida365.com").tag("dida365.com")
                    Text("ticktick.com").tag("ticktick.com")
                }.pickerStyle(.segmented)
                Picker("",selection:$oauthMode){
                    Text(t("浏览器一键授权（推荐）","Browser OAuth")).tag(0)
                    Text(t("手动粘贴访问令牌","Manual access token")).tag(1)
                }.labelsHidden().pickerStyle(.segmented)
                if oauthMode==0 {
                    TextField("Client ID",text:$clientID).insetField()
                    SecureField("Client Secret",text:$clientSecret).insetField()
                    HStack {
                        Button(t("在浏览器授权","Authorize in browser")){
                            Task {
                                authorizing=true; defer{authorizing=false}
                                do {
                                    secret=try await source.authorizeOAuth(clientID:clientID.trimmingCharacters(in:.whitespaces),clientSecret:clientSecret.trimmingCharacters(in:.whitespaces),clientJSON:"",scope:scope.isEmpty ? "dida365.com" : scope)
                                    result=t("已获取授权，请点击「连接并同步」。","Authorization ready. Click Connect and sync.")
                                } catch {
                                    result=message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(clientID.trimmingCharacters(in:.whitespaces).isEmpty)
                        Spacer()
                        Link(t("打开开发者后台","Open developer portal"),destination:URL(string:scope=="ticktick.com" ? "https://developer.ticktick.com/manage" : "https://developer.dida365.com/manage")!)
                    }
                    Text(t("使用官方 OpenAPI v1 同步所有项目清单、收集箱任务与截止时间。","Syncs projects, inbox tasks and due dates via official OpenAPI v1."))
                        .font(.caption).foregroundStyle(Aizuri.secondary)
                }
            }
        case "tencent-docs":
            VStack(alignment:.leading,spacing:8){
                HStack {
                    Link(t("前往腾讯文档生成个人 MCP Token","Get Tencent Docs MCP token"),destination:URL(string:"https://docs.qq.com/open/auth/mcp.html")!)
                    Spacer()
                }
                Text(t("直连官方远程 MCP（docs.qq.com），定时同步近期文档索引，并在首页支持按需读写文档、表格、脑图与流程图。",
                       "Connects directly to the official remote MCP (docs.qq.com) for recent document sync and on-demand home tools."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "amap-maps","caiyun-weather","mcdonalds","variflight","rollinggo-hotel":
            VStack(alignment:.leading,spacing:8){
                let portal: (String, String, String) = switch source.id {
                case "amap-maps": ("前往高德开放平台申请 Web 服务 Key","Open Amap developer console","https://lbs.amap.com")
                case "caiyun-weather": ("前往彩云开放平台获取 API Key","Open Caiyun developer portal","https://platform.caiyunapp.com")
                case "mcdonalds": ("前往麦当劳开放平台获取免费 MCP Token","Get free McDonald's MCP token","https://open.mcd.cn/mcp")
                case "variflight": ("前往飞友 AI 开放平台获取 API Key","Open VariFlight AI portal","https://ai.variflight.com")
                default: ("前往 RollingGo 开放中心获取免费 API Key","Open RollingGo portal","https://mcp.rollinggo.cn")
                }
                HStack {
                    Link(t(portal.0,portal.1),destination:URL(string:portal.2)!)
                    Spacer()
                }
                Text(source.id=="mcdonalds"
                     ? t("连接后会校验并缓存官方工具目录；首页查询与领券自动放行，实际建单前将强制弹窗由你确认，付款跳转麦当劳 App 完成。",
                         "Verifies and caches the official tool catalog. Queries run directly; order creation always requires confirmation and payment completes in the app.")
                     : source.id=="variflight"
                     ? t("直连飞常准官方远程 MCP；首页查询默认附加条数与摘要限制以节省体验额度，仅只读查询不支持订票。",
                         "Connects to the official VariFlight remote MCP with default summary limits to protect quota. Read-only queries only.")
                     : t("直连官方远程 Streamable HTTP MCP。连接后自动缓存官方工具目录供首页实时按需调用，密钥仅存在本机钥匙串。",
                         "Connects directly to the official Streamable HTTP MCP. Caches verified tool schemas for on-demand home tools; keys stay in Keychain."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "cn-bills":
            VStack(alignment:.leading,spacing:8){
                Text(t("纯本地离线解析微信账单（.xlsx）与支付宝账单（.csv），零联网、零账号登录、零封号风险；自动识别周期订阅与涨价项。",
                       "Offline local parser for WeChat (.xlsx) and Alipay (.csv) statements. No network, no account login; automatically audits recurring subscriptions and price hikes."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:10){
                    Button(t("选择账单文件","Choose statement file")){
                        let p=NSOpenPanel()
                        p.allowedContentTypes=["xlsx","csv","json","jsonl","ndjson"].compactMap{UTType(filenameExtension:$0)}
                        if p.runModal() == .OK, let path=p.url?.path { scope=path; consent=false }
                    }
                    if !scope.isEmpty {
                        Text(URL(fileURLWithPath:scope).lastPathComponent).lineLimit(1).truncationMode(.middle).help(scope)
                    }
                }
            }
        case "rail-12306":
            VStack(alignment:.leading,spacing:8){
                TextField(t("可选常用路线（如 北京-上海, 杭州-深圳；留空也可直接在首页实时查票）","Optional favorite routes (e.g. Beijing-Shanghai; or leave blank for live home queries)"),text:$scope).insetField()
                Text(t("纯匿名只读查询车次、余票与参考耗时，不登录 12306 个人账号，不支持订票或抢票。",
                       "Anonymous read-only schedule and seat lookup. Never logs into a personal 12306 account and never books tickets."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "didi-ride","luckin-coffee","kuaidi100","eastmoney","futu-cloud","qichacha","tianyancha","aqara-home","hellobike-hitch","ctrip-wendao","zhihu-open","neodb":
            VStack(alignment:.leading,spacing:8){
                let portal: (String, String, String) = switch source.id {
                case "didi-ride": ("前往滴滴开放页获取个人 MCP Key","Get Didi MCP key","https://mcp.didichuxing.com/claw")
                case "luckin-coffee": ("前往瑞幸开放平台获取个人 MCP Token","Get Luckin MCP token","https://open.lkcoffee.com/mcp")
                case "kuaidi100": ("前往百递云开放平台获取 API Key","Open Kuaidi100 portal","https://api.kuaidi100.com")
                case "eastmoney": ("前往东方财富妙想复制 em_api_key","Get Eastmoney API key","https://ai.eastmoney.com/skills")
                case "futu-cloud": ("前往富途云端 MCP 授权页","Open Futu Cloud MCP","https://mcp.futunn.com/mcp")
                case "qichacha": ("前往企查查开放平台获取 Token","Open Qichacha portal","https://agent.qcc.com")
                case "tianyancha": ("前往天眼查开放平台获取 Token","Open Tianyancha portal","https://mcp.tianyancha.com")
                case "aqara-home": ("前往绿米 Aqara 开放页生成 Key","Open Aqara portal","https://agent.aqara.com/login")
                case "hellobike-hitch": ("前往哈啰 AI 开放平台申请 Key","Open Hellobike portal","https://hellohitchapi.hellobike.com")
                case "ctrip-wendao": ("前往携程问道领取个人授权码","Get Ctrip Wendao token","https://www.ctrip.com/wendao/openclaw")
                case "zhihu-open": ("前往知乎开放平台申请 Access Secret","Open Zhihu developer portal","https://developer.zhihu.com")
                default: ("前往 NeoDB 设置生成个人令牌","Open NeoDB settings","https://neodb.social/developer/")
                }
                HStack {
                    Link(t(portal.0,portal.1),destination:URL(string:portal.2)!)
                    Spacer()
                }
                if source.id=="aqara-home" {
                    TextField(t("区域节点（留空默认 ai-echo.aqara.cn；跨区填 agent.aqara.com）","Region host (blank uses ai-echo.aqara.cn; or enter agent.aqara.com)"),text:$scope).insetField()
                } else if source.id=="zhihu-open" {
                    TextField(t("可选检索关键词（留空同步知乎热榜）","Optional search keyword (blank syncs trending list)"),text:$scope).insetField()
                }
                Text(source.id=="didi-ride"
                     ? t("叫车和取消订单涉及真实扣款（含免密支付），奇异点会在执行前强制弹窗由你确认，Key 仅存钥匙串绝不进入对话提示词。",
                         "Ride booking and cancellation can incur charges. Oddot always asks for explicit confirmation; keys stay in Keychain.")
                     : source.id=="luckin-coffee"
                     ? t("仅支持到店自提（不支持外卖），Token 约 30 天需重新领取；奇异点已自动禁用 sampling 协商兼容，下单前强制确认。",
                         "Supports store pickup only; tokens refresh about every 30 days. Sampling is disabled for compatibility and orders require confirmation.")
                     : source.id=="futu-cloud"
                     ? t("建议授权时先仅勾选只读行情与持仓权限（quote:read / trade:read）；任何交易写工具均须二次强确认。",
                         "Grant read-only scopes (quote:read, trade:read) first. Any trade or order action requires explicit confirmation.")
                     : source.id=="ctrip-wendao"
                     ? t("100% 纯只读行程攻略与机酒查询，不支持预订、支付或读取私人携程订单。",
                         "Strictly read-only itinerary, flight and hotel queries. Does not book, pay or read private orders.")
                     : t("直连官方 HTTPS 端点。密钥仅保存在本机钥匙串，写入或高风险操作均须人工确认。",
                         "Connects directly to the official HTTPS endpoint. Credentials stay in Keychain and mutating actions require confirmation."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "qweather":
            VStack(alignment:.leading,spacing:8){
                TextField(t("专属 Host|城市或经纬度（如 abc123.re.qweatherapi.com|北京）","Dedicated host|city or lon,lat (e.g. abc123.re.qweatherapi.com|Beijing)"),text:$scope).insetField()
                HStack {
                    Link(t("打开和风天气控制台","Open QWeather console"),destination:URL(string:"https://console.qweather.com")!)
                    Spacer()
                }
                Text(t("必须使用控制台分配的 .qweatherapi.com 专属域名（旧公共域名已停用）；下方可粘贴 API Key 或 Ed25519 JWT JSON。",
                       "Requires your console .qweatherapi.com dedicated host (legacy public hosts are disabled). Paste an API key or Ed25519 JWT JSON below."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "yuque":
            VStack(alignment:.leading,spacing:8){
                TextField(t("可选企业空间域名（留空默认 www.yuque.com，如 myteam.yuque.com）","Optional team space host (blank uses www.yuque.com)"),text:$scope).insetField()
                HStack {
                    Link(t("前往语雀生成个人/团队 Token","Create Yuque API token"),destination:URL(string:"https://www.yuque.com/settings/tokens")!)
                    Spacer()
                }
                Text(t("语雀平台要求个人付费会员或企业空间团队 Token 方可调用 OpenAPI。",
                       "Yuque requires a paid personal plan or enterprise team token for OpenAPI access."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "cubox","dingtalk","wps365":
            VStack(alignment:.leading,spacing:8){
                HStack(spacing:10){
                    TextField(source.id=="cubox"
                              ? t("留空填 cubox.pro / cubox.cc，或选择本地导出文件","Enter cubox.pro / cubox.cc, or choose a local export file")
                              : source.id=="dingtalk"
                              ? t("填组织 unionId，或选择本地导出的 JSONL 文件","Enter organization unionId, or choose a local JSONL file")
                              : t("留空同步近期云文档，或选择 wps365-cli 导出文件","Leave blank for cloud docs, or choose a local export file"),text:$scope).insetField()
                    Button(t("选择文件","Choose file")){
                        let p=NSOpenPanel()
                        p.allowedContentTypes=["json","jsonl","ndjson","csv","html","md"].compactMap{UTType(filenameExtension:$0)}
                        if p.runModal() == .OK, let path=p.url?.path { scope=path; consent=false }
                    }
                }
                Text(source.id=="cubox"
                     ? t("完整 API 需 Cubox Pro 会员（限 500 次/天）；也可直接导入本地导出的 JSON/HTML/Markdown 收藏文件（下方令牌可留空）。",
                         "Full API requires Cubox Pro (500 calls/day). You can also import local JSON, HTML or Markdown exports without a token.")
                     : t("支持官方组织访问令牌直连，或导入本地离线快照文件（使用本地文件时下方令牌可留空）。",
                         "Supports official organization tokens or local offline snapshot files (leave token blank for local files)."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "home-assistant","ezbookkeeping","webdav-drives","finance-local":
            VStack(alignment:.leading,spacing:8){
                TextField(source.id=="home-assistant"
                          ? t("本机或局域网 HA 地址（如 http://homeassistant.local:8123）","Local or LAN Home Assistant URL (e.g. http://homeassistant.local:8123)")
                          : source.id=="ezbookkeeping"
                          ? t("本机或局域网账本地址（如 http://127.0.0.1:8080）","Local or LAN ledger URL (e.g. http://127.0.0.1:8080)")
                          : source.id=="webdav-drives"
                          ? t("本机或局域网 WebDAV 地址（如 http://127.0.0.1:5244/dav/）","Local or LAN WebDAV URL (e.g. http://127.0.0.1:5244/dav/)")
                          : t("本机或局域网行情 MCP 地址（如 http://127.0.0.1:3000/mcp）","Local or LAN market MCP URL (e.g. http://127.0.0.1:3000/mcp)"),text:$scope).insetField()
                Text(source.id=="home-assistant"
                     ? t("通过你自建的本机 Home Assistant（建议 ha-mcp 开启 redact_secrets=true）统一控制米家、涂鸦、美的、海尔与 Matter 设备；门锁/安防操作强制确认。",
                         "Connects to your local Home Assistant (enable redact_secrets=true in ha-mcp) to control local smart home devices; locks and alarms require confirmation.")
                     : source.id=="webdav-drives"
                     ? t("仅连接本机或局域网 OpenList / 夸克 WebDAV，奇异点严格只读目录与小文本，绝不执行写入或删除。下方凭据可填 用户名:密码（无密码留空）。",
                         "Connects only to local or LAN OpenList / Quark WebDAV in strict read-only mode. Enter user:password below if required.")
                     : t("仅允许本机回环、私网局域网或 HTTPS 端点（自动拦截云元数据地址）；下方令牌按自托管服务需要选填。",
                         "Allows loopback, private LAN or HTTPS endpoints only (blocks metadata IPs). Token below is optional unless required by your server."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "health-phr":
            VStack(alignment:.leading,spacing:8){
                HStack(spacing:10){
                    TextField(t("本地 Apple Health export.xml/CSV 路径，或本机 Mirobody/Garmin MCP 地址","Local Apple Health export.xml/CSV path, or local Mirobody/Garmin MCP URL"),text:$scope).insetField()
                    Button(t("选择文件","Choose file")){
                        let p=NSOpenPanel()
                        p.allowedContentTypes=["xml","csv","json","jsonl","ndjson"].compactMap{UTType(filenameExtension:$0)}
                        if p.runModal() == .OK, let path=p.url?.path { scope=path; consent=false }
                    }
                }
                Text(t("健康与体检数据 100% 留在本地（严格保留本地时区偏移，默认不进入 Work）；仅供个人健康整理，不构成医疗诊断。",
                       "Health records stay 100% local with original timezone offsets preserved and isolated from Work. For personal tracking only, not medical advice."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "cn-invoices","bilibili-shelf","social-snapshots","state-grid":
            VStack(alignment:.leading,spacing:8){
                HStack(spacing:10){
                    Button(t("选择文件或文件夹","Choose file or folder")){
                        let p=NSOpenPanel()
                        p.canChooseDirectories = ["cn-invoices","social-snapshots"].contains(source.id)
                        p.allowedContentTypes=["ofd","json","jsonl","ndjson","csv","enex","md","xml"].compactMap{UTType(filenameExtension:$0)}
                        if p.runModal() == .OK, let path=p.url?.path { scope=path; consent=false }
                    }
                    if !scope.isEmpty {
                        Text(URL(fileURLWithPath:scope).lastPathComponent).lineLimit(1).truncationMode(.middle).help(scope)
                    }
                }
                Text(source.id=="cn-invoices"
                     ? t("纯本地离线解析 .ofd 电子发票与 Invoice-Manager 导出文件，按 20 位发票号自动防重并汇总月度报销总额。",
                         "Offline parser for .ofd e-invoices and Invoice-Manager exports with 20-digit deduplication and monthly summaries.")
                     : source.id=="bilibili-shelf"
                     ? t("离线导入 BiliShelf 导出的本地 JSON/CSV 视频收藏清单，零账号登录、零 412 风控。",
                         "Offline import for BiliShelf JSON/CSV exports with no account login or rate-limit risk.")
                     : source.id=="social-snapshots"
                     ? t("离线导入豆瓣备份、小红书被动收藏 JSON、京东脱敏订单、Evernote .enex 或有道云笔记 Markdown 目录，零封号风险。",
                         "Offline import for Douban, XHS passive JSON, JD sanitized orders, Evernote .enex or Markdown folders with zero ban risk.")
                     : t("纯本地离线导入国网电费 CSV/JSON 快照汇总电量与余额，不保存明文密码、不运行爬虫。",
                         "Offline import for State Grid CSV/JSON statements. Never stores passwords or runs scrapers."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "xiaoyuzhou-podcast","rss-feeds":
            VStack(alignment:.leading,spacing:8){
                TextField(source.id=="xiaoyuzhou-podcast"
                          ? t("小宇宙公开单集链接（可逗号分隔多条，如 https://www.xiaoyuzhoufm.com/episode/...）","Public Xiaoyuzhou episode URLs (comma-separated)")
                          : t("RSS / Atom 订阅链接（逗号分隔，支持公网 HTTPS 或本机私有 RSSHub）","RSS / Atom feed URLs (comma-separated HTTPS or local RSSHub)"),text:$scope).insetField()
                Text(source.id=="xiaoyuzhou-podcast"
                     ? t("免登录解析单集大纲、时间戳章节与热评，零账号风险，也支持在首页按需解析新单集链接。",
                         "Tokenless public episode notes, chapters and top comments with zero account risk.")
                     : t("纯标准 RSS 2.0 / Atom 1.0 只读聚合，支持用户自建私有 RSSHub，最多订阅 20 个源。",
                         "Standard read-only RSS 2.0 / Atom 1.0 reader supporting up to 20 feeds including self-hosted RSSHub."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
        case "apple-reminders","apple-notes":
            TextField(source.id=="apple-notes" ? t("文件夹名称 · 留空读取所有未锁定笔记","Folder name · blank includes all unlocked notes"):t("列表名称 · 留空读取全部可见列表","List name · blank includes all visible lists"),text:$scope).insetField()
        case "google-workspace":
            Picker(t("服务","Service"),selection:$scope){
                Text("Drive").tag("drive");Text("Gmail").tag("gmail");Text("Calendar").tag("calendar")
            }.pickerStyle(.segmented)
        case "apple-weather":
            VStack(alignment:.leading,spacing:8){
                Picker("",selection:$weatherMode){
                    Text(t("城市直连（免配置）","City weather (Zero setup)")).tag(0)
                    Text(t("Apple 快捷指令","Apple Shortcuts")).tag(1)
                }.labelsHidden().pickerStyle(.segmented).onChange(of:weatherMode){ _,next in
                    scope = next==1 ? "shortcut" : (scope=="shortcut" ? "" : scope)
                }
                if weatherMode==0 {
                    TextField(t("输入城市名（如 北京、上海、San Francisco）","City name (e.g. Beijing, Tokyo, San Francisco)"),text:$scope).insetField()
                    HStack(spacing:8){
                        ForEach(["北京","上海","深圳","杭州","San Francisco"],id:\.self){ city in
                            Button(city){scope=city}.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    Text(t("直接通过 Open-Meteo 获取实时天气与未来 3 日预报，输入城市名即可使用。","Fetches current conditions and a 3-day forecast via Open-Meteo—just enter a city name.")).font(.caption).foregroundStyle(Aizuri.secondary)
                } else {
                    HStack{
                        Button(t("打开快捷指令","Open Shortcuts")){NSWorkspace.shared.open(URL(string:"shortcuts://")!)}
                        Text(t("运行名为 Oddot Weather 的快捷指令并读取文本输出。","Runs the shortcut named Oddot Weather and reads its text output.")).font(.caption).foregroundStyle(Aizuri.secondary)
                    }
                }
            }
        case "ms-teams":
            VStack(alignment:.leading,spacing:8){
                TextField(t("聊天或频道链接、聊天 ID 或 团队 ID/频道 ID","Chat/channel link, Chat ID or Team ID/Channel ID"),text:$scope).insetField()
                Picker("",selection:$oauthMode){
                    Text(t("浏览器一键授权（推荐）","Browser OAuth")).tag(0)
                    Text(t("手动粘贴令牌 / JSON","Manual token / JSON")).tag(1)
                }.labelsHidden().pickerStyle(.segmented)
                if oauthMode==0 {
                    TextField("Microsoft Entra Client ID",text:$clientID).insetField()
                    HStack(spacing:8){
                        Text(t("重定向 URI：","Redirect URI:")).font(.caption).foregroundStyle(Aizuri.secondary)
                        Text(verbatim:"http://localhost").font(.system(size:11,design:.monospaced)).textSelection(.enabled)
                        Button(t("复制","Copy")){
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("http://localhost",forType:.string)
                        }.buttonStyle(.link).font(.caption)
                    }
                    HStack{
                        Button(t("在浏览器授权 Microsoft","Authorize with Microsoft")){
                            Task {
                                authorizing=true; defer{authorizing=false}
                                do {
                                    secret=try await source.authorizeOAuth(clientID:clientID.trimmingCharacters(in:.whitespaces),clientSecret:"",clientJSON:"",scope:scope.trimmingCharacters(in:.whitespacesAndNewlines))
                                    result=t("已获取自动续期授权，请勾选下方确认后点「连接并同步」。","Authorization ready. Confirm below and click Connect and sync.")
                                } catch {
                                    result=message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(clientID.trimmingCharacters(in:.whitespaces).isEmpty)
                        Link(t("打开 Microsoft Entra","Open Microsoft Entra"),destination:URL(string:"https://entra.microsoft.com/")!)
                    }
                }
            }
        case "linear":
            HStack{
                Link(t("前往 Linear 生成 API Key","Create Linear API key"),destination:URL(string:"https://linear.app/settings/api")!)
                Spacer()
            }
        case "slack":
            VStack(alignment:.leading,spacing:6){
                TextField(t("频道链接或 ID","Channel link or ID"),text:$scope).insetField()
                Link(t("打开 Slack 应用管理","Open Slack apps"),destination:URL(string:"https://api.slack.com/apps")!)
            }
        case "wechat-export":
            VStack(alignment: .leading, spacing: 8) {
                Text(t(
                    "选择你有权读取的 CSV、JSON、JSONL 或 ChatLab 导出文件（最大 64 MB）。如果已有本地桥接文件，也可以直接选用。同步前请核对会话范围。",
                    "Choose an authorized CSV, JSON, JSONL or ChatLab export (up to 64 MB), or use an existing local bridge file. Review the selected chats before syncing."
                )).font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(t("使用桥接文件", "Use bridge file")) {
                        let bridge = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent(".local/share/oddot-wechat-bridge/messages.jsonl").path
                        if FileManager.default.fileExists(atPath: bridge) {
                            scope = bridge
                            consent = false
                            result = t("已选中本地桥接文件，请勾选下方确认后点「连接并同步」。", "Local bridge file selected. Confirm below and click Connect and sync.")
                        } else {
                            result = t("未找到本地桥接文件。请点「选择导出文件」，导入已授权的会话记录。", "No local bridge file was found. Click Choose export to import authorized conversations.")
                        }
                    }.buttonStyle(.bordered)
                    Button(t("选择导出文件", "Choose export")) {
                        let p = NSOpenPanel()
                        p.allowedContentTypes = ["csv", "json", "jsonl", "ndjson"].compactMap { UTType(filenameExtension: $0) }
                        if p.runModal() == .OK, let path = p.url?.path { scope = path; consent = false }
                    }
                    if !scope.isEmpty {
                        Text(URL(fileURLWithPath: scope).lastPathComponent).lineLimit(1).truncationMode(.middle).help(scope)
                    }
                }
                HStack(spacing: 14) {
                    Link(t("浏览连接器市场", "Open connector catalog"), destination: ConnectorMarket.oddot.base)
                    Link(t("打开完全磁盘访问", "Open Full Disk Access"), destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }.font(.caption)
                WeChatScopeControl(root: hub.root, exportPath: scope, scope: wechatScope) { selection in
                    wechatScope = selection
                    consent = false
                    result = ""
                }
            }
        default:EmptyView()
        }
        if source.id=="google-workspace" {
            Picker("",selection:$oauthMode){
                Text(t("浏览器一键授权（推荐）","Browser OAuth")).tag(0)
                Text(t("手动粘贴令牌 / JSON","Manual token / JSON")).tag(1)
            }.labelsHidden().pickerStyle(.segmented)
            if oauthMode==0 {
                VStack(alignment:.leading,spacing:6){
                    HStack{
                        Button(t("选择 Google 桌面 JSON","Choose Google Desktop JSON")){
                            let p=NSOpenPanel()
                            p.allowedContentTypes=[.json]
                            if p.runModal() == .OK,let path=p.url?.path { clientJSONPath=path }
                        }
                        if !clientJSONPath.isEmpty { Text(URL(fileURLWithPath:clientJSONPath).lastPathComponent).lineLimit(1).font(.caption) }
                        Spacer()
                        Link(t("打开 Google 客户端管理","Open Google clients"),destination:URL(string:"https://console.cloud.google.com/auth/clients")!)
                    }
                    HStack{
                        TextField(t("或填 Client ID（可选）","Or Client ID (optional)"),text:$clientID).insetField()
                        Button(t("在浏览器授权 Google","Authorize with Google")){
                            Task {
                                authorizing=true; defer{authorizing=false}
                                do {
                                    secret=try await source.authorizeOAuth(clientID:clientID.trimmingCharacters(in:.whitespaces),clientSecret:clientSecret.trimmingCharacters(in:.whitespaces),clientJSON:clientJSONPath,scope:scope)
                                    result=t("已获取自动续期授权，请勾选下方确认后点「连接并同步」。","Authorization ready. Confirm below and click Connect and sync.")
                                } catch {
                                    result=message((error as? ExtraSource.Failure)?.code)
                                }
                            }
                        }.disabled(clientJSONPath.isEmpty && clientID.trimmingCharacters(in:.whitespaces).isEmpty)
                    }
                    Text(t("在 Google Auth Platform 的「受众」页点「发布应用」可避免测试态 7 天过期。","Publish the app under Audience in Google Auth Platform to avoid 7-day test expiry.")).font(.caption).foregroundStyle(Aizuri.secondary)
                }
            }
        }
        if source.cloud && (!["google-workspace","ms-teams","dida365"].contains(source.id) || oauthMode==1) {
            SecureField(item.connected ? t("留空沿用钥匙串中的授权","Leave blank to reuse Keychain authorization"):t("访问令牌或授权 JSON · 存在本机钥匙串","Access token or OAuth JSON · saved to Keychain"),text:$secret).insetField()
            Text(t("仅向对应服务的官方接口发送授权。短期令牌到期后需重新授权。","Credentials go only to the selected provider. Temporary tokens expire.")).font(.caption).foregroundStyle(Aizuri.secondary)
        }
    }
    func message(_ code:String?)->String{
        Self.message(code,source:source.id,english:app.english)
    }
    static func message(_ code:String?,source:String,english:Bool)->String {
        func t(_ zh:String,_ en:String)->String {english ? en:zh}
        return switch code {
        case "permission" where source=="apple-reminders":
            t("上次未能读取提醒事项。请在「系统设置 → 隐私与安全性 → 提醒事项」允许奇异点访问，然后重新同步。",
              "Oddot couldn’t read reminders. In System Settings → Privacy & Security → Reminders, allow Oddot access, then sync again.")
        case "reminders_read":
            t("暂时无法读取提醒事项，请在提醒事项中确认列表可见后重试。",
              "Couldn’t load reminders. Check that the list is visible in Reminders and retry.")
        case "permission","source_read":
            switch source {
            case "apple-notes":t("请检查「系统设置 → 隐私与安全性 → 自动化 → 奇异点」中的备忘录权限，然后重试。","Check Notes access under System Settings → Privacy & Security → Automation → Oddot and retry.")
            case "apple-weather":t("请确认「Oddot Weather」快捷指令可运行，或改用城市名。","Check that the Oddot Weather shortcut runs, or use a city name.")
            default:t("无法读取来源，请核对访问权限后重试。","Couldn’t read the source. Check access and retry.")
            }
        case "scope" where source=="apple-reminders":
            t("未找到可见列表，请在提醒事项中核对列表名称。","No matching visible list. Check the list name in Reminders.")
        case "destination","save":
            t("无法保存同步结果，请检查本机存储空间和目录权限。","Couldn’t save the results. Check available space and folder permissions.")
        case "wecom_auth":t("授权已失效。请先断开，再重新扫码并在企业微信确认。","Authorization expired. Disconnect, then scan again and confirm in WeCom.")
        case "wecom_account":t("检测到不同的机器人。请先断开旧连接再更换，避免混入其他企业的数据。","Different bot detected. Disconnect first to avoid mixing organizations.")
        case "wecom_scope":t("请在企业微信核对机器人权限，或减少所选项目后重试。","Check the bot’s permissions or try fewer scopes.")
        case "wecom_missing":t("缺少内置企业微信工具，请重新安装奇异点。","Bundled WeCom tool missing. Reinstall Oddot.")
        case "wecom_identity":t("无法验证文档授权人。请核对身份读取权限或取消文档索引。","Cannot identify the document user. Check identity permissions or deselect Documents.")
        case "wecom_cursor":t("本次数据未读完，已保留原有记录。请减少所选项目后重试。","Incomplete result. The last snapshot was retained. Try a narrower selection.")
        case "network":t("无法连接服务，请确认网络后重试。","Cannot reach the service. Check your network and retry.")
        case "filter_unavailable":t("请检查本机过滤服务。原有记录已保留。","Check the local privacy filter. Previous records were retained.")
        case "auth","keychain": t("检查授权范围、令牌有效期和钥匙串访问。","Check scopes, token expiration and Keychain access.")
        case "rate":t("服务暂时限频，请稍后同步。","Rate limited. Try again later.")
        case "scope":t("未找到该范围，请核对名称或 ID。","Check the selected name or ID.")
        case "weread_upgrade":t("微信读书网关已要求更新版本号。请在上方可选参数填入新版本号（如 version=1.0.8）或升级奇异点后重试。","WeRead gateway requested a newer skill version. Enter version=1.0.8 above or update Oddot and retry.")
        case "doubao_account_blocked":t("检测到扫码账号被策略拦截（21001）。请改用飞书账号扫码，勿使用同手机号的其他关联账号。","Authorization blocked by policy (21001). Scan with your Feishu account instead of a linked non-Feishu account.")
        case "wechat_scope":t("请重新选择微信导入范围。","Please select the WeChat import scope again.")
        case "format","size","empty":t("请核对文件格式、大小或服务返回的内容。","Check the file format, size or service response.")
        default:t("同步未完成，请核对指南中的授权和来源。","Sync did not complete. Review setup and access.")
        }
    }
    func preview() async {
        let root=hub.root,id=source.id
        rows=await Task.detached(priority:.utility){
            (try? MemoryTools.withCache(root:root,file:id+"/snapshot"){db in
                var stmt:OpaquePointer?
                defer{sqlite3_finalize(stmt)}
                var samples=[String]()
                if sqlite3_prepare_v2(db,"SELECT title,substr(body,1,160) FROM events ORDER BY ts DESC LIMIT 5",-1,&stmt,nil)==SQLITE_OK {
                    while sqlite3_step(stmt)==SQLITE_ROW {
                        samples.append(String(cString:sqlite3_column_text(stmt,0))+" · "+String(cString:sqlite3_column_text(stmt,1)))
                    }
                }
                return samples
            }) ?? []
        }.value
    }
}
