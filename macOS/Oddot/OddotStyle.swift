import SwiftUI

/// Extensible interface style registry ("界面风格").
/// Adding a new style only requires registering a new case and its palette/visual implementation.
enum OddotStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case aizuri
    case flow

    var id: String { rawValue }
    static let storageKey = "oddot.interface.style.v1"

    static var stored: OddotStyle {
        get {
            guard let raw = UserDefaults.standard.string(forKey: storageKey),
                  let style = OddotStyle(rawValue: raw)
            else { return .aizuri }
            return style
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
        }
    }

    func title(_ english: Bool) -> String {
        switch self {
        case .aizuri: english ? "Aizuri" : "青摺"
        case .flow: english ? "Flow" : "流光"
        }
    }

    func subtitle(_ english: Bool) -> String {
        switch self {
        case .aizuri: english ? "Washi paper & woodblock ink" : "和纸墨韵 · 版画质感"
        case .flow: english ? "Luminous aurora & frosted glass" : "极光回旋 · 通透质感"
        }
    }
}

private struct OddotStyleEnvironmentKey: EnvironmentKey {
    static let defaultValue: OddotStyle = .aizuri
}

extension EnvironmentValues {
    var oddotStyle: OddotStyle {
        get { self[OddotStyleEnvironmentKey.self] }
        set { self[OddotStyleEnvironmentKey.self] = newValue }
    }
}
