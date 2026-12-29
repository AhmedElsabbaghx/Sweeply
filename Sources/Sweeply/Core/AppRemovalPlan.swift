// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin
import Security

/// Read-only candidates include non-actionable evidence. A missing size is not zero bytes.
struct UninstallObservation: Identifiable, Sendable {
    // Several services can reference one shared helper. Keep each explanation visible.
    var id: String { url.path + "\u{0}" + evidence + "\u{0}" + refusal }
    let url: URL
    let size: Int64?
    let evidence: String
    let refusal: String
}

struct AppRemovalPlan: Sendable {
    var items: [CleanItem] = []
    var observations: [UninstallObservation] = []
    var services: [UninstallService] = []
    var servicesComplete = false
    var ownershipCoverage: AppUninstaller.OwnershipCoverage?

    static func inspect(_ app: AppInfo, context: ScanContext = ScanContext(),
                        library: URL = FS.library,
                        applicationRoots: [URL] = ApplicationInventory.defaultRoots,
                        serviceRoots: [UninstallServiceRoot]? = nil) -> Self {
        context.describeScope(AppLanguage.text("ملفات الدعم والخدمات اللي ممكن تكون مرتبطة بتطبيق «", "Support files and services possibly associated with “") + app.name + AppLanguage.text("»، مع مراجعة ملكيتها.", "”, with ownership review."),
                              paths: [app.url])
        var plan = Self()
        let review = AppUninstaller.reviewLeftovers(for: app, context: context, library: library, applicationRoots: applicationRoots)
        let legacy = review.items
        plan.ownershipCoverage = review.coverage
        guard let owner = try? ApplicationInventory.metadata(app.url),
              app.snapshot.map({ $0 == owner.snapshot }) ?? true,
              app.infoSnapshot.map({ $0 == owner.infoSnapshot }) ?? true,
              owner.bundleID == app.bundleID else { return plan }
        guard !owner.bundleID.lowercased().hasPrefix("com.apple."),
              !isAppleSigned(owner.url), SafetyGuard.canTrash(owner.url) else {
            context.record(owner.url, error: NSError(domain: "Sweeply.AppRemoval", code: 1,
                userInfo: [NSLocalizedDescriptionKey: AppLanguage.text("التطبيق محمي من الإزالة حسب قواعد Sweeply.", "The app is protected by Sweeply's removal policy.")]))
            return plan
        }
        let inventory = ApplicationInventory.read(roots: applicationRoots, context: context)
        let roots = serviceRoots ?? UninstallServiceRoot.defaults(library: library)
        let scan = UninstallServices.inspect(owner: owner, roots: roots, context: context)
        plan.services = scan.services
        plan.servicesComplete = scan.complete
        plan.observations = scan.observations
        // Containers and Application Support can hold projects and documents, even
        // under an exact identifier. Preserve them rather than guess which descendants are data.
        for item in legacy {
            let proof = item.uninstallProof!
            let refusal: String?
            if proof.match == .displayName { refusal = AppLanguage.text("تطابق الاسم مش دليل كافي على الملكية.", "A name match does not prove ownership.") }
            else if ["Application Support", "Containers"].contains(proof.place) {
                refusal = AppLanguage.text("ممكن يحتوي على مستندات أو مشاريع؛ محفوظ ومش متاح للنقل الجماعي.", "May contain documents or projects. Preserved and excluded from batch removal.")
            } else if proof.match != .appBundle { refusal = UninstallPersonalData.refusal(item.url) }
            else { refusal = nil }
            if let refusal {
                plan.observations.append(.init(url: item.url, size: item.size, evidence: item.detail ?? "", refusal: refusal))
            } else {
                var safe = item
                safe.recommended = false
                safe.uninstallProof?.services = scan.services
                safe.uninstallProof?.serviceRoots = roots
                safe.uninstallProof?.serviceCoverageComplete = scan.complete
                safe.detail = (proof.match == .appBundle ? AppLanguage.text("التطبيق نفسه — إزالة ضمن النطاق المفحوص فقط", "The app itself — removal within the scanned scope only") : item.detail ?? "")
                if (try? FileManager.default.attributesOfItem(atPath: item.url.path)[.ownerAccountID] as? NSNumber)?.uint32Value == 0 {
                    safe.detail = (safe.detail ?? "") + AppLanguage.text(" — مملوك للمدير؛ ممكن يحتاج نافذة صلاحية مؤقتة.", " — root-owned. Temporary administrator authorization may be needed.")
                }
                plan.items.append(safe)
            }
        }
        // Display known shared/conflicting data as evidence, never as selectable files.
        for place in AppUninstaller.leftoverPlaces {
            for url in FS.children(library.appendingPathComponent(place.dir), context: context, optional: true) {
                guard AppUninstaller.match(url.lastPathComponent, app: owner, place: place) != nil,
                      !legacy.contains(where: { $0.url == url }) else { continue }
                plan.observations.append(.init(url: url, size: nil, evidence: place.label,
                    refusal: inventory.ownershipKnown ? AppLanguage.text("ملكية مشتركة أو حماية أو تعذر إثبات الهوية؛ العنصر محفوظ.", "Shared ownership, protection, or unverified identity. Preserved.") : AppLanguage.text("حصر مالكي البيانات غير مكتمل؛ العنصر محفوظ.", "Data-owner inventory incomplete. Preserved.")))
            }
        }
        let scripts = library.appendingPathComponent("Application Scripts").appendingPathComponent(owner.bundleID)
        if (try? FileSnapshot.read(scripts)) != nil {
            plan.observations.append(.init(url: scripts, size: nil,
                evidence: AppLanguage.text("مسار سكربتات بمعرّف التطبيق", "App-identifier scripts path"), refusal: AppLanguage.text("ممكن يحتوي سكربتات المستخدم؛ محفوظ.", "May contain user scripts. Preserved.")))
        }
        // Group-container names or a vendor prefix never establish exclusive ownership.
        let groups = signingGroups(owner.url)
        for group in groups {
            guard !group.contains("/"), group != ".", group != ".." else { continue }
            let url = library.appendingPathComponent("Group Containers").appendingPathComponent(group)
            if (try? FileSnapshot.read(url)) != nil {
                plan.observations.append(.init(url: url, size: nil,
                    evidence: AppLanguage.text("حاوية مجموعة مذكورة في صلاحيات توقيع التطبيق", "Group container declared by app signing entitlements"), refusal: AppLanguage.text("بيانات مشتركة؛ مش بننسبها لتطبيق واحد.", "Shared data cannot be assigned to one app.")))
            }
        }
        for service in scan.services where service.canStop {
            var proof = legacy.first?.uninstallProof
            proof?.place = "LaunchAgents"
            proof?.match = .service
            proof?.services = [service]
            proof?.serviceRoots = roots
            proof?.serviceCoverageComplete = scan.complete
            plan.items.append(CleanItem(url: service.plist, size: service.snapshot.size,
                detail: (service.requiresAdministrator ? AppLanguage.text("خدمة نظام لطرف ثالث — محتاجة نافذة صلاحية المدير: ", "Third-party system service — administrator authorization needed: ") : AppLanguage.text("خدمة مستخدم — إيقاف وإلغاء تسجيل قبل النقل: ", "User service — stop and unregister before moving: ")) + service.label,
                recommended: false, snapshot: service.snapshot, uninstallProof: proof))
        }
        // Shared-library candidates are informative only. No /Library exception
        // is introduced in SafetyGuard or in the authenticated transfer worker.
        if serviceRoots == nil {
            let systemLibrary = URL(fileURLWithPath: "/Library")
            for place in AppUninstaller.leftoverPlaces {
                let base = systemLibrary.appendingPathComponent(place.dir)
                let names: [String]
                switch place.dir {
                case "Preferences": names = [owner.bundleID + ".plist"]
                case "Saved Application State": names = [owner.bundleID + ".savedState"]
                case "Cookies": names = [owner.bundleID + ".binarycookies"]
                case "Preferences/ByHost": names = []
                default: names = [owner.bundleID]
                }
                for name in names {
                    let url = base.appendingPathComponent(name)
                    if (try? FileSnapshot.read(url)) != nil {
                        plan.observations.append(.init(url: url, size: nil,
                            evidence: AppLanguage.text("مسار بيانات مشترك بمعرّف التطبيق", "Shared data path matching the app identifier"), refusal: AppLanguage.text("خارج نطاق النقل المسموح؛ محفوظ.", "Outside the allowed move scope. Preserved.")))
                    }
                }
            }
        }
        plan.items = plan.items.sorted { $0.url.path < $1.url.path }
        return plan
    }

    static func isAppleSigned(_ url: URL) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    private static func signingGroups(_ url: URL) -> [String] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return [] }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}

struct UninstallServiceRoot: Codable, Hashable, Sendable {
    enum Scope: String, Codable, Sendable { case user, allUsers, system, embedded }
    let url: URL
    let scope: Scope
    static func defaults(library: URL) -> [Self] {
        [.init(url: library.appendingPathComponent("LaunchAgents"), scope: .user),
         .init(url: URL(fileURLWithPath: "/Library/LaunchAgents"), scope: .allUsers),
         .init(url: URL(fileURLWithPath: "/Library/LaunchDaemons"), scope: .system)]
    }
}

struct UninstallService: Codable, Hashable, Sendable {
    let plist: URL
    let snapshot: FileSnapshot
    let label: String
    let program: URL
    let programSnapshot: FileSnapshot?
    let scope: UninstallServiceRoot.Scope
    let evidence: String
    let refusal: String?
    var canStop: Bool { refusal == nil && (scope == .user || scope == .system) }
    var requiresAdministrator: Bool { canStop && scope == .system }
    var domain: String { scope == .system ? "system" : "gui/\(geteuid())" }
}

enum UninstallServices {
    struct Scan: Sendable {
        var services: [UninstallService] = []
        var observations: [UninstallObservation] = []
        var complete = true
    }
    static func inspect(owner: InstalledApplication, roots: [UninstallServiceRoot], context: ScanContext) -> Scan {
        var report = Scan()
        let ownerInfo = owner.url.appendingPathComponent("Contents/Info.plist")
        var declaredHelpers = Set<String>()
        if let data = try? BrowserFileIO.readIndex(ownerInfo, home: owner.url, maxBytes: 1_048_576, context: context).get(),
           let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
           owner.infoSnapshot.matches(ownerInfo) {
            declaredHelpers = Set((dict["SMPrivilegedExecutables"] as? [String: String] ?? [:]).keys)
        } else {
            report.complete = false
            context.record(ownerInfo, error: CocoaError(.fileReadCorruptFile))
        }
        let embedded: [UninstallServiceRoot] = [
            .init(url: owner.url.appendingPathComponent("Contents/Library/LaunchAgents"), scope: .embedded),
            .init(url: owner.url.appendingPathComponent("Contents/Library/LaunchDaemons"), scope: .embedded)]
        for root in roots + embedded {
            if context.isCancelled { report.complete = false; break }
            let before = context.snapshot.issueCount
            let folder = root.url.standardizedFileURL
            guard folder.path == folder.resolvingSymlinksInPath().path else {
                context.record(folder, error: CocoaError(.fileReadCorruptFile)); report.complete = false; continue
            }
            let files = FS.children(folder, context: context, optional: true)
            if context.snapshot.issueCount != before { report.complete = false }
            if files.count > 2000 {
                context.record(folder, error: CocoaError(.fileReadTooLarge)); report.complete = false
            }
            for url in files.sorted(by: { $0.path < $1.path }).prefix(2000) where url.pathExtension == "plist" {
                if context.isCancelled { report.complete = false; break }
                context.visit()
                guard let snapshot = try? FileSnapshot.read(url), snapshot.isRegularFile, snapshot.size <= 1_048_576,
                      let data = try? BrowserFileIO.readIndex(url, home: folder, maxBytes: 1_048_576, context: context).get(),
                      let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                      snapshot.matches(url) else {
                    context.record(url, error: CocoaError(.fileReadCorruptFile)); report.complete = false
                    continue
                }
                let associations = (dict["AssociatedBundleIdentifiers"] as? [String])
                    ?? (dict["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
                let rawProgram = dict["Program"] as? String ?? (dict["ProgramArguments"] as? [String])?.first
                let bundleProgram = dict["BundleProgram"] as? String
                let program: URL?
                if let rawProgram, rawProgram.hasPrefix("/") { program = URL(fileURLWithPath: rawProgram) }
                else if root.scope == .embedded, let bundleProgram, !bundleProgram.hasPrefix("/"),
                        !bundleProgram.split(separator: "/").contains("..") {
                    program = owner.url.appendingPathComponent(bundleProgram)
                } else { program = nil }
                let inside = program.map { FileActionValidator.covers(owner.url, $0) && $0.path != owner.url.path } ?? false
                let associated = associations.contains(owner.bundleID)
                let label = dict["Label"] as? String ?? ""
                guard inside || associated || declaredHelpers.contains(label) || (root.scope == .embedded) else { continue }
                let executable = program.flatMap { try? FileSnapshot.read($0) }
                var refusal: String?
                if !inside { refusal = AppLanguage.text("المساعد خارج حزمة التطبيق؛ العلاقة مش كفاية لإثبات الملكية الحصرية.", "Helper is outside the app bundle. The relationship does not establish exclusive ownership.") }
                else if !associations.isEmpty && Set(associations) != [owner.bundleID] { refusal = AppLanguage.text("الخدمة مرتبطة بأكتر من تطبيق؛ محفوظة.", "Service associated with multiple apps. Preserved.") }
                else if !ApplicationInventory.validIdentifier(label) || label.lowercased().hasPrefix("com.apple.") { refusal = AppLanguage.text("هوية الخدمة غير صالحة أو محمية.", "Invalid or protected service identity.") }
                else if executable?.isRegularFile != true || executable?.isSymbolicLink == true
                            || program?.path != program?.resolvingSymlinksInPath().path { refusal = AppLanguage.text("هوية الملف التنفيذي مش مؤكدة.", "Executable identity unverified.") }
                else if root.scope == .system {
                    refusal = SystemServiceCapability.scanReason(url, label: label)
                    if dict["RootDirectory"] != nil { refusal = AppLanguage.text("الخدمة بتغيّر جذر التنفيذ؛ الملكية التنفيذية مش مؤكدة.", "Service changes its execution root. Executable ownership is uncertain.") }
                    if let user = dict["UserName"] as? String, user != "root" {
                        refusal = AppLanguage.text("خدمة نظام بحساب مختلف؛ خارج الاستثناء المحدود.", "System service uses another account. Outside the limited exception.")
                    }
                } else if root.scope != .user {
                    refusal = root.scope == .embedded
                        ? AppLanguage.text("تسجيل داخل الحزمة؛ لازم إلغاء تسجيله من التطبيق الأصلي. مش بنعدّل قاعدة بيانات خدمات النظام.", "Embedded registration must be unregistered through its original app. The system service database is not edited.")
                        : AppLanguage.text("خدمة كل المستخدمين؛ لازم نثبت حالة كل الجلسات قبل إزالة ملفها، فمحفوظة.", "All-user service. State across all sessions must be established before removal. Preserved.")
                } else if let reason = SafetyGuard.reason(url) { refusal = reason }
                let service = UninstallService(plist: url, snapshot: snapshot, label: label,
                    program: program ?? owner.url, programSnapshot: executable, scope: root.scope,
                    evidence: inside ? AppLanguage.text("مسار تنفيذي داخل الحزمة المراجعة", "Executable path inside the reviewed bundle")
                        : (associated ? AppLanguage.text("بيانات الخدمة بتذكر معرّف التطبيق", "Service metadata refers to the app identifier") : AppLanguage.text("التطبيق بيعلن معرّف المساعد في بيانات الحزمة", "The app declares the helper identifier in its bundle metadata")),
                    refusal: refusal)
                report.services.append(service)
                if let refusal {
                    report.observations.append(.init(url: url, size: snapshot.size,
                        evidence: service.evidence + " — " + label, refusal: refusal))
                    if let program, !inside {
                        report.observations.append(.init(url: program, size: executable?.size,
                            evidence: AppLanguage.text("ملف تنفيذي بتستخدمه الخدمة ", "Executable used by service ") + label, refusal: AppLanguage.text("مساعد خارجي ممكن يكون مشترك؛ محفوظ.", "External helper may be shared. Preserved.")))
                    }
                }
            }
        }
        // Login helpers live inside the app but may have modern ServiceManagement
        // registrations. Detect their identities without editing BTM's private database.
        let loginRoot = owner.url.appendingPathComponent("Contents/Library/LoginItems")
        let beforeLogin = context.snapshot.issueCount
        let loginHelpers = FS.children(loginRoot, context: context, optional: true)
        if context.snapshot.issueCount != beforeLogin || loginHelpers.count > 128 {
            report.complete = false
            context.record(loginRoot, error: CocoaError(.fileReadUnknown))
        }
        for url in loginHelpers.sorted(by: { $0.path < $1.path }).prefix(128) where url.pathExtension == "app" {
            guard !context.isCancelled else { report.complete = false; break }
            guard let helper = try? ApplicationInventory.metadata(url),
                  let data = try? BrowserFileIO.readIndex(url.appendingPathComponent("Contents/Info.plist"),
                    home: owner.url, maxBytes: 1_048_576, context: context).get(),
                  let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let executable = dict["CFBundleExecutable"] as? String,
                  !executable.contains("/"), !executable.isEmpty else {
                report.complete = false; context.record(url, error: CocoaError(.fileReadCorruptFile)); continue
            }
            let program = url.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
            let message = AppLanguage.text("مساعد دخول مدمج؛ إلغاء تسجيله محتاج التطبيق الأصلي. محفوظ ومش بنتجاوز تسجيلات النظام.", "Embedded login helper. Unregister through its original app. Preserved without bypassing system registrations.")
            report.services.append(.init(plist: url.appendingPathComponent("Contents/Info.plist"),
                snapshot: helper.infoSnapshot, label: helper.bundleID, program: program,
                programSnapshot: try? FileSnapshot.read(program), scope: .embedded,
                evidence: AppLanguage.text("حزمة مساعد داخل التطبيق", "Helper bundle inside the app"), refusal: message))
            report.observations.append(.init(url: url, size: nil, evidence: helper.bundleID, refusal: message))
        }
        return report
    }

    /// Re-read the complete inventory, not just the chosen plist. New or changed
    /// services cannot borrow an old confirmation. No output text is parsed.
    static func fresh(_ proof: UninstallProof) -> String? {
        guard let roots = proof.serviceRoots, let expected = proof.services,
              proof.serviceCoverageComplete == true,
              let owner = try? ApplicationInventory.metadata(proof.ownerURL) else {
            return AppLanguage.text("تغطية الخدمات مش مكتملة؛ افحص التطبيق تاني.", "Service coverage incomplete. Scan the app again.")
        }
        let scan = inspect(owner: owner, roots: roots, context: ScanContext(exclusions: .current))
        guard scan.complete else { return AppLanguage.text("مقدرناش نراجع الخدمات كلها دلوقتي؛ النقل متوقف.", "Could not review all services. Moving is blocked.") }
        // Service-only items carry the single selected proof but validate their own identity below.
        if proof.match == .service {
            guard let service = expected.first, expected.count == 1, scan.services.contains(service) else {
                return AppLanguage.text("الخدمة أو ملكيتها اتغيرت بعد المراجعة.", "Service or its ownership changed after review.")
            }
        } else if scan.services != expected { return AppLanguage.text("قائمة الخدمات اتغيرت بعد الفحص؛ راجع التطبيق تاني.", "Service list changed after scanning. Review the app again.") }
        return nil
    }

    static func stop(_ service: UninstallService, runner: LoginItemsService.Runner,
                     process: (Int32) -> UninstallServiceProcess? = UninstallServiceProcess.read,
                     gone: (UninstallServiceProcess) -> Bool = UninstallServiceProcess.gone) -> String? {
        guard service.canStop, service.snapshot.matches(service.plist),
              service.programSnapshot?.matches(service.program) == true else { return AppLanguage.text("الخدمة أو ملفها التنفيذي اتغيروا؛ الإيقاف متنفذش.", "Service or its executable changed. No stop was performed.") }
        let domain = service.domain
        // bootout takes this exact reviewed path, not a broad domain or a vendor prefix.
        // Only a successful bootout followed by an explicit no-such-service code
        // and a readable domain counts. Permission errors/timeouts are not absence.
        guard runner(["print", domain])?.status == 0,
              let current = runner(["print", domain + "/" + service.label]) else { return AppLanguage.text("مقدرناش نتحقق من نطاق الخدمة؛ الإيقاف متنفذش.", "Could not verify service scope. No stop was performed.") }
        if current.status == 113 { return nil }
        guard current.status == 0, registeredPath(current.output, key: "path") == service.plist.path,
              registeredPath(current.output, key: "program") == service.program.path else {
            return AppLanguage.text("تسجيل الخدمة مش مطابق لمسارها وملفها التنفيذي؛ الإيقاف متنفذش.", "Service registration does not match its path and executable. No stop was performed.")
        }
        let active: UninstallServiceProcess?
        if let rawPID = registeredPath(current.output, key: "pid") {
            guard let pid = Int32(rawPID), let identity = process(pid), identity.uid == (service.requiresAdministrator ? 0 : geteuid()),
                  identity.path == service.program.path else {
                return AppLanguage.text("هوية عملية الخدمة مش مؤكدة؛ الإيقاف متنفذش.", "Service-process identity unverified. No stop was performed.")
            }
            active = identity
        } else {
            guard let state = registeredPath(current.output, key: "state"),
                  ["not running", "waiting", "spawn scheduled"].contains(state) else {
                return AppLanguage.text("حالة عملية الخدمة مش معروفة؛ الإيقاف متنفذش.", "Service-process state unknown. No stop was performed.")
            }
            active = nil
        }
        guard service.snapshot.matches(service.plist),
              service.programSnapshot?.matches(service.program) == true else { return AppLanguage.text("ملفات الخدمة اتغيرت قبل الإيقاف.", "Service files changed before stopping.") }
        guard runner(["bootout", domain, service.plist.path])?.status == 0 else { return AppLanguage.text("إيقاف الخدمة أو إلغاء تسجيلها فشل؛ ملفاتها متشالتش.", "Service stop or unregister failed. Its files were preserved.") }
        guard runner(["print", domain + "/" + service.label])?.status == 113,
              runner(["print", domain])?.status == 0 else {
            return AppLanguage.text("مقدرناش نثبت إن الخدمة اتشالت من التسجيل؛ الإزالة متوقفة.", "Could not verify service unregistration. Removal is blocked.")
        }
        if let active {
            for _ in 0..<40 {
                if gone(active) { return nil }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return AppLanguage.text("تسجيل الخدمة اتشال، لكن عمليتها لسه موجودة أو تعذر التحقق؛ الملفات محفوظة.", "Service unregistered, but its process still exists or cannot be verified. Files are preserved.")
        }
        return nil
    }
}

extension UninstallServices {
    /// A batch-wide service checkpoint precedes every file operation. A refusal
    /// blocks that owner's selected files; other owners retain independent results.
    static func prepare(_ items: [CleanItem], journal: OperationJournal,
                        runner: LoginItemsService.Runner, batchID: UUID = UUID(),
                        runningBundles: () -> [URL] = { NSWorkspace.shared.runningApplications.compactMap(\.bundleURL) },
                        systemAuthorizationComplete: Bool = false)
        -> (blocked: [String: String], warnings: [String], administration: Set<String>) {
        var blocked: [String: String] = [:], warnings: [String] = []
        var administration = Set<String>()
        var owners: [String: UninstallProof] = [:]
        for item in items {
            guard let proof = item.uninstallProof, proof.services != nil else { continue }
            let key = proof.ownerURL.path
            // A full application/data proof takes priority over a service-only proof.
            if owners[key] == nil || proof.match != .service { owners[key] = proof }
        }
        for (key, proof) in owners {
            if let reason = SafetyGuard.runningApplicationReason(proof.ownerURL, runningBundles: runningBundles()) {
                blocked[key] = reason; continue
            }
            let related = items.filter { $0.uninstallProof?.ownerURL.path == key }
            if let refusal = related.compactMap({ item in
                SafetyGuard.actionReason(item) ?? SafetyGuard.criticalInsideReason(item.url)
                    ?? FileActionValidator.reason(item, selection: items)
            }).first {
                blocked[key] = refusal; continue
            }
            guard let services = proof.services else { continue }
            // An unselectable service cannot be silently ignored while deleting its app.
            if let unsafe = services.first(where: { !$0.canStop }) {
                blocked[key] = AppLanguage.text("الخدمة ", "Service ") + unsafe.label + AppLanguage.text(" محفوظة: ", " preserved: ") + (unsafe.refusal ?? AppLanguage.text("الإيقاف غير متاح.", "Stopping is unavailable."))
                continue
            }
            // Never send a privileged bootout from the ordinary worker.
            if services.contains(where: { $0.requiresAdministrator && (!systemAuthorizationComplete || !absent($0, runner: runner)) }) {
                administration.insert(key)
                blocked[key] = AppLanguage.text("الخدمات المحددة محتاجة صلاحية مؤقتة من نافذة النظام قبل أي نقل.", "Selected services require temporary authorization through macOS before any move.")
                continue
            }
            for service in services {
                let id: UUID
                do { id = try journal.planService(service, batchID: batchID) }
                catch { blocked[key] = AppLanguage.text("حفظ سجل إيقاف الخدمة فشل؛ الإيقاف والنقل متنفذوش.", "Could not save service-stop checkpoint. No stop or move was performed."); break }
                // Revalidate all chosen identities again after the durable checkpoint.
                if let refusal = SafetyGuard.runningApplicationReason(proof.ownerURL, runningBundles: runningBundles()) {
                    try? journal.failed(id, message: refusal); blocked[key] = refusal; break
                }
                if let refusal = related.compactMap({ FileActionValidator.reason($0, selection: items) }).first {
                    try? journal.failed(id, message: refusal); blocked[key] = refusal; break
                }
                if let failure = stop(service, runner: runner) {
                    try? journal.uncertain(id, message: failure + AppLanguage.text(" ممكن الإيقاف حصل جزئيًا؛ مفيش نقل ملفات.", " Stopping may have partly succeeded. No files moved."))
                    blocked[key] = failure; break
                }
                do { try journal.serviceStopped(id) }
                catch {
                    blocked[key] = AppLanguage.text("الخدمة وقفت لكن حفظ النتيجة فشل؛ النقل متوقف. راجع السجل.", "Service stopped, but the result could not be saved. Moving is blocked. Review History.")
                    break
                }
                warnings.append(AppLanguage.text("الخدمة ", "Service ") + service.label + AppLanguage.text(" مش مسجلة دلوقتي. استرجاع ملفها مش بيعيد تشغيلها أو تسجيلها تلقائيًا.", " is currently unregistered. Restoring its file does not automatically restart or register it."))
            }
        }
        return (blocked, warnings, administration)
    }

    /// Strict parsing only for positive ownership checks. Unknown output is refusal,
    /// never evidence of absence. launchctl output is not a stable API.
    static func registeredPath(_ output: String, key: String) -> String? {
        let matches = output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            let value = line.trimmingCharacters(in: .whitespaces)
            let prefix = key + " = "
            return value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : nil
        }
        return matches.count == 1 ? matches[0] : nil
    }

    static func absent(_ service: UninstallService, runner: LoginItemsService.Runner) -> Bool {
        runner(["print", service.domain])?.status == 0
            && runner(["print", service.domain + "/" + service.label])?.status == 113
    }
}

extension UninstallServices {
    static func executionRefusal(_ item: CleanItem, selection: [CleanItem] = [],
                                 runner: LoginItemsService.Runner) -> String? {
        for child in selection where child.url != item.url && child.uninstallProof?.services != nil
            && FileActionValidator.covers(item.url, child.url) {
            if let reason = executionRefusal(child, runner: runner) { return reason }
        }
        guard let proof = item.uninstallProof, let services = proof.services else { return nil }
        if let refusal = fresh(proof) { return refusal }
        for service in services {
            guard service.canStop, absent(service, runner: runner) else {
                return AppLanguage.text("الخدمة ", "Service ") + service.label + AppLanguage.text(" لسه مسجلة أو حالتها مش مؤكدة؛ النقل متوقف.", " is still registered or its state is uncertain. Moving is blocked.")
            }
        }
        return nil
    }
}

struct UninstallServiceProcess: Equatable, Sendable {
    let pid: Int32
    let uid: UInt32
    let path: String
    let seconds: UInt64
    let micros: UInt64

    static func read(_ pid: Int32) -> Self? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) == MemoryLayout<proc_bsdinfo>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return .init(pid: pid, uid: info.pbi_uid,
            path: String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self),
            seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
    }

    static func gone(_ identity: Self) -> Bool {
        if let current = read(identity.pid) { return current != identity }
        return kill(identity.pid, 0) != 0 && errno == ESRCH
    }
}

private final class UninstallCommandOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var truncated = false
    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        if data.count + chunk.count > 524_288 { truncated = true }
        data.append(chunk.prefix(max(0, 524_288 - data.count)))
    }
    func result() -> String? {
        lock.lock(); defer { lock.unlock() }
        return truncated ? nil : String(data: data, encoding: .utf8)
    }
}

extension UninstallServices {
    /// Short-lived command only, with bounded time/output. No shell or privileged
    /// daemon. A domain's potentially large dump is discarded; only exit status is used.
    static let runCommand: LoginItemsService.Runner = { arguments in
        let process = Process(), pipe = Pipe()
        let output = UninstallCommandOutput()
        let exited = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
        let domainOnly = arguments.count == 2 && arguments[0] == "print"
            && (arguments[1] == "gui/\(geteuid())" || arguments[1] == "system")
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = domainOnly ? FileHandle.nullDevice : pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return nil }
        if !domainOnly {
            // Parent closes its copy so EOF follows subprocess exit.
            try? pipe.fileHandleForWriting.close()
            DispatchQueue.global(qos: .utility).async {
                defer { drained.signal() }
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    output.append(chunk)
                }
            }
        }
        let ended = exited.wait(timeout: .now() + 5) == .success
        if !ended {
            if process.isRunning { process.terminate() } // Only this owned launchctl subprocess.
            _ = exited.wait(timeout: .now() + 1)
            return nil
        }
        guard domainOnly || drained.wait(timeout: .now() + 1) == .success,
              process.terminationReason == .exit, let text = output.result() else { return nil }
        return LaunchctlResult(status: process.terminationStatus, output: text)
    }
}

enum UninstallPersonalData {
    static let extensions: Set<String> = [
        "prproj", "aep", "aepx", "drp", "dra", "blend", "c4d", "ma", "mb", "psd", "psb", "ai",
        "sketch", "afdesign", "afphoto", "indd", "sesx", "als", "band", "rpp",
        "doc", "docx", "pages", "xls", "xlsx", "numbers", "ppt", "pptx", "keynote", "pdf",
        "photoslibrary", "musiclibrary", "fcpbundle", "logicx", "sqlite", "kdbx"
    ]
    /// Conservative document/project detection for data folders, independent of
    /// SafetyGuard's rebuildable-cache exception. Unreadable content is not "safe".
    static func refusal(_ url: URL) -> String? {
        if extensions.contains(url.pathExtension.lowercased()) { return AppLanguage.text("مشروع أو مستند محتمل؛ محفوظ من الإزالة.", "Possible project or document. Preserved.") }
        guard let identity = try? FileSnapshot.read(url) else { return AppLanguage.text("تعذر التحقق من البيانات.", "Could not verify data.") }
        guard identity.isDirectory else { return nil }
        var unreadable = false, count = 0
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                errorHandler: { _, _ in unreadable = true; return false }) else { return AppLanguage.text("تعذرت مراجعة محتويات البيانات.", "Could not review data contents.") }
        for case let child as URL in walker {
            count += 1
            if count > 20_000 { return AppLanguage.text("حجم المراجعة أكبر من الحد؛ البيانات محفوظة.", "Review exceeds the limit. Data is preserved.") }
            guard let childIdentity = try? FileSnapshot.read(child) else { return AppLanguage.text("تعذرت قراءة جزء من البيانات؛ محفوظة.", "Part of the data is unreadable. Preserved.") }
            if childIdentity.isSymbolicLink { walker.skipDescendants(); continue }
            if extensions.contains(child.pathExtension.lowercased())
                || ["Documents", "Desktop", "Pictures", "Movies", "Music", "Projects"].contains(child.lastPathComponent) {
                return AppLanguage.text("فيه مشروع أو مستند أو مجلد شخصي محتمل؛ البيانات محفوظة.", "Possible project, document, or personal folder. Data is preserved.")
            }
        }
        return unreadable ? AppLanguage.text("تعذرت قراءة جزء من البيانات؛ محفوظة.", "Part of the data is unreadable. Preserved.") : nil
    }
}
