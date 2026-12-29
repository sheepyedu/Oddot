import SwiftUI

/// Embed in the General stack as
/// StyleSettingsView(selection: $app.visualStyle, appearance: app.theme, english: app.english).
/// The binding owns persistence and icon changes. onSelect is an optional
/// post-selection callback, called only for a change initiated by the user.
struct StyleSettingsView: View {
    @Binding var selection: OddotStyle
    let appearance: Appearance
    let english: Bool
    var onSelect: ((OddotStyle) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var icons = OddotStyleIconManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(english ? "Interface Style" : "界面风格")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Text(english ? "The Dock icon follows your style." : "切换风格时，程序坞图标会同步更新。")
                    .font(.callout).foregroundStyle(Aizuri.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: english ? 248 : 208), spacing: 12)], spacing: 12) {
                ForEach(OddotStyle.allCases) { style in
                    let selected = selection == style
                    Button {
                        guard selection != style else { return }
                        selection = style
                        onSelect?(style)
                    } label: {
                        StyleCard(style: style, selected: selected, english: english)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(style.title(english)))
                    .accessibilityHint(Text(style.subtitle(english)))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("interfaceStyle.\(style.rawValue)")
                }
            }
            if let notice = icons.systemIconNotice {
                HStack(alignment: .firstTextBaseline) {
                    Text(notice == .customIcon
                         ? (english ? "Finder is keeping your custom icon. Remove it to use the style icon."
                                    : "已保留你在访达中设置的图标。移除自定义图标后可同步风格。")
                         : (english ? "Finder couldn’t update the icon. Move the app to a writable Applications folder and reopen it."
                                    : "访达暂时无法更新图标。请将应用移至可写的「应用程序」文件夹后重新打开。"))
                        .foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(english ? "Retry" : "重试") { OddotStyleIconManager.apply(selection) }
                        .fixedSize().accessibilityIdentifier("interfaceStyle.retryIcon")
                }.font(.callout)
            }
        }
        .sheetInset()
        .environment(\.colorScheme, appearance.scheme ?? scheme)
    }
}

private struct StyleCard: View {
    let style: OddotStyle
    let selected: Bool
    let english: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            StyleHomePreview(style: style)
                .frame(height: 116).clipped()
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(Aizuri.onAction).frame(width: 19, height: 19)
                            .background(Aizuri.action, in: Circle())
                            .overlay(Circle().strokeBorder(Aizuri.onAction.opacity(0.35), lineWidth: 0.7))
                            .padding(9)
                    }
                }
                .accessibilityHidden(true)
            Rectangle().fill(Aizuri.rule).frame(height: 0.75)
            HStack(spacing: 10) {
                Image(nsImage: OddotStyleIconManager.previewImage(for: style))
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    // The ribbon icon includes a macOS safe margin in its bitmap.
                    .scaleEffect(style.palette.artwork == .ribbon ? 1.16 : 1)
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(style.title(english)).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Aizuri.ink)
                    Text(style.subtitle(english)).font(.system(size: 11))
                        .foregroundStyle(Aizuri.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Aizuri.surface).clipShape(outline)
        .overlay {
            outline.strokeBorder(selected ? Aizuri.accent : hovered ? Aizuri.secondary : Aizuri.outline,
                                 lineWidth: selected ? 2 : contrast == .increased ? 1.5 : 0.85)
        }
        .contentShape(outline)
        .onHover { hovered = $0 }
    }
}

/// Static, small-scale artwork keeps Settings independent of GPU availability
/// and the home animation clock. Every color here belongs to the card's own
/// palette, even while the other card is selected.
private struct StyleHomePreview: View {
    let style: OddotStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let palette = style.palette
        let dark = scheme == .dark
        let glass = palette.finish == .glass
        let tone = palette.accent.color(dark: dark)
        let border = RoundedRectangle(cornerRadius: glass ? 9 : 5, style: .continuous)
        ZStack {
            palette.paper.color(dark: dark)
            Canvas { context, size in
                context.scaleBy(x: size.width / 256, y: size.height / 116)
                switch palette.artwork {
                case .woodblock: headland(&context, palette: palette, dark: dark)
                case .ribbon: aurora(&context, dark: dark)
                }
            }
            VStack(spacing: 12) {
                Prism(styleOverride: style).frame(width: 27, height: 27)
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 7, weight: .semibold))
                    Capsule().fill(tone.opacity(0.23)).frame(width: 26, height: 2)
                    Spacer(minLength: 0)
                    Image(systemName: "waveform").font(.system(size: 7, weight: .medium))
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(tone).padding(.horizontal, 6)
                .frame(maxWidth: 120).frame(height: 23)
                .background {
                    if glass && !opaque { border.fill(.ultraThinMaterial) }
                    border.fill(palette.surface.color(dark: dark).opacity(glass && !opaque ? 0.72 : 1))
                }
                .overlay { border.strokeBorder(palette.outline.color(dark: dark), lineWidth: 0.8) }
                .shadow(color: .black.opacity(glass ? 0.075 : 0), radius: 4, y: 2)
            }
        }
    }

    private func headland(_ context: inout GraphicsContext, palette: OddotStylePalette, dark: Bool) {
        let paper = palette.paper.color(dark: dark)
        let stone = palette.azurite.color(dark: dark)
        let key = palette.indigo.color(dark: dark)
        let mid = palette.celadon.color(dark: dark)
        let pale = palette.pale.color(dark: dark)
        context.fill(Path(ellipseIn: CGRect(x: 183, y: 29, width: 19, height: 19)),
                     with: .color(palette.seal.color(dark: dark)))
        // Three cut banks and the unprinted seam between them.
        func ridge(_ points: [(CGFloat, CGFloat)], _ ink: Color) {
            var path = Path()
            path.move(to: .init(x: -1, y: 117))
            for (x, y) in points { path.addLine(to: .init(x: x, y: y)) }
            path.addLine(to: .init(x: 257, y: 117))
            context.fill(path, with: .color(ink))
            context.stroke(path, with: .color(paper), lineWidth: 1.3)
        }
        ridge([(-1, 51), (12, 47), (23, 41), (33, 39), (44, 31), (54, 36), (62, 45),
               (74, 48), (89, 58), (109, 63), (143, 69), (159, 63), (175, 52), (201, 43),
               (215, 45), (233, 34), (246, 37), (257, 34)], dark ? key : pale)
        ridge([(-1, 39), (11, 43), (23, 52), (39, 56), (58, 65), (86, 72), (117, 79),
               (154, 75), (174, 68), (201, 61), (218, 53), (225, 54), (241, 50), (257, 53)], dark ? stone : mid)
        context.fill(Path(CGRect(x: 0, y: 80, width: 256, height: 36)), with: .color(dark ? key : pale))
        for i in 0..<8 {
            let x = CGFloat(19 + (i * 71) % 155)
            context.fill(Path(CGRect(x: x, y: 82 + CGFloat(i) * 4, width: CGFloat(25 + (i * 47) % 55), height: 1)),
                         with: .color((dark ? mid : paper).opacity(0.86)))
        }
        ridge([(-1, 58), (14, 64), (36, 84), (54, 93), (82, 102), (121, 117), (154, 117),
               (188, 101), (199, 99), (218, 89), (239, 68), (257, 65)], dark ? mid : stone)
    }

    private func aurora(_ context: inout GraphicsContext, dark: Bool) {
        let field = Path(CGRect(x: 0, y: 0, width: 256, height: 116))
        for (x, y, tint) in [(48.0, 45.0, Color.cyan), (201.0, 71.0, Color.indigo), (158.0, 18.0, Color.purple)] {
            context.fill(field, with: .radialGradient(Gradient(colors: [tint.opacity(dark ? 0.3 : 0.18), .clear]),
                                                       center: .init(x: x, y: y), startRadius: 0, endRadius: 87))
        }
        let gradient = Gradient(colors: [.blue, .cyan, .blue, .indigo, .purple, .cyan])
        let thread = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero, endPoint: .init(x: 256, y: 80))
        // Twist two banks of filaments around the clear center of the home page.
        for i in 0...22 {
            let t = CGFloat(i) / 22
            var path = Path()
            path.move(to: .init(x: -3, y: 88 - t * 35))
            let crest = CGPoint(x: 123, y: 18 + 3 * t)
            let tangent = CGSize(width: 63 + 14 * t, height: 30 * t - 20)
            path.addCurve(to: crest, control1: .init(x: 58, y: 86 - 82 * t),
                          control2: .init(x: crest.x - tangent.width, y: crest.y - tangent.height))
            path.addCurve(to: .init(x: 260, y: 31 + 41 * t),
                          control1: .init(x: crest.x + tangent.width, y: crest.y + tangent.height),
                          control2: .init(x: 177 + 39 * t, y: 173 - 62 * t))
            if i.isMultiple(of: 5) {
                context.opacity = dark ? 0.11 : 0.075
                context.stroke(path, with: thread, lineWidth: 11)
            }
            context.opacity = dark ? 0.53 : 0.36
            context.stroke(path, with: thread, lineWidth: i.isMultiple(of: 7) ? 1.2 : 0.55)
            if i.isMultiple(of: 8) {
                context.opacity = 0.68
                context.stroke(path, with: .color(.white), lineWidth: 0.7)
            }
        }
    }
}
