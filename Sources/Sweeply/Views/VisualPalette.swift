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
    static let background = color(light: 0xF3F6F4, dark: 0x121A17)
    static let card = color(light: 0xFFFFFF, dark: 0x1B2621)
    static let subtle = color(light: 0xE8F0EB, dark: 0x24342C)
    static let border = color(light: 0xD5E0D9, dark: 0x3A4E42)
    static let accent = color(light: 0x08795D, dark: 0x72E3B8)
    static let onAccent = color(light: 0xFFFFFF, dark: 0x092D20)
    static let warning = color(light: 0x885000, dark: 0xFFCA80)
    static let secondary = color(light: 0x53645A, dark: 0xB1C3B8)
}
