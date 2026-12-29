import SwiftUI

struct DeskBackground: View {
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduce
    var accent: Color = .accentColor
    var systemTone = true

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if style == .flow {
                Color(white: dark ? 0.149 : 0.994)
                if !opaque {
                    LinearGradient(colors: [.white.opacity(dark ? 0.017 : 0.45), .clear],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [accent.opacity(systemTone ? 0.012 : 0.043), .clear],
                                   center: .bottomTrailing, startRadius: 5, endRadius: 510)
                }
            } else {
                Aizuri.colors(for: style).paper
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
         .animation(reduce || style != .flow ? nil : .easeInOut(duration: 0.38), value: accent)
    }
}

extension Aizuri {
    static var paper: Color { current.paper }
    static var field: Color { current.field }
    static var surface: Color { current.surface }
    static var rail: Color { current.rail }
    static var well: Color { current.well }
    static var selected: Color { current.selected }
    static var gutter: Color { current.gutter }
    static var rule: Color { current.rule }
    static var outline: Color { current.outline }
    static var ink: Color { current.ink }
    static var secondary: Color { current.secondary }
    static var caption: Color { current.caption }
    static var accent: Color { current.accent }
    static var lake: Color { current.lake }
    static var slate: Color { current.slate }
    static var jade: Color { current.jade }
    static var moss: Color { current.moss }
    static var warning: Color { current.warning }
    static var danger: Color { current.danger }
    static var action: Color { current.action }
    static var onAction: Color { current.onAction }
    static var night: Color { current.night }
    static var daylight: Color { current.daylight }
    static var system: Color { current.system }

    // Preserve the per-source square-root scale and reserve empty ground for zero.
    // The host appearance now drives the ramp like every other semantic role.
    static func heat(_ count: Int, peak: Int, dark _: Bool) -> Color {
        guard count > 0 else { return well }
        let level = sqrt(Double(count) / Double(max(1, peak)))
        let index = level < 0.32 ? 0 : level < 0.58 ? 1 : level < 0.83 ? 2 : 3
        return current.heat[index]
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
        let shape = RoundedRectangle(cornerRadius: style.surfaceRadius(radius), style: .continuous)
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
                    .font(.system(size: style == .flow ? 18 : 19, weight: .semibold)).foregroundStyle(Aizuri.ink)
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
            .tint(style.nativeTint(tone))
            .background {
                (style == .flow ? Color(nsColor: .windowBackgroundColor) : Aizuri.paper)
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content: Content) -> some View {
        let border = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.frame(maxWidth: .infinity, alignment: .leading)
            .padding(inset)
            .background {
                if style == .flow {
                    border.fill(opaque ? Aizuri.field : Color.white.opacity(scheme == .dark ? 0.047 : 0.72))
                        .overlay { border.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.35 : 0.09)) }
                        .allowsHitTesting(false)
                } else {
                    Color.clear.printSurface(Aizuri.field).allowsHitTesting(false)
                }
            }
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
    @Environment(\.oddotStyle) private var style
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, style == .flow ? 8 : 7).padding(.vertical, 4)
            .background {
                if style == .flow {
                    RoundedRectangle(cornerRadius: 7).fill(.background)
                        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: focused ? 2 : 1) }
                } else {
                    Color.clear.printSurface(Aizuri.well, radius: Aizuri.smallRadius, focused: focused)
                }
            }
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
        @Environment(\.oddotStyle) private var style
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            if style == .flow {
                label.padding(.horizontal, compact ? 11 : 15).frame(height: compact ? 30 : 34)
                    .foregroundStyle(Color.primary.opacity(hovering ? 1 : 0.86))
                    .opacity(enabled ? 1 : 0.50)
                    .background(Color.primary.opacity(pressed ? 0.12 : hovering ? 0.075 : (scheme == .dark ? 0.025 : 0.009)), in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(hovering ? 0.20 : 0.115)).allowsHitTesting(false) }
                    .contentShape(Capsule())
                    .scaleEffect(pressed && !reduce ? 0.972 : 1)
                    .offset(y: hovering && !pressed && !reduce ? -1 : 0)
                    .onHover { hovering = $0 }
                    .animation(reduce ? nil : .smooth(duration: 0.18), value: hovering)
                    .animation(reduce ? nil : .smooth(duration: 0.14), value: pressed)
            } else {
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
}

struct SheetPrimary: ButtonStyle {
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        if style == .flow {
            configuration.label.font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 15).frame(height: 31)
                .foregroundStyle(scheme == .dark ? Color(white: 0.1) : .white)
                .background(Color.primary.opacity(configuration.isPressed ? 0.7 : 0.92), in: Capsule())
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .contentShape(Capsule())
                .opacity(enabled ? 1 : 0.5)
        } else {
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
}

extension View {
    func recentRowSurface(selected: Bool, hovered: Bool) -> some View {
        let flow = OddotStyle.active == .flow
        return background(flow ? Color.primary.opacity(selected ? 0.075 : hovered ? 0.04 : 0)
                          : (selected ? Aizuri.selected : hovered ? Aizuri.field : Color.clear),
                          in: .rect(cornerRadius: flow ? 10 : 6))
    }
}

/// Keep a single editor (and its selection, composition, undo stack and focus).
/// All style changes take place in its non-interactive layers.
private struct ComposerSurface: ViewModifier {
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let focused: Bool
    let work: Bool
    let split: Bool

    func body(content: Content) -> some View {
        let flow = style == .flow
        let border = RoundedRectangle(cornerRadius: work ? 22 : 26, style: .continuous)
        let shadow = flow && !work && !opaque
        content.background {
            if flow {
                let night = Color(white: work ? 0.135 : 0.195)
                let base = scheme == .dark ? night.opacity(work ? 0.95 : 0.94) : Color.white.opacity(work ? 0.9 : 0.93)
                if opaque || contrast == .increased {
                    border.fill(scheme == .dark ? night : Color.white)
                } else {
                    border.fill(base).glassEffect(.regular, in: border).allowsHitTesting(false)
                }
            } else {
                Color.clear.printSurface(Aizuri.surface, radius: split ? 8 : Aizuri.paneRadius,
                                         edge: Aizuri.outline, focused: focused).allowsHitTesting(false)
            }
        }
        .overlay {
            if flow {
                border.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.50 : focused ? 0.19 : work ? 0.10 : 0.095))
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(shadow ? (focused ? 0.06 : 0.028) : 0), radius: 24, y: 5)
        .shadow(color: .black.opacity(shadow ? 0.05 : 0), radius: 10, y: 4)
    }
}

extension View {
    func oddotComposer(focused: Bool, work: Bool = false, split: Bool = false) -> some View {
        modifier(ComposerSurface(focused: focused, work: work, split: split))
    }

    func messageBubble() -> some View {
        background {
            if OddotStyle.active == .flow {
                RoundedRectangle(cornerRadius: 17).fill(Color.primary.opacity(0.067))
            } else { Color.clear.printSurface(Aizuri.well) }
        }
    }
}

/// The two assistant panels share the same editing and focus behavior in both designs.
private struct AssistantPanelSurface: ViewModifier {
    @Environment(\.oddotStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let accent: Color
    let focused: Bool
    let todoExpanded: Bool?

    func body(content: Content) -> some View {
        let todo = todoExpanded != nil
        let collapsed = todoExpanded == false
        let face = RoundedRectangle(cornerRadius: collapsed ? 16 : 19, style: .continuous)
        content.background {
            if style == .flow {
                let colors = todo ? [Color.teal.opacity(0.08), accent.opacity(0.09), .purple.opacity(0.075)]
                                  : [accent.opacity(0.07), .purple.opacity(0.035)]
                if opaque { face.fill(Aizuri.field) }
                face.fill(Color.white.opacity(scheme == .dark ? 0.035 : 0.7))
                face.fill(LinearGradient(colors: colors, startPoint: todo ? .leading : .topLeading,
                                          endPoint: todo ? .trailing : .bottomTrailing))
                face.strokeBorder(accent.opacity(contrast == .increased ? 0.65 : 0.12))
            } else {
                Color.clear.printSurface(Aizuri.well, radius: todoExpanded == true ? Aizuri.paneRadius : Aizuri.radius, focused: focused)
            }
        }
    }
}

extension View {
    func assistantPanel(accent: Color, focused: Bool, todoExpanded: Bool? = nil) -> some View {
        modifier(AssistantPanelSurface(accent: accent, focused: focused, todoExpanded: todoExpanded))
    }

    func assistantQuestion(style: OddotStyle, accent: Color, radius: CGFloat) -> some View {
        background {
            if style == .flow {
                RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.11))
            } else {
                Color.clear.printSurface(Aizuri.field, radius: radius)
            }
        }
    }
}
