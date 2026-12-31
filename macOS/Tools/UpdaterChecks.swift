import AppKit
import CryptoKit
import Foundation

/// This executable doubles as the synthetic successor. The real Oddot entry
/// point is omitted, so no live update feed, GUI, models or agents can start.
@main enum UpdaterChecks {
    enum Problem: Error { case failed(String) }
    static let fm = FileManager.default
    static var targetName: String { OddotEdition.isDeepSeek ? "Oddot DeepSeek.app" : "Oddot.app" }

    static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Problem.failed(message) }
    }
    static func reject(_ test: () throws -> Void) throws {
        do { try test() } catch { return }
        throw Problem.failed("invalid input accepted")
    }

    static func command(_ tool: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        try expect(process.terminationStatus == 0, tool)
    }

    // Use the same canonical path for Launch Services and the parent. The
    // normal temporary directory may be spelled /var or /private/var.
    static var fixtureBase: URL {
        URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
            .appendingPathComponent("Library/Caches").resolvingSymlinksInPath()
    }

    @MainActor static func successor() throws {
        let target = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let parent = target.deletingLastPathComponent()
        guard CommandLine.arguments.count == 3, let id = UUID(uuidString: CommandLine.arguments[2]),
            parent.path.hasPrefix(fixtureBase.path + "/OddotUpdaterTest-"),
            parent.lastPathComponent == "Applications", target.lastPathComponent == targetName,
            Bundle.main.object(forInfoDictionaryKey: "CrashFixture") as? String != "yes"
        else { exit(2) }
        // A CLI-only process exits before Launch Services can identify it.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let token = UpdateInstall.acknowledgement(under: parent, ticket: id, pid: getpid())
        try UpdateInstall.writePrivate(Data(id.uuidString.utf8), to: token)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.dropFirst().first == "--personal-fixture" {
            let home = fm.homeDirectoryForCurrentUser
            guard home.path.hasPrefix(fixtureBase.path + "/OddotUpdaterTest-"),
                  home.lastPathComponent == "isolated-home",
                  UpdateLocation.running.deletingLastPathComponent().deletingLastPathComponent() == home.deletingLastPathComponent()
            else { exit(64) }
            let personal = UpdateLocation.personal
            _ = try UpdateLocation.destination(in: personal, create: true)
            let install = UpdateInstall(ticket: UUID(), cacheID: UUID(), build: 20,
                                        applications: personal, cache: home, relocating: true)
            let sealed = try install.prepare(expectedHash: "copy")
            try expect(try !install.replace(sealed) { false }, "failed migration must restore original")
            try expect(!fm.fileExists(atPath: install.current.path), "failed copy was not retired")
            let conflict = Data("do not overwrite".utf8)
            try conflict.write(to: install.current)
            try reject { _ = try install.replace(sealed) { true } }
            try expect(try Data(contentsOf: install.current) == conflict, "overwrote existing file")
            try fm.removeItem(at: install.current)
            try expect(try install.replace(sealed) { true }, "offline install")
            try expect(try UpdateInstall.seal(install.current) == UpdateInstall.seal(install.source), "wrong copy")
            try reject { _ = try install.prepare(expectedHash: "copy") }
            print("PASS offline personal install, failure rollback, conflicting target, preserved source")
            return
        }
        if CommandLine.arguments.dropFirst().first == "--oddot-update-resume" {
            try successor()
            return
        }
        let root = fixtureBase.appendingPathComponent(
            "OddotUpdaterTest-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try handoff(root)
        let apps = root.appendingPathComponent("Applications")
        let stable = root.appendingPathComponent("stable")
        let cache = root.appendingPathComponent("cache")
        let old = apps.appendingPathComponent(targetName)
        let package = stable.appendingPathComponent("Oddot.app")
        let zip = stable.appendingPathComponent(ReleaseFeed.archiveName(21))
        let manifest = stable.appendingPathComponent("manifest.json")
        let key = Curve25519.Signing.PrivateKey()
        func bundle(_ url: URL, _ build: Int, keyData: Data, crash: Bool = false) throws {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            try fm.createDirectory(
                at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try fm.createDirectory(
                at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            let info = [
                "CFBundleVersion": "\(build)", "CFBundleIdentifier": ReleaseFeed.bundleID,
                "CFBundleShortVersionString": "0.2.\(build)", "CFBundleExecutable": "Oddot",
                "CFBundlePackageType": "APPL", "CrashFixture": crash ? "yes" : "no",
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
            try keyData.base64EncodedData().write(
                to: url.appendingPathComponent("Contents/Resources/UpdatePublicKey.txt"))
            try fm.copyItem(at: Bundle.main.executableURL!, to: UpdateInstall.executable(url))
            try command("/usr/bin/codesign", ["--force", "--sign", "-", url.path])
        }
        try bundle(old, 20, keyData: key.publicKey.rawRepresentation)
        let original = try UpdateInstall.seal(old)
        let personal = Process()
        let home = root.appendingPathComponent("isolated-home")
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        personal.executableURL = UpdateInstall.executable(old)
        personal.arguments = ["--personal-fixture"]
        personal.environment = ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "PATH": "/usr/bin:/bin"]
        try personal.run()
        personal.waitUntilExit()
        try expect(personal.terminationStatus == 0, "personal installation")

        try UpdateLocation.check(old)
        try reject { try UpdateLocation.check(old, requiredBytes: Int64.max) }
        for path in ["Desktop", "Downloads", "Documents", "Applications/工具 + 100%", "其他/工具/中文"] {
            let leaf = root.appendingPathComponent("path-fixtures").appendingPathComponent(path).appendingPathComponent("Oddot 2.app")
            try fm.createDirectory(at: leaf, withIntermediateDirectories: true)
            try UpdateLocation.check(leaf)
            let alternate = leaf.deletingLastPathComponent().appendingPathComponent("alias.app")
            try fm.createSymbolicLink(at: alternate, withDestinationURL: leaf)
            try reject { try UpdateLocation.check(alternate) }
        }
        for path in ["AppTranslocation", "Container.app", ".Trash", ".oddot-update-leftover"] {
            let leaf = root.appendingPathComponent("path-fixtures").appendingPathComponent(path).appendingPathComponent("Oddot.app")
            try fm.createDirectory(at: leaf, withIntermediateDirectories: true)
            try reject { try UpdateLocation.check(leaf) }
        }
        let folder = root.appendingPathComponent("install here")
        let destination = try UpdateLocation.destination(in: folder, create: true)
        try expect(destination.lastPathComponent == targetName, "personal name")
        try fm.createSymbolicLink(at: destination, withDestinationURL: root.appendingPathComponent("absent"))
        try reject { _ = try UpdateLocation.destination(in: folder, create: false) }
        try fm.removeItem(at: destination)
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: folder.path)
        try reject { try UpdateLocation.checkParent(folder) }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        print("PASS custom paths, special characters, unsafe mounts/parents, low space, link rejection and no overwrite")

        func transaction() async throws -> (UpdateInstall, String) {
            if fm.fileExists(atPath: zip.path) { try fm.removeItem(at: zip) }
            try command(
                "/usr/bin/ditto",
                ["-c", "-k", "--norsrc", "--noextattr", "--noacl", "--keepParent", package.path, zip.path])
            let digest = try ReleaseFeed.digest(zip)
            let record = ReleaseFeed.Record(
                bundleID: ReleaseFeed.bundleID, build: 21, version: "0.2.21", notes: "Test",
                bytes: digest.bytes, sha256: digest.sha256, archive: ReleaseFeed.archiveName(21))
            let payload = try ReleaseFeed.encode(record)
            let envelope = ReleaseFeed.Envelope(
                payload: payload, signature: try key.signature(for: ReleaseFeed.context + payload))
            try ReleaseFeed.encode(envelope).write(to: manifest)
            guard let offer = try await ReleaseFeed.check(at: manifest, installedApp: old) else {
                throw Problem.failed("missing offer")
            }
            let archive = try await ReleaseFeed.download(offer, from: manifest, installedApp: old, cache: cache)
            let id = UUID(uuidString: archive.deletingLastPathComponent().lastPathComponent)!
            let install = UpdateInstall(ticket: UUID(), cacheID: id, build: 21, applications: apps, cache: cache)
            return (install, digest.sha256)
        }
        try bundle(package, 21, keyData: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        let (badKey, hash1) = try await transaction()
        try reject { _ = try badKey.prepare(expectedHash: hash1) }
        try expect(try UpdateInstall.seal(old) == original, "key rotation replaced old")
        try bundle(package, 22, keyData: key.publicKey.rawRepresentation)
        let (badBuild, hash2) = try await transaction()
        try reject { _ = try badBuild.prepare(expectedHash: hash2) }
        try bundle(package, 21, keyData: key.publicKey.rawRepresentation, crash: true)
        let (crash, hash3) = try await transaction()
        let early = try crash.prepare(expectedHash: hash3)
        try expect(try !crash.replace(early) { try crash.launch() }, "crash accepted")
        try expect(try UpdateInstall.seal(old) == original, "failed rollback")
        try expect(try ReleaseFeed.identity(old).build == 20, "wrong recovered build")
        try bundle(package, 21, keyData: key.publicKey.rawRepresentation)
        let (tamper, hash4) = try await transaction()
        let expected = try tamper.prepare(expectedHash: hash4)
        try Data("corrupted".utf8).write(
            to: tamper.candidate.appendingPathComponent("Contents/Resources/UpdatePublicKey.txt"))
        try reject { try tamper.swap(expected) }
        try expect(try UpdateInstall.seal(old) == original, "tamper changed current app")
        let (race, raceHash) = try await transaction()
        let beforeRace = try race.prepare(expectedHash: raceHash)
        let moved = root.appendingPathComponent("same-signed.app")
        try fm.moveItem(at: old, to: moved)
        try fm.copyItem(at: moved, to: old)
        try reject { try race.swap(beforeRace) }
        try fm.removeItem(at: old)
        try fm.moveItem(at: moved, to: old)
        try expect(try UpdateInstall.seal(old) == original, "same signed path substitution")
        try race.recordRecovery(beforeRace)
        let foreign = race.stage.appendingPathComponent("keep-me")
        try Data("test".utf8).write(to: foreign)
        try reject { try UpdateInstall.recover(target: old, cache: cache, home: root) }
        try expect(fm.fileExists(atPath: foreign.path), "foreign file lost")
        try fm.removeItem(at: foreign)
        try UpdateInstall.recover(target: old, cache: cache, home: root)
        try expect(!fm.fileExists(atPath: race.stage.path), "stage left after interrupted preflight")
        let (install, hash5) = try await transaction()
        let sealed = try install.prepare(expectedHash: hash5)
        try install.recordRecovery(sealed)
        try expect(try install.replace(sealed) { try install.launch() }, "ready app rejected")
        try expect(try ReleaseFeed.identity(old).build == 21, "new build did not become current")
        try expect(try UpdateInstall.seal(install.candidate) == original, "missing working rollback")
        try await Task.sleep(for: .seconds(2))
        try UpdateInstall.recover(target: old, cache: cache, home: root)
        try expect(!fm.fileExists(atPath: install.stage.path), "interrupted post-launch cleanup")
        print("PASS swap path pinning and pre/post-exchange recovery, preserving foreign files")
        install.discardCache()
        try expect(!fm.fileExists(atPath: install.folder.path), "cache not removed")
        try reject { try UpdateInstall.inspectZip(Data()) }
        var archive = try Data(contentsOf: zip)
        let path = Data("Oddot.app/Contents/".utf8)
        while let range = archive.range(of: path) {
            archive.replaceSubrange(range, with: Data("Oddot.app/../ABCDE/".utf8))
        }
        try reject { try UpdateInstall.inspectZip(archive) }
        let suite = "oddot.auto." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        try expect(AppUpdater.autoInstall(prefs), "default download setting")
        prefs.set(false, forKey: "oddot.update.automatic.v1")
        try expect(!AppUpdater.autoInstall(prefs), "honor existing opt-out")
        try expect(
            [1, 2, 3, 4, 5].map { AppUpdater.retryDelay($0) } == [300, 900, 3600, 14400, 14400], "bounded retries")
        try expect(AppUpdater.interval == 14400, "timer interval")
        print(
            "PASS: signed ZIP, key/build rejection, traversal, tampering, atomic exchange, startup token, failure rollback, Work and draft protection."
        )
    }

    @MainActor static func handoff(_ root: URL) throws {
        let app = OddotStore(dataFolder: root.appendingPathComponent("desktop"))
        let suite = "local.oddot.updater.fixture." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let work = WorkSession(defaults: defaults)
        app.section = .work
        app.mode = .dream
        app.chatID = UUID()
        work.lines = [WorkLine(mine: true, text: "Prior fixture")]
        work.update(agent: .claude, directory: root)
        work.output = ["Finished fixture"]
        work.lines = [WorkLine(mine: false, text: "Secondary fixture")]
        // A real app has a durable dispatch ledger and a full, one-use
        // handoff. Normal launch reads the ledger, update launch defers to
        // the handoff. Never dispatch a command while recovering either.
        let prompt = Entry(user: true, text: "handoff")
        let chat = ChatLog(entries: [prompt])
        let jobs = (0..<5).map { index in
            WorkLaunch(id: UUID(), parent: UUID(), chat: chat.id, profile: WorkLaunch.profileID(app.home),
                       question: prompt.id, round: 1, request: nil, signature: "receipt",
                       provider: WorkAgent.codex.rawValue, directory: root, level: WorkAccess.restricted.rawValue,
                       text: "offline fixture", finished: Date(), status: index < 3 ? .succeeded : .cancelled,
                       result: String(repeating: "x", count: 4500))
        }
        work.launches = jobs
        let ticket = UUID()
        func capture() throws -> URL { try UpdateHandoff.capture(app, work: work, ticket: ticket, build: 21) }
        app.draft = "not sent"
        try reject { _ = try capture() }
        app.draft = ""
        app.workDraft = "not sent"
        try reject { _ = try capture() }
        app.workDraft = ""
        app.pending = UUID()
        try reject { _ = try capture() }
        app.pending = nil
        work.active = true
        try reject { _ = try capture() }
        work.active = false
        let file = try capture()
        try expect(
            try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600, "snapshot permissions")
        let fresh = OddotStore(dataFolder: app.home)
        fresh.desk.chats = [chat]
        for job in jobs { work.storeDispatch(job, app: fresh) }
        let normal = WorkSession(defaults: defaults)
        normal.restoreDispatches(from: fresh, arguments: ["Oddot"])
        try expect(normal.launches.count == jobs.count, "regular restart must retain receipts")
        try reject { _ = try UpdateHandoff.restore(fresh, work: normal, ticket: ticket) }
        let restored = WorkSession(defaults: defaults)
        restored.restoreDispatches(from: fresh, arguments: ["Oddot", "--oddot-update-resume", ticket.uuidString])
        try expect(restored.launches.isEmpty, "update launch must not preload truncated receipts")
        try expect(try UpdateHandoff.restore(fresh, work: restored, ticket: ticket) == 21, "snapshot build")
        try expect(restored.launches.map(\.id) == jobs.map(\.id)
                   && restored.launches.first?.result?.count == 4500 && restored.workers.isEmpty,
                   "restore full jobs exactly once without replay")
        try expect(fresh.mode == .dream && fresh.section == .work && fresh.chatID == app.chatID, "navigation")
        try expect(
            restored.lines.first?.text == "Secondary fixture" && restored.output == work.output, "active Work context"
        )
        restored.update(agent: .codex, directory: nil)
        try expect(restored.lines.first?.text == "Prior fixture", "other Work context")
        try reject { _ = try UpdateHandoff.restore(fresh, work: restored, ticket: UUID()) }
    }
}
