import Darwin
import Foundation

#if !ODDOT_MEMORY_TEST || ODDOT_ASSISTANT_FIXTURE
#error("The isolated live replay requires ODDOT_MEMORY_TEST and a real CLI provider")
#endif

// Per-build scratch space shared by the host and the actual --dream-mcp children.
// Record refs only, never raw MCP requests, provider responses or credentials.
enum Dream2Capture {
    typealias Object = [String: Any]
    static let file = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("refs.jsonl")

    static func append(_ object: Object) {
        guard var bytes = try? JSONSerialization.data(withJSONObject: object) else { exit(74) }
        bytes.append(10)
        let fd = open(file.path, O_APPEND | O_WRONLY | O_NOFOLLOW)
        guard fd >= 0 else { exit(74) }
        defer { close(fd) }
        guard bytes.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == bytes.count else { exit(74) }
    }
    static func returned(_ name: String, _ value: Object) {
        guard ["timeline_search", "timeline_context", "evidence_get"].contains(name),
              let rows = value["items"] as? [Object] else { return }
        let refs = rows.compactMap { $0["ref"] as? String }
        if !refs.isEmpty { append(["tool": name, "returned": refs]) }
    }
    static func indexed(_ index: DreamDeltaIndex, _ contract: DreamCompletion.Contract) {
        append(["stage": contract.stage?.rawValue ?? "", "attempt": contract.attempt,
                "indexed": index.deltaRefs.sorted(), "contextCount": index.rows.count,
                "late": index.deltas.filter(\.isLate).map(\.ref)])
    }
    static func collect() throws -> (read: [String], indexes: [Object]) {
        var read = Set<String>(), indexes = [Object]()
        for line in try Data(contentsOf: file).split(separator: 10) {
            guard let event = try JSONSerialization.jsonObject(with: Data(line)) as? Object else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if let refs = event["returned"] as? [String] { read.formUnion(refs) }
            if event["indexed"] != nil { indexes.append(event) }
        }
        return (read.sorted(), indexes)
    }
}

@main @MainActor enum Dream2LiveReplay {
    typealias Object = [String: Any]
    static let fm = FileManager.default
    static var simulatedActivity: Bool?
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }
    static func main() async {
        DreamHarness.runIfRequested()
        do { try await run(Options()) }
        catch {
            FileHandle.standardError.write(Data(("Dream2LiveReplay: \(code(error))\n").utf8))
            exit(1)
        }
    }

    static func code(_ error: Error) -> String {
        if let failure = error as? Failure { return failure.description }
        if let runtime = error as? DreamRuntime.RuntimeError { return runtime.code }
        if let issue = error as? DreamCompletion.Problem { return issue.rawValue }
        if let issue = error as? MemoryTools.Issue { return issue.rawValue }
        if let issue = error as? DreamInterruption { return issue.rawValue }
        if let issue = error as? WorkIssue { return String(describing: issue) }
        let ns = error as NSError
        return "\(ns.domain):\(ns.code)"
    }

    struct Options {
        let profile, reports: URL
        let clocks: [Date]
        let deadline: Int?
        var injection: (index: Int, cutoff: Date)?
        let excludeSources: Set<String>
        let background: Bool

        init() throws {
            var flags = [String: String]()
            var args = CommandLine.arguments.dropFirst()
            while let name = args.popFirst() {
                guard flags[name] == nil else { throw Failure("duplicate option") }
                if name == "--run-background-after" { flags[name] = "yes"; continue }
                guard ["--profile", "--report-dir", "--clocks", "--soft-deadline", "--inject-late-at", "--exclude-sources"].contains(name),
                      let value = args.popFirst(), !value.isEmpty, !value.hasPrefix("--")
                else { throw Failure("invalid option or missing argument") }
                flags[name] = value
            }
            guard let root = flags["--profile"], let report = flags["--report-dir"], let stamps = flags["--clocks"]
            else { throw Failure("required: --profile PATH --report-dir PATH --clocks ISO8601[,ISO8601...]") }
            profile = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
            reports = URL(fileURLWithPath: report, isDirectory: true).standardizedFileURL
            func parse(_ text: String) throws -> Date {
                let iso = ISO8601DateFormatter()
                if let date = iso.date(from: text) { return date }
                iso.formatOptions.insert(.withFractionalSeconds)
                guard let date = iso.date(from: text) else { throw Failure("ISO8601 timestamp with timezone required") }
                return date
            }
            clocks = try stamps.components(separatedBy: ",").map(parse)
            guard zip(clocks, clocks.dropFirst()).allSatisfy({ $0 < $1 }) else {
                throw Failure("clocks must be strictly increasing")
            }
            if let text = flags["--soft-deadline"] {
                guard let value = Int(text), (1...120).contains(value) else { throw Failure("invalid soft deadline") }
                deadline = value
            } else { deadline = nil }
            if let text = flags["--inject-late-at"] {
                let parts = text.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let i = Int(parts[0]), i > 0, i < clocks.count else {
                    throw Failure("late injection requires a foreground cycle index starting at 1 and a cutoff")
                }
                injection = (i, try parse(String(parts[1])))
            }
            if let raw = flags["--exclude-sources"] {
                excludeSources = Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            } else {
                excludeSources = []
            }
            background = flags["--run-background-after"] != nil
        }
    }

    static func isolated(_ url: URL) throws -> URL {
        let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
        let blockedPaths = [
            home + "/Library/Application Support/Jarvis",
            home + "/Library/Application Support/Oddot",
        ]
        func check(_ path: String) throws {
            let p = path.lowercased()
            for raw in blockedPaths {
                let blocked = raw.lowercased()
                guard p != blocked, !p.hasPrefix(blocked + "/"), !blocked.hasPrefix(p + "/"), p != "/" else {
                    throw Failure("isolated snapshot and report paths required")
                }
            }
        }
        try check(url.standardizedFileURL.path)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        try check(resolved.path)
        return resolved
    }

    static func validateTree(_ dir: URL, writable: Bool) throws {
        var failed = false
        guard let files = fm.enumerator(at: dir, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
            errorHandler: { _, _ in failed = true; return false }) else { throw Failure("cannot inspect snapshot") }
        for case let file as URL in files {
            let info = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .linkCountKey])
            guard info.isSymbolicLink != true, !writable || info.isRegularFile != true || info.linkCount == 1 else {
                throw Failure("nested symlink or shared writable state in snapshot")
            }
        }
        if failed { throw Failure("incomplete snapshot validation") }
    }

    final class Snapshot {
        var swaps = [(URL, URL)]()
        func restore() throws {
            while let (link, copy) = swaps.last {
                guard renamex_np(link.path, copy.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw Failure("restore connector link from \(copy.path)")
                }
                swaps.removeLast()
                try FileManager.default.removeItem(at: copy)
            }
        }

        @MainActor func prepare(_ root: URL) throws {
            let writable = Set(["desktop", "memory", "dreaming"])
            let connectors = ConnectorInfo.managedSources.union(ExtraSource.ids)
                .union(["local_agents", "wechat", "connectors", "jarvis", "oddot", "Accounts", "Transcripts"])
            let names = Set(try fm.contentsOfDirectory(atPath: root.path))
            guard writable.isSubset(of: names),
                  !root.path.hasSuffix("/Library/Application Support/Jarvis"),
                  !root.path.hasSuffix("/Library/Application Support/Oddot")
            else { throw Failure("expected isolated desktop/, memory/ and dreaming/ directories") }
            for name in names {
                let url = root.appendingPathComponent(name)
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                if values.isSymbolicLink == true {
                    guard connectors.contains(name) else { throw Failure("unexpected profile symlink") }
                    let target = try isolated(url)
                    guard target.path != root.path, !root.path.hasPrefix(target.path + "/"),
                          try target.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                    else { throw Failure("invalid connector snapshot link") }
                    try validateTree(target, writable: false)
                    let copy = root.appendingPathComponent(".replay-snapshot-" + UUID().uuidString)
                    try fm.copyItem(at: target, to: copy)
                    guard renamex_np(url.path, copy.path, UInt32(RENAME_SWAP)) == 0 else {
                        try? fm.removeItem(at: copy)
                        throw Failure("cannot materialize connector snapshot")
                    }
                    swaps.append((url, copy))
                } else if values.isDirectory == true {
                    try validateTree(url, writable: writable.contains(name))
                } else if writable.contains(name) { throw Failure("invalid profile directory") }
            }
        }
    }

    static func sources(_ root: URL) throws -> Set<String> {
        let timing = try ConnectorTiming.load(root)
        var candidates = ConnectorInfo.managedSources.union(ExtraSource.ids)
        let accounts = root.appendingPathComponent("Accounts")
        if fm.fileExists(atPath: accounts.path) {
            let names = try fm.contentsOfDirectory(atPath: accounts.path)
            candidates.formUnion(names.filter { ConnectorAccount($0)?.readable(root) == true })
        }
        var selected = Set<String>()
        for id in candidates.sorted() where timing[id]?.enabled != false {
            if id == "orca" && timing[id]?.orcaLink != true { continue }
            if fm.fileExists(atPath: root.appendingPathComponent(id + "/disabled").path) { continue }
            guard let file = MemoryTools.projection(id)?.file,
                  fm.fileExists(atPath: root.appendingPathComponent(file + ".sqlite3").path) else { continue }
            let folder = file == "local_agents/refs" ? "local_agents" : ConnectorAccount.folder(id)
            if fm.fileExists(atPath: root.appendingPathComponent(folder + "/paused").path) { continue }
            if file.hasSuffix("connectors/records") {
                let provider = ConnectorAccount.provider(id)
                let alias = ["zoom": "zoom-local", "tencent-meeting": "tencent-report"][provider] ?? provider
                let db = root.appendingPathComponent(file + ".sqlite3")
                let states = ConnectorBridge.rows(db, "SELECT source FROM state WHERE last_ok IS NOT NULL")
                if !states.contains(where: { $0.first == provider + ":default" || $0.first == alias + ":default" }) {
                    continue
                }
            }
            if file == "local_agents/refs" {
                let db = root.appendingPathComponent(file + ".sqlite3")
                if !ConnectorBridge.rows(db, "SELECT DISTINCT kind FROM refs WHERE ready=1").contains([id]) { continue }
            }
            selected.insert(id)
        }
        if timing["wechat"]?.enabled != false && WeChatSnapshot.permitted(root) { selected.insert("wechat") }
        if fm.fileExists(atPath: root.appendingPathComponent("Transcripts/录音整理").path) { selected.insert("audio") }
        return selected
    }

    static func run(_ options: Options) async throws {
        let root = try isolated(options.profile), reports = try isolated(options.reports)
        let home = root.appendingPathComponent("desktop")
        guard root != reports, !reports.path.hasPrefix(home.path + "/"),
              !reports.path.hasPrefix(root.appendingPathComponent("memory").path + "/"),
              !reports.path.hasPrefix(root.appendingPathComponent("dreaming").path + "/")
        else { throw Failure("use a separate report directory") }
        let snapshot = Snapshot()
        do {
            try snapshot.prepare(root)
            guard !DreamTransaction.hasPending(home: home) else { throw Failure("pending snapshot transaction") }
            try fm.createDirectory(at: reports, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try !fm.contentsOfDirectory(atPath: reports.path).contains(where: {
                $0 == "summary.json" || $0.hasPrefix("cycle-")
            }) else { throw Failure("report directory contains an earlier replay") }
            let setup = try DreamSetup.load(home)
            var selected = try sources(root)
            if let scope = setup.confirmedIDs { selected.formIntersection(scope) }
            selected.subtract(options.excludeSources)
            var history = try DreamHistory.read(home)
            var clock = options.clocks[0]
            if let cursor = history.cursor, cursor != clock {
                throw Failure("first clock must match the saved baseline cursor or use a fresh snapshot")
            }
            let app = OddotStore(dataFolder: home)
            let library = MemoryStore(folder: root.appendingPathComponent("memory"))
            app.assistantLibrary = library
            guard !app.storageProblem && !library.error else { throw Failure("unreadable profile") }
            let days = setup.days ?? 7
            let engine = DreamingEngine(clock: { clock }, sources: { selected }, replay: true,
                                        initialDays: days, sourceRoot: root)
            engine.sessionRoot = root
            DreamingEngine.shared.sessionRoot = root
            let runtime = DreamRuntime(engine: engine)
            history.deltaModeEnabled = true
            try history.save(home)
            if let deadline = options.deadline, !runtime.setSoftDeadline(deadline, app: app) {
                throw Failure("cannot persist soft deadline")
            }

            var clocks = options.clocks
            if options.background {
                var idle = clocks.last!.addingTimeInterval(DreamSchedulerPolicy.backgroundIdleThreshold + 1)
                if DreamSchedulerPolicy.isEveningWindow(idle.addingTimeInterval(300)) ||
                    DreamSchedulerPolicy.isEveningWindow(idle) {
                    idle = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: idle))!
                        .addingTimeInterval(6 * 60)
                }
                clocks.append(idle)
            }
            let providerLabel = DeepSeekHarness.isActive ? "claude-deepseek:\(DeepSeekHarness.activeModel)" : "codex"
            var summaries = [Object]()
            for (i, timestamp) in clocks.enumerated() {
                clock = timestamp
                let background = i == options.clocks.count
                simulatedActivity = !background
                let label = i == 0 ? "baseline" : background ? "background"
                    : DreamSchedulerPolicy.isEveningWindow(clock) ? "evening" : "increment"
                let file = i == 0 ? "cycle-00-baseline.json" : String(format: "cycle-%02d.json", i)
                print("Dream2 [\(providerLabel)] \(file) \(label) \(clock.ISO8601Format())")
                fflush(stdout)
                let result = try await cycle(i, label, clock, options, runtime, app, library)
                try write(result, reports.appendingPathComponent(file))
                var summary = result.filter { ["cycleIndex", "clockISO", "label", "beforeMemoryCount",
                    "afterMemoryCount", "beforeTodoCount", "afterTodoCount", "elapsedWallSeconds",
                    "error", "cursorAfter", "backgroundRan"].contains($0.key) }
                summary["file"] = file
                summary["readEventCount"] = (result["readEventRefs"] as? [String])?.count
                summary["entryCount"] = (result["newEntries"] as? [Object])?.count
                summaries.append(summary)
                let failed = result["error"] as? String
                try write(["provider": providerLabel, "cycles": summaries, "requestedCycles": clocks.count,
                           "sources": selected.sorted(), "timeZone": TimeZone.current.identifier,
                           "initialDays": days, "completed": failed == nil && summaries.count == clocks.count],
                          reports.appendingPathComponent("summary.json"))
                if let failed { throw Failure("cycle \(i) failed: \(failed)") }
            }
        } catch {
            try snapshot.restore()
            throw error
        }
        try snapshot.restore()
    }

    static func write(_ object: Object, _ url: URL) throws {
        let bytes = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try bytes.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func json<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: DreamHarness.data(value), options: .fragmentsAllowed)
    }

    static func memory(_ item: MemoryRecord, full: Bool) -> Object {
        var info: Object = ["id": item.id.uuidString, "category": item.category.rawValue, "title": item.title,
            "state": item.state, "isPrivate": item.isPrivate, "pinned": item.pinned, "isFrozen": item.isFrozen,
            "updated": item.updated.ISO8601Format()]
        if full {
            info["body"] = item.body
            info["fields"] = item.fields
            info["evidenceIDs"] = Array(item.evidenceIDs).sorted()
            info["links"] = item.links.map(\.uuidString)
        } else { info["bodyExcerpt"] = String(item.body.prefix(240)) }
        return info
    }

    static func entry(_ value: DreamEntry) throws -> Object {
        var output: Object = ["id": value.id.uuidString, "stage": value.stage.rawValue,
            "start": value.start.ISO8601Format(), "end": value.end.ISO8601Format(),
            "saved": value.saved.ISO8601Format(), "sources": value.sources, "unavailable": value.unavailable,
            "moments": try json(value.moments), "summary": value.summary, "inserted": value.inserted,
            "updated": value.updated, "mergedIDs": value.mergedIDs ?? [], "mergedInto": value.mergedInto ?? [:],
            "deletedIDs": value.deletedIDs ?? [], "addedTodos": value.addedTodos, "changedTodos": value.changedTodos]
        guard var trace = try json(value.trace) as? Object else { throw Failure("invalid trace encoding") }
        for key in ["elapsed", "cachedTokens", "audit"] where trace[key] == nil { trace[key] = NSNull() }
        output["trace"] = trace
        if let draft = value.draftTrace { output["draftTrace"] = try json(draft) }
        return output
    }

    static func input(_ batch: DreamInputBatch, from start: Date, through end: Date,
                      prior: DreamHistory, background: Bool) -> Object {
        let cursor = prior.cursor ?? start
        let window = batch.rows.filter { $0.date >= (background ? start : cursor) }
        var refs = Set<String>()
        let delta = batch.rows.filter { prior.isNew($0) && !prior.held($0) && refs.insert($0.ref).inserted }
        let sample = delta.prefix(200).map { row in
            ["ref": row.ref, "source": row.source, "date": row.date.ISO8601Format(), "title": row.title,
             "textExcerpt": String(row.text.prefix(240))]
        }
        return ["scanStart": start.ISO8601Format(), "windowStart": (background ? start : cursor).ISO8601Format(),
                "endExclusive": end.ISO8601Format(), "totalEvents": window.count,
                "eventsBySource": Dictionary(grouping: window, by: \.source).mapValues(\.count),
                "scanCount": batch.rows.count, "deltaCount": delta.count, "allRefs": refs.sorted(),
                "deltaBySource": Dictionary(grouping: delta, by: \.source).mapValues(\.count),
                "lateRefs": delta.filter { $0.date < cursor }.map(\.ref), "sampleDeltaEvents": sample,
                "unavailable": batch.unavailable, "clipped": batch.clipped, "undated": batch.undated]
    }

    static func cycle(_ i: Int, _ label: String, _ now: Date, _ options: Options, _ runtime: DreamRuntime,
                      _ app: OddotStore, _ library: MemoryStore) async throws -> Object {
        let began = ProcessInfo.processInfo.systemUptime
        let engine = runtime.engine, root = app.home.deletingLastPathComponent()
        var prior = try DreamHistory.read(app.home)
        let initial = prior.initialStart ?? now.addingTimeInterval(-DreamSetup.span(engine.initialDays ?? 7))
        let before = library.allRecords.map { memory($0, full: false) }
        var result: Object = ["cycleIndex": i, "clockISO": now.ISO8601Format(), "label": label,
            "beforeMemoryCount": before.count, "beforeMemories": before, "beforeTodoCount": app.desk.todos.count,
            "beforeTodos": try json(app.desk.todos), "softDeadlineMinutes": prior.effectiveSoftDeadlineMinutes,
            "cursorBefore": try json(prior.cursor), "backgroundQueueBefore": try json(prior.backgroundQueue ?? [])]
        var failure: String?
        var inputs = Object()
        try Data().write(to: Dream2Capture.file, options: .atomic)
        do {
            var start = max(initial, (prior.cursor ?? now).addingTimeInterval(-7 * 86400))
            if i == 0 { start = initial }
            if label == "background", let day = prior.backgroundQueue?.map(\.day).min() { start = min(start, day) }
            let batch = try DreamInputs.joined(root: root, sources: engine.loadSources(), start: start,
                                               end: now, project: app.evidenceProject, sessionRoot: root)
            if let injection = options.injection, injection.index == i {
                guard let cursor = prior.cursor, injection.cutoff < cursor else {
                    throw Failure("late cutoff must precede the previous cursor")
                }
                let removed = Set(batch.rows.filter {
                    $0.date >= injection.cutoff && $0.date < cursor && prior.seen[$0.ref] != nil && !prior.held($0)
                }.map(\.ref))
                result["injectedLateRefs"] = removed.sorted()
                result["lateCutoff"] = injection.cutoff.ISO8601Format()
                for ref in removed { prior.seen.removeValue(forKey: ref) }
                if !removed.isEmpty { try prior.save(app.home) }
            }
            inputs = input(batch, from: start, through: now, prior: prior, background: label == "background")
            if i == 0 && prior.cursor == nil {
                _ = try engine.command("dream_first", args: [:], app: app, memories: library)
                await engine.job?.value
                let receipt = try engine.command("dream_status", args: [:], app: app, memories: library)
                let status = receipt["status"] as? String ?? "unknown"
                result["firstDreamStatus"] = status
                guard status == "completed", try DreamHistory.read(app.home).cursor == now else {
                    throw Failure(receipt["error"] as? String ?? "baseline_\(status)")
                }
            } else if i == 0 {
                result["firstDreamStatus"] = "existing_checkpoint"
            } else {
                try await runtime.advance(to: now, app: app, library: library)
            }
        } catch { failure = code(error) }

        var post = prior
        do { post = try DreamHistory.read(app.home) } catch { failure = failure ?? code(error) }
        let existing = Set(prior.entries.map(\.id))
        let entries = post.entries.filter { !existing.contains($0.id) }
        let after = library.allRecords.map { memory($0, full: true) }
        result["afterMemoryCount"] = after.count
        result["afterMemories"] = after
        result["afterTodoCount"] = app.desk.todos.count
        result["afterTodos"] = try json(app.desk.todos)
        result["newEntries"] = try entries.map(entry)
        result["cursorAfter"] = try json(post.cursor)
        result["backgroundQueueAfter"] = try json(post.backgroundQueue ?? [])
        result["backgroundRunsAfter"] = try json(post.backgroundRuns ?? [])
        result["backgroundRan"] = post.backgroundRuns != prior.backgroundRuns
        result["scanStartPending"] = try json(post.lastScanStartPending)
        result["scanEndPending"] = try json(post.lastScanEndPending)
        let completed = entries.flatMap { ($0.trace.audit?.readEvents ?? []) + ($0.draftTrace?.audit?.readEvents ?? []) }
        result["fullyReadEventRefs"] = Set(completed).sorted()
        result["readEventRefs"] = [String]()
        do {
            let capture = try Dream2Capture.collect()
            result["readEventRefs"] = capture.read
            inputs["indexes"] = capture.indexes
            inputs["indexedDeltaRefs"] = Set(capture.indexes.flatMap { $0["indexed"] as? [String] ?? [] }).sorted()
        } catch { failure = failure ?? code(error) }
        result["inputDeltaSummary"] = inputs
        var reviews = Object()
        let today = DreamHistory.stamp(now)
        for day in [now] + entries.filter({ $0.stage == .review }).map(\.start) {
            let key = BriefingKey(.review, day: day, home: app.home)
            engine.book.load(key)
            if let page = engine.book.pages[key] {
                let report: Object = ["id": page.id.uuidString, "generated": page.generated.ISO8601Format(),
                    "body": page.body, "coverage": try json(page.coverage), "isFirstEdition": try json(page.isFirstEdition),
                    "revisionCount": try json(page.revisionCount)]
                reviews[DreamHistory.stamp(day)] = report
            }
        }
        result["dailyReview"] = reviews[today] ?? NSNull()
        result["reviewsByDay"] = reviews
        if let retry = post.backgroundQueue?.first(where: { item in
            item.retryCount > (prior.backgroundQueue?.first { $0.id == item.id }?.retryCount ?? 0)
        }) { failure = failure ?? retry.lastError ?? "background_failed" }
        result["elapsedWallSeconds"] = ProcessInfo.processInfo.systemUptime - began
        result["error"] = try json(failure)
        return result
    }
}
