// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CryptoKit
import Darwin

/// This capability does not relax URL-only SafetyGuard rules. It accepts one
/// proved, immutable-in-review, root-owned third-party daemon plist, never a directory.
enum SystemServiceCapability {
    static let root = URL(fileURLWithPath: "/Library/LaunchDaemons")

    static func pathReason(_ url: URL, label: String, metadata: stat) -> String? {
        guard url.isFileURL, url.path == url.standardizedFileURL.path,
              url.path == url.resolvingSymlinksInPath().path,
              url.deletingLastPathComponent().path == root.path,
              url.pathExtension == "plist", !url.lastPathComponent.hasPrefix("."),
              !url.lastPathComponent.lowercased().hasPrefix("com.apple."),
              ApplicationInventory.validIdentifier(label), !label.lowercased().hasPrefix("com.apple.") else {
            return AppLanguage.text("مش ملف خدمة طرف ثالث مباشر في المسار المسموح.", "Not a direct third-party service file in the permitted location.")
        }
        guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_uid == 0,
              metadata.st_nlink == 1, metadata.st_mode & 0o022 == 0,
              metadata.st_flags & UInt32(SF_RESTRICTED | SF_IMMUTABLE | SF_APPEND | UF_IMMUTABLE | UF_APPEND) == 0 else {
            return AppLanguage.text("ملف الخدمة مش مملوك للمدير بشكل آمن، أو رابط/مشترك أو محمي.", "The service file is not securely root-owned, or is linked, shared, or protected.")
        }
        return nil
    }

    static func scanReason(_ url: URL, label: String) -> String? {
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else { return AppLanguage.text("تعذرت قراءة هوية ملف الخدمة.", "Could not read service-file identity.") }
        return pathReason(url, label: label, metadata: metadata)
    }

    static func service(_ item: CleanItem) -> UninstallService? {
        guard let proof = item.uninstallProof, proof.match == .service,
              let services = proof.services, services.count == 1,
              let service = services.first, service.scope == .system, service.canStop,
              service.plist.path == item.url.path, item.snapshot == service.snapshot else { return nil }
        return service
    }

    static func exclusiveOwnerReason(_ proof: UninstallProof, service: UninstallService) -> String? {
        let inventory = ApplicationInventory.read(roots: proof.applicationRoots, context: ScanContext(exclusions: .current))
        guard inventory.ownershipKnown,
              inventory.apps.contains(where: { $0.url.path == proof.ownerURL.path && $0.bundleID == proof.ownerBundleID }) else {
            return AppLanguage.text("حصر مالكي خدمة المدير غير مكتمل؛ الاستثناء متوقف.", "Administrator service owner inventory is incomplete. The exception is blocked.")
        }
        for other in inventory.apps where other.url.path != proof.ownerURL.path {
            if other.bundleID.caseInsensitiveCompare(proof.ownerBundleID) == .orderedSame {
                return AppLanguage.text("فيه نسخة تانية من نفس التطبيق؛ خدمة المدير ممكن تكون مشتركة.", "Another copy of this app exists. Its administrator service may be shared.")
            }
            let info = other.url.appendingPathComponent("Contents/Info.plist")
            // Wrapped iOS bundles cannot declare macOS privileged executables.
            if ApplicationInventory.wrappedMetadata(other.url) != nil || !ApplicationInventory.validIdentifier(other.bundleID) { continue }
            guard let snapshot = try? FileSnapshot.read(info), snapshot.isRegularFile, snapshot.size <= 1_048_576,
                  let data = try? BrowserFileIO.readIndex(info, home: other.url, maxBytes: 1_048_576,
                    context: ScanContext(exclusions: .current)).get(),
                  let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  snapshot.matches(info) else { return AppLanguage.text("هوية تطبيق آخر اتغيرت أثناء مراجعة ملكية الخدمة؛ النقل متوقف.", "Another app's identity changed during ownership review. Moving is blocked.") }
            if (dict["SMPrivilegedExecutables"] as? [String: String])?[service.label] != nil {
                return AppLanguage.text("تطبيق تاني بيعلن استخدام نفس المساعد؛ خدمة المدير محفوظة.", "Another app declares the same helper. Its administrator service is preserved.")
            }
        }
        return nil
    }

    static func actionReason(_ item: CleanItem) -> String? {
        let base = SafetyGuard.reason(item.url)
        guard base != nil else { return nil }
        guard let service = service(item), let proof = item.uninstallProof else { return base }
        if let reason = scanReason(item.url, label: service.label) { return reason }
        if let reason = SafetyGuard.criticalReason(item.url) { return reason }
        if ExclusionPolicy.current.blocksAction(item.url) { return AppLanguage.text("ملف الخدمة مستثنى.", "Service file excluded.") }
        if let reason = SafetyGuard.reason(proof.ownerURL) { return reason }
        return FileActionValidator.reason(item, selection: [item])
    }

    static func validateStop(_ r: AdminTrash.Request) throws -> UninstallService {
        guard geteuid() == r.uid, !r.restoring, let requested = r.serviceToStop,
              let service = service(r.item), requested == service, r.uid != 0,
              requested.scope == .system, requested.requiresAdministrator,
              r.preferencesSnapshot == (try? FileSnapshot.read(r.preferences)),
              r.item.snapshot?.matches(r.item.url) == true,
              r.parent.matchesIdentity(r.item.url.deletingLastPathComponent()),
              r.home.path == r.home.standardizedFileURL.resolvingSymlinksInPath().path,
              r.preferences.path == r.home.appendingPathComponent("Library/Preferences/" + (Bundle.main.bundleIdentifier ?? "app.sweeply") + ".plist").path,
              !r.exclusions.blocksAction(r.item.url) else {
            throw JournalError(text: AppLanguage.text("طلب إيقاف الخدمة مش مطابق للمراجعة.", "The service stop request does not match the reviewed action."))
        }
        if let reason = actionReason(r.item) { throw JournalError(text: reason) }
        guard let owner = r.item.uninstallProof?.ownerURL else { throw JournalError(text: AppLanguage.text("هوية المالك ناقصة.", "Owner identity is incomplete.")) }
        if let reason = SafetyGuard.runningApplicationReason(owner,
            runningBundles: NSWorkspace.shared.runningApplications.compactMap(\.bundleURL)) { throw JournalError(text: reason) }
        return service
    }

    /// Restoring a root service requires its original app restored first, with
    /// the original app/program identities intact. Never overwrite/create a second
    /// launchd file for the same label under a conflict name.
    static func recoveryFolder(home: URL, id: UUID) -> URL {
        home.appendingPathComponent("Library/Application Support/Sweeply/ServiceRecovery", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Check the dedicated, user-owned directory and its parent without repairing either one.
    static func recoveryFolderSnapshot(_ folder: URL, home: URL, uid: uid_t) throws -> FileSnapshot {
        guard let id = UUID(uuidString: folder.lastPathComponent),
              folder.path == recoveryFolder(home: home, id: id).path else {
            throw JournalError(text: AppLanguage.text("مسار مجلد استرجاع الخدمة غير صالح.", "Invalid service recovery folder path."))
        }
        let policy = ExclusionPolicy.current
        for directory in [folder.deletingLastPathComponent(), folder] {
            var metadata = stat()
            guard directory.path == directory.standardizedFileURL.resolvingSymlinksInPath().path,
                  !policy.blocksAction(directory), uid != 0,
                  lstat(directory.path, &metadata) == 0,
                  metadata.st_mode & S_IFMT == S_IFDIR, metadata.st_uid == uid,
                  metadata.st_mode & 0o077 == 0 else {
                throw JournalError(text: AppLanguage.text("مجلد استرجاع الخدمة اتغيّر أو صلاحياته مش مناسبة.", "Recovery folder changed or its permissions are unsuitable."))
            }
            if directory.path == folder.path { return FileSnapshot(value: metadata) }
        }
        throw JournalError(text: AppLanguage.text("مجلد استرجاع الخدمة غير متاح.", "Recovery folder unavailable."))
    }

    private static func serviceData(_ item: CleanItem) throws -> Data {
        guard let snapshot = item.snapshot, snapshot.isRegularFile, snapshot.matchesTrashItem(item.url) else {
            throw JournalError(text: AppLanguage.text("هوية ملف الخدمة اتغيّرت.", "Service-file identity changed."))
        }
        let data = try BrowserFileIO.readIndex(item.url, home: item.url.deletingLastPathComponent(),
            maxBytes: 1_048_576, context: ScanContext(exclusions: .current), searchOnlyParent: true).get()
        guard snapshot.matchesTrashItem(item.url) else { throw JournalError(text: AppLanguage.text("ملف الخدمة اتغيّر أثناء القراءة.", "Service file changed while reading.")) }
        return data
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func contentDigest(_ item: CleanItem) throws -> String { try digest(serviceData(item)) }

    static let unreadableRecoveryFile = "تعذرت قراءة محتوى ملف الخدمة. تقدر تجهّز استرجاعه بفايندر من سجل التنظيف."

    static func restoreReason(item: CleanItem, destination: URL, contentDigest: String? = nil) -> String? {
        guard let proof = item.uninstallProof, proof.match == .service,
              let service = proof.services?.first, proof.services?.count == 1,
              service.scope == .system, service.canStop,
              destination.path == service.plist.path,
              destination.deletingLastPathComponent().path == root.path,
              destination.path == destination.standardizedFileURL.resolvingSymlinksInPath().path,
              !ExclusionPolicy.current.blocksAction(destination),
              !ExclusionPolicy.current.blocksAction(item.url),
              proof.ownerSnapshot.matchesTrashItem(proof.ownerURL),
              proof.infoSnapshot.matches(proof.ownerURL.appendingPathComponent("Contents/Info.plist")),
              service.programSnapshot?.matches(service.program) == true,
              let owner = try? ApplicationInventory.metadata(proof.ownerURL), owner.bundleID == proof.ownerBundleID,
              !AppRemovalPlan.isAppleSigned(owner.url),
              FileActionValidator.covers(owner.url, service.program),
              service.snapshot.matchesTrashItem(item.url),
              item.snapshot?.matchesTrashItem(item.url) == true else {
            return AppLanguage.text("استرجاع خدمة المدير محتاج التطبيق الأصلي بهويته الأول، ومن غير تعارض في اسم الخدمة.", "Restoring an administrator service requires the original app identity and no service-name conflict.")
        }
        if let reason = SafetyGuard.reason(proof.ownerURL) { return reason }
        if let reason = exclusiveOwnerReason(proof, service: service) { return reason }
        guard UninstallServices.absent(service, runner: UninstallServices.runCommand) else {
            return AppLanguage.text("معرّف الخدمة مسجل أو حالته غير مؤكدة؛ الاسترجاع متوقف لحماية الخدمات.", "The service label is registered or its state is uncertain. Restoration is blocked to protect services.")
        }
        var metadata = stat()
        guard lstat(item.url.path, &metadata) == 0 else { return AppLanguage.text("عنصر السلة مش متاح.", "Trash item unavailable.") }
        // Validate its former path against the current, still-root-owned Trash item.
        if let reason = pathReason(service.plist, label: service.label, metadata: metadata) { return reason }
        let data: Data
        do {
            data = try serviceData(item)
        } catch {
            return unreadableRecoveryFile
        }
        guard let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              dict["Label"] as? String == service.label,
              (dict["Program"] as? String ?? (dict["ProgramArguments"] as? [String])?.first) == service.program.path,
              contentDigest.map({ $0 == digest(data) }) ?? true,
              item.snapshot?.matchesTrashItem(item.url) == true else {
            return AppLanguage.text("محتوى ملف الخدمة مش مطابق للملف الأصلي.", "Service-file contents do not match the original.")
        }
        if (try? FileSnapshot.read(destination)) != nil { return AppLanguage.text("اسم الخدمة موجود؛ الاسترجاع متوقف من غير استبدال أو تسجيل مكرر.", "Service name exists. Restoration is blocked without replacement or duplicate registration.") }
        return nil
    }
}

extension SafetyGuard {
    /// The URL-only gate stays closed to /Library. Only this full proof can
    /// authorize the single scoped service file, including its execution checks.
    static func actionReason(_ item: CleanItem) -> String? {
        SystemServiceCapability.actionReason(item)
    }
}

/// One-shot service authorization, then individually verified root-file transfers,
/// then ordinary data/app removal. No root service file is left pending while its app moves.
@MainActor
enum SystemServiceRemoval {
    static func move(_ items: [CleanItem], journal: OperationJournal,
                     authorize: @escaping (AdminTrash.Request) -> AdminTrash.Reply,
                     runner: @escaping LoginItemsService.Runner = UninstallServices.runCommand, batchID: UUID = UUID()) async -> TrashResult {
        var result = TrashResult()
        let prep = await Task.detached { UninstallServices.prepare(items, journal: journal, runner: runner, batchID: batchID) }.value
        result.warnings += prep.warnings
        if let refusal = prep.blocked.first(where: { !prep.administration.contains($0.key) })?.value {
            result.failed = items.map { ($0.url, refusal) }; return result
        }
        let services = Array(Set(items.flatMap { $0.uninstallProof?.services ?? [] }))
            .filter(\.requiresAdministrator).sorted { $0.plist.path < $1.plist.path }
        for service in services {
            guard let ownerProof = items.compactMap(\.uninstallProof).first(where: { $0.services?.contains(service) == true }) else {
                result.failed = items.map { ($0.url, AppLanguage.text("إثبات ملكية الخدمة ناقص.", "Service ownership evidence is incomplete.")) }; return result
            }
            var serviceProof = ownerProof
            serviceProof.match = .service; serviceProof.services = [service]
            let serviceItem = CleanItem(url: service.plist, size: service.snapshot.size,
                recommended: false, snapshot: service.snapshot, uninstallProof: serviceProof)
            let id: UUID
            do {
                id = try journal.planService(service, batchID: batchID)
            } catch {
                result.failed = items.map { ($0.url, AppLanguage.text("حفظ سجل طلب الصلاحية فشل؛ الإيقاف والنقل متنفذوش.", "Could not save the authorization checkpoint. No service stop or file move ran.")) }
                return result
            }
            do {
                if let refusal = SafetyGuard.actionReason(serviceItem) { throw JournalError(text: refusal) }
                var request = try AdminTrash.request(item: serviceItem, selection: items)
                request.serviceToStop = service
                _ = try SystemServiceCapability.validateStop(request)
                let reply: AdminTrash.Reply
                if UninstallServices.absent(service, runner: runner) {
                    reply = .init(destination: nil, error: nil, serviceStopped: true)
                } else {
                    reply = authorize(request)
                }
                guard reply.serviceStopped == true, UninstallServices.absent(service, runner: runner),
                      service.snapshot.matches(service.plist), ownerProof.ownerSnapshot.matches(ownerProof.ownerURL),
                      ownerProof.infoSnapshot.matches(ownerProof.ownerURL.appendingPathComponent("Contents/Info.plist")) else {
                    let reason = reply.error ?? AppLanguage.text("إيقاف الخدمة مش مؤكد؛ مفيش نقل ملفات.", "Service stop is unconfirmed. No files moved.")
                    if reply.definitelyRefused { try? journal.failed(id, message: reason) }
                    else { try? journal.uncertain(id, message: reason) }
                    result.failed = items.map { ($0.url, reason) }; return result
                }
                try journal.serviceStopped(id)
                result.warnings.append(AppLanguage.text("خدمة المدير ", "Administrator service ") + service.label + AppLanguage.text(" مش مسجلة دلوقتي. الاسترجاع لا يعيد تسجيلها تلقائيًا.", " is currently unregistered. Restoring does not automatically register it."))
            } catch {
                try? journal.uncertain(id, message: error.localizedDescription)
                result.failed = items.map { ($0.url, error.localizedDescription) }; return result
            }
        }
        let normalized = FileActionValidator.normalized(items)
        let rootFiles = normalized.filter { SystemServiceCapability.service($0) != nil }
        for item in rootFiles {
            let moved = await TrashService.moveToTrashAsAdministrator([item], journal: journal,
                authorize: authorize, handlingSystemServices: true, batchID: batchID)
            result = result.completingAdministratorRetry(with: moved)
            guard moved.trashed.contains(item.url) else {
                result.failed += normalized.filter { !result.trashed.contains($0.url) && $0.url != item.url }
                    .map { ($0.url, AppLanguage.text("نقل ملف الخدمة ما اتأكدش؛ سيبنا باقي الملفات والتطبيق في مكانهم.", "Service-file move unconfirmed. Remaining files and the app were left in place.")) }
                return result
            }
        }
        let remaining = normalized.filter { !result.trashed.contains($0.url) }.map { reviewed -> CleanItem in
            var item = reviewed
            if item.uninstallProof?.match != .service {
                item.uninstallProof?.services?.removeAll { service in result.trashed.contains(service.plist) }
            }
            return item
        }
        let ordinary = await Task.detached {
            TrashService.moveToTrash(remaining, journal: journal, serviceRunner: runner, systemAuthorizationComplete: true, batchID: batchID)
        }.value
        result = result.completingAdministratorRetry(with: ordinary)
        if !ordinary.needsAdmin.isEmpty {
            let retry = await TrashService.moveToTrashAsAdministrator(ordinary.needsAdmin, journal: journal,
                authorize: authorize, handlingSystemServices: true, batchID: batchID)
            result = result.completingAdministratorRetry(with: retry)
        }
        return result
    }
}
