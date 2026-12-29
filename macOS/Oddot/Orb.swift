import SwiftUI

/// Fixed sRGB pigments shared by the application mark and the standalone icon tool.
/// Keep the plate immutable when another style is active in the host window.
enum Aizuri {
    static func pigment(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    fileprivate enum Ink {
        static let washi = Aizuri.pigment(0xF4EEDF)
        static let pale = Aizuri.pigment(0xC6D3CC)
        static let celadon = Aizuri.pigment(0x8FADAE)
        static let azurite = Aizuri.pigment(0x426A7D)
        static let indigo = Aizuri.pigment(0x1D3657)
        static let seal = Aizuri.pigment(0xDC4A2C)
    }

    // A stable identity within each style, a distinct NSColor across styles.
    // Resolving the active style inside a single NSColor provider would leave
    // SwiftUI comparing equal fills and skipping its display-list update.
    struct Colors {
        let paper, field, surface, rail, well, selected, gutter, rule, outline: Color
        let ink, secondary, caption, accent, lake, slate, jade, moss, warning, danger: Color
        let action, onAction, night, daylight, system: Color
        let washi, pale, celadon, azurite, indigo, seal: Color
        let heat: [Color]

        init(_ palette: OddotStylePalette) {
            paper = palette.paper.adaptive
            field = palette.field.adaptive
            surface = palette.surface.adaptive
            rail = palette.rail.adaptive
            well = palette.well.adaptive
            selected = palette.selected.adaptive
            gutter = palette.gutter.adaptive
            rule = palette.rule.adaptive
            outline = palette.outline.adaptive
            ink = palette.ink.adaptive
            secondary = palette.secondary.adaptive
            caption = palette.caption.adaptive
            accent = palette.accent.adaptive
            lake = palette.lake.adaptive
            slate = palette.slate.adaptive
            jade = palette.jade.adaptive
            moss = palette.moss.adaptive
            warning = palette.warning.adaptive
            danger = palette.danger.adaptive
            action = palette.action.adaptive
            onAction = palette.onAction.adaptive
            night = palette.night.adaptive
            daylight = palette.daylight.adaptive
            washi = palette.washi.adaptive
            pale = palette.pale.adaptive
            celadon = palette.celadon.adaptive
            azurite = palette.azurite.adaptive
            indigo = palette.indigo.adaptive
            seal = palette.seal.adaptive
            system = Color(nsColor: NSColor(name: nil) { appearance in
                let base = palette.system.resolve(appearance)
                return base.blended(withFraction: 0.13, of: .controlAccentColor) ?? base
            })
            heat = palette.heat.map(\.adaptive)
        }
    }

    private static let palettes = Dictionary(uniqueKeysWithValues: OddotStyle.allCases.map { ($0, Colors($0.palette)) })
    static func colors(for style: OddotStyle) -> Colors { palettes[style]! }
    static var current: Colors { colors(for: .active) }

    static var washi: Color { current.washi }
    static var pale: Color { current.pale }
    static var celadon: Color { current.celadon }
    static var azurite: Color { current.azurite }
    static var indigo: Color { current.indigo }
    static var seal: Color { current.seal }
}

/// V2-2 Converge. All coordinates are in a top-left, 1024-unit plate.
/// Draw the tiles to their gutter centerlines to avoid subpixel cracks.
enum AizuriPlate {
    static let side: CGFloat = 1024
    // The Flow ICNS has a centred 844-unit tile on a 1024-unit canvas.
    // Apply this margin only to macOS app icons, never to inline marks or iOS.
    static let macIconInset: CGFloat = (side - 844) / 2
    private static let tiles = [Aizuri.Ink.pale, Aizuri.Ink.celadon, Aizuri.Ink.azurite, Aizuri.Ink.indigo]

    // Each corner is a cubic shoulder, a true circular arc, and its reflected shoulder.
    // Rotate the first quadrant so the seams and tangents are identical on every edge.
    private static let outline: CGPath = {
        let path = CGMutablePath()
        let r = side * 0.2237
        let smooth: CGFloat = 0.6
        let p = (1 + smooth) * r
        let beta = CGFloat.pi * smooth / 4
        let arc = sin(.pi / 4 - beta) * r * sqrt(2)
        let c = r * tan(beta / 2) * cos(beta)
        let d = c * tan(beta)
        let b = (p - arc - c - d) / 3
        let x = side - p
        path.move(to: CGPoint(x: x, y: 0))
        for i in 0..<4 {
            let t = CGAffineTransform(translationX: side / 2, y: side / 2)
                .rotated(by: CGFloat(i) * .pi / 2).translatedBy(x: -side / 2, y: -side / 2)
            path.addLine(to: CGPoint(x: x, y: 0), transform: t)
            path.addCurve(to: CGPoint(x: x + 3 * b + c, y: d),
                          control1: CGPoint(x: x + 2 * b, y: 0), control2: CGPoint(x: x + 3 * b, y: 0), transform: t)
            path.addArc(center: CGPoint(x: side - r, y: r), radius: r, startAngle: -.pi / 2 + beta,
                        endAngle: -beta, clockwise: false, transform: t)
            path.addCurve(to: CGPoint(x: side, y: p),
                          control1: CGPoint(x: side, y: p - 3 * b), control2: CGPoint(x: side, y: p - 2 * b), transform: t)
        }
        path.closeSubpath()
        return path.copy()!
    }()

    static func draw(_ ctx: CGContext, small: Bool, phase: CGFloat = 0, energy: CGFloat = 0, masked: Bool = true) {
        let u: CGFloat = small ? 64 : 32
        let gap = u * (1 + 0.20 * energy * sin(phase))
        let half = side / 2
        let first = half + gap / 2
        let second = first + side / 4
        let center = (first + second) / 2
        let radius = 160 + 11 * energy * sin(phase - .pi / 3)
        let rects = [
            CGRect(x: 0, y: 0, width: first, height: side),
            CGRect(x: first, y: 0, width: side - first, height: first),
            CGRect(x: second, y: first, width: side - second, height: side - first),
            CGRect(x: first, y: second, width: second - first, height: side - second),
        ]
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if masked {
            ctx.addPath(outline)
            ctx.clip()
        }
        for (i, rect) in rects.enumerated() {
            ctx.setFillColor(tiles[i])
            ctx.fill(rect)
        }
        ctx.setStrokeColor(Aizuri.Ink.washi)
        ctx.setLineWidth(gap)
        ctx.setLineCap(.butt)
        ctx.strokeLineSegments(between: [
            CGPoint(x: first, y: 0), CGPoint(x: first, y: side),
            CGPoint(x: first, y: first), CGPoint(x: side, y: first),
            CGPoint(x: second, y: first), CGPoint(x: second, y: side),
            CGPoint(x: first, y: second), CGPoint(x: second, y: second),
        ])
        func disk(_ r: CGFloat, _ ink: CGColor) {
            ctx.setFillColor(ink)
            ctx.fillEllipse(in: CGRect(x: center - r, y: center - r, width: 2 * r, height: 2 * r))
        }
        disk(radius + gap, Aizuri.Ink.washi)
        disk(radius, Aizuri.Ink.seal)
    }
}

struct Prism: View {
    var moving = false
    var engaged = false
    var icon = false
    var styleOverride: OddotStyle? = nil
    @Environment(\.oddotStyle) private var style

    var body: some View {
        switch (styleOverride ?? style).palette.artwork {
        case .woodblock: PlateMark(moving: moving, engaged: engaged, icon: icon)
        case .ribbon: RibbonMark(moving: moving, engaged: engaged, icon: icon)
        }
    }
}

private struct PlateMark: View {
    var moving = false
    var engaged = false
    var icon = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.controlActiveState) private var active

    var body: some View {
        let animate = moving && !icon && !reduce && active != .inactive
        TimelineView(.animation(minimumInterval: engaged ? 1 / 30 : 1 / 24, paused: !animate)) { frame in
            let t = frame.date.timeIntervalSinceReferenceDate * (engaged ? 2.9 : 1.35)
            Canvas { context, size in
                let side = min(size.width, size.height)
                let scale = side / AizuriPlate.side
                context.withCGContext { ctx in
                    ctx.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                    ctx.scaleBy(x: scale, y: scale)
                    AizuriPlate.draw(ctx, small: side <= 32, phase: t, energy: animate ? (engaged ? 1 : 0.52) : 0)
                }
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

/// A closed ribbon built from parallel, gently twisted contours.
private struct RibbonMark: View {
    var moving = false
    var engaged = false
    var icon = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlActiveState) private var active

    var body: some View {
        TimelineView(
            .animation(minimumInterval: icon ? 1 / 60 : (engaged ? 1 / 36 : 1 / 24), paused: !moving || reduce || active == .inactive)
        ) { frame in
            let t = (moving && !reduce && active != .inactive
                ? (frame.date.timeIntervalSinceReferenceDate * (engaged ? 1.4 : Double.pi / 4)).truncatingRemainder(dividingBy: 2 * .pi)
                : 0)
            Canvas(rendersAsynchronously: moving) { ctx, size in
                let side = min(size.width, size.height)
                let inset = min(0.012, max(0.0, (22.0 - Double(side)) * 0.002))
                let radius = min(size.width, size.height) * (icon ? 0.48 : 0.47 - inset)
                let dark = scheme == .dark
                ctx.translateBy(x: size.width / 2, y: size.height / 2)
                ctx.scaleBy(x: radius, y: radius)
                if !icon {
                    // Leave a clear pixel at the right edge of tiny sidebar glyphs.
                    let offset = min(0.042, max(0, (22.0 - Double(side)) * 0.007))
                    ctx.translateBy(x: -25.0/340.8 - offset, y: 18.0/340.8)
                }
                let full = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
                let base: [Color] = [
                    Color(red: 0.13, green: 0.52, blue: 1), Color(red: 0.08, green: 0.88, blue: 0.99),
                    Color(red: 0.32, green: 0.57, blue: 1), Color(red: 0.26, green: 0.21, blue: 0.94),
                    Color(red: 0.62, green: 0.30, blue: 1), Color(red: 0.96, green: 0.58, blue: 0.95),
                    Color(red: 0.38, green: 0.39, blue: 1), Color(red: 0.13, green: 0.52, blue: 1),
                ]
                // For a bare mark use a transparent aperture and contrast against the host UI.
                let ink: [Color] = dark ? [
                    Color(red: 0.79, green: 0.74, blue: 1), Color(red: 0.17, green: 0.85, blue: 1),
                    Color(red: 0.59, green: 0.90, blue: 1), Color(red: 0.36, green: 0.53, blue: 1),
                    Color(red: 0.84, green: 0.74, blue: 1), Color(red: 0.79, green: 0.74, blue: 1)
                ] : [
                    Color(red: 0.32, green: 0.22, blue: 0.93), Color(red: 0.02, green: 0.62, blue: 0.84),
                    Color(red: 0.10, green: 0.44, blue: 0.99), Color(red: 0.19, green: 0.25, blue: 0.93),
                    Color(red: 0.56, green: 0.31, blue: 0.97), Color(red: 0.32, green: 0.22, blue: 0.93)
                ]
                let stops =
                    icon
                    ? [
                        Color(red: 0.92, green: 0.92, blue: 1), Color.cyan, Color.white,
                        Color(red: 0.59, green: 0.76, blue: 1), Color.white, Color(red: 0.92, green: 0.92, blue: 1),
                    ] : ink
                if icon {
                    ctx.fill(full, with: .radialGradient(
                        Gradient(colors: [.white.opacity(0.03), base[1].opacity(0.08), base[3].opacity(0.16), .clear]),
                        center: .zero, startRadius: 0.23, endRadius: 1))
                }
                let small = !icon && side <= 36
                let emphasis = min(1.0, max(0.0, (128.0 - Double(side)) / 92.0))
                let lineCount = small ? 28 : (moving && !icon ? 48 : 68)
                let points = small ? 100 : (moving && !icon ? 192 : 300)
                let sections = (0..<points).map { j in
                    RibbonSection(angle: Double(j) * (2 * Double.pi) / Double(points), time: t)
                }
                let gradient = Gradient(colors: stops)
                for k in 0..<lineCount {
                    let phase = 2 * Double.pi * Double(k) / Double(lineCount)
                    let current = phase + t + 0.08 * (sin(phase + t) - sin(phase))
                    var path = Path()
                    path.move(to: sections[0].point(current))
                    for section in sections.dropFirst() {
                        path.addLine(to: section.point(current))
                    }
                    path.closeSubpath()
                    let light = 0.5 + 0.5 * cos(phase + 1.05 + t)
                    let accent = 0.5 + 0.5 * sin(phase * 5 - t)
                    ctx.opacity = icon ? (0.40 + 0.065 * light) : (small ? 0.61 : 0.295 + 0.14 * emphasis + 0.105 * accent) + 0.075 * light
                    let shading = GraphicsContext.Shading.conicGradient(
                        gradient, center: .zero, angle: .radians(0.3896 + 0.21 * sin(t) + 0.25 * sin(phase - 1.42)))
                    ctx.stroke(path, with: shading, lineWidth: icon ? 1.21 / Double(lineCount) + 0.007 : (small ? 0.067 : (1.16 + 0.50 * emphasis) / Double(lineCount)))
                    if k % 3 == 0 {
                        ctx.opacity = icon ? 0.36 : 0.28
                        ctx.stroke(path, with: shading, lineWidth: 0.009)
                    }
                    if !icon && !small && k % 4 == 1 {
                        let gleam = Gradient(colors: [.clear, .white, .clear, .white.opacity(0.08), .white, .clear])
                        let line = GraphicsContext.Shading.conicGradient(gleam, center: .zero, angle: .radians(phase * 2.0 + t))
                        ctx.opacity = (dark ? 0.55 : 0.37) * (0.65 + 0.35 * accent)
                        ctx.stroke(path, with: line, lineWidth: 0.007)
                    }
                    if k % 17 == 0 && !small {
                        ctx.opacity = (icon || dark) ? 0.56 : 0.34
                        ctx.stroke(path, with: .color(.white), lineWidth: 0.0075)
                    }
                }
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

private struct RibbonSection {
    let x, y, inner, span: Double
    let twist, compression, tilt, first, second: Double

    // Both edges and all filaments are periodic on the same turn.
    // A passing swell reaches the inner and outer edges at different times.
    init(angle a: Double, time t: Double) {
        x = cos(a)
        y = sin(a)
        let b = a + 0.115 * sin(t)
        let c = a - 0.125 * sin(t)
        let r0 = 0.468 - 0.014 * x + 0.009 * y
        let r1 = 0.847 + 0.012 * x + 0.023 * y
        let swell = 0.027 * (cos(2 * a - t - 0.9) - cos(2 * a - 0.9))
        let slip = 0.021 * (sin(2 * a - t + 0.77) - sin(2 * a + 0.77))
        let ripple = 0.017 * (cos(3 * a - 2 * t - 0.7) - cos(3 * a - 0.7))
        let outer: Double
        outer = r1 + 0.072 * cos(2*b - 0.78) + 0.062 * cos(3*b + 0.27) - 0.038 * cos(4*b + 0.34) + swell
        inner = r0 + 0.063 * cos(2*c + 0.78) + 0.036 * cos(3*c - 1.31) - 0.03 * cos(4*c - 0.99) + slip + ripple
        twist = -0.59 * cos(b + 0.32) - 0.38 * sin(2*b)
        compression = 0.27
        tilt = -0.44
        first = -b
        second = b - 1.8
        span = outer - inner
    }

    func point(_ phase: Double) -> CGPoint {
        let gather = compression * sin(2 * phase + second) + tilt * cos(phase + first)
        let progress = 0.5 + 0.5 * cos(phase + twist + gather)
        let distance = inner + span * progress
        return CGPoint(x: 0.057 + distance * x, y: -0.055 + distance * y)
    }
}
