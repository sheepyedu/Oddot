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
        Self(id:"wechat-export",zh:"微信（导出与桥接）",en:"WeChat (Export & Bridge)",scope:"本地桥接自动同步或明文导入",english:"Local bridge sync or plaintext import"),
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
        Self(id:"state-grid",zh:"国网电费",en:"State Grid Power",scope:"本地用电账单快照与周期电量汇总",english:"Offline electricity bill and periodic usage snapshot"),
        Self(id:"flomo",zh:"flomo 浮墨笔记",en:"flomo Notes",scope:"本地 HTML/ZIP 免费导出导入或官方远程 MCP 只读检索",english:"Free local HTML/ZIP export import or official remote MCP search"),
        Self(id:"tencent-meeting-mcp",zh:"腾讯会议官方 MCP",en:"Tencent Meeting MCP",scope:"官方本地/远程 MCP 与会议纪要快照，预约变更强制确认",english:"Official local/remote MCP and snapshots with write confirmation"),
        Self(id:"feishu-workspace",zh:"飞书日历文档与任务",en:"Feishu Workspace",scope:"通过只读 OpenAPI 或本地导出同步日程、任务、文档正文、妙记和视频会议记录",english:"Read-only calendar, tasks, Docx, Wiki, Minutes and video meeting records"),
        Self(id:"zhihu-mcp",zh:"知乎 MCP 与公开收藏夹",en:"Zhihu MCP & Collections",scope:"官方统一 MCP 检索、公开收藏夹分页核验与本地快照导入",english:"Official Zhihu MCP search, public collections check & local import"),
        Self(id:"baidu-maps",zh:"百度地图",en:"Baidu Maps",scope:"实时路线规划、周边 POI 检索、地理编码与位置出行查询",english:"Live routes, nearby POI search, geocoding and travel lookup"),
        Self(id:"tencent-maps",zh:"腾讯地图",en:"Tencent Maps",scope:"腾讯位置服务官方 MCP、地点检索与正逆地理编码查询",english:"Official Tencent Location MCP, place search and geocoding"),
        Self(id:"fliggy",zh:"飞猪 FlyAI",en:"Fliggy FlyAI",scope:"机票、酒店与景点只读比价，支持官方 CLI 快照与远程 MCP",english:"Read-only flight, hotel and attraction search via CLI or MCP"),
        Self(id:"flight-master",zh:"航班管家 DAST",en:"Flight Master DAST",scope:"实时航班动态、延误预测、准点率与机场气象只读查询",english:"Read-only flight status, delay prediction and airport weather"),
        Self(id:"weibo",zh:"微博",en:"Weibo",scope:"官方 weibo-cli 导出与开放平台只读时间线和搜索",english:"Official weibo-cli export & OpenAPI read-only feed/search"),
        Self(id:"qq-music",zh:"QQ 音乐",en:"QQ Music",scope:"官方技能 API Key 听歌统计、个性化推荐与歌单元数据",english:"Official Skills API stats, recommendations & playlist info"),
        Self(id:"qq-music-community",zh:"QQ 音乐歌单（社区版）",en:"QQ Music Playlists (Community)",scope:"离线导入社区 qq-music-cli 导出的个人歌单与收藏（只读）",english:"Offline read-only import of community qq-music-cli playlists"),
        Self(id:"douyin",zh:"抖音（开放 CLI 与分享导入）",en:"Douyin (Open CLI & Share)",scope:"官方 douyin-open-cli 导出作品、字幕转写与分享链接整理",english:"Official douyin-open-cli exports, transcripts and shared video links"),
        Self(id:"ximalaya",zh:"喜马拉雅（小雅开放密钥）",en:"Ximalaya (Xiaoya Skill)",scope:"小雅开放密钥同步订阅与收听历史，或离线导入播客单集清单",english:"Xiaoya API subscriptions & listening history, or offline podcast import"),
        Self(id:"baidu-netdisk",zh:"百度网盘（官方只读 MCP）",en:"Baidu Netdisk (Read-Only MCP)",scope:"官方只读 MCP 与指定目录 OpenAPI 检索，默认屏蔽一切上传分享删除",english:"Official read-only MCP & folder OpenAPI search; all write tools gated"),
        Self(id:"netease-music",zh:"网易云音乐（官方 CLI 与歌单导入）",en:"NetEase Cloud Music",scope:"官方 ncm-cli 歌单与日推导出，或标准 CSV/JSON/M3U8 歌单只读导入",english:"Official ncm-cli exports or CSV/JSON/M3U8 playlist read-only import"),
        Self(id:"smzdm",zh:"什么值得买 · 海纳比价",en:"SMZDM Haina Deals",scope:"海纳官方 MCP/REST 比价检索与本地关注好价清单导入",english:"Official Haina MCP/REST deal search and local price watchlist import"),
        Self(id:"huawei-health",zh:"华为运动健康",en:"Huawei Health",scope:"本地隐私导出包解析与官方 HMS 只读步数聚合（非医疗诊断）",english:"Local privacy export parser and official HMS read-only daily steps"),
        Self(id:"rail-12306-trips",zh:"12306 我的铁路行程",en:"12306 Personal Trips",scope:"导入 12306 购票/改签/退票通知邮件或连接本机 12306-mcp",english:"Import 12306 ticket emails or connect local 12306-mcp bridge"),
        Self(id:"ctrip-trips",zh:"携程我的行程与确认单",en:"Ctrip Personal Trips",scope:"离线导入携程机票、酒店与火车确认单并按订单合并退改状态",english:"Offline Ctrip flight, hotel and train confirmations with status merge"),
        Self(id:"douban-community",zh:"豆瓣书影音（社区版）",en:"Douban Marks (Community)",scope:"本地书影音 CSV/JSON 归档与公开 RSS 增量合并（社区版）",english:"Local Douban CSV/JSON archive and public RSS incremental merge"),
        Self(id:"xiaohongshu-community",zh:"小红书收藏（安全导入 / 社区桥）",en:"Xiaohongshu Notes (Community)",scope:"本地分享链接离线导入（零风控）或可选本机只读社区 MCP 桥接",english:"Safe offline share import or optional local read-only MCP bridge"),
        Self(id:"taobao",zh:"淘宝 / 天猫订单",en:"Taobao / Tmall Orders",scope:"离线导入淘宝订单与退款明细，支持 CSV/XLSX/JSON/Reflow",english:"Offline Taobao order & refund import (CSV/XLSX/JSON/Reflow)"),
        Self(id:"jd-orders",zh:"京东订单与保修",en:"JD Orders & Warranty",scope:"离线导入京东订单、拆单包裹、电子发票号与保修记录",english:"Offline JD orders, split packages, invoices & warranty lookup"),
        Self(id:"pinduoduo",zh:"拼多多订单",en:"Pinduoduo Orders",scope:"离线导入拼多多拼单订单与退款，金额冲突自动保留待核对",english:"Offline Pinduoduo group-buy orders, refunds & conflict check"),
        Self(id:"xianyu",zh:"闲鱼本地记录",en:"Xianyu Local Notes",scope:"纯离线整理闲鱼个人挂单、询价与成交记录及本地比价",english:"Offline Xianyu listings, quotes, trade logs & local price stats"),
        Self(id:"vipshop",zh:"唯品会订单",en:"Vipshop Orders",scope:"离线导入唯品会订单、整单退款与部分退货记录",english:"Offline Vipshop orders, full refunds & partial returns"),
        Self(id:"meituan",zh:"美团外卖与团购",en:"Meituan Delivery & Deals",scope:"离线导入美团外卖小票、团购券与发票，自动脱敏隐藏核销码",english:"Offline Meituan receipts, vouchers & invoices with code masking"),
        Self(id:"eleme",zh:"饿了么与淘宝闪购",en:"Ele.me & Taobao Flash",scope:"离线导入外卖与闪购订单，区分渠道并标记跨渠道疑似重复单",english:"Offline Ele.me & Taobao Flash orders with near-duplicate alerts"),
        Self(id:"dianping",zh:"大众点评探店收藏",en:"Dianping Saved Spots",scope:"离线整理个人分享的探店门店、地址、原始链接与品鉴笔记",english:"Offline store shares, addresses, links & personal tasting notes"),
        Self(id:"dewu",zh:"得物订单与鉴别",en:"Dewu Orders & Auth",scope:"离线归档得物潮品订单与原版鉴别证书，按货号尺码自动关联",english:"Offline Dewu orders & verbatim authentication certificates"),
        Self(id:"freshippo",zh:"盒马电子小票",en:"Freshippo Receipts",scope:"离线解析盒马电子小票与称重商品，自动换算元/500g 与元/L 单价",english:"Offline Freshippo receipts with unified per-500g / per-L pricing"),
        Self(id:"suning",zh:"苏宁家电与保修单",en:"Suning Appliances & Warranty",scope:"离线归档苏宁家电订单、发票与保修凭证，明确标出缺失保修项",english:"Offline Suning appliance orders, invoices & warranty tracking"),
        Self(id:"sf-express",zh:"顺丰速运",en:"SF Express",scope:"离线解析顺丰运单号与通知，手机号脱敏并生成官网查件链接",english:"Offline SF waybill & SMS parser, phone masking & track URL"),
        Self(id:"cainiao",zh:"菜鸟裹裹 / 菜鸟驿站",en:"Cainiao Parcel & Station",scope:"离线解析菜鸟到件通知与取件时限，默认脱敏并自动清除已取件码",english:"Offline Cainiao notices, masked pickup codes & auto-clear"),
        Self(id:"qunar",zh:"去哪儿旅行确认单",en:"Qunar Confirmations",scope:"离线导入去哪儿机票与酒店确认单、退改条件并按订单合并取消状态",english:"Offline Qunar flight & hotel confirmations with cancel-first merge"),
        Self(id:"tongcheng",zh:"同程旅行与商旅",en:"Tongcheng Travel & TMC",scope:"个人行程确认单离线导入，或连接企业同程商旅只读 MCP 通道",english:"Personal offline trip imports or Enterprise Tongcheng TMC MCP"),
        Self(id:"umetrip",zh:"航旅纵横日历行程",en:"Umetrip Calendar Trips",scope:"解析航旅纵横官方「添加到日历」导出的 .ics 与 JSON/CSV 航班行程",english:"Parse Umetrip calendar .ics, JSON & CSV scheduled flight trips"),
        Self(id:"dida-chuxing",zh:"嘀嗒出行行程归档",en:"Dida Chuxing Archive",scope:"离线归档自选嘀嗒行程与费用，自动强脱敏车牌号与手机号",english:"Offline Dida trips & fares with strict plate and phone redaction"),
        Self(id:"air-china",zh:"中国国航电子行程单",en:"Air China E-Itinerary",scope:"离线解析国航出票通知与电子行程单（含 OFD/XML）并关联改签新旧票号",english:"Offline Air China notices & OFD/XML receipts with reissue linking"),
        Self(id:"china-southern",zh:"南方航空电子行程单",en:"China Southern E-Itinerary",scope:"离线解析南航出票与 784 行程单（含 OFD/XML），标记代理与国际客票",english:"Offline CZ 784 receipts & notices; flags agency/intl tickets"),
        Self(id:"kuaishou",zh:"快手（分享收藏与创作者导出）",en:"Kuaishou (Shares & Creator Export)",scope:"离线整理快手分享视频、个人标签与获批创作者 OpenAPI 导出",english:"Offline Kuaishou shared videos, tags & approved creator exports"),
        Self(id:"toutiao",zh:"今日头条（收藏备注与热榜桥）",en:"Toutiao (Bookmarks & Hot Bridge)",scope:"个人分享文章与阅读备注导入，或可选本机只读公共热榜 MCP 桥接",english:"Personal shared articles/notes or optional local hot-news MCP bridge"),
        Self(id:"keep-fitness",zh:"Keep 运动（去坐标 GPX 与摘要）",en:"Keep Fitness (GPX & Summaries)",scope:"离线导入 Keep 运动 GPX 轨迹与摘要，自动剥离全部 GPS 经纬度",english:"Offline Keep GPX & workout summaries with GPS coordinates stripped"),
        Self(id:"bilibili-community",zh:"B 站观看清单（分享与创作者版）",en:"Bilibili Watchlist & Creator",scope:"导入 B 站分享链接（含分P/时间戳）与获批 bilibili/toy 创作者导出",english:"Import Bilibili share links (?p=&t=) & approved creator exports")]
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
        "baidu-maps", "tencent-maps",
    ]
    static let optionalTokenBacked: Set<String> = [
        "cubox", "dingtalk", "wps365",
        "home-assistant", "ezbookkeeping", "health-phr", "webdav-drives", "finance-local",
        "rss-feeds",
        "flomo", "tencent-meeting-mcp", "feishu-workspace", "zhihu-mcp",
        "fliggy", "flight-master", "weibo", "qq-music",
        "douyin", "ximalaya", "baidu-netdisk", "netease-music",
        "smzdm", "huawei-health", "rail-12306-trips", "xiaohongshu-community",
        "tongcheng", "toutiao",
    ]
    static let tokenBacked: Set<String> = requiredTokenBacked.union(optionalTokenBacked)
    enum TrustTier: String, CaseIterable, Sendable {
        case official
        case localOffline
        case community

        func label(_ english: Bool) -> String {
            switch self {
            case .official: return english ? "Official" : "官方通道"
            case .localOffline: return english ? "Local offline" : "纯本地离线"
            case .community: return english ? "Community" : "社区第三方"
            }
        }
    }

    enum CatalogCategory: String, CaseIterable, Sendable {
        case office
        case mapsTravel
        case commerceLife
        case socialMedia
        case financeBills
        case smartHealth

        func label(_ english: Bool) -> String {
            switch self {
            case .office: return english ? "Work & Notes" : "办公与笔记"
            case .mapsTravel: return english ? "Maps & Travel" : "地图与出行"
            case .commerceLife: return english ? "Shopping & Life" : "电商与生活"
            case .socialMedia: return english ? "Social & Media" : "内容与社交"
            case .financeBills: return english ? "Finance & Bills" : "财务与账单"
            case .smartHealth: return english ? "Smart & Health" : "智能与健康"
            }
        }

        var symbol: String {
            switch self {
            case .office: return "doc.text"
            case .mapsTravel: return "map"
            case .commerceLife: return "bag"
            case .socialMedia: return "sparkles"
            case .financeBills: return "yensign.circle"
            case .smartHealth: return "house"
            }
        }
    }

    private static let officialTierIDs: Set<String> = [
        "wecom", "weread", "dida365", "tencent-docs", "apple-reminders", "apple-notes", "apple-weather",
        "google-workspace", "ms-teams", "linear", "slack", "amap-maps", "caiyun-weather", "mcdonalds",
        "variflight", "rollinggo-hotel", "rail-12306", "didi-ride", "luckin-coffee", "kuaidi100",
        "eastmoney", "futu-cloud", "qichacha", "tianyancha", "aqara-home", "hellobike-hitch",
        "ctrip-wendao", "qweather", "zhihu-open", "yuque", "cubox", "neodb", "dingtalk", "wps365",
        "flomo", "tencent-meeting-mcp", "feishu-workspace", "zhihu-mcp", "baidu-maps", "tencent-maps",
        "fliggy", "flight-master", "weibo", "qq-music", "douyin", "ximalaya", "baidu-netdisk",
        "netease-music", "smzdm", "huawei-health", "tongcheng",
    ]
    private static let localOfflineTierIDs: Set<String> = [
        "cn-bills", "cn-invoices", "bilibili-shelf", "xiaoyuzhou-podcast", "social-snapshots",
        "rss-feeds", "state-grid", "ctrip-trips", "taobao", "jd-orders", "pinduoduo", "xianyu",
        "vipshop", "meituan", "eleme", "dianping", "dewu", "freshippo", "suning", "sf-express",
        "cainiao", "qunar", "umetrip", "dida-chuxing", "air-china", "china-southern", "kuaishou",
        "keep-fitness",
    ]

    var trustTier: TrustTier {
        if Self.officialTierIDs.contains(id) { return .official }
        if Self.localOfflineTierIDs.contains(id) { return .localOffline }
        return .community
    }

    var category: CatalogCategory {
        switch id {
        case "wecom", "dida365", "tencent-docs", "apple-reminders", "apple-notes",
             "google-workspace", "ms-teams", "linear", "slack", "yuque", "cubox",
             "dingtalk", "wps365", "flomo", "tencent-meeting-mcp", "feishu-workspace",
             "baidu-netdisk", "webdav-drives":
            return .office
        case "apple-weather", "amap-maps", "caiyun-weather", "variflight", "rollinggo-hotel",
             "rail-12306", "didi-ride", "hellobike-hitch", "ctrip-wendao", "qweather",
             "baidu-maps", "tencent-maps", "fliggy", "flight-master", "rail-12306-trips",
             "ctrip-trips", "qunar", "tongcheng", "umetrip", "dida-chuxing",
             "air-china", "china-southern":
            return .mapsTravel
        case "mcdonalds", "luckin-coffee", "kuaidi100", "smzdm", "taobao", "jd-orders",
             "pinduoduo", "xianyu", "vipshop", "meituan", "eleme", "dianping", "dewu",
             "freshippo", "suning", "sf-express", "cainiao":
            return .commerceLife
        case "cn-bills", "eastmoney", "futu-cloud", "qichacha", "tianyancha",
             "ezbookkeeping", "cn-invoices", "finance-local", "state-grid":
            return .financeBills
        case "aqara-home", "home-assistant", "health-phr", "huawei-health", "keep-fitness":
            return .smartHealth
        default:
            return .socialMedia
        }
    }

    private static let searchKeywords: [String: String] = [
        "rail-12306": "火车票 高铁 动车 铁路 车次 余票 train ticket",
        "rail-12306-trips": "火车票 高铁 铁路 行程 购票 退票 改签 train",
        "didi-ride": "打车 网约车 出租车 叫车 ride taxi",
        "hellobike-hitch": "顺风车 拼车 打车 carpool hitch",
        "dida-chuxing": "顺风车 打车 拼车 出行 carpool",
        "taobao": "购物 电商 网购 淘宝 天猫 订单 shopping",
        "jd-orders": "购物 电商 京东 订单 保修 发票 shopping",
        "pinduoduo": "购物 电商 拼多多 pdd 拼单 订单 shopping",
        "xianyu": "二手 闲鱼 闲置 挂单 secondhand",
        "vipshop": "购物 电商 唯品会 特卖 退货",
        "meituan": "外卖 团购 餐饮 点餐 小票 food delivery",
        "eleme": "外卖 闪购 餐饮 点餐 food delivery",
        "dianping": "探店 美食 餐厅 评价 吃喝 food",
        "freshippo": "买菜 生鲜 超市 盒马 小票 grocery",
        "dewu": "球鞋 潮牌 鉴别 毒 dewu sneakers",
        "suning": "家电 电器 保修 苏宁 appliance",
        "sf-express": "快递 顺丰 运单 物流 查件 parcel",
        "cainiao": "快递 菜鸟 驿站 取件码 裹裹 parcel",
        "kuaidi100": "快递 物流 运单 取件码 parcel",
        "keep-fitness": "跑步 健身 运动 锻炼 轨迹 running workout",
        "huawei-health": "步数 运动 睡眠 健康 手表 steps health",
        "health-phr": "体检 医疗 健康 步数 睡眠 Apple Health Garmin",
        "cn-bills": "记账 账单 消费 订阅 微信账单 支付宝账单 finance",
        "ezbookkeeping": "记账 账本 收支 财务 ledger budget",
        "cn-invoices": "发票 报销 数电 OFD invoice tax",
        "state-grid": "电费 电力 阶梯电价 国网 抄表 electricity",
        "bilibili-shelf": "B站 哔哩哔哩 视频 收藏夹 bilibili",
        "bilibili-community": "B站 哔哩哔哩 视频 观看清单 bilibili",
        "qq-music": "QQ音乐 听歌 歌单 音乐 music",
        "qq-music-community": "QQ音乐 听歌 歌单 社区 music",
        "netease-music": "网易云音乐 听歌 歌单 日推 music",
        "ximalaya": "听书 播客 音频 有声书 podcast",
        "xiaoyuzhou-podcast": "播客 听播客 单集 节目 podcast",
        "weread": "看书 读书 书架 划线 笔记 book reading",
        "flomo": "笔记 卡片 闪念 浮墨 memo notes",
        "yuque": "笔记 文档 知识库 语雀 docs wiki",
        "cubox": "收藏 稍后读 书签 剪藏 bookmarks",
        "dida365": "待办 清单 任务 日程 todo task ticktick",
        "qweather": "天气 气象 预警 温度 weather",
        "caiyun-weather": "天气 气象 降水 预警 weather",
        "apple-weather": "天气 气象 预报 weather",
        "amap-maps": "地图 导航 路线 周边 maps",
        "baidu-maps": "地图 导航 路线 周边 maps",
        "tencent-maps": "地图 导航 路线 周边 maps",
        "eastmoney": "股票 基金 债券 炒股 研报 行情 stock",
        "futu-cloud": "股票 港美股 持仓 自选股 行情 stock",
        "finance-local": "股票 行情 A股 基金 财经 stock",
        "variflight": "机票 航班 飞机 延误 flight",
        "flight-master": "机票 航班 飞机 延误 flight",
        "umetrip": "机票 航班 飞机 行程 日历 flight",
        "air-china": "国航 机票 航班 行程单 flight",
        "china-southern": "南航 机票 航班 行程单 flight",
        "fliggy": "机票 酒店 旅游 飞猪 travel",
        "ctrip-wendao": "机票 酒店 攻略 旅游 携程 travel",
        "ctrip-trips": "机票 酒店 行程 确认单 携程 travel",
        "qunar": "机票 酒店 行程 去哪儿 travel",
        "tongcheng": "机票 酒店 商旅 出差 同程 travel",
        "rollinggo-hotel": "酒店 住宿 订房 hotel",
        "wps365": "WPS365 文档 表格 云文档 office",
        "dingtalk": "钉钉 待办 日程 办公 office",
        "feishu-workspace": "飞书 日历 文档 知识库 妙记 视频会议 逐字稿 任务 办公 lark docx wiki minutes vc",
        "tencent-meeting-mcp": "腾讯会议 会议 纪要 录屏 meeting",
        "tencent-docs": "腾讯文档 文档 表格 幻灯片 docs",
        "xiaohongshu-community": "小红书 种草 笔记 收藏 xhs",
        "douban-community": "豆瓣 书影音 电影 评分 短评 douban",
        "douyin": "抖音 短视频 收藏 字幕 douyin",
        "kuaishou": "快手 短视频 收藏 kuaishou",
        "weibo": "微博 热搜 时间线 weibo",
        "toutiao": "头条 新闻 热榜 资讯 news",
        "zhihu-open": "知乎 问答 热榜 zhihu",
        "zhihu-mcp": "知乎 问答 收藏夹 zhihu",
        "smzdm": "值得买 好价 比价 优惠券 deals",
        "mcdonalds": "麦当劳 点餐 汉堡 优惠券 food",
        "luckin-coffee": "瑞幸 咖啡 点单 自提 coffee",
        "baidu-netdisk": "百度网盘 网盘 云盘 文件 drive",
        "webdav-drives": "网盘 夸克 阿里云盘 OpenList WebDAV drive",
        "home-assistant": "智能家居 米家 涂鸦 美的 海尔 灯光 smart home",
        "aqara-home": "智能家居 绿米 门锁 场景 smart home",
        "rss-feeds": "RSS 订阅 新闻 博客 RSSHub feeds",
    ]

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let compactQ = q.replacingOccurrences(of: " ", with: "")
        let haystack = [
            id, zh, en, scope, english,
            trustTier.label(false), trustTier.label(true),
            category.label(false), category.label(true),
            Self.searchKeywords[id] ?? "",
        ].joined(separator: " ")
        if haystack.localizedCaseInsensitiveContains(q) { return true }
        return haystack.replacingOccurrences(of: " ", with: "").localizedCaseInsensitiveContains(compactQ)
    }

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
        if ExchangePackage.trusted(data, for:self, signature:nil) {return true}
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
        // Already distributed packages contain a pre-bodies guide. Keep signed
        // definitions byte-for-byte intact and fix only this known display text.
        func display(_ text: String) -> String {
            guard id == "feishu-workspace" else { return text }
            return text
                .replacingOccurrences(of: "其中 `docs` 读取云盘列表及可访问的 Docx 正文。",
                                      with: "其中 `docs` 只读取文件列表。需要正文请加 `,bodies`，同时需要配图请选 `docs,bodies,images`。")
                .replacingOccurrences(of: "Drive listings include readable Docx text.",
                                      with: "Use docs for file listings, docs,bodies for text, or docs,bodies,images for text and images.")
        }
        if thirdParty,installed(root),let data=try? LocalConnector.read(file(root,"definition.json"),max:262144),
           let pkg=try? JSONDecoder().decode(LocalConnector.Package.self,from:data) {
            return display(Self.catalogGuide(pkg.guide, agent: pkg.agent, english: en))
        }
        guard let dir=Bundle.main.resourceURL else{return ""}
        let text = (try? String(contentsOf:dir.appendingPathComponent("SourceGuides/"+id+"/"+(en ? "en":"zh-Hans")+"-human.md"),encoding:.utf8)) ?? ""
        return display(OddotLanguage.guide(text, english: en))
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
    static func execute(_ path:String,_ args:[String],input:Data?=nil,seconds:Double=90,environment:[String:String]=[:])throws->Data {
        let proc=Process(),out=Pipe(),stream=Pipe()
        proc.executableURL=URL(fileURLWithPath:path)
        proc.arguments=args
        proc.standardOutput=out
        proc.standardError=FileHandle.nullDevice
        proc.standardInput=input == nil ? FileHandle.nullDevice : stream.fileHandleForReading
        proc.environment=["PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"LC_ALL":"en_US.UTF-8"]
            .merging(OddotEdition.connectorEnvironment) { _, isolated in isolated }
            .merging(environment) { _, override in override }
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
      const Notes = Application('Notes');
      const rawFilter = String((argv && argv[0]) || '').trim();
      const filters = rawFilter
        ? rawFilter.split(/[,，]/).map(s => s.trim()).filter(Boolean)
        : [];
      const deletedFolders = new Set(['Recently Deleted', '最近删除', '最近刪除']);
      const col = Notes.notes;
      const ids = col.id();
      const names = col.name();
      const modDates = col.modificationDate();
      const locked = col.passwordProtected();
      let containers = [];
      try { containers = col.container.name(); } catch (e) { containers = []; }
      const out = [];
      for (let i = 0; i < ids.length; i++) {
        if (locked[i]) continue;
        const folder = containers[i] ? String(containers[i]) : '';
        if (deletedFolders.has(folder)) continue;
        if (filters.length > 0 && !filters.includes(folder)) continue;
        let body = '';
        try {
          const note = col.at(i);
          body = String(note.plaintext() || '').slice(0, 12000);
        } catch (e) {
          continue;
        }
        const dt = modDates[i];
        const iso = (dt && typeof dt.toISOString === 'function')
          ? dt.toISOString()
          : new Date().toISOString();
        out.push({id: String(ids[i] || ''), time: iso, title: String(names[i] || ''), body: body});
      }
      return JSON.stringify(out);
    }
    """
    static func reminders(_ selection:String,interactive:Bool) async throws->[[String:Any]] {
        let db=EKEventStore()
        if EKEventStore.authorizationStatus(for:.reminder) != .fullAccess {
            guard interactive,try await db.requestFullAccessToReminders() else{throw Failure("permission")}
        }
        let wanted = Set(
            selection.split { $0 == "," || $0 == "，" }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let calendars=db.calendars(for:.reminder).filter{wanted.isEmpty || wanted.contains($0.title)}
        guard !calendars.isEmpty else {throw Failure("scope")}
        let predicate=db.predicateForReminders(in:calendars)
        let completedCutoff = Date().addingTimeInterval(-90 * 86400)
        return try await withCheckedThrowingContinuation { result in
            db.fetchReminders(matching:predicate){ [db] items in
                _=db
                guard let items else {
                    let denied=EKEventStore.authorizationStatus(for:.reminder) != .fullAccess
                    result.resume(throwing:Failure(denied ? "permission":"reminders_read"))
                    return
                }
                var rows = [[String:Any]]()
                rows.reserveCapacity(items.count)
                for task in items {
                    if task.isCompleted {
                        let doneAt = task.completionDate ?? task.lastModifiedDate ?? task.creationDate ?? .distantPast
                        if doneAt < completedCutoff { continue }
                    }
                    let due = task.dueDateComponents.flatMap { Calendar.current.date(from: $0) }?.formatted() ?? ""
                    let priorityLabel: String = switch task.priority {
                    case 1...4: "[P1]"
                    case 5: "[P2]"
                    case 6...9: "[P3]"
                    default: ""
                    }
                    let urlText = task.url?.absoluteString ?? ""
                    let bodyParts = [
                        task.isCompleted ? "✓" : "○",
                        priorityLabel,
                        task.calendar.title,
                        due,
                        task.notes ?? "",
                        urlText,
                    ].filter { !$0.isEmpty }
                    rows.append([
                        "id": task.calendarItemIdentifier,
                        "time": (task.lastModifiedDate ?? task.creationDate ?? Date()).timeIntervalSince1970,
                        "title": task.title ?? "",
                        "body": bodyParts.joined(separator: " "),
                    ])
                }
                result.resume(returning:rows)
            }
        }
    }

    static func umetripCalendarEvents(interactive: Bool = true) async throws -> [[String: Any]] {
        let db = EKEventStore()
        if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            guard interactive, try await db.requestFullAccessToEvents() else {
                throw Failure("permission")
            }
        }
        let now = Date()
        let start = now.addingTimeInterval(-180 * 86400)
        let end = now.addingTimeInterval(365 * 86400)
        let predicate = db.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = db.events(matching: predicate)
        let flightRegex = try NSRegularExpression(pattern: #"(?<![A-Za-z0-9])([A-Z0-9]{2}\d{3,4})(?![0-9])"#)
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dtFormatter = DateFormatter()
        dtFormatter.locale = Locale(identifier: "en_US_POSIX")
        dtFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        var rows = [[String: Any]]()
        for event in events {
            let title = event.title ?? ""
            let notes = event.notes ?? ""
            let location = event.location ?? ""
            let calTitle = event.calendar.title
            let blob = [title, notes, location, calTitle].joined(separator: "\n")

            var matchedFlight = ""
            let nsBlob = blob as NSString
            let matches = flightRegex.matches(in: blob, range: NSRange(location: 0, length: nsBlob.length))
            for m in matches {
                let candidate = nsBlob.substring(with: m.range(at: 1))
                let prefix = candidate.prefix(2)
                if prefix.contains(where: { $0.isASCII && $0.isLetter }) {
                    matchedFlight = candidate
                    break
                }
            }
            let hasKeyword = blob.contains("航旅纵横")
                || blob.localizedCaseInsensitiveContains("umetrip")
                || blob.contains("航班")
            guard !matchedFlight.isEmpty || hasKeyword else { continue }

            let depDate = event.startDate ?? now
            let arrDate = event.endDate ?? depDate
            var row: [String: Any] = [
                "flight_no": matchedFlight,
                "local_date": dateFormatter.string(from: depDate),
                "depart_time": dtFormatter.string(from: depDate),
                "arrive_time": dtFormatter.string(from: arrDate),
                "summary": title,
                "location": location,
                "notes": notes,
                "calendar": calTitle,
            ]
            if !location.isEmpty {
                row["origin"] = location
            }
            rows.append(row)
        }
        return rows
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
        if id == "feishu-workspace" {
            guard request["kind"] as? String == id, request["root"] as? String == staging.path,
                  request["scope"] as? String == scope, request["action"] == nil else { throw Failure("scope") }
            request["filterRoot"] = root.path
        }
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
            input:try JSONSerialization.data(withJSONObject:request),seconds:180,
            environment:["ODDOT_DATA_HOME":root.path])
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
        }
        let hadPrevious = fm.fileExists(atPath: destination.path)
        if hadPrevious { try fm.linkItem(at: destination, to: previous) }
        guard rename(source.path,destination.path)==0 else{throw Failure("save")}
        do {
            try receiptData.write(to:file(root,"receipt.json"),options:.atomic)
        } catch {
            if hadPrevious, fm.fileExists(atPath: previous.path) { _ = rename(previous.path, destination.path) }
            else { try? fm.removeItem(at: destination) }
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
            if id == "feishu-workspace" || id == "wechat-export" {
                NotificationCenter.default.post(name: Notification.Name("oddot.mediaQueue.kick"), object: nil)
            }
            return true
        } catch {
            let code=(error as? ExtraSource.Failure)?.code ?? "sync"
            errors[id]=code
            try? Data(code.utf8).write(to:source.file(root,"failure"),options:.atomic)
            return false
        }
    }
}
