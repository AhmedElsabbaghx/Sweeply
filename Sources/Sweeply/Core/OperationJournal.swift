import Foundation
import Darwin

struct JournalEntry: Identifiable, Codable {
    enum Status: String, Codable { case planned, moved, failed, restoring, restored, untracked }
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

    var canRestore: Bool { status == .moved && trashURL != nil && trashSnapshot != nil }
    var statusTitle: String {
        switch status {
        case .planned: "العملية محتاجة مراجعة — قد تكون اتقطعت"
        case .moved: "اتنقل للسلة"
        case .failed: "متنقلش"
        case .restoring: "الاسترجاع محتاج مراجعة — قد يكون اتقطع"
        case .restored: "اترجع"
        case .untracked: "اتنقل؛ الاسترجاع التلقائي غير متاح"
        }
    }
}

struct JournalListing {
    let entries: [JournalEntry]
    let unreadableCount: Int
}

struct JournalError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

/// One atomic JSON file per entry keeps durable per-item updates independent of history size.
/// A failed history write blocks a move before it starts; post-move failures are reported separately.
final class OperationJournal: @unchecked Sendable {
    static let shared = OperationJournal(directory: FS.library.appendingPathComponent("Application Support/Sweeply/History"))
    let directory: URL
    private let lock = NSLock()

    init(directory: URL) { self.directory = directory }

    func plan(_ item: CleanItem, batchID: UUID) throws -> UUID {
        try locked {
            let now = Date()
            let entry = JournalEntry(schemaVersion: 1, id: UUID(), batchID: batchID, originalURL: item.url, originalSnapshot: item.snapshot,
                                     size: item.size, createdAt: now, updatedAt: now, status: .planned)
            try save(entry)
            return entry.id
        }
    }

    func moved(_ id: UUID, destination: URL?) throws {
        try update(id) { entry in
            entry.trashURL = destination
            entry.trashSnapshot = destination.flatMap { try? FileSnapshot.read($0) }
            entry.status = entry.trashSnapshot == nil ? .untracked : .moved
            if entry.trashSnapshot == nil { entry.message = "اتنقل للسلة، لكن مقدرناش نحفظ وجهة مؤكدة للاسترجاع." }
        }
    }

    func failed(_ id: UUID, message: String) throws {
        try update(id) { entry in entry.status = .failed; entry.message = message }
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
                    guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw JournalError(text: "اسم سجل غير معروف") }
                    entries.append(try read(id))
                } catch { unreadable += 1 }
            }
            return JournalListing(entries: entries.sorted { $0.createdAt > $1.createdAt }, unreadableCount: unreadable)
        }
    }

    /// Restore only verified items from the expected Trash root. Conflicts keep both copies.
    /// The injectable root is used exclusively by fixture tests; the app always uses ~/.Trash.
    func restore(_ id: UUID, trashRoot: URL = FS.home.appendingPathComponent(".Trash")) throws -> URL {
        try locked {
            var entry = try read(id)
            guard entry.originalURL.isFileURL else { throw JournalError(text: "مسار الاسترجاع غير مدعوم.") }
            guard entry.canRestore, let trash = entry.trashURL, let snapshot = entry.trashSnapshot else {
                throw JournalError(text: "السجل ده مفيهوش عنصر مؤكَّد قابل للاسترجاع.")
            }
            guard trash.isFileURL, trashRoot.isFileURL, trash.standardizedFileURL.resolvingSymlinksInPath() != trashRoot.standardizedFileURL.resolvingSymlinksInPath(),
                  FileActionValidator.covers(trashRoot, trash), !snapshot.isSymbolicLink,
                  snapshot.matchesTrashItem(trash) else {
                throw JournalError(text: "عنصر السلة اختفى أو اتغير، أو السلة اتفضت. مقدرناش نسترجعه تلقائيًا.")
            }
            if let reason = SafetyGuard.reason(entry.originalURL) { throw JournalError(text: reason) }
            let parent = entry.originalURL.deletingLastPathComponent().standardizedFileURL
            guard parent == parent.resolvingSymlinksInPath(),
                  let parentSnapshot = try? FileSnapshot.read(parent),
                  parentSnapshot.mode & UInt16(S_IFMT) == UInt16(S_IFDIR) else {
                throw JournalError(text: "الفولدر الأصلي مش متاح أو مساره اتغير. راجع المسار قبل الاسترجاع.")
            }
            var destination = entry.originalURL
            var suffix = 1
            while try Self.exists(destination) {
                let ext = entry.originalURL.pathExtension
                let stem = entry.originalURL.deletingPathExtension().lastPathComponent
                let name = stem + " (restored \(suffix))" + (ext.isEmpty ? "" : "." + ext)
                destination = parent.appendingPathComponent(name)
                suffix += 1
                guard suffix < 10_000 else { throw JournalError(text: "مقدرناش نختار اسم جديد للاسترجاع.") }
            }
            entry.status = .restoring; entry.updatedAt = Date(); entry.message = nil
            try save(entry)
            do {
                // Recheck immediately before the OS operation. moveItem never overwrites a conflict.
                guard snapshot.matchesTrashItem(trash) else { throw JournalError(text: "عنصر السلة اتغير أثناء المراجعة.") }
                try FS.fm.moveItem(at: trash, to: destination)
            } catch {
                entry.status = .moved; entry.message = error.localizedDescription; entry.updatedAt = Date()
                try? save(entry)
                throw error
            }
            entry.status = .restored; entry.restoredURL = destination; entry.updatedAt = Date()
            try save(entry)
            return destination
        }
    }

    private func update(_ id: UUID, _ change: (inout JournalEntry) -> Void) throws {
        try locked { var entry = try read(id); change(&entry); entry.updatedAt = Date(); try save(entry) }
    }
    private func read(_ id: UUID) throws -> JournalEntry {
        let entry = try JSONDecoder().decode(JournalEntry.self, from: Data(contentsOf: file(id)))
        guard entry.schemaVersion == 1, entry.id == id else { throw JournalError(text: "صيغة سجل غير مدعومة؛ السجل محفوظ للمراجعة.") }
        return entry
    }
    private func save(_ entry: JournalEntry) throws {
        try FS.fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entry).write(to: file(entry.id), options: .atomic)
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
