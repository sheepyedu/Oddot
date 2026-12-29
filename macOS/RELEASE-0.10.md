# 奇异点 Oddot for Mac 0.10（构建 1）

从旧版首次升级，请先看[迁移和签名清单](../docs/UPGRADE.zh-CN.md)。本版使用新的应用标识和资料目录。Mac 负责保存资料、处理对话和执行 Work。手机网关和奇异点 Pulse 手表同步可以分别启用。

Oddot 的 Codex 和 DeepSeek 两个独立更新通道均从构建 1 开始，各自保留原有资料目录。从使用较大构建号的内部测试版升级，请手动替换同一版本的应用一次。后续构建号递增，可通过应用内更新。流光首页输入时只显示外层光带，两套界面的轨道图标和标题栏已调小，青摺与流光的 Dock 图标使用相同的留白。

本版修复了首页顶部提示与光带之间的黑条。已有首次整理记录的资料库可以直接查看历史。如需继续自动整理，在「整理」中确认增量整理的来源与模型服务。流光待办改用小旗表示重要，用锁表示仅本机。

修复了首次整理中断后已提交数据的统计显示，也修复了流光图标导致的日历读取组件校验失败。IMAP 直连中断时可以通过系统设置的 HTTP 代理建立加密连接，证书验证或登录失败时会直接停止。飞书会区分临时网络问题与授权失效。两个版本需要分别完成飞书授权。若原授权已失效，请在对应版本的「设置连接」里用原飞书应用和账号重新授权，保留原有会话选择，再点「立即同步」。

## 安装与启动

1. 请在配备 Apple 芯片、运行 macOS 26 或更高版本的 Mac 上打开[下载页](https://syhy.work/oddot/)。使用 Codex 登录时选 `Oddot-0.10-1-codex-macOS-arm64.zip`，需要「模型与 API」时选 `Oddot-0.10-1-deepseek-macOS-arm64.zip`。将 ZIP 和对应的 `.zip.sha256` 文件放在同一目录，在该目录运行匹配的一行命令。看到 `OK` 后再解压。

   ```sh
   shasum -a 256 -c Oddot-0.10-1-codex-macOS-arm64.zip.sha256
   shasum -a 256 -c Oddot-0.10-1-deepseek-macOS-arm64.zip.sha256
   ```
2. 等待已有任务完成并退出旧应用。两个压缩包中都叫 `Oddot.app`，请分别解压到不同目录。如需并存，先在访达中将其中一个改名，例如 `Oddot Work.app`，再把两者移到 `~/Applications`。遇到替换提示请取消。升级时保留原文件名，核对要更新的那份应用。两种配置的资料和权限独立，升级无需删除资料。
3. 本地签名的应用未经 Apple 公证。确认来源可信后按系统提示打开，必要时在「隐私与安全性」重新授权。先验证首页对话，再按「连接器 → 可使用」中的列表逐项接入。

## 配置首页与 Dreaming

如果「设置」中有「模型与 API」，请先安装 Claude Code CLI（`claude`）。点「添加配置」，或用「本机导入」从 DSH、Claude Code、Codex 或环境变量读取已有配置。核对服务地址、API Key、模型和协议，可选 Anthropic Messages、OpenAI Responses 或 OpenAI Chat Completions。点「测试连接」会向所填地址发送简短请求，可能产生费用。保存并启用配置后，密钥存放在系统钥匙串中。默认推荐 DeepSeek 1214（`deepseek-v4-1-flash-261214`）。首页固定使用这里选定的模型，Work 可独立切换。

如果没有该设置页，请安装 Codex CLI 并登录自己的账号。两种方式都可以先试发一条不含个人资料的消息，确认有回复后再授权整理。

从源码构建时，先按[构建说明](../README.zh-CN.md#从源码构建)准备 Xcode、uv、zstd 和 Python 环境。在仓库根目录运行 `ODDOT_EDITION=codex CONFIGURATION=Release bash macOS/build.sh` 或 `ODDOT_EDITION=deepseek CONFIGURATION=Release bash macOS/build.sh`。运行 `bash macOS/Tools/build-editions.sh` 会将两套安装包及校验文件分别放进 `dist/codex/` 和 `dist/deepseek/`，不会自动安装。

## 连接器市场

「连接器 → 导入连接器」统一使用奇异点市场。旧市场已下线，原有本地定义仍按原签名和格式校验。切换到新版不会重置已连接账号或同步设置。

如果旧版无签名定义的摘要已变更，请重新下载对应定义，核对范围后再同步。「下载定义」只安装经校验的配置和指南。「指南包」提供离线 JSON 和图文说明。使用具体服务时仍需按提示授权。

## 连接 iPhone

1. 在「设置 → 手机端」打开手机连接。要从外网使用，先在自己控制的服务器部署 [Oddot Relay](../relay/RELEASE-1.03.md)，填写 HTTPS 地址和令牌，确认中继已连接。
2. 生成一次性配对码。在 iPhone 扫码并核对电脑和指纹。邀请名称末尾的 8 位字符对应指纹的前 4 个字节，可区分同一台 Mac 上的两份应用。若启用令牌，请在 Mac 使用「复制中继令牌」，通过安全方式在手机确认页单独填写。该按钮会在 60 秒后清除仍未被覆盖的剪贴板内容。
3. 在已配对设备一栏核对「远程中继」状态和 Work 权限。默认优先中继，若提供了局域网地址也可备用。关闭 Mac 的 Wi-Fi 前应确认另有网络连接。建议仅将手机切换为蜂窝网络，创建一条测试待办，核对 Mac 是否收到。
4. 需要停用设备时在 Mac 撤销。设备离线时收到撤销前可能还能看到本机缓存。Mac 睡眠或退出时无法执行新任务。

## 连接 Apple Watch

1. 安装 [Oddot Pulse](../watchOS/RELEASE-1.03.md)。Mac 和手表使用同一 Apple 账号并开启 iCloud 云盘。
2. 打开「连接器 → Oddot Pulse」，检查共享容器标识。当前手表端只读取默认的 `Todos/` 目录。若设置提示使用独立目录，该通道默认关闭，开启后会写入单独的 iCloud 快照，当前手表端无法读取。请在使用默认目录的应用中点「立即同步待办」，在手表待办页刷新、完成一项并撤销，核对 Mac 的变化。
3. 录音前请征得参与者同意。开启录音同步和音频处理前核对保存位置、麦克风权限及所选模型可访问的内容。手表与 Mac 独立使用 iCloud 文件，不需要手机令牌。

## English quick start

[Download Oddot for Mac](https://syhy.work/oddot/en.html). Both editions start at build 1. If you have a higher-numbered test build, replace the matching app manually once. Keep its name and data folder. Future updates use separate channels.

Open **Connectors → Import connectors** for the Oddot catalog. The legacy catalog has retired. A definition contains setup instructions and configuration. Authorize each service separately. If a previous unsigned definition no longer matches the current digest, download the new definition and review the scope before syncing.

On an Apple silicon Mac running macOS 26 or later, run the matching checksum command above. Quit the existing app and extract each ZIP into a different folder. Both contain `Oddot.app`. To install both, rename one in Finder (for example, `Oddot Work.app`) before moving them to `~/Applications`. The apps are ad hoc signed and have no Apple notarization.

For `codex`, install the Codex CLI and sign in. For `deepseek`, install the Claude Code CLI and open **Settings → Model & API**. Add or import a profile, verify the endpoint and protocol, test the connection and activate the profile. Home uses the model selected here. Work can switch separately. See [build and model setup](../README.md#build-from-source) for both source builds.

In **Settings → Mobile**, enable the gateway, configure your HTTPS relay and scan a one-time invitation. Check the host fingerprint and enter any token separately. Pair each installation separately. For Watch, enable iCloud Drive on both devices and open **Connectors → Oddot Pulse**. The current Watch app reads only the default `Todos/` folder. The separate channel is off by default and requires a compatible Watch client.
