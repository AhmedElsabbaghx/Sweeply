// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Combine
import SwiftUI

/// Drives the panel's motion. `isOpen` moves the whole panel; `revealed` lets the tiles follow it in
/// and is only reset once the panel is off screen, so closing never shows tiles leaving one by one.
@MainActor
final class MenuPanelPresentation: ObservableObject {
    @Published var isOpen = false
    @Published var revealed = false
    /// Horizontal position of the menu bar icon across the panel, so the panel grows out of it.
    @Published var anchorX: CGFloat = 0.5
}

/// The menu bar icon and its panel.
///
/// `MenuBarExtra` sizes its own window and keeps the tallest height it ever needed, which left empty
/// bands above and below the content after an alert went away. Here the window is a transparent
/// canvas under the icon and only the content is drawn, so there is no window edge to go stale.
@MainActor
final class MenuPanelController: NSObject, NSWindowDelegate {
    static let shared = MenuPanelController()

    /// Room around the content for its shadow.
    static let margin: CGFloat = 30
    static let gap: CGFloat = 6
    static let closeDuration = 0.14

    private let presentation = MenuPanelPresentation()
    private var item: NSStatusItem?
    private var panel: MenuPanel?
    private var outsideClicks: Any?
    private var closing: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    func start(model: AppModel) {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.behavior = .removalAllowed
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        self.item = item

        let defaults = UserDefaults.standard
        item.isVisible = defaults.bool(forKey: Prefs.menuBar)
        defaults.publisher(for: \.menuBarEnabled).removeDuplicates().receive(on: RunLoop.main).sink { [weak self] shown in
            guard let self, let item = self.item, item.isVisible != shown else { return }
            if !shown { self.close() }
            item.isVisible = shown
        }.store(in: &subscriptions)
        // Dragging the icon out of the menu bar is the same choice as the switch in Settings.
        item.publisher(for: \.isVisible).dropFirst().receive(on: RunLoop.main).sink { shown in
            if defaults.bool(forKey: Prefs.menuBar) != shown { defaults.set(shown, forKey: Prefs.menuBar) }
        }.store(in: &subscriptions)
        model.watcher.$issues.combineLatest(defaults.publisher(for: \.runawayLanguage)).receive(on: RunLoop.main).sink { [weak self] issues, _ in
            self?.showIcon(issues.first)
        }.store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification).sink { [weak self] _ in
            Task { @MainActor in self?.close() }
        }.store(in: &subscriptions)
    }

    private func showIcon(_ issue: HealthIssue?) {
        let title = issue?.localizedTitle(english: AppLanguage.english) ?? "Sweeply"
        let image = NSImage(systemSymbolName: issue == nil ? "sparkles" : "exclamationmark.triangle.fill", accessibilityDescription: title)
        image?.isTemplate = true
        item?.button?.image = image
        item?.button?.setAccessibilityLabel(title)
    }

    @objc private func toggle() { presentation.isOpen ? close() : open() }

    func open() {
        guard let button = item?.button, let iconWindow = button.window, let screen = iconWindow.screen ?? NSScreen.main else { return }
        closing?.cancel()
        closing = nil
        let panel = panel ?? makePanel()
        self.panel = panel

        let icon = iconWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let frame = Self.canvas(icon: icon, visible: screen.visibleFrame)
        presentation.anchorX = (icon.midX - frame.minX) / frame.width
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        watchOutsideClicks()
        // The first frame is drawn closed, then the motion starts from it.
        DispatchQueue.main.async { [self] in
            button.highlight(true)
            presentation.isOpen = true
            presentation.revealed = true
        }
    }

    func close() {
        guard panel?.isVisible == true, closing == nil else { return }
        presentation.isOpen = false
        item?.button?.highlight(false)
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        closing = Task { [self] in
            try? await Task.sleep(for: .seconds(Self.closeDuration))
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
            presentation.revealed = false
            closing = nil
        }
    }

    /// From the icon down to the bottom of the screen, kept inside its sides. Empty parts are transparent.
    static func canvas(icon: CGRect, visible: CGRect) -> CGRect {
        let width = MenuBarView.width + margin * 2
        let left = visible.minX + 8 - margin
        let right = max(left, visible.maxX - 8 + margin - width)
        let x = min(max(icon.midX - width / 2, left), right)
        return CGRect(x: x, y: visible.minY, width: width, height: max(icon.minY - visible.minY, 0))
    }

    private func makePanel() -> MenuPanel {
        let panel = MenuPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        let root = MenuPanelRoot(presentation: presentation, watcher: AppModel.shared.watcher) { [weak self] in self?.close() }
            .environmentObject(AppModel.shared)
        let host = NSHostingView(rootView: root)
        // The canvas follows the screen, never the content.
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func watchOutsideClicks() {
        guard outsideClicks == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.closeUnlessConfirming() }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // A confirmation takes key status before it is attached, so look once it has settled.
        DispatchQueue.main.async { [weak self] in self?.closeUnlessConfirming() }
    }

    private func closeUnlessConfirming() {
        guard let panel, panel.attachedSheet == nil, !panel.isKeyWindow, NSApp.modalWindow == nil else { return }
        close()
    }
}

extension UserDefaults {
    // Names match the stored keys, which is what makes them observable.
    @objc dynamic var menuBarEnabled: Bool { bool(forKey: Prefs.menuBar) }
    @objc dynamic var runawayLanguage: String? { string(forKey: AppLanguage.preferenceKey) }
}

private final class MenuPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private struct MenuPanelRoot: View {
    @ObservedObject var presentation: MenuPanelPresentation
    let watcher: HealthWatcher
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let open = presentation.isOpen
        MenuBarView(watcher: watcher)
            .modifier(AppLanguageEnvironment())
            .environment(\.panelRevealed, presentation.revealed)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.glassEdge).allowsHitTesting(false))
            .background(shape.fill(Theme.background).shadow(color: .black.opacity(0.34), radius: 14, y: 7))
            .animation(open ? .easeOut(duration: 0.16) : .easeIn(duration: MenuPanelController.closeDuration)) {
                $0.opacity(open ? 1 : 0)
            }
            .animation(reduceMotion ? nil : open ? .spring(response: 0.36, dampingFraction: 0.72) : .easeIn(duration: MenuPanelController.closeDuration)) {
                $0.scaleEffect(open || reduceMotion ? 1 : 0.88, anchor: UnitPoint(x: presentation.anchorX, y: 0))
                    .offset(y: open || reduceMotion ? 0 : -10)
            }
            .padding(.top, MenuPanelController.gap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true))
            // The panel sits under a real icon, so its position never mirrors; its content sets its own direction.
            .environment(\.layoutDirection, .leftToRight)
    }
}

private struct PanelRevealedKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var panelRevealed: Bool {
        get { self[PanelRevealedKey.self] }
        set { self[PanelRevealedKey.self] = newValue }
    }
}

/// Tiles rise into place one after another behind the opening panel.
private struct PanelReveal: ViewModifier {
    let index: Int
    @Environment(\.panelRevealed) private var revealed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = revealed || reduceMotion
        content.animation(shown && !reduceMotion ? .spring(response: 0.42, dampingFraction: 0.78).delay(0.04 + Double(index) * 0.035) : nil) {
            $0.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 16)
        }
    }
}

extension View {
    func panelReveal(_ index: Int) -> some View { modifier(PanelReveal(index: index)) }
}
