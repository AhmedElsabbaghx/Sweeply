// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

// Shared glass surfaces and motion. Presentation only. Nothing here animates while the app is idle:
// the backdrop is static, the ring turns once on selection, and the capsule moves only during a scan.

/// The lit stage behind every pane.
struct GlassBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Theme.background
                Rectangle()
                    .fill(EllipticalGradient(colors: [Theme.glassGlow.opacity(0.42), .clear]))
                    .frame(width: 760, height: 380)
                    .rotationEffect(.degrees(-24))
                    .position(x: 70, y: 0)
                Rectangle()
                    .fill(EllipticalGradient(colors: [Theme.glassGlow.opacity(0.26), .clear]))
                    .frame(width: 820, height: 280)
                    .position(x: size.width / 2, y: size.height + 30)
                Circle()
                    .fill(RadialGradient(colors: [Theme.accent.opacity(0.12), .clear], center: .center, startRadius: 0, endRadius: 210))
                    .frame(width: 420, height: 420)
                    .position(x: size.width * 0.72, y: size.height * 0.62)
                Canvas { context, canvas in
                    let dot = Path(ellipseIn: CGRect(x: 0, y: 0, width: 1.2, height: 1.2))
                    for x in stride(from: 8.0, to: canvas.width, by: 16) {
                        for y in stride(from: canvas.height * 0.45, to: canvas.height, by: 16) {
                            context.fill(dot.offsetBy(dx: x, dy: y), with: .color(Theme.glassGlow.opacity(0.09)))
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// A frosted card. Lists use `glassRowBackground`, which skips the material so long results stay light.
    func glass(radius: CGFloat = 18, tint: Color? = nil) -> some View {
        modifier(GlassCard(radius: radius, tint: tint))
    }

    /// The bright inner edge of the main panel.
    func glowPanel(radius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.strokeBorder(Theme.accent.opacity(0.5), lineWidth: 8).blur(radius: 20).clipShape(shape))
        }
        .overlay(shape.strokeBorder(Theme.glassGlow.opacity(0.75)))
        .modifier(HoverSpotlight(radius: radius))
    }

    /// Sheets sit above the window, outside the pane's backdrop and button style.
    func glassSheet() -> some View {
        buttonStyle(GlassButtonStyle())
            .tint(Theme.accent)
            .background(GlassBackdrop())
    }

    func glassRowBackground(selected: Bool = false) -> some View {
        modifier(GlassRow(selected: selected))
    }
}

private struct FlatGlassKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Cards on the plain backdrop have nothing to blur. A flat fill looks the same there and spares
    /// a live blur per card every time a gauge moves.
    var flatGlass: Bool {
        get { self[FlatGlassKey.self] }
        set { self[FlatGlassKey.self] = newValue }
    }
}

private struct GlassCard: ViewModifier {
    let radius: CGFloat
    let tint: Color?
    @Environment(\.flatGlass) private var flat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            shape.fill(flat ? AnyShapeStyle(Theme.glassFill) : AnyShapeStyle(.ultraThinMaterial))
                .overlay(shape.fill(LinearGradient(colors: [Theme.glassFill, .clear], startPoint: .top, endPoint: .bottom)))
                .overlay { if let tint { shape.fill(tint.opacity(0.06)) } }
        }
        .overlay(shape.strokeBorder(tint?.opacity(0.42) ?? Theme.glassEdge))
        .modifier(HoverSpotlight(radius: radius))
    }
}

/// A soft light that follows the pointer across a card. It only exists while the pointer is inside.
struct HoverSpotlight: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var location: CGPoint?

    func body(content: Content) -> some View {
        content
            .overlay {
                if let location, !reduceMotion {
                    GeometryReader { proxy in
                        Circle()
                            .fill(RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .center, startRadius: 0, endRadius: 150))
                            .frame(width: 300, height: 300)
                            // Right-to-left layout mirrors `position`, but not the pointer location.
                            .position(x: layoutDirection == .rightToLeft ? proxy.size.width - location.x : location.x, y: location.y)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point):
                    if location == nil {
                        var entry = Transaction(animation: nil)
                        entry.disablesAnimations = true
                        withTransaction(entry) { location = point }
                    } else {
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.8)) { location = point }
                    }
                case .ended:
                    withAnimation(.easeOut(duration: 0.25)) { location = nil }
                }
            }
    }
}

/// List row glass. The fill and edge light up under the pointer; nothing moves, so scrolling stays steady.
private struct GlassRow: ViewModifier {
    let selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        content
            .onHover { hovered = $0 }
            .listRowBackground(
                shape.fill(selected ? Theme.accent.opacity(hovered ? 0.2 : 0.13) : hovered ? Theme.glassFill.opacity(2.4) : Theme.glassFill)
                    .overlay(shape.strokeBorder(selected || hovered ? Theme.accent.opacity(hovered ? 0.6 : 0.42) : Theme.glassEdge.opacity(0.55)))
                    .shadow(color: Theme.accent.opacity(hovered ? 0.18 : 0), radius: 9)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered)
                    .padding(.vertical, 3).padding(.horizontal, 6)
            )
            .listRowSeparator(.hidden)
    }
}

struct GlassButtonStyle: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View { GlassButton(configuration: configuration, selected: selected) }

    private struct GlassButton: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            configuration.label
                .font(.body.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(selected ? Theme.accent.opacity(lit ? 0.22 : 0.14) : lit ? Theme.glassFill.opacity(2.6) : Theme.glassFill, in: shape)
                .overlay(shape.strokeBorder(selected || lit ? Theme.accent.opacity(0.6) : Theme.glassEdge))
                .shadow(color: Theme.accent.opacity(lit ? 0.26 : 0), radius: 10)
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.42)
                .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.965 : lit ? 1.03 : 1)
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.62), value: configuration.isPressed)
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.6), value: lit)
                .onHover { hovered = $0 }
        }
        private var lit: Bool { hovered && isEnabled }
    }
}

/// The swap between panes: the old one blurs away and the new one settles in.
private struct PaneSwap: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.opacity(active ? 0 : 1).blur(radius: active ? 8 : 0).scaleEffect(active ? 0.992 : 1)
    }
}

extension AnyTransition {
    static func paneSwap(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .identity : .modifier(active: PaneSwap(active: true), identity: PaneSwap(active: false))
    }
}

/// Selected sidebar icon. One turn when it is selected, then still.
struct IridescentRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turn = 0.0
    private let colors: [Color] = [
        Color(red: 1, green: 0.88, blue: 0.6), Color(red: 1, green: 0.42, blue: 0.37), Color(red: 1, green: 0.31, blue: 0.64),
        Color(red: 0.48, green: 0.42, blue: 1), Color(red: 0.21, green: 0.72, blue: 1), Color(red: 0.33, green: 0.94, blue: 0.75),
        Color(red: 1, green: 0.88, blue: 0.6)
    ]
    var body: some View {
        Circle()
            .strokeBorder(AngularGradient(colors: colors, center: .center), lineWidth: 2)
            .rotationEffect(.degrees(turn))
            .shadow(color: Color(red: 0.55, green: 0.6, blue: 1).opacity(0.55), radius: 5)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.5)) { turn = 360 }
            }
            .accessibilityHidden(true)
    }
}

/// Scan capsule. It shows the inspected count, since a scan has no known total to make a percentage from.
struct ScanCapsule: View {
    var count: Int? = nil
    var width: CGFloat = 400
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        ZStack {
            Capsule().fill(Color(red: 0.03, green: 0.035, blue: 0.045))
            Circle().fill(Color(red: 0.16, green: 0.34, blue: 0.72).opacity(0.62))
                .frame(width: width * 0.62).blur(radius: 38)
                .offset(x: -width * 0.28 + (drift ? 34 : 0), y: drift ? 10 : -26)
            Circle().fill(Color(red: 0.69, green: 0.16, blue: 0.37).opacity(0.62))
                .frame(width: width * 0.62).blur(radius: 38)
                .offset(x: width * 0.28 - (drift ? 38 : 0), y: drift ? -6 : -30)
            Ellipse().fill(RadialGradient(colors: [Color.black.opacity(0.7), .clear], center: .center, startRadius: 0, endRadius: width * 0.34))
            VStack(spacing: 4) {
                if let count {
                    Text(count.formatted(.number.locale(AppLanguage.locale)))
                        .font(.system(size: width * 0.17, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(LinearGradient(colors: [.white, Color(white: 0.72), Color(white: 0.56)], startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(0.65), radius: 1, y: 2)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Text(AppLanguage.text("عنصر اتراجع", "Items inspected")).font(.callout.weight(.semibold)).foregroundStyle(Color(white: 0.9))
                } else {
                    ProgressView().controlSize(.large).colorScheme(.dark)
                }
            }
            .padding(.horizontal, 28)
        }
        .frame(width: width, height: width * 0.56)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.22)))
        .environment(\.layoutDirection, AppLanguage.layoutDirection)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 6).repeatForever(autoreverses: true)) { drift = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count.map { AppLanguage.text("الفحص شغّال، اتراجع ", "Scanning, inspected ") + AppLanguage.items($0) } ?? AppLanguage.text("الشغل جاري", "Working"))
    }
}

/// Sidebar with a selection pill that slides between rows. Arrows move the selection, as the native list did.
struct GlassSidebar: View {
    @Binding var selection: Pane?
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hoveredPane: Pane?

    private let sections: [(String, [Pane])] = [
        (AppLanguage.text("نظرة عامة", "Overview"), [.smart, .advisor, .care, .monitor, .history]),
        (AppLanguage.text("تنظيف", "Cleanup"), [.junk, .browserCache, .premiereCache, .large, .duplicates]),
        (AppLanguage.text("المساحة والتطبيقات", "Storage and Apps"), [.spaceLens, .trash, .uninstaller, .login])
    ]
    private var current: Pane { selection ?? .smart }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                brand
                ForEach(sections, id: \.0) { section in
                    Text(section.0).font(.caption).foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 3)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(section.1) { row($0) }
                }
            }
            .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 12)
        }
        // The automatic title bar inset drew the rows 71 points below where they take clicks.
        .ignoresSafeArea(.container, edges: .top)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard press.modifiers.intersection([.control, .option, .command]).isEmpty else { return .ignored }
            let order = sections.flatMap(\.1)
            guard let index = order.firstIndex(of: current) else { return .ignored }
            let next = index + (press.key == .downArrow ? 1 : -1)
            guard order.indices.contains(next) else { return .handled }
            selection = order[next]
            return .handled
        }
        .animation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.74), value: current)
        .onAppear { focused = true }
    }

    private var brand: some View {
        HStack(spacing: 12) {
            LogoMark(size: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Sweeply").font(.headline)
                Text(AppLanguage.text("ماكك نضيف وخفيف", "A clean, light Mac")).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 4).padding(.bottom, 2)
    }

    private func row(_ pane: Pane) -> some View {
        let isOn = pane == current
        let lit = hoveredPane == pane
        return Button {
            selection = pane
            focused = true
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    if isOn {
                        Circle().fill(Theme.glassFill)
                        IridescentRing()
                    }
                    Image(systemName: pane.symbol).font(.system(size: 13, weight: isOn ? .semibold : .regular)).accessibilityHidden(true)
                        .foregroundStyle(lit && !isOn ? Theme.accent : isOn ? Color.primary : Theme.secondaryText)
                }
                .frame(width: 28, height: 28)
                .scaleEffect(lit && !reduceMotion ? 1.18 : 1)
                Text(AppLanguage.localized(pane.title)).lineLimit(1).font(.callout.weight(isOn ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isOn || lit ? Color.primary : Theme.secondaryText)
            .offset(x: lit && !isOn && !reduceMotion ? -4 : 0)
            .padding(.horizontal, 7)
            .frame(height: 37)
            .background {
                if isOn {
                    Capsule().fill(Theme.glassFill)
                        .overlay(Capsule().strokeBorder(Theme.glassEdge))
                        .matchedGeometryEffect(id: "selection", in: pill)
                } else if lit {
                    Capsule().fill(Theme.glassFill).transition(.opacity)
                }
            }
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: lit)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredPane = pane } else if hoveredPane == pane { hoveredPane = nil }
        }
        .help(pane.subtitle)
        .accessibilityLabel(pane.title)
        .accessibilityHint(pane.subtitle)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
