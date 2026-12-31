import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

/// The desktop only coordinates. The old executable independently authenticates
/// and stages the package, then waits for an explicit handoff and the old PID.
@MainActor final class AppUpdater: ObservableObject {
    enum State { case idle, checking, current, available, downloading, waiting, installing, failed }
    static let shared = AppUpdater()
    static let interval: TimeInterval = 4 * 3600
    private static let preference = "oddot.update.automatic.v1"
    private static let blocked = "oddot.update.failedBuild.v1"
    @Published private(set) var state: State = .idle
    @Published private(set) var offer: ReleaseOffer?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var detail: String?
    @Published private(set) var locationIssue: UpdateLocation.Issue?
    @Published private(set) var fraction = 0.0
    private var checkAfter = Date.distantPast
    private var failures = 0
    private var resumingUpdate = false
    static func retryDelay(_ failures: Int) -> TimeInterval {
        switch failures {
        case 1: return 300
        case 2: return 900
        case 3: return 3600
        default: return interval
        }
    }
    static func autoInstall(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: preference) == nil || defaults.bool(forKey: preference)
    }
    @Published var automatic = AppUpdater.autoInstall(.standard) {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Self.preference)
            if automatic, locationIssue == nil, state == .available, offer?.build != UserDefaults.standard.integer(forKey: Self.blocked) {
                download(automatic: true)
            }
        }
    }
    private weak var app: OddotStore?
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?

    static func runIfRequested() {
        let args = CommandLine.arguments
        // Build 1–3 helpers exec the new binary directly. The previous
        // process still belongs to the swapped-out bundle, so never run
        // EventKit or accessibility probes in that process tree.
        if args.count == 3, args[1] == "--oddot-update-resume",
           let ticket = UUID(uuidString: args[2]), getppid() != 1,
           ProcessInfo.processInfo.environment["ODDOT_WORKSPACE_TICKET"] != ticket.uuidString {
            UpdateInstall.resumeFromLegacyHelper(ticket: ticket)
        }
        let personal = args.dropFirst().first == "--install-personal"
        guard personal || args.dropFirst().first == "--install-update" else { return }
        guard fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1) == 0 else { exit(64) }
        do {
            guard args.count == 6, let ticket = UUID(uuidString: args[2]),
                let cacheID = UUID(uuidString: args[3]), let build = Int(args[4]), build > 0,
                UpdateLocation.running.path == UpdateInstall.target.path,
                let parent = NSRunningApplication(processIdentifier: getppid()),
                parent.bundleURL?.standardizedFileURL.path == UpdateInstall.target.path,
                parent.bundleIdentifier == ReleaseFeed.bundleID
            else { exit(64) }
            let install = UpdateInstall(ticket: ticket, cacheID: cacheID, build: build,
                applications: personal ? UpdateLocation.personal : UpdateInstall.applications, relocating: personal)
            try install.run(parent: parent.processIdentifier, expectedHash: args[5])
            exit(0)
        } catch {
            let issue = UpdateInstall.issue(for: error)
            try? FileHandle.standardOutput.write(contentsOf: Data([issue.rawValue]))
            exit(1)
        }
    }

    func start(app: OddotStore) {
        guard timer == nil else { return }
        self.app = app
        #if !ODDOT_PREVIEW && !ODDOT_MEMORY_TEST
            if CommandLine.arguments.dropFirst().first == "--oddot-update-resume" {
                do { try resume(app); resumingUpdate = true } catch {
                    // Do not acknowledge an incomplete startup. The helper will
                    // restore the previous signed bundle and the same snapshot.
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                    return
                }
            }
            check()
            timer = Task { [weak self] in
                while !Task.isCancelled {
                    // Compare wall time again after system sleep. No request before the deadline.
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    guard let self else { return }
                    if Date() >= self.checkAfter { self.check() }
                }
            }
        #endif
    }

    static func checkFailure(_ error:Error, english:Bool) -> String {
        func t(_ zh:String,_ en:String) -> String {english ? en:zh}
        let reason:String
        switch error {
        case ReleaseFeed.ResponseIssue.http(let status):
            reason = t("更新服务器返回 HTTP \(status)。","The update server returned HTTP \(status).")
        case ReleaseFeed.ResponseIssue.unexpectedResponse:
            reason = t("更新服务器的响应格式不符合要求。","The update server returned an unexpected response.")
        case ReleaseFeed.Failure.archiveNotReady:
            reason = t("更新清单已到达，安装包暂未就绪。", "The release is listed but its package is not ready yet.")
        case ReleaseFeed.Failure.digestMismatch:
            reason = t("下载的安装包校验失败，已停止安装。", "The downloaded package failed verification.")
        case ReleaseFeed.Failure.invalidSource:
            reason = t("更新地址无效。","The update address is invalid.")
        case ReleaseFeed.Failure.badSignature, ReleaseFeed.Failure.invalidManifest, ReleaseFeed.Failure.sizeLimit:
            reason = t("更新清单未通过校验，已停止本次更新。","The update manifest failed verification. No update was applied.")
        case ReleaseFeed.Failure.invalidApp:
            reason = t("无法确认当前应用的版本或更新密钥。请检查应用是否完整。", "The installed version or its update key is invalid. Check the installed copy.")
        case ReleaseFeed.Failure.invalidFile:
            reason = t("无法读取更新文件，请检查文件权限和剩余空间。", "Cannot read an update file. Check file permissions and available space.")
        case let e as URLError:
            switch e.code {
            case .timedOut: reason = t("连接更新服务器超时。","The update server timed out.")
            case .notConnectedToInternet, .networkConnectionLost: reason = t("网络已断开，请检查连接。","The network is offline or disconnected.")
            case .cannotFindHost, .dnsLookupFailed: reason = t("无法解析更新服务器地址。","Cannot resolve the update server address.")
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                reason = t("无法验证更新服务器的安全连接。","Cannot verify the secure connection to the update server.")
            default: reason = t("连接更新服务器失败（\(e.code.rawValue)）。","Cannot reach the update server (\(e.code.rawValue)).")
            }
        default: reason = t("未能完整读取更新清单。","Could not read the complete update manifest.")
        }
        return reason + t(" 奇异点将自动重试。"," Oddot will retry automatically.")
    }

    func check() {
        guard operation == nil, let app else { return }
        state = .checking
        locationIssue = nil
        detail = nil
        offer = nil
        operation = Task {
            do {
                let target = UpdateLocation.running
                do { try UpdateLocation.check(target) }
                catch let issue as UpdateLocation.Issue { locationIssue = issue }
                let skipRecovery = resumingUpdate
                resumingUpdate = false
                if !skipRecovery, locationIssue == nil, !app.storageProblem, app.assistantLibrary?.error == false {
                    let home = app.home
                    do {
                        try await Task.detached(priority: .utility) {
                            try UpdateInstall.recover(target: target, cache: ReleaseFeed.cache, home: home)
                        }.value
                    } catch UpdateInstall.Failure.busy { throw UpdateLocation.Issue.occupied }
                      catch { throw UpdateLocation.Issue.incomplete }
                }
                let available = try await ReleaseFeed.check()
                lastChecked = Date()
                if available == nil || !automatic { failures = 0 }
                checkAfter = Date().addingTimeInterval(Self.interval)
                offer = available
                state = available == nil ? .current : .available
                operation = nil
                if let locationIssue {
                    detail = locationIssue.message(english: app.english)
                } else if let available, available.build == UserDefaults.standard.integer(forKey: Self.blocked) {
                    detail = app.t(
                        "此版本上次启动失败。已恢复旧版，可手动重试。", "The previous version was restored. Retry this build manually.")
                } else if automatic && available != nil {
                    download(automatic: true)
                }
            } catch {
                operation = nil
                state = .failed
                failures = min(4, failures + 1)
                checkAfter = Date().addingTimeInterval(Self.retryDelay(failures))
                lastChecked = Date()
                if let issue = error as? UpdateLocation.Issue { locationIssue = issue }
                detail = locationIssue?.message(english: app.english) ?? Self.checkFailure(error,english:app.english)
            }
        }
    }

    func download() { download(automatic: false) }

    func installInHome() {
        guard locationIssue?.canInstallInHome == true else { return }
        download(automatic: false, personal: true)
    }

    func revealInstallation() {
        let existing = UpdateLocation.personal.appendingPathComponent(UpdateLocation.personalName)
        NSWorkspace.shared.activateFileViewerSelecting([locationIssue == .alreadyInstalled ? existing : UpdateLocation.running])
    }

    private func download(automatic requestedAutomatically: Bool, personal: Bool = false) {
        guard let app, operation == nil, offer != nil || (personal && !requestedAutomatically) else { return }
        let offer = self.offer
        fraction = 0
        state = offer == nil ? .installing : .downloading
        detail = nil
        locationIssue = nil
        operation = Task { [self] in
            defer { operation = nil }
            do {
                let identity = try ReleaseFeed.identity(UpdateLocation.running)
                let required = Int64(offer?.bytes ?? 0) * 2 + 64 * 1024 * 1024
                if personal {
                    _ = try UpdateLocation.destination(in: UpdateLocation.personal, create: true)
                    try UpdateLocation.checkSpace(UpdateLocation.personal, required)
                    try FileManager.default.createDirectory(at: ReleaseFeed.cache, withIntermediateDirectories: true,
                                                            attributes: [.posixPermissions: 0o700])
                } else {
                    try UpdateLocation.check(UpdateInstall.target, requiredBytes: required)
                }
                let zip: URL?
                if let offer {
                    zip = try await ReleaseFeed.download(offer, progress: { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.state == .downloading, self.offer?.build == offer.build else { return }
                            self.fraction = max(self.fraction, value)
                        }
                    })
                } else { zip = nil }
                fraction = 1
                failures = 0
                let id = zip.flatMap { UUID(uuidString: $0.deletingLastPathComponent().lastPathComponent) } ?? UUID()
                let install = UpdateInstall(ticket: UUID(), cacheID: id, build: offer?.build ?? identity.build,
                    applications: personal ? UpdateLocation.personal : UpdateInstall.applications, relocating: personal)
                guard zip == nil || zip?.path == install.archive.path else { throw UpdateInstall.Failure.invalid }
                let lease = try zip.map { _ in try ReleaseFeed.leaseCache(install.folder) }
                defer { try? lease?.close(); if lease != nil { install.discardCache() } }

                // Verify and unpack while the desktop continues to service work.
                // Only the final handoff needs a restart-safe snapshot.
                if requestedAutomatically && !automatic { throw CancellationError() }
                let child = Process()
                let input = Pipe()
                let output = Pipe()
                guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0
                else { throw UpdateLocation.Issue.installer }
                child.executableURL = UpdateInstall.executable(UpdateLocation.running)
                child.arguments = [
                    personal ? "--install-personal" : "--install-update", install.ticket.uuidString,
                    id.uuidString, String(install.build), offer?.sha256 ?? "copy",
                ]
                child.standardInput = input
                child.standardOutput = output
                child.standardError = FileHandle.nullDevice
                do { try child.run() } catch { throw UpdateLocation.Issue.installer }
                defer {
                    // EOF cancels a staged install. A slow verifier can still
                    // unwind its own private directory after the deadline.
                    try? input.fileHandleForWriting.close()
                    try? output.fileHandleForReading.close()
                }
                let ready = try await Task.detached {
                    let handle = output.fileHandleForReading
                    var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                    guard poll(&descriptor, 1, 120_000) > 0 else { throw UpdateLocation.Issue.installer }
                    return try handle.read(upToCount: 1)?.first
                }.value
                guard ready == 1, child.isRunning else {
                    throw ready.flatMap(UpdateLocation.Issue.init(rawValue:)) ?? .installer
                }
                defer { MediaQueueRuntime.shared.releaseUpdateHold() }
                var refreshed = ContinuousClock.now
                while true {
                    try await waitForIdle(app, automatic: requestedAutomatically, helper: child)
                    await WorkGroupBoards.flush()
                    WorkHistory.shared.flush()
                    try await waitForIdle(app, automatic: requestedAutomatically, helper: child)
                    // A newly started job may have delayed either idle check.
                    guard let offer, ContinuousClock.now - refreshed >= .seconds(300) else { break }
                    guard try await ReleaseFeed.check() == offer else { throw ReleaseFeed.Failure.archiveNotReady }
                    refreshed = .now
                }
                try Task.checkCancellation()
                guard child.isRunning else { throw UpdateLocation.Issue.installer }
                guard !UpdateLocation.occupied(install.current, excluding: [getpid(), child.processIdentifier]) else {
                    throw UpdateLocation.Issue.occupied
                }
                // No suspension between the final check, capture and quit.
                state = .installing
                let snapshot = try UpdateHandoff.capture(app, work: .shared, ticket: install.ticket, build: install.build)
                defer { try? FileManager.default.removeItem(at: snapshot) }
                try input.fileHandleForWriting.write(contentsOf: Data((install.ticket.uuidString + "\n").utf8))
                NSApp.terminate(nil)
                while child.isRunning { try await Task.sleep(for: .milliseconds(250)) }
                throw UpdateInstall.Failure.busy
            } catch where error is CancellationError || Task.isCancelled {
                state = offer == nil ? .current : .available
                if personal {
                    do { try UpdateLocation.check(UpdateLocation.running) }
                    catch let issue as UpdateLocation.Issue { locationIssue = issue }
                    catch { locationIssue = .permissions }
                }
                detail = locationIssue?.message(english: app.english)
            } catch {
                if let issue = error as? UpdateLocation.Issue {
                    locationIssue = issue
                    detail = issue.message(english: app.english)
                } else if error is URLError || error is ReleaseFeed.ResponseIssue || error is ReleaseFeed.Failure {
                    detail = Self.checkFailure(error, english: app.english)
                } else {
                    detail = UpdateInstall.issue(for: error).message(english: app.english)
                }
                if (state == .downloading || state == .waiting), requestedAutomatically, locationIssue == nil {
                    failures = min(4, failures + 1)
                    checkAfter = Date().addingTimeInterval(Self.retryDelay(failures))
                }
                state = .failed
            }
        }
    }

    func cancelPendingInstall() {
        guard state == .waiting else { return }
        operation?.cancel()
    }

    func closeForUpdate() {
        guard let app, state == .waiting else { return }
        detail = waitingReason(app)
    }

    func waitForIdle(_ app: OddotStore, automatic requested: Bool, helper: Process? = nil) async throws {
        var ready = false
        defer { if !ready { MediaQueueRuntime.shared.releaseUpdateHold() } }
        while true {
            try Task.checkCancellation()
            if helper?.isRunning == false { throw UpdateLocation.Issue.installer }
            if requested && !automatic { throw CancellationError() }
            guard let reason = waitingReason(app, preparingUpdate: true) else {
                ready = true
                detail = nil
                return
            }
            if state != .waiting { state = .waiting }
            if detail != reason { detail = reason }
            try await Task.sleep(for: .seconds(2))
        }
    }

    static func hasDraft(_ app: OddotStore) -> Bool {
        !app.draft.isEmpty || !app.followUps.isEmpty || app.chatInput.unsettled || !app.inputDrafts.isEmpty
            || app.hasParkedLandingDraft || !app.workDraft.isEmpty || app.planner.hasUnsentEdits
            || app.editTodo != nil || app.workApproval != nil || app.loadedMemoryChat?.hasDraft == true
    }

    func waitingReason(_ app: OddotStore, preparingUpdate: Bool = false) -> String? {
        if let reason = otherWaitingReason(app) {
            if preparingUpdate { MediaQueueRuntime.shared.releaseUpdateHold() }
            return reason
        }
        guard MediaQueueRuntime.shared.hasInFlightWork else { return nil }
        if preparingUpdate { MediaQueueRuntime.shared.yieldBetweenJobsForUpdate() }
        return app.t("等待当前媒体处理完成。", "Waiting for the current media job to finish.")
    }

    private func otherWaitingReason(_ app: OddotStore) -> String? {
        if app.storageProblem || app.assistantLibrary?.error == true {
            return app.t("请先解决本地存储错误。", "Resolve the local storage error first.")
        }
        let windows = NSApp?.windows ?? []
        if Self.hasDraft(app) || windows.contains(where: { window in
            guard window.isVisible, let editor = window.firstResponder as? NSTextView else { return false }
            return editor.isEditable && (!editor.string.isEmpty || editor.hasMarkedText())
        }) {
            return app.t("请先保存或发送正在编辑的内容。", "Save or send your unfinished edits first.")
        }
        if app.showSettings || app.showLogin || app.showSearch || app.editSidebar || NSApp?.modalWindow != nil
            || windows.contains(where: { $0.attachedSheet != nil || ($0.isVisible && $0.isSheet) })
        {
            return app.t("请关闭设置和对话框，空闲后会自动安装。", "Close settings and dialogs. Installation will resume automatically.")
        }
        if app.pending != nil || app.voice.active || app.voice.turnChatID != nil || app.voice.finishingInChat
            || app.voice.workCallbacks.hasPending || app.loadedMemoryChat?.busy == true {
            return app.t("等待当前对话或语音结束。", "Waiting for chats or voice calls to finish.")
        }
        if MobileGateway.shared.hasInFlightWork {
            return app.t("等待手机端请求或语音结束。", "Waiting for mobile requests or voice calls to finish.")
        }
        // Include background tabs and Home collaborators, but not merely connected
        // SSH hosts, dormant schedules, or recoverable dispatch receipts.
        if WorkTabs.shared.participants.contains(where: \.blocksApplicationUpdate) {
            return app.t("请等待 Work 任务结束，保存草稿并关闭运行中的终端。",
                         "Wait for Work tasks, save drafts and close active terminals.")
        }
        if app.firstRunning || app.memoryReadOnly || app.assistantLibrary?.dreamWriting == true
            || DreamRuntime.shared.busy || !BriefingStore.shared.running.isEmpty {
            return app.t("等待记忆整理或复盘完成。", "Waiting for Dreaming or review to finish.")
        }
        if app.planner.hasInFlightWork || app.taskSyncPending || app.syncingTasks {
            return app.t("等待待办同步或定时任务完成。", "Waiting for to-do sync or scheduled tasks to finish.")
        }
        let hub = ConnectorHub.shared
        if !SourceRefresh.shared.active.isEmpty || hub.refreshing || hub.busyID != nil
            || DreamSync.shared.active || RecordingSync.shared.busy || AdditionalRefresh.shared.active
            || !OpenConnectorRefresh.shared.active.isEmpty || OpenConnectorDeepLink.shared.downloading
            || OpenConnectorCatalogCache.shared.stagingID != nil {
            return app.t("等待连接器下载或同步完成。", "Waiting for connector downloads or sync to finish.")
        }
        if hub.mediaBridge.busy != nil || VoiceSettings.shared.installing {
            return app.t("等待媒体处理或语音资源安装完成。", "Waiting for media processing or voice downloads to finish.")
        }
        return nil
    }

    private func resume(_ app: OddotStore) throws {
        let args = CommandLine.arguments
        guard args.count == 3, let ticket = UUID(uuidString: args[2]),
            UpdateLocation.running.path == UpdateInstall.target.path,
            !app.storageProblem, app.assistantLibrary?.error == false
        else { throw UpdateInstall.Failure.invalid }
        let build = try UpdateHandoff.restore(app, work: .shared, ticket: ticket)
        let actual = try ReleaseFeed.identity(UpdateInstall.target).build
        UserDefaults.standard.set(actual == build ? 0 : build, forKey: Self.blocked)
        let fallback = ProcessInfo.processInfo.environment["ODDOT_PERSONAL_ROLLBACK"] == ticket.uuidString
        let marker = UpdateInstall.acknowledgement(under: fallback ? UpdateLocation.personal : UpdateInstall.applications,
                                                   ticket: ticket, pid: getpid())
        try UpdateInstall.writePrivate(Data(ticket.uuidString.utf8), to: marker)
        OddotStyleIconManager.apply(OddotStyle.stored, persistSystemIcon: true)
        WorkTabs.shared.resumeAfterApplicationUpdate()
    }
}

/// One-use, bounded state handoff. Application data, original sources, connector
/// configurations and credentials are never part of the replaceable bundle.
struct UpdateHandoff: Codable {
    let ticket: UUID
    let build: Int
    let section: String
    let mode: String
    let chat: UUID?
    let chosen: [UUID]
    let work: WorkSession.UpdateSnapshot
    var dreamDay: Date? = nil
    var homeModelChoices: [UUID: ConversationConfiguration]? = nil

    static func url(_ home: URL, _ ticket: UUID) -> URL {
        home.appendingPathComponent("update-" + ticket.uuidString + ".json")
    }

    @MainActor static func capture(_ app: OddotStore, work: WorkSession, ticket: UUID, build: Int) throws -> URL {
        guard !AppUpdater.hasDraft(app), !app.storageProblem, app.pending == nil, !app.voice.active,
              !app.voice.finishingInChat, !app.voice.workCallbacks.hasPending, app.loadedMemoryChat?.busy != true
        else {
            throw UpdateInstall.Failure.busy
        }
        let state = UpdateHandoff(
            ticket: ticket, build: build, section: app.section.rawValue,
            mode: app.mode.rawValue, chat: app.chatID, chosen: app.chosen, work: try work.updateSnapshot(),
            dreamDay: app.dreamDay, homeModelChoices: app.updateModelChoices)
        let bytes = try JSONEncoder().encode(state)
        guard bytes.count <= 128 * 1024 * 1024 else { throw UpdateInstall.Failure.busy }
        try FileManager.default.createDirectory(
            at: app.home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = url(app.home, ticket)
        try UpdateInstall.writePrivate(bytes, to: file)
        return file
    }

    @MainActor static func restore(_ app: OddotStore, work: WorkSession, ticket: UUID) throws -> Int {
        let bytes = try ReleaseFeed.read(url(app.home, ticket), limit: 128 * 1024 * 1024)
        let state = try JSONDecoder().decode(Self.self, from: bytes)
        guard state.ticket == ticket, let mode = DeskMode(rawValue: state.mode),
            let section = SectionID(rawValue: state.section)
        else { throw UpdateInstall.Failure.invalid }
        try work.resumeUpdate(state.work)
        app.section = section
        app.mode = mode
        app.dreamDay = state.dreamDay ?? app.dreamDay
        app.chatID = state.chat
        app.updateModelChoices = state.homeModelChoices
        app.chosen = state.chosen
        return state.build
    }
}

/// Installation paths are derived from two UUIDs and a signed numeric build.
/// No caller-provided file path or command is accepted by the helper.
struct UpdateInstall {
    enum Failure: Error { case invalid, busy, notReady, rollbackFailed }
    private static var installedName: String {
        let bundle = UpdateLocation.running
        return bundle.pathExtension.lowercased() == "app" ? bundle.lastPathComponent : "Oddot.app"
    }
    static var applications: URL { UpdateLocation.running.deletingLastPathComponent() }
    static var target: URL { applications.appendingPathComponent(installedName) }
    static func executable(_ app: URL) -> URL { app.appendingPathComponent("Contents/MacOS/Oddot") }
    let ticket: UUID
    let cacheID: UUID
    let build: Int
    var applications = Self.applications
    var cache = ReleaseFeed.cache
    var relocating = false
    var current: URL { applications.appendingPathComponent(relocating ? UpdateLocation.personalName : Self.installedName) }
    var source: URL { relocating ? UpdateLocation.running : current }
    var folder: URL { cache.appendingPathComponent(cacheID.uuidString) }
    var archive: URL { folder.appendingPathComponent(ReleaseFeed.archiveName(build)) }
    var stage: URL { Self.staging(under: applications, ticket: ticket) }
    var candidate: URL { stage.appendingPathComponent("Oddot.app") }

    static func staging(under base: URL, ticket: UUID) -> URL {
        base.appendingPathComponent(".oddot-update-" + ticket.uuidString)
    }
    static func acknowledgement(under base: URL, ticket: UUID, pid: pid_t) -> URL {
        staging(under: base, ticket: ticket).appendingPathComponent("ready-" + String(pid))
    }

    static func writePrivate(_ bytes: Data, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        guard try ownedDirectory(parent) else { throw Failure.invalid }
        let fd = open(url.path, O_NOFOLLOW | O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: bytes)
            try file.synchronize()
            try file.close()
        } catch {
            try? file.close()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func ownedDirectory(_ url: URL) throws -> Bool {
        var st = stat()
        return url.isFileURL && url.resolvingSymlinksInPath().path == url.path &&
            lstat(url.path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR && st.st_uid == getuid()
    }

    func discardCache() { ReleaseFeed.discardDownload(archive) }

    private static func tool(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ContinuousClock.now + .seconds(60)
        while process.isRunning {
            guard ContinuousClock.now < deadline else {
                process.terminate()
                throw UpdateLocation.Issue.installer
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard process.terminationStatus == 0 else { throw Failure.invalid }
    }

    /// Accept only the single-app ZIP dialect produced by the release publisher.
    /// Inspect central and local paths before ditto can create any filesystem entries.
    @discardableResult static func inspectZip(_ bytes: Data) throws -> Int {
        func integer(_ pos: Int, _ length: Int = 2) throws -> Int {
            guard pos >= 0, pos + length <= bytes.count else { throw Failure.invalid }
            var number = 0
            for i in (pos..<(pos + length)).reversed() { number = (number << 8) | Int(bytes[i]) }
            return number
        }
        let end = bytes.count - 22
        guard try integer(end, 4) == 0x0605_4b50, try integer(end + 4, 4) == 0, try integer(end + 20) == 0 else {
            throw Failure.invalid
        }
        let count = try integer(end + 10)
        var offset = try integer(end + 16, 4)
        let start = offset
        guard (1...20000).contains(count), try integer(end + 8) == count,
            try integer(end + 12, 4) + start == end
        else { throw Failure.invalid }
        var seen = Set<String>()
        var total = 0
        for _ in 0..<count {
            guard try integer(offset, 4) == 0x0201_4b50, try integer(offset + 8) & 1 == 0,
                [0, 8].contains(try integer(offset + 10))
            else { throw Failure.invalid }
            let length = try integer(offset + 28)
            let local = try integer(offset + 42, 4)
            let mode = try integer(offset + 40)
            let nameStart = offset + 46
            let dataStart = try local + 30 + length + integer(local + 28)
            total += try integer(offset + 24, 4)
            guard (1...1024).contains(length), nameStart + length <= end, total <= 768 * 1024 * 1024,
                try integer(local, 4) == 0x0403_4b50, try integer(local + 26) == length,
                try integer(local + 6, 4) == integer(offset + 8, 4), try dataStart + integer(offset + 20, 4) <= start,
                bytes[nameStart..<(nameStart + length)] == bytes[(local + 30)..<(local + 30 + length)],
                let name = String(data: bytes[nameStart..<(nameStart + length)], encoding: .utf8),
                name.hasPrefix("Oddot.app/"), !name.contains("\\"), !name.contains(":"),
                !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                mode & 0o170000 == (name.hasSuffix("/") ? 0o040000 : 0o100000),
                mode & 0o6000 == 0
            else { throw Failure.invalid }
            let trimmed = name.hasSuffix("/") ? String(name.dropLast()) : name
            guard
                !trimmed.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                    $0 == "." || $0 == ".." || $0.isEmpty
                }),
                seen.insert(trimmed.lowercased()).inserted
            else { throw Failure.invalid }
            offset = try nameStart + length + integer(offset + 30) + integer(offset + 32)
        }
        guard offset == end, seen.contains("oddot.app/contents/macos/oddot") else { throw Failure.invalid }
        return total
    }

    /// Re-check the sealed code and hash the binary and resource seal on both sides
    /// of the handoff. A differently re-signed bundle cannot replace the staged one.
    private static func strictSeal(_ app: URL, requireOwner: Bool = true) throws -> SHA256.Digest {
        guard try (!requireOwner || ownedDirectory(app)), FileManager.default.isExecutableFile(atPath: executable(app).path) else {
            throw Failure.invalid
        }
        try tool("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path])
        return try hashResources(app)
    }

    private static func hashResources(_ app: URL) throws -> SHA256.Digest {
        var hash = SHA256()
        for file in ["Contents/MacOS/Oddot", "Contents/_CodeSignature/CodeResources", "Contents/Info.plist"] {
            try ReleaseFeed.stream(app.appendingPathComponent(file), limit: ReleaseFeed.maxBytes) {
                hash.update(data: $0)
            }
        }
        return hash.finalize()
    }

    /// Verify the exact signed content. Never remove a Finder icon from the live
    /// app, even temporarily. Only the installed copy may have a valid ICNS fork.
    static func seal(_ app: URL) throws -> SHA256.Digest {
        guard try ownedDirectory(app) else { throw Failure.invalid }
        return try installedSeal(app)
    }

    private static func installedSeal(_ app: URL) throws -> SHA256.Digest {
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: app.path)
        guard names.contains("Icon\r") else { return try strictSeal(app, requireOwner: false) }
        guard Set(names) == ["Contents", "Icon\r"],
              OddotStyleIconManager.customIconData(at: app) != nil,
              try UpdateLocation.Identity(app.appendingPathComponent("Contents"), owner: false).inode != 0
        else { throw UpdateLocation.Issue.identity }
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        guard mkdir(root.path, 0o700) == 0 else { throw UpdateLocation.Issue.space }
        defer { try? fm.removeItem(at: root) }
        let copy = root.appendingPathComponent("Oddot.app")
        guard mkdir(copy.path, 0o700) == 0 else { throw UpdateLocation.Issue.space }
        try fm.copyItem(at: app.appendingPathComponent("Contents"), to: copy.appendingPathComponent("Contents"))
        let digest = try strictSeal(copy)
        // The on-disk bundle must match the snapshot we just verified.
        guard try hashResources(app) == digest else { throw UpdateLocation.Issue.changed }
        return digest
    }

    struct Seals {
        let old: SHA256.Digest
        let new: SHA256.Digest
        let parent, original, staging, replacement: UpdateLocation.Identity
        let userIcon: Data?
    }

    private static func preserveQuarantine(from source: URL, to target: URL) throws {
        let name = "com.apple.quarantine"
        let size = getxattr(source.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        if size < 0 && errno == ENOATTR { return }
        guard (1...65536).contains(size) else { throw UpdateLocation.Issue.permissions }
        var bytes = Data(count: size)
        let count = bytes.withUnsafeMutableBytes { getxattr(source.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        let written = count == size && bytes.withUnsafeBytes {
            setxattr(target.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) == 0
        }
        guard written else { throw UpdateLocation.Issue.permissions }
    }

    func prepare(expectedHash: String) throws -> Seals {
        let fm = FileManager.default
        typealias Issue = UpdateLocation.Issue
        if relocating {
            guard applications.path == UpdateLocation.personal.path,
                  source.path != current.path else { throw Issue.unsafe }
            _ = try UpdateLocation.destination(in: applications, create: false)
        } else {
            try UpdateLocation.check(current)
        }
        let parent = try UpdateLocation.Identity(applications, owner: false)
        let original = try UpdateLocation.Identity(source, owner: !relocating)
        guard let old = try? Self.installedSeal(source),
              let identity = try? ReleaseFeed.identity(source) else { throw Issue.identity }
        let custom = OddotStyleIconManager.hasManagedCustomIcon(at: source)
            ? nil : OddotStyleIconManager.customIconData(at: source)
        let offer: ReleaseOffer?
        if relocating && expectedHash == "copy" && build == identity.build {
            offer = nil
        } else {
            guard try Self.ownedDirectory(folder) else { throw Issue.package }
            let manifest = try ReleaseFeed.read(folder.appendingPathComponent("manifest.json"), limit: ReleaseFeed.maxManifest)
            guard let verified = try ReleaseFeed.verify(manifest: manifest, installedApp: source),
                  verified.build == build, verified.sha256 == expectedHash else { throw Issue.package }
            try ReleaseFeed.verifyArchive(archive, offer: verified)
            offer = verified
        }
        try UpdateLocation.checkSpace(applications, Int64(offer?.bytes ?? 0) + 64 * 1024 * 1024)
        guard mkdir(stage.path, 0o700) == 0 else { throw Issue.permissions }
        let staging = try UpdateLocation.Identity(stage, privateOnly: true)
        do {
            if let offer {
                let zip = stage.appendingPathComponent("release.zip")
                try fm.copyItem(at: archive, to: zip)
                try ReleaseFeed.verifyArchive(zip, offer: offer)
                let expanded = try Self.inspectZip(Data(contentsOf: zip, options: .mappedIfSafe))
                try UpdateLocation.checkSpace(applications, Int64(expanded) + 32 * 1024 * 1024)
                try Self.tool("/usr/bin/ditto", ["-x", "-k", "--norsrc", "--noextattr", "--noacl", zip.path, stage.path])
                try fm.removeItem(at: zip)
            } else {
                // A user-requested, offline move out of a disk image. Do not
                // delete the original, strip quarantine, or copy other siblings.
                guard mkdir(candidate.path, 0o700) == 0 else { throw Issue.permissions }
                try fm.copyItem(at: source.appendingPathComponent("Contents"), to: candidate.appendingPathComponent("Contents"))
                try Self.preserveQuarantine(from: source, to: candidate)
            }
            guard try fm.contentsOfDirectory(atPath: stage.path) == ["Oddot.app"] else { throw Issue.package }
            guard let new = try? Self.strictSeal(candidate),
                  let result = try? ReleaseFeed.identity(candidate),
                  result.build == build, result.version == (offer?.version ?? identity.version), result.key == identity.key,
                  offer != nil || old == new else { throw Issue.identity }
            _ = try ReleaseFeed.checkContinuity(current: source, candidate: candidate)
            return try Seals(old: old, new: new, parent: parent, original: original, staging: staging,
                             replacement: UpdateLocation.Identity(candidate), userIcon: custom)
        } catch {
            discardStage(staging)
            throw error
        }
    }

    @discardableResult func discardStage(_ id: UpdateLocation.Identity) -> Bool {
        guard (try? UpdateLocation.Identity(stage, privateOnly: true)) == id,
              stage.resolvingSymlinksInPath().path == stage.path,
              let names = try? FileManager.default.contentsOfDirectory(atPath: stage.path),
              names.allSatisfy({ $0 == "release.zip" || $0 == "Oddot.app" || Self.isAcknowledgement($0, at: stage, ticket: ticket) })
        else { return false }
        do { try FileManager.default.removeItem(at: stage); return true }
        catch { return false }
    }

    static func isAcknowledgement(_ name: String, at stage: URL, ticket: UUID) -> Bool {
        name.hasPrefix("ready-") && Int32(name.dropFirst(6)) != nil &&
            (try? ReleaseFeed.read(stage.appendingPathComponent(name), limit: 64)) == Data(ticket.uuidString.utf8)
    }

    /// Pin both directories across verification and exchange. No absolute
    /// destination from an untrusted client, no fallback to delete-then-copy.
    func swap(_ expected: Seals, rollingBack: Bool = false) throws {
        try UpdateLocation.checkParent(applications)
        let parent = try expected.parent.openDirectory(applications)
        defer { close(parent) }
        let staging = try expected.staging.openDirectory(stage)
        defer { close(staging) }
        let before = rollingBack ? expected.replacement : expected.original
        let after = rollingBack ? expected.original : expected.replacement
        let name = current.lastPathComponent
        func anchored() -> Bool {
            let existing = relocating && !rollingBack
                ? (try? UpdateLocation.Identity(source, owner: false)) == expected.original
                : before.matches(at: parent, name: name)
            return existing && expected.staging.matches(at: parent, name: stage.lastPathComponent) &&
                after.matches(at: staging, name: "Oddot.app")
        }
        guard anchored(),
              try Self.installedSeal(rollingBack ? current : source) == (rollingBack ? expected.new : expected.old),
              try (rollingBack ? Self.seal(candidate) : Self.strictSeal(candidate)) == (rollingBack ? expected.old : expected.new),
              try UpdateLocation.Identity(applications, owner: false) == expected.parent, anchored()
        else { throw UpdateLocation.Issue.changed }
        if !rollingBack {
            let custom = OddotStyleIconManager.hasManagedCustomIcon(at: source)
                ? nil : OddotStyleIconManager.customIconData(at: source)
            guard custom == expected.userIcon else { throw UpdateLocation.Issue.changed }
            // Only write the new icon inside our verified private stage. If
            // Finder cannot represent it, the running copy is still intact.
            if let icon = expected.userIcon {
                try OddotStyleIconManager.restoreCustomIcon(icon, at: candidate)
                guard try Self.seal(candidate) == expected.new, anchored(),
                      try UpdateLocation.Identity(applications, owner: false) == expected.parent else {
                    throw UpdateLocation.Issue.changed
                }
            }
        }
        let flags = UInt32(relocating ? RENAME_EXCL : RENAME_SWAP)
        guard renameatx_np(staging, "Oddot.app", parent, name, flags) == 0 else {
            if errno == EEXIST { throw UpdateLocation.Issue.alreadyInstalled }
            throw UpdateLocation.Issue.permissions
        }
    }

    func replace(_ expected: Seals, launch: () throws -> Bool) throws -> Bool {
        try swap(expected)
        do {
            if try launch() { return true }
        } catch Failure.notReady { throw Failure.notReady } catch { /* No successor was launched. */ }
        do {
            if relocating {
                let base = try expected.parent.openDirectory(applications)
                defer { close(base) }
                let temp = try expected.staging.openDirectory(stage)
                defer { close(temp) }
                guard expected.replacement.matches(at: base, name: current.lastPathComponent),
                      try Self.installedSeal(current) == expected.new,
                      renameatx_np(base, current.lastPathComponent, temp, "Oddot.app", UInt32(RENAME_EXCL)) == 0
                else { throw Failure.rollbackFailed }
            } else {
                try swap(expected, rollingBack: true)
            }
        } catch { throw Failure.rollbackFailed }
        return false
    }

    // Launch through macOS at the final URL, never via the executable
    // inherited from the updater. Only the PID returned by Launch Services
    // can acknowledge this particular ticket.
    private final class WorkspaceResult: @unchecked Sendable {
        let completed = DispatchSemaphore(value: 0)
        var app: NSRunningApplication?
    }

    func launch(original: Bool = false) throws -> Bool {
        let current = original ? source : self.current
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        configuration.allowsRunningApplicationSubstitution = false
        configuration.arguments = ["--oddot-update-resume", ticket.uuidString]
        var environment = ["ODDOT_WORKSPACE_TICKET": ticket.uuidString]
        if original && relocating { environment["ODDOT_PERSONAL_ROLLBACK"] = ticket.uuidString }
        configuration.environment = environment
        let result = WorkspaceResult()
        NSWorkspace.shared.openApplication(at: current, configuration: configuration) { app, _ in
            result.app = app
            result.completed.signal()
        }
        guard result.completed.wait(timeout: .now() + 15) == .success else {
            // A delayed Launch Services response does not prove launch failure.
            throw Failure.notReady
        }
        guard let child = result.app else { return false }
        let pid = child.processIdentifier
        guard pid > 0, pid != getpid(), pid != getppid(),
              child.bundleIdentifier == ReleaseFeed.bundleID,
              child.bundleURL?.standardizedFileURL.path == current.standardizedFileURL.path
        else {
            if child.isTerminated { return false }
            throw Failure.notReady
        }
        let marker = Self.acknowledgement(under: applications, ticket: ticket, pid: pid)
        let end = ContinuousClock.now + .seconds(40)
        while !child.isTerminated && kill(pid, 0) == 0 {
            if (try? ReleaseFeed.read(marker, limit: 64)) == Data(ticket.uuidString.utf8) { return true }
            if ContinuousClock.now >= end {
                child.terminate()
                for _ in 0..<50 where !child.isTerminated && kill(pid, 0) == 0 {
                    Thread.sleep(forTimeInterval: 0.1)
                }
                if !child.isTerminated && kill(pid, 0) == 0 { throw Failure.notReady }
                return false
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    // Older helpers wait for their direct child's ready file. Relay only
    // after the independent GUI has restored its snapshot and acknowledged.
    static func resumeFromLegacyHelper(ticket: UUID) -> Never {
        let parent = getppid()
        let install = Self(ticket: ticket, cacheID: UUID(), build: 0)
        let snapshot = UpdateHandoff.url(OddotEdition.appSupportURL.appendingPathComponent("desktop"), ticket)
        guard UpdateLocation.running.path == target.path,
              (try? ownedDirectory(install.stage)) == true,
              FileManager.default.fileExists(atPath: snapshot.path)
        else { exit(64) }
        do {
            guard try install.launch() else { exit(1) }
            let relay = acknowledgement(under: applications, ticket: ticket, pid: getpid())
            try writePrivate(Data(ticket.uuidString.utf8), to: relay)
            // Stay alive until the old updater has consumed the relay.
            while getppid() == parent && FileManager.default.fileExists(atPath: relay.path) {
                Thread.sleep(forTimeInterval: 0.1)
            }
            exit(0)
        } catch {
            // Do not race a potentially running successor with an old helper's
            // rollback. Its bounded timeout preserves the backup and snapshot.
            while getppid() == parent { Thread.sleep(forTimeInterval: 0.2) }
            exit(1)
        }
    }

    static func withInstallationLock<T>(for target: URL, in cache: URL, creating: Bool = false,
                                        _ perform: () throws -> T) throws -> T {
        guard try ownedDirectory(cache), try (creating || ownedDirectory(target)) else { throw Failure.invalid }
        let path = target.standardizedFileURL.resolvingSymlinksInPath().path
        let key = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        // Leave the lock file in place so waiters always lock the same inode.
        let url = cache.appendingPathComponent("install-" + key + ".lock")
        let lock = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        guard lock >= 0 else { throw Failure.invalid }
        defer { close(lock) }
        var info = stat()
        guard fstat(lock, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, info.st_mode & 0o077 == 0 else { throw Failure.invalid }
        let lockDeadline = ContinuousClock.now + .seconds(2)
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, ContinuousClock.now < lockDeadline else { throw Failure.busy }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return try perform()
    }

    static func issue(for error: Error) -> UpdateLocation.Issue {
        switch error {
        case let issue as UpdateLocation.Issue: return issue
        case Failure.busy: return .occupied
        case Failure.notReady, Failure.rollbackFailed: return .incomplete
        case ReleaseFeed.Failure.badSignature, ReleaseFeed.Failure.invalidApp: return .identity
        case CocoaError.fileWriteOutOfSpace: return .space
        case CocoaError.fileWriteNoPermission, CocoaError.fileReadNoPermission: return .permissions
        default: return .package
        }
    }

    func run(parent: pid_t, expectedHash: String) throws {
        let lease = relocating && expectedHash == "copy" ? nil : try ReleaseFeed.leaseCache(folder)
        defer { try? lease?.close(); if lease != nil { discardCache() } }
        try Self.withInstallationLock(for: current, in: cache, creating: relocating) {
            if relocating { try recoverPersonalStage() }
            try install(parent: parent, expectedHash: expectedHash)
        }
    }

    private func install(parent: pid_t, expectedHash: String) throws {
        guard !UpdateLocation.occupied(current, excluding: [parent, getpid()]) else { throw UpdateLocation.Issue.occupied }
        let sealed = try prepare(expectedHash: expectedHash)
        var preserve = false
        defer {
            if !preserve, discardStage(sealed.staging) { clearRecovery() }
        }
        try recordRecovery(sealed)
        try FileHandle.standardOutput.write(contentsOf: Data([1]))
        guard readLine() == ticket.uuidString else { throw Failure.invalid }
        let deadline = ContinuousClock.now + .seconds(45)
        while getppid() == parent {
            guard ContinuousClock.now < deadline else { throw Failure.busy }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let resume = UpdateHandoff.url(
            OddotEdition.appSupportURL.appendingPathComponent("desktop"), ticket)
        guard FileManager.default.fileExists(atPath: resume.path) else { throw Failure.invalid }
        do {
            guard !UpdateLocation.occupied(current, excluding: [getpid(), parent]) else {
                preserve = true
                throw Failure.notReady
            }
            let installed = try replace(sealed) { try launch() }
            if !installed { guard try launch(original: relocating) else { throw Failure.notReady } }
            try? FileManager.default.removeItem(at: resume)
        } catch Failure.notReady {
            // A launched process may still be alive. Retain the other bundle
            // and the snapshot for manual recovery, never start a second copy.
            preserve = true
            throw Failure.notReady
        } catch {
            preserve = true
            if (try? Self.installedSeal(source)) == sealed.old, (try? launch(original: relocating)) == true {
                try? FileManager.default.removeItem(at: resume)
                preserve = false
            }
            throw error
        }
    }
}

extension UpdateInstall {
    // No file paths come from the journal. Reconstruct a single private sibling
    // and match both exchanged inodes before disposing of any recovery copy.
    private struct Record: Codable {
        let ticket: UUID
        let folder, original, replacement, parent: UpdateLocation.Identity
        let product: String
        let relocating: Bool
        let old, new: Data
    }
    private static func recoveryFile(_ target: URL, _ cache: URL) -> URL {
        let key = SHA256.hash(data: Data(target.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return cache.appendingPathComponent("handoff-" + key + ".json")
    }

    // The destination does not exist if a helper was interrupted before
    // RENAME_EXCL. Only its original source can reclaim that abandoned stage.
    func recoverPersonalStage() throws {
        let file = Self.recoveryFile(current, cache)
        guard relocating, FileManager.default.fileExists(atPath: file.path) else { return }
        _ = try UpdateLocation.destination(in: applications, create: false)
        guard let data = try? ReleaseFeed.read(file, limit: 4096),
              let saved = try? JSONDecoder().decode(Record.self, from: data),
              saved.product == ReleaseFeed.bundleID, saved.relocating,
              try UpdateLocation.Identity(applications, owner: false) == saved.parent,
              try UpdateLocation.Identity(source, owner: false) == saved.original,
              try Data(Self.installedSeal(source)) == saved.old else { throw UpdateLocation.Issue.incomplete }
        let stage = Self.staging(under: applications, ticket: saved.ticket)
        let candidate = stage.appendingPathComponent("Oddot.app")
        var st = stat()
        if lstat(stage.path, &st) == 0 {
            guard try UpdateLocation.Identity(stage, privateOnly: true) == saved.folder,
                  try UpdateLocation.Identity(candidate) == saved.replacement,
                  try Data(Self.seal(candidate)) == saved.new,
                  !UpdateLocation.occupied(candidate, excluding: [getpid()]),
                  try FileManager.default.contentsOfDirectory(atPath: stage.path).allSatisfy({ name in
                      name == "Oddot.app" || Self.isAcknowledgement(name, at: stage, ticket: saved.ticket)
                  }) else { throw UpdateLocation.Issue.incomplete }
            try FileManager.default.removeItem(at: stage)
        } else if errno != ENOENT { throw UpdateLocation.Issue.incomplete }
        Self.clearSnapshot(home: OddotEdition.appSupportURL.appendingPathComponent("desktop"), ticket: saved.ticket)
        guard unlink(file.path) == 0 else { throw UpdateLocation.Issue.incomplete }
    }

    func recordRecovery(_ sealed: Seals) throws {
        let url = Self.recoveryFile(current, cache)
        let record = Record(ticket: ticket, folder: sealed.staging, original: sealed.original,
                            replacement: sealed.replacement, parent: sealed.parent, product: ReleaseFeed.bundleID,
                            relocating: relocating, old: Data(sealed.old), new: Data(sealed.new))
        do { try Self.writePrivate(JSONEncoder().encode(record), to: url) }
        catch { throw UpdateLocation.Issue.incomplete }
    }

    private static func clearSnapshot(home: URL, ticket: UUID) {
        let snapshot = UpdateHandoff.url(home, ticket)
        if let data = try? ReleaseFeed.read(snapshot, limit: 128 * 1024 * 1024),
           let saved = try? JSONDecoder().decode(UpdateHandoff.self, from: data), saved.ticket == ticket {
            unlink(snapshot.path)
        }
    }

    func clearRecovery() {
        let url = Self.recoveryFile(current, cache)
        guard let data = try? ReleaseFeed.read(url, limit: 4096),
              let record = try? JSONDecoder().decode(Record.self, from: data), record.ticket == ticket else { return }
        unlink(url.path)
    }

    /// Called only after a normal desktop startup with successfully opened stores.
    /// A live helper owns the lock. An unconfirmed launch never triggers a second launch.
    static func recover(target: URL, cache: URL, home: URL) throws {
        let file = recoveryFile(target, cache)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try withInstallationLock(for: target, in: cache) {
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            try UpdateLocation.check(target)
            let record = try JSONDecoder().decode(Record.self, from: ReleaseFeed.read(file, limit: 4096))
            let base = target.deletingLastPathComponent()
            let stage = staging(under: base, ticket: record.ticket)
            let backup = stage.appendingPathComponent("Oddot.app")
            guard record.product == ReleaseFeed.bundleID, try UpdateLocation.Identity(base, owner: false) == record.parent,
                  !UpdateLocation.occupied(target, excluding: [getpid()]) else { throw UpdateLocation.Issue.incomplete }
            let id = try UpdateLocation.Identity(target)
            let replaced = id == record.replacement
            guard replaced || id == record.original, try Data(seal(target)) == (replaced ? record.new : record.old)
            else { throw UpdateLocation.Issue.incomplete }
            var st = stat()
            if lstat(stage.path, &st) == 0 {
                guard try UpdateLocation.Identity(stage, privateOnly: true) == record.folder,
                      !UpdateLocation.occupied(backup, excluding: [getpid()]) else { throw UpdateLocation.Issue.incomplete }
                let files = try FileManager.default.contentsOfDirectory(atPath: stage.path)
                guard files.allSatisfy({ name in
                    name == "Oddot.app" || Self.isAcknowledgement(name, at: stage, ticket: record.ticket)
                }) else { throw UpdateLocation.Issue.incomplete }
                if !record.relocating || !replaced {
                    guard try UpdateLocation.Identity(backup) == (replaced ? record.original : record.replacement),
                          try Data(seal(backup)) == (replaced ? record.old : record.new) else { throw UpdateLocation.Issue.incomplete }
                } else if files.contains("Oddot.app") { throw UpdateLocation.Issue.incomplete }
                try FileManager.default.removeItem(at: stage)
            } else if errno != ENOENT { throw UpdateLocation.Issue.incomplete }
            clearSnapshot(home: home, ticket: record.ticket)
            unlink(file.path)
        }
    }
}
