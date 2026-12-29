// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Why a whole browser cache result is for reading only.
enum BrowserReviewLock: Equatable, Sendable {
    case scanning, noResult, cancelled, scopeChanged

    var reason: String {
        switch self {
        case .scanning: AppLanguage.text("الفحص شغال، والاختيار بيتفتح لما يخلص.", "Scanning. Selection becomes available when the scan finishes.")
        case .noResult: AppLanguage.text("مفيش نتيجة فحص حالية. حدّث الفحص الأول.", "No current scan result. Refresh the scan first.")
        case .cancelled: AppLanguage.text("الفحص اتلغى، فالنتيجة ناقصة وللقراءة بس. حدّث الفحص قبل أي نقل.", "Scan cancelled. Results are incomplete and read-only. Scan again before moving anything.")
        case .scopeChanged: AppLanguage.text("الاستثناءات اتغيّرت بعد الفحص، فالنتيجة للقراءة بس. حدّث الفحص قبل أي نقل.", "Exclusions changed after the scan. Results are read-only. Scan again before moving anything.")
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
        if browserRunning { reasons.append(AppLanguage.text("المتصفح شغال دلوقتي. اقفله وحدّث الفحص.", "The browser is running. Quit it and scan again.")) }
        lockReasons = reasons
        canSelect = reasons.isEmpty && location.item != nil
        sizeText = Self.sizeText(location)
        switch location.state {
        case .ready:
            // A locked row must never keep saying it is ready.
            if browserRunning { statusTitle = AppLanguage.text("المتصفح شغال", "Browser running") }
            else if lock != nil { statusTitle = AppLanguage.text("للقراءة بس", "Read-only") }
            else if location.item == nil { statusTitle = AppLanguage.text("مش متاح", "Unavailable") }
            else { statusTitle = location.state.title }
            tone = canSelect ? .ready : .warning
        case .missing:
            statusTitle = browserRunning ? AppLanguage.text("المتصفح شغال", "Browser running") : location.state.title
            tone = .warning
        case .empty:
            statusTitle = location.state.title; tone = .neutral
        case .excluded:
            statusTitle = location.state.title; tone = .neutral
        case .refused:
            statusTitle = AppLanguage.text("مرفوض", "Refused"); tone = .warning
        default:
            statusTitle = location.state.title; tone = .warning
        }
    }

    private static func stateReason(_ location: BrowserCacheLocation) -> String? {
        switch location.state {
        case .ready: location.item == nil ? AppLanguage.text("مش متاح للمراجعة في النتيجة دي.", "Unavailable for review in this result.") : nil
        case .empty: AppLanguage.text("الفولدر فاضي، فمفيش حاجة تتنقل.", "The folder is empty. There is nothing to move.")
        case .partial: AppLanguage.text("قدرنا نقيس جزء منه بس، فحجمه الكامل مش معروف. ده مش معناه إنه نضيف.", "Only part could be measured. Its full size is unknown. This does not mean it is clean.")
        case .missing: AppLanguage.text("الفولدر مش موجود.", "The folder does not exist.")
        case .unreadable: AppLanguage.text("مقدرناش نقراه، فمحتواه وحجمه مش معروفين. ده مش معناه إنه نضيف.", "The folder could not be read. Its contents and size are unknown. This does not mean it is clean.")
        case .excluded: AppLanguage.text("مستثنى من الفحص حسب إعداداتك.", "Excluded according to your scan settings.")
        case .symbolicLink: AppLanguage.text("ده رابط رمزي، ومش بنتابعه ولا بننقله.", "This is a symbolic link. It is neither followed nor moved.")
        case .unexpected: AppLanguage.text("محتواه مش متوقع لفولدر كاش، فاترفض كله.", "Unexpected cache-folder contents. The entire location was refused.")
        case .changed: AppLanguage.text("اتغيّر أثناء القياس. حدّث الفحص.", "Changed during measurement. Scan again.")
        case .refused(let reason): reason
        case .notMeasured: AppLanguage.text("الفحص وقف قبل ما يقيسه، فحجمه مش معروف. ده مش معناه إنه نضيف.", "The scan stopped before measurement. Size is unknown. This does not mean it is clean.")
        }
    }

    private static func sizeText(_ location: BrowserCacheLocation) -> String {
        switch location.state {
        case .ready: location.size.bytes
        case .empty: AppLanguage.text("فاضي", "Empty")
        case .partial, .changed, .unexpected, .notMeasured, .refused:
            location.size > 0 ? AppLanguage.text("المقاس ", "Measured ") + location.size.bytes : AppLanguage.text("الحجم مش معروف", "Size unknown")
        case .unreadable, .excluded, .symbolicLink, .missing: AppLanguage.text("الحجم مش معروف", "Size unknown")
        }
    }

    /// One sentence for assistive technology; the path is exposed separately as the value.
    func spokenSummary(name: String) -> String {
        var parts = [name, statusTitle, sizeText]
        if canSelect { parts.append(AppLanguage.text("متاح للمراجعة", "Available to review")) } else { parts.append(AppLanguage.text("مقفول: ", "Locked: ") + lockReasons.joined(separator: " ")) }
        return parts.joined(separator: AppLanguage.text("، ", ", "))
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
            kind = .readOnly; title = lock == .scanning ? AppLanguage.text("الفحص شغال", "Scan in progress") : AppLanguage.text("نتيجة للقراءة بس", "Read-only result"); detail = lock.reason
        } else if visible.isEmpty {
            kind = .noBrowsers
            title = AppLanguage.text("مفيش متصفح مدعوم ظهر", "No supported browser found")
            detail = AppLanguage.text("ده يخص المسارات المدعومة بس، ومش معناه إن الجهاز مفيهوش كاش متصفحات.", "This covers supported paths only and does not mean the Mac has no browser cache.")
        } else if outcome == .completed, report?.workLimitReached != true, visible.allSatisfy({ $0.status == .covered }) {
            kind = .complete
            title = AppLanguage.text("نتيجة مكتملة للمسارات المدعومة", "Complete result for supported paths")
            detail = AppLanguage.text("ده يخص المسارات المعروفة لكل متصفح بس، مش كل ملفات المتصفح على الجهاز.", "This covers each browser's known paths, not every browser file on the Mac.")
        } else {
            kind = .partial
            if report?.workLimitReached == true {
                title = AppLanguage.text("نتيجة جزئية", "Partial result")
                detail = AppLanguage.text("الفحص وصل لحده قبل قياس كل حاجة. اللي ماتقاسش مجهول، ومش معناه إنه نضيف.", "The scan reached its limit. Unmeasured locations remain unknown, not clean.")
            } else if outcome == .completed {
                // The scan finished; only browser coverage is limited, so the title must not contradict the status card.
                title = AppLanguage.text("تغطية محدودة للمتصفحات", "Limited browser coverage")
                detail = AppLanguage.text("الفحص خلص، لكن فيه أماكن في المتصفحات ماقدرناش نغطيها أو نقراها. المجهول مش معناه إنه نضيف.", "The scan finished, but some browser locations could not be covered or read. Unknown locations are not considered clean.")
            } else {
                title = AppLanguage.text("نتيجة جزئية", "Partial result")
                detail = AppLanguage.text("فيه أماكن ماقدرناش نغطيها أو نقراها. المجهول مش معناه إنه نضيف.", "Some locations could not be covered or read. Unknown locations are not considered clean.")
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
        add(ready, lock == nil ? AppLanguage.text("جاهز للمراجعة", "Ready to review") : AppLanguage.text("كان جاهز وقت الفحص", "Ready when scanned"))
        add(runningLocked, AppLanguage.text("مقفول لأن المتصفح شغال", "Locked because browser is running"))
        add(partial, AppLanguage.text("جزئي أو ماتقاسش", "Partial or unmeasured"))
        add(unreadable, AppLanguage.text("مش مقروء", "Unreadable"))
        add(excluded, AppLanguage.text("مستثنى", "Excluded"))
        add(changed, AppLanguage.text("اتغيّر أثناء الفحص", "Changed during scan"))
        add(refused, AppLanguage.text("مرفوض", "Refused"))
        let unsupported = browsers.filter { $0.status == .unsupported }.map(\.browser.name)
        if !unsupported.isEmpty { lines.append(AppLanguage.text("مش مدعوم: ", "Unsupported: ") + unsupported.joined(separator: AppLanguage.text("، ", ", "))) }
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
        return names.isEmpty ? nil : names.joined(separator: AppLanguage.text("، ", ", ")) + AppLanguage.text(" شغال دلوقتي. اقفله وبعدين جرّب تاني.", " is running. Quit it and try again.")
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
        var sections = [Section(heading: AppLanguage.text("الاسم", "Name"), body: location.name), Section(heading: AppLanguage.text("الحالة", "State"), body: row.statusTitle)]
        if !row.lockReasons.isEmpty { sections.append(.init(heading: AppLanguage.text("ليه مقفول", "Why locked"), body: row.lockReasons.joined(separator: "\n"))) }
        sections.append(.init(heading: AppLanguage.text("الحجم وقت الفحص", "Size when scanned"), body: row.sizeText))
        sections.append(.init(heading: AppLanguage.text("المتصفح", "Browser"), body: browser.browser.name))
        sections.append(.init(heading: AppLanguage.text("الملف الشخصي", "Profile"), body: profileName(profile)))
        sections.append(.init(heading: AppLanguage.text("المسار", "Path"), body: location.url.path, isPath: true))
        return .init(id: location.id, title: location.name, sections: sections)
    }

    static func browser(_ browser: BrowserCoverage, status: String, running: Bool) -> Self {
        var sections = [Section(heading: AppLanguage.text("التغطية", "Coverage"), body: status)]
        if running { sections.append(.init(heading: AppLanguage.text("الحالة دلوقتي", "Current state"), body: AppLanguage.text("المتصفح شغال، وعناصره مقفولة لحد ما تقفله وتحدّث الفحص.", "Browser running. Its items stay locked until you quit it and scan again."))) }
        if !browser.notes.isEmpty { sections.append(.init(heading: AppLanguage.text("ملاحظات", "Notes"), body: browser.notes.joined(separator: "\n"))) }
        if !browser.unknownFolders.isEmpty {
            sections.append(.init(heading: AppLanguage.text("فولدرات كاش مش مربوطة بملف شخصي، ومش معروضة للنقل", "Cache folders not linked to a known profile and unavailable to move"),
                                  body: browser.unknownFolders.joined(separator: "\n"), isPath: true))
        }
        return .init(id: rowID(browser: browser), title: browser.browser.name, sections: sections)
    }

    static func profile(_ profile: BrowserProfile, browser: BrowserCoverage) -> Self {
        var sections = [Section(heading: AppLanguage.text("المتصفح", "Browser"), body: browser.browser.name),
                        Section(heading: AppLanguage.text("الاسم", "Name"), body: profile.displayName),
                        Section(heading: AppLanguage.text("الفولدر", "Folder"), body: profile.folder, isPath: true)]
        if !profile.keptPersonalData.isEmpty {
            sections.append(.init(heading: AppLanguage.text("محفوظ ومش هيتلمس", "Preserved and untouched"), body: profile.keptPersonalData.joined(separator: "\n"), isPath: true))
        }
        return .init(id: rowID(profile: profile), title: profile.displayName, sections: sections)
    }

    private static func profileName(_ profile: BrowserProfile) -> String {
        profile.displayName == profile.folder ? profile.displayName : profile.displayName + "\n" + profile.folder
    }
}
