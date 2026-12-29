import SwiftUI

/// Register a case and palette here. Artwork, material, shader and icon folder
/// can each be reused independently, without changing any feature views.
enum OddotStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case aizuri
    case flow

    var id: String { rawValue }

    /// Corner families mirror the original compact controls, cards and large panes.
    func surfaceRadius(_ original: CGFloat) -> CGFloat {
        guard self == .flow else { return original }
        switch original {
        case ..<5: return original
        case ..<8: return original + 5
        case ..<12: return 14
        default: return max(18, original)
        }
    }

    /// Native segmented and prominent controls draw white titles even in dark mode.
    /// Keep light accent inks for text, and give solid control fills a darker tint.
    func nativeTint(_ ink: Color) -> Color {
        let color = NSColor(ink)
        return Color(nsColor: NSColor(name: nil) { appearance in
            var result = color
            appearance.performAsCurrentDrawingAppearance {
                guard let rgb = color.usingColorSpace(.sRGB) else { return }
                func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055, 2.4) }
                let y = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
                guard y > 0.183 else { result = rgb; return }
                let scale = 0.18 / y
                func shade(_ c: CGFloat) -> CGFloat {
                    let x = linear(c) * scale
                    return x <= 0.0031308 ? 12.92*x : 1.055*pow(x, 1/2.4)-0.055
                }
                result = NSColor(srgbRed: shade(rgb.redComponent), green: shade(rgb.greenComponent),
                                 blue: shade(rgb.blueComponent), alpha: rgb.alphaComponent)
            }
            return result
        })
    }
    var palette: OddotStylePalette {
        switch self {
        case .aizuri: .aizuri
        case .flow: .flow
        }
    }

    func title(_ english: Bool) -> String { english ? palette.name.en : palette.name.zh }
    func subtitle(_ english: Bool) -> String { english ? palette.detail.en : palette.detail.zh }

    static let storageKey = "oddot.interface.style.v1"
    static let didChange = Notification.Name("OddotStyle.didChange")

    // SwiftUI tracks reads even in leaf views that only use a semantic color
    // and have no store or environment property of their own.
    @Observable fileprivate final class Selection {
        var value = UserDefaults.standard.string(forKey: OddotStyle.storageKey)
            .flatMap(OddotStyle.init(rawValue:)) ?? .aizuri
    }
    private static let selection = Selection()
    private static let lock = NSRecursiveLock()
    static var active: OddotStyle { lock.withLock { selection.value } }

    /// Set this from the store, and pass its published value through
    /// .environment(\.oddotStyle, visualStyle) at each SwiftUI root.
    /// The notification object is the new style. No event for a repeated write.
    static var stored: OddotStyle {
        get { active }
        set {
            let changed = lock.withLock {
                let changed = selection.value != newValue
                if changed { selection.value = newValue }
                UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
                return changed
            }
            if changed { NotificationCenter.default.post(name: didChange, object: newValue) }
        }
    }
}

private struct OddotStyleEnvironmentKey: EnvironmentKey {
    static var defaultValue: OddotStyle { .active }
}

extension EnvironmentValues {
    var oddotStyle: OddotStyle {
        get { self[OddotStyleEnvironmentKey.self] }
        set { self[OddotStyleEnvironmentKey.self] = newValue }
    }
}

struct OddotStylePalette {
    enum Artwork { case woodblock, ribbon }
    enum Finish { case print, glass }
    enum Shader: String, CaseIterable {
        case aizuri = "aurora_aizuri"
        case flow = "aurora_flow"
    }

    /// Each dynamic color belongs to one palette. AppKit still resolves
    /// its appearance and Increase Contrast at draw time.
    struct Pair {
        let light, dark, highLight, highDark: NSColor
        init(_ day: Int, _ night: Int? = nil, contrast: (Int, Int)? = nil, alpha: CGFloat = 1) {
            func rgb(_ code: Int, _ opacity: CGFloat) -> NSColor {
                NSColor(srgbRed: CGFloat(code >> 16) / 255, green: CGFloat((code >> 8) & 255) / 255,
                        blue: CGFloat(code & 255) / 255, alpha: opacity)
            }
            light = rgb(day, alpha)
            dark = rgb(night ?? day, alpha)
            highLight = contrast.map { rgb($0.0, 1) } ?? light
            highDark = contrast.map { rgb($0.1, 1) } ?? dark
        }

        func resolve(_ appearance: NSAppearance) -> NSColor {
            switch appearance.bestMatch(from: [.accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua,
                                                .darkAqua, .aqua]) {
            case .accessibilityHighContrastDarkAqua: highDark
            case .accessibilityHighContrastAqua: highLight
            case .darkAqua: dark
            default: light
            }
        }

        var adaptive: Color {
            Color(nsColor: NSColor(name: nil) { appearance in resolve(appearance) })
        }

        func color(dark: Bool) -> Color { Color(nsColor: dark ? self.dark : light) }
    }

    let name, detail: (zh: String, en: String)
    let artwork: Artwork
    let finish: Finish
    let shader: Shader
    let iconDirectory: String
    let paper, field, surface, rail, well, selected, gutter, rule, outline: Pair
    let ink, secondary, caption, accent, lake, slate, jade, moss, warning, danger: Pair
    let action, onAction, night, daylight, system: Pair
    let washi, pale, celadon, azurite, indigo, seal: Pair
    let heat: [Pair]

    static var current: Self { OddotStyle.active.palette }

    static let aizuri = Self(
        name: ("青摺", "Aizuri"), detail: ("和纸墨韵 · 版画质感", "Washi paper & woodblock ink"),
        artwork: .woodblock, finish: .print, shader: .aizuri, iconDirectory: "Styles/Aizuri",
        paper: .init(0xF4EEDF, 0x0C1420),
        field: .init(0xF8F4EC, 0x121F31),
        surface: .init(0xFCF9F1, 0x1A2D46),
        rail: .init(0xE5E9DE, 0x121F31),
        well: .init(0xE8EDE5, 0x203750),
        selected: .init(0xC6D3CC, 0x2C4D65),
        gutter: .init(0xF4EEDF, 0x263E5C),
        rule: .init(0xC4CEC5, 0x34506B, contrast: (0x426A7D, 0xAEBFC4)),
        outline: .init(0x9FB2B0, 0x527187, contrast: (0x1D3657, 0xC6D3CC)),
        ink: .init(0x1D3657, 0xF4EEDF, contrast: (0x102742, 0xFFFAEE)),
        secondary: .init(0x385968, 0xB7CAD0, contrast: (0x203D56, 0xE7EDE2)),
        caption: .init(0x405C69, 0xAEBFC4, contrast: (0x284A61, 0xD3DFD9)),
        accent: .init(0x315C70, 0xA1C8D0, contrast: (0x1D3657, 0xE3EEE6)),
        lake: .init(0x295B79, 0x95C3DA),
        slate: .init(0x435772, 0xB1C5DD),
        jade: .init(0x2F5E5B, 0x92C9BE),
        moss: .init(0x455B43, 0xB7CEAC),
        warning: .init(0x744E29, 0xE1B87F, contrast: (0x603904, 0xFFE1B1)),
        danger: .init(0x9C3020, 0xFFA58B, contrast: (0x822311, 0xFFCBBC)),
        action: .init(0x1D3657, 0xBAD1CE), onAction: .init(0xF8F4EC, 0x10233C),
        night: .init(0x0C1420), daylight: .init(0xF8F4EC), system: .init(0x284E60, 0xAFD4D2),
        washi: .init(0xF4EEDF), pale: .init(0xC6D3CC), celadon: .init(0x8FADAE),
        azurite: .init(0x426A7D), indigo: .init(0x1D3657), seal: .init(0xDC4A2C),
        heat: [.init(0xC6D3CC, 0x426A7D), .init(0x8FADAE), .init(0x426A7D, 0xC6D3CC), .init(0x1D3657, 0xF4EEDF)]
    )

    static let flow = Self(
        name: ("流光", "Flow"), detail: ("极光回旋 · 通透质感", "Luminous aurora & frosted glass"),
        artwork: .ribbon, finish: .glass, shader: .flow, iconDirectory: "Styles/Flow",
        paper: .init(0xFDFDFD, 0x262626),
        field: .init(0xFFFFFF, 0x222222),
        surface: .init(0xFFFFFF, 0x303030),
        rail: .init(0xF4F4F4, 0x1E1E1E),
        well: .init(0xF1F1F2, 0x343436),
        selected: .init(0xE5E5E6, 0x333335),
        gutter: .init(0xE2E2E2, 0x303030),
        rule: .init(0x354C84, 0xCCDCFF, contrast: (0x53658B, 0xA8BBE4), alpha: 0.16),
        outline: .init(0x294483, 0xC2D4FF, contrast: (0x314368, 0xD7E4FF), alpha: 0.30),
        ink: .init(0x1B1B1D, 0xF3F3F5, contrast: (0x090D1A, 0xFFFFFF)),
        secondary: .init(0x59595D, 0xB7B7BA, contrast: (0x232C45, 0xEEF3FF)),
        caption: .init(0x66666B, 0xADADB3, contrast: (0x303D5D, 0xD5E4FF)),
        accent: .init(0x0063CB, 0x66ABFF, contrast: (0x1D329C, 0xDFE8FF)),
        lake: .init(0x0069BA, 0x71D9FF),
        slate: .init(0x7047CE, 0xC0AAFF),
        jade: .init(0x007779, 0x62E0DA),
        moss: .init(0x16704B, 0x7CD9AC),
        warning: .init(0x925300, 0xFFC277, contrast: (0x693600, 0xFFE3A6)),
        danger: .init(0xC32348, 0xFF99AC, contrast: (0x91122F, 0xFFC6D5)),
        action: .init(0x3C50D8, 0xA6BEFF), onAction: .init(0xFFFFFF, 0x0F193D),
        night: .init(0x161822), daylight: .init(0xF8F9FC), system: .init(0x3D50CD, 0xA5BFFF),
        washi: .init(0xF7FAFF), pale: .init(0xD1DDFF), celadon: .init(0x78C9F4),
        azurite: .init(0x4465DC), indigo: .init(0x292C72), seal: .init(0xD73364),
        heat: [.init(0xD3E4FF, 0x344D91), .init(0x8BCBF7, 0x4A8BDB), .init(0x4775DF, 0x6ECFF6), .init(0x432CAF, 0xC6F6FF)]
    )
}
