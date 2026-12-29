import Foundation

/// Compile the actual production edition selector, without SwiftUI or test overrides.
@main enum EditionProbe {
    static func main() throws {
        let args = CommandLine.arguments
        let edition = OddotEdition.current
        precondition(!OddotEdition.usesFullCatalog && edition.rawValue == args[1])
        if args[2] == "reject" {
            precondition(edition.builtInConnectorIDs.isEmpty && edition.extraSourceIDs.isEmpty &&
                         !edition.supportsWeChatImport, "A missing or foreign catalog must stay disabled")
            return
        }

        let manifest = try JSONDecoder().decode(OddotEdition.Catalog.self,
            from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        precondition(manifest.id == edition.rawValue && manifest.bundleID == OddotEdition.bundleID)
        precondition(manifest.supportsWeChatImport == OddotEdition.isDeepSeek)
        precondition(Set(manifest.builtInConnectorIDs).isDisjoint(with: manifest.extraSourceIDs))
        precondition(edition.builtInConnectorIDs == manifest.builtInConnectorIDs &&
                     edition.extraSourceIDs == manifest.extraSourceIDs &&
                     edition.supportsWeChatImport == manifest.supportsWeChatImport)

        // Repeated names in the same namespace (including across editions) are collisions.
        let home = URL(fileURLWithPath: "/fixture", isDirectory: true)
        print("data:\(OddotEdition.appSupportURL(in: home).path)")
        print("keychain:\(OddotEdition.keychainPrefix)")
        print("launchd:\(OddotEdition.launchdPrefix)")
        print("profile:\(OddotEdition.feishuProfile)")
        print("port:\(OddotEdition.mobilePort)")
        print("port:\(OddotEdition.filterPort)")
        print("mcp:\(OddotEdition.mcpMemoryServerName)")
        print("mcp:\(OddotEdition.mcpDreamServerName)")
        print("mcp:\(OddotEdition.mcpPeerPrefix)")
    }
}
