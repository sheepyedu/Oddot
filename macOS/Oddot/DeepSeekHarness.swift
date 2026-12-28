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
                4. **有据可查、点到为止**：把关键数字、未确认事项和具体建议自然融入对应主题段落，来源缺口在末尾一句如实说明即可，不编造事实。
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

                严格执行与写作纪律（对标最高质量，精炼、准确、无重复、不漏项）：
                1. **先看全景、深挖所有高信号源**：第一步调用 `mcp__oddot_dream__timeline_overview(scope="delta")`，重点关注返回的 `required_cards` 必看卡片清单与各来源分布。对所有有实质内容的来源分组（微信 `wechat-export`、飞书 `feishu`、录音逐字稿 `just-press-record`、开发会话 `codex`/`claude`/`antigravity`、文档 `notion`、日历 `calendar`、GitHub），**每个非噪声分组至少做一次 `timeline_search` 并用 `evidence_get(ids=[...])` 每次批量读 8–15 条**，确保不遗漏关键进展；机械噪声（如 `usage` 前台切换）可快速略过。
                2. **先清完 `required_cards` 再终审（力争一次通过）**：第一时间批量调用 `memory_lookup` / `todo_lookup` 核查 `required_cards` 中的全部必看卡片以及本次拟修改/新建涉及的相关卡片，确保最后调用 `dream_complete` 一次通过，避免反复试探。
                3. **纯净、精炼的现状文风（严禁繁琐与元数据污染）**：
                   - **严禁**把 `memory_lookup` 返回的元数据前缀（如 `last_agent_review=`、`memoryDomain=`、`taskDomain=`、`links=`）或 `{"0":...}` JSON 塞进 `body`、`appendBody` 或 `merges.body`！`body` 只能写纯净的中文自然语言摘要，分类字段必须放在独立的 `fields` 参数中。
                   - **重写现状、拒绝叠罗汉与流水账**：更新已有卡片时，优先用 `body` 整体改写为一张精炼的“当前现状卡”（普通卡片 **60–180 字**，复杂主项目不超过 **260 字**），删掉已被新进展推翻的旧待确认语句（例如从“尚未见乘车”更新为“已在返校火车上”时必须删去旧句，严禁前后矛盾！）。不要逐句摘抄群聊流水账或把“哦哦”“OK”“感谢”写进记忆。
                4. **宁缺毋滥、防止碎片建卡与误删**：
                   - 新建卡严格控制在 **50–150 字**；属于已有项目的讨论/构建要求、本人未回应的群聊转发、或临时未核实微信昵称，一律并入已有项目/任务卡，不另起零碎 `knowledge` 或 `people` 卡。新建前必先查重，绝不建同名重复卡；待办只记本人确需跟进的明确事项，避免泛滥。
                   - 发现明确重叠的同类卡片（含精确重名卡），主动用 `merges(keep, from, body, reason)` 合并为一张干净精炼卡。**安全删卡护栏**：仅删除确已完结（如 `state=4`）或彻底失效且无长期价值的碎片卡，**严禁批量删除 `state < 4` 且未确认完结的冷冻任务卡**。
                5. **严格证据边界 & 必以 `dream_complete` 收尾**：`evidence` 中只填本轮工具实际返回过的事件 ID（长文若含 `next_text_offset` 需续读完毕）。边核查边用写工具暂存，遇错立刻按提示修正，最后务必调用 `mcp__oddot_dream__dream_complete` 直到返回 `received: true` 再简短确认结束。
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
