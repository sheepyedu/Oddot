import Foundation

/// The recipient of a lightweight assistant request, captured before preview or input hooks.
/// A local Codex login is an explicit selection. A failed Keychain read must never select it.
enum AssistantRoute: Sendable {
    case codex(ConnectorAI?)
    case deepSeek(DeepSeekHarness.Config)

    @TaskLocal static var authorized: AssistantRoute?

    static func current() throws -> Self {
        if DeepSeekHarness.isActive { return .deepSeek(try DeepSeekHarness.checkedRoute()) }
        return .codex(ConnectorAI.enabled ? try ConnectorAI.read() : nil)
    }

    var destination: String {
        switch self {
        case .codex(nil): return "Codex"
        case .codex(let api?): return "Codex · \(api.url) · \(api.model)"
        case .deepSeek(let config): return config.destination
        }
    }

    /// Persist only a non-secret identifier for scheduled tasks, never the API key or a hash of it.
    var routeDigest: String {
        switch self {
        case .codex(nil): return "codex-login"
        case .codex(let api?):
            let fields = ["codex-api", api.url, api.model, api.credentialRevision?.uuidString ?? "legacy"]
            return DreamCompletion.digest(Data(fields.joined(separator: "\n").utf8))
        case .deepSeek(let config): return config.routeDigest
        }
    }

    var stillSelected: Bool {
        guard let current = try? Self.current(), current.routeDigest == routeDigest else { return false }
        if case .codex(let api?) = self, case .codex(let live?) = current { return api.key == live.key }
        return true
    }

    func withApproval<T>(_ body: () async throws -> T) async throws -> T {
        guard stillSelected else { throw WorkIssue.authorization }
        return try await Self.$authorized.withValue(self) {
            if case .deepSeek(let config) = self {
                return try await DeepSeekHarness.$authorizedRoute.withValue(config) { try await body() }
            }
            return try await body()
        }
    }
}
