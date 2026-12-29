// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SwiftUI

/// Reports whether the hosting window can be seen at all.
/// `onDisappear` is not enough: the menu-bar panel and a hidden app both keep their SwiftUI views alive,
/// so live readings kept running for windows nobody could see.
private struct WindowVisibilityReader: NSViewRepresentable {
    let action: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> VisibilityView {
        let view = VisibilityView()
        view.action = action
        return view
    }

    func updateNSView(_ view: VisibilityView, context: Context) { view.action = action }

    static func dismantleNSView(_ view: VisibilityView, coordinator: ()) { view.stop() }

    final class VisibilityView: NSView {
        var action: (@MainActor (Bool) -> Void)?
        private var reported: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(changed),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            changed()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        @objc private func changed() {
            // Deferred so SwiftUI state never changes in the middle of a view update.
            Task { @MainActor [weak self] in self?.report() }
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) == true
            guard reported != visible else { return }
            reported = visible
            action?(visible)
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            action = nil
        }
    }
}

extension View {
    /// Called with the first known state, then on every change: hidden app, closed panel, minimized or fully covered window.
    func onWindowVisibilityChange(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        background(WindowVisibilityReader(action: action).accessibilityHidden(true))
    }
}

/// One update a second while visible, and a single entry while paused.
struct PausableSecondSchedule: TimelineSchedule {
    let paused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        paused ? AnySequence([startDate]) : AnySequence(PeriodicTimelineSchedule(from: startDate, by: 1).entries(from: startDate, mode: mode))
    }
}
