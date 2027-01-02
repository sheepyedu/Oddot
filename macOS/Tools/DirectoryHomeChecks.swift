import Foundation

#if !ODDOT_MEMORY_TEST || !ODDOT_ASSISTANT_FIXTURE
#error("Use check-chat-directories.sh with synthetic data only")
#endif

/// Run twice with the same synthetic profile. No account, live CLI, or NSOpenPanel.
@main @MainActor enum DirectoryHomeChecks {
    enum Failure: Error { case check(String) }
    static let fm = FileManager.default
    static func check(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure.check(message) }
    }

    static func main() async {
        do {
            let profile = fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            let world = profile.deletingLastPathComponent()
            let mock = world.appendingPathComponent("mock-assistant").path
            func executable(_ name: String) -> String? {
                guard let path = WorkBridge.resolve(name) else { return nil }
                return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            }
            try check(profile.lastPathComponent == "profile"
                && world.lastPathComponent == OddotEdition.current.rawValue.uppercased()
                && world.deletingLastPathComponent().lastPathComponent.hasPrefix("OddotDirs.")
                && ConnectorBridge.home.path.hasPrefix(profile.path + "/")
                && executable("codex") == mock && executable("claude") == mock
                && fm.isExecutableFile(atPath: mock), "process isolation")
            // macOS Foundation may use the system per-user temporary directory despite TMPDIR.
            try Data(fm.temporaryDirectory.path.utf8).write(to: world.appendingPathComponent("temporary-root"))
            func directory(_ name: String) throws -> URL {
                let url = profile.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: url, withIntermediateDirectories: true)
                return url
            }
            let paths = Paths(root: try directory("home"))
            switch CommandLine.arguments.dropFirst().first {
            case "--seed":
                try await seed(paths)
            case "--relaunch":
                try await relaunch(paths, calls: world.appendingPathComponent("calls.log"))
                try await DirectoryDesktopChecks.run(directory("desktop"))
                try await DirectoryEdgeChecks.run(directory("edges"))
                print("PASS", OddotEdition.bundleID, "chat working directory checks")
            default: throw Failure.check("test phase")
            }
        } catch {
            print("FAIL", OddotEdition.bundleID, error)
            exit(1)
        }
    }

    struct Paths {
        let root: URL
        var desk: URL { root.appendingPathComponent("desktop") }
        var workspace: URL { root.appendingPathComponent("Workspace") }
        // Deliberately indistinguishable leaf names, spaces and non-ASCII parents.
        var a: URL { root.appendingPathComponent("A 项目/same") }
        var b: URL { root.appendingPathComponent("B 项目/same") }
        var changed: URL { root.appendingPathComponent("C 项目/same") }
        var unsent: URL { root.appendingPathComponent("D 项目/same") }
    }

    static func submit(_ app: OddotStore) {
        let route = OddotEdition.isDeepSeek ? DeepSeekHarness.Config(baseURL: "https://mock.invalid",
            apiKey: "fixture", model: "probe", tunedPrompt: true, source: "isolated-test") : nil
        app.send(records: [], route: route, mainChat: true)
    }

    static func start(_ app: OddotStore, _ token: String) throws -> UUID {
        app.draft = token
        submit(app)
        guard let id = app.chatID, app.isChatPending(id), app.draft.isEmpty else {
            throw Failure.check("did not start \(token) \(app.chatInput.error ?? "")")
        }
        return id
    }

    static func waitForTurn(_ app: OddotStore, _ chat: UUID) async throws {
        for _ in 0..<1000 where app.isChatPending(chat) { try await Task.sleep(for: .milliseconds(20)) }
        try check(!app.isChatPending(chat) && !app.storageProblem, "turn timeout or failed save")
    }

    static func send(_ app: OddotStore, _ token: String, in folder: URL?) async throws {
        let chat = try start(app, token)
        try await finish(app, chat, token, in: folder)
    }

    static func finish(_ app: OddotStore, _ chat: UUID, _ token: String, in folder: URL?) async throws {
        try await waitForTurn(app, chat)
        guard let log = app.desk.chats.first(where: { $0.id == chat }),
              let question = log.entries.dropLast().last, question.user, question.text == token,
              let answer = log.entries.last, !answer.user, answer.failure == nil,
              answer.provider == (OddotEdition.isDeepSeek ? "deepseek" : "codex") else {
            throw Failure.check("turn failed or completed in the wrong chat: \(token)")
        }
        guard let folder else {
            try check(answer.text == token + " restricted", "isolated read-only turn \(token)")
            return
        }
        let marker = folder.appendingPathComponent(token + ".marker")
        let cwd = try String(contentsOf: marker, encoding: .utf8)
        try check(URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path,
                  "actual child cwd \(token)")
        try check(answer.text == token + " [report](./report.csv)"
            && log.workingDirectory?.resolve()?.path == folder.path
            && question.workingDirectory?.resolve()?.path == folder.path
            && answer.workingDirectory?.resolve()?.path == folder.path, "saved turn roots \(token)")
    }

    static func active(_ app: OddotStore, _ expected: URL, _ reason: String) throws {
        try check(app.chatInput.folder?.path == expected.path
            && app.directoryForChat(app.chatID)?.path == expected.path, reason)
    }

    static func report(_ app: OddotStore, _ entry: Entry, in folder: URL, content: String) throws {
        guard let root = app.transcriptFolder(for: entry), root.path == folder.path,
              let file = TranscriptFile.candidates(in: entry.text).first,
              let resolved = file.resolve(in: root) else { throw Failure.check("missing report for \(content)") }
        try check(try String(contentsOf: resolved, encoding: .utf8) == content, "crossed relative file \(content)")
    }

    static func seed(_ p: Paths) async throws {
        for (folder, label) in [(p.a,"A"), (p.b,"B"), (p.changed,"C"), (p.unsent,"D")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(label.utf8).write(to: folder.appendingPathComponent("report.csv"))
        }
        // An actual pre-feature desk on disk. No directory field on either record type.
        try fm.createDirectory(at: p.desk, withIntermediateDirectories: true)
        let old = Entry(user: false, text: "old [report](./report.csv)", scope: "full")
        let legacy = ChatLog(entries: [old], customTitle: "legacy")
        let bytes = try JSONEncoder().encode(PersonalDesk(chats: [legacy]))
        try check(!String(decoding: bytes, as: UTF8.self).contains("workingDirectory"), "legacy fixture")
        try bytes.write(to: p.desk.appendingPathComponent("desk-v1.json"))
        let app = OddotStore(dataFolder: p.desk)
        try check(app.defaultChatDirectory.path == p.workspace.path && app.chatID == nil, "fresh default")
        try active(app, p.workspace, "initial composer")
        try check(app.selectChatDirectory(p.a), "select A before the first message")
        let a = try start(app, "DIR_FIRST_A")
        try check(!app.selectChatDirectory(p.b), "cannot redirect a submitted turn")
        app.draft = "/folder"
        try check(!app.enqueueHome(mainChat: true) && app.draft == "/folder" && app.upNext.isEmpty,
                  "busy folder command must not be sent to a model")
        app.draft = ""
        app.openChat(nil, restoring: false)
        try active(app, p.workspace, "new chat inherits nothing from A")
        try check(app.selectChatDirectory(p.b), "select B")
        let b = try start(app, "DIR_FIRST_B")
        try check(a != b && app.isChatPending(a), "independent concurrent turns")
        // A's asynchronous launch and completion both happen while B is selected.
        try await finish(app, a, "DIR_FIRST_A", in: p.a)
        try await finish(app, b, "DIR_FIRST_B", in: p.b)
        try active(app, p.b, "background completion must not move B")
        app.openChat(a)
        try active(app, p.a, "A → B → A with no draft")
        try await send(app, "DIR_RETURN_A", in: p.a)
        try check(app.selectChatDirectory(p.changed), "change A in place")
        app.draft = "unsent A"
        app.chatInput.files = [p.a.appendingPathComponent("report.csv")]
        app.openChat(b)
        try active(app, p.b, "unsent A must not move B")
        try check(app.draft.isEmpty && app.chatInput.files.isEmpty, "draft separation")
        try check(app.selectChatDirectory(p.unsent), "B selection without typing or sending")
        app.openChat(a)
        try active(app, p.changed, "A changed without sending")
        try check(app.draft == "unsent A" && app.chatInput.files == [p.a.appendingPathComponent("report.csv")],
                  "A draft and file restored")
        app.chatInput.removeFiles()
        try await send(app, "DIR_CHANGED_A", in: p.changed)

        app.openChat(legacy.id)
        try active(app, p.workspace, "legacy chat after changed A")
        let external = TranscriptFile(path:p.b.appendingPathComponent("report.csv").path, location:"")
        let legacyAccess = app.fileAccess(for:old, in:legacy.id)
        func canPreview() -> Bool {
            external.forClick(in:p.workspace, home:legacyAccess).regular(in:p.workspace) != nil
        }
        try check(canPreview(), "legacy full-access response opens explicitly clicked absolute file")
        for scope in [HomeAccess.selected, .memory] {
            app.homeAccess = scope
            try check(!canPreview(), "mounted link cannot outlive Home access")
            app.homeAccess = .full
            var restricted = old
            restricted.scope = scope.rawValue
            try check(app.fileAccess(for:restricted,in:legacy.id) == nil, "no retroactive access")
        }
        var peer = old
        peer.peer = WorkPeerStamp(sender:UUID(), provider:.codex, title:"test", group:nil)
        try check(app.fileAccess(for:peer,in:legacy.id) == nil &&
                  app.fileAccess(for:Entry(user:true,text:"",scope:"full"),in:legacy.id) == nil &&
                  app.fileAccess(for:old,in:nil) == nil, "no peer, user or unowned link grant")
        try check(canPreview(), "restoring full access unlocks the original reply")
        try check(app.selectChatDirectory(p.b), "legacy chat can choose its own folder")
        try check(app.transcriptFolder(for: old)?.path == p.workspace.path, "legacy transcript root")
        app.openChat(nil, restoring: false)
        try check(app.selectChatDirectory(p.a), "choose landing folder")
        app.draft = "parked landing"
        app.parkLandingDraft()
        app.openChat(b)
        try active(app, p.unsent, "B selection survives with no text")
        try check(!canPreview(), "a background chat cannot reuse a stale link action")
        print("PASS live Home link permissions, legacy replies, peer, selection, read-only and chat switch")
        app.openChat(nil, restoring: true)
        try active(app, p.a, "restored landing folder")
        try check(app.draft == "parked landing", "restored landing draft")
        app.parkLandingDraft()
        app.ask("independent new request")
        try active(app, p.workspace, "fresh requests never inherit parked attachments or paths")
        app.openChat(restoring: true)
        try active(app, p.a, "still able to recover parked draft after an independent request")
        app.openChat(nil, restoring: false)
        try active(app, p.workspace, "explicit new chat discards landing selection")
        try check(app.draft.isEmpty, "empty new chat")
        try await send(app, "DIR_DEFAULT", in: p.workspace)
        try Data("default".utf8).write(to: p.workspace.appendingPathComponent("report.csv"))
        app.openChat(a)
        let cancelled = try start(app, "DIR_CANCEL")
        app.cancel()
        try check(cancelled == a && !app.isChatPending(a), "cancel before provider launch")
        app.openChat(b)
        try active(app, p.unsent, "cancelled A must not change B")
        try check(!app.storageProblem, "persist selections")
        print("PASS concurrent Home A → B → A, real child cwd, drafts, cancellation, legacy and default")
    }

    static func relaunch(_ p: Paths, calls: URL) async throws {
        let app = OddotStore(dataFolder: p.desk)
        guard let a = app.desk.chats.first(where: { $0.entries.first?.text == "DIR_FIRST_A" }),
              let b = app.desk.chats.first(where: { $0.entries.first?.text == "DIR_FIRST_B" }),
              let legacy = app.desk.chats.first(where: { $0.customTitle == "legacy" }),
              let old = legacy.entries.first, let firstA = a.entries.first(where: { !$0.user }),
              let changedA = a.entries.last(where: { !$0.user }), let firstB = b.entries.last else {
            throw Failure.check("missing on-disk history")
        }
        try check(!fm.fileExists(atPath: p.changed.appendingPathComponent("DIR_CANCEL.marker").path), "cancelled write")
        app.openChat(b.id)
        try active(app, p.unsent, "unsent folder-only change persisted after process exit")
        try await send(app, "DIR_AFTER_RESTART_B", in: p.unsent)
        app.openChat(a.id)
        try active(app, p.changed, "relaunch A")
        try report(app, firstA, in: p.a, content: "A")
        try report(app, changedA, in: p.changed, content: "C")
        try report(app, firstB, in: p.b, content: "B")
        try report(app, old, in: p.workspace, content: "default")
        let outside = TranscriptFile(path:p.b.appendingPathComponent("report.csv").path,location:"")
        let fromA = outside.pinned(to:firstA.workingDirectory,in:p.a)
        let access = app.fileAccess(for:firstA,in:a.id)
        try check(fromA.forClick(in:p.a,home:access).regular(in:p.a)?.path == outside.path,
                  "historical absolute link after relaunch")
        try check(fromA.resolve(in:p.a) == nil && app.directoryForChat(a.id)?.path == p.changed.path,
                  "click cannot change a chat folder or a stored reference")
        app.branchChat(at: firstA.id)
        try check(app.chatID != a.id && app.activeChat?.entries.count == 2, "fork at an earlier answer")
        try active(app, p.a, "fork inherits the selected turn's original folder")
        try check(app.selectChatDirectory(p.unsent), "independent fork folder")
        app.openChat(a.id)
        try active(app, p.changed, "fork did not redirect original chat")
        app.openChat(legacy.id)
        try active(app, p.b, "legacy chat new selection persisted")
        try report(app, old, in: p.workspace, content: "default")
        print("PASS separate-process relaunch, folder-only changes and same-name transcript files")

        if OddotEdition.isDeepSeek {
            // The queue uses the selected profile. ODDOT_MEMORY_TEST uses a process-only vault.
            var profile = DeepSeekPreset.custom.profile()
            profile.name = "Fixture"
            profile.baseURL = "https://mock.invalid"
            profile.wireFormat = .anthropicMessages
            profile.model = "probe"
            _ = try DeepSeekProviderStore.shared.save(profile, apiKey: "sk-directory-test-only", activate: true)
        }
        defer { DeepSeekProviderStore.profileDefaults.removePersistentDomain(forName: DeepSeekProviderStore.isolatedDomain) }
        let offline = p.root.appendingPathComponent("offline")
        try fm.moveItem(at: p.b, to: offline)
        app.refreshChatDirectory()
        try check(app.chatInput.folder == nil, "offline project should not redirect")
        for (access, token) in [(HomeAccess.memory, "DIR_MEMORY"), (.selected, "DIR_SELECTED")] {
            app.homeAccess = access
            let chat = try start(app, token)
            app.draft = token + "_NEXT"
            try check(app.enqueueHome(mainChat: true) && app.upNext.count == 1, "offline restricted queue")
            try await finish(app, chat, token + "_NEXT", in: nil)
            try check(app.upNext.isEmpty && app.activeChat?.entries.dropLast(2).last?.text == token + " restricted",
                      "restricted queue should run both turns in order")
            try check(!fm.fileExists(atPath: p.b.path), "read-only turn recreated a missing project")
        }
        app.homeAccess = .full
        app.draft = "DIR_OFFLINE_FULL"
        submit(app)
        try check(!app.currentChatBusy && app.draft == "DIR_OFFLINE_FULL", "full access must still fail closed")
        try fm.moveItem(at: offline, to: p.b)
        app.refreshChatDirectory()
        try active(app, p.b, "read-only turns preserve the full-access folder")
        try await send(app, "DIR_RESTORED", in: p.b)
        print("PASS read-only and selected-only temporary cwd and provider controls")

        app.openChat(a.id)
        let file = p.b.appendingPathComponent("report.csv")
        guard let cached = TranscriptFile.candidates(in: changedA.text).first?.pinned(to: changedA.workingDirectory, in: p.changed)
        else { throw Failure.check("missing mounted history file") }
        try check(cached.regular(in: p.changed) != nil, "mounted preview initially usable")
        let before = try Data(contentsOf: calls)
        // Change the filesystem between the synchronous submit and the provider Task.
        let submitted = try start(app, "DIR_RACE")
        if OddotEdition.isCodex {
            app.draft = "DIR_QUEUED"
            try check(app.enqueueHome(mainChat: true), "queue an original-project follow-up")
        }
        let moved = p.root.appendingPathComponent("moved")
        try fm.moveItem(at: p.changed, to: moved)
        try fm.createDirectory(at: p.changed, withIntermediateDirectories: false)
        try await waitForTurn(app, submitted)
        try check(try Data(contentsOf: calls) == before, "late substitution reached a provider")
        try fm.removeItem(at: p.changed)
        app.draft = "DIR_BLOCKED"
        app.chatInput.files = [file]
        try check(!app.selectChatDirectory(file) && !app.selectChatDirectory(URL(string: "https://mock.invalid")!),
                  "reject a regular file and a non-file URL")
        try check(app.activeChat?.workingDirectory == a.workingDirectory, "rejected choice preserves identity")
        let count = app.activeChat?.entries.count
        func blocked(_ reason: String) throws {
            try check(app.directoryForChat(a.id) == nil && app.transcriptFolder(for: changedA) == nil, reason)
            submit(app)
            try check(!app.isChatPending(a.id) && app.activeChat?.entries.count == count
                && app.draft == "DIR_BLOCKED" && app.chatInput.files == [file], "retain draft and file: \(reason)")
            try check(try Data(contentsOf: calls) == before, "unexpected provider launch: \(reason)")
        }
        try blocked("moved directory")
        try check(!fm.fileExists(atPath: p.changed.path), "must not recreate a missing selection")
        try fm.createSymbolicLink(at: p.changed, withDestinationURL: p.b)
        try blocked("symlink at old path")
        try fm.removeItem(at: p.changed)
        try fm.createDirectory(at: p.changed, withIntermediateDirectories: false)
        try blocked("different directory at old path")
        try Data("unrelated".utf8).write(to: p.changed.appendingPathComponent("report.csv"))
        try check(cached.regular(in: p.changed) == nil, "stale preview accepted a same-name file in a replacement project")
        try check(app.selectChatDirectory(p.changed), "explicit reselection repairs the current chat")
        try check(app.transcriptFolder(for: changedA) == nil, "reselection must not rewrite old message roots")
        app.chatInput.removeFiles()
        if OddotEdition.isCodex {
            app.draft = ""
            app.drainHome(a.id)
            guard !app.isChatPending(a.id), let queued = app.upNext.first, queued.text == "DIR_QUEUED" else {
                throw Failure.check("queued text redirected to a different directory at the same path")
            }
            app.dequeueHome(queued)
        }
        try await send(app, "DIR_RESELECT", in: p.changed)
        try report(app, firstA, in: p.a, content: "A")
        print("PASS missing, symlink and replacement fail closed, explicit recovery leaves history intact")
    }
}
