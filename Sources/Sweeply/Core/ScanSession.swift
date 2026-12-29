// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine

struct ScanIssue: Identifiable, Sendable, Codable {
    enum Kind: String, Sendable, Codable { case permission, missing, io }
    var id = UUID()
    let url: URL
    let kind: Kind
    let message: String

    var title: String {
        switch kind {
        case .permission: AppLanguage.text("محتاج إذن للقراءة", "Read permission needed")
        case .missing: AppLanguage.text("المسار مش موجود", "Path missing")
        case .io: AppLanguage.text("تعذرت قراءة العنصر", "Could not read item")
        }
    }
}

struct ScanCoverageScope: Sendable, Codable {
    let description: String
    let paths: [String]
    let totalPaths: Int

    init(_ description: String, paths: [URL]) {
        self.description = description
        self.paths = paths.prefix(30).map { $0.standardizedFileURL.path }
        totalPaths = paths.count
    }
}

struct ScanProgress: Sendable, Codable {
    var phase = AppLanguage.text("بجهّز الفحص…", "Preparing scan…")
    var inspected = 0
    var issueCount = 0
    var issues: [ScanIssue] = []
    // Optional for reports saved before coverage details were recorded.
    var coverageScope: ScanCoverageScope?
    var permissionIssueCount: Int? = 0

    var sampledPermissionCount: Int { issues.filter { $0.kind == .permission }.count }
    var hasPermissionIssues: Bool { (permissionIssueCount ?? sampledPermissionCount) > 0 }
}

/// Shared with the synchronous worker. Cancellation is checked during traversal and hashing,
/// rather than only after a detached task has already finished doing all of its work.
final class ScanContext: @unchecked Sendable {
    let exclusions: ExclusionPolicy
    init(exclusions: ExclusionPolicy = .init(urls: [])) { self.exclusions = exclusions }
    private let lock = NSLock()
    private var stopped = false
    private var progress = ScanProgress()
    private var issueKeys = Set<String>()
    private let issueLimit = 100

    var isCancelled: Bool { locked { stopped } }
    var snapshot: ScanProgress { locked { progress } }
    func cancel() { locked { stopped = true } }
    func setPhase(_ phase: String) { locked { progress.phase = phase } }
    func describeScope(_ description: String, paths: [URL] = []) {
        locked {
            progress.coverageScope = ScanCoverageScope(description, paths: paths)
        }
    }
    func visit(_ count: Int = 1) { locked { progress.inspected += count } }

    func record(_ url: URL, error: Error, optional: Bool = false) {
        let error = error as NSError
        let kind: ScanIssue.Kind
        if Self.matches(error, cocoa: [NSFileReadNoSuchFileError, NSFileNoSuchFileError], posix: [ENOENT]) {
            if optional { return }
            kind = .missing
        } else if Self.matches(error, cocoa: [NSFileReadNoPermissionError, NSFileWriteNoPermissionError], posix: [EACCES, EPERM]) {
            kind = .permission
        } else {
            kind = .io
        }
        locked {
            let key = url.standardizedFileURL.path + "|" + kind.rawValue
            guard issueKeys.insert(key).inserted else { return }
            if kind == .permission { progress.permissionIssueCount = (progress.permissionIssueCount ?? 0) + 1 }
            progress.issueCount += 1
            if progress.issues.count < issueLimit {
                progress.issues.append(ScanIssue(url: url, kind: kind, message: error.localizedDescription))
            }
        }
    }

    private static func matches(_ error: NSError, cocoa: [Int], posix: [Int32]) -> Bool {
        if error.domain == NSCocoaErrorDomain && cocoa.contains(error.code) { return true }
        if error.domain == NSPOSIXErrorDomain && posix.contains(Int32(clamping: error.code)) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return matches(underlying, cocoa: cocoa, posix: posix)
        }
        return false
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }
}

struct ScanReport<Value> {
    enum Outcome: String, Codable, Sendable { case completed, partial, cancelled }
    let value: Value
    let exclusions: ExclusionPolicy
    let progress: ScanProgress
    let outcome: Outcome
    let finishedAt: Date

    init(value: Value, context: ScanContext) {
        self.value = value
        exclusions = context.exclusions
        progress = context.snapshot
        outcome = context.isCancelled ? .cancelled : (progress.issueCount > 0 ? .partial : .completed)
        finishedAt = Date()
    }
}

extension ScanReport: Codable where Value: Codable {}
extension ScanReport: Sendable where Value: Sendable {}

/// One worker per job; multiple consumers await the same run. Explicit cancellation is shared,
/// while one view going away does not implicitly cancel a run used by another view.
@MainActor
final class ScanCoordinator<Value>: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isCancelling = false
    @Published private(set) var progress = ScanProgress()
    @Published private(set) var report: ScanReport<Value>?
    @Published private(set) var isRestored = false
    @Published var persistenceMessage: String?
    var coverageExclusions: ExclusionPolicy? { context?.exclusions ?? report?.exclusions }
    private(set) var generation = 0
    private(set) var scannedExclusions = ExclusionPolicy(urls: [])
    var scopeChanged: Bool { report != nil && scannedExclusions != .current }
    private var worker: Task<ScanReport<Value>, Never>?
    private var context: ScanContext?

    func run(exclusions: ExclusionPolicy = .current, _ operation: @escaping @Sendable (ScanContext) -> Value) async -> ScanReport<Value> {
        if let worker { return await worker.value }
        generation += 1
        scannedExclusions = exclusions
        persistenceMessage = nil
        let context = ScanContext(exclusions: exclusions)
        self.context = context
        isRestored = false
        report = nil
        progress = context.snapshot
        isRunning = true
        isCancelling = false
        // All consumers await publication, not just the detached calculation. Otherwise
        // a late accepted cancellation can leave joined callers with a completed report.
        // Scans nobody asked for run at the caller's low priority; joining one from a window raises it again.
        let priority = min(Task.currentPriority, .userInitiated)
        let task = Task { @MainActor [self] in
            let calculation = Task.detached(priority: priority) {
                ScanReport(value: operation(context), context: context)
            }
            let updates = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    self.progress = context.snapshot
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
            }
            let result = await calculation.value
            updates.cancel()
            // A cancel action can be handled after the worker finishes but before this
            // main-actor continuation publishes it. Honour that accepted cancellation.
            let final = context.isCancelled ? ScanReport(value: result.value, context: context) : result
            progress = final.progress
            report = final
            worker = nil
            self.context = nil
            isRunning = false
            isCancelling = false
            return final
        }
        worker = task
        return await task.value
    }

    func restore(_ saved: ScanReport<Value>, exclusions: ExclusionPolicy = .init(urls: [])) {
        guard !isRunning, report == nil else { return }
        scannedExclusions = exclusions
        report = saved; progress = saved.progress; isRestored = true
    }

    func reset() {
        guard !isRunning else { return }
        generation += 1
        persistenceMessage = nil
        report = nil
        isRestored = false
        progress = ScanProgress()
    }

    func cancel() {
        guard isRunning, let context else { return }
        context.cancel()
        isCancelling = true
    }
}
