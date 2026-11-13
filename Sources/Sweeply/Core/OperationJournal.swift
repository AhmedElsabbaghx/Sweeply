import Foundation
import Darwin

struct JournalEntry: Identifiable, Codable {
    enum Status: String, Codable { case planned, moved, failed, restoring, restored, untracked, serviceStopped }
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
        case .planned: "العملية محتاجة مراجعة — قد تكون اتقطعت"
        case .moved: "اتنقل للسلة"
        case .failed: "متنقلش"
        case .restoring: "الاسترجاع محتاج مراجعة — قد يكون اتقطع"
        case .restored: "اترجع"
        case .untracked: "اتنقل؛ الاسترجاع التلقائي غير متاح"
        case .serviceStopped: "الخدمة وقفت واتلغى تسجيلها؛ ده مش نقل ملف"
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
        case .matching: "موجود في مكانه المسجل بالسلة؛ هنراجع هويته تاني قبل الاسترجاع."
        case .missing: "مش موجود في مساره المسجل بالسلة دلوقتي؛ ممكن يكون اتنقل أو اتحذف خارج سويبلي. واقعة النقل محفوظة في السجل."
        case .changed: "العنصر في مسار السلة اتغيّر؛ استرجاعه مقفول لحماية ملفاتك."
        case .unreadable: "مش قادرين نتحقق من وجود العنصر في السلة بسبب الوصول؛ ده مش دليل إنه اتحذف."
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

struct JournalListing {
    let entries: [JournalEntry]
    let unreadableCount: Int
}

struct JournalError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

struct UncertainAdminRestore: LocalizedError {
    var errorDescription: String? { "نتيجة الاسترجاع غير مؤكدة؛ راجع السجل والمسارين قبل إعادة المحاولة." }
}

struct RestoreResult: Sendable {
    let destination: URL
    let warning: String?

    var message: String {
        "اترجع العنصر باسم: " + destination.lastPathComponent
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
                throw JournalError(text: "هوية وجهة السلة مختلفة عن العنصر المراجع؛ الاسترجاع التلقائي متوقف.")
            }
            entry.trashSnapshot = observed
            entry.status = entry.trashSnapshot == nil ? .untracked : .moved
            if entry.trashSnapshot == nil { entry.message = "اتنقل للسلة، لكن مقدرناش نحفظ وجهة مؤكدة للاسترجاع." }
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
            entry.message = "إيقاف خدمة: " + service.label + "؛ الاسترجاع للسلة بيرجّع الملف فقط، مش تسجيل الخدمة."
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
                    guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw JournalError(text: "اسم سجل غير معروف") }
                    entries.append(try read(id))
                } catch { unreadable += 1 }
            }
            return JournalListing(entries: entries.sorted { $0.createdAt > $1.createdAt }, unreadableCount: unreadable)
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
                throw JournalError(text: "مسار الاسترجاع المسجل غير مطابق لمجلد الخدمة.")
            }
            guard try Self.exists(prepared) else { return false }
            guard try !Self.exists(trash) else {
                throw JournalError(text: "فيه عنصر في مسار السلة كمان؛ راجع المسارين قبل الاسترجاع.")
            }
            guard snapshot.matchesTrashItem(prepared),
                  let digest = entry.serviceContentDigest,
                  try SystemServiceCapability.contentDigest(CleanItem(url: prepared, size: entry.size, snapshot: snapshot)) == digest else {
                throw JournalError(text: "مجلد الاسترجاع فيه ملف مختلف عن الملف المسجّل. راجعه في فايندر.")
            }
            return true
        }
    }

    func prepareServiceRecovery(_ id: UUID) throws -> (file: URL, folder: URL) {
        try locked {
            var entry = try read(id)
            guard entry.serviceContentDigest != nil,
                  let file = entry.verifiedServiceTrashURL(in: FS.home.appendingPathComponent(".Trash")) else {
                throw JournalError(text: "ملف الخدمة غير متاح للتجهيز من السجل.")
            }
            let folder = SystemServiceCapability.recoveryFolder(home: FS.home, id: id)
            var ancestor = folder
            while ancestor.path != FS.home.path {
                if try Self.exists(ancestor) {
                    guard ancestor.path == ancestor.resolvingSymlinksInPath().path,
                          (try? FileSnapshot.read(ancestor))?.isDirectory == true else {
                        throw JournalError(text: "مسار مجلد الاسترجاع اتغيّر.")
                    }
                }
                ancestor.deleteLastPathComponent()
            }
            try FS.fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            _ = try SystemServiceCapability.recoveryFolderSnapshot(folder, home: FS.home, uid: getuid())
            guard try !Self.exists(folder.appendingPathComponent(file.lastPathComponent)) else {
                throw JournalError(text: "فيه ملف بالاسم ده في مجلد الاسترجاع. راجعه قبل أي نقل.")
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

    private func restoreResult(_ id: UUID, trashRoot: URL, fromServiceRecovery: Bool,
                               move: ((URL, URL) throws -> Void)?) throws -> RestoreResult {
        try locked {
            var entry = try read(id)
            guard entry.originalURL.isFileURL else { throw JournalError(text: "مسار الاسترجاع غير مدعوم.") }
            guard entry.canRestore, let trash = entry.trashURL, let snapshot = entry.trashSnapshot else {
                throw JournalError(text: "السجل ده مفيهوش عنصر مؤكَّد قابل للاسترجاع.")
            }
            guard trash.isFileURL, trashRoot.isFileURL, trash.standardizedFileURL.resolvingSymlinksInPath() != trashRoot.standardizedFileURL.resolvingSymlinksInPath(),
                  FileActionValidator.covers(trashRoot, trash), !snapshot.isSymbolicLink else {
                throw JournalError(text: "مسار عنصر السلة غير صالح للاسترجاع.")
            }
            let source: URL
            let recoveryFolder: URL?
            if fromServiceRecovery {
                guard move != nil, entry.isSystemServiceMove, entry.serviceContentDigest != nil,
                      trash.deletingLastPathComponent().standardizedFileURL.path == trashRoot.standardizedFileURL.path,
                      try !Self.exists(trash) else {
                    throw JournalError(text: "انقل نفس ملف الخدمة من السلة لمجلد الاسترجاع الأول.")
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
                    ? "مجلد الاسترجاع مفيهوش نفس الملف المسجل. انقل الملف نفسه من فايندر."
                    : "عنصر السلة اختفى أو اتغير، أو السلة اتفضت. مقدرناش نسترجعه تلقائيًا.")
            }
            func restorationPolicy(_ destination: URL) -> String? {
                if let proof = entry.originalUninstallProof, proof.match == .service {
                    let sourceItem = CleanItem(url: source, size: entry.size, snapshot: snapshot, uninstallProof: proof)
                    return SystemServiceCapability.restoreReason(item: sourceItem, destination: destination, contentDigest: entry.serviceContentDigest)
                }
                return SafetyGuard.reason(destination)
            }
            if let reason = restorationPolicy(entry.originalURL) { throw JournalError(text: reason) }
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
            let expectedTrashRoot = trashRoot.standardizedFileURL.resolvingSymlinksInPath()
            func validateRestorePaths() throws {
                guard trashRoot.standardizedFileURL.resolvingSymlinksInPath() == expectedTrashRoot,
                      FileActionValidator.covers(trashRoot, trash), snapshot.matchesTrashItem(source) else {
                    throw JournalError(text: "عنصر السلة أو مساره اتغير أثناء المراجعة.")
                }
                if let recoveryFolder {
                    _ = try SystemServiceCapability.recoveryFolderSnapshot(recoveryFolder, home: FS.home, uid: getuid())
                    guard try !Self.exists(trash) else { throw JournalError(text: "ظهر ملف في مكان السلة المسجل. راجع المسارين.") }
                }
                if ExclusionPolicy.current.blocksAction(trash) || ExclusionPolicy.current.blocksAction(source) {
                    throw JournalError(text: "عنصر السلة مستثنى؛ الاسترجاع متوقف لحماية الاستثناء.")
                }
                if let reason = restorationPolicy(entry.originalURL) { throw JournalError(text: reason) }
                // The conflict name can have its own exclusion, independently of the original name.
                if let reason = restorationPolicy(destination) { throw JournalError(text: reason) }
                guard parent == parent.resolvingSymlinksInPath(),
                      let currentParent = try? FileSnapshot.read(parent), currentParent.isDirectory,
                      currentParent.identityKey == parentSnapshot.identityKey, currentParent.mode == parentSnapshot.mode else {
                    throw JournalError(text: "الفولدر الأصلي اتغير أثناء المراجعة؛ الاسترجاع متوقف.")
                }
            }
            try validateRestorePaths()
            entry.status = .restoring; entry.updatedAt = Date()
            entry.restoreSourceURL = source
            entry.restoreDestinationURL = destination
            entry.message = fromServiceRecovery ? "مكان ملف الخدمة قبل طلب الصلاحية " + source.path : nil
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
                entry.message = error.localizedDescription + (fromServiceRecovery ? "\nمسار الاسترجاع " + source.path : "")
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
                    "العنصر اترجع فعلًا، لكن تحديث سجل الاسترجاع فشل. راجع المسار ده قبل أي محاولة تانية: "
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
                ? "الاسترجاع متنفذش؛ الملف لسه في مجلد الاسترجاع."
                : "الاسترجاع متنفذش؛ العنصر لسه في السلة."
            throw JournalError(text: reply.error ?? fallback)
        })
    }

    private func update(_ id: UUID, _ change: (inout JournalEntry) throws -> Void) throws {
        try locked { var entry = try read(id); try change(&entry); entry.updatedAt = Date(); try save(entry) }
    }
    private func read(_ id: UUID) throws -> JournalEntry {
        let entry = try JSONDecoder().decode(JournalEntry.self, from: Data(contentsOf: file(id)))
        guard entry.schemaVersion == 1, entry.id == id else { throw JournalError(text: "صيغة سجل غير مدعومة؛ السجل محفوظ للمراجعة.") }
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
