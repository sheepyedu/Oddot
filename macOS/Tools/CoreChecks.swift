import Foundation

#if !ODDOT_ASSISTANT_FIXTURE || !ODDOT_MEMORY_TEST
#error("Only use check-core.sh with isolated profiles")
#endif

/// Each suite runs in a fresh process. Its child processes execute the same
/// binary with the same name, preserving the original MCP entry points.
@main @MainActor enum CoreChecks {
    static func main() async {
        switch URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent {
        case "HomeConnectorChecks": await HomeConnectorChecks.main()
        case "DreamCorrectionChecks": await DreamCorrectionChecks.main()
        case "Build10Checks": await Build10Checks.main()
        case "Dream2Checks": await Dream2Checks.main()
        // check-codex-input.py renames the exported assistant probe.
        case "Test Assistant", "QuestionCheck": await AssistantChecks.main()
        default: exit(64)
        }
    }
}
