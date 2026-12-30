# 奇异点 Oddot 升级清单

**Mac 0.10（构建 4）**　Codex 与 DeepSeek 使用独立更新通道。升级前请保存草稿并等待任务完成。保留原安装路径和应用名称。首次从临时签名迁移至正式签名时，按 macOS 提示确认需要的权限。

「连接器 → 导入连接器」统一使用奇异点市场。旧市场已下线，原有本地定义仍按原签名和格式校验。切换到新版不会重置已连接账号或同步设置。

## 从 Jarvis 首次迁移到 Codex 版

已有 Oddot 资料的用户只需备份并替换对应的应用，保留资料目录。以下自动导入步骤仅适用于 Jarvis 首次迁往 Codex 版。DeepSeek 版使用独立的 `~/Library/Application Support/Oddot-DeepSeek/` 目录和 `local.oddot.desktop.deepseek` 标识，不会自动导入 Jarvis 资料。

1. **先退出，再备份。** 保存未发草稿，等 Work、录音、整理和手机同步结束。暂停旧版定时同步并退出应用。在访达按 ⇧⌘G 前往 `~/Library/Application Support/`，备份以旧版英文名命名的整个文件夹。暂时保留旧应用和原目录。
2. **手动安装新包。** 核对发布方提供的校验值，把 `Oddot.app` 放入应用程序目录并启动。首次启动会在同一台 Mac、同一系统账户下自动复制旧资料。目标为 `~/Library/Application Support/Oddot/`。复制期间请保持旧版关闭。发现两套已有资料时不会自动合并或覆盖。
3. **核对后再启用同步。** 抽查人物和项目关联、私密与冻结记忆、聊天、待办、复盘，以及 Work 历史里的文件夹和派发结果。从历史列表重新打开已保存的会话。本机持有的协作板、修订与附件引用按所有者恢复，需重新邀请成员。偏好和侧边栏采用新版默认值。草稿、运行中的进程和旧授权不会接续。请重新确认 Dreaming 范围，按需启用连接器、手表同步、定时任务与远程连接。
4. **按需重新授权。** 检查麦克风、日历、提醒事项、自动化、辅助功能、完全磁盘访问与文件目录授权。重新绑定连接器、钥匙串凭据、隐私过滤器及外部工具。CLI 使用 `oddot-connect`，MCP 工具使用 `oddot_*`。如使用天气快捷指令，名称改为 `Oddot Weather`。避免新旧后台任务同时运行。
5. **检查工作区和录音。** 若新版目录有 `Workspace-links-skipped.json`，按清单核对外部链接并在新位置重建虚拟环境。Just Press Record 和手表在 Mac 上已归档的原件、逐字稿与时间信息会一起迁入。重新授权后再继续转写，旧版未提交的记忆写入不会自动执行。

**仅限需要重新导入 Jarvis 的 Codex 测试版用户**　已迁入过的资料不会自动重导。若要应用本次迁移修复，先退出两版，分别备份并核对近期修改。另存新版独有的内容后，将新版资料目录移到备份位置，再启动本版从旧目录导入。不要删除任何一份备份。

**回退**　迁移失败时原资料保持不变。若需回退，先退出新版，另存新版目录，再使用原应用和原目录。两边后续编辑不会自动互相合并。请勿把个人资料、密钥或令牌放进仓库或发布包。

## 发布者与设备配置

- **Mac**　Debug 使用临时签名。正式双版本构建先递增 `macOS/Tools/release.json` 中的 build，或设置更大的 `ODDOT_BUILD_NUMBER`。在有 Developer ID Application 证书的发布机上运行 `ODDOT_NOTARY_PROFILE=Oddot-Notary bash macOS/Tools/build-editions.sh`。此命令提交给 Apple 公证并验证票据和 Gatekeeper，不会向公众发布。如果钥匙串中同一团队有多个有效证书，设置 `ODDOT_SIGNING_IDENTITY` 指定指纹。不要在脚本或仓库内保存密码。
- **iPhone**　在 Xcode 配置主应用和通知扩展的团队、唯一 Bundle ID、共享 App Group 和推送权限。中继的 APNs 主题要与主应用一致。Mac 的「使用沙盒环境」是全局开关，开发签名开启，生产签名关闭，同一配置不能混用两种环境。更新 Mac、手机和中继后重新扫码配对。旧密钥和离线待发操作不会移入新配对。[手机说明](../ios/RELEASE-1.03.md)
- **Apple Watch**　配置手表和小组件的签名、iCloud 容器及权限，并在 Mac 选择同一容器。先等旧录音和待办同步完成，保留旧 iCloud 目录及尚未同步的设备数据。新容器不会自动接管旧云端文件。[手表说明](../watchOS/RELEASE-1.03.md)
- **服务器**　部署匹配版本的[中继](../relay/RELEASE-1.03.md)和[连接器目录](../macOS/Tools/Exchange/README.md)。目录地址为 `https://syhy.work/oddot-connectors/`，定义格式为 `oddot.connector.v1`。完整 ZIP 工具包由维护者单独提供。
- **应用内更新**　保留原发布者的验证公钥。优先使用 `~/Library/Application Support/Oddot-Publisher/ed25519-private.key`。仅当新目录不存在时兼容同一父目录下的 `Jarvis-Publisher`。目录权限为 700，密钥权限为 600，公钥必须与应用匹配。不要重新生成签名密钥。把 `ODDOT_RELEASE_STAGE` 设为权限为 700 的独立暂存目录的绝对路径，然后在仓库根目录分别运行 `bash macOS/Tools/publish-update.sh publish dist/codex/Oddot.app` 和 `bash macOS/Tools/publish-update.sh publish dist/deepseek/Oddot.app`。核对各通道签名和 ZIP，生成与每个 ZIP 同名的 `.sha256` 文件。
- **下载页面**　先检查暂存包与清单。使用 `python3 macOS/Tools/release-site.py "$ODDOT_RELEASE_STAGE" --version 0.10 --build 4` 生成中英文页面，后续替换成实际版本号和构建号。Codex 的 `Oddot-4.zip` 位于 `/oddot/stable/`，DeepSeek 的 `Oddot-DeepSeek-4.zip` 位于 `/oddot/deepseek/stable/`。先部署并验证包，再原子替换各自的 `manifest.json`。不复用旧清单，不混用两条通道的包。
