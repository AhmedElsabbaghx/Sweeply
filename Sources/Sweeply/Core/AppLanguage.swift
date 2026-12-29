// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// One persisted choice for the entire application, including the earlier status-card preference.
enum AppLanguage {
    static let preferenceKey = "runawayLanguage"
    static var english: Bool { UserDefaults.standard.string(forKey: preferenceKey) == "en" }
    /// Until someone picks a language in Settings, the app follows the Mac: Arabic where Arabic comes first, English everywhere else.
    static func forMac(_ preferred: [String] = Locale.preferredLanguages) -> String {
        guard let first = preferred.first, Locale(identifier: first).language.languageCode?.identifier == "ar" else { return "en" }
        return "ar"
    }
    static var locale: Locale { Locale(identifier: english ? "en_US" : "ar_EG@numbers=latn") }

    static func text(_ arabic: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
        Self.english ? english() : arabic()
    }

    /// Arabic uses the digits found in file names, sizes and versions, so one screen never mixes ٦ and 6.
    static func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }

    /// A name inside an Arabic sentence keeps its own direction. Without this "_cacache" reads "cacache_".
    static func isolated(_ name: String) -> String { "\u{2068}" + name + "\u{2069}" }

    /// The direction of a name shown on its own, taken from its first letter.
    static func readsRightToLeft(_ name: String) -> Bool {
        guard let letter = name.unicodeScalars.first(where: \.properties.isAlphabetic) else { return false }
        return (0x0590...0x08FF).contains(letter.value) || (0xFB1D...0xFEFC).contains(letter.value)
    }

    /// Arabic nouns change with the number: one, two, three to ten, then the rest. 103 follows 3.
    static func counted(_ count: Int, one: String, two: String, few: String, many: String) -> String {
        switch count {
        case 1: one
        case 2: two
        default: number(count) + " " + ((3...10).contains(count % 100) ? few : many)
        }
    }

    /// One word for one, another for the rest, as English needs.
    static func plural(_ count: Int, _ one: String, _ many: String) -> String { number(count) + " " + (count == 1 ? one : many) }

    static func items(_ count: Int) -> String {
        text(counted(count, one: "عنصر واحد", two: "عنصرين", few: "عناصر", many: "عنصر"), plural(count, "item", "items"))
    }

    /// A length of time in whole minutes, hours or days.
    static func duration(minutes: Int) -> String {
        guard minutes > 0 else { return text("أقل من دقيقة", "under a minute") }
        if minutes < 60 { return text(counted(minutes, one: "دقيقة", two: "دقيقتين", few: "دقايق", many: "دقيقة"), "\(minutes) min") }
        if minutes < 48 * 60 {
            let hours = minutes / 60, rest = minutes % 60
            let whole = text(counted(hours, one: "ساعة", two: "ساعتين", few: "ساعات", many: "ساعة"), "\(hours) h")
            return rest == 0 ? whole : whole + text(" و", " ") + duration(minutes: rest)
        }
        let days = minutes / 1440
        return text(counted(days, one: "يوم", two: "يومين", few: "أيام", many: "يوم"), plural(days, "day", "days"))
    }

    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().hour().minute().locale(locale))
    }

    /// Retained scan descriptions and journal messages keep their recorded text on disk.
    /// Translate only product descriptions at presentation, preserving captured paths and identities.
    static func localized(_ recorded: String) -> String {
        let language = english
        guard !recorded.isEmpty else { return recorded }
        let cacheKey = (language ? "en:" : "ar:") + recorded as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached as String }
        let translated = translate(recorded, english: language)
        cache.setObject(translated as NSString, forKey: cacheKey, cost: recorded.utf8.count + translated.utf8.count)
        return translated
    }

    private static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 512
        cache.totalCostLimit = 1_000_000
        return cache
    }()

    private struct Entry {
        let arabic: String
        let english: String
        let arabicPattern: NSRegularExpression?
        let englishPattern: NSRegularExpression?
        let arabicSlots: [Int]
        let englishSlots: [Int]

        init(arabic: String, english: String) {
            self.arabic = arabic
            self.english = english
            let a = Self.pattern(arabic)
            let e = Self.pattern(english)
            arabicPattern = a.0
            arabicSlots = a.1
            englishPattern = e.0
            englishSlots = e.1
        }

        private static func pattern(_ template: String) -> (NSRegularExpression?, [Int]) {
            let slot = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)
            let matches = slot.matches(in: template, range: NSRange(template.startIndex..., in: template))
            guard !matches.isEmpty else { return (nil, []) }
            var pattern = "^"
            var slots: [Int] = []
            var cursor = template.startIndex
            for match in matches {
                guard let range = Range(match.range, in: template),
                      let number = Range(match.range(at: 1), in: template),
                      let index = Int(template[number]) else { continue }
                pattern += NSRegularExpression.escapedPattern(for: String(template[cursor..<range.lowerBound]))
                pattern += "(.*?)"
                slots.append(index)
                cursor = range.upperBound
            }
            pattern += NSRegularExpression.escapedPattern(for: String(template[cursor...])) + "$"
            return (try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]), slots)
        }

        func translate(_ value: String, toEnglish: Bool) -> String? {
            let source = toEnglish ? arabic : english
            let destination = toEnglish ? english : arabic
            if value == source { return destination }
            let prefix = source.components(separatedBy: "{").first ?? source
            guard !prefix.isEmpty ? value.hasPrefix(prefix) : true else { return nil }
            let regex = toEnglish ? arabicPattern : englishPattern
            let slots = toEnglish ? arabicSlots : englishSlots
            guard let match = regex?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return nil }
            var values: [Int: String] = [:]
            for (offset, slot) in slots.enumerated() {
                guard let range = Range(match.range(at: offset + 1), in: value) else { return nil }
                let captured = String(value[range])
                if let previous = values[slot], previous != captured { return nil }
                values[slot] = captured
            }
            // Replace using a single pass so braces in a filename remain literal.
            let token = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)
            let matches = token.matches(in: destination, range: NSRange(destination.startIndex..., in: destination))
            var output = destination
            for match in matches.reversed() {
                guard let range = Range(match.range, in: output),
                      let number = Range(match.range(at: 1), in: destination),
                      let index = Int(destination[number]), let captured = values[index] else { return nil }
                output.replaceSubrange(range, with: captured)
            }
            return output
        }
    }

    private static let entries: [Entry] = {
        let bundled = Bundle.main.url(forResource: "AppTranslations", withExtension: "plist")
        let fixture = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AppTranslations.plist")
        guard let data = try? Data(contentsOf: bundled ?? fixture),
              let pairs = try? PropertyListDecoder().decode([String: String].self, from: data) else { return [] }
        // Prefer specific messages over short interpolated fragments.
        return pairs.map { Entry(arabic: $0.key, english: $0.value) }
            .sorted { $0.arabic.count > $1.arabic.count }
    }()

    private static func translate(_ value: String, english: Bool) -> String {
        if let result = entries.lazy.compactMap({ $0.translate(value, toEnglish: english) }).first { return result }
        // Compound historical messages retain their explicit line boundaries.
        if value.contains("\n") {
            return value.components(separatedBy: "\n").map { line in
                entries.lazy.compactMap { $0.translate(line, toEnglish: english) }.first ?? line
            }.joined(separator: "\n")
        }
        return value
    }
}
