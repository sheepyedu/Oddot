import Foundation

/// Internal build edition contract shared across engine, connector catalog, and settings layers.
/// User-facing UI must never expose edition or regional labels; the product is always "Oddot" / "奇异点".
enum OddotEdition: String, Sendable {
    case codex
    case deepseek

    static var current: OddotEdition {
        #if ODDOT_EDITION_DEEPSEEK
        return .deepseek
        #else
        return .codex
        #endif
    }

    static var isDeepSeek: Bool { current == .deepseek }
    static var isCodex: Bool { current == .codex }
}
