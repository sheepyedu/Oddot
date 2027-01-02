import Foundation

/// One per live Home channel. Neither paths nor trusted continuation state come from the model.
@MainActor final class SessionLookup {
    typealias Object = [String:Any]
    nonisolated static let name = "session_lookup"
    nonisolated static var definition: Object {
        let text = ["type":"string"]
        return ["name":name,
            "description":"Find visible local agent chats by query or day (YYYY-MM-DD). Optional source: codex, claude, antigravity, orca. exact searches message text. Read a result by ref and optional around (message position). Use cursor alone to continue.",
            "inputSchema":["type":"object","additionalProperties":false,"required":[String](),
                "properties":["query":text,"source":text,"day":text,"ref":text,"cursor":text,
                    "exact":["type":"boolean"],"around":["type":"integer","minimum":0,"maximum":9007199254740991] as Object] as Object] as Object,
            "annotations":["readOnlyHint":true,"destructiveHint":false,"openWorldHint":false]]
    }

    nonisolated static func validate(_ args: Object) throws {
        guard let schema = definition["inputSchema"] as? Object else { throw MemoryTools.Issue.invalidArguments }
        _ = try MemoryTools.Arguments(args,schema:schema)
        if let token = args["cursor"] as? String {
            guard args.count == 1, UUID(uuidString:token) != nil else { throw MemoryTools.Issue.invalidArguments }
        } else if let ref = args["ref"] as? String {
            guard args.keys.allSatisfy({ $0 == "ref" || $0 == "around" }),
                  ref.range(of:#"^(codex|claude|antigravity|orca):(local_)?[a-fA-F0-9-]{36}:[a-f0-9]{24}\z"#,
                            options:.regularExpression) != nil else { throw MemoryTools.Issue.invalidArguments }
        } else {
            let term = (args["query"] as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            guard args["around"] == nil,
                  args["source"].map({ ConnectorTiming.localChats.contains($0 as? String ?? "") }) ?? true,
                  !term.isEmpty || (args["exact"] as? Bool != true && (args["source"] != nil || args["day"] != nil))
            else { throw MemoryTools.Issue.invalidArguments }
        }
    }

    private var pages = [String:Data]()
    private var issued = Set<String>()

    func call(_ args:Object, root:URL, grants: () -> [String:String]) async throws -> Object {
        try Self.validate(args)
        let current = grants()
        guard !current.isEmpty else { return ["status":"denied","error":"session_access_required"] }
        var envelope: Object
        if let cursor = args["cursor"] as? String {
            guard let bytes = pages[cursor], let saved = try JSONSerialization.jsonObject(with:bytes) as? Object,
                  saved["grants"] as? [String:String] == current else { return ["status":"stale","error":"cursor_expired"] }
            envelope = saved
        } else {
            if let ref = args["ref"] as? String, !issued.contains(ref) { return ["status":"stale","error":"unknown_ref"] }
            envelope = ["grants":current,"request":args]
        }
        let data = try JSONSerialization.data(withJSONObject:envelope)
        let bytes = try await Task.detached(priority:.utility) {
            try Self.execute(data, root:root)
        }.value
        guard !Task.isCancelled, grants() == current,
              var result = try JSONSerialization.jsonObject(with:bytes) as? Object else { throw MemoryTools.Issue.unavailable }
        if let next = result.removeValue(forKey:"_next") {
            if pages.count >= 16 { pages.removeAll() }
            let key = UUID().uuidString
            envelope["resume"] = next
            pages[key] = try JSONSerialization.data(withJSONObject:envelope)
            result["cursor"] = key
        }
        if let items = result["items"] as? [Object] {
            issued.formUnion(items.compactMap { $0["ref"] as? String })
        }
        return result
    }

    nonisolated private static func execute(_ input: Data, root: URL) throws -> Data {
        guard input.count <= 16384 else { throw MemoryTools.Issue.invalidArguments }
        #if ODDOT_MEMORY_TEST
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        guard home.deletingLastPathComponent().lastPathComponent.hasPrefix("OddotHomeSync."),
              home.lastPathComponent.hasPrefix("profile-"),
              root.resolvingSymlinksInPath().path == home.appendingPathComponent("fixture").path
        else { throw MemoryTools.Issue.unavailable }
        let resources = home.appendingPathComponent("session-runtime")
        #else
        guard root.standardizedFileURL.path == ConnectorBridge.home.standardizedFileURL.path,
              ConnectorRuntime.installed else { throw MemoryTools.Issue.unavailable }
        let resources = ConnectorRuntime.resources
        #endif
        return try ExtraSource.execute(
            resources.appendingPathComponent("python/bin/python3.12").path,
            ["-I","-S","-B",resources.appendingPathComponent("run.py").path,"session-lookup"],
            input:input,seconds:12,environment:["ODDOT_DATA_HOME":root.path])
    }
}
