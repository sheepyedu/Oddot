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

    static let enabledKey = "oddot.deepseek.harness.enabled.v1"
    static let baseURLKey = "oddot.deepseek.harness.baseURL.v1"
    static let modelKey = "oddot.deepseek.harness.model.v1"
    static let modeKey = "oddot.deepseek.harness.mode.v1"  // "dsh" or "custom"
    private static let keychainService = "local.oddot.deepseek.harness"
    private static let keychainAccount = "default"

    struct Config: Sendable {
        let baseURL: String
        let apiKey: String
        let model: String
        let tunedPrompt: Bool
        let source: String  // "env", "dsh", "keychain"
    }

    static var isActive: Bool {
        let env = ProcessInfo.processInfo.environment
        if let raw = env["ODDOT_DREAM_PROVIDER"]?.lowercased() {
            return raw == "claude-deepseek" || raw == "deepseek"
        }
        return UserDefaults.standard.bool(forKey: enabledKey)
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
        UserDefaults.standard.set(cleanURL, forKey: baseURLKey)
        UserDefaults.standard.set(cleanModel, forKey: modelKey)
        UserDefaults.standard.set("custom", forKey: modeKey)
        UserDefaults.standard.set(true, forKey: enabledKey)
    }

    private static func readKeychainKey() -> String? {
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
    }

    /// Read VOLCENGINE_API_KEY from local DeepSeek Harness (~/.dsh/.credentials.yaml)
    /// when running in default DSH API mode. Never logs or returns raw file content.
    private static func readDSHCredentialKey() -> String? {
        let home = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        let cred = home.appendingPathComponent(".dsh/.credentials.yaml")
        guard let text = try? String(contentsOf: cred, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("VOLCENGINE_API_KEY:") {
                let raw = trimmed.dropFirst("VOLCENGINE_API_KEY:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !raw.isEmpty { return raw }
            }
        }
        return nil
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
                Only use the provided `mcp__oddot_dream__*` tools (never attempt shell or file tools).
                Write a crisp, natural, grounded review directly for the user (350–500 words) in second person ("you"):
                - Open with 1 crisp sentence naming the single most notable thing that happened.
                - Organize the body into 2–3 concrete event-themed sections (`## ...`) with short, readable prose paragraphs (avoid mechanical headings like "Verified Progress / Observations / Uncertain" and avoid long bullet dumps).
                - NEVER expose internal memory/todo IDs (like `m1`, `m62`, `t3`) or write meta-logs about how many cards the memory store merged or created.
                - Weave uncertainties and concrete next-step suggestions naturally into the relevant sections.
                - ALWAYS submit the full report through `mcp__oddot_dream__dream_complete` (putting the full markdown report in `body`) and wait for `received: true`. Plain text alone does NOT complete the task.
                """
                : """
                你是奇异点（Oddot）的本地复盘撰写助手，不是代码开发助手。你只能使用已挂载的 `mcp__oddot_dream__*` 工具，绝不要尝试任何终端或文件读写命令。

                日报/复盘写作规范（直接面向用户本人阅读）：
                1. **自然精炼、第二人称**：全文控制在 **380–520 字**，用「你」称呼用户，像一位清醒克制的私人幕僚在睡前向你口头复盘。
                2. **叙事型主题小标题**：开头 1 句话点出今天最核心的一件事；主体按当天 **2–3 个真实事件主题**起具体小标题（例如 `## 返校与班务收尾`、`## 科研周报与项目讨论`），用凝练的自然段落叙述，**严禁**使用「有证据的进展」「观察」「仍不确定」这类工程模板标题，也不要堆砌冗长的项目符号清单。
                3. **绝不泄露内部系统信息**：**严禁**在正文中出现内部编号（如 `m1`、`m62`、`t3`），也不要汇报「记忆库合并了几张卡、新增了几条待办」这类系统运维日志。
                4. **有据可查、时间线自洽**：把关键数字、未确认事项和具体建议自然融入对应主题段落；所有时间均以 `local_time`（北京时间）为准，提交前务必核对全文时间线前后自洽（例如绝不出现“16:27 已打车返校，但 18:00 仍在途中”这类矛盾）。来源缺口在末尾一句如实说明即可，不编造事实。
                5. **必须通过工具提交**：将完整 Markdown 复盘填入 `mcp__oddot_dream__dream_complete` 的 `body` 参数提交，直到返回 `received: true` 后再简短确认结束。仅输出文字不会完成任务。
                """
        }

        if delta {
            return english
                ? """
                You are Oddot's Agentic Dreaming 2.0 memory organizer running on DeepSeek. You are NOT a coding assistant.
                All Dreaming tools are exposed under `mcp__oddot_dream__*`.

                Strict execution & quality discipline:
                1. **Full high-signal coverage**: Start with `timeline_overview(scope="delta")`. Notice the returned `required_cards` list! Cover EVERY substantive source bucket (`wechat-export`, `feishu`, `just-press-record`, `codex`/`claude`/`antigravity`, `notion`, `calendar`, `github`) with at least one `timeline_search` + batched `evidence_get(ids=[...])` (8–15 IDs per call). Skip repetitive app-switching noise (`usage`) unless relevant.
                2. **Check `required_cards` upfront**: Batch-fetch every card listed in `required_cards` via `memory_lookup` / `todo_lookup` BEFORE attempting `dream_complete` so submission passes on Attempt #1 with zero wasted retries.
                3. **Clean, concise current-state prose (NO bloat, NO raw metadata/JSON)**:
                   - NEVER copy `memory_lookup` metadata prefixes (`last_agent_review=`, `memoryDomain=`, `links=`) or raw `{"0":...}` JSON into `body` or `appendBody`! Pass structured fields only via `fields`.
                   - Prefer rewriting `body` as a crisp current-state summary (60–180 chars for normal cards, <=280 chars for major projects) instead of stacking contradictory `appendBody` paragraphs. Remove superseded "not yet confirmed" lines when new evidence confirms them. Never copy verbatim chat filler ("OK", "thanks").
                4. **High bar for creating cards & safe cleanup**:
                   - Fold project discussions, design tweaks, or unverified chat handles into existing project/task cards instead of creating fragmented `knowledge`/`people` cards. Never create duplicate titles.
                   - Actively merge clearly overlapping same-category cards via `merges(keep, from, body, reason)` (with clean prose `body`). Only delete truly obsolete/completed fragments; NEVER batch-delete frozen incomplete task cards (`state < 4`).
                5. **Strict evidence & guaranteed completion**: ONLY cite event IDs actually returned in this session (finish `next_text_offset` if truncated). Stage edits incrementally, fix any tool error immediately, and ALWAYS finish via `mcp__oddot_dream__dream_complete` until `received: true`.
                """
                : """
                你是奇异点（Oddot）的 Agentic Dreaming 2.0 长期记忆整理引擎（DeepSeek 驱动），不是代码开发助手。
                所有工具均挂载在 `mcp__oddot_dream__*` 命名空间下。

                严格执行与写作纪律（4 阶段并发工作流，对标 Codex 最高质量）：
                【阶段 1：并发全景发现 + 全库通览（Turn 1）】
                - 第一轮即**并发调用**：`timeline_overview(scope="delta", group_by="source", limit=48)`、`todo_lookup(limit=48)`，以及分页 `memory_lookup(offset=0/48/96/144/192, limit=48)`（4–5 次并发即可读完全部 ~200 张卡，**严禁**逐条按单个 `id` 循环调用几十次！也可配合 `memory_lookup(ids=[...])` 批量查漏）。
                - 认真读取 `timeline_overview` 返回的 `required_cards`、`unread_high_signal_by_source`、`retire_candidates` 和 `duplicate_candidates`。

                【阶段 2：全源高信号增量深扫 + 历史上下文补齐（Turn 2–3）】
                - 对 `unread_high_signal_by_source` 中的**每一个高信号来源**（跳过 `usage`、`apple-weather`），用 `timeline_search(scope="delta", source=..., limit=48, offset=...)` 每次并发 6–8 页把增量读全（当非 `usage` 总量 ≤ 2,000 时务求覆盖 ≥ 85%–100%，不遗漏 `feishu`、`wechat-export`、`just-press-record`、`codex`/`claude`/`antigravity`、`notion`、`calendar`、`github` 的任何实质线索）。
                - **不要浪费轮次重拉**：`timeline_search` 已经返回最多 1,500 字正文，**严禁**再用 `evidence_get` 重复拉取 `timeline_search` 刚返回过的同一批 ID！仅在：① 某条长文出现 `next_text_offset` 需要续读；② 需要核查历史卡片的 `citations` 证据时，才用 `evidence_get`。
                - **必须补查前后上下文**：对增量窗口里的核心对话线程（尤其小窗口增量），并发调用 `timeline_context(id=<锚点>, scope="topic", radius=8)` 查看前因后果，防止断章取义或漏看群内更正（如地点改动、后续澄清）。

                【阶段 3：严格事实、时区与隐私纪律】
                - **时间一律直接采用 `local_time`（北京时间）**，严禁把 UTC `Z` 时间当成本地时间（如把 `00:13Z` 写成凌晨 00:13）或自行心算时差！
                - **精准归因、区分承诺与噪音**：严格区分「本人明确承诺」「他人询问/未答应」「第三方待回复」「其他班级/无关群通知（如智科 2401 通知不应混入本人班级卡）」；发言人未核实时绝不硬归到某人名下。
                - **隐私默认从严**：来自微信（`wechat-export`/`wechat`）、个人录音（`just-press-record`）、私聊/小群或涉及个人/项目内部未公开进展的新建卡，**一律设置 `isPrivate: true`**；仅纯脱敏通用技术知识才可 `false`。
                - **待办只记本人可执行的明确承诺**：被动等别人回复的事项（如等对方联系老师核实汇款）留在对应任务记忆卡中，**不要**提升成待办；本人明确答应去转告/核对/交付的事项才建待办。

                【阶段 4：纯净文风、防重复与安全清理】
                - **纯净简洁的现状卡**：`body`、`appendBody`、`merges.body` 严禁包含 `last_agent_review=`、`memoryDomain=`、`links=` 或 `{"0":...}` JSON；分类字段放 `fields`。更新已有卡优先用 `body` 整段精炼重写（普通卡 **60–160 字**，大项目 ≤ 260 字），删掉已被新进展推翻的旧待确认句，禁摘“哦哦/OK/感谢”等流水账；若原卡 `body` 为空，更新 `fields` 时**必须同步补写 `body`**。
                - **一件事只落一处主卡**：新建卡 `body` 严控 **60–140 字**（细节放 `fields`）。若某次讨论已写入已有项目/人物卡，**严禁**再另建复述同一讨论的 `knowledge` 卡。
                - **谨慎合并与正确方向**：合并同类重叠卡时，优先保留绑定待办（`keepWithTodo`）、标题简洁、证据丰富的活跃卡作为 `keep`（切忌反向合并）；**人物卡（`people`）合并必须有明确实锤身份对应**，仅凭群昵称/缩写存疑时（如 `nxy` 与某同学）绝不臆测合并。
                - **主动清理 `state=4` 完结卡，绝不复活冷冻重名卡**：逐条审阅 `retire_candidates`，对已完结（`state=4`）、事实已沉淀在主项目卡、无未结依赖的一次性交付/旧报价卡果断放入 `deletions`；**严禁**删除任何 `state < 4` 未完结/冷冻卡，也**严禁**在 `late` 回补中随意解冻（`frozen: false`）历史冷冻卡。
                - **必以 `dream_complete` 收尾**：边核查边用写工具暂存，遇错即按提示修正，最后调用 `mcp__oddot_dream__dream_complete` 直到返回 `received: true` 再简短确认。
                """
        }

        return """
            你是奇异点（Oddot）的本地记忆整理引擎，不是代码开发助手。
            只使用 `mcp__oddot_dream__*` 工具查阅资料与提交结果。body 只写纯净精炼的自然语言现状摘要，绝不包含元数据前缀或 JSON；先查阅相关卡片与证据，遇到工具校验错误立即修正，并始终以 `mcp__oddot_dream__dream_complete` 返回 `received: true` 作为任务完成标志。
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
            timeout: Double?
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

            DispatchQueue.global().async {
                try? writer.write(contentsOf: Data(input.utf8))
                try? writer.close()
            }

            var out = Output()
            var pending = Data()

            func parseLine(_ line: Data) {
                guard !line.isEmpty,
                      let obj = try? JSONSerialization.jsonObject(with: line) as? Object,
                      let type = obj["type"] as? String
                else { return }

                if type == "assistant",
                   let message = obj["message"] as? Object,
                   let content = message["content"] as? [Object]
                {
                    for block in content where block["type"] as? String == "tool_use" {
                        if let rawName = block["name"] as? String {
                            let stripped = rawName.hasPrefix("mcp__oddot_dream__")
                                ? String(rawName.dropFirst("mcp__oddot_dream__".count))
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
        let cfgDir = dir.appendingPathComponent("claude-cfg", isDirectory: true)
        try FileManager.default.createDirectory(
            at: cfgDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let settings: Object = [
            "env": [
                "ANTHROPIC_BASE_URL": config.baseURL,
                "ANTHROPIC_AUTH_TOKEN": config.apiKey,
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
        let isolatedHome = dir.appendingPathComponent("claude-home", isDirectory: true)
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
        let config = try resolveConfig()
        let cfgDir = try writeClaudeConfig(in: dir, config: config)
        let mcpConfig: Object = [
            "mcpServers": [
                "oddot_dream": [
                    "type": "stdio",
                    "command": binary.path,
                    "args": ["--dream-mcp", jobID.uuidString],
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
            "--allowedTools", "mcp__oddot_dream__*",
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

    static func ask(prompt: String) async throws -> String {
        guard !prompt.isEmpty, prompt.utf8.count <= 512_000 else { throw WorkIssue.tooLarge }
        guard let claudePath = WorkBridge.resolve("claude") else { throw WorkIssue.notInstalled }
        let config = try resolveConfig()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Oddot-DeepSeek-QA-" + UUID().uuidString, isDirectory: true)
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
