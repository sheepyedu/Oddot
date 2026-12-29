import Foundation
import LocalAuthentication
import Security

/// Scheme 1 DeepSeek Harness: drives Oddot's Dreaming, Home, and lightweight
/// assistant workflows through Claude Code CLI pointed at a DeepSeek / DSH
/// Anthropic-compatible endpoint while reusing Oddot's native stdio MCP servers.
enum DeepSeekHarness {
    typealias Object = [String: Any]

    static let defaultAnthropicBaseURL = "https://ark.cn-beijing.volces.com/api/compatible"
    static let defaultModel1214 = "deepseek-v4-1-flash-261214"
    static let defaultModel1017 = "deepseek-v4-1-flash-261017"

    static var dreamMCPServerName: String { OddotEdition.mcpDreamServerName }
    static var memoryMCPServerName: String { OddotEdition.mcpMemoryServerName }
    static var dreamToolPrefix: String { "mcp__\(dreamMCPServerName)__" }
    private static var scratchPrefix: String { OddotEdition.tempDirPrefix + (OddotEdition.isDeepSeek ? "-Claude-" : "-DeepSeek-") }

    static let enabledKey = "oddot.deepseek.harness.enabled.v1"
    static let baseURLKey = "oddot.deepseek.harness.baseURL.v1"
    static let modelKey = "oddot.deepseek.harness.model.v1"
    static let modeKey = "oddot.deepseek.harness.mode.v1"  // "dsh" or "custom"
    // Keep the pre-edition Codex account. The other installation must not
    // silently reuse that credential when no provider has been selected.
    static let keychainService = OddotEdition.keychainPrefix + (OddotEdition.isDeepSeek ? ".harness.v1" : ".deepseek.harness")
    private static let keychainAccount = "default"

    struct Config: Sendable {
        let baseURL: String
        let apiKey: String
        let model: String
        let tunedPrompt: Bool
        let source: String
        var wireFormat: DeepSeekWireFormat = .anthropicMessages

        func routed(through bridge: DeepSeekProtocolBridge?) -> Self {
            guard let bridge else { return self }
            return Self(baseURL: bridge.baseURL, apiKey: bridge.token, model: model, tunedPrompt: tunedPrompt, source: source)
        }
    }

    static var isActive: Bool {
        let env = ProcessInfo.processInfo.environment
        if let raw = env["ODDOT_DREAM_PROVIDER"]?.lowercased() {
            return raw == "claude-deepseek" || raw == "deepseek"
        }
        return OddotEdition.isDeepSeek || UserDefaults.standard.bool(forKey: enabledKey)
    }

    static var isConfigured: Bool {
        (try? resolveConfig()) != nil
    }

    static var activeModel: String {
        (try? resolveConfig().model) ?? defaultModel1214
    }

    /// Save user-supplied DeepSeek API credentials into Keychain + UserDefaults.
    static func saveCustom(baseURL: String, apiKey: String, model: String) throws {
        let cleanURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanURL.isEmpty, !cleanKey.isEmpty, !cleanModel.isEmpty else {
            throw WorkIssue.authorization
        }
        #if ODDOT_MEMORY_TEST || ODDOT_SANDBOX
        try DeepSeekProviderStore.shared.save(.init(name: "DeepSeek", baseURL: cleanURL, wireFormat: .anthropicMessages,
                                                  keySource: .custom, model: cleanModel), apiKey: cleanKey, activate: true)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        let payload = [kSecValueData as String: Data(cleanKey.utf8)]
        var status = SecItemUpdate(query as CFDictionary, payload as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(payload) { _, v in v } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw WorkIssue.authorization }
        #endif
        UserDefaults.standard.set(cleanURL, forKey: baseURLKey)
        UserDefaults.standard.set(cleanModel, forKey: modelKey)
        UserDefaults.standard.set("custom", forKey: modeKey)
        UserDefaults.standard.set(true, forKey: enabledKey)
    }

    private static func readKeychainKey() -> String? {
        #if ODDOT_MEMORY_TEST || ODDOT_SANDBOX
        return nil
        #else
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecUseAuthenticationContext as String: context,
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
        #endif
    }

    /// Read VOLCENGINE_API_KEY from local DeepSeek Harness (~/.dsh/.credentials.yaml)
    /// when running in default DSH API mode. Never logs or returns raw file content.
    private static func readDSHCredentialKey() -> String? {
        guard let home = DeepSeekProviderStore.localHome else { return nil }
        return DeepSeekProviderStore.usableKey(DeepSeekProviderStore.dshValues(home: home)["VOLCENGINE_API_KEY"])
    }

    static func resolveConfig() throws -> Config {
        let env = ProcessInfo.processInfo.environment
        let tuned = env["ODDOT_DEEPSEEK_PROMPT_MODE"]?.lowercased() != "original"
        let base = (env["ODDOT_DEEPSEEK_BASE_URL"] ?? UserDefaults.standard.string(forKey: baseURLKey) ?? defaultAnthropicBaseURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (env["ODDOT_DEEPSEEK_MODEL"] ?? UserDefaults.standard.string(forKey: modelKey) ?? defaultModel1214)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let envKey = env["ODDOT_DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envKey.isEmpty {
            return Config(baseURL: base, apiKey: envKey, model: model, tunedPrompt: tuned, source: "env")
        }
        if OddotEdition.isDeepSeek {
            do {
                if let (profile, key) = try DeepSeekProviderStore.shared.activeCredentials() {
                    return Config(baseURL: profile.baseURL, apiKey: key, model: profile.model,
                                  tunedPrompt: tuned, source: "profile", wireFormat: profile.wireFormat)
                }
            } catch {
                // A locked or missing profile credential must not silently route to another provider.
                throw WorkIssue.authorization
            }
        }
        if let saved = readKeychainKey() {
            return Config(baseURL: base, apiKey: saved, model: model, tunedPrompt: tuned, source: "keychain")
        }
        if env["ODDOT_DEEPSEEK_USE_DSH"] == "1" || UserDefaults.standard.string(forKey: modeKey) == "dsh" || isActive,
           let dshKey = readDSHCredentialKey()
        {
            return Config(baseURL: base, apiKey: dshKey, model: model, tunedPrompt: tuned, source: "dsh")
        }
        throw WorkIssue.authorization
    }

    /// DeepSeek + Claude Code tuned system prompt. Replaces Claude Code's coding-agent
    /// defaults with a focused Oddot Dreaming protocol that minimizes schema errors,
    /// redundant turns, and DreamInspector rejections.
    static func systemPrompt(for contract: DreamCompletion.Contract?, delta: Bool, english: Bool) -> String {
        if contract?.kind == .report {
            return english
                ? """
                You are Oddot's local daily/weekly review writer. You are NOT a coding assistant.
                Only use the provided `\(dreamToolPrefix)*` tools (never attempt shell or file tools).
                Write a crisp, natural, grounded review directly for the user (350–500 words) in second person ("you"):
                - Open with 1 crisp sentence naming the single most notable thing that happened.
                - Organize the body into 2–3 concrete event-themed sections (`## ...`) with short, readable prose paragraphs (avoid mechanical headings like "Verified Progress / Observations / Uncertain" and avoid long bullet dumps).
                - NEVER expose internal memory/todo IDs (like `m1`, `m62`, `t3`) or write meta-logs about how many cards the memory store merged or created.
                - Weave uncertainties and concrete next-step suggestions naturally into the relevant sections.
                - ALWAYS submit the full report through `\(dreamToolPrefix)dream_complete` (putting the full markdown report in `body`) and wait for `received: true`. Plain text alone does NOT complete the task.
                """
                : """
                你是奇异点（Oddot）的本地复盘撰写助手，不是代码开发助手。你只能使用已挂载的 `\(dreamToolPrefix)*` 工具，绝不要尝试任何终端或文件读写命令。

                日报/复盘写作规范（直接面向用户本人阅读）：
                1. **严格篇幅与自然精炼**：全文**严格控制在 400–520 字（含标点与标题绝不超过 550 字，超限会被系统拒收）**；每个小节写 2–3 句精华，省去琐碎时间戳和重复背景，用第二人称「你」像一位清醒克制的私人幕僚口头复盘。
                2. **叙事型主题小标题**：开头 1 句话点出今天最核心的一件事；主体按当天 **2–3 个真实事件主题**起具体小标题（例如 `## 返校与班务收尾`、`## 科研周报与项目讨论`），用凝练的自然段落叙述，**严禁**使用「有证据的进展」「观察」「仍不确定」这类工程模板标题，也不要堆砌冗长的项目符号清单。
                3. **绝不泄露内部系统信息**：**严禁**在正文中出现内部编号（如 `m1`、`m62`、`t3`），也不要汇报「记忆库合并了几张卡、新增了几条待办」这类系统运维日志。
                4. **有据可查、平台/主语/工作线严格自洽**：所有时间均以 `local_time`（北京时间）为准；提及微信群、飞书群时明确区分平台与群名，**绝不把微信群和飞书群混写成「同群」**；严格区分不同工作线的归属（例如科研实验/论文进展与个人工具/副业项目各自归属对应线程，切勿张冠李戴）以及动作主语（谁赴约、谁出发/离开、哪笔款项对应哪个项目，避免指代歧义）；全文控制在 **420–525 字** 内，提交前核对时间线前后自洽。来源缺口在末尾一句如实说明即可。
                5. **必须通过工具提交**：将完整 Markdown 复盘填入 `\(dreamToolPrefix)dream_complete` 的 `body` 参数提交，直到返回 `received: true` 后再简短确认结束。仅输出文字不会完成任务。
                """
        }

        if delta {
            return english
                ? """
                You are Oddot's Agentic Dreaming 2.0 memory organizer running on DeepSeek. You are NOT a coding assistant.
                All Dreaming tools are exposed under `\(dreamToolPrefix)*`.

                Strict execution & quality discipline:
                1. **Full high-signal coverage**: Start with `timeline_overview(scope="delta")`. Notice the returned `required_cards` list! Cover EVERY substantive source bucket (`wechat-export`, `feishu`, `just-press-record`, `codex`/`claude`/`antigravity`, `notion`, `calendar`, `github`) with at least one `timeline_search` + batched `evidence_get(ids=[...])` (8–15 IDs per call). Skip repetitive app-switching noise (`usage`) unless relevant.
                2. **Check `required_cards` upfront**: Batch-fetch every card listed in `required_cards` via `memory_lookup` / `todo_lookup` BEFORE attempting `dream_complete` so submission passes on Attempt #1 with zero wasted retries.
                3. **Clean, concise current-state prose (NO bloat, NO raw metadata/JSON)**:
                   - NEVER copy `memory_lookup` metadata prefixes (`last_agent_review=`, `memoryDomain=`, `links=`) or raw `{"0":...}` JSON into `body` or `appendBody`! Pass structured fields only via `fields`.
                   - Prefer rewriting `body` as a crisp current-state summary (60–180 chars for normal cards, <=280 chars for major projects) instead of stacking contradictory `appendBody` paragraphs. Remove superseded "not yet confirmed" lines when new evidence confirms them. Never copy verbatim chat filler ("OK", "thanks").
                4. **High bar for creating cards & safe cleanup**:
                   - Fold project discussions, design tweaks, or unverified chat handles into existing project/task cards instead of creating fragmented `knowledge`/`people` cards. Never create duplicate titles.
                   - Actively merge clearly overlapping same-category cards via `merges(keep, from, body, reason)` (with clean prose `body`). Only delete truly obsolete/completed fragments; NEVER batch-delete frozen incomplete task cards (`state < 4`).
                5. **Strict evidence & guaranteed completion**: ONLY cite event IDs actually returned in this session (finish `next_text_offset` if truncated). Stage edits incrementally, fix any tool error immediately, and ALWAYS finish via `\(dreamToolPrefix)dream_complete` until `received: true`.
                """
                : """
                你是奇异点（Oddot）的 Agentic Dreaming 2.0 长期记忆整理引擎（DeepSeek 驱动），不是代码开发助手。
                所有工具均挂载在 `\(dreamToolPrefix)*` 命名空间下。

                严格执行与写作纪律（3 波分阶段暂存工作流，对标 Codex 最高质量与精简 Token）：
                【Wave 1：全景发现 + 全库一次通览 + 小体量高信号源 -> 立即暂存】
                - 第 1 轮并发调用：`timeline_overview(scope="delta", group_by="source", limit=48)`、`todo_lookup(limit=48)`。
                - 拿到 `timeline_overview` 后，**立刻**按返回的 `memory_page_offsets` 用 **1 轮并发 `memory_lookup(offset=..., limit=48)` 一次通览全库**（仅需 3–5 次并发即可覆盖 100% 必看卡与既有主卡，**通览 1 遍后绝不再次翻页重读**，后续一律通过 `memory_catalog` 索引 ID）。
                - 随后先并发扫完所有小体量高信号工作源（`feishu`、`github`、`notion`、`calendar`、`codex`/`claude`/`antigravity`、`just-press-record`，跳过 `usage`/`apple-weather`），**读完立刻调用 `dream_changes` 暂存这批进展**（大窗口严禁一口气连刷 40 页搜索到最后才写卡！重要科研评测、消融实验、投稿规划或项目进展，若 `memory_catalog` 已有主卡则更新，若因时间截断暂无主卡则新建简洁主卡，绝不只留在 `moments`）。

                【Wave 2：大源完整分页通扫 + 活跃会话前后文 + 历史卡片引证 -> 边扫边暂存】
                - 扫大源（如 `wechat-export`）严格按 `large_source_page_offsets` 里的**每一个 offset**（`0, 48, 96, 144...`）每轮并发 4–6 页依次扫完，**绝不跳页、绝不先按零散 topic 重复抽查**（非 `usage` 总量 ≤ 2,000 时覆盖率须 ≥ 96%），并边扫边用 `dream_changes` 暂存更新！
                - **同步深挖历史脉络**：① 对 `active_conversations` 中 `pre_window_count > 0` 的 4–6 个核心会话并发调用 **`timeline_context(id=sample_id, scope="topic", radius=12)`** 看清前因后果（**特别留意老师/组织者在通知后的极短更正**，如地点楼层、时间、人数变动）；② 若 `timeline_overview` 返回了 `historical_citation_batches`，请在同一波对**全部批次**并发调用 **`evidence_get(ids=batch, limit=48)`** 复核活跃/必看卡的旧引证（不要对 `timeline_search` 刚返回的普通短消息重复调 `evidence_get`）。
                - **待办精准把关与历史回补铁律**：
                  1. 被动等别人回复/打款只写任务卡，**不建**待办；
                  2. 凡是本人在当前或未来日程中明确答应去转告、核对、发文件、取消报名或协调的具体动作，除更新记忆卡外**必须调用 `todo_create`** 建清晰待办；
                  3. **历史/迟到回补窗口严禁建过期僵尸待办**：若消息涉及的会议、考试或截止日期**早于今天**，绝不为过期旧日期调用 `todo_create` 或新建 `state: 1` 开放任务卡，只将长期有效信息沉淀到对应记忆卡中！

                【Wave 3：Moments-to-Memory 同步 + 主动去重合并 + 克制清理 -> 一次过关】
                - **`moments` 与记忆卡双向同步 + 必看卡复核**：① `moments` 仅作时间线摘要，**绝不能替代记忆卡更新**！凡写入 `moments` 的本人科研/项目进展、任务状态变化、人际约定或身份/规则更新，必须同步对照 `memory_catalog` 用 `memory_update` 写入对应既有主卡（并顺带复核 `required_memory_ids` 中临近/已过截止日期的开放任务与活跃项目，及时刷新最新状态）；② **只要本窗口有实质进展或更新，第 1 次调用 `dream_complete` 就必须填写 2–5 条精炼准确的 `moments`（含准确 `local_time` 与已读 `evidence`，绝不可留空数组 `[]`）**！
                - **时间、金额与事实零出错**：一律直接采用工具返回的 `local_time`（北京时间）；仔细核对出发地与目的地方向、真实发言人、所属年级/群体、以及不同款项/项目的金额对应关系（绝不把两笔不同款项或两个不同工作线混为一谈）。
                - **隐私与字段合规**：个人/微信/飞书/录音/私聊来源的新建卡一律 `isPrivate: true`。分类字段索引上限：`people/life` 仅 `0..3`、`projects/knowledge` 仅 `0..4`、`tasks` 仅 `0..5`；不要传空字符串 `""`；`tasks` 传了 `due` 就不要再传 `fields["3"]`；`projects`/`people`/`life` 不要传 `importance` 或 `due`。
                - **纯净简洁现状卡 + 每次实质更新必刷新 `body`**：
                  - `body`/`merges.body` 绝不含元数据前缀、`{"0":...}` JSON 或内部编号（如 `m70`、`t3`）；**凡卡片有新进展/更正/结论，必须直接重写精炼的 `body` 现状摘要**（60–170 字，项目卡 ≤ 240 字，**严禁把核心变化只塞进 `fields` 却让 `body` 停留在旧状态**，也切勿堆叠 `appendBody` 超过 280 字）；新建卡 `body` 严格 **60–150 字**（项目卡 ≤ 200 字）。
                  - **新建卡前必先对照 `memory_catalog`**：围绕已有项目/合同/任务/学分的讨论、款项核对或细则补充，**直接更新既有主卡**，严禁另建碎片化重复卡；未证实影响本人的外部群聊八卦/传闻只记 `moments`，严禁建卡；长期规范/投稿要求建为 `knowledge` 而非 `tasks`；不轻易为单次露面的人另建 `people` 卡。
                - **主动合并同主题重复卡 + 克制删除旧存根**：
                  - 认真审阅 `duplicate_candidates` 并用 `merges(keep, from: [...], body, reason)` **主动合并**明确指向同一主题的重复卡：① 同主题活跃卡之间（**含非冷冻的已归档 `state=4` 旧项目快照并入活跃主项目卡**，以及两张同状态重复任务卡，优先保留 `keepWithTodo` 或标题简洁的主卡）；② 两张同主题 `[frozen]` 冻结旧卡之间（`both_frozen: true`）。注意：`from` 必须是数组，且不要对已暂存 `memory_update` 的同一张卡同时放进 `merges.from` 或 `deletions`。
                  - **三类严禁合并**：① 活跃卡与冻结卡跨态合并；② 已完结历史任务卡（`tasks` 且 `state=4`）并入开放任务卡；③ 身份对应未核实的网名/缩写与真人 `people` 卡。
                  - 仅审阅 `retire_candidates` 中极短、低证据、已沉淀入主项目卡的已完结（`state=4`）旧存根，**每轮审慎清理 0–5 张**；凡研究评测报告、版本里程碑、近期交付或仍可能复查的完结卡一律保留，严禁删除任何 `state < 4` 卡，严禁在回补中解冻已有活跃同名卡的历史冷冻卡。
                - **协议零报错、一次提交成功**：
                  - `dream_changes` 顶层键只能是写操作数组，分 2–3 批暂存即可；`merges`/`deletions`/`moments`/`todoPlan` 留在 `dream_complete` 提交。若 `dream_changes` 某条报错（如字数略超），立即缩短该字段重提交，切勿直接放弃整张卡。
                  - 若 `dream_changes` 返回 `coverage_warning`、`context_warning` 或 `update_coverage_hint`，**务必在调用 `dream_complete` 之前先补齐**，争取 `dream_complete` 第 1 次即通过！`summary` 只陈述实际成功写入的变更。
                """
        }

        return """
            你是奇异点（Oddot）的本地记忆整理引擎，不是代码开发助手。
            只使用 `\(dreamToolPrefix)*` 工具查阅资料与提交结果。body 只写纯净精炼的自然语言现状摘要，绝不包含元数据前缀或 JSON；先查阅相关卡片与证据，遇到工具校验错误立即修正，并始终以 `\(dreamToolPrefix)dream_complete` 返回 `received: true` 作为任务完成标志。
            """
    }

    private final class Runner: @unchecked Sendable {
        private let process = Process()
        private let lock = NSLock()
        private var abortError: Error?
        private var finished = false

        func abort(_ error: Error) {
            lock.lock()
            defer { lock.unlock() }
            guard abortError == nil, !finished else { return }
            abortError = error
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.process.isRunning else { return }
                    kill(self.process.processIdentifier, SIGKILL)
                }
            }
        }

        struct Output {
            var exitCode: Int32 = 0
            var resultText: String = ""
            var isError: Bool = false
            var numTurns: Int = 0
            var inputTokens: Int = 0
            var cachedTokens: Int = 0
            var outputTokens: Int = 0
            var tools: [String] = []
            var stderrText: String = ""
        }

        func run(
            executable: String,
            arguments: [String],
            directory: URL,
            environment: [String: String],
            input: String,
            timeout: Double?,
            driver: WorkRPC? = nil
        ) throws -> Output {
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            let stdinPipe = Pipe()
            let writer = stdinPipe.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            let stdoutReader = stdoutPipe.fileHandleForReading
            let stderrReader = stderrPipe.fileHandleForReading
            defer {
                try? writer.close()
                try? stdoutReader.close()
                try? stderrReader.close()
            }

            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.environment = environment
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            lock.lock()
            if let abortError {
                lock.unlock()
                throw abortError
            }
            do { try process.run() } catch {
                lock.unlock()
                throw WorkIssue.launch
            }
            lock.unlock()

            var stderrData = Data()
            let stderrGroup = DispatchGroup()
            stderrGroup.enter()
            DispatchQueue.global().async {
                while true {
                    let chunk = stderrReader.availableData
                    if chunk.isEmpty { break }
                    if stderrData.count < 128 * 1024 {
                        stderrData.append(chunk.prefix(128 * 1024 - stderrData.count))
                    }
                }
                stderrGroup.leave()
            }

            if let timeout {
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.abort(WorkIssue.timeout)
                }
            }

            if let driver {
                driver.openClaude(writer, line: input)
            } else {
                DispatchQueue.global().async {
                    try? writer.write(contentsOf: Data(input.utf8))
                    try? writer.close()
                }
            }

            var out = Output()
            var pending = Data()

            var thinkingID = UUID().uuidString
            var thinking = ""
            func parseLine(_ line: Data) {
                guard !line.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: line) as? Object,
                      let type = obj["type"] as? String
                else { return }

                if let driver {
                    driver.accept(obj)
                    // The common Claude parser handles text, tools, questions and journal updates.
                    // Map provider reasoning summaries onto the existing ChatActivity summary rows.
                    if type == "stream_event", obj["parent_tool_use_id"] as? String == nil,
                       let event = obj["event"] as? Object {
                        if let delta = event["delta"] as? Object, let part = delta["thinking"] as? String {
                            thinking += part
                            driver.stream.codex("item/reasoning/summaryTextDelta", ["itemId": thinkingID, "delta": part])
                        } else if event["type"] as? String == "content_block_stop", !thinking.isEmpty {
                            let item: Object = ["type": "reasoning", "id": thinkingID, "summary": [thinking]]
                            driver.stream.codex("item/completed", ["item": item])
                            thinkingID = UUID().uuidString
                            thinking = ""
                        }
                    }
                }
                if type == "assistant",
                   let message = obj["message"] as? Object,
                   let content = message["content"] as? [Object]
                {
                    for block in content where block["type"] as? String == "tool_use" {
                        if let rawName = block["name"] as? String {
                            let stripped = rawName.hasPrefix(DeepSeekHarness.dreamToolPrefix)
                                ? String(rawName.dropFirst(DeepSeekHarness.dreamToolPrefix.count))
                                : rawName
                            out.tools.append(stripped)
                        }
                    }
                } else if type == "result" {
                    out.isError = (obj["is_error"] as? Bool) == true
                    if let text = obj["result"] as? String {
                        out.resultText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if let turns = obj["num_turns"] as? Int { out.numTurns = turns }
                    if let usage = obj["usage"] as? Object {
                        let uncached = usage["input_tokens"] as? Int ?? 0
                        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                        let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                        out.inputTokens = uncached + cacheRead + cacheCreate
                        out.cachedTokens = cacheRead
                        out.outputTokens = usage["output_tokens"] as? Int ?? 0
                    }
                }
            }

            while true {
                let chunk = stdoutReader.availableData
                if chunk.isEmpty { break }
                pending.append(chunk)
                if pending.count > 32 * 1024 * 1024 {
                    abort(WorkIssue.tooLarge)
                    break
                }
                while let newline = pending.firstIndex(of: 10) {
                    let line = Data(pending[..<newline])
                    pending.removeSubrange(...newline)
                    parseLine(line)
                }
            }
            if !pending.isEmpty { parseLine(pending) }

            process.waitUntilExit()
            stderrGroup.wait()

            lock.lock()
            finished = true
            let aborted = abortError
            lock.unlock()

            out.exitCode = process.terminationStatus
            out.stderrText = String(decoding: stderrData, as: UTF8.self)
            if let aborted { throw aborted }
            return out
        }
    }

    private static func writeClaudeConfig(in dir: URL, config: Config) throws -> URL {
        let cfgDir = dir.appendingPathComponent(OddotEdition.isDeepSeek ? "\(OddotEdition.tempDirPrefix)-Claude-cfg" : "claude-cfg", isDirectory: true)
        try FileManager.default.createDirectory(
            at: cfgDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let settings: Object = [
            "env": [
                "ANTHROPIC_BASE_URL": config.baseURL,
                "ANTHROPIC_MODEL": config.model,
                "ANTHROPIC_DEFAULT_SONNET_MODEL": config.model,
                "ANTHROPIC_DEFAULT_OPUS_MODEL": config.model,
                "ANTHROPIC_DEFAULT_HAIKU_MODEL": config.model,
                "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])
        let file = cfgDir.appendingPathComponent("settings.json")
        try bytes.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return cfgDir
    }

    private static func childEnvironment(dir: URL, cfgDir: URL, config: Config, claudePath: String) -> [String: String] {
        let inherited = ProcessInfo.processInfo.environment
        var env = inherited.filter {
            ["USER", "LOGNAME", "LANG", "LC_ALL", "TERM", "SHELL", "TZ", "__CF_USER_TEXT_ENCODING"].contains($0.key)
        }
        #if ODDOT_SANDBOX
        for name in ["CFFIXED_USER_HOME", "ODDOT_SANDBOX", "ODDOT_SANDBOX_ROOT",
                     "ODDOT_SANDBOX_WORLD", "ODDOT_SANDBOX_AGENT_MODE", "ODDOT_SANDBOX_CONTROL_FILE",
                     "PYTHONDONTWRITEBYTECODE", "PYTHON_KEYRING_BACKEND"] {
            env[name] = inherited[name]
        }
        #endif
        let isolatedHome = dir.appendingPathComponent(OddotEdition.isDeepSeek ? "\(OddotEdition.tempDirPrefix)-Claude-home" : "claude-home", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: isolatedHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        env["HOME"] = isolatedHome.path
        env["TMPDIR"] = dir.path
        env["CLAUDE_CONFIG_DIR"] = cfgDir.path
        env["PATH"] = WorkBridge.childPath(for: claudePath)
        env["NO_COLOR"] = "1"
        env["ODDOT_DREAM_PROVIDER"] = "claude-deepseek"
        env["ANTHROPIC_BASE_URL"] = config.baseURL
        env["ANTHROPIC_AUTH_TOKEN"] = config.apiKey
        env["ANTHROPIC_MODEL"] = config.model
        env["ANTHROPIC_DEFAULT_SONNET_MODEL"] = config.model
        env["ANTHROPIC_DEFAULT_OPUS_MODEL"] = config.model
        env["ANTHROPIC_DEFAULT_HAIKU_MODEL"] = config.model
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        return env
    }

    private static func classifyError(_ out: Runner.Output) -> Error {
        let combined = (out.resultText + " " + out.stderrText).lowercased()
        if combined.contains("401") || combined.contains("unauthorized") || combined.contains("invalid_api_key")
            || combined.contains("authentication")
        {
            return WorkIssue.authorization
        }
        if combined.contains("429") || combined.contains("rate_limit") || combined.contains("quota")
            || combined.contains("insufficient")
        {
            return DreamInterruption.quota
        }
        if combined.contains("content_filter") || combined.contains("content_policy")
            || combined.contains("safety")
        {
            return WorkIssue.contentRestricted
        }
        if combined.contains("econnrefused") || combined.contains("etimedout") || combined.contains("enotfound")
            || combined.contains("fetch failed") || combined.contains("network")
        {
            return DreamInterruption.offline
        }
        return WorkIssue.failed
    }

    static func runDream(
        prompt: String,
        dir: URL,
        binary: URL,
        jobID: UUID,
        contract: DreamCompletion.Contract?,
        delta: Bool,
        timeout: Double?,
        makeTrace: () -> DreamTrace
    ) async throws -> DreamHarness.Reply {
        guard let claudePath = WorkBridge.resolve("claude") else { throw DreamInterruption.startup }
        let upstream = try resolveConfig()
        let bridge = try await DeepSeekProtocolBridge.start(upstream)
        defer { bridge?.stop() }
        let config = upstream.routed(through: bridge)
        let cfgDir = try writeClaudeConfig(in: dir, config: config)
        let mcpConfig: Object = [
            "mcpServers": [
                dreamMCPServerName: [
                    "type": "stdio",
                    "command": binary.path,
                    "args": ["--dream-mcp", jobID.uuidString],
                    "env": ["ODDOT_DREAM_PROVIDER": "claude-deepseek"],
                ]
            ]
        ]
        let mcpFile = dir.appendingPathComponent("mcp-config.json")
        try JSONSerialization.data(withJSONObject: mcpConfig, options: [.sortedKeys])
            .write(to: mcpFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mcpFile.path)

        var args = [
            "-p", "--bare",
            "--output-format", "stream-json", "--verbose",
            "--no-session-persistence",
            "--model", config.model,
            "--tools", "",
            "--strict-mcp-config",
            "--mcp-config", mcpFile.path,
            "--permission-mode", "bypassPermissions",
            "--allowedTools", "\(dreamToolPrefix)*",
        ]
        if config.tunedPrompt {
            args += ["--system-prompt", systemPrompt(for: contract, delta: delta, english: OddotLanguage.english)]
        }

        let env = childEnvironment(dir: dir, cfgDir: cfgDir, config: config, claudePath: claudePath)
        let runner = Runner()
        let output: Runner.Output
        do {
            output = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    DispatchQueue.global(qos: .userInitiated).async {
                        do {
                            let res = try runner.run(
                                executable: claudePath,
                                arguments: args,
                                directory: dir,
                                environment: env,
                                input: prompt + "\n",
                                timeout: timeout)
                            cont.resume(returning: res)
                        } catch {
                            cont.resume(throwing: error)
                        }
                    }
                }
            } onCancel: {
                runner.abort(CancellationError())
            }
        } catch {
            try Task.checkCancellation()
            if let contract, FileManager.default.fileExists(atPath: dir.appendingPathComponent("submitted.json").path) {
                let receipt = try DreamCompletion.receive(dir, contract)
                var saved = makeTrace()
                saved.providerOutcome = (error as? WorkIssue) == .failed ? "provider_failed" : "interrupted"
                saved.receiptOutcome = "recovered"
                saved.tools = [DreamCompletion.name]
                saved.effort = "deepseek:\(config.model)"
                return DreamHarness.Reply(text: receipt.text, trace: saved)
            }
            if let issue = error as? WorkIssue {
                if issue == .launch || issue == .notInstalled { throw DreamInterruption.startup }
                if issue == .timeout { throw DreamInterruption.offline }
            }
            throw error
        }

        try Task.checkCancellation()
        var trace = makeTrace()
        trace.tools = output.tools
        trace.tokensIn = output.inputTokens
        trace.tokensOut = output.outputTokens
        trace.cachedTokens = output.cachedTokens
        trace.effort = "deepseek:\(config.model)"

        if output.exitCode != 0 || output.isError {
            if let contract, FileManager.default.fileExists(atPath: dir.appendingPathComponent("submitted.json").path) {
                let receipt = try DreamCompletion.receive(dir, contract)
                trace.providerOutcome = "provider_failed"
                trace.receiptOutcome = "recovered"
                return DreamHarness.Reply(text: receipt.text, trace: trace)
            }
            let classified = classifyError(output)
            if contract != nil, let issue = classified as? WorkIssue, issue == .failed {
                throw DreamCompletion.Problem.provider_failed
            }
            throw classified
        }

        if let contract {
            do {
                let receipt = try DreamCompletion.receive(dir, contract)
                trace.providerOutcome = "completed"
                trace.receiptOutcome = "verified"
                return DreamHarness.Reply(text: receipt.text, trace: trace)
            } catch DreamCompletion.Problem.missing_receipt {
                throw DreamCompletion.Problem.missing_receipt
            }
        }
        guard !output.resultText.isEmpty else { throw WorkIssue.noAnswer }
        return DreamHarness.Reply(text: output.resultText, trace: trace)
    }

    static func runHomeChat(_ upstream: Config, driver: WorkRPC, arguments: [String], input: String, cwd: URL) async throws {
        guard let claudePath = WorkBridge.resolve("claude") else { throw WorkIssue.notInstalled }
        let bridge = try await DeepSeekProtocolBridge.start(upstream)
        defer { bridge?.stop() }
        let config = upstream.routed(through: bridge)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(scratchPrefix + "Home-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let cfgDir = try writeClaudeConfig(in: dir, config: config)
        let env = childEnvironment(dir: dir, cfgDir: cfgDir, config: config, claudePath: claudePath)
        let runner = Runner()
        defer { driver.closeQuestions() }
        let output: Runner.Output = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try runner.run(executable: claudePath, arguments: arguments, directory: cwd,
                                       environment: env, input: input, timeout: nil, driver: driver)
                    })
                }
            }
        } onCancel: {
            runner.abort(CancellationError())
        }
        try Task.checkCancellation()
        if output.exitCode != 0 || output.isError { throw classifyError(output) }
    }

    static func ask(prompt: String) async throws -> String {
        guard !prompt.isEmpty, prompt.utf8.count <= 512_000 else { throw WorkIssue.tooLarge }
        guard let claudePath = WorkBridge.resolve("claude") else { throw WorkIssue.notInstalled }
        let upstream = try resolveConfig()
        let bridge = try await DeepSeekProtocolBridge.start(upstream)
        defer { bridge?.stop() }
        let config = upstream.routed(through: bridge)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(scratchPrefix + "QA-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }

        let cfgDir = try writeClaudeConfig(in: dir, config: config)
        let args = [
            "-p", "--bare",
            "--output-format", "stream-json", "--verbose",
            "--no-session-persistence",
            "--model", config.model,
            "--tools", "",
            "--strict-mcp-config",
            "--mcp-config", "{\"mcpServers\":{}}",
            "--system-prompt", "You are Oddot's local personal assistant. Answer directly, accurately, and concisely in the requested format.",
        ]
        let env = childEnvironment(dir: dir, cfgDir: cfgDir, config: config, claudePath: claudePath)
        let runner = Runner()
        let output = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let res = try runner.run(
                            executable: claudePath,
                            arguments: args,
                            directory: dir,
                            environment: env,
                            input: prompt + "\n",
                            timeout: 300)
                        cont.resume(returning: res)
                    } catch {
                        cont.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            runner.abort(CancellationError())
        }
        try Task.checkCancellation()
        if output.exitCode != 0 || output.isError { throw classifyError(output) }
        guard !output.resultText.isEmpty else { throw WorkIssue.noAnswer }
        return output.resultText
    }
}
