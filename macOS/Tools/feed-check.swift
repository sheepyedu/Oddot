import CryptoKit
import Foundation

/// Offline fixtures only. Never opens the actual release directory, private key or app.
@main enum FeedCheck {
    enum Problem: Error { case failed(String) }
    static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw Problem.failed(message) }
    }
    static func reject(_ label: String, _ test: () throws -> Void) throws {
        do { try test() } catch { return }
        throw Problem.failed("accepted " + label)
    }

    static func readiness(_ zip: URL, custom: URL) throws {
        func probe(_ url: URL, status: Int = 200, headers: [String: String]) throws {
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            try ReleaseFeed.validateProbe(response, url: url, bytes: 100)
        }
        let valid = ["Content-Length": "100"]
        try probe(zip, headers: valid)
        try probe(custom, status: 405, headers: [:])
        try probe(custom, headers: [:])
        for status in [206, 302, 401, 403, 404, 405, 410, 425, 500, 501] {
            try reject("unready public resource \(status)") { try probe(zip, status: status, headers: valid) }
        }
        for headers in [[:], ["Content-Length": "99"], ["Content-Length": "101"],
                         ["Content-Length": "100", "Content-Type": "text/html"],
                         ["Content-Length": "100", "Content-Encoding": "gzip"],
                         ["Content-Length": "100", "Content-Range": "bytes 0-99/500"]] {
            try reject("missing, partial, or encoded ZIP") { try probe(zip, headers: headers) }
        }
        let other = HTTPURLResponse(url: custom, statusCode: 200, httpVersion: nil, headerFields: valid)!
        try reject("redirected availability response") { try ReleaseFeed.validateProbe(other, url: zip, bytes: 100) }
        try reject("custom feed truncation") { try probe(custom, headers: ["Content-Length": "99"]) }
    }

    static func retry(_ file: URL) async throws {
        try Data().write(to: file)
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        var attempts: [Bool] = []
        try await ReleaseFeed.fetchArchive(to: output) { allowDirect in
            attempts.append(allowDirect)
            if attempts.count == 1 {
                try output.write(contentsOf: Data("partial ZIP".utf8))
                throw URLError(.networkConnectionLost)
            }
            try expect(try output.offset() == 0, "not restarted at zero")
            try output.write(contentsOf: Data([42]))
        }
        try expect(attempts == [true, false] && (try Data(contentsOf: file)) == Data([42]),
            "transient retry retained partial data or repeated direct route")
        for failure: Error in [URLError(.serverCertificateUntrusted), URLError(.cancelled),
            ReleaseFeed.ResponseIssue.http(503), ReleaseFeed.Failure.badSignature, ReleaseFeed.Failure.transport] {
            attempts.removeAll()
            do {
                try await ReleaseFeed.fetchArchive(to: output) { attempts.append($0); throw failure }
                throw Problem.failed("accepted failed request")
            } catch is Problem { throw Problem.failed("ignored transfer error") }
            catch { try expect(attempts == [true], "unsafe retry") }
        }
        let task = Task {
            try await ReleaseFeed.fetchArchive(to: output) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                throw URLError(.notConnectedToInternet)
            }
        }
        do {
            try await task.value
            throw Problem.failed("ignored cancellation")
        } catch is CancellationError {}
    }

    static func cacheLifecycle(_ zip: URL) throws {
        let fm = FileManager.default
        let folder = zip.deletingLastPathComponent()
        let cache = folder.deletingLastPathComponent()
        let future = Date().addingTimeInterval(48 * 3600)
        let persistent = cache.appendingPathComponent("install-permanent.lock")
        try Data([1]).write(to: persistent)
        ReleaseFeed.pruneCache(cache)
        try expect(fm.fileExists(atPath: zip.path), "cleaned a recent ZIP")
        let waiting = try ReleaseFeed.leaseCache(folder)
        let installing = try ReleaseFeed.leaseCache(folder)
        try waiting.close()
        ReleaseFeed.pruneCache(cache, now: future)
        ReleaseFeed.discardDownload(zip)
        try expect(fm.fileExists(atPath: zip.path), "cleaned active ZIP")
        try installing.close()
        let unknown = folder.appendingPathComponent("user-file")
        try Data([1]).write(to: unknown)
        ReleaseFeed.pruneCache(cache, now: future)
        try expect(fm.fileExists(atPath: unknown.path) && fm.fileExists(atPath: zip.path), "cleaned unknown files")
        try fm.removeItem(at: unknown)
        let link = cache.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        try reject("linked directory lease") { _ = try ReleaseFeed.leaseCache(link) }
        let unmarked = cache.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: unmarked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let legacy = unmarked.appendingPathComponent(zip.lastPathComponent)
        try Data([1]).write(to: legacy)
        let manifest = folder.appendingPathComponent("manifest.json")
        try fm.removeItem(at: manifest)
        try fm.createSymbolicLink(at: manifest, withDestinationURL: persistent)
        ReleaseFeed.pruneCache(cache, now: future)
        try expect(fm.fileExists(atPath: zip.path), "accepted symlink in cache")
        try fm.removeItem(at: manifest)
        ReleaseFeed.pruneCache(cache, now: future)
        try expect(!fm.fileExists(atPath: folder.path), "left abandoned partial download")
        try expect(fm.fileExists(atPath: legacy.path) && (try Data(contentsOf: persistent)) == Data([1]),
            "removed legacy downloads or persistent locks")
    }

    static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Oddot.app")
        let resources = app.appendingPathComponent("Contents/Resources")
        let stable = root.appendingPathComponent("stable")
        let cache = root.appendingPathComponent("cache")
        let manifest = stable.appendingPathComponent("manifest.json")
        let zip = stable.appendingPathComponent(ReleaseFeed.archiveName(21))
        let publicFile = resources.appendingPathComponent("UpdatePublicKey.txt")
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation
        let other = Curve25519.Signing.PrivateKey()
        for folder in [resources, stable, app.appendingPathComponent("Contents/MacOS")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let info: [String: String] = [
            "CFBundleVersion": "20", "CFBundleShortVersionString": "0.2.0",
            "CFBundleExecutable": "Oddot", "CFBundleIdentifier": ReleaseFeed.bundleID, "CFBundlePackageType": "APPL",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(
            to: app.appendingPathComponent("Contents/Info.plist"))
        try ReleasePublisher.publicBytes(key).write(to: publicFile)
        let legacy = root.appendingPathComponent("Jarvis-Publisher")
        let preferred = root.appendingPathComponent("Oddot-Publisher")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: false)
        try Data(repeating: 0, count: 32).write(to: legacy.appendingPathComponent("ed25519-private.key"))
        try expect(ReleasePublisher.publisherDirectory(in: root).path == legacy.path, "use existing legacy key")
        try fm.createDirectory(at: preferred, withIntermediateDirectories: false)
        try expect(ReleasePublisher.publisherDirectory(in: root).path == preferred.path, "prefer new key directory")
        try expect(ReleaseFeed.archiveName(21) == (OddotEdition.isDeepSeek ? "Oddot-DeepSeek-21.zip" : "Oddot-21.zip"),
                   "edition-specific archive")
        let relay = resources.appendingPathComponent("OddotRelay")
        try fm.createDirectory(at: relay, withIntermediateDirectories: false)
        try Data("fixture".utf8).write(to: relay.appendingPathComponent("server.mjs"))
        try fm.copyItem(
            at: URL(fileURLWithPath: CommandLine.arguments[0]),
            to: app.appendingPathComponent("Contents/MacOS/Oddot"))
        try ReleasePublisher.command("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        _ = try ReleasePublisher.inspect(app, resources: resources, key: publicKey)
        let ticket = app.appendingPathComponent("Contents/CodeResources")
        try Data("not a ticket".utf8).write(to: ticket)
        try reject("invalid ticket") { _ = try ReleasePublisher.inspect(app, resources: resources, key: publicKey) }
        try fm.removeItem(at: ticket)
        let unlisted = relay.appendingPathComponent("local.env")
        try Data("fixture".utf8).write(to: unlisted)
        try reject("unlisted relay file") { _ = try ReleasePublisher.inspect(app, resources: resources, key: publicKey) }
        try fm.removeItem(at: unlisted)
        try ReleasePublisher.command(
            "/usr/bin/ditto", ["-c", "-k", "--keepParent", "--norsrc", "--noextattr", "--noacl", app.path, zip.path])
        let expanded = root.appendingPathComponent("expanded")
        try ReleasePublisher.command("/usr/bin/ditto", ["-x", "-k", zip.path, expanded.path])
        try expect(try fm.contentsOfDirectory(atPath: expanded.path) == ["Oddot.app"], "zip root")
        _ = try ReleasePublisher.inspect(
            expanded.appendingPathComponent("Oddot.app"), resources: resources, key: publicKey)
        let unknown = resources.appendingPathComponent("private.sqlite3")
        try Data([1]).write(to: unknown)
        try reject("private file") { _ = try ReleasePublisher.inspect(app, resources: resources, key: publicKey) }
        try fm.removeItem(at: unknown)
        let hashed = try ReleaseFeed.digest(zip)
        let record = ReleaseFeed.Record(
            bundleID: ReleaseFeed.bundleID, build: 21, version: "0.2.1", notes: "更新说明\n本地测试",
            bytes: hashed.bytes, sha256: hashed.sha256, archive: ReleaseFeed.archiveName(21))
        func sign(_ item: ReleaseFeed.Record, using signing: Curve25519.Signing.PrivateKey) throws -> Data {
            let data = try ReleaseFeed.encode(item)
            let sig = try signing.signature(for: ReleaseFeed.context + data)
            return try ReleaseFeed.encode(ReleaseFeed.Envelope(payload: data, signature: sig))
        }
        let signed = try sign(record, using: key)
        let physical = try physicalFileURL(publicFile)
        try expect(try ReleaseFeed.read(physical, limit: 128) == ReleaseFeed.read(publicFile, limit: 128),
            "physical and Foundation path mismatch")
        let linked = root.appendingPathComponent("linked-resources")
        try fm.createSymbolicLink(at: linked, withDestinationURL: resources)
        try reject("symlinked parent") {
            _ = try ReleaseFeed.read(linked.appendingPathComponent("UpdatePublicKey.txt"), limit: 128)
        }
        let missing = try await ReleaseFeed.check(at: manifest, installedApp: app)
        try expect(missing == nil, "unpublished local feed")
        try signed.write(to: manifest)
        let held = stable.appendingPathComponent("still-uploading.zip")
        try fm.moveItem(at: zip, to: held)
        do {
            _ = try await ReleaseFeed.check(at: manifest, installedApp: app)
            throw Problem.failed("offered nonexistent package")
        } catch ReleaseFeed.Failure.archiveNotReady {}
        try fm.moveItem(at: held, to: zip)
        guard let offer = try await ReleaseFeed.check(at: manifest, installedApp: app) else {
            throw Problem.failed("missing offer")
        }
        let download = try await ReleaseFeed.download(offer, from: manifest, installedApp: app, cache: cache)
        try ReleaseFeed.verifyArchive(download, offer: offer)
        let recovered = try ReleaseFeed.read(
            download.deletingLastPathComponent().appendingPathComponent("manifest.json"), limit: 65536)
        try expect(try ReleaseFeed.verify(manifest: recovered, installedApp: app) == offer, "installer verification")
        let wrong = try sign(record, using: other)
        try reject("untrusted key") { _ = try ReleaseFeed.verify(manifest: wrong, installedApp: app) }
        var damaged = signed
        damaged[damaged.count / 2] ^= 1
        try reject("corrupt signature") { _ = try ReleaseFeed.verify(manifest: damaged, installedApp: app) }
        var old = record
        for build in [19, 20] {
            old.build = build
            old.archive = ReleaseFeed.archiveName(build)
            try expect(
                try ReleaseFeed.verify(manifest: sign(old, using: key), installedApp: app) == nil, "build rollback")
        }
        let cases: [(inout ReleaseFeed.Record) -> Void] = [
            { $0.archive = "../Oddot-21.zip" }, { $0.archive = "https://other.invalid/Oddot-21.zip" },
            { $0.archive = "%2e%2e/Oddot-21.zip" }, { $0.bundleID = "invalid" }, { $0.channel = "untrusted" },
            { $0.bytes = 0 }, { $0.bytes = ReleaseFeed.maxBytes + 1 },
            { $0.notes = String(repeating: "x", count: 8193) },
            { $0.version = "0.1\n" }, { $0.sha256 = "1234" },
        ]
        for edit in cases {
            var malformed = record
            edit(&malformed)
            let bad = try sign(malformed, using: key)
            try reject("malformed signed offer") { _ = try ReleaseFeed.verify(manifest: bad, installedApp: app) }
        }
        for endpoint in [
            "http://host.invalid/manifest.json", "https://user@host.invalid/manifest.json",
            "https://host.invalid/../manifest.json", "https://host.invalid/x/%2e%2e/manifest.json",
            "file:///tmp/manifest.json", "https://host.invalid/manifest.json?t=1",
        ] {
            try reject("endpoint") { _ = try ReleaseFeed.endpoint(endpoint) }
        }
        try expect(
            try ReleaseFeed.endpoint(nil).absoluteString == (OddotEdition.isDeepSeek ? "https://syhy.work/oddot/deepseek/stable/manifest.json" : "https://syhy.work/oddot/stable/manifest.json"),
            "public default")
        try expect(try ReleaseFeed.endpoint("local") == ReleaseFeed.localManifest, "explicit developer feed")
        try expect(
            ReleaseFeed.mayRetryDirect(ReleaseFeed.publishedManifest, enabled: true), "official timeout fallback")
        try expect(
            !ReleaseFeed.mayRetryDirect(ReleaseFeed.publishedManifest, enabled: false), "respect network choice")
        let publicZip = ReleaseFeed.publishedManifest.deletingLastPathComponent().appendingPathComponent(
            ReleaseFeed.archiveName(46))
        try expect(ReleaseFeed.mayRetryDirect(publicZip, enabled: true), "official ZIP timeout")
        for bad in [
            "https://syhy.work.other.org/oddot/stable/Oddot-46.zip",
            "https://syhy.work/oddot/stable/Oddot-46.zip?extra=1", "https://syhy.work/custom/manifest.json",
        ] {
            try expect(
                !ReleaseFeed.mayRetryDirect(URL(string: bad)!, enabled: true), "no fallback outside public route")
        }
        let remote = try ReleaseFeed.endpoint("https://updates.invalid/stable/manifest.json")
        try readiness(publicZip, custom: remote.deletingLastPathComponent().appendingPathComponent(zip.lastPathComponent))
        try await retry(root.appendingPathComponent("partial.tmp"))
        do {
            _ = try await ReleaseFeed.download(offer, from: remote, installedApp: app, cache: cache)
            throw Problem.failed("mismatched feed")
        } catch ReleaseFeed.Failure.invalidSource {}
        let sink = try FileHandle(forWritingTo: zip)
        try sink.write(contentsOf: Data([255]))
        try sink.close()
        do {
            _ = try await ReleaseFeed.download(offer, from: manifest, installedApp: app, cache: cache)
            throw Problem.failed("corrupt package")
        } catch ReleaseFeed.Failure.digestMismatch {}
        try expect(try fm.contentsOfDirectory(atPath: cache.path).count == 1, "invalid package cleanup")
        try Data([1]).write(to: zip)
        try reject("short package") { try ReleaseFeed.verifyArchive(zip, offer: offer) }
        try fm.removeItem(at: zip)
        try fm.createSymbolicLink(at: zip, withDestinationURL: download)
        try reject("redirected local file") { try ReleaseFeed.verifyArchive(zip, offer: offer) }
        try cacheLifecycle(download)
        print("PASS: signed resource readiness, interrupted ZIP recovery, cancellation, cache leases, safe pruning.")
        print(
            "PASS: local zip, app signature, key pinning, signed envelope, update path, build monotonicity, size, digest, cache cleanup."
        )
    }

    private static func physicalFileURL(_ file: URL) throws -> URL {
        guard let raw = realpath(file.path, nil) else { throw Problem.failed("realpath") }
        defer { free(raw) }
        return URL(fileURLWithPath: String(cString: raw))
    }
}
