<p align="center"><a href="README.md">English</a>　·　<strong>简体中文</strong></p>

<p align="center">
  <a href="docs/assets/zh-cover.png"><img src="docs/assets/zh-cover.png" alt="奇异点 · Oddot，记住来龙去脉，接着做下一件事。流光图标与蓝紫色极光。"></a>
</p>

<!-- DEMO_VIDEO_START -->
<p align="center"><strong>奇异点 Oddot 产品演示</strong>　·　45 秒　·　720p30</p>

https://github.com/user-attachments/assets/486eb94e-c040-49df-b2c4-cbd6abea0b8c

<!-- DEMO_VIDEO_END -->

<p align="center">
  <strong>未开口，已着手。</strong><br>
  奇异点把邮件、会议和聊天里的约定整理成待办。你可以回看依据，选好要分享的内容，再交给 Work 里的智能体。
</p>

<p align="center">
  <a href="https://github.com/sheepyedu/Oddot/releases/latest"><strong>下载 Mac 版</strong></a> ·
  <a href="#安装奇异点"><strong>安装指南</strong></a> ·
  <a href="#核心亮点">核心亮点</a> ·
  <a href="#多端协作">多端协作</a> ·
  <a href="#界面风格">界面风格</a> ·
  <a href="#远程协作语音与隐私控制">远程协作</a> ·
  <a href="#展览开幕前">使用场景</a> ·
  <a href="#全渠道连接器">连接器</a> ·
  <a href="#原生音视频">原生音视频</a><br>
  <a href="#dreaming">Dreaming</a> ·
  <a href="#人物与项目">人物与项目</a> ·
  <a href="#待办与-work">待办与 Work</a> ·
  <a href="#每日复盘与周报">复盘</a> ·
  <a href="#本地优先与隐私">隐私</a> ·
  <a href="#从源码构建">源码构建</a> ·
  <a href="#端到端测试沙盒">测试沙盒</a>
</p>

> [!IMPORTANT]
> **Mac 端需要 Apple 芯片和 macOS 26 或更高版本。** 使用首页和 Dreaming 前，请先查看「设置」。若有「模型与 API」，请安装 Claude Code CLI。若没有，请安装并登录 Codex CLI。接入个人资料前，请先完成[安装和模型配置](#安装奇异点)。

## 核心亮点

| 你关心的事 | 奇异点如何帮忙 |
| :--- | :--- |
| **哪些事快到期了？** | 从已授权的邮件和对话里提取约定。发现重要或临近截止的待办时，通过系统通知提醒你。 |
| **当时是怎么定的？** | 一起查邮件、日历、会议记录和智能体会话，沿着来源回看决定经过。 |
| **会上那句话算定稿吗？** | 对照带时间的逐字稿回听原声，把仍需确认的意见单独列出来。 |
| **上次和谁做过类似的事？** | Dreaming 默认每两小时整理一次。按人物、项目、任务、知识和生活浏览记忆，也可以从人物关系图找回项目。 |
| **哪些工作可以交出去？** | 从待办预览 Work 草稿，选择要附上的依据。让两个智能体分屏工作，一个整理结果，一个独立复核。 |
| **这一周推进了什么？** | 从 24 小时活动分布、已完成的待办和每日手记回看一天，再用周报梳理进展和遗留事项。 |

<p align="center">
  <a href="docs/assets/zh-home.png"><img src="docs/assets/zh-home.png" alt="流光深色首页，蓝紫色光带环绕对话框和语音按钮"></a>
</p>

*本页应用截图均来自奇异点 Mac 端，使用流光深色界面和模拟数据。点击图片可查看原图。*

## 多端协作

在 Mac 上整理资料，出门时用 iPhone 追问进展，走到现场再用手表记下新发现。手机和手表可以分别启用。

| 平台 | 可以做什么 | 开始使用 |
| :--- | :--- | :--- |
| [Mac](macOS/) | 维护本地索引和记忆，运行对话与 Work，管理已配对设备的权限。 | [安装、权限与配对](macOS/RELEASE-0.10.md) |
| [iPhone](ios/) | 查看记忆、聊天、更新待办或跟进 Work。远程操作需要 Mac 保持唤醒并联网。 | [扫码配对与缓存](ios/RELEASE-1.03.md) |
| [Apple Watch](watchOS/) | 用奇异点 Pulse 录音、勾选待办。手表与 Mac 通过同一 Apple 账号的 iCloud 云盘同步。 | [录音、待办与小组件](watchOS/RELEASE-1.03.md) |
| [Relay](relay/) | 在自己的服务器上部署中继，让手机在外网连接 Mac。也可以配置局域网直连。 | [部署中继与推送](relay/RELEASE-1.03.md) |
| [Windows 预览版](windows/) | 在 x64 电脑上使用聊天、记忆、待办和 Work，也能配对 iPhone。手表同步需要 Mac。 | [安装与功能差异](windows/README.md) |

iPhone 和 Apple Watch 的模拟器包只能在模拟器中运行。真机需要配置 Apple 开发团队、签名和相应权限。中继默认使用队列模式，锁屏推送需要另配 APNs。

### 界面风格

在 **设置 → 通用 → 界面风格** 选择 **流光（Flow）**，就能看到首页的蓝紫色光带和半透明面板，程序坞图标也会同步更新。Mac 默认使用 **青摺（Aizuri）**，以和纸、靛青和朱印呈现木版画质感。外观可单独设为浅色、深色或跟随系统。

<p align="center">
  <a href="docs/assets/zh-styles.png"><img src="docs/assets/zh-styles.png" width="640" alt="深色界面风格设置，右侧已选流光，左侧为青摺预览"></a>
</p>

## 远程协作、语音与隐私控制

| 功能 | 从这里开始 |
| :--- | :--- |
| **远程 Work** | 在「设置 → 远程服务器」添加 SSH 主机，再从 Work 聊天或终端选择主机与项目目录。远端会话无法调用 Mac 的本地记忆工具，协作组可以通过公告板交换进展。 |
| **检索远程会话** | 单独接入[远程 Codex](macOS/Resources/Guides/codex-remote/zh-Hans-human.md)，选择远端的 `~/.codex` 或自定义目录。会话正文增量同步，附件保留远端引用。 |
| **企业微信** | 用手机[扫码授权机器人](macOS/Resources/SourceGuides/wecom/zh-Hans-human.md)。初始只选待办，还可按权限读取日历、会议安排、文档索引和机器人会话信息。员工聊天正文不在读取范围内。 |
| **语音追问** | 在「设置 → 语音」选择原生 Codex 或本地极速流，再从首页开始对话。可以在播报时插话。本地模式在 Mac 上识别和合成语音，回答仍由所选模型生成。 |
| **隐私过滤与 Hook** | 在「连接器 → Hook」配对本机过滤程序，对选定来源先过滤再保存。另可[测试事件和模型输入](docs/hooks.zh-CN.md)，测试默认关闭，退出应用后重置。 |

## 展览开幕前

**「城市切片」开幕前，还有哪些事没定？**

印厂在邮件里说周三中午截稿。策展人林一在群里答应量展板，日历上只写着下午四点去展厅。奇异点把这三条记录放到一起，指出送印前还缺的关键信息是**两块入口展板的内框净宽**。到现场时，顺便带上哑光纸样张，就能在展灯下核对反光情况。

<p align="center">
  <a href="docs/assets/zh-chat.png"><img src="docs/assets/zh-chat.png" alt="流光深色聊天页汇总签样期限、展厅碰面时间和待确认的展板尺寸"></a>
</p>

| 接下来 | 可以这样问 |
| :--- | :--- |
| 查证 | 「哪封邮件写了截稿时间？林一说的是会去量，还是已经量好了？」 |
| 核对记忆 | 「平面图和现场记录的宽度差了多少？看一下两边量的是不是同一个位置。」 |
| 持续跟进 | 「每个工作日上午九点列出还在等别人回复的事，按截止时间排序。」 |
| 分工 | 「按作品目录做一份送印清单，再请另一个智能体独立清点文件，把差异列出来。」 |

## 全渠道连接器

从 **连接器 → 可使用** 选一个来源，打开接入指南，核对账号、目录和权限后再同步。你可以先接入邮箱和日历，等需要核对设计稿或讨论记录时再添加其他来源。

<p align="center">
  <a href="docs/assets/zh-connectors.png"><img src="docs/assets/zh-connectors.png" alt="流光深色界面的可使用连接器，包括 Gmail、Notion、GitHub、日历和 Zoom"></a>
</p>

| 类别 | 来源举例 |
| :--- | :--- |
| 邮件与日程 | Gmail、IMAP 邮箱、EML 文件、日历、提醒事项 |
| 笔记与协作 | Apple 备忘录、Notion、飞书、企业微信、GitHub、Linear、Slack |
| 消息与会议 | 信息、WhatsApp、奇异点 Pulse、Just Press Record、Zoom、腾讯会议 |
| 本机活动与归档 | 浏览器历史、应用使用记录、X 导出文件 |
| 智能体会话 | Codex、远程 Codex、Claude、Antigravity、Orca |
| 天气 | Apple 天气快捷指令或自选预报源 |

具体来源以应用中可用的连接器和已授予的权限为准。[查看中英文接入指南](connectors/CONNECTORS.md) · [阅读清单导入示例](macOS/Examples/reading-log.json)

在 Mac 主聊天的「完全访问」模式下，可以问“刚才飞书和微信里发的验收编号分别是什么”。助手可按需调用 `connector_sync`，先用 `{}` 查看已连接来源和最近同步时间，再用 `{"sources":["feishu","wechat"]}` 刷新指定来源（每次最多 8 个）。运行中用 `job_id` 查进度，成功后用 `database_search` 查询本地缓存，无须等待 Dreaming。同步成功只代表来源已刷新。未授权、暂停、需交互或同步失败的来源会单独说明。

## 原生音视频

在现场说一句「哑光纸先试一张」，和确认整批印刷是两回事。回到 Mac 后，可以先查看带时间的逐字稿，再回听那几秒原声，判断这次讨论定下了什么。

<p align="center">
  <a href="docs/assets/zh-audio.png"><img src="docs/assets/zh-audio.png" alt="流光深色首页正在播报，彩色光环下方显示波形和静音、打断、挂断按钮"></a>
</p>

- **原声与逐字稿**　[Just Press Record](macOS/Resources/Guides/just-press-record/zh-Hans-human.md) 和奇异点 Pulse 可提供录音。经你同意后，奇异点通过已登录的 Codex 将音频片段交给具备音频权限的 Astra 处理，保留本地原件供核对。
- **关联项目**　另行授权录音服务读写记忆后，它可以核对人名与项目，并依据逐字稿新增或修订记忆。请先查看[完整记忆访问范围](#本地优先与隐私)。
- **会议音视频**　[Zoom](macOS/Resources/Guides/zoom/zh-Hans-human.md) 可读取导出的聊天、字幕和录制信息。[腾讯会议](macOS/Resources/Guides/tencent-meeting/zh-Hans-human.md) 可从本地录像核对会议时间和时长。各来源可读取的内容不同，导入录像不代表已分析全部画面。

## Dreaming

你忙着准备展览时，Dreaming 会沿着时间线整理资料。打开「整理」就能看到当天有哪些关键节点、哪些问题还在等你回答，以及涉及哪些人和项目。

<p align="center">
  <a href="docs/assets/zh-dreaming.png"><img src="docs/assets/zh-dreaming.png" alt="Dreaming 概览将印厂来信、现场测量和看样安排整理到同一条时间线上"></a>
</p>

| 阶段 | 如何整理 |
| :--- | :--- |
| **首次整理** | 先确认要整理的来源。奇异点为已授权的可用历史建立本机索引，标出最近 30 天的记录。 |
| **起草与复核** | 按批次提取事实，回查依据，合并重复记忆，修订已变化的内容。 |
| **增量整理** | 默认每两小时检查新增或修订的记录，间隔可调。离线较久时优先处理最近 48 小时的变化，再补查积压记录。 |
| **晚间复盘** | 汇总当日进展和未决事项。晚到的记录可以触发对已有日报的修订。 |

首次整理完成后，新资料按设定的间隔在后台整理，默认每两小时一次。单个来源一次同步新增至少 1,000 条可整理的记录时，奇异点会询问是否立即整理。选择「稍后」会保留原计划，也可以随时打开「整理」并选择「立即整理」。仅首次整理期间，记忆和待办暂时只读，仍可浏览、搜索和使用 Work。此后的增量、每日和补充整理在后台运行，可照常聊天和编辑。

### 人物与项目

记忆库分为**人物、项目、任务、知识、生活**。想不起展览名称时，从「人物」找到林一，就能顺着关联记录回到「城市切片」，再看谁负责入口设计、哪项任务仍待确认。

<table>
<tr>
<td width="40%"><a href="docs/assets/zh-people.png"><img src="docs/assets/zh-people.png" alt="人物关系图，围绕当前用户显示五位模拟联系人"></a></td>
<td width="60%"><a href="docs/assets/zh-projects.png"><img src="docs/assets/zh-projects.png" alt="城市切片和河畔小志的项目卡片、成员及进度"></a></td>
</tr>
<tr><td><strong>人物关系</strong> · 从名字找到一起做过的事</td><td><strong>项目卡片</strong> · 回看成员、任务和进度</td></tr>
</table>

在 **记忆 → 人物 → 项目** 选择两个或三个项目，点击维恩图交叠区域可查看共同成员。直接关联项目或通过同一任务相关的人都会计入，每人只算一次。私密和已冻结的记忆不参与统计。

<details>
<summary>查看五类记忆的总览</summary>

<p align="center">
  <a href="docs/assets/zh-memory.png"><img src="docs/assets/zh-memory.png" alt="记忆总览，包含五类记忆的数量、置顶记录和搜索框"></a>
</p>

</details>

在 Mac 上按 **⌘F** 打开全局搜索。点击记忆结果会进入对应分类并打开命中的卡片。要发起对话，可单独选择「问奇异点」。在聊天记录或终端内查找用 **⇧⌘F**。

## 待办与 Work

在待办列表里点开一项，先核对时间、关联人物和来源。仅凭名称匹配的卡片只供本机查看，正文里提到的时间也不会改动截止日期。

**点纸飞机，将待办附加到主聊天草稿。** 你可以补充要求，确认后再发送。Mac 主聊天开启「完全访问」后，也可以直接用关键词或编号（如 #P40）查询私密待办，无需手动附加。

Dreaming 可以将从微信、飞书或录音中提炼出的普通工作任务保留为普通任务。任务必须明确归为工作并确认不含私密内容。保密事项、健康和账单等受保护来源以及已经设为私密的卡片仍受保护。普通关联不会改变其他卡片的权限。

**在「···」中选择「预览 Work 草稿」。** 私密待办不能交给 Work。普通待办默认只带待办本身。勾选关联任务或来源摘录时，可以直接看到草稿全文如何变化。确认后，奇异点会新建本机 Work 对话，保留原草稿和附件。新对话默认关闭记忆读取，**在 Work 中点击发送才会提交**。

<table>
<tr>
<td width="59%"><a href="docs/assets/zh-tasks.png"><img src="docs/assets/zh-tasks.png" alt="按优先级显示的送印待办，右侧有纸飞机按钮"></a></td>
<td width="41%"><a href="docs/assets/zh-handoff.png"><img src="docs/assets/zh-handoff.png" alt="Work 草稿预览，关联任务和来源摘录均未勾选"></a></td>
</tr>
<tr><td><strong>待办清单</strong> · 找到周三中午到期的签样任务</td><td><strong>草稿预览</strong> · 逐项选择要分享的内容</td></tr>
</table>

### Work 分屏协作

让 Codex 对照平面图检查版式，让 Claude Code 独立清点送印文件。右侧清点出 **2 张入口展板、4 张海报、12 张作品说明牌，共 18 张**。左侧仍在等内框尺寸。现在可以确认数量，尺寸还需要现场复测。

<p align="center">
  <a href="docs/assets/zh-work.png"><img src="docs/assets/zh-work.png" alt="Work 左栏用 Codex 复核版式，右栏用 Claude Code 清点 18 张印刷品"></a>
</p>

- **并排工作**　在聊天、终端和 Desktop 之间切换。将聊天或终端标签拖到另一栏边缘，分成两栏或三栏，拖动分隔线调整宽度。
- **分工与核验**　在首页创建协作组并指定成员，通过公告板交换进展和核验结果。只把允许组员看到的内容写进公告板。
- **按会话授权**　本机会话可选择「工作」「工作与生活」「指定连接器」或「不使用记忆」。文件和终端权限单独控制。Work 也支持配置好的本机 DeepSeek Harness（DSH）。

## 每日复盘与周报

「复盘」按小时展示不同来源的活动记录。格子深浅反映记录数量，不能据此推算工时。结合已完成的待办和每日手记，回看今天做了哪些决定、明天还要等谁回复。

<table>
<tr>
<td width="59%"><a href="docs/assets/zh-review.png"><img src="docs/assets/zh-review.png" alt="按小时查看六个来源的活动记录数"></a></td>
<td width="41%"><a href="docs/assets/zh-brief.png"><img src="docs/assets/zh-brief.png" alt="城市切片周报，列出选片进展、签样期限和三项检查"></a></td>
</tr>
<tr><td><strong>每日复盘</strong> · 24 小时活动分布</td><td><strong>周报</strong> · 进展、截止时间与下一步</td></tr>
</table>

开启自动整理后，日报安排在每天 22:00，周报安排在每周日 22:00。保持 Mac 唤醒、应用运行且模型可用，便于按时生成。历史报告可以在本机回看。

## 本地优先与隐私

**记忆库、索引和报告保存在 Mac 上。** 启用模型、同步或协作时，请根据任务核对哪些内容会离开这台电脑。

- **连接器与过滤器**　按来源选择账号、目录或范围。配对的本机过滤程序可读取所选来源入库前的原文。模型输入 Hook 只覆盖支持的文本路径，图片、直接读文件和实时音频另行处理。
- **模型与录音**　所选模型可能收到任务上下文。录音前请征得参与者同意。录音服务的完整记忆授权包括私密和冷冻记忆，相关片段可能随音频发送给模型，可在连接器中撤销该授权。
- **Work**　Work 的记忆工具排除私密和冷冻卡片。手动粘贴的文字、勾选的来源和直接提供的文件仍会进入对应会话。
- **随身设备**　可在 Mac 撤销手机配对。设备离线时可能暂时保留缓存。手表使用单独的 iCloud 云盘通道，默认排除私密待办。

## 安装奇异点

[下载 Oddot 0.10（构建 4）](https://github.com/sheepyedu/Oddot/releases/tag/v0.10) · [Codex 版](https://github.com/sheepyedu/Oddot/releases/download/v0.10/Oddot-0.10-4-codex-macOS-arm64-notarized.zip) · [DeepSeek 版](https://github.com/sheepyedu/Oddot/releases/download/v0.10/Oddot-0.10-4-deepseek-macOS-arm64-notarized.zip)

两个安装包均已通过 Apple 公证。安装更新时保留原有的应用名称、安装位置和资料目录。从早期临时签名版本迁移时，macOS 可能要求重新确认权限。

可从 [Oddot 仓库](https://github.com/sheepyedu/Oddot) 获取源码，按[下方步骤构建](#从源码构建)。已有安装包时，请先按 [Mac 安装说明](macOS/RELEASE-0.10.md) 核对来源、SHA-256 和签名。本地 Debug 构建采用临时签名。

如果已在使用奇异点，请在替换应用前保存草稿，等 Work 和同步完成后暂停定时任务，退出应用，并按[备份与回退清单](docs/UPGRADE.zh-CN.md)备份完整资料目录。

1. **安装奇异点。** 解压安装包，将 `Oddot.app` 移到 `~/Applications`。如果需要同时使用两种构建配置，请先看下方的并存说明。
2. **配置首页。** [选择首页模型](#选择首页模型)，试发一条不含私人资料的消息，确认能收到回复。如果恢复了已有资料，请先抽查记忆、聊天和 Work 历史，再重新确认权限、定时任务和设备配对。
3. **启动 Dreaming。** 到「连接器 → 可使用」接入并同步一个常用来源，核对记录。首次整理要求首页设为「完全访问」，资料片段可能发送给所选模型。了解权限后，再确认要整理的来源。

两种构建配置的应用都叫 `Oddot.app`。如需并存，请分别解压到不同目录，在访达中将 DeepSeek 版改名为 `Oddot DeepSeek.app`。保留 `.app` 后缀，再将两者移到 `~/Applications`。遇到替换提示请取消。两种配置的资料与权限独立，同一种配置的多个副本会共用资料。

### 选择首页模型

- **设置中有「模型与 API」**　安装 Claude Code CLI（`claude`），选择「添加配置」或「本机导入」。支持从 DSH、Claude Code、Codex 和环境变量中导入。核对服务地址和模型，按需填写 API Key，选择服务商支持的协议（Anthropic Messages、OpenAI Responses 或 OpenAI Chat Completions）。点「测试连接」会发送一条简短请求，可能产生费用。保存并启用配置，密钥存放在系统钥匙串中。首页固定使用这里选定的模型，Work 可独立切换。
- **设置中没有「模型与 API」**　安装 Codex CLI（`codex`）并登录，确认账号能使用所选模型。音频功能可能需要额外权限。

同时使用两种配置时，请在 iPhone 上分别配对。邀请名称末尾的 8 位十六进制字符对应身份指纹的前 4 个字节。当前手表端只读取 iCloud 默认目录中的待办，独立通道默认关闭，需配合支持该通道的手表端使用。

## 从源码构建

准备 Apple 芯片 Mac、macOS 26 或更高版本、含 macOS 26 SDK 的完整 Xcode、Homebrew 和 Git。构建脚本会按锁文件打包独立的 Python 3.12 运行环境。

```sh
git clone https://github.com/sheepyedu/Oddot.git
cd Oddot
brew install uv zstd
(cd connectors && uv sync --locked --python 3.12 --managed-python)
CONFIGURATION=Debug ./macOS/build.sh
```

本地开发默认使用 Codex，输出到 `macOS/.build/Derived/Build/Products/Debug/Oddot.app`。通过 `ODDOT_EDITION=deepseek CONFIGURATION=Debug ./macOS/build.sh` 构建带「模型与 API」设置的版本。请勿用开发构建覆盖正式安装。

正式发布需要配置对应团队的 Developer ID Application 签名身份及 Apple 公证凭据。维护者可按[发布清单](docs/UPGRADE.zh-CN.md)运行 `ODDOT_NOTARY_PROFILE=Oddot-Notary bash macOS/Tools/build-editions.sh`，生成两个 ZIP 及校验文件。

<details>
<summary><strong>离线检查与源码入口</strong></summary>

每个 PR、合并队列条目和推送到 `main` 的提交都会在 Linux 上运行 [Oddot / quick](.github/workflows/quick.yml)。它检查 Swift 语法，编译两套产品配置并验证正确和错配的清单，构建 Windows 前端，运行 Windows 离线测试以及连接器、指南、远程协议和中继测试。要在本地复现，请在干净的仓库副本中准备 Swift 6、Node 24 和上面的 Python 依赖。

```sh
(cd windows && npm ci --ignore-scripts --no-audit --no-fund)
./ci/quick.sh
```

涉及 Apple 端、产品配置或 CI 的非草稿 PR 通过快检后，另在 Mac 上运行 [Oddot / native](ci/native.sh)，检查两版应用的 Swift 类型，测试原生连接器、更新校验、过滤器、样式和手机核心。可在 Mac 上运行 `./ci/native.sh`，或在 Actions 中选择 **Oddot PR checks → Run workflow** 执行两项检查。发布前可在 **Oddot full checks → Run workflow** 选择单组或全部四组回归。

新增 Swift 文件和 `connectors/tests/test_*.py` 中的连接器测试会自动纳入检查。Windows 离线回归可添加到 `ci/quick.sh` 已列出的测试文件，也可将新文件加入清单。依赖真实账号、设备或付费模型的测试请单独运行。

准备好上面的 Python 依赖后，在仓库根目录运行 `./check`。默认执行 Python 和 Swift 检查，可按需组合，也可以用 `./check all` 运行[全部四组检查](.github/workflows/checks.yml)。

运行 `bash macOS/Tools/check-core.sh` 时，连接器、更正、历史数据和三时区检查在同一版本下只编译一次。默认同时运行 Codex 的 Dreaming 2.0 和恢复测试。各组使用不同的临时目录和独立进程，运行结束清理。只跑前面三组可用 `ONLY_EDITION=CODEX bash macOS/Tools/check-core.sh focused`（另一个版本用 `DEEPSEEK`）。原来的单项脚本仍然可用。`ci/connector-cases.json` 提供两端共用的来源状态样例。Windows 测试实际账号和时间线，Mac 测试权限判定及读取前复核。

| 命令 | 覆盖范围 |
| :--- | :--- |
| `./check python` | 连接器、写入重试、指南、远程协议和手机中继。 |
| `./check swift` | 两份连接器清单、界面风格、模型服务、资料和手表隔离、更新签名、原生来源、任务关联、事务恢复、Dreaming、隐私过滤和手机网关。 |
| `./check gui` | 聊天查找、首次引导、待办创建与跨进程重开。需要登录 macOS 桌面。 |
| `./check build` | 两种配置的 Debug 应用、签名、内嵌运行依赖、并发 MCP 会话、远程协作、媒体、语音和手表。 |

| 模块 | 源码 |
| :--- | :--- |
| 原生应用 | [SwiftUI 窗口](macOS/Oddot/OddotApp.swift) · [应用状态](macOS/Oddot/OddotStore.swift) · [界面风格](macOS/Oddot/StyleSettingsView.swift) |
| Dreaming | [调度](macOS/Oddot/DreamSchedule2.swift) · [首次索引](macOS/Oddot/FirstDreamIndex.swift) · [增量索引](macOS/Oddot/DreamDeltaIndex.swift) |
| 智能体工具 | [MCP](macOS/Oddot/OddotMCP.swift) · [记忆工具](macOS/Oddot/MemoryTools.swift) · [Work 授权](macOS/Oddot/WorkMemory.swift) |
| 数据来源 | [Python 适配器](connectors/oddot_connectors/) · [扩展来源](macOS/Resources/OddotID/connector_sources.py) · [目录服务](macOS/Tools/Exchange/) |
| 远程与隐私 | [远端服务](macOS/Resources/OddotRemote/) · [Hook 注册](macOS/Oddot/OddotHooks.swift) · [入库过滤](connectors/oddot_connectors/filter_gate.py) |

</details>

## 端到端测试沙盒

[E2E 沙盒](e2e-sandbox/README.md)用独立应用标识、模拟资料、虚拟权限和本机模拟服务运行真实 SwiftUI 界面。在仓库根目录执行以下命令，打开带有日常工作数据的示例环境。

```sh
cd e2e-sandbox
export ODDOT_SANDBOX_SIGNING=adhoc
./sandbox build
./sandbox open --world demo --preset daily-rich
```

测试覆盖 Dreaming、聊天、双向语音、连接器隐私和远程协作。正式应用不包含沙盒控制接口。

## 开源许可

奇异点以 [MIT 许可证](LICENSE) 开源。随附的第三方软件保留各自许可条款，详见[第三方声明](THIRD_PARTY_NOTICES.md)。

[Oddot 仓库](https://github.com/sheepyedu/Oddot) · [Mac 安装说明](macOS/RELEASE-0.10.md) · [升级清单](docs/UPGRADE.zh-CN.md) · [English](README.md)
