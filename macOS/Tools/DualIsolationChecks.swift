import Foundation

// Compile without ODDOT_MEMORY_TEST. Exercise the shipped CLI's own root
// selection, including its refusal to accept an arbitrary --memory-root.
@main @MainActor enum DualIsolationChecks {
    static func main() throws {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let env = ProcessInfo.processInfo.environment
        guard let expected = env["ODDOT_CHECK_HOME"],
              home.standardizedFileURL.path == URL(fileURLWithPath: expected).standardizedFileURL.path,
              fm.fileExists(atPath: home.appendingPathComponent(".synthetic-home").path)
        else { exit(78) }
        MemoryTools.runIfRequested()
        if CommandLine.arguments.dropFirst().first == "--sandbox" {
            let args = WorkChildIsolation.arguments(root: OddotEdition.appSupportURL, directory: home)
            try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(args))
            return
        }
        guard CommandLine.arguments.dropFirst().first == "--report" else { exit(64) }

        let root = OddotEdition.appSupportURL
        let other = OddotEdition.otherSupportURL
        let profile = ProfileMigration(parent: root.deletingLastPathComponent())
        precondition(profile.destination.path == root.path && ConnectorBridge.home.path == root.path)
        if OddotEdition.isDeepSeek {
            precondition(fm.fileExists(atPath: profile.source.path))
            precondition(ProfileMigration.prepareForLaunch())
            precondition(!fm.fileExists(atPath: root.path))
        }
        precondition(RemoteHostStore.root.path == root.appendingPathComponent("remote").path)
        precondition(VoiceSettings.voiceSupportRoot.path == root.appendingPathComponent("voice").path)
        precondition(ReleaseFeed.bundleID == OddotEdition.bundleID)
        precondition(ReleaseFeed.context == Data("\(OddotEdition.bundleID)/release/v1\0".utf8))
        precondition(DeepSeekHarness.memoryMCPServerName == OddotEdition.mcpMemoryServerName)
        precondition(DeepSeekHarness.dreamMCPServerName == OddotEdition.mcpDreamServerName)
        precondition(OddotEdition.connectorEnvironment == [
            "ODDOT_DATA_HOME": root.path, "ODDOT_BUNDLE_ID": OddotEdition.bundleID,
            "ODDOT_KEYCHAIN_PREFIX": OddotEdition.keychainPrefix, "ODDOT_LAUNCHD_PREFIX": OddotEdition.launchdPrefix,
        ])
        for path in [root.path, other.path, root.path + "/Workspace", other.path + "/desktop",
                     "/tmp/Oddot-QA-test", "/tmp/Oddot-DS-Claude-Home-test", "/tmp/Oddot-DS-Memory-test"] {
            precondition(DreamInputs.isInternalProject(path), path)
        }
        precondition(!DreamInputs.isInternalProject(root.path + "-example"))

        // Reuse the same UUID to prove the namespaces, not random IDs, separate the peers.
        let peer = WorkPeerMCP(id: UUID(uuidString: "01020304-0506-0708-090A-0B0C0D0E0F10")!)
        let reply = peer.response(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#)
        let result = reply?["result"] as? [String: Any]
        let info = result?["serverInfo"] as? [String: String]
        precondition(info?["name"] == peer.name && peer.name == OddotEdition.mcpPeerPrefix + "0102030405060708")
        precondition(peer.claudeTool == "mcp__\(peer.name)__oddot_team")
        let report = [
            "bundle": OddotEdition.bundleID, "support": root.path, "releases": OddotEdition.releasesDirectoryName,
            "cache": ReleaseFeed.cache.path, "manifest": ReleaseFeed.localManifest.path,
            "keychain": OddotEdition.keychainPrefix, "profiles": DeepSeekProviderStore.service,
            "harness": DeepSeekHarness.keychainService, "launchd": OddotEdition.launchdPrefix,
            "schedule": ConnectorBridge.scheduleLabel, "memory": OddotEdition.mcpMemoryServerName,
            "dream": OddotEdition.mcpDreamServerName, "peer": OddotEdition.mcpPeerPrefix,
            "peerName": peer.name, "peerDirectory": peer.directory.path, "temp": OddotEdition.tempDirPrefix,
            "filter": String(ConnectorFilterConfig().port), "lan": String(OddotEdition.mobilePort),
            "assistant": ConnectorAI.keychainService, "source": ExtraSource.keychainService,
        ]
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(report))
    }
}
