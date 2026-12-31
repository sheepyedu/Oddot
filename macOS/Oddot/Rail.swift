import SwiftUI

struct Rail: View {
    @EnvironmentObject var app: OddotStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    private var flow: Bool { app.visualStyle == .flow }
    @Namespace private var selection
    @ObservedObject private var permissions = SystemPermissionStatus.shared
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover: SidebarLink?
    @State private var delete: UUID?
    @State private var scroll = ScrollPosition()
    var body: some View {
        VStack(spacing: 0) {
            // Reserve the left side of the native title bar for the window controls.
            HStack(spacing: 0) {
                Color.clear.frame(minWidth: 100)
                    .contentShape(Rectangle()).gesture(WindowDragGesture())
                    .accessibilityHidden(true)
                UpdateButton()
            }
            .frame(height: 43)
            .padding(.trailing, 7)
            HStack(spacing: flow ? 8 : 2) {
                Button {
                    app.openChat()
                } label: {
                    HStack(spacing: 8) {
                        Prism().frame(width: 32, height: 32)
                        Text(app.t("奇异点", "Oddot")).font(.system(size: flow ? 20 : 21, weight: .semibold, design: flow ? .rounded : .default))
                            .tracking(flow ? 0 : -0.6).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Aizuri.ink)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("rail.newChat")
                    .help(app.t("回到首页或继续草稿", "Home or resume draft"))
                    .accessibilityLabel(app.t("回到首页或继续草稿", "Home or resume draft"))
                Spacer(minLength: 0)
                Button {
                    app.editSidebar = true
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(
                        .secondary
                    )
                    .frame(width: 26, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help(app.t("编辑侧边栏", "Edit sidebar")).accessibilityLabel(
                    app.t("编辑侧边栏", "Edit sidebar"))
                ToolGlyph("sidebar.left", app.t("收起侧边栏", "Hide sidebar")) { app.collapsed = true }
            }.padding(.horizontal, 7).padding(.bottom, 18)
            if app.showsFirstDreamShortcut {
                DreamButton(compact: false).padding(.horizontal, 5).padding(.bottom, 12)
            }
            Button {
                app.showSearch = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    Text(app.t("搜索", "Search"))
                    Spacer()
                    Text("⌘ F").font(.system(size: 11, weight: .medium, design: flow ? .rounded : .monospaced)).padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(flow ? Color.primary.opacity(0.055) : Aizuri.well, in: .rect(cornerRadius: flow ? 5 : 4))
                }.foregroundStyle(Aizuri.secondary).padding(.horizontal, flow ? 12 : 10).frame(height: flow ? 33 : 34)
                    .background {
                        if flow { RoundedRectangle(cornerRadius: 11).fill(Color.primary.opacity(0.046)) }
                        else { Color.clear.printSurface(Aizuri.field, radius: 7) }
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal, flow ? 5 : 0).padding(.bottom, flow ? 19 : 16)
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 2) {
                        ForEach(app.sidebar.visible) { page in
                            let isActive = app.sidebarSelection == page
                            Button {
                                app.navigate(page)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: page.symbol).font(.system(size: 16, weight: .medium))
                                        .frame(width: 20).foregroundStyle(
                                            flow ? (page.tint ?? Color.primary.opacity(isActive ? 1 : 0.72)) : (isActive ? Aizuri.onAction : (page.tint ?? Aizuri.secondary)))
                                        .accessibilityHidden(true)
                                    Text(page.name(app.english)).font(
                                        .system(size: 14, weight: isActive ? .semibold : .regular))
                                    Spacer()
                                }
                                .foregroundStyle(flow ? Color.primary : (isActive ? Aizuri.onAction : Aizuri.ink))
                                .padding(.horizontal, 11).frame(height: flow ? 34 : 36)
                                .background {
                                    if isActive {
                                        RoundedRectangle(cornerRadius: flow ? 12 : 7, style: .continuous)
                                            .fill(flow ? (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)) : Aizuri.action)
                                            .matchedGeometryEffect(id: "rail", in: selection)
                                    } else if hover == page {
                                        RoundedRectangle(cornerRadius: flow ? 12 : 7).fill(flow ? Color.primary.opacity(0.045) : Aizuri.selected)
                                    }
                                }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(page.name(app.english)))
                            .accessibilityAddTraits(isActive ? .isSelected : [])
                            .accessibilityRemoveTraits(isActive ? [] : .isSelected)
                            .onHover { hover = $0 ? page : nil }
                            .contextMenu {
                                Button(app.t("编辑侧边栏…", "Edit sidebar…")) { app.editSidebar = true }
                                if page != .page(.oddot) {
                                    Button(app.t("从侧边栏移除", "Remove from sidebar")) { app.toggleShortcut(page) }
                                }
                            }
                        }
                    }
                    .animation(reduce ? nil : .smooth(duration: 0.20), value: app.sidebar.visible)
                    .animation(reduce ? nil : .smooth(duration: 0.20), value: app.sidebarSelection)
                    if flow { Divider().opacity(0.55).padding(.horizontal, 10).padding(.vertical, 20) }
                    else { Rectangle().fill(Aizuri.outline.opacity(0.65)).frame(height: 1)
                        .padding(.horizontal, 8).padding(.vertical, 18).accessibilityHidden(true) }
                    ChatLibraryView(delete: $delete)
                }.padding(.bottom, 12)
                // Keep row buttons out of the thumb's hit area. The rail's
                // outer 12 pt padding separately reserves its resize boundary.
                .padding(.trailing, OddotScrollerMetrics.hitWidth)
            }
                .scrollBounceBehavior(.basedOnSize)
                .scrollPosition($scroll)
                .oddotVerticalScroller($scroll)
                .frame(maxHeight: .infinity)
            if flow { Divider().opacity(0.4).padding(.horizontal, 10).padding(.bottom, 5) }
            else { Spacer().frame(height: 6) }
            Button {
                app.showSettings = true
            } label: {
                HStack(spacing: 10) {
                    IdentityAvatar(size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.userName.isEmpty ? app.t("个人空间", "Personal") : app.userName).font(
                            .system(size: 13, weight: .semibold)
                        ).lineLimit(1).truncationMode(.middle)
                        if let state = permissions.snapshot, permissions.needsReview {
                            Text(state.summary(app.english)).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Aizuri.warning).lineLimit(1).minimumScaleFactor(0.82)
                        } else {
                            Text(app.account?.signedIn == true
                                 ? "Codex · " + (app.account?.plan?.capitalized ?? app.t("已登录", "Signed in"))
                                 : app.t("账户设置", "Account"))
                                .font(.system(size: 11)).foregroundStyle(Aizuri.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: "gearshape").font(.system(size: 15)).foregroundStyle(Aizuri.secondary)
                        .overlay(alignment: .topTrailing) { SettingsPermissionBadge().offset(x: 6, y: -5) }
                }.padding(.horizontal, 10).frame(height: flow ? 50 : 54)
                    .background { if !flow { Color.clear.printSurface(Aizuri.field, radius: 8) } }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(app.t("个人空间与设置", "Personal space & settings"))
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
        .background {
            // A continuous surface behind the title bar avoids the old floating rim crossing the traffic lights.
            ZStack {
                if flow && !opaque {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay(Color(white: scheme == .dark ? 0.116 : 0.957).opacity(0.87))
                } else { Aizuri.rail }
            }.ignoresSafeArea(.container, edges: .top)
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(flow ? Color.primary.opacity(0.065) : Aizuri.gutter).frame(width: flow ? 1 : 4).allowsHitTesting(false)
        }
        .alert(
            app.t("删除这段对话？", "Delete this chat?"),
            isPresented: Binding(get: { delete != nil }, set: { if !$0 { delete = nil } })
        ) {
            Button(app.t("取消", "Cancel"), role: .cancel) {}
            Button(app.t("删除", "Delete"), role: .destructive) { if let delete { app.removeChat(delete) } }
        }
    }
}

/// Insets and rubber-banding belong to the scroll view, not to individual rows.
/// Use the available thumb travel even when the minimum thumb size takes effect.
struct OddotScrollerMetrics: Equatable {
    let extent: CGFloat
    let fraction: CGFloat
    let progress: CGFloat

    init(viewport: CGFloat = 0, content: CGFloat = 0, offset: CGFloat = 0) {
        extent = max(0, content - viewport)
        fraction = content > 0 ? min(1, max(0, viewport / content)) : 1
        progress = extent > 0 ? min(1, max(0, offset / extent)) : 0
    }

    init(_ g: ScrollGeometry) {
        self.init(viewport: g.containerSize.height,
                  content: g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom,
                  offset: g.contentOffset.y + g.contentInsets.top)
    }

    static let hitWidth: CGFloat = 10
    func thumb(_ height: CGFloat) -> CGRect {
        let length = min(height, max(24, height * fraction))
        return CGRect(x: 0, y: progress * (height - length), width: Self.hitWidth, height: length)
    }
}

extension View {
    /// Shares the scroll view's position binding so find, history jumps and
    /// follow-on-stream continue to use one source of truth.
    func oddotVerticalScroller(_ position: Binding<ScrollPosition>,
                               onSeek: ((Bool) -> Void)? = nil) -> some View {
        modifier(OddotVerticalScroller(position: position, onSeek: onSeek))
    }
}

private struct OddotVerticalScroller: ViewModifier {
    @Binding var position: ScrollPosition
    let onSeek: ((Bool) -> Void)?
    @State private var metrics = OddotScrollerMetrics()
    @State private var hovered = false
    // GestureState may reset before onEnded. Keep the grab until the release
    // is handled and use GestureState only to detect cancelled gestures.
    @State private var grab: Grab?
    @GestureState private var dragging = false

    private struct Grab {
        let fraction: CGFloat
        let extent: CGFloat

        init(_ y: CGFloat, in thumb: CGRect, extent: CGFloat) {
            self.extent = extent
            // Track clicks center the thumb. On a long lazy list a measured row
            // may change its size during a drag, so keep a proportion, not points.
            fraction = thumb.height > 0 && (thumb.minY...thumb.maxY).contains(y)
                ? (y - thumb.minY) / thumb.height : 0.5
        }
    }

    func body(content: Content) -> some View {
        // .hidden still installs a 17 pt NSScroller when "Always" is selected.
        content.scrollIndicators(.never, axes: .vertical)
            .onScrollGeometryChange(for: OddotScrollerMetrics.self) { OddotScrollerMetrics($0) }
                action: { _, next in metrics = next }
            .overlay(alignment: .trailing) {
                if metrics.extent > 0 {
                    GeometryReader { proxy in
                        let thumb = metrics.thumb(proxy.size.height)
                        let travel = proxy.size.height - thumb.height
                        let active = hovered || grab != nil
                        ZStack(alignment: .top) {
                            Color.clear
                            Capsule().fill(.secondary.opacity(active ? 0.75 : 0.48))
                                .frame(width: active ? 5 : 3, height: thumb.height)
                                .offset(y: thumb.minY)
                        }
                        .contentShape(Rectangle())
                        .onHover { hovered = $0 }
                        .gesture(DragGesture(minimumDistance: 0)
                            .updating($dragging) { _, active, _ in active = true }
                            .onChanged { value in
                                let anchor = grab ?? Grab(value.startLocation.y, in: thumb, extent: metrics.extent)
                                if grab == nil { grab = anchor }
                                seek(value.location.y, anchor, thumb, travel)
                            }
                            .onEnded { value in
                                // Reconcile at most once after a remeasure. Never
                                // feed a geometry update directly back into scrolling.
                                defer { grab = nil }
                                guard let grab, grab.extent != metrics.extent else { return }
                                seek(value.location.y, grab, thumb, travel)
                            })
                    }
                    .onChange(of: dragging) { _, active in
                        if !active { grab = nil }
                    }
                    .frame(width: OddotScrollerMetrics.hitWidth)
                    .accessibilityHidden(true)
                }
            }
    }

    private func seek(_ y: CGFloat, _ anchor: Grab, _ thumb: CGRect, _ travel: CGFloat) {
        guard travel > 0, metrics.extent > 0 else { return }
        let fraction = min(1, max(0, (y - thumb.height * anchor.fraction) / travel))
        let offset = metrics.extent * fraction
        let bottom = metrics.extent - offset <= 0.5
        onSeek?(bottom)
        if bottom { position.scrollTo(edge: .bottom) }
        else if offset <= 0.5 { position.scrollTo(edge: .top) }
        else { position.scrollTo(y: offset) }
    }
}
