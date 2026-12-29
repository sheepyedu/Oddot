import SwiftUI

/// Preserve the existing semantic names at all call sites. A retained NSColor
/// (for example in an AppKit editor) looks up the current palette on every draw.
extension Aizuri {
    static let paper = pair(\.paper)
    static let field = pair(\.field)
    static let surface = pair(\.surface)
    static let rail = pair(\.rail)
    static let well = pair(\.well)
    static let selected = pair(\.selected)
    static let gutter = pair(\.gutter)
    static let rule = pair(\.rule)
    static let outline = pair(\.outline)
    static let ink = pair(\.ink)
    static let secondary = pair(\.secondary)
    static let caption = pair(\.caption)
    static let accent = pair(\.accent)
    static let lake = pair(\.lake)
    static let slate = pair(\.slate)
    static let jade = pair(\.jade)
    static let moss = pair(\.moss)
    static let warning = pair(\.warning)
    static let danger = pair(\.danger)
    static let action = pair(\.action)
    static let onAction = pair(\.onAction)
    static let night = pair(\.night)
    static let daylight = pair(\.daylight)
    static let system = Color(nsColor: NSColor(name: nil) { appearance in
        let base = OddotStylePalette.current.system.resolve(appearance)
        return base.blended(withFraction: 0.13, of: .controlAccentColor) ?? base
    })

    // Preserve the per-source square-root scale and reserve empty ground for zero.
    static func heat(_ count: Int, peak: Int, dark: Bool) -> Color {
        guard count > 0 else { return well }
        let level = sqrt(Double(count) / Double(max(1, peak)))
        let index = level < 0.32 ? 0 : level < 0.58 ? 1 : level < 0.83 ? 2 : 3
        return (dark ? darkHeat : lightHeat)[index]
    }

    private static let lightHeat = ramp(dark: false)
    private static let darkHeat = ramp(dark: true)
    private static func ramp(dark: Bool) -> [Color] {
        (0..<4).map { index in
            Color(nsColor: NSColor(name: nil) { _ in
                let color = OddotStylePalette.current.heat[index]
                return dark ? color.dark : color.light
            })
        }
    }

    static let smallRadius: CGFloat = 6
    static let radius: CGFloat = 10
    static let paneRadius: CGFloat = 13
}

/// One inset keyline, inked more firmly for keyboard focus and Increase Contrast.
/// The overlay never intercepts text selection, a drag handle or an accessibility hit.
private struct PrintSurface: ViewModifier {
    let fill: Color
    let radius: CGFloat
    let edge: Color?
    let focused: Bool
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let glass = style.palette.finish == .glass
        let strong = contrast == .increased
        let translucent = glass && !strong && !opaque
        // Preserve smaller, deliberately specified radii on compact controls.
        let shape = RoundedRectangle(cornerRadius: glass && radius >= Aizuri.radius ? 14 : radius, style: .continuous)
        let line = focused ? Aizuri.accent : strong ? Aizuri.secondary : (edge ?? Aizuri.rule)
        content
            .background {
                if translucent {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(fill.opacity(scheme == .dark ? 0.64 : 0.72))
                    shape.fill(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.055 : 0.28), .clear],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    if opaque { shape.fill(Aizuri.field) }
                    shape.fill(fill)
                }
            }
            .overlay {
                shape.strokeBorder(line, lineWidth: strong || focused ? 1.5 : glass ? 0.75 : 0.8)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

extension View {
    func printSurface(_ fill: Color = Aizuri.surface, radius: CGFloat = Aizuri.radius,
                      edge: Color? = nil, focused: Bool = false) -> some View {
        modifier(PrintSurface(fill: fill, radius: radius, edge: edge, focused: focused))
    }
}

/// A small four-step imprint. It can mark a section boundary without extra copy.
struct AizuriRegister: View {
    @Environment(\.oddotStyle) private var style
    var body: some View {
        if style.palette.finish == .glass {
            Capsule().fill(LinearGradient(colors: [.cyan, .blue, .indigo, .purple],
                                          startPoint: .leading, endPoint: .trailing))
                .frame(width: 51, height: 3).accessibilityHidden(true).allowsHitTesting(false)
        } else {
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    Rectangle().fill([Aizuri.pale, Aizuri.celadon, Aizuri.azurite, Aizuri.indigo][index])
                        .frame(width: CGFloat(24 >> index), height: 4)
                }
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

/// Shared chrome for task-oriented sheets. Keep the system window, focus
/// ring, keyboard traversal and destructive alerts in AppKit's control.
struct SheetHeading: View {
    let title: String
    let symbol: String
    let tone: Color
    let detail: String?
    @Environment(\.oddotStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(_ title: String, _ symbol: String, tone: Color = Aizuri.accent, detail: String? = nil) {
        self.title = title
        self.symbol = symbol
        self.tone = tone
        self.detail = detail
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tone)
                .symbolRenderingMode(.hierarchical)
                .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                .frame(width: 38, height: 38)
                .background {
                    if style.palette.finish == .glass {
                        RoundedRectangle(cornerRadius: 12).fill(tone.opacity(0.12).gradient)
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(tone.opacity(0.16)) }
                    } else {
                        RoundedRectangle(cornerRadius: Aizuri.smallRadius).fill(Aizuri.selected)
                    }
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(Aizuri.ink)
                    .accessibilityAddTraits(.isHeader)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail).font(.callout).foregroundStyle(Aizuri.secondary)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .animation(reduced ? nil : .smooth(duration: 0.2), value: symbol)
    }
}

private struct SheetTint: ViewModifier {
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    let tone: Color
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Aizuri.ink)
            .backgroundStyle(Aizuri.field)
            .tint(tone)
            .background {
                Aizuri.paper
                    .overlay(alignment: .top) {
                        if !opaque && contrast != .increased {
                            if style.palette.finish == .glass {
                                RadialGradient(colors: [tone.opacity(scheme == .dark ? 0.105 : 0.075), .clear],
                                               center: .topLeading, startRadius: 12, endRadius: 330)
                            } else {
                                Rectangle().fill(tone.opacity(0.08)).frame(height: 2)
                            }
                        }
                    }
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

private struct SheetInset: ViewModifier {
    @Environment(\.oddotStyle) private var style
    let inset: CGFloat
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .padding(inset)
            .printSurface(style.palette.finish == .glass ? Aizuri.surface : Aizuri.field)
    }
}

extension View {
    func sheetTint(_ color: Color = Aizuri.accent) -> some View { modifier(SheetTint(tone: color)) }

    func sheetInset(_ inset: CGFloat = 14) -> some View { modifier(SheetInset(inset: inset)) }

    func sheetControls() -> some View {
        self.controlSize(.large).buttonStyle(QuietPill(compact: true))
    }

    /// Leave the system menu bar and window controls visible on short displays.
    /// Resolve at presentation; no geometry listeners on the parent page.
    @MainActor func sheetBounds(width: CGFloat, height: CGFloat) -> some View {
        let frame = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.visibleFrame
        return self.frame(width: min(width, max(420, (frame?.width ?? 1440) - 36)),
                          height: min(height, max(365, (frame?.height ?? 900) - 68)))
    }
}

struct SheetNote: View {
    let text: String
    let warning: Bool
    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }
    var body: some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(warning ? Aizuri.warning : Aizuri.secondary).accessibilityHidden(true)
        }
        .font(.callout)
        .foregroundStyle(warning ? Aizuri.ink : Aizuri.secondary)
        .labelStyle(.titleAndIcon)
    }
}

/// Keep the system editor, cursor, keyboard navigation and selection behavior.
private struct InsetField: ViewModifier {
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .printSurface(Aizuri.well, radius: Aizuri.smallRadius, focused: focused)
            .opacity(enabled ? 1 : 0.68)
    }
}

extension View {
    func insetField() -> some View { modifier(InsetField()) }
}

struct QuietPill: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        Content(label: configuration.label, pressed: configuration.isPressed, compact: compact)
    }
    private struct Content: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduce
        var body: some View {
            label.padding(.horizontal, compact ? 11 : 15)
                .frame(height: compact ? 30 : 34)
                .foregroundStyle(hovering ? Aizuri.ink : Aizuri.secondary)
                .printSurface(pressed ? Aizuri.selected : hovering ? Aizuri.well : Aizuri.field,
                              radius: Aizuri.smallRadius, edge: hovering ? Aizuri.outline : Aizuri.rule)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.55)
                .scaleEffect(pressed && !reduce ? 0.982 : 1)
                .onHover { hovering = $0 }
                .animation(reduce ? nil : .smooth(duration: 0.15), value: hovering)
                .animation(reduce ? nil : .smooth(duration: 0.12), value: pressed)
        }
    }
}

struct SheetPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15).frame(height: 31)
            .foregroundStyle(Aizuri.onAction)
            .background(Aizuri.action, in: .rect(cornerRadius: Aizuri.smallRadius))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.48)
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
