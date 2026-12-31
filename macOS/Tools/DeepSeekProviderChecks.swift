import Foundation
import SwiftUI

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Run with check-deepseek-provider.sh and isolated fixtures only")
#endif

@main @MainActor enum DeepSeekProviderChecks {
    typealias Object = [String: Any]
    struct Failure: Error { let check: String }
    static func expect(_ value: Bool, _ check: String) throws {
        if !value { throw Failure(check: check) }
    }
    static let store = DeepSeekProviderStore.shared
    static let key = "sk-fixture-only-provider-7312"

    static func main() async {
        setbuf(stdout, nil)
        defer { DeepSeekProviderStore.profileDefaults.removePersistentDomain(forName: DeepSeekProviderStore.isolatedDomain) }
        do {
            let home = FileManager.default.homeDirectoryForCurrentUser
            guard let root = ProcessInfo.processInfo.environment["ODDOT_PROJECT_ROOT"],
                  home.standardizedFileURL.path == URL(fileURLWithPath: root).appendingPathComponent("profile").standardizedFileURL.path,
                  DeepSeekProviderStore.localHome == nil, WorkBridge.resolve("claude")?.hasSuffix("/mock-assistant") == true
            else { throw Failure(check: "isolated test home required") }
            if ProcessInfo.processInfo.environment["ODDOT_DEEPSEEK_API_KEY"] != nil {
                _ = try store.save(DeepSeekPreset.chat.profile(), apiKey: key, activate: true)
                let value = try DeepSeekHarness.resolveConfig()
                if OddotEdition.isDeepSeek {
                    try expect(DeepSeekHarness.interactiveConfig?.apiKey == key, "interactive Home ignores injected benchmark credentials")
                }
                try expect(value.source == "env" && value.model == "benchmark-model" && value.apiKey == "benchmark-fixture"
                           && !value.tunedPrompt && value.wireFormat == .anthropicMessages && !DeepSeekHarness.isActive,
                           "explicit benchmark variables and activation override")
                print("PASS benchmark overrides")
                return
            }
            try edition()
            try reviewPolicy()
            if OddotEdition.isCodex { return }
            try crud()
            try discovery(home)
            try await readiness(home)
            try await withServer { url in
                try await connection(url)
                for format in [DeepSeekWireFormat.openaiChat, .openaiResponses] {
                    try await bridge(url, format: format)
                }
                try await homeChat(home, url: url)
            }
            print("PASS DeepSeek provider suite")
        } catch let problem as Failure {
            print("FAIL", problem.check)
            exit(1)
        } catch let issue as WorkIssue {
            print("FAIL WorkIssue", issue)
            exit(1)
        } catch {
            // Do not dump network requests, configuration values or child process output.
            print("FAIL unexpected", String(describing: type(of: error)))
            exit(1)
        }
    }

    static func edition() throws {
        #if ODDOT_EDITION_DEEPSEEK
        try expect(OddotEdition.isDeepSeek && !OddotEdition.isCodex && DeepSeekHarness.isActive, "DeepSeek edition")
        #else
        try expect(OddotEdition.isCodex && !OddotEdition.isDeepSeek && !DeepSeekHarness.isActive, "Codex edition")
        #endif
        let destination = "Test profile · private.example.invalid · internal-model"
        let reply = Entry(user: false, text: "Test", provider: "deepseek", model: "internal-model",
                          providerDestination: destination)
        let saved = try JSONDecoder().decode(Entry.self, from: JSONEncoder().encode(reply))
        try expect(saved.providerDestination == destination && saved.model == "internal-model" &&
                   saved.chatProviderCaption == nil, "retain routing metadata without rendering it")
        let legacy = Entry(user: false, text: "Test", provider: "deepseek", model: "internal-model")
        try expect(legacy.chatProviderCaption == nil, "no model fallback on legacy DeepSeek replies")
        let other = Entry(user: false, text: "Test", provider: "codex", model: "sample")
        try expect(other.chatProviderCaption == (OddotEdition.isDeepSeek ? nil : "Codex · sample"),
                   "migrated history and native Codex attribution")
        print("PASS stored reply captions and retained destination metadata")
        let prefix = OddotEdition.isDeepSeek ? "oddot_ds_" : "oddot_"
        try expect(DeepSeekHarness.dreamMCPServerName == prefix + "dream" &&
                   DeepSeekHarness.memoryMCPServerName == prefix + "memory" &&
                   DeepSeekHarness.systemPrompt(for: nil, delta: false, english: true).contains("mcp__" + prefix + "dream__"),
                   "edition-scoped MCP names and prompts")
        try expect(DeepSeekHarness.activeModel == "deepseek-v4-1-flash-261214", "default model")
        for home in [true, false] {
            let work = WorkSession(defaults: DeepSeekProviderStore.profileDefaults)
            work.homeEditor = home
            let locked = OddotEdition.isDeepSeek && home
            try expect(work.usesSettingsModel == locked, "Home-only lock")
            work.openModelPicker()
            try expect((work.panel == .models) != locked, "picker gate")
            let before = work.options
            work.choose(WorkModel(id: "test-model", name: "test"))
            try expect(locked ? work.options == before : work.options.model == "test-model", "model selection")
            work.pickEngine(.antigravity, editor: .constant(""))
            try expect(work.agent == (locked ? .codex : .antigravity), "provider selection")
        }
        if OddotEdition.isCodex {
            _ = try store.save(DeepSeekPreset.chat.profile(), apiKey: key)
            try expect(!DeepSeekHarness.isConfigured && !DeepSeekHarness.isActive, "Codex ignores DeepSeek profiles")
        }
        print("PASS \(OddotEdition.current.rawValue) Home / Work switching and activation")
    }

    static func crud() throws {
        try expect(DeepSeekPreset.allCases.count == 5 && DeepSeekPreset.allCases.allSatisfy {
            $0.profile().model == DeepSeekHarness.defaultModel1214
        }, "preset defaults")
        try expect(DeepSeekModel.choices.filter(\.recommended).map(\.id) == [DeepSeekHarness.defaultModel1214],
                   "recommendation")
        let first = try store.save(DeepSeekPreset.ark.profile(), apiKey: key)
        var copy = try store.duplicate(first.id)
        try expect(copy.id != first.id && store.snapshot.activeID == first.id, "duplicate identity")
        copy.model = "custom-v2"
        let newKey = "sk-another-fixture-7299"
        try store.save(copy, apiKey: newKey)
        try store.activate(copy.id)
        let resolved = try DeepSeekHarness.resolveConfig()
        try expect(resolved.source == "profile" && resolved.apiKey == newKey && resolved.model == "custom-v2", "active profile")
        try expect(DeepSeekProviderStore.service == "local.oddot.deepseek.profiles.v1", "service")
        guard let data = DeepSeekProviderStore.profileDefaults.data(forKey: DeepSeekProviderStore.metadataKey) else { throw Failure(check: "metadata") }
        let json = String(decoding: data, as: UTF8.self)
        try expect(!json.contains(key) && !json.contains(newKey) && !json.contains("apiKey"), "no persisted secrets")
        let other = DeepSeekProviderStore()
        try expect(other.snapshot.activeID == copy.id && (try? other.activeCredentials()) == nil, "isolated in-memory vault")
        copy.baseURL = "https://different.example"
        do { try store.save(copy); throw Failure(check: "reused key across endpoints") } catch DeepSeekProfileError.key {}
        try store.delete(copy.id)
        try expect(try store.activeCredentials() == nil, "deletion pauses routing")
        try store.activate(first.id)
        try expect(try store.activeCredentials()?.1 == key, "explicit restore")
        try store.delete(first.id)
        try expect(store.snapshot.profiles.isEmpty && !DeepSeekHarness.isConfigured, "remove last profile")
        try expect(try DeepSeekWireFormat.openaiChat.endpoint("https://api.deepseek.com/v1/chat/completions").path == "/v1/chat/completions", "endpoint normalization")
        print("PASS profile CRUD, endpoint separation, isolated credential vault and key-free JSON")
    }

    static func discovery(_ home: URL) throws {
        let files = [
            ".dsh/.credentials.yaml": "VOLCENGINE_API_KEY: 'sk-dsh-test-long-1111' # fixture\nDEEPSEEK_API_KEY: \"sk-test-dsh-long-7777\"",
            ".claude/settings.json": #"{"env":{"ANTHROPIC_BASE_URL":"https://claude.example/ant","ANTHROPIC_AUTH_TOKEN":"sk-claude-only-3333","ANTHROPIC_MODEL":"custom-model"}}"#,
            ".codex/config.toml": """
                model = "codex-model"
                model_provider = "first"
                [model_providers.first]
                base_url = "https://first.example/v1"
                wire_api = "responses"
                [model_providers.'second']
                base_url = "https://second.example/v1"
                wire_api = "chat"
                experimental_bearer_token = 'sk-second-only-4444'
                [model_providers.proxy]
                base_url = "https://proxy.example"
                experimental_bearer_token = "PROXY_MANAGED"
                """,
            ".codex/auth.json": #"{"OPENAI_API_KEY":"sk-codex-only-5555"}"#
        ]
        for (path, contents) in files {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        let env = ["ODDOT_DEEPSEEK_API_KEY": key, "ANTHROPIC_API_KEY": "short", "OPENAI_API_KEY": "PROXY_MANAGED"]
        let list = store.discoverLocalConfigs(home: home, environment: env)
        try expect(list.count == 7 && !list.contains { $0.source.contains("proxy") }, "discovery count / placeholders")
        try expect(list.contains { $0.source.hasPrefix("Claude") && $0.model == "custom-model" && $0.wireFormat == .anthropicMessages },
                   "Claude settings")
        try expect(list.contains { $0.baseURL == "https://first.example/v1" && $0.model == "codex-model" && $0.wireFormat == .openaiResponses },
                   "Codex auth")
        try expect(list.contains { $0.baseURL == "https://second.example/v1" && $0.wireFormat == .openaiChat }, "Codex TOML")
        try expect(list.allSatisfy { $0.maskedKey.contains("••••") && !$0.description.contains(key) && !$0.maskedKey.contains("short") },
                   "masked previews")
        guard let dsh = list.first(where: { $0.source.contains("VOLCENGINE") }) else { throw Failure(check: "DSH") }
        try store.importConfig(dsh)
        guard let rescanned = store.discoverLocalConfigs(home: home, environment: env).first(where: { $0.source == dsh.source })
        else { throw Failure(check: "DSH re-scan") }
        try store.importConfig(rescanned)
        try expect(store.snapshot.active == nil && store.snapshot.profiles.count == 1 && store.alreadyImported(dsh), "idempotent import remains inactive")
        try store.activate(store.snapshot.profiles[0].id)
        let credentials = try store.activeCredentials()
        try expect(credentials?.0.keySource == .imported && credentials?.1 == "sk-dsh-test-long-1111", "import")
        for (path, contents) in files {
            try expect(try String(contentsOf: home.appendingPathComponent(path), encoding: .utf8) == contents, "read-only discovery")
        }
        try expect(credentials?.0.model == dsh.model && credentials?.0.baseURL == dsh.baseURL, "paired DSH endpoint")
        try store.delete(store.snapshot.profiles[0].id)
        try expect(!DeepSeekHarness.isConfigured && DeepSeekHarness.interactiveConfig == nil, "no silent DSH after deletion")
        print("PASS explicit import, deduplication and no silent DSH fallback")
        print("PASS synthetic DSH, Claude, Codex, environment discovery and one-click import")
    }

    static func reviewPolicy() throws {
        let en = DreamHarness.ReviewPolicy(english: true), zh = DreamHarness.ReviewPolicy(english: false)
        try en.validate(Array(repeating: "project", count: 350).joined(separator: " "))
        try en.validate(Array(repeating: "a", count: 520).joined(separator: " "))
        try en.validate(String(repeating: "x", count: 3800))
        try zh.validate(String(repeating: "文", count: 540))
        for (rule, body) in [(en, String(repeating: "a ", count: 521)), (en, String(repeating: "x", count: 3801)),
                             (zh, String(repeating: "文", count: 541))] {
            do { try rule.validate(body); throw Failure(check: "review limit") } catch is DreamInspector.Rejection {}
        }
        try expect(DreamHarness.timeout(delta: true, discovery: false) == nil, "no delta timeout")
        let rows = (0..<300).map { DreamRow(id: "m\($0)", collection: "memory", label: "Project example \($0)",
            body: "A shared sample of synthetic project notes for a regression.", source: "projects") }
        let pairs = OddotMCP.duplicateCandidates(rows)
        try expect(pairs.count == (OddotEdition.isDeepSeek ? 10 : 0), "bounded provider-only candidates")
        print("PASS language-specific review limits, advisory delta deadline and \(OddotEdition.current.rawValue) overview policy")
    }

    static func readiness(_ home: URL) async throws {
        let app = OddotStore(dataFolder: home.appendingPathComponent("desktop"))
        let engine = DreamingEngine(sources: { ["audio"] })
        app.prepareFirstDream(engine: engine)
        app.account = WorkAccount(signedIn: true, plan: "Work-only")
        try expect(!app.homeProviderReady && app.account == nil, "Work cannot authorize Home")
        let first = try store.save(DeepSeekPreset.chat.profile(), apiKey: key, activate: true)
        app.draft = "retain me"
        app.send(records: [])
        try expect(!app.homeProviderReady && app.pending == nil && app.draft == "retain me" && app.openDeepSeekSettings, "CLI preflight retains draft")
        let cli = URL(fileURLWithPath: WorkBridge.resolve("claude")!)
        try mockClaude.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        try await Task.sleep(for: .milliseconds(40))
        try expect(app.homeProviderReady && app.homeProviderRevision > 0 && app.homeProviderDestination.contains("api.deepseek.com")
                   && !app.homeProviderDestination.contains(key), "observable profile readiness and destination")
        try expect(app.confirmFirstScope(["audio"], engine: engine) && app.chooseFirstDream(30, engine: engine)
                   && app.dreamRouteAuthorized, "first Dream authorization without Codex")
        let frozen = HomeChat(access: .selected, sources: [], directory: home)
        let original = app.dreamAccountStamp
        try expect(app.chatInput.agent == .claude && app.chatInput.catalog.allSatisfy { ChatCommand.homeAllowed($0.id) },
                   "Home transport and command catalog")
        try expect(ChatFailure(DreamInterruption.quota, deepSeekHome: true) == .providerQuota
                   && ChatFailure(DreamInterruption.offline, deepSeekHome: true) == .providerOffline
                   && ChatFailure(WorkIssue.notInstalled, deepSeekHome: true) == .claudeMissing, "Home diagnostics")
        let large = home.appendingPathComponent("paste.png")
        try Data(repeating: 42, count: 6_000_000).write(to: large)
        app.chatInput.files = [large]
        app.chatInput.temporaryFiles.insert(large)
        app.send(records: [])
        try expect(app.pending == nil && app.draft == "retain me" && app.chatInput.files == [large]
                   && app.chatInput.temporaryFiles.contains(large), "oversized pasted image retained")
        try Data(repeating: 42, count: 4_500_000).write(to: large)
        do { _ = try WorkFiles(Array(repeating: large, count: 5), .claude); throw Failure(check: "aggregate image limit") }
        catch WorkIssue.tooLarge {}
        app.chatInput.removeFiles()
        let message = Entry(user: true, text: "fixture", scope: "full")
        let chat = ChatLog(entries: [message])
        app.desk.chats = [chat]
        app.chatID = chat.id
        app.pending = chat.id
        let chain = WorkChain(chat: chat.id, question: message.id, app: app, session: app.chatInput)
        try expect(chain.accepts(app), "Work callback accepted on original profile")
        for command in ["model", "speed", "effort", "goal", "models", "reasoning", "fast", "provider", "login", "usage"] {
            app.draft = "/" + command
            try expect(!app.enqueueHome() && app.upNext.isEmpty, "unavailable command bypassed queue")
        }
        app.draft = "queued content"
        try expect(app.enqueueHome(mainChat: true) && app.upNext.first?.route?.routeDigest == original, "queued immutable route")
        let queued = app.upNext.first!.route!
        var revised = first
        revised.model = "next-model"
        _ = try store.save(revised)
        try await Task.sleep(for: .milliseconds(40))
        try expect(app.upNext.first?.uncertain == false && queued.stillSelected &&
                   app.upNext.first?.route?.model == first.model && frozen.deepSeek?.stillSelected == false,
                   "Home keeps submitted model, other consent scopes stay strict")
        let active = DeepSeekHarness.interactiveConfig!
        var changed = DeepSeekHarness.Config(baseURL: active.baseURL, apiKey: key + "-replacement",
            model: active.model, tunedPrompt: active.tunedPrompt, source: active.source, wireFormat: active.wireFormat,
            profileID: active.profileID, profileName: active.profileName, credentialRevision: active.credentialRevision)
        try expect(!queued.matchesSelection(changed), "credential changes invalidate queued consent")
        changed = DeepSeekHarness.Config(baseURL: "https://different.example", apiKey: active.apiKey,
            model: active.model, tunedPrompt: active.tunedPrompt, source: active.source, wireFormat: active.wireFormat,
            profileID: active.profileID, profileName: active.profileName, credentialRevision: active.credentialRevision)
        try expect(!queued.matchesSelection(changed), "endpoint changes invalidate queued consent")
        app.draft = "second queued content"
        try expect(app.enqueueHome(mainChat: true) && app.upNext.last?.route?.model == revised.model,
                   "next submission picks up the new profile model")
        let second = try store.save(DeepSeekPreset.ark.profile(), apiKey: key, activate: true)
        try await Task.sleep(for: .milliseconds(40))
        try expect(!chain.accepts(app) && !app.dreamRouteAuthorized && app.needsFirstDream && app.dreamAccountStamp != original
                   && app.upNext.first?.uncertain == true && frozen.deepSeek?.profileID == first.id, "route change pauses Dream, callbacks and queue")
        do { _ = try await frozen.run("never delivered") { _ in }; throw Failure(check: "stale callback ran") }
        catch WorkIssue.authorization {}
        let revision = app.dreamAccountStamp
        try store.save(second, apiKey: "sk-new-test-key")
        try expect(app.dreamAccountStamp != revision, "credential replacement invalidates consent")
        let voice = VoiceSettings(defaults: DeepSeekProviderStore.profileDefaults)
        voice.engine = .codex
        try expect(voice.engine == .local, "voice policy")
        do { try MobileVoiceBridge.validateHomePolicy(["provider": "codex"]); throw Failure(check: "mobile override") }
        catch MobileError.invalid_access {}
        var preset = DeepSeekPreset.deepseek.profile()
        preset.selectWire(.openaiChat)
        try expect(preset.baseURL == "https://api.deepseek.com/v1", "preset wire correction")
        preset.baseURL = "https://custom.example/api"
        preset.selectWire(.anthropicMessages)
        try expect(preset.baseURL == "https://custom.example/api", "manual URL preserved")
        try store.delete(second.id)
        try store.delete(first.id)
        try expect(!app.homeProviderReady, "deleted profile disables Home")
        print("PASS First Dream, observable readiness, CLI and image preflight, route freeze, queue, Work callback, voice and mobile policy")
    }

    static func withServer(_ action: (String) async throws -> Void) async throws {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-u", "-c", mockServer]
        process.standardOutput = pipe
        try process.run()
        defer { if process.isRunning { process.terminate() }; process.waitUntilExit() }
        let port = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard UInt16(port) != nil else { throw Failure(check: "mock server port") }
        try await action("http://127.0.0.1:" + port)
    }

    static func connection(_ url: String) async throws {
        for wire in DeepSeekWireFormat.allCases {
            var profile = DeepSeekProviderProfile(name: "test", baseURL: url + "/v1", wireFormat: wire)
            let passed = await store.testConnection(profile: profile, apiKey: key)
            try expect(passed.passed && passed.httpStatus == 200 && passed.latencyMS >= 0, "ping \(wire)")
            profile.model = "empty"
            let empty = await store.testConnection(profile: profile, apiKey: key)
            try expect(!empty.passed && empty.status == .response, "empty model output")
            profile.model = "missing"
            let badModel = await store.testConnection(profile: profile, apiKey: key)
            try expect(badModel.status == .model && badModel.httpStatus == 404, "model diagnostics")
            let auth = await store.testConnection(profile: profile, apiKey: "invalid")
            try expect(auth.status == .authorization && auth.httpStatus == 401 && !auth.message(false).contains(key), "auth diagnostics")
        }
        let offline = DeepSeekProviderProfile(name: "offline", baseURL: "http://127.0.0.1:1", wireFormat: .openaiChat)
        let network = await store.testConnection(profile: offline, apiKey: key)
        try expect(network.status == .network, "network diagnostics")
        let direct = try await DeepSeekProtocolBridge.start(.init(baseURL: url, apiKey: key, model: "direct", tunedPrompt: true, source: "test"))
        try expect(direct == nil, "direct Messages bypass")
        print("PASS Messages direct route and all three connection tests with diagnostics")
    }

    static func bridge(_ url: String, format: DeepSeekWireFormat) async throws {
        let config = DeepSeekHarness.Config(baseURL: url + "/v1", apiKey: key, model: "fixed-model",
                                            tunedPrompt: true, source: "test", wireFormat: format)
        guard let bridge = try await DeepSeekProtocolBridge.start(config) else { throw Failure(check: "missing bridge") }
        defer { bridge.stop() }
        try expect(bridge.baseURL.hasPrefix("http://127.0.0.1:") && bridge.token != key, "loopback token")
        let session = DeepSeekHTTP.session()
        defer { session.invalidateAndCancel() }
        func request(_ stream: Bool, _ auth: String, _ text: String = "question") throws -> URLRequest {
            let history: [Object] = [
                ["role": "user", "content": text],
                ["role": "assistant", "content": [["type": "tool_use", "id": "prior", "name": "lookup", "input": ["q": 7]] as Object]],
                ["role": "user", "content": [["type": "tool_result", "tool_use_id": "prior",
                                               "content": [["type": "text", "text": "found"]]] as Object]]
            ]
            let tool: Object = ["name": "lookup", "description": "Lookup", "input_schema": ["type": "object"]]
            let body: Object = ["messages": history, "system": [["type": "text", "text": "personal assistant"]],
                                "model": "untrusted-override", "stream": stream, "temperature": 0.3, "max_tokens": 57, "tools": [tool]]
            let route = stream ? "/v1/messages?beta=true" : "/messages"
            var value = URLRequest(url: URL(string: bridge.baseURL + route)!)
            value.httpMethod = "POST"
            value.setValue("Bearer " + auth, forHTTPHeaderField: "Authorization")
            value.httpBody = try JSONSerialization.data(withJSONObject: body)
            value.timeoutInterval = 12
            return value
        }
        let (denied, denial) = try await session.data(for: request(false, "wrong"))
        try expect((denial as? HTTPURLResponse)?.statusCode == 401 && WorkBridge.dict(denied)?["type"] as? String == "error", "bridge auth")
        let (bad, failure) = try await session.data(for: request(false, bridge.token, "error"))
        try expect((failure as? HTTPURLResponse)?.statusCode == 429 && WorkBridge.dict(bad)?["type"] as? String == "error"
                   && !String(decoding: bad, as: UTF8.self).contains(key), "sanitized provider error")
        let (data, success) = try await session.data(for: request(false, bridge.token))
        let json = WorkBridge.dict(data)
        try expect((success as? HTTPURLResponse)?.statusCode == 200 && json?["stop_reason"] as? String == "tool_use", "non-stream response \(format)")
        let blocks = json?["content"] as? [Object] ?? []
        try expect(blocks.compactMap { $0["type"] as? String } == ["thinking", "text", "tool_use"], "non-stream blocks")
        try expect(blocks.last?["id"] as? String == "next" && (blocks.last?["input"] as? Object)?["q"] as? Int == 9, "tool input")
        let (bytes, response) = try await session.bytes(for: request(true, bridge.token))
        try expect(response.mimeType == "text/event-stream", "stream headers")
        var events = [Object](), unlocked = false
        for try await line in bytes.lines where line.hasPrefix("data: ") {
            guard let row = WorkBridge.dict(Data(line.dropFirst(6).utf8)) else { throw Failure(check: "SSE data") }
            events.append(row)
            if !unlocked, (row["delta"] as? Object)?["text"] as? String == "hello" {
                // The upstream won't finish until we see a real partial event.
                _ = try await session.data(from: URL(string: url + "/release")!)
                unlocked = true
            }
        }
        let kinds = events.compactMap { $0["type"] as? String }
        let deltas = events.compactMap { $0["delta"] as? Object }
        try expect(unlocked && kinds.first == "message_start" && kinds.last == "message_stop", "live SSE framing \(format)")
        try expect(kinds.filter { $0 == "content_block_start" }.count == 3 && kinds.filter { $0 == "content_block_stop" }.count == 3,
                   "balanced stream blocks")
        try expect(deltas.contains { $0["thinking"] as? String == "summary" } && deltas.last?["stop_reason"] as? String == "tool_use",
                   "thinking and tool reason")
        try expect(deltas.compactMap { $0["partial_json"] as? String }.joined() == #"{"q":9}"#, "stream args")
        let usage = events.first { $0["type"] as? String == "message_delta" }?["usage"] as? Object
        try expect(usage?["output_tokens"] as? Int == 8 && usage?["input_tokens"] as? Int == 12, "stream usage")
        func result(_ name: String, stream: Bool = false) async throws -> (Int, String) {
            let (data, response) = try await session.data(for: request(stream, bridge.token, name))
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
        }
        for invalid in ["in_progress", "queued", "failed", "cancelled", "unknown", "filtered", "unfinished"] {
            let (status, payload) = try await result(invalid)
            try expect(status >= 400 && !payload.contains("end_turn"), "reject \(invalid) \(format)")
        }
        let refused = try await result("refusal")
        try expect(refused.0 == 200 && refused.1.contains("declined safely"), "refusal-only output")
        let limit = try await result("limited")
        try expect(limit.0 == 200 && limit.1.contains("max_tokens"), "max token distinction")
        let partial = try await result("unterminated", stream: true)
        try expect(!partial.1.contains("message_stop") && partial.1.contains("error"), "framing alone is not completion")
        let mixed = try await result("interleaved", stream: true)
        let frames = mixed.1.components(separatedBy: "\n").filter { $0.hasPrefix("data: ") }.compactMap { WorkBridge.dict(Data($0.dropFirst(6).utf8)) }
        let fragments = frames.compactMap { ($0["delta"] as? Object)?["partial_json"] as? String }
        try expect(fragments == [#"{"q":9}"#, #"{"q":8}"#] && mixed.1.contains("世界") && mixed.1.contains("message_stop"),
                   "multiline CRLF, comments, interleaved tool args and text \(format)")
        if format == .openaiResponses {
            let parts = try await result("parts")
            try expect(parts.0 == 200 && parts.1.contains("firstsecond") && parts.1.contains("onetwo"), "all done-only parts")
        }
        for media in ["image", "document"] {
            var value = try request(false, bridge.token, "typed")
            var body = WorkBridge.dict(value.httpBody!)!
            var history = body["messages"] as! [Object]
            var prior = history[1]["content"] as! [Object]
            prior.insert(["type": "thinking", "thinking": "previous reasoning"], at: 0)
            history[1]["content"] = prior
            let image: Object = ["type": media, "source": ["type": "base64", "media_type": "image/png", "data": "QUJD"]]
            history[2]["content"] = [["type": "tool_result", "tool_use_id": "prior", "is_error": true,
                                      "content": [["type": "text", "text": "found"], image]] as Object]
            body["messages"] = history
            body["thinking"] = ["type": "enabled", "budget_tokens": 4096] as Object
            value.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (_, response) = try await session.data(for: value)
            try expect((response as? HTTPURLResponse)?.statusCode == (media == "image" ? 200 : 400), "typed tool result \(media)")
        }
        print("PASS \(format.badge) terminal states, SSE framing and tool interleaving, media, reasoning and refusal")
        for mode in ["before", "during", "stop"] {
            let ticket = "cancel-" + mode + "-" + format.badge
            let value = try request(true, bridge.token, ticket)
            let waiting = Task { try await session.data(for: value) }
            func observed(_ state: String) async throws -> Bool {
                for _ in 0..<50 {
                    let (data, _) = try await session.data(from: URL(string: url + "/" + ticket)!)
                    if WorkBridge.dict(data)?["state"] as? String == state { return true }
                    try await Task.sleep(for: .milliseconds(50))
                }
                return false
            }
            try expect(try await observed("waiting"), "upstream pending \(mode)")
            if mode == "stop" { bridge.stop() } else { waiting.cancel() }
            try expect(try await observed("closed"), "upstream cancelled \(mode)")
            _ = try? await waiting.value
        }
        print("PASS \(format.badge) upstream cancellation before headers, during SSE and on stop")
        print("PASS \(format.badge) real loopback HTTP, JSON, live SSE, tools, usage, token and errors")
    }

    static func homeChat(_ home: URL, url: String) async throws {
        let cli = URL(fileURLWithPath: WorkBridge.resolve("claude")!)
        try mockClaude.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        for format in DeepSeekWireFormat.allCases {
            let profile = DeepSeekProviderProfile(name: "Home", baseURL: url + "/v1", wireFormat: format, model: "fixed-model")
            try store.save(profile, apiKey: key, activate: true)
            var client = HomeChat(access: .full, sources: [], directory: home)
            client.fixture = home
            client.channelID = UUID()
            client.settings = WorkOptions(model: "ignored-model", effort: "high", tier: "")
            client.collaboration = { _, _, _, _ in "ok" }
            let stream = ChatStream()
            print("Checking Home", format.badge)
            let reply = try await client.run(format == .anthropicMessages ? "direct" : "bridge", stream: stream) { _ in }
            try expect(reply.text == "answer [1]" && stream.snapshot.text == reply.text, "Home text / citations")
            try expect(reply.tools == ["memory_search"] && stream.snapshot.activity.steps.contains { $0.kind == .summary && $0.text == "summary" },
                       "Home tools and reasoning")
        }
        print("Checking restricted Home turns and cancellation")
        var readOnly = HomeChat(access: .memory, sources: [], directory: home)
        readOnly.fixture = home
        let memoryAnswer = try await readOnly.run("read-only") { _ in }
        try expect(memoryAnswer.tools == ["memory_search"], "read-only memory")
        let selected = HomeChat(access: .selected, sources: [], directory: home)
        let answer = try await selected.run("selected") { _ in }
        try expect(answer.text == "answer [1]", "selected-only mode")
        let task = Task { try await selected.run("cancel") { _ in } }
        try await Task.sleep(for: .milliseconds(350))
        task.cancel()
        do { _ = try await task.value; throw Failure(check: "cancellation") } catch is CancellationError {}
        print("PASS isolated Claude CLI fixture, Home model, MCP scope, streaming, citations and cancellation")
    }

    static let mockClaude = #"""
#!/usr/bin/python3 -I
import json, os, sys, time
def send(**data): print(json.dumps(data), flush=True)
def event(kind, **data): send(type='stream_event', event=dict(type=kind, **data))
args = sys.argv
assert "--bare" in args and "--include-partial-messages" in args and "--strict-mcp-config" in args
assert args[args.index("--model")+1] == os.environ["ANTHROPIC_MODEL"] == "fixed-model"
token = os.environ["ANTHROPIC_AUTH_TOKEN"]
assert token not in open(os.path.join(os.environ["CLAUDE_CONFIG_DIR"], "settings.json")).read()
assert token not in str(args)
prompt = json.loads(sys.stdin.readline())["message"]["content"][0]["text"].splitlines()[-1]
assert (token == "sk-fixture-only-provider-7312") == (prompt == "direct")
if prompt != "direct": assert os.environ["ANTHROPIC_BASE_URL"].startswith("http://127.0.0.1:")
servers = json.loads(args[args.index("--mcp-config")+1])["mcpServers"]
if prompt == "cancel": time.sleep(20)
if prompt in ("selected","read-only"):
    assert args[args.index("--tools")+1] == "AskUserQuestion" and args[args.index("--permission-mode")+1] == "default"
if prompt == "selected":
    assert servers == {}
else:
    assert "--memory-mcp" in servers["oddot_ds_memory"]["args"]
    assert "mcp__oddot_ds_memory__*" in args and "oddot_memory" not in servers
    if prompt == "read-only":
        assert len(servers) == 1 and "--include-private" not in servers["oddot_ds_memory"]["args"]
    else:
        assert any("--work-peer-mcp" in server["args"] for server in servers.values())
        assert any(tool.endswith("__oddot_team") for tool in args)
event("message_start", message={"id":"turn"})
event("content_block_delta", index=0, delta={"type":"thinking_delta","thinking":"summary"})
event("content_block_stop", index=0)
if prompt != "selected":
    event("content_block_start", index=1, content_block={"type":"tool_use","name":"mcp__oddot_ds_memory__memory_search","id":"t"})
    send(type="user", message={"content":[{"type":"tool_result","tool_use_id":"t","content":"ok"}]})
event("content_block_delta", index=2, delta={"type":"text_delta","text":"answer "})
event("content_block_delta", index=2, delta={"type":"text_delta","text":"[1]"})
send(type="result", result="answer [1]", is_error=False)
"""#

    static let mockServer = #"""
import http.server, json, threading, select
cancellations = {}
gate = threading.Event()
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def reply(self, status, value):
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header('Content-Type','application/json')
        self.send_header('Content-Length',str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        if self.path == '/release': gate.set()
        self.reply(200, {"state":cancellations.get(self.path[1:])})
    def event(self, event):
        self.wfile.write(('data: '+json.dumps(event)+'\n\n').encode())
        self.wfile.flush()
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.headers.get("Authorization") != 'Bearer sk-fixture-only-provider-7312':
            return self.reply(401, {"error":"auth"})
        if body['model'] == 'missing': return self.reply(404, {"error":{"code":"model_not_found"}})
        responses = self.path == '/v1/responses'
        chat = self.path == '/v1/chat/completions'
        messages = body["input" if responses else "messages"]
        limit = body["max_output_tokens" if responses else "max_tokens"]
        if messages[0].get("content") == "ping":
            assert limit == 16 and body['stream'] == False
            if not chat and not responses:
                assert self.path == '/v1/messages' and self.headers.get('anthropic-version') == '2023-06-01'
            if body["model"] == "empty": return self.reply(200, {"output":[],"choices":[],"content":[]})
            if responses: return self.reply(200, {"status":"completed","output":[{"content":[{"type":"output_text","text":"ok"}]}]})
            if chat: return self.reply(200, {"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}]})
            return self.reply(200, {"stop_reason":"end_turn","content":[{"type":"text","text":"ok"}]})
        assert responses or chat
        assert body['model'] == 'fixed-model' and limit == 57 and body['temperature'] == 0.3
        question = messages[0 if responses else 1]["content"]
        if question == "typed":
            encoded = json.dumps(messages)
            assert "previous reasoning" in encoded and "Tool error" in encoded and "QUJD" in encoded and "found" in encoded
            assert body.get("reasoning" if responses else "thinking")
            if responses: return self.reply(200, {"status":"completed","output":[{"type":"message","content":[{"text":"typed"}]}]})
            return self.reply(200, {"choices":[{"message":{"content":"typed"},"finish_reason":"stop"}]})
        tool = body["tools"][0]
        if responses:
            assert body["instructions"] == 'personal assistant' and body['store'] == False
            assert messages[1]["type"] == "function_call" and messages[1]["call_id"] == 'prior'
            assert json.loads(messages[1]['arguments']) == {"q":7}
            assert messages[2] == {"type":"function_call_output","call_id":"prior","output":"found"}
            question = messages[0]["content"]
        else:
            tool = tool["function"]
            assert messages[0] == {"role":"system","content":"personal assistant"}
            assert messages[2]['tool_calls'][0]['id'] == 'prior'
            assert json.loads(messages[2]['tool_calls'][0]['function']['arguments']) == {"q":7}
            assert messages[3] == {"role":"tool","tool_call_id":"prior","content":"found"}
            question = messages[1]['content']
        assert tool['name'] == 'lookup' and tool['parameters']['type'] == 'object'
        if question == 'error': return self.reply(429, {"error":self.headers["Authorization"]})
        call = {"type":"function_call","call_id":"next","name":"lookup","arguments":'{"q":9}'}
        outline = [{"type":"reasoning","summary":[{"type":"summary_text","text":"summary"}]},
                   {"type":"message","content":[{"type":"output_text","text":"hello"}]},call]
        usage = {"input_tokens":12, "output_tokens":8}
        response = {"output":outline,"status":"completed","usage":usage}
        def start_stream():
            self.send_response(200)
            self.send_header('Content-Type','text/event-stream')
            self.end_headers()
        def send_partial():
            if responses: self.event({"type":"response.output_text.delta","output_index":0,"delta":"partial"})
            else: self.event({"choices":[{"delta":{"content":"partial"}}]})
        if question.startswith("cancel-"):
            if "during" in question:
                start_stream()
                send_partial()
            cancellations[question] = "waiting"
            if select.select([self.connection],[],[],8)[0]:
                try: self.connection.recv(1)
                except OSError: pass
                cancellations[question] = "closed"
            return
        if question == "unterminated":
            start_stream()
            send_partial()
            self.wfile.write(b'data: [DONE]\n\n')
            return
        if question == "interleaved":
            start_stream()
            def send(obj):
                data = json.dumps(obj,ensure_ascii=False).replace(", ",",\r\ndata: ",1)
                self.wfile.write((': keepalive\r\ndata: '+data+'\r\n\r\n').encode())
                self.wfile.flush()
            def tool_part(i, args, first=False):
                if responses:
                    if first: send(dict(type="response.output_item.added",output_index=i,item=dict(type="function_call",call_id="c"+str(i),name="lookup",arguments="")))
                    send(dict(type="response.function_call_arguments.delta",output_index=i,delta=args))
                else:
                    item = dict(index=i,function=dict(arguments=args))
                    if first: item.update(id="c"+str(i),function=dict(name="lookup",arguments=args))
                    send({"choices":[{"delta":{"tool_calls":[item]}}]})
            tool_part(0,'{"q":',True)
            if responses: send(dict(type="response.output_text.delta",output_index=2,delta="世界"))
            else: send({"choices":[{"delta":{"content":"世界"}}]})
            tool_part(1,'{"q":',True)
            tool_part(1,'8}')
            tool_part(0,'9}')
            if responses: send(dict(type="response.completed",response={"status":"completed"}))
            else:
                send({"choices":[{"delta":{},"finish_reason":"tool_calls"}]})
                self.wfile.write(b'data: [DONE]\n\n')
            return
        if question == "parts":
            start_stream()
            for i,text in enumerate(["one","two"]):
                self.event(dict(type="response.reasoning_summary_text.done",item_id="r",output_index=0,summary_index=i,text=text))
            for i,text in enumerate(["first","second"]):
                self.event(dict(type="response.output_text.done",item_id="m",output_index=1,content_index=i,text=text))
            self.event(dict(type="response.completed",response=dict(status="completed",output=[
                dict(type="reasoning",id="r",summary=[dict(text="one"),dict(text="two")]),
                dict(type="message",id="m",content=[dict(text="first"),dict(text="second")])])))
            return
        if question not in ("question", "error"):
            if responses:
                status = {"filtered":"incomplete","unfinished":"incomplete","limited":"incomplete","refusal":"completed"}.get(question,question)
                reason = {"filtered":"content_filter","limited":"max_output_tokens"}.get(question,"other")
                block = {"type":"refusal","refusal":"declined safely"} if question=="refusal" else {"text":"partial"}
                return self.reply(200,dict(status=status,output=[dict(type="message",content=[block])],incomplete_details=dict(reason=reason)))
            reason = {"refusal":"stop","limited":"length","filtered":"content_filter","unfinished":None}.get(question,question)
            message = {"refusal":"declined safely"} if question=="refusal" else {"content":"partial"}
            return self.reply(200,{"choices":[dict(message=message,finish_reason=reason)]})
        if not body["stream"]:
            if responses: return self.reply(200, response)
            message = {"reasoning_content":"summary","content":"hello","tool_calls":[{"id":"next","function":call}]}
            return self.reply(200, {"choices":[{"message":message,"finish_reason":"tool_calls"}],"usage":usage})
        gate.clear()
        self.send_response(200)
        self.send_header('Content-Type','text/event-stream; charset=utf-8')
        self.end_headers()
        if responses:
            self.event({"type":"response.reasoning_summary_text.delta","output_index":0,"delta":"summary"})
            self.event({"type":"response.output_text.delta","output_index":1,"delta":"hello"})
        else:
            self.event({"choices":[{"delta":{"reasoning_content":"summary"}}]})
            self.event({"choices":[{"delta":{"content":"hello"}}]})
        if not gate.wait(timeout=6): return
        if responses:
            self.event({"type":"response.output_item.added","output_index":2,"item":dict(call,arguments='')})
            for part in ['{"q":','9}']:
                self.event({"type":"response.function_call_arguments.delta","output_index":2,"delta":part})
            self.event({"type":"response.output_item.done","output_index":2,"item":call})
            self.event({"type":"response.completed","response":response})
        else:
            for item in [{"index":0,"id":"next","function":{"name":"lookup","arguments":'{"q":'}},
                         {"index":0,"function":{"arguments":'9}'}}]:
                self.event({"choices":[{"delta":{"tool_calls":[item]}}]})
            self.event({"choices":[{"delta":{},"finish_reason":"tool_calls"}]})
            self.event({"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":8}})
            self.wfile.write(b'data: [DONE]\n\n')
server = http.server.ThreadingHTTPServer(('127.0.0.1',0),Handler)
print(server.server_port,flush=True)
server.serve_forever()
"""#
}
