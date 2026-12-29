// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit

/// Adaptive semantic colors. This file has no app/model dependency, so contrast can be checked directly.
enum SweeplyPalette {
    static func color(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            rgb(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }
    static func rgb(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    static func translucent(light: UInt32, _ lightAlpha: CGFloat, dark: UInt32, _ darkAlpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark).withAlphaComponent(darkAlpha) : rgb(light).withAlphaComponent(lightAlpha)
        }
    }
    static let background = color(light: 0xF3F6F4, dark: 0x0B0D0D)
    static let card = color(light: 0xFFFFFF, dark: 0x171A19)
    static let subtle = color(light: 0xE8F0EB, dark: 0x202423)
    static let border = color(light: 0xD5E0D9, dark: 0x3A403E)
    static let accent = color(light: 0x08795D, dark: 0x5FF0B0)
    static let onAccent = color(light: 0xFFFFFF, dark: 0x06281A)
    /// Text on the tinted glass action button.
    static let accentInk = color(light: 0x04503D, dark: 0xD9FFEE)
    static let glassFill = translucent(light: 0xFFFFFF, 0.55, dark: 0xFFFFFF, 0.05)
    static let glassEdge = translucent(light: 0x000000, 0.14, dark: 0xFFFFFF, 0.22)
    static let glassGlow = translucent(light: 0xFFFFFF, 0.9, dark: 0xFFFFFF, 0.4)
    static let warning = color(light: 0x885000, dark: 0xFFCA80)
    static let secondary = color(light: 0x53645A, dark: 0xADB3B0)
}
