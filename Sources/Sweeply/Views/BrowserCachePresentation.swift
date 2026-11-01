import Foundation

/// Why a whole browser cache result is for reading only.
enum BrowserReviewLock: Equatable, Sendable {
    case scanning, noResult, cancelled, scopeChanged

    var reason: String {
        switch self {
        case .scanning: "الفحص شغال، والاختيار بيتفتح لما يخلص."
        case .noResult: "مفيش نتيجة فحص حالية. حدّث الفحص الأول."
        case .cancelled: "الفحص اتلغى، فالنتيجة ناقصة وللقراءة بس. حدّث الفحص قبل أي نقل."
        case .scopeChanged: "الاستثناءات اتغيّرت بعد الفحص، فالنتيجة للقراءة بس. حدّث الفحص قبل أي نقل."
        }
    }

    static func current(isRunning: Bool, hasResult: Bool, outcome: ScanReport<BrowserCacheReport>.Outcome?, scopeChanged: Bool) -> Self? {
        if isRunning { return .scanning }
        if outcome == .cancelled { return .cancelled }
        if scopeChanged { return .scopeChanged }
        return hasResult ? nil : .noResult
    }
}

/// What one cache location may do now, and how to say so. Color is never the only signal.
struct BrowserRowPresentation: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case ready, neutral, warning }

    let canSelect: Bool
    let statusTitle: String
    let tone: Tone
    let lockReasons: [String]
    let sizeText: String

    init(location: BrowserCacheLocation, browserRunning: Bool, lock: BrowserReviewLock?) {
        var reasons: [String] = []
        if let lock { reasons.append(lock.reason) }
        if let reason = Self.stateReason(location) { reasons.append(reason) }
        if browserRunning { reasons.append("المتصفح شغال دلوقتي. اقفله وحدّث الفحص.") }
        lockReasons = reasons
        canSelect = reasons.isEmpty && location.item != nil
        sizeText = Self.sizeText(location)
        switch location.state {
        case .ready:
            // A locked row must never keep saying it is ready.
            if browserRunning { statusTitle = "المتصفح شغال" }
            else if lock != nil { statusTitle = "للقراءة بس" }
            else if location.item == nil { statusTitle = "مش متاح" }
            else { statusTitle = location.state.title }
            tone = canSelect ? .ready : .warning
        case .missing:
            statusTitle = browserRunning ? "المتصفح شغال" : location.state.title
            tone = .warning
        case .empty:
            statusTitle = location.state.title; tone = .neutral
        case .excluded:
            statusTitle = location.state.title; tone = .neutral
        case .refused:
            statusTitle = "مرفوض"; tone = .warning
        default:
            statusTitle = location.state.title; tone = .warning
        }
    }

    private static func stateReason(_ location: BrowserCacheLocation) -> String? {
        switch location.state {
        case .ready: location.item == nil ? "مش متاح للمراجعة في النتيجة دي." : nil
        case .empty: "الفولدر فاضي، فمفيش حاجة تتنقل."
        case .partial: "قدرنا نقيس جزء منه بس، فحجمه الكامل مش معروف. ده مش معناه إنه نضيف."
        case .missing: "الفولدر مش موجود."
        case .unreadable: "مقدرناش نقراه، فمحتواه وحجمه مش معروفين. ده مش معناه إنه نضيف."
        case .excluded: "مستثنى من الفحص حسب إعداداتك."
        case .symbolicLink: "ده رابط رمزي، ومش بنتابعه ولا بننقله."
        case .unexpected: "محتواه مش متوقع لفولدر كاش، فاترفض كله."
        case .changed: "اتغيّر أثناء القياس. حدّث الفحص."
        case .refused(let reason): reason
        case .notMeasured: "الفحص وقف قبل ما يقيسه، فحجمه مش معروف. ده مش معناه إنه نضيف."
        }
    }

    private static func sizeText(_ location: BrowserCacheLocation) -> String {
        switch location.state {
        case .ready: location.size.bytes
        case .empty: "فاضي"
        case .partial, .changed, .unexpected, .notMeasured, .refused:
            location.size > 0 ? "المقاس " + location.size.bytes : "الحجم مش معروف"
        case .unreadable, .excluded, .symbolicLink, .missing: "الحجم مش معروف"
        }
    }

    /// One sentence for assistive technology; the path is exposed separately as the value.
    func spokenSummary(name: String) -> String {
        var parts = [name, statusTitle, sizeText]
        if canSelect { parts.append("متاح للمراجعة") } else { parts.append("مقفول: " + lockReasons.joined(separator: " ")) }
        return parts.joined(separator: "، ")
    }
}

/// Overall reading of a result. It never turns unknown into clean.
struct BrowserResultSummary: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case complete, partial, readOnly, noBrowsers }

    let kind: Kind
    let title: String
    let detail: String
    let counts: [String]

    init(report: BrowserCacheReport?, outcome: ScanReport<BrowserCacheReport>.Outcome?, lock: BrowserReviewLock?, runningBundleIDs: Set<String>) {
        let visible = (report?.browsers ?? []).filter { $0.status != .notFound }
        counts = Self.counts(visible, lock: lock, runningBundleIDs: runningBundleIDs)
        if let lock {
            kind = .readOnly; title = lock == .scanning ? "الفحص شغال" : "نتيجة للقراءة بس"; detail = lock.reason
        } else if visible.isEmpty {
            kind = .noBrowsers
            title = "مفيش متصفح مدعوم ظهر"
            detail = "ده يخص المسارات المدعومة بس، ومش معناه إن الجهاز مفيهوش كاش متصفحات."
        } else if outcome == .completed, report?.workLimitReached != true, visible.allSatisfy({ $0.status == .covered }) {
            kind = .complete
            title = "نتيجة مكتملة للمسارات المدعومة"
            detail = "ده يخص المسارات المعروفة لكل متصفح بس، مش كل ملفات المتصفح على الجهاز."
        } else {
            kind = .partial
            if report?.workLimitReached == true {
                title = "نتيجة جزئية"
                detail = "الفحص وصل لحده قبل قياس كل حاجة. اللي ماتقاسش مجهول، ومش معناه إنه نضيف."
            } else if outcome == .completed {
                // The scan finished; only browser coverage is limited, so the title must not contradict the status card.
                title = "تغطية محدودة للمتصفحات"
                detail = "الفحص خلص، لكن فيه أماكن في المتصفحات ماقدرناش نغطيها أو نقراها. المجهول مش معناه إنه نضيف."
            } else {
                title = "نتيجة جزئية"
                detail = "فيه أماكن ماقدرناش نغطيها أو نقراها. المجهول مش معناه إنه نضيف."
            }
        }
    }

    private static func counts(_ browsers: [BrowserCoverage], lock: BrowserReviewLock?, runningBundleIDs: Set<String>) -> [String] {
        var ready = 0, runningLocked = 0, partial = 0, unreadable = 0, excluded = 0, changed = 0, refused = 0
        for browser in browsers {
            for location in browser.locations {
                switch location.state {
                case .ready:
                    if location.item == nil { refused += 1 }
                    else if runningBundleIDs.contains(browser.browser.bundleID) { runningLocked += 1 }
                    else { ready += 1 }
                case .partial, .notMeasured: partial += 1
                case .unreadable: unreadable += 1
                case .excluded: excluded += 1
                case .changed: changed += 1
                case .symbolicLink, .unexpected, .refused: refused += 1
                case .empty, .missing: break
                }
            }
        }
        var lines: [String] = []
        func add(_ count: Int, _ label: String) { if count > 0 { lines.append("\(label): \(count)") } }
        add(ready, lock == nil ? "جاهز للمراجعة" : "كان جاهز وقت الفحص")
        add(runningLocked, "مقفول لأن المتصفح شغال")
        add(partial, "جزئي أو ماتقاسش")
        add(unreadable, "مش مقروء")
        add(excluded, "مستثنى")
        add(changed, "اتغيّر أثناء الفحص")
        add(refused, "مرفوض")
        let unsupported = browsers.filter { $0.status == .unsupported }.map(\.browser.name)
        if !unsupported.isEmpty { lines.append("مش مدعوم: " + unsupported.joined(separator: "، ")) }
        return lines
    }
}

/// Selection may only ever hold what can be moved right now.
enum BrowserSelection {
    static func toggled(_ selected: Set<String>, id: String, selectable: Set<String>) -> Set<String> {
        guard selectable.contains(id) else { return selected.intersection(selectable) }
        var next = selected.intersection(selectable)
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        return next
    }

    static func pruned(_ selected: Set<String>, selectable: Set<String>) -> Set<String> {
        selected.intersection(selectable)
    }

    /// The last check before the confirmation sheet and again before the move.
    static func blockMessage(lock: BrowserReviewLock?, selectedBrowsers: [BrowserCoverage], liveBundleIDs: Set<String>) -> String? {
        if let lock { return lock.reason }
        let names = selectedBrowsers.filter { liveBundleIDs.contains($0.browser.bundleID) }.map(\.browser.name)
        return names.isEmpty ? nil : names.joined(separator: "، ") + " شغال دلوقتي. اقفله وبعدين جرّب تاني."
    }
}

/// Complete text for one list row, shown in a bounded sheet instead of growing the window.
struct BrowserDetail: Identifiable, Equatable, Sendable {
    struct Section: Identifiable, Equatable, Sendable {
        let heading: String
        let body: String
        var isPath = false
        var id: String { heading }
    }

    let id: String
    let title: String
    let sections: [Section]

    var copyText: String {
        ([title] + sections.map { $0.heading + ":\n" + $0.body }).joined(separator: "\n\n")
    }

    static func rowID(browser: BrowserCoverage) -> String { "browser:" + browser.id }
    static func rowID(profile: BrowserProfile) -> String { "profile:" + profile.id }

    static func location(_ location: BrowserCacheLocation, profile: BrowserProfile, browser: BrowserCoverage,
                         browserRunning: Bool, lock: BrowserReviewLock?) -> Self {
        let row = BrowserRowPresentation(location: location, browserRunning: browserRunning, lock: lock)
        var sections = [Section(heading: "الاسم", body: location.name), Section(heading: "الحالة", body: row.statusTitle)]
        if !row.lockReasons.isEmpty { sections.append(.init(heading: "ليه مقفول", body: row.lockReasons.joined(separator: "\n"))) }
        sections.append(.init(heading: "الحجم وقت الفحص", body: row.sizeText))
        sections.append(.init(heading: "المتصفح", body: browser.browser.name))
        sections.append(.init(heading: "الملف الشخصي", body: profileName(profile)))
        sections.append(.init(heading: "المسار", body: location.url.path, isPath: true))
        return .init(id: location.id, title: location.name, sections: sections)
    }

    static func browser(_ browser: BrowserCoverage, status: String, running: Bool) -> Self {
        var sections = [Section(heading: "التغطية", body: status)]
        if running { sections.append(.init(heading: "الحالة دلوقتي", body: "المتصفح شغال، وعناصره مقفولة لحد ما تقفله وتحدّث الفحص.")) }
        if !browser.notes.isEmpty { sections.append(.init(heading: "ملاحظات", body: browser.notes.joined(separator: "\n"))) }
        if !browser.unknownFolders.isEmpty {
            sections.append(.init(heading: "فولدرات كاش مش مربوطة بملف شخصي، ومش معروضة للنقل",
                                  body: browser.unknownFolders.joined(separator: "\n"), isPath: true))
        }
        return .init(id: rowID(browser: browser), title: browser.browser.name, sections: sections)
    }

    static func profile(_ profile: BrowserProfile, browser: BrowserCoverage) -> Self {
        var sections = [Section(heading: "المتصفح", body: browser.browser.name),
                        Section(heading: "الاسم", body: profile.displayName),
                        Section(heading: "الفولدر", body: profile.folder, isPath: true)]
        if !profile.keptPersonalData.isEmpty {
            sections.append(.init(heading: "محفوظ ومش هيتلمس", body: profile.keptPersonalData.joined(separator: "\n"), isPath: true))
        }
        return .init(id: rowID(profile: profile), title: profile.displayName, sections: sections)
    }

    private static func profileName(_ profile: BrowserProfile) -> String {
        profile.displayName == profile.folder ? profile.displayName : profile.displayName + "\n" + profile.folder
    }
}
