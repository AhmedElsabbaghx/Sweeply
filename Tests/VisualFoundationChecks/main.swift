// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AppKit

var count = 0, failures = 0
func expect(_ value: Bool, _ label: String) {
    count += 1
    if value { print("PASS \(label)") } else { failures += 1; print("FAIL \(label)") }
}
func rgba(_ color: NSColor, _ appearance: NSAppearance) -> [Double] {
    var result = [Double]()
    appearance.performAsCurrentDrawingAppearance {
        let resolved = color.usingColorSpace(.sRGB)!
        result = [Double(resolved.redComponent), Double(resolved.greenComponent), Double(resolved.blueComponent), Double(resolved.alphaComponent)]
    }
    return result
}
func contrast(_ foreground: NSColor, _ background: NSColor, appearance: NSAppearance) -> Double {
    let f = rgba(foreground, appearance), b = rgba(background, appearance)
    func luminance(_ values: [Double]) -> Double {
        let channels = values.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
    }
    let blended = (0..<3).map { f[$0] * f[3] + b[$0] * (1 - f[3]) }
    let a = luminance(blended), z = luminance(b)
    return (max(a, z) + 0.05) / (min(a, z) + 0.05)
}
for name in [NSAppearance.Name.aqua, .darkAqua] {
    let appearance = NSAppearance(named: name)!
    let button = contrast(SweeplyPalette.onAccent, SweeplyPalette.accent, appearance: appearance)
    expect(button >= 4.5, "Normal button text meets AA in \(name.rawValue): \(button)")
    let ink = contrast(SweeplyPalette.accentInk, SweeplyPalette.card, appearance: appearance)
    expect(ink >= 4.5, "Glass action text meets AA in \(name.rawValue): \(ink)")
    for (label, surface) in [("card", SweeplyPalette.card), ("background", SweeplyPalette.background), ("subtle", SweeplyPalette.subtle)] {
        expect(contrast(SweeplyPalette.secondary, surface, appearance: appearance) >= 4.5, "Secondary normal text meets AA on \(label) in \(name.rawValue)")
        expect(contrast(SweeplyPalette.warning, surface, appearance: appearance) >= 4.5, "Warning normal text meets AA on \(label) in \(name.rawValue)")
        expect(contrast(SweeplyPalette.accent, surface, appearance: appearance) >= 4.5, "Accent text and indicators meet AA on \(label) in \(name.rawValue)")
    }
}
let light = rgba(SweeplyPalette.background, NSAppearance(named: .aqua)!)
let dark = rgba(SweeplyPalette.background, NSAppearance(named: .darkAqua)!)
expect(light[0] > 0.9 && dark[0] < 0.1, "Palette actually adapts rather than resolving both appearances to one color")

func state(running: Bool = false, cancelling: Bool = false, restored: Bool = false, changed: Bool = false,
           outcome: ScanReport<[CleanGroup]>.Outcome? = nil) -> DashboardEvidence {
    .resolve(running: running, cancelling: cancelling, restored: restored, scopeChanged: changed, outcome: outcome)
}
expect(state() == .initial && !state().showsMeasuredBytes, "Initial page does not invent a zero-byte measurement")
expect(state(running: true, restored: true, outcome: .completed) == .scanning, "A new scan masks an earlier saved result")
expect(!state(running: true, outcome: .completed).showsMeasuredBytes, "Previous cleanup bytes are hidden while a new scan runs")
expect(state(running: true, cancelling: true) == .stopping, "Cancellation wait is distinct from scanning")
expect(state(restored: true, outcome: .completed) == .historical && !state(restored: true, outcome: .completed).hasCurrentResult, "Saved complete results never appear current")
expect(state(changed: true, outcome: .completed) == .scopeChanged && !state(changed: true, outcome: .completed).hasCurrentResult, "A changed scope cannot present complete current evidence")
expect(state(outcome: .partial) == .partial && state(outcome: .partial).needsAttention, "Partial reading remains explicitly qualified")
expect(state(outcome: .completed).hasCurrentResult, "A fresh completed scan can enter review")
let nothing = DashboardEvidence.resolve(running: false, cancelling: false, restored: false, scopeChanged: false, outcome: .completed, itemCount: 0)
expect(nothing == .nothingFound && !nothing.hasCurrentResult && nothing.showsMeasuredBytes, "A completed scan with no items does not ask for review")
expect(nothing.title.contains("مفيش"), "The empty title says there is nothing to review")
expect(nothing.message.contains("مش تقييم شامل"), "An empty result is not called a clean device")
expect(DashboardEvidence.resolve(running: false, cancelling: false, restored: false, scopeChanged: false, outcome: .partial, itemCount: 0) == .partial, "An empty partial scan stays partial")
expect(DashboardEvidence.resolve(running: false, cancelling: false, restored: true, scopeChanged: false, outcome: .completed, itemCount: 0) == .historical, "An empty saved scan stays historical")
expect(!state(outcome: .cancelled).showsMeasuredBytes && !state(outcome: .cancelled).hasCurrentResult, "Cancelled samples cannot become review measurements")
expect(state(restored: true, outcome: .partial).measurementLabel.contains("السابقة"), "Historical partial bytes remain labelled previous")
expect(state(outcome: .partial).measurementLabel.contains("قدرنا"), "Partial size is not represented as whole-device cleanup")
expect(DashboardDiskReading(total: 100, free: 25).usedFraction == 0.75, "Disk graphic derives its ratio from measured bytes")
expect(DashboardDiskReading(total: 100, free: 100).usedFraction == 0, "Empty disk remains a valid measurement")
expect(DashboardDiskReading(total: 100, free: 0).usedFraction == 1, "Full disk remains a valid measurement")
for reading in [DashboardDiskReading(total: 0, free: 0), .init(total: 100, free: -1), .init(total: 100, free: 101)] {
    expect(reading.usedFraction == nil, "Missing or invalid disk capacity is unknown, not healthy or empty")
}
print("\(count) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
