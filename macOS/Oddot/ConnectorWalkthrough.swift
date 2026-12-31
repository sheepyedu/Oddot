import AppKit
import SwiftUI

/// Artwork is curated at build time. A document (including one imported by the
/// user) cannot choose a file, URL or executable. Account and selection examples use sample data. Confirmation dialogs use clean, reviewed Mac captures.
struct ConnectorIllustration: Identifiable, Hashable {
    let id: String
    let zh: String
    let en: String
    var topLevel: Bool = false
    var dialog: Bool { id.hasSuffix("/confirm") }
    func title(_ english: Bool) -> String { english ? en : zh }
    private static let images=NSCache<NSString,NSImage>()
    var picture: NSImage? {
        guard let base = Bundle.main.resourceURL?.resolvingSymlinksInPath() else { return nil }
        let suffix = (id.hasSuffix(".svg") || id.hasSuffix(".png")) ? "" : ".png"
        let file = base.appendingPathComponent("GuideImages/" + id + suffix)
        guard file.path == file.resolvingSymlinksInPath().path else { return nil }
        let key=file.path as NSString
        if let cached=Self.images.object(forKey:key) {return cached}
        guard let loaded=NSImage(contentsOf:file) else{return nil}
        Self.images.setObject(loaded,forKey:key)
        return loaded
    }
}

enum ConnectorWalkthrough {
    struct Part: Identifiable {
        let id: Int
        let value: String
        let entry: Bool
        let figure: ConnectorIllustration?
    }
    static func stepNumber(_ s: String) -> Int? {
        let digits = s.prefix(while: \.isNumber)
        guard (1...3).contains(digits.count), s.dropFirst(digits.count).hasPrefix(". ") else { return nil }
        return Int(digits)
    }
    static let figures: [String: [Int: ConnectorIllustration]] = {
        var table: [String: [Int: ConnectorIllustration]] = [:]
        func add(_ id: String,_ n: Int,_ name: String,_ zh: String,_ en: String) {
            table[id,default: [:]][n] = .init(id:id+"/"+name,zh:zh,en:en)
        }
        add("calendar",3,"request","在日历卡片申请权限","Request calendar access")
        add("calendar",5,"choose","选择要同步的日历","Choose calendars")
        add("browser",3,"profiles","只勾选要同步的浏览器配置","Choose browser profiles")
        add("messages",4,"choose","选择联系人和对话","Choose conversations")
        add("whatsapp",5,"choose","选择私聊和群聊","Choose direct and group conversations")
        add("github",5,"token","在令牌页验证账号","Verify your access token")
        add("github",6,"repositories","核对账号，选择仓库","Choose repositories")
        add("feishu",5,"authorize","可选 · 手动配置浏览器授权","Optional manual browser setup")
        add("feishu",6,"chats","选择飞书会话","Select Feishu chats")
        add("notion",5,"integration","验证连接密钥","Verify your connection")
        add("gmail",3,"oauth","连接 Gmail 账号","Connect your Gmail account")
        add("imap",5,"mailbox","核对收件服务器","Check the mail server")
        add("imap",8,"verify","检查后台授权","Check background access")
        add("zoom",2,"local","核对本地录制目录","Review the recording folder")
        add("zoom",5,"cloud","设置云端会议范围","Choose the cloud date range")
        add("tencent-meeting",4,"directory","核对腾讯会议的录制位置","Check the recording folder")
        add("oddot-pulse",4,"recordings","核对奇异点 Pulse 的 iCloud 目录与待办状态","Review Oddot Pulse iCloud folder and to-do sync")
        add("just-press-record",4,"recordings","核对 iCloud 目录和文件数","Review the iCloud folder and file count")
        add("eml",3,"import","导入一封原始邮件","Import an EML file")
        add("eml",5,"reread","检查后续同步设置","Check the sync interval")
        add("x",4,"archive","从 ZIP 存档导入","Import a ZIP archive")
        add("usage",2,"sync","检查同步间隔","Check the sync interval")
        add("usage",3,"confirm","确认读取最近七天的活动","Confirm the seven-day range")
        add("usage",4,"review","在复盘里显示前台活动","Show app activity in the review")
        add("codex",4,"index","查看线程索引的同步结果","Verify the thread index")
        add("claude",4,"confirm","确认同步 Claude 会话索引","Confirm the Claude session index")
        add("claude",5,"index","核对会话同步结果","Check the session index")
        add("antigravity",4,"confirm","确认同步 Antigravity 会话索引","Confirm the Antigravity session index")
        add("antigravity",3,"schedule","确认定时同步间隔","Check the sync interval")
        add("orca",3,"connect","打开「连接 Orca」","Enable the Orca connection")
        add("oddot",2,"permissions","检查 Mac 系统权限","Review permissions on your Mac")
        add("oddot",5,"background","选择退出后仍要刷新的来源","Choose sources to sync in the background")
        return table
    }()
    private static func parseExtraImage(_ line: String, source: String) -> ConnectorIllustration? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")"),
              let mid = trimmed.range(of: "](../../GuideImages/") else { return nil }
        let caption = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<mid.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rel = String(trimmed[mid.upperBound..<trimmed.index(before: trimmed.endIndex)])
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, String(parts[0]) == source else { return nil }
        let filename = String(parts[1])
        guard !filename.contains(".."),
              filename.range(of: #"^[a-zA-Z0-9._-]+\.(png|svg)\z"#, options: .regularExpression) != nil
        else { return nil }
        let isSVG = filename.hasSuffix(".svg")
        let zhLabel = caption.isEmpty ? (isSVG ? "接入流程" : "界面预览") : caption
        let enLabel = caption.isEmpty ? (isSVG ? "Connection steps" : "UI preview") : caption
        return ConnectorIllustration(id: source + "/" + filename, zh: zhLabel, en: enLabel, topLevel: true)
    }

    static func parts(_ text: String, source: String?) -> [Part] {
        var section = 0
        var result: [Part] = []
        var nextID = 0
        for (i, s) in text.components(separatedBy: "\n\n").enumerated() {
            if i == 0 && s.hasPrefix("# ") { continue }
            if s.hasPrefix("!["), s.contains("](../../GuideImages/") {
                if let source, ExtraSource.ids.contains(source) {
                    for line in s.components(separatedBy: "\n") {
                        if let art = parseExtraImage(line, source: source) {
                            result.append(.init(id: nextID, value: "", entry: false, figure: art))
                            nextID += 1
                        }
                    }
                }
                continue
            }
            if s.hasPrefix("## ") { section += 1 }
            let index = section == 1 ? stepNumber(s) : nil
            let image = index.flatMap { figures[source ?? ""]?[$0] }
            result.append(.init(id: nextID, value: s, entry: result.isEmpty, figure: image))
            nextID += 1
        }
        return result
    }
}

struct GuideFigureCard: View {
    let figure: ConnectorIllustration
    let english: Bool
    let enlarge: () -> Void
    var body: some View {
        if let image = figure.picture {
            Button(action: enlarge) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(nsImage:image).resizable()
                        .aspectRatio(image.size.width/max(image.size.height,1),contentMode:.fit)
                        .frame(maxWidth:figure.dialog ? 286 : .infinity,maxHeight:196)
                        .clipShape(.rect(cornerRadius:figure.dialog ? 33 : 0,style:.circular))
                        .frame(maxWidth: .infinity).background(.background)
                        .clipShape(.rect(cornerRadius: 8))
                    HStack {
                        Text(figure.dialog ? (english ? "Mac screenshot" : "实机截图") : (english ? "Example" : "操作示例")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text(figure.title(english)).font(.callout)
                        Spacer()
                        Image(systemName: "arrow.up.left.and.arrow.down.right").imageScale(.small)
                    }
                }.padding(9).background(.tint.opacity(0.065), in: .rect(cornerRadius: 8))
            }.buttonStyle(.plain).textSelection(.disabled).contentShape(Rectangle())
                .transaction{$0.animation=nil}
                .padding(.leading, figure.topLevel ? 0 : 31)
                .help(english ? "Enlarge example" : "点击放大查看")
                .accessibilityIdentifier("guide.figure."+figure.id)
        }
    }
}

struct GuideImageSheet: View {
    @Environment(\.dismiss) var dismiss
    let figure: ConnectorIllustration
    let english: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(figure.title(english)).font(.headline)
                Spacer()
                Button(english ? "Done":"完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            if let img = figure.picture {
                Image(nsImage:img).resizable().scaledToFit()
                    .frame(maxWidth:figure.dialog ? min(img.size.width, 408) : .infinity,maxHeight:510)
                    .clipShape(.rect(cornerRadius:figure.dialog ? min(img.size.width,408)*0.12 : 0,style:.circular))
                    .frame(maxWidth:.infinity).clipShape(.rect(cornerRadius:10))
            }
        }.padding(20).frame(width:figure.dialog ? 466 : 720)
    }
}

struct ConnectorGuideLinks: View {
    let source: String
    let english: Bool
    struct Route: Identifiable {
        var id: String { target }
        let zh, en, target: String
        init(_ zh:String,_ en:String,_ target:String) { self.zh=zh;self.en=en;self.target=target }
    }
    static let sites: [String:[Route]] = [
        "gmail":[.init("应用专用密码","App passwords","https://myaccount.google.com/apppasswords"),
                 .init("启用 Gmail API","Gmail API","https://console.cloud.google.com/apis/library/gmail.googleapis.com"),
                 .init("设置受众","Audience","https://console.cloud.google.com/auth/audience"),
                 .init("创建客户端","Clients","https://console.cloud.google.com/auth/clients")],
        "github":[.init("GitHub 令牌","GitHub tokens","https://github.com/settings/personal-access-tokens")],
        "notion":[.init("管理 Notion 连接","Notion connections","https://app.notion.com/developers/connections")],
        "feishu":[.init("飞书开放平台","Feishu apps","https://open.feishu.cn/app"),.init("API 调试台","API explorer","https://open.feishu.cn/api-explorer")],
        "zoom":[.init("Zoom 应用市场","Zoom Marketplace","https://marketplace.zoom.us/")],
        "tencent-meeting":[.init("腾讯会议帮助","Tencent Meeting help","https://meeting.tencent.com/support/topic/1548/")],
        "x":[.init("申请数据存档","Request archive","https://x.com/settings/download_your_data")],
        "just-press-record":[.init("iCloud 云盘设置","iCloud Drive setup","https://support.apple.com/118443")],
        "oddot-pulse":[.init("iCloud 云盘设置","iCloud Drive setup","https://support.apple.com/118443")],
        "usage":[.init("完全磁盘访问","Full Disk Access","x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")],
        "oddot":[.init("隐私与安全性","Privacy & Security","x-apple.systempreferences:com.apple.preference.security")],
        "whatsapp":[.init("完全磁盘访问","Full Disk Access","x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")],
        "messages":[.init("完全磁盘访问","Full Disk Access","x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")],
        "browser":[.init("完全磁盘访问","Full Disk Access","x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")],
        "calendar":[.init("日历权限","Calendar access","x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")],
        "imap":[.init("QQ 邮箱网页版","QQ Mail","https://mail.qq.com/"),
                .init("网易 163 邮箱","163 Mail","https://email.163.com/"),
                .init("Apple 专用密码","Apple app passwords","https://support.apple.com/102654")],
        "eml":[.init("下载原始邮件","Download an email","https://support.google.com/mail/answer/9261412")]
    ]
    static let clients = ["calendar":"com.apple.iCal","messages":"com.apple.MobileSMS","eml":"com.apple.mail",
        "browser":"com.apple.Safari","claude":"com.anthropic.claudefordesktop","codex":"com.openai.codex",
        "antigravity":"com.google.antigravity","orca":"com.stablyai.orca","whatsapp":"net.whatsapp.WhatsApp",
        "zoom":"us.zoom.xos","feishu":"com.bytedance.macos.feishu","tencent-meeting":"com.tencent.meeting"]

    /// Deep links for all 91 ExtraSource connectors (separate from built-in `sites` to keep built-in walkthrough invariants intact).
    static let extraSites: [String: [Route]] = [
        // 7 Native ExtraSources
        "wecom": [.init("企业微信开放平台", "WeCom Open Platform", "https://developer.work.weixin.qq.com")],
        "weread": [.init("获取微信读书 API Key", "WeRead API key", "https://weread.qq.com/r/weread-skills")],
        "dida365": [.init("滴答清单开发者后台", "Dida365 developer", "https://developer.dida365.com/manage"),
                    .init("TickTick 开发者后台", "TickTick developer", "https://developer.ticktick.com/manage")],
        "tencent-docs": [.init("腾讯文档 MCP Token", "Tencent Docs MCP", "https://docs.qq.com/open/auth/mcp.html")],
        "apple-reminders": [.init("提醒事项权限", "Reminders access", "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")],
        "apple-notes": [.init("自动化权限", "Automation access", "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")],
        "apple-weather": [.init("Open-Meteo 说明", "Open-Meteo docs", "https://open-meteo.com/")],
        // 84 Catalog ExtraSources
        "google-workspace": [.init("Google 客户端管理", "Google OAuth clients", "https://console.cloud.google.com/auth/clients")],
        "ms-teams": [.init("Microsoft Entra 后台", "Microsoft Entra", "https://entra.microsoft.com/")],
        "linear": [.init("Linear API 密钥", "Linear API keys", "https://linear.app/settings/api")],
        "slack": [.init("Slack 应用管理", "Slack apps", "https://api.slack.com/apps")],
        "wechat-export": [.init("完全磁盘访问", "Full Disk Access", "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")],
        "amap-maps": [.init("高德开放平台控制台", "Amap LBS Console", "https://lbs.amap.com")],
        "caiyun-weather": [.init("彩云天气开放平台", "Caiyun Portal", "https://platform.caiyunapp.com")],
        "mcdonalds": [.init("麦当劳 MCP 开放平台", "McDonald's MCP", "https://open.mcd.cn/mcp")],
        "variflight": [.init("飞友 AI 开放平台", "VariFlight AI", "https://ai.variflight.com")],
        "rollinggo-hotel": [.init("申请 RollingGo Key", "Apply RollingGo Key", "https://rollinggo.store/apply")],
        "cn-bills": [.init("支付宝账单导出说明", "Alipay Web", "https://www.alipay.com")],
        "rail-12306": [.init("12306 官网", "12306 Official", "https://www.12306.cn")],
        "didi-ride": [.init("滴滴 MCP 平台", "Didi MCP", "https://mcp.didichuxing.com")],
        "luckin-coffee": [.init("瑞幸开放平台", "Luckin MCP", "https://open.lkcoffee.com/mcp")],
        "kuaidi100": [.init("百递云开放平台", "Kuaidi100 API", "https://api.kuaidi100.com")],
        "eastmoney": [.init("东方财富妙想 Skills", "Eastmoney Skills", "https://ai.eastmoney.com/skills")],
        "futu-cloud": [.init("富途云端 MCP", "Futu Cloud MCP", "https://mcp.futunn.com/mcp")],
        "qichacha": [.init("企查查开放平台", "Qichacha Portal", "https://agent.qcc.com")],
        "tianyancha": [.init("天眼查开放平台", "Tianyancha Portal", "https://open.tianyancha.com")],
        "aqara-home": [.init("Aqara 开放平台", "Aqara Portal", "https://developer.aqara.com"),
                       .init("Aqara Agent 登录", "Aqara Agent", "https://agent.aqara.com/login")],
        "hellobike-hitch": [.init("哈啰开放平台", "Hellobike Portal", "https://open.hellobike.com")],
        "ctrip-wendao": [.init("携程问道授权页", "Ctrip Wendao", "https://www.ctrip.com/wendao/openclaw")],
        "qweather": [.init("和风天气控制台", "QWeather Console", "https://console.qweather.com")],
        "zhihu-open": [.init("知乎开放平台", "Zhihu OpenAPI", "https://openapi.zhihu.com")],
        "yuque": [.init("语雀 Token 设置", "Yuque Tokens", "https://www.yuque.com/settings/tokens")],
        "cubox": [.init("Cubox 网页端", "Cubox Web", "https://cubox.pro")],
        "neodb": [.init("NeoDB 开发者令牌", "NeoDB Developer", "https://neodb.social/developer/")],
        "dingtalk": [.init("钉钉开放平台", "DingTalk Open", "https://open-dev.dingtalk.com")],
        "wps365": [.init("WPS 开放平台", "WPS Open", "https://open.wps.cn")],
        "home-assistant": [.init("Home Assistant MCP 文档", "HA MCP Docs", "https://www.home-assistant.io/integrations/mcp_server/")],
        "ezbookkeeping": [.init("ezBookkeeping 项目", "ezBookkeeping GitHub", "https://github.com/mayswind/ezbookkeeping")],
        "health-phr": [.init("Apple 健康导出指引", "Apple Health export", "https://support.apple.com/111776")],
        "webdav-drives": [.init("OpenList 项目", "OpenList GitHub", "https://github.com/OpenListTeam/OpenList")],
        "cn-invoices": [.init("全国统一发票查验", "E-Invoice Verification", "https://inv-veri.chinatax.gov.cn/")],
        "bilibili-shelf": [.init("BiliShelf 导出工具", "BiliShelf", "https://github.com/BiliShelf")],
        "xiaoyuzhou-podcast": [.init("小宇宙官网", "Xiaoyuzhou FM", "https://www.xiaoyuzhoufm.com")],
        "social-snapshots": [.init("本地快照规范", "Catalog Docs", "https://syhy.work/oddot-connectors/")],
        "rss-feeds": [.init("RSSHub 文档", "RSSHub Docs", "https://docs.rsshub.app/")],
        "finance-local": [.init("FinanceMCP 项目", "FinanceMCP GitHub", "https://github.com/guangxiangdebizi/FinanceMCP")],
        "state-grid": [.init("网上国网", "State Grid", "https://www.95598.cn")],
        "flomo": [.init("flomo 导出与官方 MCP", "flomo Export & MCP", "https://v.flomoapp.com/mine/?source=export")],
        "tencent-meeting-mcp": [.init("腾讯会议 AI Skill", "Tencent Meeting AI Skill", "https://meeting.tencent.com/ai-skill/")],
        "feishu-workspace": [.init("飞书开放平台", "Feishu Open Platform", "https://open.feishu.cn/app")],
        "zhihu-mcp": [.init("知乎开发者中心", "Zhihu Developer Profile", "https://developer.zhihu.com/profile")],
        "baidu-maps": [.init("百度地图开放平台", "Baidu Maps Console", "https://lbsyun.baidu.com/apiconsole/key")],
        "tencent-maps": [.init("腾讯位置服务控制台", "Tencent Location Console", "https://lbs.qq.com/dev/console/application/mine")],
        "fliggy": [.init("飞猪 FlyAI 开放平台", "Fliggy FlyAI Portal", "https://open.fly.ai")],
        "flight-master": [.init("航班管家 DAST 控制台", "Flight Master DAST", "https://dast.133.cn")],
        "weibo": [.init("微博 weibo-cli 平台", "Weibo CLI", "https://open.weibo.com/cli")],
        "qq-music": [.init("QQ 音乐官方技能页", "QQ Music Skills", "https://y.qq.com/n/ryqq_v2/qqmusic_skills")],
        "qq-music-community": [.init("qq-music-cli 项目", "qq-music-cli GitHub", "https://github.com/jinhuang712/qq-music-cli")],
        "douyin": [.init("抖音开放平台 CLI", "Douyin Open CLI", "https://developer.open-douyin.com")],
        "ximalaya": [.init("喜马拉雅小雅技能页", "Ximalaya Xiaoya Skill", "https://www.ximalaya.com/xiaoya-skill/index.html")],
        "baidu-netdisk": [.init("百度网盘开放平台", "Baidu Netdisk Docs", "https://pan.baidu.com/union/doc/")],
        "netease-music": [.init("NetEase/skills (ncm-cli)", "NetEase/skills GitHub", "https://github.com/NetEase/skills")],
        "smzdm": [.init("什么值得买海纳 Skills", "SMZDM Haina Skills", "https://ai.zhidemai.com/skills")],
        "huawei-health": [.init("华为 Health Kit", "Huawei Health Kit", "https://developer.huawei.com/consumer/cn/hms/huawei-healthkit/")],
        "rail-12306-trips": [.init("12306-mcp 项目", "12306-mcp GitHub", "https://github.com/Joooook/12306-mcp")],
        "ctrip-trips": [.init("携程个人订单页", "Ctrip Personal Orders", "https://my.ctrip.com")],
        "douban-community": [.init("douban-sync-skill", "douban-sync-skill GitHub", "https://github.com/cosformula/douban-sync-skill")],
        "xiaohongshu-community": [.init("xiaohongshu-mcp 项目", "xiaohongshu-mcp GitHub", "https://github.com/xpzouying/xiaohongshu-mcp")],
        "taobao": [.init("淘宝已买到的宝贝", "Taobao Orders", "https://buyertrade.taobao.com/trade/itemlist/list_bought_items.htm"),
                   .init("Reflow 导出工具", "Reflow GitHub", "https://github.com/FaustDream/Reflow")],
        "jd-orders": [.init("京东订单中心", "JD Order Center", "https://order.jd.com/center/list.action")],
        "pinduoduo": [.init("Reflow 本地导出说明", "Reflow GitHub", "https://github.com/FaustDream/Reflow")],
        "xianyu": [.init("闲鱼官网", "Xianyu Official", "https://www.goofish.com/")],
        "vipshop": [.init("唯品会我的订单", "Vipshop Orders", "https://order.vip.com/order/orderlist")],
        "meituan": [.init("美团官网", "Meituan", "https://www.meituan.com")],
        "eleme": [.init("饿了么官网", "Ele.me", "https://www.ele.me")],
        "dianping": [.init("大众点评官网", "Dianping", "https://www.dianping.com")],
        "dewu": [.init("得物官网", "Dewu", "https://www.dewu.com")],
        "freshippo": [.init("盒马官网", "Freshippo", "https://www.freshippo.com")],
        "suning": [.init("苏宁易购", "Suning", "https://www.suning.com")],
        "sf-express": [.init("顺丰官网查件", "SF Tracking", "https://www.sf-express.com/chn/sc/waybill")],
        "cainiao": [.init("菜鸟官网", "Cainiao", "https://www.cainiao.com")],
        "qunar": [.init("去哪儿个人订单", "Qunar Orders", "https://www.qunar.com")],
        "tongcheng": [.init("同程商旅 TMC", "Tongcheng TMC", "https://tmc.ly.com")],
        "umetrip": [.init("航旅纵横官网", "Umetrip", "https://www.umetrip.com")],
        "dida-chuxing": [.init("嘀嗒出行官网", "Dida Chuxing", "https://www.didachuxing.com")],
        "air-china": [.init("中国国航官网", "Air China", "https://www.airchina.com.cn")],
        "china-southern": [.init("南方航空官网", "China Southern", "https://www.csair.com")],
        "kuaishou": [.init("快手开放平台", "Kuaishou Open", "https://open.kuaishou.com")],
        "toutiao": [.init("ai-news-mcp 项目", "ai-news-mcp GitHub", "https://github.com/xiedeming/ai-news-mcp")],
        "keep-fitness": [.init("Keep 官网", "Keep Fitness", "https://www.gotokeep.com")],
        "bilibili-community": [.init("bilibili/toy 文档", "bilibili/toy GitHub", "https://github.com/bilibili/toy")],
    ]

    static let extraClients: [String: [String]] = [
        "wecom": ["com.tencent.WeWorkMac"],
        "qq-music": ["com.tencent.QQMusicMac"],
        "qq-music-community": ["com.tencent.QQMusicMac"],
        "netease-music": ["com.netease.163music"],
        "dingtalk": ["com.alibaba.DingTalkMac"],
        "wps365": ["com.kingsoft.wpsoffice.mac"],
        "baidu-netdisk": ["com.baidu.BaiduNetdisk-mac"],
        "douyin": ["com.bytedance.douyin.desktop"],
        "bilibili-shelf": ["com.bilibili.bilibiliPC"],
        "bilibili-community": ["com.bilibili.bilibiliPC"],
        "flomo": ["com.flomoapp.mac"],
        "dida365": ["com.TickTick.task.mac", "com.Dida.task.mac"],
        "weread": ["com.tencent.weread"],
        "cubox": ["com.guaiqi.cubox"],
        "yuque": ["com.yuque.app"],
        "ximalaya": ["com.gemd.iting"],
        "slack": ["com.tinyspeck.slackmacgap"],
        "ms-teams": ["com.microsoft.teams2", "com.microsoft.teams"],
        "linear": ["com.linear"],
        "wechat-export": ["com.tencent.xinWeChat"],
        "apple-reminders": ["com.apple.reminders"],
        "apple-notes": ["com.apple.Notes"],
        "apple-weather": ["com.apple.weather"],
        "tencent-meeting-mcp": ["com.tencent.meeting"],
        "feishu-workspace": ["com.bytedance.macos.feishu", "com.electron.lark"],
    ]

    private var resolvedRoutes: [Route] {
        Self.sites[source] ?? Self.extraSites[source] ?? []
    }

    private var resolvedAppURL: URL? {
        if let bid = Self.clients[source], let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            return url
        }
        if let bids = Self.extraClients[source] {
            for bid in bids {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    return url
                }
            }
        }
        return nil
    }

    var body:some View {
        HStack(spacing:14) {
            ForEach(resolvedRoutes) { item in
                if let url=URL(string:item.target) {
                    Link(destination:url) {
                        Label(english ? item.en:item.zh,systemImage:"arrow.up.right.square")
                    }.help(item.target)
                }
            }
            if let path = resolvedAppURL {
                Button {
                    NSWorkspace.shared.openApplication(at:path, configuration:.init()) {_,_ in }
                } label: {
                    Label(english ? "Open app" : "打开应用",systemImage:"macwindow")
                }.buttonStyle(.link).help(path.lastPathComponent)
            }
        }.font(.callout).textSelection(.disabled)
    }
}
