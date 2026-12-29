// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

struct JournalEntry: Identifiable, Codable, Sendable {
    enum Status: String, Codable, Sendable { case planned, moved, failed, restoring, restored, untracked, serviceStopped }
    let schemaVersion: Int
    let id: UUID
    let batchID: UUID
    let originalURL: URL
    let originalSnapshot: FileSnapshot?
    let size: Int64
    let createdAt: Date
    var updatedAt: Date
    var status: Status
    var trashURL: URL?
    var trashSnapshot: FileSnapshot?
    var restoredURL: URL?
    var message: String?
    var originalUninstallProof: UninstallProof? = nil
    var serviceContentDigest: String? = nil
    var serviceRecoveryURL: URL? = nil
    var restoreSourceURL: URL? = nil
    var restoreDestinationURL: URL? = nil

    var serviceAction: Bool? = nil
    var isServiceAction: Bool { serviceAction == true || status == .serviceStopped }

    var canRestore: Bool { status == .moved && trashURL != nil && trashSnapshot != nil }
    var isSystemServiceMove: Bool {
        originalUninstallProof?.match == .service
            && originalUninstallProof?.services?.first?.requiresAdministrator == true
    }

    /// Finder is only shown the exact, still matching entry. This does not move a file
    /// or change the journal's recorded outcome.
    func verifiedServiceTrashURL(in trashRoot: URL) -> URL? {
        guard isSystemServiceMove, canRestore, let url = trashURL, let snapshot = trashSnapshot,
              url.isFileURL, trashRoot.isFileURL,
              trashRoot.standardizedFileURL.path == trashRoot.resolvingSymlinksInPath().path,
              url.deletingLastPathComponent().standardizedFileURL.path == trashRoot.standardizedFileURL.path,
              snapshot.isRegularFile, let current = try? FileSnapshot.read(url),
              snapshot.matchesTrashSnapshot(current),
              originalSnapshot?.matchesTrashSnapshot(current) == true else { return nil }
        return url
    }

    var statusTitle: String {
        switch status {
        case .planned: AppLanguage.text("العملية محتاجة مراجعة — قد تكون اتقطعت", "Review required — operation may have been interrupted")
        case .moved: AppLanguage.text("اتنقل للسلة", "Moved to Trash")
        case .failed: AppLanguage.text("متنقلش", "Not moved")
        case .restoring: AppLanguage.text("الاسترجاع محتاج مراجعة — قد يكون اتقطع", "Review restore — it may have been interrupted")
        case .restored: AppLanguage.text("اترجع", "Restored")
        case .untracked: AppLanguage.text("اتنقل؛ الاسترجاع التلقائي غير متاح", "Moved; automatic recovery unavailable")
        case .serviceStopped: AppLanguage.text("الخدمة وقفت واتلغى تسجيلها؛ ده مش نقل ملف", "Service stopped and unregistered. No file was moved by this event.")
        }
    }
}

/// A read-only observation, separate from the durable historical outcome.
/// Missing means absent at this recorded location, never proof of permanent deletion.
enum JournalTrashPresence: Equatable {
    case matching, missing, changed, unreadable

    var blocksDirectRestore: Bool { self == .missing || self == .changed }
    var message: String {
        switch self {
        case .matching: AppLanguage.text("موجود في مكانه المسجل بالسلة؛ هنراجع هويته تاني قبل الاسترجاع.", "Present at the recorded Trash location. Identity is checked again before restoration.")
        case .missing: AppLanguage.text("مش موجود في مساره المسجل بالسلة دلوقتي؛ ممكن يكون اتنقل أو اتحذف من برّه Sweeply. واقعة النقل محفوظة في السجل.", "Absent from its recorded Trash path. It may have been moved or deleted outside Sweeply. The transfer event is retained.")
        case .changed: AppLanguage.text("العنصر في مسار السلة اتغيّر؛ استرجاعه مقفول لحماية ملفاتك.", "Item at the Trash path changed. Restoration is blocked to protect your files.")
        case .unreadable: AppLanguage.text("مش قادرين نتحقق من وجود العنصر في السلة بسبب الوصول؛ ده مش دليل إنه اتحذف.", "Trash presence could not be verified due to access restrictions. This does not prove deletion.")
        }
    }

    static func read(_ entry: JournalEntry, snapshot: (URL) throws -> FileSnapshot = FileSnapshot.read) -> Self? {
        guard entry.canRestore, let url = entry.trashURL, let expected = entry.trashSnapshot else { return nil }
        do {
            let current = try snapshot(url)
            return !current.isSymbolicLink && expected.matchesTrashSnapshot(current) ? .matching : .changed
        } catch let error as POSIXError where error.code == .ENOENT || error.code == .ENOTDIR {
            return .missing
        } catch { return .unreadable }
    }
}

/// Display-only session metadata. It never authorizes a filesystem operation.
struct CleanupSessionItem: Codable, Identifiable {
    enum Outcome: String, Codable { case unresolved, moved, failed, uncertain, needsAdministrator, skipped }
    var id: String { url.standardizedFileURL.path }
    let url: URL
    let size: Int64
    var outcome: Outcome
    var reason: String?
}

struct CleanupSessionRecord: Codable, Identifiable {
    let schemaVersion: Int
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    var finished: Bool
    var items: [CleanupSessionItem]
    var warnings: [String]
}

struct CleanupSessionSummary: Identifiable {
    let id: UUID
    let date: Date
    let record: CleanupSessionRecord?
    let entries: [JournalEntry]
    let items: [CleanupSessionItem]
    let restoredCount: Int
    let serviceStoppedCount: Int

    var selectedCount: Int? { record?.items.count }
    func count(_ outcome: CleanupSessionItem.Outcome) -> Int { items.filter { $0.outcome == outcome }.count }
    var movedBytes: Int64 {
        items.filter { $0.outcome == .moved }.reduce(0) { total, item in
            let (value, overflow) = total.addingReportingOverflow(max(0, item.size))
            return overflow ? Int64.max : value
        }
    }
    var needsReview: Bool {
        record?.finished == false || count(.unresolved) > 0 || count(.uncertain) > 0
            || entries.contains { $0.status == .planned || $0.status == .restoring || $0.status == .untracked }
    }
    var title: String {
        if needsReview { return AppLanguage.text("عملية محتاجة مراجعة", "Operation needs review") }
        if count(.failed) > 0 || count(.needsAdministrator) > 0 || count(.skipped) > 0 { return AppLanguage.text("نتيجة جزئية للعملية", "Partial operation result") }
        if count(.moved) > 0 { return AppLanguage.text("نقل للسلة ضمن العناصر المسجلة", "Moved to Trash within recorded items") }
        return AppLanguage.text("مفيش نقل ملفات مؤكد", "No confirmed file move")
    }
    var unjournaledItems: [CleanupSessionItem] {
        let paths = Set(entries.filter { !$0.isServiceAction }.map { $0.originalURL.standardizedFileURL.path })
        return items.filter { !paths.contains($0.id) }
    }

    static func groups(_ listing: JournalListing) -> [Self] {
        let entryGroups = Dictionary(grouping: listing.entries, by: \.batchID)
        let records = Dictionary(uniqueKeysWithValues: listing.sessions.map { ($0.id, $0) })
        return Set(entryGroups.keys).union(records.keys).map { id in
            let entries = (entryGroups[id] ?? []).sorted {
                $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt
            }
            let record = records[id]
            var latest: [String: JournalEntry] = [:]
            for entry in entries where !entry.isServiceAction {
                let path = entry.originalURL.standardizedFileURL.path
                if latest[path].map({ $0.updatedAt <= entry.updatedAt }) ?? true { latest[path] = entry }
            }
            func observed(_ entry: JournalEntry) -> CleanupSessionItem.Outcome {
                switch entry.status {
                case .moved, .restored, .untracked: return .moved
                case .failed: return .failed
                case .planned, .restoring: return .uncertain
                case .serviceStopped: return .unresolved
                }
            }
            var items = record?.items ?? latest.values.map {
                CleanupSessionItem(url: $0.originalURL, size: $0.size, outcome: observed($0), reason: $0.message)
            }.sorted { $0.id < $1.id }
            if record?.finished == false {
                // A missing final session checkpoint must not invent a completed result.
                // Retain the independently durable per-file outcomes that did arrive.
                for index in items.indices where items[index].outcome != .skipped {
                    if let entry = latest[items[index].id] {
                        items[index].outcome = observed(entry)
                        items[index].reason = entry.message
                    }
                }
            }
            let stopped = Set(entries.filter { $0.status == .serviceStopped }.map { $0.originalURL.path }).count
            return Self(id: id, date: record?.createdAt ?? entries.first?.createdAt ?? .distantPast,
                        record: record, entries: entries, items: items,
                        restoredCount: latest.values.filter { $0.status == .restored }.count,
                        serviceStoppedCount: stopped)
        }.sorted { $0.date == $1.date ? $0.id.uuidString > $1.id.uuidString : $0.date > $1.date }
    }
}

struct JournalListing {
    let entries: [JournalEntry]
    let unreadableCount: Int
    let sessions: [CleanupSessionRecord]
    init(entries: [JournalEntry], unreadableCount: Int, sessions: [CleanupSessionRecord] = []) {
        self.entries = entries; self.unreadableCount = unreadableCount; self.sessions = sessions
    }
}

struct JournalError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

struct UncertainAdminRestore: LocalizedError {
    var errorDescription: String? { AppLanguage.text("نتيجة الاسترجاع غير مؤكدة؛ راجع السجل والمسارين قبل إعادة المحاولة.", "Restore outcome uncertain. Review History and both paths before retrying.") }
}

struct RestoreResult: Sendable {
    let destination: URL
    let warning: String?

    var message: String {
        AppLanguage.text("اترجع العنصر باسم: ", "Restored as: ") + destination.lastPathComponent
            + (warning.map { "\n\n" + $0 } ?? "")
    }
}

/// One atomic JSON file per entry keeps per-item updates independent of history size.
/// Atomic replacement supports process-crash recovery; it is not a full power-loss durability guarantee.
/// A failed history write blocks a move before it starts; post-move failures are reported separately.
final class OperationJournal: @unchecked Sendable {
    static let shared = OperationJournal(directory: FS.library.appendingPathComponent("Application Support/Sweeply/History"))
    let directory: URL
    private let lock = NSLock()
    private let writeRecord: (Data, URL) throws -> Void

    /// Storage injection lets recovery tests exercise write failures at real journal checkpoints.
    /// The application always uses atomic writes; it installs no failure or timing hooks.
    init(directory: URL, writeRecord: @escaping (Data, URL) throws -> Void = {
        try $0.write(to: $1, options: .atomic)
    }) {
        self.directory = directory
        self.writeRecord = writeRecord
    }

    func beginSession(_ items: [CleanItem], id: UUID) throws {
        try locked {
            guard try !Self.exists(sessionFile(id)) else { throw JournalError(text: AppLanguage.text("ملخص العملية موجود بالفعل؛ مش هنستبدله.", "Operation summary already exists. It will not be replaced.")) }
            let normalized = Set(FileActionValidator.normalized(items).map { $0.url.standardizedFileURL.path })
            var seen = Set<String>()
            let selected = items.compactMap { item -> CleanupSessionItem? in
                let path = item.url.standardizedFileURL.path
                guard seen.insert(path).inserted else { return nil }
                let included = normalized.contains(path)
                return .init(url: item.url, size: max(0, item.size), outcome: included ? .unresolved : .skipped,
                             reason: included ? nil : AppLanguage.text("داخل عنصر أب محدد؛ مش هننقله مرتين.", "Inside a selected parent item. It will not be moved twice."))
            }
            let now = Date()
            try saveSession(.init(schemaVersion: 1, id: id, createdAt: now, updatedAt: now,
                                  finished: false, items: selected, warnings: []))
        }
    }

    func finishSession(_ id: UUID, result: TrashResult) throws {
        try locked {
            var record = try readSession(id)
            let moved = Set(result.trashed.map { $0.standardizedFileURL.path })
            let needsAdmin = Set(result.needsAdmin.map { $0.url.standardizedFileURL.path })
            let failures = Dictionary(result.failed.map { ($0.url.standardizedFileURL.path, $0.reason) }, uniquingKeysWith: { _, last in last })
            let uncertainty = Dictionary(result.uncertain.map { ($0.url.standardizedFileURL.path, $0.reason) }, uniquingKeysWith: { _, last in last })
            for index in record.items.indices where record.items[index].outcome != .skipped {
                let path = record.items[index].id
                if let reason = uncertainty[path] { record.items[index].outcome = .uncertain; record.items[index].reason = reason }
                else if moved.contains(path) { record.items[index].outcome = .moved; record.items[index].reason = nil }
                else if needsAdmin.contains(path) { record.items[index].outcome = .needsAdministrator; record.items[index].reason = AppLanguage.text("النقل محتاج صلاحية المدير؛ لسه متنقلش.", "Administrator authorization needed. Item has not moved.") }
                else if let reason = failures[path] { record.items[index].outcome = .failed; record.items[index].reason = reason }
                else { record.items[index].outcome = .unresolved; record.items[index].reason = AppLanguage.text("مفيش نتيجة مسجلة للعنصر؛ راجع مكانه قبل أي محاولة تانية.", "No outcome recorded for this item. Review its location before another attempt.") }
            }
            record.finished = true; record.updatedAt = Date(); record.warnings = result.warnings
            try saveSession(record)
        }
    }

    func resumeSession(_ id: UUID) throws {
        try locked {
            var record = try readSession(id)
            record.finished = false; record.updatedAt = Date()
            try saveSession(record)
        }
    }

    func declineSessionAdministrator(_ id: UUID) throws {
        try locked {
            var record = try readSession(id)
            for index in record.items.indices where record.items[index].outcome == .needsAdministrator {
                record.items[index].outcome = .skipped
                record.items[index].reason = AppLanguage.text("اتخطّى بطلبك؛ طلب صلاحية المدير ما اتنفّذش.", "Skipped at your request. Administrator authorization was not requested.")
            }
            record.updatedAt = Date()
            try saveSession(record)
        }
    }

    private func sessionFile(_ id: UUID) -> URL {
        directory.appendingPathComponent("Sessions").appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
    private func readSession(_ id: UUID) throws -> CleanupSessionRecord {
        let record = try JSONDecoder().decode(CleanupSessionRecord.self, from: Data(contentsOf: sessionFile(id)))
        guard record.schemaVersion == 1, record.id == id, Set(record.items.map(\.id)).count == record.items.count else {
            throw JournalError(text: AppLanguage.text("ملخص العملية غير مقروء؛ السجلات الأصلية محفوظة.", "Operation summary unreadable. Original records are preserved."))
        }
        return record
    }
    private func saveSession(_ record: CleanupSessionRecord) throws {
        try FS.fm.createDirectory(at: sessionFile(record.id).deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeRecord(JSONEncoder().encode(record), sessionFile(record.id))
    }

    func plan(_ item: CleanItem, batchID: UUID) throws -> UUID {
        try locked {
            let now = Date()
            var entry = JournalEntry(schemaVersion: 1, id: UUID(), batchID: batchID, originalURL: item.url, originalSnapshot: item.snapshot,
                                     size: item.size, createdAt: now, updatedAt: now, status: .planned)
            if SystemServiceCapability.service(item) != nil {
                entry.originalUninstallProof = item.uninstallProof
                entry.serviceContentDigest = try SystemServiceCapability.contentDigest(item)
            }
            try save(entry)
            return entry.id
        }
    }

    func moved(_ id: UUID, destination: URL?) throws {
        try update(id) { entry in
            entry.trashURL = destination
            let observed = destination.flatMap { try? FileSnapshot.read($0) }
            // Never offer restore for an unrelated file that replaced the returned destination.
            if let observed, entry.originalSnapshot?.matchesTrashSnapshot(observed) != true {
                throw JournalError(text: AppLanguage.text("هوية وجهة السلة مختلفة عن العنصر المراجع؛ الاسترجاع التلقائي متوقف.", "Trash destination identity differs from the reviewed item. Automatic restoration is blocked."))
            }
            entry.trashSnapshot = observed
            entry.status = entry.trashSnapshot == nil ? .untracked : .moved
            if entry.trashSnapshot == nil { entry.message = AppLanguage.text("اتنقل للسلة، لكن مقدرناش نحفظ وجهة مؤكدة للاسترجاع.", "Moved to Trash, but a confirmed recovery destination could not be saved.") }
        }
    }

    /// Preserve uncertainty when an external mover may have acted without a usable reply.
    /// Reuse the persisted planned state so older journals/readers remain compatible.
    func uncertain(_ id: UUID, message: String) throws {
        try update(id) { entry in entry.status = .planned; entry.message = message }
    }

    func failed(_ id: UUID, message: String) throws {
        try update(id) { entry in entry.status = .failed; entry.message = message }
    }

    func planService(_ service: UninstallService, batchID: UUID) throws -> UUID {
        let item = CleanItem(url: service.plist, size: service.snapshot.size, snapshot: service.snapshot)
        let id = try plan(item, batchID: batchID)
        try update(id) { entry in
            entry.serviceAction = true
            entry.message = AppLanguage.text("إيقاف خدمة: ", "Service stop: ") + service.label + AppLanguage.text("؛ الاسترجاع للسلة بيرجّع الملف فقط، مش تسجيل الخدمة.", "; file restoration does not register the service.")
        }
        return id
    }

    func serviceStopped(_ id: UUID) throws {
        try update(id) { $0.status = .serviceStopped }
    }

    func listing() throws -> JournalListing {
        try locked {
            let files: [URL]
            do { files = try FS.fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) }
            catch {
                if Self.isMissing(error) { return JournalListing(entries: [], unreadableCount: 0) }
                throw error
            }
            var entries: [JournalEntry] = []
            var unreadable = 0
            for file in files where file.pathExtension == "json" {
                do {
                    guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw JournalError(text: AppLanguage.text("اسم سجل غير معروف", "Unrecognized record name")) }
                    entries.append(try read(id))
                } catch { unreadable += 1 }
            }
            var sessions: [CleanupSessionRecord] = []
            let sessionDirectory = directory.appendingPathComponent("Sessions")
            do {
                for file in try FS.fm.contentsOfDirectory(at: sessionDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) where file.pathExtension == "json" {
                    do {
                        guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw JournalError(text: AppLanguage.text("اسم ملخص غير معروف", "Unrecognized summary name")) }
                        sessions.append(try readSession(id))
                    } catch { unreadable += 1 }
                }
            } catch { if !Self.isMissing(error) { unreadable += 1 } }
            return JournalListing(entries: entries.sorted { $0.createdAt > $1.createdAt }, unreadableCount: unreadable, sessions: sessions)
        }
    }

    func hasPreparedServiceRecovery(_ id: UUID) throws -> Bool {
        try locked {
            let entry = try read(id)
            guard entry.canRestore, entry.isSystemServiceMove, entry.serviceContentDigest != nil,
                  let trash = entry.trashURL, let snapshot = entry.trashSnapshot else { return false }
            let folder = SystemServiceCapability.recoveryFolder(home: FS.home, id: id)
            guard try Self.exists(folder) else { return false }
            _ = try SystemServiceCapability.recoveryFolderSnapshot(folder, home: FS.home, uid: getuid())
            let prepared = folder.appendingPathComponent(trash.lastPathComponent)
            guard entry.serviceRecoveryURL.map({ $0.isFileURL && $0.path == prepared.path }) ?? true else {
                throw JournalError(text: AppLanguage.text("مسار الاسترجاع المسجل غير مطابق لمجلد الخدمة.", "Recorded restore path does not match the service folder."))
            }
            guard try Self.exists(prepared) else { return false }
            guard try !Self.exists(trash) else {
                throw JournalError(text: AppLanguage.text("فيه عنصر في مسار السلة كمان؛ راجع المسارين قبل الاسترجاع.", "An item also exists at the Trash path. Review both locations before restoring."))
            }
            guard snapshot.matchesTrashItem(prepared),
                  let digest = entry.serviceContentDigest,
                  try SystemServiceCapability.contentDigest(CleanItem(url: prepared, size: entry.size, snapshot: snapshot)) == digest else {
                throw JournalError(text: AppLanguage.text("مجلد الاسترجاع فيه ملف مختلف عن الملف المسجّل. راجعه في فايندر.", "Recovery folder contains a different file from the recorded one. Review it in Finder."))
            }
            return true
        }
    }

    func prepareServiceRecovery(_ id: UUID) throws -> (file: URL, folder: URL) {
        try locked {
            var entry = try read(id)
            guard entry.serviceContentDigest != nil,
                  let file = entry.verifiedServiceTrashURL(in: FS.home.appendingPathComponent(".Trash")) else {
                throw JournalError(text: AppLanguage.text("ملف الخدمة غير متاح للتجهيز من السجل.", "Service file unavailable for recovery preparation from this record."))
            }
            let folder = SystemServiceCapability.recoveryFolder(home: FS.home, id: id)
            var ancestor = folder
            while ancestor.path != FS.home.path {
                if try Self.exists(ancestor) {
                    guard ancestor.path == ancestor.resolvingSymlinksInPath().path,
                          (try? FileSnapshot.read(ancestor))?.isDirectory == true else {
                        throw JournalError(text: AppLanguage.text("مسار مجلد الاسترجاع اتغيّر.", "Recovery folder path changed."))
                    }
                }
                ancestor.deleteLastPathComponent()
            }
            try FS.fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = try SystemServiceCapability.recoveryFolderSnapshot(folder, home: FS.home, uid: getuid())
            guard try !Self.exists(folder.appendingPathComponent(file.lastPathComponent)) else {
                throw JournalError(text: AppLanguage.text("فيه ملف بالاسم ده في مجلد الاسترجاع. راجعه قبل أي نقل.", "A file with this name exists in the recovery folder. Review it before moving anything."))
            }
            entry.serviceRecoveryURL = folder.appendingPathComponent(file.lastPathComponent)
            entry.updatedAt = Date()
            try save(entry)
            return (file, folder)
        }
    }

    /// Restore only verified items from the expected Trash root. Conflicts keep both copies.
    /// The injectable root is used exclusively by fixture tests; the app always uses ~/.Trash.
    func restore(_ id: UUID, trashRoot: URL = FS.home.appendingPathComponent(".Trash")) throws -> URL {
        try restoreResult(id, trashRoot: trashRoot).destination
    }

    /// Separates a successful filesystem restore from a failure to persist its final journal update.
    /// Callers presenting a result to the person must display the warning as well as the destination.
    func restoreResult(_ id: UUID, trashRoot: URL = FS.home.appendingPathComponent(".Trash"),
                       move: ((URL, URL) throws -> Void)? = nil) throws -> RestoreResult {
        try restoreResult(id, trashRoot: trashRoot, fromServiceRecovery: false, move: move)
    }

    func restoreReviewed(_ target: SessionRestoreTarget, trashRoot: URL = FS.home.appendingPathComponent(".Trash"),
                         move: ((URL, URL) throws -> Void)? = nil) throws -> RestoreResult {
        try restoreResult(target.id, trashRoot: trashRoot, fromServiceRecovery: false, reviewed: target, move: move)
    }

    private func restoreResult(_ id: UUID, trashRoot: URL, fromServiceRecovery: Bool,
                               reviewed: SessionRestoreTarget? = nil, move: ((URL, URL) throws -> Void)?) throws -> RestoreResult {
        try locked {
            var entry = try read(id)
            if let reviewed, !reviewed.matches(entry) {
                throw JournalError(text: AppLanguage.text("سجل العنصر اتغير بعد مراجعة الجلسة؛ راجعه من جديد قبل الاسترجاع.", "The item record changed after session review. Review again before restoring."))
            }
            guard entry.originalURL.isFileURL else { throw JournalError(text: AppLanguage.text("مسار الاسترجاع غير مدعوم.", "Unsupported recovery path.")) }
            guard entry.canRestore, let trash = entry.trashURL, let snapshot = entry.trashSnapshot else {
                throw JournalError(text: AppLanguage.text("السجل ده مفيهوش عنصر مؤكَّد قابل للاسترجاع.", "This record has no confirmed restorable item."))
            }
            guard trash.isFileURL, trashRoot.isFileURL, trash.standardizedFileURL.resolvingSymlinksInPath() != trashRoot.standardizedFileURL.resolvingSymlinksInPath(),
                  FileActionValidator.covers(trashRoot, trash), !snapshot.isSymbolicLink else {
                throw JournalError(text: AppLanguage.text("مسار عنصر السلة غير صالح للاسترجاع.", "Invalid Trash item path for restoration."))
            }
            let source: URL
            let recoveryFolder: URL?
            if fromServiceRecovery {
                guard move != nil, entry.isSystemServiceMove, entry.serviceContentDigest != nil,
                      trash.deletingLastPathComponent().standardizedFileURL.path == trashRoot.standardizedFileURL.path,
                      try !Self.exists(trash) else {
                    throw JournalError(text: AppLanguage.text("انقل نفس ملف الخدمة من السلة لمجلد الاسترجاع الأول.", "Move the original service file from Trash to the recovery folder first."))
                }
                let folder = SystemServiceCapability.recoveryFolder(home: FS.home, id: id)
                _ = try SystemServiceCapability.recoveryFolderSnapshot(folder, home: FS.home, uid: getuid())
                recoveryFolder = folder
                source = folder.appendingPathComponent(trash.lastPathComponent)
            } else {
                source = trash
                recoveryFolder = nil
            }
            guard snapshot.matchesTrashItem(source) else {
                throw JournalError(text: fromServiceRecovery
                    ? AppLanguage.text("مجلد الاسترجاع مفيهوش نفس الملف المسجل. انقل الملف نفسه من فايندر.", "The recovery folder does not contain the recorded original. Move the same file through Finder.")
                    : AppLanguage.text("عنصر السلة اختفى أو اتغير، أو السلة اتفضت. مقدرناش نسترجعه تلقائيًا.", "Trash item disappeared, changed, or was deleted. Automatic restoration failed."))
            }
            func restorationPolicy(_ destination: URL) -> String? {
                if let proof = entry.originalUninstallProof, proof.match == .service {
                    let sourceItem = CleanItem(url: source, size: entry.size, snapshot: snapshot, uninstallProof: proof)
                    return SystemServiceCapability.restoreReason(item: sourceItem, destination: destination, contentDigest: entry.serviceContentDigest)
                }
                return SafetyGuard.reason(destination, restoring: true)
            }
            if let reason = restorationPolicy(entry.originalURL) { throw JournalError(text: reason) }
            let parent = entry.originalURL.deletingLastPathComponent().standardizedFileURL
            guard parent == parent.resolvingSymlinksInPath(),
                  let parentSnapshot = try? FileSnapshot.read(parent),
                  parentSnapshot.mode & UInt16(S_IFMT) == UInt16(S_IFDIR) else {
                throw JournalError(text: AppLanguage.text("الفولدر الأصلي مش متاح أو مساره اتغير. راجع المسار قبل الاسترجاع.", "Original folder is unavailable or its path changed. Review the path before restoring."))
            }
            var destination = entry.originalURL
            var suffix = 1
            while try Self.exists(destination) {
                let ext = entry.originalURL.pathExtension
                let stem = entry.originalURL.deletingPathExtension().lastPathComponent
                let name = stem + " (restored \(suffix))" + (ext.isEmpty ? "" : "." + ext)
                destination = parent.appendingPathComponent(name)
                suffix += 1
                guard suffix < 10_000 else { throw JournalError(text: AppLanguage.text("مقدرناش نختار اسم جديد للاسترجاع.", "Could not choose an unused restore name.")) }
            }
            let expectedTrashRoot = trashRoot.standardizedFileURL.resolvingSymlinksInPath()
            func validateRestorePaths() throws {
                guard trashRoot.standardizedFileURL.resolvingSymlinksInPath() == expectedTrashRoot,
                      FileActionValidator.covers(trashRoot, trash), snapshot.matchesTrashItem(source) else {
                    throw JournalError(text: AppLanguage.text("عنصر السلة أو مساره اتغير أثناء المراجعة.", "Trash item or path changed during review."))
                }
                if let recoveryFolder {
                    _ = try SystemServiceCapability.recoveryFolderSnapshot(recoveryFolder, home: FS.home, uid: getuid())
                    guard try !Self.exists(trash) else { throw JournalError(text: AppLanguage.text("ظهر ملف في مكان السلة المسجل. راجع المسارين.", "A file appeared at the recorded Trash location. Review both paths.")) }
                }
                if ExclusionPolicy.current.blocksAction(trash) || ExclusionPolicy.current.blocksAction(source) {
                    throw JournalError(text: AppLanguage.text("عنصر السلة مستثنى؛ الاسترجاع متوقف لحماية الاستثناء.", "Trash item excluded. Restoration is blocked to preserve the exclusion."))
                }
                if let reason = restorationPolicy(entry.originalURL) { throw JournalError(text: reason) }
                // The conflict name can have its own exclusion, independently of the original name.
                if let reason = restorationPolicy(destination) { throw JournalError(text: reason) }
                guard parent == parent.resolvingSymlinksInPath(),
                      let currentParent = try? FileSnapshot.read(parent), currentParent.isDirectory,
                      currentParent.identityKey == parentSnapshot.identityKey, currentParent.mode == parentSnapshot.mode else {
                    throw JournalError(text: AppLanguage.text("الفولدر الأصلي اتغير أثناء المراجعة؛ الاسترجاع متوقف.", "Original folder changed during review. Restoration is blocked."))
                }
            }
            try validateRestorePaths()
            entry.status = .restoring; entry.updatedAt = Date()
            entry.restoreSourceURL = source
            entry.restoreDestinationURL = destination
            entry.message = fromServiceRecovery ? AppLanguage.text("مكان ملف الخدمة قبل طلب الصلاحية ", "Service-file location before authorization ") + source.path : nil
            try save(entry)
            do {
                // Recheck immediately before the OS operation. moveItem never overwrites a conflict.
                try validateRestorePaths()
                if let move { try move(source, destination) }
                else { try FS.fm.moveItem(at: source, to: destination) }
                guard snapshot.matchesTrashItem(destination), try !Self.exists(source) else {
                    throw UncertainAdminRestore()
                }
            } catch is UncertainAdminRestore {
                // Keep the durable restoring checkpoint: never offer a blind retry.
                throw UncertainAdminRestore()
            } catch {
                // A mover can fail after it acted. Only an unchanged source proves refusal.
                guard snapshot.matchesTrashItem(source) else { throw UncertainAdminRestore() }
                entry.status = .moved
                entry.message = error.localizedDescription + (fromServiceRecovery ? AppLanguage.text("\nمسار الاسترجاع ", "\nRestore destination ") + source.path : "")
                entry.updatedAt = Date()
                try? save(entry)
                throw error
            }
            entry.status = .restored; entry.restoredURL = destination; entry.updatedAt = Date(); entry.message = nil
            do { try save(entry) }
            catch {
                // Do not move it back or report an OS restore failure. The durable restoring
                // checkpoint remains uncertain and cannot automatically retry the completed move.
                return RestoreResult(destination: destination, warning:
                    AppLanguage.text("العنصر اترجع فعلًا، لكن تحديث سجل الاسترجاع فشل. راجع المسار ده قبل أي محاولة تانية: ", "The item was restored, but its journal update failed. Review this path before another attempt: ")
                    + destination.path + "\n" + error.localizedDescription)
            }
            return RestoreResult(destination: destination, warning: nil)
        }
    }

    /// Explicit History retry only after an ordinary restore was denied for permissions.
    /// The normal restore checkpoint, exclusions, conflict choice and final journal update remain shared.
    func restoreAsAdministrator(_ id: UUID, fromServiceRecovery: Bool = false,
                                authorize: ((AdminTrash.Request) -> AdminTrash.Reply)? = nil) throws -> RestoreResult {
        let entry = try locked { try read(id) }
        return try restoreResult(id, trashRoot: FS.home.appendingPathComponent(".Trash"), fromServiceRecovery: fromServiceRecovery, move: { source, destination in
            let item = CleanItem(url: source, size: 0, uninstallProof: entry.originalUninstallProof)
            var request = try AdminTrash.request(item: item, selection: [item], destination: destination)
            request.serviceContentDigest = entry.serviceContentDigest
            if fromServiceRecovery {
                request.serviceRecoveryFolder = try SystemServiceCapability.recoveryFolderSnapshot(source.deletingLastPathComponent(), home: FS.home, uid: getuid())
            }
            try AdminTrash.validate(request)
            let reply = (authorize ?? AdminTrash.authenticate)(request)
            if AdminTrash.confirms(reply, destination: destination, snapshot: item.snapshot) {
                do { _ = try FileSnapshot.read(source) }
                catch let error as POSIXError where error.code == .ENOENT { return }
                catch { throw UncertainAdminRestore() }
            }
            guard item.snapshot?.matchesTrashItem(source) == true else { throw UncertainAdminRestore() }
            let fallback = fromServiceRecovery
                ? AppLanguage.text("الاسترجاع متنفذش؛ الملف لسه في مجلد الاسترجاع.", "Restoration did not run. The file remains in the recovery folder.")
                : AppLanguage.text("الاسترجاع متنفذش؛ العنصر لسه في السلة.", "Restoration did not run. The item remains in Trash.")
            throw JournalError(text: reply.error ?? fallback)
        })
    }

    private func update(_ id: UUID, _ change: (inout JournalEntry) throws -> Void) throws {
        try locked { var entry = try read(id); try change(&entry); entry.updatedAt = Date(); try save(entry) }
    }
    private func read(_ id: UUID) throws -> JournalEntry {
        let entry = try JSONDecoder().decode(JournalEntry.self, from: Data(contentsOf: file(id)))
        guard entry.schemaVersion == 1, entry.id == id else { throw JournalError(text: AppLanguage.text("صيغة سجل غير مدعومة؛ السجل محفوظ للمراجعة.", "Unsupported record format. The record is preserved for review.")) }
        return entry
    }
    private func save(_ entry: JournalEntry) throws {
        try FS.fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writeRecord(JSONEncoder().encode(entry), file(entry.id))
    }
    private func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString).appendingPathExtension("json") }
    private func locked<T>(_ work: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try work() }
    private static func exists(_ url: URL) throws -> Bool {
        do { _ = try FileSnapshot.read(url); return true }
        catch { if isMissing(error) { return false }; throw error }
    }
    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
            || (error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code))
    }
}
