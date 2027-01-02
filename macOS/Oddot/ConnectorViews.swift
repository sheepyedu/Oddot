import AppKit
import EventKit
import SwiftUI
import UniformTypeIdentifiers

extension ConnectorInfo {
    fileprivate func stamp(_ en: Bool, detailed: Bool = false) -> String {
        guard let date = lastSync else { return en ? "No successful sync" : "暂无成功记录" }
        let f = DateFormatter()
        f.locale = Locale(identifier: en ? "en_US" : "zh_CN")
        if detailed {
            f.dateFormat = en ? "MMM d, yyyy   HH:mm:ss" : "yyyy 年 M 月 d 日   HH:mm:ss"
        } else if Calendar.current.isDateInToday(date) {
            f.dateFormat = en ? "'Today' HH:mm" : "今天 HH:mm"
        } else if !Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) {
            f.dateFormat = "yyyy-MM-dd HH:mm"
        } else {
            f.dateFormat = en ? "MMM d, HH:mm" : "M 月 d 日 HH:mm"
        }
        return f.string(from: date)
    }
    fileprivate func cadence(_ en: Bool) -> String {
        if readOnlyArchive { return en ? "Read only" : "只读" }
        if paused { return en ? "Paused" : "已暂停" }
        if !selected { return en ? "Disabled" : "已停用" }
        if issue { return RecordingSync.isRecordingSource(id) ? (en ? "Sync issue":"同步异常") : (en ? "Check access" : "需检查") }
        if recordingRunning { return en ? "Transcribing" : "转写中" }
        if recordingInterrupted { return en ? "Ready to resume" : "等待续转" }
        if skippedRecordings>0 {return en ? "Connected · \(skippedRecordings) skipped":"已连接 · 跳过 \(skippedRecordings) 份"}
        if !connected {return en ? "Not connected" : "未连接"}
        if intervalMinutes > 0 && needsSyncLocation { return en ? "Choose a location" : "待确认位置" }
        return intervalTitle(en)
    }
    fileprivate var color: Color {
        if paused || !selected { return Aizuri.caption }
        if issue { return Aizuri.warning }
        if recordingRunning || recordingInterrupted { return Aizuri.lake }
        return timed ? Aizuri.jade : Aizuri.accent
    }
}

struct ConnectorLogo: View {
    @Environment(\.oddotStyle) private var style
    private var flow: Bool { style == .flow }
    let id: String
    init(id: String, size: CGFloat = 42) {
        self.id = ConnectorAccount.provider(id)
        self.size = size
    }
    var size: CGFloat = 42
    private static let icons: [String: NSImage] = {
        let candidates: [String: (bundleIDs: [String], paths: [String])] = [
            "feishu": (["com.bytedance.macos.feishu", "com.electron.lark"], ["/Applications/Feishu.app", "/Applications/Lark.app"]),
            "feishu-workspace": (["com.bytedance.macos.feishu", "com.electron.lark"], ["/Applications/Feishu.app", "/Applications/Lark.app"]),
            "notion": (["notion.id"], ["/Applications/Notion.app"]),
            "github": (["com.github.GitHubClient"], ["/Applications/GitHub Desktop.app"]),
            "whatsapp": (["net.whatsapp.WhatsApp"], ["/Applications/WhatsApp.app"]),
            "zoom": (["us.zoom.xos"], ["/Applications/zoom.us.app"]),
            "tencent-meeting": (["com.tencent.meeting"], ["/Applications/TencentMeeting.app"]),
            "tencent-meeting-mcp": (["com.tencent.meeting"], ["/Applications/TencentMeeting.app"]),
            "claude": (["com.anthropic.claudefordesktop"], ["/Applications/Claude.app"]),
            "antigravity": (["com.google.antigravity"], ["/Applications/Antigravity.app"]),
            "orca": (["com.stablyai.orca"], ["/Applications/Orca.app"]),
            "wechat": (["com.tencent.xinWeChat"], ["/Applications/WeChat.app"]),
            "wechat-export": (["com.tencent.xinWeChat"], ["/Applications/WeChat.app"]),
            "browser": (["com.apple.Safari"], ["/Applications/Safari.app", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"]),
            "just-press-record": (["com.openplanetsoftware.just-press-record-macos"], ["/Applications/Just Press Record.app"]),
            "apple-reminders": (["com.apple.reminders"], ["/System/Applications/Reminders.app"]),
            "apple-notes": (["com.apple.Notes"], ["/System/Applications/Notes.app"]),
            "apple-weather": (["com.apple.weather"], ["/System/Applications/Weather.app"]),
            "calendar": (["com.apple.iCal"], ["/System/Applications/Calendar.app"]),
            "messages": (["com.apple.MobileSMS"], ["/System/Applications/Messages.app"]),
            "imap": (["com.apple.mail"], ["/System/Applications/Mail.app"]),
            "usage": (["com.apple.ActivityMonitor"], ["/System/Applications/Utilities/Activity Monitor.app"]),
            "wecom": (["com.tencent.WeWorkMac"], ["/Applications/WeCom.app", "/Applications/企业微信.app"]),
            "slack": (["com.tinyspeck.slackmacgap"], ["/Applications/Slack.app"]),
            "ms-teams": (["com.microsoft.teams2", "com.microsoft.teams"], ["/Applications/Microsoft Teams.app"]),
            "linear": (["com.linear"], ["/Applications/Linear.app"]),
            "qq-music": (["com.tencent.QQMusicMac"], ["/Applications/QQMusic.app"]),
            "qq-music-community": (["com.tencent.QQMusicMac"], ["/Applications/QQMusic.app"]),
            "netease-music": (["com.netease.163music"], ["/Applications/NeteaseMusic.app"]),
            "dingtalk": (["com.alibaba.DingTalkMac"], ["/Applications/DingTalk.app"]),
            "wps365": (["com.kingsoft.wpsoffice.mac"], ["/Applications/wpsoffice.app", "/Applications/WPS Office.app"]),
            "baidu-netdisk": (["com.baidu.BaiduNetdisk-mac"], ["/Applications/BaiduNetdisk_mac.app", "/Applications/BaiduNetdisk.app"]),
            "douyin": (["com.bytedance.douyin.desktop"], ["/Applications/Douyin.app", "/Applications/抖音.app"]),
            "bilibili-shelf": (["com.bilibili.bilibiliPC"], ["/Applications/Bilibili.app"]),
            "bilibili-community": (["com.bilibili.bilibiliPC"], ["/Applications/Bilibili.app"]),
            "flomo": (["com.flomoapp.mac"], ["/Applications/flomo.app"]),
            "dida365": (["com.TickTick.task.mac", "com.Dida.task.mac"], ["/Applications/TickTick.app", "/Applications/Dida.app"]),
            "weread": (["com.tencent.weread"], ["/Applications/WeRead.app", "/Applications/微信读书.app"]),
            "cubox": (["com.guaiqi.cubox"], ["/Applications/Cubox.app"]),
            "yuque": (["com.yuque.app"], ["/Applications/Yuque.app", "/Applications/语雀.app"]),
            "ximalaya": (["com.gemd.iting"], ["/Applications/Ximalaya.app", "/Applications/喜马拉雅.app"]),
        ]
        var resolved = [String: NSImage]()
        let fm = FileManager.default
        let ws = NSWorkspace.shared
        for (id, spec) in candidates {
            var foundPath: String?
            for bid in spec.bundleIDs {
                if let url = ws.urlForApplication(withBundleIdentifier: bid) {
                    foundPath = url.path
                    break
                }
            }
            if foundPath == nil {
                for path in spec.paths where fm.fileExists(atPath: path) {
                    foundPath = path
                    break
                }
            }
            if let foundPath {
                resolved[id] = ws.icon(forFile: foundPath)
            }
        }
        return resolved
    }()

    @ViewBuilder private var mark: some View {
        if id == "gmail" {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.23).fill(flow ? Color.white : Aizuri.daylight)
                Canvas { ctx, sz in
                    for (color, a, b, c, d) in [
                        (flow ? Color.blue : Aizuri.azurite, 0.18, 0.78, 0.18, 0.32), (flow ? Color.green : Aizuri.celadon, 0.82, 0.78, 0.82, 0.32),
                        (flow ? Color.red : Aizuri.indigo, 0.18, 0.32, 0.5, 0.56), (flow ? Color.red : Aizuri.indigo, 0.5, 0.56, 0.82, 0.32),
                        (flow ? Color.orange : Aizuri.azurite, 0.82, 0.32, 0.82, 0.45),
                    ] {
                        var line = Path()
                        line.move(to: CGPoint(x: sz.width * a, y: sz.height * b))
                        line.addLine(to: CGPoint(x: sz.width * c, y: sz.height * d))
                        ctx.stroke(
                            line, with: .color(color),
                            style: StrokeStyle(lineWidth: sz.width * 0.135, lineCap: .round))
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.23)
                    .strokeBorder(flow ? Color.primary.opacity(0.14) : Aizuri.outline.opacity(0.45), lineWidth: 0.75)
            )
        } else if id == "oddot-pulse" {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.23).fill(
                    LinearGradient(
                        colors: flow ? [Color(red: 0.96, green: 0.29, blue: 0.42), Color(red: 0.42, green: 0.24, blue: 0.89)]
                                     : [Aizuri.azurite, Aizuri.indigo],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(flow ? Color.white : Aizuri.washi)
            }
            .overlay(
                RoundedRectangle(cornerRadius: size * (flow ? 0.23 : 0.20))
                    .strokeBorder(flow ? Color.clear : Aizuri.outline.opacity(0.35), lineWidth: 0.75)
            )
        } else if id == "x" {
            RoundedRectangle(cornerRadius: size * (flow ? 0.23 : 0.20)).fill(flow ? Color.black : Aizuri.indigo)
                .overlay(Text("𝕏").font(.system(size: size * 0.67, weight: .medium)).foregroundStyle(flow ? Color.white : Aizuri.washi))
                .overlay(
                    RoundedRectangle(cornerRadius: size * (flow ? 0.23 : 0.20))
                        .strokeBorder(flow ? Color.white.opacity(0.18) : Aizuri.outline.opacity(0.35), lineWidth: 0.75)
                )
        } else {
            let symbol =
                [
                    "oddot": "slider.horizontal.3", "imap": "at", "eml": "envelope.open.fill",
                    "github": "arrow.triangle.branch", "notion": "doc.richtext.fill",
                    "whatsapp": "phone.bubble.fill", "feishu": "paperplane.fill",
                    "tencent-meeting": "person.crop.rectangle.stack.fill", "usage": "waveform.path.ecg",
                    "orca": "square.stack.3d.up", "claude": "sunburst.fill", "antigravity": "triangle.fill",
                    "calendar": "calendar", "just-press-record": "waveform",
                    "wechat": "bubble.left.and.bubble.right.fill", "browser": "safari", "zoom": "video.fill",
                    "messages": "message.fill",
                    "google-workspace":"square.grid.2x2.fill","ms-teams":"person.2.fill",
                    "linear":"chart.bar.fill","slack":"number","wechat-export":"bubble.left.and.bubble.right.fill",
                    "apple-notes":"note.text","apple-reminders":"list.bullet","apple-weather":"cloud.sun.fill",
                    "wecom":"bubble.left.and.bubble.right.fill",
                    "weread":"book.closed.fill","dida365":"checklist","tencent-docs":"doc.text.fill",
                    "amap-maps":"map.fill","caiyun-weather":"cloud.sun.rain.fill",
                    "mcdonalds":"takeoutbag.and.cup.and.straw.fill","variflight":"airplane",
                    "rollinggo-hotel":"bed.double.fill","cn-bills":"creditcard.fill","rail-12306":"tram.fill",
                    "didi-ride":"car.fill","luckin-coffee":"cup.and.saucer.fill","kuaidi100":"shippingbox.fill",
                    "eastmoney":"chart.line.uptrend.xyaxis","futu-cloud":"chart.xyaxis.line",
                    "qichacha":"building.2.fill","tianyancha":"magnifyingglass.circle.fill",
                    "aqara-home":"homekit","hellobike-hitch":"car.2.fill",
                    "ctrip-wendao":"suitcase.rolling.fill","qweather":"cloud.bolt.rain.fill",
                    "zhihu-open":"questionmark.bubble.fill","yuque":"book.pages.fill",
                    "cubox":"bookmark.fill","neodb":"books.vertical.fill",
                    "dingtalk":"bell.badge.fill","wps365":"doc.on.doc.fill",
                    "home-assistant":"house.fill","ezbookkeeping":"yensign.circle.fill",
                    "health-phr":"heart.text.square.fill","webdav-drives":"externaldrive.connected.to.line.below.fill",
                    "cn-invoices":"doc.plaintext.fill","bilibili-shelf":"play.rectangle.fill",
                    "xiaoyuzhou-podcast":"headphones","social-snapshots":"archivebox.fill",
                    "rss-feeds":"dot.radiowaves.up.forward","finance-local":"chart.bar.xaxis",
                    "state-grid":"bolt.fill",
                    "flomo":"lightbulb.fill","tencent-meeting-mcp":"video.circle.fill",
                    "feishu-workspace":"calendar.badge.clock","zhihu-mcp":"questionmark.circle.fill",
                    "baidu-maps":"map.circle.fill","tencent-maps":"location.circle.fill",
                    "fliggy":"airplane.departure","flight-master":"airplane.circle.fill",
                    "weibo":"bubble.left.and.text.bubble.right.fill","qq-music":"music.note.list",
                    "qq-music-community":"music.quarternote.3","douyin":"play.square.stack.fill",
                    "ximalaya":"headphones.circle.fill","baidu-netdisk":"externaldrive.connected.to.line.below.fill",
                    "netease-music":"music.note.list","smzdm":"tag.fill",
                    "huawei-health":"figure.walk.circle.fill","rail-12306-trips":"ticket.fill",
                    "ctrip-trips":"airplane.departure","douban-community":"text.book.closed.fill",
                    "xiaohongshu-community":"bookmark.square.fill","taobao":"bag.fill",
                    "jd-orders":"shippingbox.fill","pinduoduo":"cart.fill",
                    "xianyu":"tag.fill","vipshop":"gift.fill",
                    "meituan":"takeoutbag.and.cup.and.straw.fill","eleme":"bicycle",
                    "dianping":"fork.knife.circle.fill","dewu":"checkmark.seal.fill",
                    "freshippo":"cart.fill","suning":"wrench.and.screwdriver.fill",
                    "sf-express":"shippingbox.fill","cainiao":"cube.box.fill",
                    "qunar":"airplane.departure","tongcheng":"briefcase.fill",
                    "umetrip":"calendar.badge.clock","dida-chuxing":"car.2.fill",
                    "air-china":"airplane.circle.fill","china-southern":"airplane.circle.fill",
                    "kuaishou":"video.badge.checkmark","toutiao":"newspaper.fill",
                    "keep-fitness":"figure.run.circle.fill","bilibili-community":"play.rectangle.on.rectangle.fill",
                ][id] ?? "square.stack.3d.up.fill"
            if flow {
                let darkInkBrand = Set(["meituan", "xianyu", "fliggy", "suning"]).contains(id)
                let fallback: Color = switch id {
                case "notion": Color(red: 0.14, green: 0.14, blue: 0.16)
                case "github": Color(red: 0.11, green: 0.13, blue: 0.16)
                case "whatsapp": Color(red: 0.15, green: 0.76, blue: 0.37)
                case "messages": Color(red: 0.20, green: 0.78, blue: 0.35)
                case "calendar": Color(red: 0.90, green: 0.24, blue: 0.22)
                case "just-press-record": Color(red: 0.85, green: 0.13, blue: 0.20)
                case "claude": Color(red: 0.85, green: 0.47, blue: 0.31)
                case "antigravity": Color(red: 0.08, green: 0.64, blue: 0.66)
                case "google-workspace": Color(red: 0.26, green: 0.52, blue: 0.96)
                case "wechat", "wechat-export": Color(red: 0.03, green: 0.76, blue: 0.38)
                case "linear": Color(red: 0.24, green: 0.27, blue: 0.52)
                case "slack": Color(red: 0.43, green: 0.14, blue: 0.43)
                case "taobao": Color(red: 1.00, green: 0.31, blue: 0.00)
                case "jd-orders": Color(red: 0.88, green: 0.15, blue: 0.11)
                case "pinduoduo": Color(red: 0.88, green: 0.18, blue: 0.14)
                case "meituan": Color(red: 1.00, green: 0.76, blue: 0.00)
                case "eleme": Color(red: 0.00, green: 0.58, blue: 1.00)
                case "dianping": Color(red: 1.00, green: 0.40, blue: 0.20)
                case "bilibili-shelf", "bilibili-community": Color(red: 0.98, green: 0.45, blue: 0.60)
                case "xiaohongshu-community": Color(red: 1.00, green: 0.14, blue: 0.26)
                case "douban-community": Color(red: 0.00, green: 0.47, blue: 0.13)
                case "keep-fitness": Color(red: 0.14, green: 0.78, blue: 0.54)
                case "flomo": Color(red: 0.18, green: 0.77, blue: 0.46)
                case "sf-express": Color(red: 0.20, green: 0.16, blue: 0.17)
                case "cainiao": Color(red: 0.04, green: 0.42, blue: 0.92)
                case "weibo": Color(red: 0.90, green: 0.22, blue: 0.14)
                case "xianyu": Color(red: 1.00, green: 0.85, blue: 0.00)
                case "vipshop": Color(red: 0.95, green: 0.01, blue: 0.50)
                case "dewu": Color(red: 0.00, green: 0.76, blue: 0.76)
                case "freshippo": Color(red: 0.00, green: 0.65, blue: 1.00)
                case "suning": Color(red: 0.98, green: 0.68, blue: 0.08)
                case "fliggy": Color(red: 1.00, green: 0.80, blue: 0.00)
                case "douyin": Color(red: 0.11, green: 0.12, blue: 0.16)
                case "kuaishou": Color(red: 1.00, green: 0.29, blue: 0.02)
                case "toutiao": Color(red: 0.94, green: 0.25, blue: 0.26)
                case "luckin-coffee": Color(red: 0.09, green: 0.17, blue: 0.43)
                case "mcdonalds": Color(red: 0.85, green: 0.16, blue: 0.11)
                case "netease-music": Color(red: 0.90, green: 0.00, blue: 0.15)
                case "qq-music", "qq-music-community": Color(red: 0.12, green: 0.81, blue: 0.49)
                case "ximalaya": Color(red: 0.97, green: 0.39, blue: 0.26)
                case "yuque": Color(red: 0.00, green: 0.73, blue: 0.42)
                case "home-assistant": Color(red: 0.09, green: 0.74, blue: 0.95)
                case "wecom", "weread", "dida365", "tencent-docs", "amap-maps", "variflight", "qichacha", "tianyancha", "zhihu-open", "dingtalk", "tencent-meeting-mcp", "zhihu-mcp", "baidu-maps", "flight-master", "baidu-netdisk", "umetrip", "dida-chuxing", "china-southern", "feishu-workspace", "tencent-maps": Color(red: 0.12, green: 0.49, blue: 0.99)
                case "eastmoney", "wps365", "health-phr", "smzdm", "huawei-health", "air-china": Color(red: 0.86, green: 0.16, blue: 0.12)
                case "caiyun-weather", "rollinggo-hotel", "rail-12306", "aqara-home", "hellobike-hitch", "qweather", "ctrip-wendao", "webdav-drives", "xiaoyuzhou-podcast", "rail-12306-trips", "ctrip-trips", "qunar": .teal
                case "cn-bills", "ezbookkeeping", "cn-invoices", "state-grid", "finance-local": Color(red: 0.16, green: 0.56, blue: 0.38)
                case "ms-teams", "eml", "cubox", "neodb", "social-snapshots", "tongcheng": .indigo
                case "apple-notes", "didi-ride", "kuaidi100", "rss-feeds", "futu-cloud": .orange
                default: id.hasPrefix("local-") ? .indigo : .blue
                }
                RoundedRectangle(cornerRadius: size * 0.23).fill(
                    id == "sf-express"
                        ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.18, green: 0.18, blue: 0.20), Color(red: 0.76, green: 0.13, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(fallback.gradient)
                )
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.43, weight: darkInkBrand ? .semibold : .regular))
                        .foregroundStyle(darkInkBrand ? Color(red: 0.13, green: 0.12, blue: 0.10) : Color.white)
                )
            } else {
                let fallback: Color = switch id {
                case "github", "notion", "douyin", "sf-express", "luckin-coffee", "orca", "codex": Aizuri.indigo
                case "amap-maps", "baidu-maps", "tencent-maps", "variflight", "flight-master", "fliggy", "ctrip-wendao", "ctrip-trips", "qunar", "umetrip", "air-china", "china-southern", "rail-12306", "rail-12306-trips", "rollinggo-hotel", "dida-chuxing", "hellobike-hitch": Aizuri.azurite
                case "wechat", "wechat-export", "wecom", "whatsapp", "messages", "cn-bills", "ezbookkeeping", "cn-invoices", "state-grid", "yuque", "flomo", "qq-music", "qq-music-community", "douban-community", "keep-fitness", "feishu-workspace", "dewu": Aizuri.jade
                case "ms-teams", "eml", "linear", "tencent-docs", "wps365", "qichacha", "tianyancha", "webdav-drives", "tencent-meeting-mcp", "tencent-meeting", "baidu-netdisk", "tongcheng", "cainiao", "suning", "slack", "feishu", "zoom", "browser": Aizuri.slate
                case "mcdonalds", "jd-orders", "pinduoduo", "weibo", "netease-music", "xiaohongshu-community", "toutiao", "eastmoney", "huawei-health", "just-press-record", "calendar", "smzdm": Aizuri.seal
                case "taobao", "meituan", "dianping", "didi-ride", "kuaidi100", "ximalaya", "kuaishou", "xianyu", "vipshop", "claude", "futu-cloud", "rss-feeds": Aizuri.warning
                case "apple-notes", "apple-reminders", "weread", "dida365", "neodb", "cubox", "health-phr", "social-snapshots", "freshippo", "bilibili-shelf", "bilibili-community", "xiaoyuzhou-podcast": Aizuri.moss
                default: id.hasPrefix("local-") ? Aizuri.secondary : Aizuri.lake
                }
                RoundedRectangle(cornerRadius: size * 0.20).fill(fallback)
                    .overlay(Image(systemName: symbol).font(.system(size: size * 0.43)).foregroundStyle(Aizuri.onAction))
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.20)
                            .strokeBorder(Aizuri.outline.opacity(0.35), lineWidth: 0.75)
                    )
            }
        }
    }
    var body: some View {
        Group {
            if let slug = OpenConnector.slug(fromRuntimeID: id),
               let openConn = OpenConnector.load(slug: slug, root: ConnectorBridge.home) {
                OpenConnectorLogo(
                    manifest: openConn.manifest,
                    packageDir: OpenConnector.packageURL(root: openConn.root, slug: slug),
                    size: size
                )
            } else if id == "codex" {
                WorkBadge(agent: .codex, size: size)
            } else if id == "codex-remote" {
                ZStack(alignment: .bottomTrailing) {
                    WorkBadge(agent: .codex, size: size)
                    Image(systemName: "server.rack")
                        .font(.system(size: size * 0.28, weight: .bold))
                        .foregroundStyle(flow ? Color.white : Aizuri.washi)
                        .padding(size * 0.08)
                        .background(flow ? Color.blue : Aizuri.azurite, in: .rect(cornerRadius: size * (flow ? 0.4 : 0.07)))
                }
            } else if let icon = Self.icons[id] {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit().saturation(flow ? 1 : 0.55).scaleEffect(flow ? 1.2 : 1.12)
            } else {
                mark.shadow(color: .black.opacity(flow ? 0.09 : 0), radius: 2, y: 1)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

enum ConnectorGroup: CaseIterable, Hashable {
    case active, available, media, imports, filter

    func title(_ english: Bool) -> String {
        switch self {
        case .active: english ? "In use" : "正在使用"
        case .available: english ? "Available" : "可使用"
        case .media: english ? "Media" : "媒体处理"
        case .imports: english ? "Import" : "导入连接器"
        case .filter: "Hook"
        }
    }

    func pickerTitle(_ english: Bool, items: [ConnectorInfo], pending: Int) -> String {
        let count: Int
        switch self {
        case .active: count = items.filter(\.connected).count + 1 // Oddot Activity
        case .available: count = items.filter { !$0.connected }.count
        case .media where pending > 0: count = pending
        default: return title(english)
        }
        return "\(title(english))  \(count)"
    }

    func rows(in items: [ConnectorInfo]) -> [ConnectorInfo] {
        let rows = items.filter { $0.group == self }
        // Keep the catalog order within each set, even while receipts refresh.
        return self == .active ? rows.filter(\.enabled) + rows.filter { !$0.enabled } : rows
    }
}

extension ConnectorInfo {
    var canEditUsage: Bool { !paused && !readOnlyArchive }

    var group: ConnectorGroup {
        connected ? .active : .available
    }

    func matches(_ query: String) -> Bool {
        return query.isEmpty
            || (id == "oddot-pulse" && "Oddot Pulse".localizedCaseInsensitiveContains(query))
            || [id, zh, en, enScope, zhScope].joined(separator: " ").localizedCaseInsensitiveContains(query)
    }
}

struct ConnectorsView: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var hub: ConnectorHub
    @ObservedObject private var deepLink = OpenConnectorDeepLink.shared
    @ObservedObject private var media: MediaNavigationBridge
    @ObservedObject private var queue: MediaQueueObserver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: ConnectorInfo?
    @State private var manageServersAfterDismiss = false
    @State private var pausedTour = false
    private var codexGroup: ConnectorGroup { hub.items.first { $0.id == "codex" }?.group ?? .available }
    @State private var query = ""
    @State private var group: ConnectorGroup = .active
    init(importing: Bool = false, hub: ConnectorHub? = nil) {
        let hub = hub ?? .shared
        _hub = ObservedObject(wrappedValue: hub)
        _media = ObservedObject(wrappedValue: hub.mediaBridge)
        _queue = ObservedObject(wrappedValue: hub.mediaQueue)
        _group = State(initialValue: importing ? .imports : .active)
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func open(_ item: ConnectorInfo) {
        if hub.busyID == nil { hub.notice = nil }
        if app.tour.step == .codex && item.id == "codex" { app.tour.move(.connect) }
        selected = item
    }

    @State private var narrowToolbar = false
    private func openMedia() {
        selected = nil
        query = ""
        group = .media
        media.openMediaTab = false
    }

    private var toolbar: some View {
        let layout =
            narrowToolbar
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Picker(app.t("连接状态", "Connection state"), selection: $group) {
                ForEach(ConnectorGroup.allCases, id: \.self) { option in
                    Text(option.pickerTitle(app.english, items: hub.items, pending: queue.totalPending)).tag(option)
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .tourTarget(.available)
            .onChange(of: group) { _, group in
                query = ""
                if group == .available && app.tour.step == .available { app.tour.move(.codex) }
                if group != codexGroup && app.tour.step == .codex { app.tour.move(.available) }
            }
            HStack(spacing: 10) {
                if !narrowToolbar { Spacer(minLength: 0) }
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Aizuri.secondary)
                    TextField(app.t("搜索所有连接器", "Search all"), text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Aizuri.secondary)
                        }.buttonStyle(.plain).help(app.t("清空", "Clear"))
                    }
                }.padding(.horizontal, 12).frame(
                    minWidth: 126, idealWidth: 190, maxWidth: narrowToolbar ? .infinity : 208
                ).frame(height: 32)
                    .background {
                        if app.visualStyle == .flow { Capsule().fill(.quaternary.opacity(0.52)) }
                        else { Color.clear.printSurface(Aizuri.field, radius: 7) }
                    }
                Button(action: openMedia) {
                    Label(app.t("媒体处理", "Media"), systemImage: "waveform.and.magnifyingglass")
                        .labelStyle(.iconOnly).frame(width: 24, height: 24)
                }.buttonStyle(QuietPill(compact: true))
                    .accessibilityIdentifier("connectors.media")
                    .help(app.t("媒体处理", "Media processing"))
                Button {
                    open(.syncSettings)
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label(app.t("同步与权限", "Sync & permissions"), systemImage: "slider.horizontal.3").fixedSize()
                        Image(systemName: "slider.horizontal.3").frame(width: 16)
                    }
                }
                .buttonStyle(QuietPill(compact: true))
                .help(app.t("后台同步、完全磁盘访问和接入指南", "Background sync, Full Disk Access and setup guide"))
                .accessibilityLabel(app.t("同步与权限", "Sync & permissions"))
                .accessibilityIdentifier("connectors.settings")
                ReviewSourcesButton()
                Button {
                    hub.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                        .symbolEffect(.rotate, options: .repeating, isActive: hub.refreshing && !reduceMotion)
                }.buttonStyle(.borderless).buttonBorderShape(.circle).disabled(hub.refreshing)
                    .help(app.t("刷新本机连接状态，不触发同步", "Refresh local status without syncing"))
            }
        }
    }

    private var emptyState: some View {
        let next: ConnectorGroup = group == .active ? .available : .active
        let examples = hub.items.filter { $0.group == next }.prefix(3)
        return VStack(spacing: 10) {
            if !term.isEmpty {
                Image(systemName: "magnifyingglass").font(.system(size: 34)).foregroundStyle(Aizuri.secondary)
                Text(app.t("未找到连接器", "No connectors found")).font(.title3.weight(.semibold))
                Button(app.t("清空搜索", "Clear search")) { query = "" }.buttonStyle(QuietPill())
            } else {
                HStack(spacing: 10) {
                    ForEach(examples) { item in
                        let side = examples.count == 3 && item.id != examples.dropFirst().first?.id
                        ConnectorLogo(id: item.id, size: side ? 38 : 52)
                            .opacity(side ? 0.78 : 1)
                    }
                }.padding(.bottom, 12)
                Text(group == .available ? app.t("所有来源均已连接", "All sources connected")
                     : app.t("尚未连接来源", "No connections yet"))
                    .font(.system(size: 19, weight: .semibold))
                Text(group == .available
                     ? app.t("在「正在使用」中管理同步和「用于奇异点」开关。", "Manage sync and the Use in Oddot switch in the In use tab.")
                     : app.t("在「可使用」中选择要同步的来源。", "Choose a source to sync in the Available tab."))
                    .foregroundStyle(Aizuri.secondary)
                Button {
                    group = next
                } label: {
                    HStack(spacing: 8) {
                        Text(next.title(app.english))
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                    }
                }.buttonStyle(QuietPill()).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var results: some View {
        let showActivity = term.isEmpty ? group == .active : OddotActivityConnector.matches(term)
        let hits = hub.items.filter { term.isEmpty ? $0.group == group : $0.matches(term) }
        let installedIDs = Set(hub.items.map(\.id))
        let catalogHits: [ExtraSource] = term.isEmpty
            ? []
            : ExtraSource.availableDownloads.filter { !installedIDs.contains($0.id) && $0.matches(term) }
        return Group {
            if hub.lastRefresh == nil && !showActivity && catalogHits.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty && !showActivity && catalogHits.isEmpty {
                emptyState
            } else {
                ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if showActivity {OddotActivityCard()}
                        if group == .active && term.isEmpty && hits.isEmpty && hub.lastRefresh != nil {
                            emptyState.padding(.vertical, 24)
                        }
                        ForEach([ConnectorGroup.active, .available], id: \.self) { section in
                            let rows = section.rows(in: hits)
                            if !rows.isEmpty {
                                if section == .available {
                                    if !term.isEmpty {
                                        Text(section.title(app.english)).font(.headline).foregroundStyle(Aizuri.secondary)
                                    }
                                    LazyVGrid(
                                        columns: [GridItem(.adaptive(minimum: 222, maximum: 330), spacing: 10)],
                                        spacing: 10
                                    ) {
                                        ForEach(rows) { item in
                                            ConnectorTile(item:item) { open(item) }
                                                .tourTarget(.codex, when:item.id == "codex").id(item.id)
                                        }
                                    }.padding(.horizontal, 2).padding(.vertical, 5)
                                } else {
                                    ConnectorList(
                                        hub: hub,
                                        rows: rows,
                                        title: term.isEmpty
                                            ? app.t("连接器", "Connector") : section.title(app.english), open: open)
                                }
                            }
                        }
                        if !catalogHits.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Text(app.t("市场中可安装（点击前往导入）", "Available in catalog (click to import)"))
                                        .font(.headline).foregroundStyle(Aizuri.secondary)
                                    Text("\(catalogHits.count)")
                                        .font(.caption.monospacedDigit()).foregroundStyle(Aizuri.caption)
                                    Spacer()
                                    Button(app.t("在市场中查看全部", "Open in catalog")) {
                                        ExchangeSearchBridge.shared.pendingQuery = term
                                        query = ""
                                        group = .imports
                                    }
                                    .buttonStyle(.link)
                                    .font(.callout)
                                }
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 222, maximum: 330), spacing: 10)],
                                    spacing: 10
                                ) {
                                    ForEach(catalogHits) { src in
                                        Button {
                                            ExchangeSearchBridge.shared.pendingQuery = app.english ? src.en : src.zh
                                            query = ""
                                            group = .imports
                                        } label: {
                                            VStack(alignment: .leading, spacing: 10) {
                                                HStack {
                                                    ConnectorLogo(id: src.id, size: 34)
                                                    TrustTierBadge(tier: src.trustTier)
                                                    Spacer()
                                                    Image(systemName: "arrow.down.circle")
                                                        .font(.system(size: 14, weight: .medium))
                                                        .foregroundStyle(app.accent)
                                                }
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text(app.english ? src.en : src.zh)
                                                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                                    Text(app.english ? src.english : src.scope)
                                                        .font(.system(size: 12)).foregroundStyle(Aizuri.secondary)
                                                        .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                                                }
                                            }
                                            .padding(14)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .printSurface(Aizuri.field)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }.padding(.horizontal, 2)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .id(group).transition(.opacity)
                .task(id:group) {
                    if group == codexGroup && app.tour.step == .codex {
                        await Task.yield()
                        if !Task.isCancelled { reader.scrollTo("codex",anchor:.center) }
                    }
                }
                .onReceive(app.tour.$step) { next in
                    if next == .codex && group == codexGroup {
                        reader.scrollTo("codex",anchor:.center)
                    }
                }
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            toolbar
            if group == .media && term.isEmpty {
                MediaProcessingTabView(hub: hub)
            } else if group == .imports && term.isEmpty {
                ConnectorImport(open: open)
            } else if group == .filter && term.isEmpty {
                ConnectorHookView()
            } else {
                results
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: group)
        .modifier(TourLayer(app, space:.connectors, ready: !pausedTour && !manageServersAfterDismiss && selected == nil && term.isEmpty && (group == .active || group == .available) &&
            app.tour.needsConnectorTour(hub.items, refreshed:hub.lastRefresh != nil, scanning:hub.refreshing), navigate: { target in
            if target.panel, let item = hub.items.first(where: { $0.id == "codex" }) { selected = item }
        }))
        .onReceive(app.tour.$step) { next in
            if next == .codex { group = codexGroup; query = "" }
        }
        .onChange(of:term) { _,term in
            if !term.isEmpty && app.tour.step == .codex { app.tour.move(.available) }
        }
        .onAppear {
            queue.refresh(root: hub.root)
            if media.openMediaTab { openMedia() }
            if deepLink.shouldOpenImports {
                selected = nil
                query = ""
                group = .imports
                deepLink.shouldOpenImports = false
            }
        }
        .onChange(of: media.openMediaTab) { _, open in
            if open { openMedia() }
        }
        .onChange(of: deepLink.shouldOpenImports) { _, openImports in
            guard openImports else { return }
            selected = nil
            query = ""
            group = .imports
            deepLink.shouldOpenImports = false
        }
        .sheet(item: $selected, onDismiss: {
            if app.tour.step?.panel == true {
                // Closing early is a pause. Do not re-open the sheet underneath the user.
                pausedTour = true
                app.tour.leave(.connectors)
            }
            // The desk can present Settings only after this sheet has actually closed.
            if manageServersAfterDismiss {
                manageServersAfterDismiss = false
                app.openRemoteServerSettings()
            }
        }) { row in
            if row.readOnlyArchive {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        ConnectorLogo(id: row.id)
                        Text(row.title(app.english)).font(.title2.bold())
                        Spacer()
                        Label(app.t("只读", "Read only"), systemImage: "lock")
                    }
                    LabeledContent(app.t("最近成功同步", "Last successful sync"),
                                   value: row.stamp(app.english, detailed: true))
                    if let counts = row.wechatCounts {
                        Text(app.t("\(counts.chats) 个会话 · \(counts.messages) 条消息",
                                   "\(counts.chats) chats · \(counts.messages) messages"))
                    }
                    Text(app.t("已保留本机记录。不会自动同步或读取内容。",
                               "Local records are preserved. Content is not read or synced automatically."))
                        .foregroundStyle(Aizuri.secondary)
                    HStack { Spacer(); Button(app.t("完成", "Done")) { selected = nil }.keyboardShortcut(.defaultAction) }
                }.padding(24).frame(width: 440).sheetTint(app.accent)
            } else if let source=ExtraSource.info(row.id) {
                ExtraSourcePanel(hub: hub, source: source).environmentObject(app)
            } else if let open = row.openConnector {
                OpenConnectorPanel(initial: open)
                    .environmentObject(app)
                    .environment(\.oddotStyle, app.visualStyle)
            } else if row.local != nil {
                LocalConnectorPanel(original: row, open: { next in selected = next })
                    .environmentObject(app)
                    .environment(\.oddotStyle, app.visualStyle)
            } else {
                ConnectorPanel(id: row.id, hub: hub, manageServers: {
                    guard selected?.id == row.id else { return }
                    manageServersAfterDismiss = true
                    selected = nil
                })
                    .modifier(TourLayer(app, space: row.id == "codex" ? .connectors:nil, inPanel:true, finishPanel:{selected=nil}))
                    .environmentObject(app)
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < 880
        } action: {
            narrowToolbar = $0
        }
        .onChange(of: hub.lastRefresh) { _, _ in
            if hub.items.contains(where: { $0.openConnector != nil }) {
                Task { await OpenConnectorCatalogCache.shared.refresh() }
            }
        }
        .task {
            hub.refresh()
            if hub.items.contains(where: { $0.openConnector != nil }) {
                await OpenConnectorCatalogCache.shared.refresh()
            }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                hub.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hub.refresh()
        }
    }
}

private struct ConnectorList: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @EnvironmentObject private var app: OddotStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hub: ConnectorHub
    let rows: [ConnectorInfo]
    let title: String
    let open: (ConnectorInfo) -> Void
    var body: some View {
        let flow = app.visualStyle == .flow
        let face = RoundedRectangle(cornerRadius: flow ? 18 : Aizuri.radius, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Text(app.t("状态", "Status")).statusColumn()
                Text(app.t("最近同步", "Last sync")).timestampColumn()
                Text(app.t("用于奇异点", "Use in Oddot")).frame(width: 88)
                Spacer().frame(width: 24)
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Aizuri.secondary)
            .padding(.horizontal, 18).frame(height: 37)
            .background(flow ? Color.primary.opacity(0.027) : Aizuri.well)
            ForEach(rows) { row in
                Rectangle().fill(Aizuri.rule).frame(height: 0.8)
                    .padding(.leading, row.id == rows.first?.id ? 0 : 64)
                ConnectorLine(hub: hub, item: row) { open(row) }
                    .tourTarget(.codex, when:row.id == "codex").id(row.id)
            }
        }
        .clipShape(face)
        .background {
            if flow {
                face.fill(opaque ? Aizuri.field : scheme == .dark ? Color.white.opacity(0.026) : .white)
                    .overlay { face.strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.8) }
            } else { Color.clear.printSurface(Aizuri.field) }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: rows.map(\.id))
    }
}

extension View {
    fileprivate func statusColumn() -> some View {
        containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(123, width * 0.18) }
    }
    fileprivate func timestampColumn() -> some View {
        containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(156, width * 0.22) }
    }
}

private struct ConnectorLine: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject var hub: ConnectorHub
    @ObservedObject private var catalogCache = OpenConnectorCatalogCache.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let item: ConnectorInfo
    let open: () -> Void

    @ObservedObject private var recording = RecordingSync.shared
    @State private var choosingTiming=false
    private var statusIcon: String {
        if item.readOnlyArchive { return "lock" }
        if item.paused { return "pause.circle" }
        if item.issue { return "exclamationmark.triangle" }
        if !item.selected { return "minus.circle" }
        if item.id == "x" { return "archivebox" }
        return item.timed ? "clock.arrow.circlepath" : "arrow.down.circle"
    }

    private var status: some View {
        HStack(spacing: 7) {
            if hub.busyID == item.id || (item.id == RecordingSync.id && recording.busy) {
                ProgressView().controlSize(.mini)
                Text(item.id == RecordingSync.id ? app.t("转写中", "Transcribing") : app.t("处理中…", "Working…"))
            } else {
                Image(systemName: statusIcon).frame(width: 15).accessibilityHidden(true)
                    .foregroundStyle(item.issue && !item.paused ? Aizuri.warning : item.color)
                Text(item.cadence(app.english))
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(item.color)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(item.color.opacity(0.10), in: .rect(cornerRadius: 5))
        .statusColumn()
    }

    private func select(_ enabled: Bool) {
        guard item.canEditUsage else { return }
        hub.setSelected(item.id, enabled)
        let name = item.title(app.english)
        app.flash(enabled ? app.t("已启用 \(name)", "\(name) is now in use")
                  : app.t("\(name) 已停止用于奇异点（保留本机缓存）", "\(name) turned off for Oddot (local cache kept)"))
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 0) {
                    HStack(spacing: 13) {
                        ConnectorLogo(id: item.id, size: 33)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing:6) {
                                Text(item.title(app.english)).font(.system(size: 14, weight: .medium))
                                if let openConn = item.openConnector {
                                    OpenConnectorTrustBadge(trust: openConn.trust)
                                } else if item.thirdParty {
                                    ThirdPartyMark()
                                }
                            }
                            Text(item.scope(app.english)).font(.system(size: 12)).foregroundStyle(Aizuri.secondary)
                        }.lineLimit(1)
                    }
                    .padding(.trailing, 10).frame(maxWidth: .infinity, alignment: .leading)

                }
                .padding(.leading, 18).frame(height: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(app.t("查看详情和指南", "View details and guides"))
            .accessibilityIdentifier("connectors.open." + item.id)
            if let openConn = item.openConnector,
               let update = catalogCache.update(for: openConn) {
                Button(app.t("热更新 v\(update.version)", "Update v\(update.version)")) {
                    Task { _ = await catalogCache.stageV2Package(update) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(catalogCache.stagingID != nil)
                .padding(.trailing, 8)
            }
            Button {
                if item.connected && item.canEditUsage {choosingTiming=true} else {open()}
            } label: {
                status.overlay(alignment:.trailing) {
                    if item.connected && item.canEditUsage {
                        Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
                            .foregroundStyle(Aizuri.caption).padding(.trailing,3)
                    }
                }.frame(height:60).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(item.title(app.english)+" · "+item.cadence(app.english))
             .help(item.canEditUsage ? app.t("设置同步方式和间隔","Choose sync mode and interval") : app.t("查看详情","View details"))
             .popover(isPresented:$choosingTiming) {
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        ConnectorLogo(id:item.id,size:26)
                        Text(item.title(app.english)).font(.headline)
                        if item.thirdParty {ThirdPartyMark()}
                        Spacer()
                        Toggle(app.t("启用","Enabled"),isOn:Binding(get:{item.selected},set:select))
                            .toggleStyle(.switch).controlSize(.small)
                    }
                    Divider()
                    TimingControl(hub:hub,item:item)
                }.disabled(!item.canEditUsage).padding(18).frame(width:item.id=="x" ? 615:540).environmentObject(app)
             }
            Button(action:open) {
                Text(item.stamp(app.english)).font(.system(size: 12.5)).monospacedDigit()
                    .foregroundStyle(Aizuri.secondary).lineLimit(1).timestampColumn().frame(height:60)
                    .contentShape(Rectangle()).help(item.stamp(app.english, detailed: true))
            }.buttonStyle(.plain)
            Toggle(isOn: Binding(get: { item.enabled }, set: select)) {
                Text(app.t("在奇异点中使用\(item.zh)", "Use \(item.en) in Oddot"))
            }
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .disabled(!item.canEditUsage)
            .tint(app.tone == .system ? Aizuri.jade : app.accent)
            .frame(width: 88)
            .help(
                !item.canEditUsage ? item.cadence(app.english) : app.t(
                    "关闭后暂停自动同步与检索，保留缓存和授权。",
                    "Turning off pauses refresh and retrieval, keeping cache and permissions."))
            Button(action: open) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovered ? Aizuri.ink : Aizuri.caption)
                    .frame(width: 24, height: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
        }
        .padding(.trailing, 18)
        .background(hovered ? (app.visualStyle == .flow ? Color.primary.opacity(0.043) : Aizuri.well) : Color.clear)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
        .contextMenu {
            Button(app.t("查看详情", "View details"), action: open)
            if item.canEditUsage {
                Button(item.selected ? app.t("停止用于奇异点", "Exclude from Oddot") : app.t("用于奇异点", "Use in Oddot")) {
                    select(!item.selected)
                }
            }
        }
    }
}

struct ConnectorTile: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var catalogCache = OpenConnectorCatalogCache.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let item: ConnectorInfo
    let open: () -> Void
    var body: some View {
        let flow = app.visualStyle == .flow
        let face = RoundedRectangle(cornerRadius: flow ? 20 : Aizuri.radius, style: .continuous)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    ConnectorLogo(id: item.id, size: flow ? 38 : 34)
                    if let openConn = item.openConnector {
                        OpenConnectorTrustBadge(trust: openConn.trust)
                    } else if item.thirdParty {
                        ThirdPartyMark()
                    }
                    Spacer()
                    if let openConn = item.openConnector,
                       catalogCache.update(for: openConn) != nil {
                        Color.clear.frame(width: 72, height: 26)
                    } else {
                        Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                            .foregroundStyle(app.accent).frame(width: 26, height: 26).background(
                                flow ? app.accent.opacity(0.095) : hovered ? Aizuri.selected : Aizuri.well, in: .rect(cornerRadius: flow ? 13 : 5))
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title(app.english)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        .minimumScaleFactor(0.80)
                    Text(item.scope(app.english)).font(.system(size: 12.5)).foregroundStyle(Aizuri.secondary)
                        .lineLimit(flow ? 1 : 2, reservesSpace: true).multilineTextAlignment(.leading).minimumScaleFactor(0.90)
                }
                HStack(spacing: 5) {
                    Image(systemName: "book")
                    Text(app.t("连接指南", "Connection guide")).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(hovered ? app.accent : Aizuri.secondary)
                    .padding(.top, flow ? 0 : 7).overlay(alignment: .top) {
                        if !flow { Rectangle().fill(Aizuri.rule).frame(height: 1) }
                    }
            }.padding(flow ? 16 : 14).frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if flow {
                        if opaque { face.fill(Aizuri.field) }
                        else {
                            face.fill(Color.white.opacity(scheme == .dark ? 0.03 : 0.65))
                            face.fill(.regularMaterial)
                        }
                        face.strokeBorder(hovered ? app.accent.opacity(0.45) : Color.primary.opacity(0.07))
                    } else { Color.clear.printSurface(hovered ? Aizuri.surface : Aizuri.field, focused: hovered) }
                }
                .shadow(color: .black.opacity(flow && !opaque ? (hovered ? 0.06 : 0.022) : 0), radius: 6, y: 3)
                .contentShape(face)
        }.buttonStyle(.plain)
            .overlay(alignment: .topTrailing) {
                if let openConn = item.openConnector,
                   let update = catalogCache.update(for: openConn) {
                    Button(app.t("热更新 v\(update.version)", "Update v\(update.version)")) {
                        Task { _ = await catalogCache.stageV2Package(update) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(catalogCache.stagingID != nil)
                    .padding(flow ? 14 : 12)
                }
            }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: hovered)
            .help(app.t("查看连接设置和指南", "View settings and guides"))
            .contextMenu {
                Button(app.t("查看详情", "View details"), action: open)
            }
    }
}

struct ConnectorPanel: View {
    @EnvironmentObject private var app: OddotStore
    @ObservedObject private var hub: ConnectorHub
    @Environment(\.dismiss) private var dismiss
    @State private var agent = false
    private let manageServers: (() -> Void)?
    init(id: String, agent: Bool = false, hub: ConnectorHub? = nil, manageServers: (() -> Void)? = nil) {
        _hub = ObservedObject(wrappedValue: hub ?? .shared)
        self.instanceID = id
        self.manageServers = manageServers
        _agent = State(initialValue: agent)
    }
    @State private var raw = false
    @State private var copied = false
    @State private var confirm = false
    @State private var showNotice = false
    @State private var register = false
    @State private var configuring = false
    @ObservedObject private var recording = RecordingSync.shared
    @State private var guideAnchor: TourStep?
    @State private var searchingWeChat = false
    @State private var confirmRemoval = false
    let instanceID: String
    private var id: String { ConnectorAccount.provider(instanceID) }
    @State private var calendarGranted = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private var item: ConnectorInfo {
        if id == "oddot" { return .syncSettings }
        return hub.items.first { $0.id == instanceID }
            ?? ConnectorAccount(instanceID)?.info
            ?? (id == "wechat" ? .wechat : ConnectorInfo.catalog.first { $0.id == id } ?? .syncSettings)
    }
    private var guide: String {
        let name = (app.english ? "en-" : "zh-Hans-") + (agent ? "agent.md" : "human.md")
        if id == "wechat" {
            return item.wechatPackage?.guide(name).map { OddotLanguage.guide($0, english: app.english) }
                ?? app.t("请重新导入微信连接器包。", "Import the WeChat package again.")
        }
        let key = "Guides/\(id)/\(name)"
        var candidates: [URL?] = [Bundle.main.resourceURL?.appendingPathComponent(key)]
        #if ODDOT_MEMORY_TEST || ODDOT_PREVIEW || DEBUG
        candidates.append(app.projectRoot.appendingPathComponent("macOS/Resources/" + key))
        #endif
        for path in candidates.compactMap({ $0 }) {
            if let text = try? String(contentsOf: path, encoding: .utf8) {
                let value = ConnectorAccount.guide(OddotLanguage.guide(text, english: app.english), source: instanceID)
                guard let binary = Bundle.main.executableURL, binary.lastPathComponent == "Oddot" else { return value }
                // One pasted command must work even if the app was renamed or installed system-wide.
                let quoted = "'" + binary.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                return value.replacingOccurrences(of: "\"$HOME/Applications/Oddot.app/Contents/MacOS/Oddot\"", with: quoted)
                    .replacingOccurrences(of: "~/Applications/Oddot.app", with: Bundle.main.bundlePath)
            }
        }
        return app.t("当前安装缺少此文档。", "The guide is missing from this installation.")
    }

    private var operation: [String]? { item.manualSyncArguments }
    private var detail: String {
        let brief: String
        switch id {
        case "oddot":
            return app.t(
                "先验证当前定时同步的来源。全部成功后合并后台任务，保留旧应用和配置备份。请先为奇异点完成系统授权。",
                "Check all scheduled sources before replacing legacy jobs. Keep previous apps and a backup. Grant required permissions first."
            )
        case "wechat":
            return app.t(
                "使用已配置的本机只读服务，增量更新微信核心快照。奇异点只保存成功时间、统计和状态。不会发消息。是否允许 AI 整理由单独的开关控制。",
                "Refresh core snapshots using your configured local reader. Oddot saves only time, counts and status. No messages are sent. A separate switch controls Dreaming access."
            )
        case "claude", "antigravity", "orca":
            brief = app.t(
                "只更新本机 \(item.zh) 的会话索引。",
                "Update only the local \(item.en) session index.")
        case "codex-remote":
            brief = app.t(
                "通过 SSH 增量拉取已启用服务器上的 Codex 纯文本对话并保留文件引用。服务器离线时保留已有缓存。",
                "Incrementally sync plain-text Codex transcripts and file references from enabled SSH servers. Offline hosts keep existing cache.")
        case "calendar":
            brief = app.t(
                "按已选日历同步前后 30 天，首次未限定时会覆盖全部可见日历。",
                "Refresh ±30 days for selected calendars. The first sync includes all visible calendars unless restricted."
            )
        case "usage": brief = app.t("按已有排除项更新最近七天的前台区间。", "Refresh the last seven days using current exclusions.")
        case "zoom":
            if item.zoomDays==nil {
                return app.t("读取本地 Zoom 录制目录。关联的日历和前台活动随各自的连接器开关同步。","Read the local Zoom folder, using linked calendar and activity data only while those connectors are enabled.")
            }
            let days = item.zoomDays ?? 0
            brief =
                item.zoomChat
                ? app.t(
                    "按原范围读取 Zoom 云端的会议和团队聊天（\(days) 天）。",
                    "Refresh Zoom cloud meetings and team chat for the existing \(days)-day window.")
                : app.t(
                    "按原范围读取 Zoom 云端会议（\(days) 天），不读取聊天。",
                    "Refresh cloud meetings only for the existing \(days)-day window.")
        case "tencent-meeting":
            brief = app.t(
                "读取绑定的录制目录。关联的日历和前台活动随各自的连接器开关同步。",
                "Read the bound recording folder, using linked calendar and activity data only while those connectors are enabled.")
        case "github", "feishu", "gmail", "imap", "notion":
            brief = app.t(
                "这会连接服务商并读取已绑定范围，可能续期授权。",
                "This contacts the provider within the existing scope and may refresh credentials.")
        default: brief = app.t("按当前已绑定的范围读取本机记录。", "Read local data using the current binding.")
        }
        return brief + " "
            + app.t(
                "成功后会更新本机缓存，范围外的旧记录可能被移除。", "The updated cache may drop older records outside the selected window.")
    }
    private var scopeLabel: String {
        switch id {
        case "just-press-record", "oddot-pulse":
            return item.skippedRecordings > 0
                ? app.t("上次同步", "Last sync")
                : app.t("最近成功同步", "Last successful sync")
        case "x": return app.t("上次导入", "Last import")
        case "zoom": return app.t("最近同步 · 本地或云端", "Latest local or cloud sync")
        default: return app.t("最近成功同步", "Last successful sync")
        }
    }
    private var header: some View {
        HStack(spacing: 13) {
            ConnectorLogo(id: id, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title(app.english)).font(.system(size: 21, weight: .semibold))
                if item.thirdParty {ThirdPartyMark()}
                Text(item.scope(app.english)).foregroundStyle(Aizuri.secondary)
            }
            Spacer()
            if !item.canEditUsage {
                Label(item.cadence(app.english), systemImage: item.readOnlyArchive ? "lock" : "pause.circle")
                    .foregroundStyle(Aizuri.secondary)
            } else if id == "orca" {
                Toggle(app.t("连接 Orca", "Connect Orca"), isOn: Binding(
                    get: { item.selected && item.timing.orcaLink == true },
                    set: { hub.setSelected(instanceID, $0) }
                )).toggleStyle(.switch).tint(app.accent)
            } else if id != "oddot" && (item.connected || id == "wechat") {
                Toggle(
                    app.t("用于奇异点", "Use in Oddot"),
                    isOn: Binding(get: { item.selected }, set: { hub.setSelected(instanceID, $0) })
                )
                .toggleStyle(.switch).tint(app.accent)
            }
        }
    }

    @ViewBuilder private var footerLeading: some View {
        Button {
            let guide = app.english
                ? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/QuickStart-en.html")
                : ConnectorRuntime.resources.appendingPathComponent("QuickStart.html")
            NSWorkspace.shared.open(
                FileManager.default.fileExists(atPath: guide.path)
                    ? guide : ConnectorInfo.helper.deletingLastPathComponent())
        } label: {
            Label(app.t("接入指南", "Setup guide"), systemImage: "folder")
        }
        .buttonStyle(.plain).foregroundStyle(Aizuri.secondary)
        if id == "wechat" {
            Button(app.t("移除连接器", "Remove connector")) {
                confirmRemoval = true
            }.disabled(hub.busyID != nil).buttonStyle(.plain).foregroundStyle(Aizuri.secondary)
        }
        Spacer(minLength: 0).frame(height: 24).overlay {
            if let notice = panelNotice {
                Button { showNotice.toggle() } label: {
                    Text(notice).font(.caption).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Aizuri.well, in: .rect(cornerRadius: 5))
                }
                .buttonStyle(.plain).foregroundStyle(Aizuri.secondary).help(notice)
                .popover(isPresented: $showNotice) {
                    Text(notice).textSelection(.enabled).frame(maxWidth: 320, alignment: .leading).padding(12)
                }
            }
        }
        Button(app.t("完成", "Done")) {
            if id == "codex", app.tour.step == .connected { app.tour.end(skipped:false) }
            dismiss()
        }.buttonStyle(QuietPill(compact: true))
            .tourTarget(.connected,when:id == "codex")
            .keyboardShortcut(id == "codex" ? nil : .cancelAction)
    }

    @ViewBuilder private var operationButton: some View {
        if hub.busyID == instanceID {
            ProgressView().controlSize(.small)
            Text(app.t("处理中…", "Working…")).foregroundStyle(Aizuri.secondary)
        } else if id == "oddot" {
            if ConnectorInfo.helperInstalled {
                if hub.members.contains(where: \.legacySchedule) {
                    Button(app.t("迁移旧任务", "Migrate jobs")) { confirm = true }.buttonStyle(.borderedProminent)
                }
                Button(app.t("完全磁盘访问", "Full Disk Access")) {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                    {
                        NSWorkspace.shared.open(url)
                    }
                }.buttonStyle(.bordered)
            } else {
                Button(app.t("打开安装位置", "Open install folder")) {
                    NSWorkspace.shared.open(ConnectorInfo.helper.deletingLastPathComponent())
                }.buttonStyle(.borderedProminent)
            }
        } else if id == "calendar" && !calendarGranted {
            Button(app.t("日历授权", "Allow Calendar")) {
                Task { @MainActor in
                    let state = EKEventStore.authorizationStatus(for: .event)
                    if state == .denied || state == .restricted {
                        if let url = URL(
                            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
                        {
                            NSWorkspace.shared.open(url)
                        }
                    } else {
                        let store = EKEventStore()
                        _ = try? await store.requestFullAccessToEvents()
                    }
                    calendarGranted = EKEventStore.authorizationStatus(for: .event) == .fullAccess
                }
            }.buttonStyle(.borderedProminent)
        } else if id == "wechat" {
            if item.selected {
                Button(app.t("检查归档", "Check archive")) { chooseFile() }.buttonStyle(QuietPill(compact: true))
            }
            if operation != nil && item.selected {
                Button(item.connected ? app.t("立即同步", "Sync now") : app.t("连接微信", "Connect WeChat")) {
                    confirm = true
                }
                .buttonStyle(QuietPill(compact: true))
                if item.wechatPackage != nil {
                    Button(app.t("搜索聊天", "Search chats")) { searchingWeChat = true }.buttonStyle(ConnectorPrimary())
                }
            }
        } else if id == "eml" && item.selected {
            Button(app.t("导入 EML", "Import EML")) { chooseFile() }
                .buttonStyle(.borderedProminent)
        } else if id == "imap" && !item.connected {
            Button(app.t("连接邮箱", "Connect mailbox")) { register = true }.buttonStyle(.borderedProminent)
        } else if operation != nil && item.selected {
            if id=="tencent-meeting" || (id=="zoom" && item.zoomDays==nil) {
                Button(item.connected ? app.t("立即同步","Sync now"):app.t("连接并同步","Connect and sync")) {
                    confirm = true
                }.buttonStyle(ConnectorPrimary())
            } else if id == "codex" {
                Button(item.connected ? app.t("立即同步","Sync now") : app.t("连接并同步","Connect and sync")) {
                    confirm = true
                }.buttonStyle(ConnectorPrimary()).tourTarget(.connect, .refresh)
            } else {
                Button(app.t("立即同步","Sync now")) { confirm = true }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var sessionSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            if ConnectorTiming.localChats.contains(id) {
                Toggle(app.t("允许主聊天检索会话原文", "Allow Home to search conversations"), isOn: Binding(
                    get: { item.timing.sessionAccess != nil },
                    set: { value in
                        var rule = item.timing
                        rule.sessionAccess = value ? UUID() : nil
                        _ = hub.setTiming(instanceID,rule)
                    }))
                Text(app.t("完全访问的主聊天可按需读取这个本机来源的可见问答，片段会发给当前模型。同步时在本机保留短摘，关闭后清除。仅获索引过滤许可时不读取正文。",
                           "Full-access Home chats can send visible excerpts from this local source to your model. Sync caches short previews locally. Turning this off clears them. Index-only filters block transcript access."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Toggle(app.t("参与 Dreaming", "Include in Dreaming"), isOn: Binding(
                get: { item.timing.includesInDream(id) },
                set: { value in
                    var rule = item.timing
                    rule.participatesInDream = value
                    _ = hub.setTiming(instanceID,rule)
                }))
            Text(app.t("默认关闭。开启后，后台整理可将该来源的授权记录发给模型。关闭不会移除现有记忆或停止同步。",
                       "Off by default. Background reviews may send authorized records to your model. Turning this off keeps existing memories and sync."))
                .font(.callout).foregroundStyle(.secondary)
        }.toggleStyle(.switch).tint(app.visualStyle.nativeTint(app.accent))
    }

    @ViewBuilder private var folderPreview: some View {
        let isRec = RecordingSync.isRecordingSource(id)
        let recWorker = RecordingSync.worker(for: id)
        if item.selected,!item.paused,(id != "zoom" || item.zoomDays==nil),
           let location=item.recordingLocation {
            RecordingFolderPreview(location:location,
                skips:isRec ? (recWorker.status["incomplete_files"] as? [String] ?? []):[],
                refresh:isRec ? ConnectorBridge.timestamp(recWorker.status["time"]):item.lastSync)
        }
    }

    private var panelNotice: String? {
        guard hub.noticeID == instanceID, !(id == "wechat" && item.selected && item.issue) else { return nil }
        return hub.notice
    }

    @ViewBuilder private var connectionStatus: some View {
        if id == "oddot" {
            if !ConnectorInfo.helperInstalled {
                Text(app.t("请重新安装完整的奇异点。", "Reinstall the full Oddot app."))
                    .font(.callout).foregroundStyle(Aizuri.warning)
            }
        } else if id == "wechat" && !item.selected {
            Text(
                app.t(
                    "先打开「用于奇异点」，再点「搜索聊天」选择归档或已有快照。导入不会读取聊天。",
                    "Turn on Use in Oddot and open Search chats to choose an archive or snapshot. Import does not read chats."
                )
            )
            .font(.callout).foregroundStyle(Aizuri.secondary)
        } else if item.connected {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Circle().fill(item.color).frame(width: 7, height: 7)
                    Text(item.cadence(app.english)).fontWeight(.medium)
                    Spacer()
                    Text(scopeLabel).foregroundStyle(Aizuri.secondary)
                    Text(item.stamp(app.english, detailed: true)).monospacedDigit()
                }.font(.system(size: 12))
                if id == "wechat" && item.selected {
                    Toggle(
                        app.t("加入整理与首页检索", "Include in Dreaming and Home search"),
                        isOn: Binding(
                            get: { item.wechatDreaming },
                            set: { value in
                                do { try hub.setWeChatDreaming(value) } catch {
                                    hub.notice = app.t("请检查已授权的微信快照。", "Check the authorized WeChat snapshot.")
                                }
                            })
                    )
                    .toggleStyle(.switch).tint(app.accent)
                    .disabled(!item.wechatDreaming && item.issue)
                    .accessibilityIdentifier("wechat.dreaming")
                    if item.wechatDreaming, let latest = item.wechatLatest {
                        LabeledContent(
                            app.t("快照最新消息", "Latest message"),
                            value: latest.formatted(date: .abbreviated, time: .shortened)
                        )
                        .font(.caption.monospacedDigit()).foregroundStyle(Aizuri.secondary)
                    }
                    Text(
                        app.t(
                            "开启后，Dreaming 会按计划整理新消息并补查范围内的历史聊天。一次新增 1000 条或以上，可选择提前整理。聊天片段（含转写、图片和视频文字、引用及转发内容）会发送给已配置的模型服务。只统计私聊频率。关闭后保留已有记忆。",
                            "Dreaming checks new and earlier chats in scope on schedule. Imports of 1,000+ new messages can run early. Excerpts including transcripts, image and video text, quotes and forwards go to your selected model provider. Only direct chats count toward contact frequency. Turning off keeps existing memories."
                        )
                    )
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                }
                folderPreview
                if RecordingSync.isRecordingSource(id) {RecordingSummary(sourceID: id)} else if id == "wechat", let counts = item.wechatCounts {
                    HStack(spacing: 15) {
                        Label(
                            app.t("\(counts.chats.formatted()) 个会话", "\(counts.chats.formatted()) chats"),
                            systemImage: "bubble.left.and.bubble.right")
                        Label(
                            app.t(
                                "\(counts.messages.formatted()) 条消息", "\(counts.messages.formatted()) messages"),
                            systemImage: "text.bubble")
                        Spacer()
                        Label(app.t("原始快照总计 · 只读", "Full snapshot · Read only"), systemImage: "lock")
                    }.font(.caption).foregroundStyle(Aizuri.secondary).monospacedDigit()
                }
                Divider()
                TimingControl(hub:hub,item:item)
            }.padding(14).printSurface(Aizuri.field)
        }
    }

    @ViewBuilder private var warnings: some View {
        if RecordingSync.isRecordingSource(id) && RecordingSync.worker(for: id).failed && !item.connected {
            Text(
                id == RecordingSync.pulseID
                    ? app.t("请确认 Apple Watch 已通过 iCloud 同步奇异点 Pulse，或手动选择录音目录。", "Check that Oddot Pulse has synced via iCloud Drive, or choose the recordings folder.")
                    : app.t("请确认 iCloud 已下载录音，或手动选择 Just Press Record 目录。", "Check iCloud downloads or choose your Just Press Record folder.")
            ).font(.caption).foregroundStyle(Aizuri.warning)
        }
        if let reason = item.backgroundFailure, !ConnectorReadFailure.supports(instanceID) || (panelNotice == nil && hub.failureHint(for: item, english: app.english) == nil) {
            Label(
                reason == "authorization"
                    ? app.t("后台授权失败。请在「设置连接」检查授权并重试。", "Background authorization failed. Check access in Set up.")
                    : app.t("上次后台刷新未完成", "Last background refresh failed") + " · " + reason,
                systemImage: "exclamationmark.triangle"
            ).font(.callout).foregroundStyle(Aizuri.warning)
        }
        if id == "wechat" && item.selected && item.issue {
            let error = WeChatQuery.Failure(rawValue: item.wechatError ?? "") ?? .sync_failed
            Text(error.hint(app.english)).font(.callout).foregroundStyle(Aizuri.warning)
        } else if panelNotice == nil, let hint = hub.failureHint(for: item, english: app.english) {
            Text(hint).font(.callout).foregroundStyle(Aizuri.warning).frame(maxWidth: .infinity, alignment: .leading)
        }
        if let url = hub.errorSettingsURL(for: instanceID) {
            Link(app.t("打开系统设置", "Open System Settings"), destination: url)
                .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var guideToolbar: some View {
        HStack {
            Picker("", selection: $agent) {
                Text(app.t("用户指南", "User guide")).tag(false)
                Text("Agent").tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 210)
                .accessibilityLabel(app.t("阅读模式", "Audience"))
            Spacer()
            Button {
                raw.toggle()
            } label: {
                Image(systemName: raw ? "doc.richtext" : "chevron.left.forwardslash.chevron.right")
            }.buttonStyle(QuietPill(compact: true)).help(
                raw ? app.t("预览", "Preview") : app.t("查看 Markdown 源文件", "Show Markdown source"))
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(guide, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.4))
                    copied = false
                }
            } label: {
                Label(
                    copied ? app.t("已复制", "Copied") : app.t("复制 Markdown", "Copy Markdown"),
                    systemImage: copied ? "checkmark" : "doc.on.doc")
            }.buttonStyle(QuietPill(compact: true))
        }
        .padding(.top, guideAnchor == .manual || guideAnchor == .interval ? 180 : 0)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if id == "wechat" || id == "feishu" {
                    MultimodalToggleCard(sourceID: instanceID, hub: hub, dismissParent: { dismiss() })
                        .disabled(!item.canEditUsage)
                }
                if id == "wechat", item.selected {
                    WeChatScopeControl(root: hub.root, exportPath: nil, scope: item.wechatScope) { scope in
                        try hub.setWeChatScope(scope)
                    }.disabled(app.memoryReadOnly || !item.canEditUsage)
                }
                connectionStatus.disabled(!item.canEditUsage)
                if ConnectorTiming.agentChats.contains(id) {
                    sessionSettings.disabled(!item.canEditUsage || !item.selected || item.paused || hub.busyID != nil)
                }
                warnings
                if id == "codex-remote" {
                    RemoteCodexConnectorCard(servers: item.remoteCodexServers,
                                             manageServers: manageServers ?? { app.openRemoteServerSettings() })
                }
                if id == RecordingSync.pulseID {
                    WatchSyncSettingsCard(inConnectorPanel: true)
                }
                if !item.connected && id != "oddot" && id != "wechat" && id != "eml" {
                    folderPreview
                    TimingControl(hub:hub,item:item)
                }
                guideToolbar
                if item.thirdParty { SourceWarning() }
                ConnectorGuide(text: guide, raw: raw, source: agent ? nil : id)
                    .id("\(id)-\(raw)-\(agent)-\(app.english)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.bottom, guideAnchor == .connect || guideAnchor == .refresh || guideAnchor == .connected ? 200 : 0)
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private var footer: some View {
        if RecordingSync.isRecordingSource(id) {
            RecordingControls(hub: hub, item: item) { footerLeading }
        } else {
            HStack {
                footerLeading
                if [
                    "oddot", "messages", "whatsapp", "calendar", "browser", "github", "feishu", "notion", "zoom",
                    "gmail", "tencent-meeting", "x", "imap",
                ].contains(id) && (id != "calendar" || calendarGranted) && (id != "imap" || item.connected) {
                    Button(id == "oddot" ? app.t("后台同步", "Background sync") : app.t("设置连接", "Set up")) {
                        configuring = true
                    }
                    .buttonStyle(.borderedProminent).disabled(hub.busyID == instanceID)
                }
                operationButton.disabled(hub.busyID != nil || !item.canEditUsage)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .tourTarget(.connect,.refresh,when:id == "codex" && (!item.selected || item.paused || hub.busyID == instanceID))
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            Divider()
            content
            Divider()
            footer
                .frame(minHeight: 32)
                .padding(.horizontal, 24).padding(.vertical, 16)
        }.sheetBounds(width: 720, height: 660).sheetTint(Aizuri.jade)
            .tint(app.visualStyle.nativeTint(app.accent))
            .onExitCommand { dismiss() }
            .onReceive(app.tour.$step) { step in
                if id == "codex" { guideAnchor = step }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if id == "calendar" { calendarGranted = EKEventStore.authorizationStatus(for: .event) == .fullAccess }
            }
            .onChange(of: agent) { _, _ in copied = false }
            .alert(
                id == "oddot"
                    ? app.t("迁移已有后台任务？", "Migrate existing jobs?")
                    : app.t("同步 \(item.zh)？", "Sync \(item.en)?"), isPresented: $confirm
            ) {
                Button(app.t("取消", "Cancel"), role: .cancel) {}
                Button(id == "oddot" ? app.t("迁移", "Migrate") : app.t("同步", "Sync")) {
                    if let operation {
                        hub.perform(.refresh(operation), id: instanceID, project: app.projectRoot, english: app.english)
                    }
                }
            } message: {
                Text(detail)
            }
            .alert(app.t("移除微信连接器？", "Remove WeChat connector?"), isPresented: $confirmRemoval) {
                Button(app.t("取消", "Cancel"), role: .cancel) {}
                Button(app.t("移除", "Remove"), role: .destructive) {
                    do {
                        try hub.removeWeChat()
                        dismiss()
                    } catch { hub.notice = app.t("移除失败，请核对本机包目录权限。", "Removal failed. Check package folder access.") }
                }
            } message: {
                Text(
                    app.t(
                        "仅移除奇异点保存的连接器包。保留源文件、已有快照和独立授权。",
                        "Remove only the saved connector package. Keep exports, snapshots and independent permissions."
                    ))
            }
            .sheet(isPresented: $searchingWeChat) {
                WeChatSearch().environmentObject(app)
            }
            .sheet(isPresented: $configuring) { ConnectorSetup(item: item, editingHub: hub).environmentObject(app) }
            .sheet(isPresented: $register) {
                ConnectorIMAP { action in hub.perform(action, id: instanceID, project: app.projectRoot, english: app.english)
                }.environmentObject(app)
            }
    }

    private func chooseFile() {
        let chooser = NSOpenPanel()
        chooser.allowsMultipleSelection = false
        if id == "eml" { chooser.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }
        chooser.canChooseDirectories = false
        chooser.allowedContentTypes = (id == "eml" ? ["eml"] : ["txt", "zip", "json", "jsonl"]).compactMap {
            UTType(filenameExtension: $0)
        }
        chooser.message =
            id == "eml"
            ? app.t("将所选邮件的内容保存到本机快照。", "Save the selected message in the local snapshot.")
            : app.t("仅在本机校验所选文件，不保存正文。", "Validate locally without saving the transcript.")
        chooser.prompt = id == "eml" ? app.t("导入", "Import") : app.t("检查", "Check")
        guard chooser.runModal() == .OK, let url = chooser.url else { return }
        hub.perform(
            id == "eml" ? .eml(url) : .checkArchive(url), id: id, project: app.projectRoot, english: app.english)
    }
}

private struct GuideCommand: View {
    let line: String
    @State private var copied = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: line).font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(line, forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }.buttonStyle(.borderless).accessibilityLabel(OddotLanguage.text("复制命令", "Copy command"))
        }.padding(12).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 11))
    }
}

struct ConnectorGuide: View {
    let text: String
    let raw: Bool
    var source: String? = nil
    @EnvironmentObject private var app: OddotStore
    @State private var preview: ConnectorIllustration?
    private func rich(_ value: String) -> Text {
        if let parsed = try? AttributedString(
            markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        {
            return Text(parsed)
        }
        return Text(verbatim: value)
    }
    @ViewBuilder private func block(_ s: String) -> some View {
        if s.hasPrefix("## ") || s.hasPrefix("### ") {
            Text(verbatim: String(s.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)).font(
                .system(size: 15, weight: .semibold)
            ).padding(.top, 6)
        } else if s.hasPrefix("```") {
            let lines = s.components(separatedBy: "\n").dropFirst().dropLast()
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in GuideCommand(line: line) }
        } else if s.hasPrefix("- ") {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(s.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    rich(line.hasPrefix("- ") ? String(line.dropFirst(2)) : line).font(.callout).foregroundStyle(
                        .secondary)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(
                .quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 12))
        } else if let number = ConnectorWalkthrough.stepNumber(s) {
            HStack(alignment: .top, spacing: 10) {
                Text(String(number)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(
                    Color.accentColor
                )
                .frame(width: 21, height: 21).background(app.accent.opacity(0.11), in: .rect(cornerRadius: 5))
                rich(String(s.dropFirst(String(number).count + 2))).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            rich(s).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if raw {
                Text(verbatim: text).font(.system(size: 12, design: .monospaced)).fixedSize(
                    horizontal: false, vertical: true)
            } else {
                ForEach(ConnectorWalkthrough.parts(text, source: source)) { part in
                    if !part.value.isEmpty {block(part.value)}
                    if let source {
                        if part.entry { ConnectorGuideLinks(source: source, english: app.english) }
                        if let figure = part.figure {
                            GuideFigureCard(figure: figure, english: app.english) { preview = figure }
                        }
                    }
                }
            }
        }.font(.system(size: 13.5)).textSelection(.enabled)
        .sheet(item: $preview) { figure in
            GuideImageSheet(figure: figure, english: app.english)
        }
    }
}

struct ConnectorIMAP: View {
    @EnvironmentObject private var app: OddotStore
    @Environment(\.dismiss) private var dismiss
    @State private var form = IMAPAccountForm()
    @State private var review: IMAPAccountForm.Review?
    @State private var confirming = false
    @State private var alternative: ConnectorInfo?
    let submit: (ConnectorAction) -> Void

    private func t(_ zh: String, _ en: String) -> String { app.t(zh,en) }
    private var offersGmail: Bool { ConnectorInfo.catalog.contains { $0.id == "gmail" } }
    private func explanation(_ provider:IMAPAccountForm.Provider) -> String {
        switch provider {
        case .qq:
            return t("打开 QQ 邮箱网页，在「设置」的账户或安全设置中开启 IMAP 服务，完成验证后生成授权码。",
                     "In QQ Mail settings, enable IMAP under Account or Security, verify your identity and generate an authorization code.")
        case .netease163, .netease126, .yeah:
            return t("登录网易邮箱网页，点「设置 → POP3/SMTP/IMAP」，开启 IMAP，再点「新增授权密码」。",
                     "Open NetEase Mail settings, choose POP3/SMTP/IMAP, enable IMAP, then generate a client authorization code.")
        case .iCloud:
            return t("打开 Apple 账户，在「登录和安全 → App 专用密码」为奇异点生成密码。默认用 @ 前的名称登录。",
                     "In Apple Account → Sign-In and Security → App-Specific Passwords, create one for Oddot. The default login uses the part before @.")
        case .gmail:
            if !offersGmail {
                return t("请将邮件保存为 EML 文件，再从「本地邮件」导入。",
                         "Save the message as an EML file, then import it through Mail Files.")
            }
            return t("请用 Gmail 连接器登录：默认支持 1 分钟生成的 16 位 Google 应用专用密码（在 Google 账号开启两步验证后即可生成），也支持桌面应用 OAuth 配置文件登录。",
                     "Open the Gmail connector: sign in in 1 minute using a 16-character Google App Password (after enabling 2-Step Verification), or use a desktop OAuth configuration.")
        case .outlook:
            return t("Outlook.com 需要 Microsoft OAuth2 授权。这里支持 IMAP 密码登录。要先查看一封邮件，可以把它存成 EML，再从「本地邮件」导入。",
                     "Outlook.com requires Microsoft OAuth2. This form supports IMAP password sign-in. To read an individual message, save it as EML and import it through Mail Files.")
        }
    }
    @ViewBuilder private func providerHelp(_ provider: IMAPAccountForm.Provider) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(explanation(provider)).fixedSize(horizontal:false,vertical:true)
            Link(provider.requiresBrowser ? t("查看官方说明","Provider instructions")
                 : (provider == .iCloud ? t("打开 Apple 账户","Open Apple Account") : t("打开网页版邮箱","Open webmail")),
                 destination:provider.settings)
        }.font(.callout).padding(12).frame(maxWidth:.infinity,alignment:.leading)
            .background(app.accent.opacity(0.07),in:.rect(cornerRadius:12))
    }
    private func confirmation(_ value: IMAPAccountForm.Review) -> String {
        let identity = value.address == value.login ? value.address : value.address + "\n" + t("登录名 ","Sign-in name ") + value.login
        let custom = value.custom ? t("这是手动填写的服务器，请先核对服务商提供的域名。\n\n",
                                    "You entered this server manually. Check the hostname against the provider's settings.\n\n") : ""
        return custom + identity + "\n" + value.host + " · TLS 993\n\n" +
            t("确认后，奇异点会把登录名和专用密码发送到上面的服务器，读取收件箱最近 3 封邮件并缓存到这台 Mac，凭据存入钥匙串。服务商授予的权限可能更广。",
              "Oddot will send the login and app password to this server, cache the latest three inbox messages on this Mac and store credentials in Keychain. Your provider may grant broader access.")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Text(t("其他邮箱 · IMAP","Other Mail · IMAP")).font(.title2.weight(.semibold))
            Text(t("先填完整邮箱地址。常用邮箱会自动填入收件服务器，其他邮箱可按服务商的说明填写。",
                   "Enter your address first. Oddot suggests a server for common providers. You can also enter your provider’s IMAP hostname."))
                .font(.callout).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            TextField(t("邮箱地址或 IMAP 用户名","Email address or IMAP username"),
                      text:Binding(get:{form.user},set:{form.changeUser($0)})).insetField()
                .accessibilityIdentifier("imap.user")
            if form.provider?.requiresBrowser != true {
                HStack {
                    Text(t("收件服务器","Incoming server")).font(.callout.weight(.medium))
                    Text("TLS 993").font(.caption).foregroundStyle(Aizuri.secondary)
                    Spacer()
                    if let suggested=form.suggestedHost, form.host.lowercased() != suggested {
                        Button(t("恢复建议","Use suggestion")) { form.changeHost(suggested) }
                            .buttonStyle(.link).font(.callout)
                    }
                }
                TextField("imap.example.org",text:Binding(get:{form.host},set:{form.changeHost($0)})).insetField()
                    .accessibilityIdentifier("imap.host")
            }
            if let route=form.browserRoute {
                providerHelp(route)
            } else {
                if let provider=form.provider { providerHelp(provider) }
                if form.useAppleName {
                    Toggle(t("使用完整邮箱地址登录","Use the full address to sign in"),
                           isOn:Binding(get:{form.fullAddress},set:{form.changeFullAddress($0)}))
                        .font(.callout)
                }
                if !form.host.isEmpty && !IMAPAccountForm.validHost(form.host) {
                    Text(t("请填写服务器域名，如 imap.example.org。端口已设为 993。",
                           "Enter a hostname such as imap.example.org. The port is already set to 993."))
                        .font(.caption.weight(.medium)).foregroundStyle(Aizuri.warning)
                } else if form.custom && form.suggestedHost != nil {
                    Text(t("服务器与该邮箱的建议地址不同，请先向服务商核对。",
                           "This server differs from the suggestion. Check it with your provider first."))
                        .font(.caption.weight(.medium)).foregroundStyle(Aizuri.warning)
                } else if !form.user.isEmpty && !form.addressValid {
                    Text(t("请核对邮箱地址或服务商指定的登录名。","Check the address or provider sign-in name."))
                        .font(.caption.weight(.medium)).foregroundStyle(Aizuri.warning)
                }
                SecureField(t("客户端授权码或 App 专用密码","Authorization code or app password"),
                            text:Binding(get:{form.password},set:{form.changePassword($0)})).insetField()
                    .disabled(!form.canEnterPassword).accessibilityIdentifier("imap.password")
                if !form.password.isEmpty && form.review == nil {
                    Text(t("请重新核对授权码。此客户端支持可打印的 ASCII 字符。",
                           "Check the authorization code. This client supports printable ASCII characters."))
                        .font(.caption.weight(.medium)).foregroundStyle(Aizuri.warning)
                }
                Text(t("连接前可再次核对账号和服务器。首次读取收件箱最近 3 封邮件，凭据存入钥匙串。",
                       "Review the account and server before connecting. Oddot reads the latest three inbox messages and saves credentials in Keychain."))
                    .font(.caption).foregroundStyle(Aizuri.secondary).fixedSize(horizontal:false,vertical:true)
            }
            HStack {
                Spacer()
                Button(t("取消","Cancel")) { form.clearSecret(); dismiss() }.buttonStyle(QuietPill(compact: true))
                if let route=form.browserRoute {
                    let gmail = route == .gmail && offersGmail
                    Button(gmail ? t("打开 Gmail 设置","Open Gmail setup") : t("打开本地邮件","Open Mail Files")) {
                        form.clearSecret()
                        alternative=ConnectorInfo.catalog.first { $0.id == (gmail ? "gmail" : "eml") }
                    }.buttonStyle(SheetPrimary()).accessibilityIdentifier("imap.alternative")
                } else {
                    Button(t("连接并读取","Connect and read")) {
                        guard let value=form.review else {return}
                        review=value
                        confirming=true
                    }.buttonStyle(SheetPrimary()).disabled(form.review == nil).accessibilityIdentifier("imap.connect")
                }
            }
        }.controlSize(.large).padding(24).frame(width:420).sheetTint(app.accent)
            .alert(t("确认邮箱和收件服务器","Confirm account and server"),isPresented:$confirming,presenting:review) { value in
                Button(t("返回核对","Go back"),role:.cancel) { review=nil }
                Button(t("确认连接","Confirm connection")) {
                    guard let action=form.confirmed(value) else {return}
                    review=nil
                    dismiss()
                    submit(action)
                }
            } message:{ value in Text(verbatim:confirmation(value)) }
            .sheet(item:$alternative) { item in
                if item.id == "gmail" { ConnectorSetup(item:item) }
                else { ConnectorPanel(id:item.id) }
            }
            .onDisappear { form.clearSecret() }
    }
}
