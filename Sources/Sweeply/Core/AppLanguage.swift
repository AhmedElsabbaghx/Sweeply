import Foundation

/// One persisted choice for the entire application, including the earlier status-card preference.
enum AppLanguage {
    static let preferenceKey = "runawayLanguage"
    static var english: Bool { UserDefaults.standard.string(forKey: preferenceKey) == "en" }
    static var locale: Locale { Locale(identifier: english ? "en_US" : "ar_EG") }

    static func text(_ arabic: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
        Self.english ? english() : arabic()
    }

    /// Digits in the app's language, so one screen never mixes ٦ and 6.
    static func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }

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
