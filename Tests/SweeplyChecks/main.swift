// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

final class SafetyChecks {
    private var root: URL!

    func setUpWithError() throws {
        root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testPremiereCacheMeasuresOnlyKnownRegularFiles() throws {
        let fm = FileManager.default
        let cache = PremiereCacheScanner.folder(in: root)
        let nested = cache.appendingPathComponent("nested")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let audio = cache.appendingPathComponent("audio.CFA")
        let peak = nested.appendingPathComponent("waveform.pek")
        let project = cache.appendingPathComponent("editing.prproj")
        let content = Data(repeating: 23, count: 8192)
        for file in [audio, peak, project] { try content.write(to: file) }
        let newest = Date(timeIntervalSince1970: 1_700_000_200)
        try fm.setAttributes([.modificationDate: newest.addingTimeInterval(-100)], ofItemAtPath: audio.path)
        try fm.setAttributes([.modificationDate: newest], ofItemAtPath: peak.path)
        try fm.linkItem(at: audio, to: cache.appendingPathComponent("same-audio.cfa"))
        try fm.createSymbolicLink(at: cache.appendingPathComponent("project.ims"), withDestinationURL: project)
        try fm.createSymbolicLink(at: cache.appendingPathComponent("duplicate-folder"), withDestinationURL: nested)

        let context = ScanContext()
        let summary = PremiereCacheScanner.scan(home: root, context: context)
        expectEqual(summary.location, .found)
        expectEqual(summary.files, 3)
        expectEqual(summary.allocatedBytes, FS.allocated(audio) + FS.allocated(peak))
        expectEqual(summary.latestModification, newest)
        expectEqual(context.snapshot.issueCount, 0)
        expectEqual(try Data(contentsOf: project), content)

        let filtered = ScanContext(exclusions: ExclusionPolicy(urls: [nested]))
        expectEqual(PremiereCacheScanner.scan(home: root, context: filtered).files, 2)
    }

    func testPremiereCacheBoundariesAndCancellation() throws {
        let fm = FileManager.default
        let cache = PremiereCacheScanner.folder(in: root)
        expectEqual(PremiereCacheScanner.scan(home: root, context: ScanContext()).location, .missing)

        let elsewhere = root.appendingPathComponent("other")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data([1]).write(to: elsewhere.appendingPathComponent("external.pek"))
        let parent = cache.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: cache, withDestinationURL: elsewhere)
        let unsafe = ScanContext()
        let rejected = PremiereCacheScanner.scan(home: root, context: unsafe)
        expectEqual(rejected.location, .unavailable)
        expectEqual(rejected.files, 0)
        expectEqual(unsafe.snapshot.issueCount, 1)
        try fm.removeItem(at: cache)

        try fm.createDirectory(at: cache, withIntermediateDirectories: false)
        for name in ["first.pek", "second.cfa"] {
            try Data([1]).write(to: cache.appendingPathComponent(name))
        }
        let excluded = ScanContext(exclusions: ExclusionPolicy(urls: [parent]))
        expectEqual(PremiereCacheScanner.scan(home: root, context: excluded).location, .excluded)

        let bounded = ScanContext()
        let limited = PremiereCacheScanner.scan(home: root, context: bounded, entryLimit: 1)
        expectEqual(limited.files, 1)
        expectEqual(bounded.snapshot.inspected, 1)
        expectEqual(bounded.snapshot.issueCount, 1)

        let cancelled = ScanContext()
        cancelled.cancel()
        expectEqual(PremiereCacheScanner.scan(home: root, context: cancelled).files, 0)
        expectEqual(cancelled.snapshot.inspected, 0)
    }

    func testExclusionsRespectBoundariesAliasesAndAncestorActions() throws {
        let directory = root.appendingPathComponent("excluded")
        let adjacent = root.appendingPathComponent("excluded-neighbor")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        let policy = ExclusionPolicy(urls: [directory])
        expectEqual(policy.excludes(directory.appendingPathComponent("child")), true)
        expectEqual(policy.excludes(alias.appendingPathComponent("child")), true)
        expectEqual(policy.excludes(adjacent), false)
        expectEqual(policy.blocksAction(root), true)
        expectEqual(policy.excludes(root), false)
        expectEqual(policy.blocksAction(adjacent), false)
        expectEqual(ExclusionPolicy(urls: [URL(fileURLWithPath: "/")]).excludes(root), true)
    }

    func testTraversalPrunesExcludedSubtreesAndExplicitRoots() throws {
        let keep = root.appendingPathComponent("keep")
        let excluded = root.appendingPathComponent("excluded")
        for dir in [keep, excluded] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data(repeating: 17, count: 128_000).write(to: keep.appendingPathComponent("a.bin"))
        try Data(repeating: 17, count: 128_000).write(to: excluded.appendingPathComponent("b.bin"))
        let policy = ExclusionPolicy(urls: [excluded])
        let context = ScanContext(exclusions: policy)
        let items = LargeOldScanner.scan(roots: [root, excluded], minBytes: 1, olderThanDays: nil, context: context)
        expectEqual(items.count, 1)
        expectEqual(items.first?.url.lastPathComponent, "a.bin")
        let groups = DuplicateFinder.scan(roots: [root, excluded], minBytes: 1, context: ScanContext(exclusions: policy))
        expectEqual(groups.count, 0)
        expectEqual(FS.children(root, context: ScanContext(exclusions: policy)).contains(excluded), false)
        expectEqual(FS.size(of: root, context: ScanContext(exclusions: policy)), FS.size(of: keep))
        expectEqual(context.snapshot.issueCount, 0)
    }

    func testLaunchDiscoveryReportsMalformedPlistsAndHonorsExclusions() throws {
        let valid = root.appendingPathComponent("valid.plist")
        let broken = root.appendingPathComponent("broken.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: ["Label": "fixture.agent", "Program": "/fixture"], format: .xml, options: 0)
        try data.write(to: valid)
        try Data("invalid".utf8).write(to: broken)
        let context = ScanContext()
        let items = LoginItemsService.list(context: context, roots: [(root, .user)])
        expectEqual(items.count, 1)
        expectEqual(items.first?.label, "fixture.agent")
        expectEqual(context.snapshot.issueCount, 1)
        let excluded = ScanContext(exclusions: .init(urls: [valid, broken]))
        expectEqual(LoginItemsService.list(context: excluded, roots: [(root, .user)]).count, 0)
        expectEqual(excluded.snapshot.issueCount, 0)
        let cancelled = ScanContext(); cancelled.cancel()
        expectEqual(LoginItemsService.list(context: cancelled, roots: [(root, .user)]).count, 0)
        expectNil(TrashService.trashSize(context: cancelled))
    }

    func testSpaceScanCancellationAndPermissionReports() throws {
        let stopped = ScanContext(); stopped.cancel()
        expectEqual(SpaceScanner.scan(root, context: stopped).count, 0)
        expectEqual(AppUninstaller.listApps(context: stopped).count, 0)
        let fixture = root.appendingPathComponent("denied")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fixture.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.path) }
        let context = ScanContext()
        _ = SpaceScanner.scan(fixture, context: context)
        expectEqual(context.snapshot.issues.contains { $0.kind == .permission }, true)
    }

    private func performance(_ cpus: [Double?], pressure: MemoryPressureObservation? = nil,
                             swap: [Int64?]? = nil, interval: Double = 2, at: Date = Date()) -> PerformanceReport {
        .init(capturedAt: at, samples: cpus.enumerated().map { index, cpu in
            .init(uptime: 100 + Double(index) * interval, cpu: cpu, compressedBytes: 9_000_000,
                  swapBytes: swap?[index], pressure: pressure, thermal: 0)
        })
    }

    private func application(_ directory: URL, name: String = "Fixture", id: String = "org.fixture.editor") throws -> AppInfo {
        let url = directory.appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1"], format: .xml, options: 0)
        try plist.write(to: url.appendingPathComponent("Contents/Info.plist"))
        guard let app = AppUninstaller.listApps(roots: [directory]).first(where: { $0.url.path == url.path }) else {
            throw NSError(domain: "Fixture", code: 1)
        }
        return app
    }

    private func leftover(_ library: URL, _ place: String, _ filename: String) throws -> URL {
        let folder = library.appendingPathComponent(place)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(filename)
        try Data(repeating: 7, count: 128).write(to: url)
        return url
    }

    func testUninstallerUsesStrictPatternsAndManualDataSelection() throws {
        let apps = root.appendingPathComponent("Apps")
        let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let expected = try [
            leftover(library, "Caches", app.bundleID),
            leftover(library, "Application Support", app.name),
            leftover(library, "Preferences", app.bundleID + ".plist"),
            leftover(library, "Preferences/ByHost", app.bundleID + ".12345678-1234-1234-1234-123456789ABC.plist"),
            leftover(library, "Saved Application State", app.bundleID + ".savedState"),
            leftover(library, "Cookies", app.bundleID + ".binarycookies"),
        ]
        for (place, name) in [("Caches", app.bundleID + ".helper"), ("Logs", "prefix." + app.bundleID),
                              ("Group Containers", "group." + app.bundleID), ("Application Scripts", app.bundleID),
                              ("LaunchAgents", app.bundleID + ".plist"), ("Preferences", app.bundleID + ".plist.backup"),
                              ("Preferences/ByHost", app.bundleID + ".not-a-uuid.plist")] {
            _ = try leftover(library, place, name)
        }
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        expectEqual(Set(items.map(\.url)), Set([app.url] + expected))
        expectEqual(items.filter { $0.url != app.url }.allSatisfy { !$0.recommended }, true)
        expectEqual(items.filter { $0.url != app.url }.allSatisfy { $0.uninstallProof != nil }, true)
        for item in items {
            let decoded = try JSONDecoder().decode(CleanItem.self, from: JSONEncoder().encode(item))
            expectEqual(decoded.uninstallProof, item.uninstallProof)
            if decoded.uninstallProof?.match == .displayName {
                expectNotNil(FileActionValidator.reason(decoded, selection: items))
            } else { expectNil(FileActionValidator.reason(decoded, selection: items)) }
        }
        expectEqual(items.first { $0.url.lastPathComponent == app.name }?.detail?.contains("اسم فقط"), true)
    }

    func testUninstallerProtectsDuplicateIDsAndCollidingNames() throws {
        let apps = root.appendingPathComponent("Apps")
        let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let nameData = try leftover(library, "Application Support", app.name)
        _ = try application(apps, name: "Copy", id: app.bundleID)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        try FileManager.default.removeItem(at: apps.appendingPathComponent("Copy.app"))
        let otherRoot = apps.appendingPathComponent("Other")
        _ = try application(otherRoot, name: app.name, id: "org.fixture.other")
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        expectEqual(items.contains { $0.url == cache }, true)
        expectEqual(items.contains { $0.url == nameData }, false)
    }

    func testDisplayNamesCannotClaimAnotherApplicationsIdentifier() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps, name: "org.fixture.other", id: "org.fixture.chosen")
        let nameData = try leftover(library, "Caches", app.name)
        _ = try application(apps, name: "Other", id: "org.fixture.other")
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).contains { $0.url == nameData }, false)
    }

    func testOwnershipIsRecheckedAfterTheBeforeHook() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let data = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == cache }!
        let other = apps.appendingPathComponent("New.app/Contents")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": app.bundleID], format: .xml, options: 0)
        let calls = InvocationCounter()
        let result = TrashService.moveToTrash([data], before: { _ in
            try? FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try? plist.write(to: other.appendingPathComponent("Info.plist"))
        }, journal: OperationJournal(directory: root.appendingPathComponent("History")), move: { _ in calls.increment(); return nil })
        expectEqual(calls.value, 0)
        expectEqual(result.trashed.count, 0)
        expectEqual(result.failed.first?.reason.contains("تطبيق تاني"), true)
        expectEqual(FileManager.default.fileExists(atPath: cache.path), true)
    }

    func testUninstallerRejectsChangedMetadataAndSymlinkCandidates() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let target = try leftover(library, "Caches", "unrelated")
        let link = library.appendingPathComponent("Caches/" + app.bundleID)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        let info = app.url.appendingPathComponent("Contents/Info.plist")
        let changed = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": app.bundleID, "CFBundleShortVersionString": "2"], format: .xml, options: 0)
        try changed.write(to: info)
        let context = ScanContext()
        expectEqual(AppUninstaller.leftovers(for: app, context: context, library: library, applicationRoots: [apps]).count, 0)
        expectEqual(context.snapshot.issueCount > 0, true)
    }

    func testIncompleteOwnershipInventoryDoesNotOfferData() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        _ = try leftover(library, "Caches", app.bundleID)
        let other = try application(apps, name: "Other", id: "org.fixture.other")
        let info = other.url.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: info.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: info.path) }
        let context = ScanContext()
        let items = AppUninstaller.leftovers(for: app, context: context, library: library, applicationRoots: [apps])
        expectEqual(items.map(\.url), [app.url])
        expectEqual(context.snapshot.issues.contains { $0.kind == .permission }, true)
    }

    func testExcludedApplicationDoesNotBecomeAnInvisibleDataOwner() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        _ = try leftover(library, "Caches", app.bundleID)
        let other = try application(apps, name: "Other", id: app.bundleID)
        let context = ScanContext(exclusions: .init(urls: [other.url]))
        expectEqual(AppUninstaller.leftovers(for: app, context: context, library: library, applicationRoots: [apps]).map(\.url), [app.url])
    }

    func testExecutionRechecksNewOwnersAndKeepsAppUntilDataMoved() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        let data = items.first { $0.url == cache }!
        let other = try application(apps, name: "Other", id: app.bundleID)
        let calls = InvocationCounter()
        let journal = OperationJournal(directory: root.appendingPathComponent("History"))
        let refused = TrashService.moveToTrash([data], journal: journal, move: { _ in calls.increment(); return nil })
        expectEqual(refused.trashed.count, 0); expectEqual(calls.value, 0)
        expectEqual(refused.failed.first?.reason.contains("تطبيق تاني"), true)
        try FileManager.default.removeItem(at: other.url)
        let trash = root.appendingPathComponent("FixtureTrash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let moved = TrashService.moveToTrash(items, journal: journal, trashRoot: trash, move: { url in
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        })
        expectEqual(moved.failed.count, 0)
        expectEqual(moved.trashed, [cache, app.url])
    }

    func testParentSelectionCannotHideUninstallOwnershipConstraints() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let data = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == cache }!
        _ = try application(apps, name: "Other", id: app.bundleID)
        let parent = CleanItem(url: cache.deletingLastPathComponent(), size: data.size)
        let calls = InvocationCounter()
        let journal = OperationJournal(directory: root.appendingPathComponent("History"))
        let result = TrashService.moveToTrash([parent, data], journal: journal, move: { _ in calls.increment(); return nil })
        expectEqual(result.trashed.count, 0); expectEqual(calls.value, 0)
    }

    func testOwnershipRepeatedErrorsStayIncomplete() throws {
        let apps = root.appendingPathComponent("Apps")
        let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        _ = try leftover(library, "Caches", app.bundleID)
        let invalid = apps.appendingPathComponent("Broken.app/Contents")
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: invalid.appendingPathComponent("Info.plist"))
        let context = ScanContext()
        for _ in 0..<3 {
            let inventory = ApplicationInventory.read(roots: [apps], context: context)
            expectEqual(inventory.complete, false)
            expectEqual(inventory.gapCount, 1)
            expectEqual(inventory.gaps.first?.kind, .invalidMetadata)
            expectEqual(AppUninstaller.leftovers(for: app, context: context, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        }
        expectEqual(context.snapshot.issueCount, 1) // UI issues deduplicate; inventory safety must not.
    }

    func testVendorLinksLeaveOwnershipComplete() throws {
        let apps = root.appendingPathComponent("Apps"); let outside = root.appendingPathComponent("Outside")
        let app = try application(apps)
        let vendor = apps.appendingPathComponent("Vendor/bin")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        try Data("tool".utf8).write(to: vendor.appendingPathComponent("tool"))
        try FileManager.default.createSymbolicLink(at: vendor.appendingPathComponent("toolLink"), withDestinationURL: vendor.appendingPathComponent("tool"))
        try FileManager.default.createSymbolicLink(at: apps.appendingPathComponent("Current"), withDestinationURL: vendor)
        try FileManager.default.createSymbolicLink(at: vendor.appendingPathComponent("gone"), withDestinationURL: vendor.appendingPathComponent("missing"))
        var inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        // A link leaving the roots may still hide an owner, whether the folder is there or not.
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: vendor.appendingPathComponent("away"), withDestinationURL: outside)
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gaps.map(\.kind), [.unsupportedAlias])
        try FileManager.default.removeItem(at: outside)
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gaps.map(\.kind), [.unsupportedAlias])
        expectEqual(inventory.apps.map(\.url.lastPathComponent), [app.url.lastPathComponent])
    }

    func testShallowDirectoryAliasCannotHideAnOwnerInsideABundle() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let reviewed = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == cache }!
        let host = try application(apps, name: "Host", id: "org.fixture.host")
        let hidden = host.url.appendingPathComponent("Contents/Tools")
        _ = try application(hidden, name: "Other", id: app.bundleID)
        let alias = apps.appendingPathComponent("Tools")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: hidden)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.ownershipKnown, false)
        expectEqual(inventory.gaps.contains { $0.url == alias && $0.kind == .unsupportedAlias && $0.blocksOwnership }, true)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        let calls = InvocationCounter()
        let result = TrashService.moveToTrash([reviewed], journal: OperationJournal(directory: root.appendingPathComponent("journal")),
                                            move: { _ in calls.increment(); throw CocoaError(.fileWriteUnknown) })
        expectEqual(calls.value, 0)
        expectEqual(result.trashed.count, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(result.failed.first?.reason.contains("ملكية"), true)
        expectEqual(FileManager.default.fileExists(atPath: cache.path), true)
    }

    func testDirectoryAliasToAWalkedVendorFolderKeepsOwnershipCoverage() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let folder = apps.appendingPathComponent("Vendor/Tools")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: apps.appendingPathComponent("Tools"), withDestinationURL: folder)
        let cache = try leftover(library, "Caches", app.bundleID)
        var inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).contains { $0.url == cache }, true)
        _ = try application(folder, name: "Other", id: app.bundleID)
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(inventory.apps.contains { $0.name == "Other" && !$0.canRemove }, true)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
    }

    func testShallowDirectoryAliasToAnUnwalkedDeepTargetRemainsBlocking() throws {
        let apps = root.appendingPathComponent("Apps")
        _ = try application(apps)
        let target = apps.appendingPathComponent("Vendor/Tools/Deep")
        try FileManager.default.createDirectory(at: target.appendingPathComponent("Unseen.app"), withIntermediateDirectories: true)
        let alias = apps.appendingPathComponent("Tools")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext(), maxDepth: 1)
        expectEqual(inventory.ownershipKnown, false)
        expectEqual(inventory.gaps.contains { $0.url == alias && $0.blocksOwnership }, true)
    }

    func testDeepDamagedBundleClaimsItsNameWithoutBlockingUnrelatedData() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let named = try leftover(library, "Application Support", app.name)
        let cache = try leftover(library, "Caches", app.bundleID)
        let reviewed = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == named }!
        let damaged = apps.appendingPathComponent("Vendor/Tools/" + app.name.lowercased() + ".app")
        try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, false)
        expectEqual(inventory.ownershipKnown, true)
        expectEqual(inventory.apps.first { $0.url.standardizedFileURL.path == damaged.standardizedFileURL.path }?.canRemove, false)
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        expectEqual(items.contains { $0.url == named }, false)
        let unrelated = items.first { $0.url == cache }
        expectNotNil(unrelated)
        expectEqual(unrelated?.recommended, false)
        expectEqual(unrelated?.detail?.contains("عميقة"), true)
        expectNil(unrelated.flatMap { $0.uninstallProof?.refusal(for: $0) })
        expectEqual(reviewed.uninstallProof?.refusal(for: reviewed)?.contains("اسم الملف"), true)
        let calls = InvocationCounter()
        let result = TrashService.moveToTrash([reviewed], journal: OperationJournal(directory: root.appendingPathComponent("journal")),
                                            move: { _ in calls.increment(); throw CocoaError(.fileWriteUnknown) })
        expectEqual(calls.value, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(result.failed.first?.reason.contains("اسم الملف"), true)
        expectEqual(FileManager.default.fileExists(atPath: named.path), true)
        expectEqual(AppUninstaller.listApps(roots: [apps]).map(\.url), [app.url])
    }

    func testDeepDamagedBundleNameProtectsIdentifierNamedData() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let damaged = apps.appendingPathComponent("Vendor/Tools/" + app.bundleID + ".app/Contents")
        try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
        try Data("invalid plist".utf8).write(to: damaged.appendingPathComponent("Info.plist"))
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.ownershipKnown, true)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).contains { $0.url == cache }, false)
    }

    func testWrappedAndIdentifierlessAppsClaimDataButCannotBeRemoved() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let bundle = apps.appendingPathComponent("Phone.app/Wrapper/Runner.app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.fixture.phone"], format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Info.plist"))
        try FileManager.default.createSymbolicLink(atPath: apps.appendingPathComponent("Phone.app/WrappedBundle").path, withDestinationPath: "Wrapper/Runner.app")
        let applet = apps.appendingPathComponent("Applet.app/Contents")
        try FileManager.default.createDirectory(at: applet, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Applet"], format: .xml, options: 0)
            .write(to: applet.appendingPathComponent("Info.plist"))
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(inventory.apps.first { $0.name == "Phone" }?.bundleID, "com.fixture.phone")
        expectEqual(inventory.apps.first { $0.name == "Phone" }?.canRemove, false)
        expectEqual(inventory.apps.first { $0.name == "Applet" }?.canRemove, false)
        expectEqual(AppUninstaller.listApps(roots: [apps]).map(\.bundleID), [app.bundleID])
        // Their claims still stop another app's leftovers from being offered.
        let shared = try leftover(library, "Application Support", "Applet")
        let owned = try leftover(library, "Caches", app.bundleID)
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url)
        expectEqual(items.contains(owned), true)
        expectEqual(items.contains(shared), false)
    }

    func testOnlyDeepVendorGapsLeaveLeftoversAvailable() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let owned = try leftover(library, "Caches", app.bundleID)
        let damaged = apps.appendingPathComponent("Vendor/Plug-ins/Damaged.app")
        try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
        var inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, false)
        expectEqual(inventory.ownershipKnown, true)
        let offered = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        expectEqual(offered.map(\.url).contains(owned), true)
        expectEqual(offered.first { $0.url == owned }?.detail?.contains("عميقة"), true)
        expectEqual(offered.first { $0.url == owned }?.recommended, false)
        // One level up an app could be a real install, so nothing is offered and execution refuses too.
        try FileManager.default.moveItem(at: damaged, to: apps.appendingPathComponent("Vendor/Damaged.app"))
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.ownershipKnown, false)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        let proof = offered.first { $0.url == owned }
        expectEqual(proof.flatMap { $0.uninstallProof?.refusal(for: $0) } != nil, true)
        // A deep limit that stopped the walk early is not excused.
        try FileManager.default.removeItem(at: apps.appendingPathComponent("Vendor/Damaged.app"))
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext(), maxEntries: 1)
        expectEqual(inventory.ownershipKnown, false)
    }

    func testRegularFileNamedAppIsNotABundle() throws {
        let apps = root.appendingPathComponent("Apps")
        _ = try application(apps)
        try FileManager.default.createDirectory(at: apps.appendingPathComponent("Vendor"), withIntermediateDirectories: true)
        try Data("terminfo".utf8).write(to: apps.appendingPathComponent("Vendor/iTerm.app"))
        expectEqual(ApplicationInventory.read(roots: [apps], context: ScanContext()).complete, true)
    }

    func testWrappedLinkLeavingItsBundleStaysAGap() throws {
        let apps = root.appendingPathComponent("Apps"); let elsewhere = root.appendingPathComponent("Elsewhere.app")
        _ = try application(apps)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.fixture.elsewhere"], format: .xml, options: 0)
            .write(to: elsewhere.appendingPathComponent("Info.plist"))
        let wrapped = apps.appendingPathComponent("Odd.app")
        try FileManager.default.createDirectory(at: wrapped, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: wrapped.appendingPathComponent("WrappedBundle"), withDestinationURL: elsewhere)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gaps.map(\.kind), [.invalidMetadata])
    }

    func testBundleWithoutInfoReportsTheMissingFile() throws {
        let apps = root.appendingPathComponent("Apps")
        let wrapped = apps.appendingPathComponent("Wrapped.app")
        try FileManager.default.createDirectory(at: wrapped.appendingPathComponent("Wrapper"), withIntermediateDirectories: true)
        let context = ScanContext()
        let inventory = ApplicationInventory.read(roots: [apps], context: context)
        expectEqual(inventory.complete, false)
        expectEqual(inventory.gaps.first?.kind, .invalidMetadata)
        expectEqual(inventory.gaps.first?.url.lastPathComponent, "Wrapped.app")
        expectEqual(context.snapshot.issues.first?.kind, .missing)
        expectEqual(context.snapshot.issues.first?.url.path.hasSuffix("Wrapped.app/Contents/Info.plist"), true)
    }

    func testDeepGroupedOwnersBlockDataAndExecution() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let cache = try leftover(library, "Caches", app.bundleID)
        let data = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == cache }!
        let deep = apps.appendingPathComponent("Vendor/Tools/Editors")
        let other = try application(deep, name: "DeepCopy", id: app.bundleID)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(inventory.apps.contains { $0.url.path == other.url.path }, true)
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        expectEqual(FileActionValidator.reason(data, selection: [data])?.contains("تطبيق تاني"), true)
        expectEqual(AppUninstaller.listApps(roots: [apps]).count, 1)
        expectEqual(inventory.apps.first { $0.url.path == other.url.path }?.canRemove, false)
    }

    func testApplicationAliasesAreOwnershipOnlyAndDeduplicated() throws {
        let apps = root.appendingPathComponent("Apps"); let external = root.appendingPathComponent("External")
        let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let other = try application(external, name: "ExternalCopy", id: app.bundleID)
        _ = try leftover(library, "Caches", app.bundleID)
        let alias = apps.appendingPathComponent("ExternalAlias.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other.url)
        var inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(inventory.apps.count, 2)
        expectEqual(inventory.apps.first { $0.url.path == other.url.path }?.canRemove, false)
        expectEqual(AppUninstaller.listApps(roots: [apps]).map(\.url), [app.url])
        expectEqual(AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).map(\.url), [app.url])
        inventory = ApplicationInventory.read(roots: [apps, external, apps], context: ScanContext())
        expectEqual(inventory.complete, true)
        expectEqual(inventory.apps.count, 2)
        expectEqual(inventory.apps.first { $0.url.path == other.url.path }?.canRemove, true)
    }

    func testUnrelatedAliasAllowsDataButRetargetedOwnerBlocksExecution() throws {
        let apps = root.appendingPathComponent("Apps"); let external = root.appendingPathComponent("External")
        let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        let other = try application(external, name: "Other", id: "org.fixture.other")
        let copy = try application(external, name: "Copy", id: app.bundleID)
        let alias = apps.appendingPathComponent("Alias.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other.url)
        let cache = try leftover(library, "Caches", app.bundleID)
        let data = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps]).first { $0.url == cache }!
        expectNil(FileActionValidator.reason(data, selection: [data]))
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: copy.url)
        expectEqual(FileActionValidator.reason(data, selection: [data])?.contains("تطبيق تاني"), true)
    }

    func testExcludedAliasTargetAndBrokenAliasesRemainGaps() throws {
        let apps = root.appendingPathComponent("Apps"); let external = root.appendingPathComponent("External")
        _ = try application(apps)
        let other = try application(external)
        let alias = apps.appendingPathComponent("Alias.app")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other.url)
        var inventory = ApplicationInventory.read(roots: [apps], context: ScanContext(exclusions: .init(urls: [other.url])))
        expectEqual(inventory.complete, false)
        expectEqual(inventory.apps.count, 1)
        expectEqual(inventory.gaps.first?.kind, .excluded)
        try FileManager.default.removeItem(at: other.url)
        // The broken link's app is gone, but its name stays claimed.
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gapCount, 0)
        expectEqual(inventory.apps.first { $0.name == "Alias" }?.canRemove, false)
        let directoryAlias = apps.appendingPathComponent("OtherApps")
        try FileManager.default.createSymbolicLink(at: directoryAlias, withDestinationURL: external)
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gaps.contains { $0.kind == .unsupportedAlias }, true)
    }

    func testOwnershipTraversalLimitsAndCancellationAreExplicit() throws {
        let apps = root.appendingPathComponent("Apps")
        _ = try application(apps.appendingPathComponent("Vendor/Tools"))
        var context = ScanContext()
        var inventory = ApplicationInventory.read(roots: [apps], context: context, maxDepth: 0)
        expectEqual(inventory.complete, false)
        expectEqual(inventory.gaps.first?.kind, .depthLimit)
        expectEqual(ScanReport(value: inventory, context: context).outcome, .partial)
        inventory = ApplicationInventory.read(roots: [apps], context: ScanContext(), maxEntries: 0)
        expectEqual(inventory.complete, false)
        expectEqual(inventory.gaps.first?.kind, .entryLimit)
        context = ScanContext(); context.cancel()
        inventory = ApplicationInventory.read(roots: [apps], context: context)
        expectEqual(inventory.gaps.first?.kind, .cancelled)
        expectEqual(inventory.complete, false)
        inventory = ApplicationInventory.read(roots: [root.appendingPathComponent("AbsentOptionalRoot")], context: ScanContext())
        expectEqual(inventory.complete, true)
    }

    func testOwnershipBudgetDoesNotStarveRootApplications() throws {
        let apps = root.appendingPathComponent("Apps")
        let resources = apps.appendingPathComponent("VendorResources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        for i in 0..<20 { try Data().write(to: resources.appendingPathComponent("file-\(i)")) }
        let app = try application(apps)
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext(), maxEntries: 5)
        expectEqual(inventory.apps.contains { $0.url.path == app.url.path }, true)
        expectEqual(inventory.gapCount, 1)
        expectEqual(inventory.gaps.first?.kind, .entryLimit)
        expectEqual(inventory.complete, false)
    }

    func testOwnershipGapSamplesAreBoundedAndExplained() throws {
        let apps = root.appendingPathComponent("Apps"); let library = root.appendingPathComponent("Library")
        let app = try application(apps)
        for i in 0..<20 { try FileManager.default.createDirectory(at: apps.appendingPathComponent("Broken-\(i).app"), withIntermediateDirectories: true) }
        let inventory = ApplicationInventory.read(roots: [apps], context: ScanContext())
        expectEqual(inventory.gapCount, 20)
        expectEqual(inventory.gaps.count, 12)
        expectEqual(inventory.coverageSummary.contains("هوية تطبيق"), true)
        expectEqual(inventory.coverageSummary.contains("أسباب أخرى"), true)
        let items = AppUninstaller.leftovers(for: app, library: library, applicationRoots: [apps])
        expectEqual(items.first?.detail?.contains("Broken-"), true)
        expectEqual(items.map(\.url), [app.url])
    }

    func testOldCachedCleanItemsDecodeWithoutUninstallProof() throws {
        let item = CleanItem(url: root.appendingPathComponent("legacy"), size: 1)
        let encoded = try JSONEncoder().encode(item)
        var value = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        value.removeValue(forKey: "uninstallProof")
        let decoded = try JSONDecoder().decode(CleanItem.self, from: JSONSerialization.data(withJSONObject: value))
        expectNil(decoded.uninstallProof); expectEqual(decoded.id, item.id)
    }

    func testLowerCPUDoesNotHideWorsePressureOrHeat() {
        let now = Date()
        var before = performance([nil, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8],
                                 pressure: .init(level: .normal, uptime: 100), at: now.addingTimeInterval(-30)).samples
        var after = performance([nil, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2],
                                pressure: .init(level: .critical, uptime: 100), at: now).samples
        before = before.map { .init(uptime: $0.uptime, cpu: $0.cpu, compressedBytes: nil, swapBytes: 100,
                                     pressure: $0.pressure, thermal: 0) }
        after = after.map { .init(uptime: $0.uptime, cpu: $0.cpu, compressedBytes: nil, swapBytes: 300,
                                   pressure: $0.pressure, thermal: 2) }
        let comparison = PerformanceReport.comparison(before: .init(capturedAt: now.addingTimeInterval(-30), samples: before),
            after: .init(capturedAt: now, samples: after), now: now)
        expectEqual(comparison.contains("حمل المعالج أقل"), true)
        expectEqual(comparison.contains("ضغط ذاكرة زادت"), true)
        expectEqual(comparison.contains("الحرارة اللي أبلغ عنها النظام أعلى"), true)
        expectEqual(comparison.contains("مش تحسن عام"), true)
        expectEqual(comparison.contains("التبديل المستخدم أعلى"), true)
    }

    func testComparisonKeepsMissingMemoryPressureUnknown() {
        let now = Date()
        let before = performance([nil, 0.8, 0.8, 0.8, 0.8, 0.8, 0.8], at: now.addingTimeInterval(-30))
        let after = performance([nil, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2], pressure: .init(level: .normal, uptime: 100), at: now)
        let comparison = PerformanceReport.comparison(before: before, after: after, now: now)
        expectEqual(comparison.contains("ضغط الذاكرة غير معروف"), true)
        expectEqual(comparison.contains("إشارة ضغط ذاكرة أقل"), false)
    }

    func testThermalAdviceNeedsValidFreshEvidence() {
        let now = Date()
        let base = performance([nil, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2], at: now)
        func measured(_ thermal: Int?) -> PerformanceReport {
            .init(capturedAt: now, samples: base.samples.map {
                .init(uptime: $0.uptime, cpu: $0.cpu, compressedBytes: nil, swapBytes: nil, thermal: thermal)
            })
        }
        func plan(_ report: PerformanceReport, at date: Date) -> DiagnosticPlan {
            DiagnosisEngine.plan(goal: .slowdown, evidence: .init(diskTotal: 100, diskFree: 50,
                cleanupState: .notScanned, cleanupBytes: 0, scannedAt: nil, performance: report), now: date)
        }
        expectNil(measured(999).worstThermalState)
        expectNil(measured(nil).worstThermalState)
        expectEqual(plan(measured(2), at: now).steps.first?.reason.contains("حالة حرارة مرتفعة"), true)
        expectEqual(plan(measured(999), at: now).steps.first?.reason.contains("حالة حرارة مرتفعة"), false)
        expectEqual(plan(measured(2), at: now.addingTimeInterval(301)).steps.first?.reason.contains("حالة حرارة مرتفعة"), false)
        expectEqual(measured(2).summary.contains("حالة حرارة مرتفعة"), true)
    }

    func testCPUWeightsIntervalsAndRejectsInvalidTimeline() {
        let times = [100.0, 104, 105, 106, 107, 108, 112]
        let cpu: [Double?] = [nil, 1, 0, 0, 0, 0, 1]
        let samples = zip(times, cpu).map { time, value in
            PerformanceSample(uptime: time, cpu: value, compressedBytes: nil, swapBytes: nil, thermal: nil)
        }
        let report = PerformanceReport(capturedAt: Date(), samples: samples)
        expectEqual(report.isSufficient, true)
        expectEqual(abs((report.averageCPU ?? 0) - 2.0 / 3.0) < 0.0001, true)
        var reversed = samples
        reversed.swapAt(2, 3)
        let invalid = PerformanceReport(capturedAt: Date(), samples: reversed)
        expectEqual(invalid.isSufficient, false)
        expectNil(invalid.averageCPU)
    }

    func testProcessRankingRequiresCoverageAndExplainsPartialVisibility() {
        var samples = (0..<7).map { index in
            PerformanceSample(uptime: 100 + Double(index) * 2, cpu: index == 0 ? nil : 0.3,
                              compressedBytes: nil, swapBytes: nil, thermal: nil)
        }
        let stable = PerformanceProcessUsage(identity: "stable", pid: 1, name: "Fixture\nName", cpuCores: 0.5)
        let burst = PerformanceProcessUsage(identity: "burst", pid: 2, name: "Burst", cpuCores: 2)
        for index in 1...6 { samples[index].processes = [stable] }
        samples[1].processes.append(burst)
        samples[2].processReadFailures = 1
        let report = PerformanceReport(capturedAt: Date(), samples: samples)
        expectEqual(report.topProcesses.count, 1)
        expectEqual(report.topProcesses.first?.pid, 1)
        expectEqual(report.evidenceFacts.contains { $0.contains("FixtureName") }, true)
        expectEqual(report.evidenceFacts.contains { $0.contains("Burst") }, false)
        expectEqual(report.evidenceLimitations.contains { $0.contains("جزئية") }, true)
    }

    func testSustainedLoadIsNotInferredFromOneSpikeOrRAMSize() {
        let spike = performance([nil, 0.1, 0.1, 0.1, 0.1, 0.1, 1])
        expectEqual(spike.sustainedHighCPU, false)
        expectEqual(spike.summary.contains("مؤقت"), true)
        expectNil(spike.worstPressure)
        expectEqual(spike.summary.contains("غير معروف"), true)
        let sustained = performance([nil, 0.9, 0.9, 0.9, 0.9, 0.9, 0.1])
        expectEqual(sustained.sustainedHighCPU, true)
        expectEqual(sustained.summary.contains("معظم"), true)
        expectEqual(spike.evidenceLimitations.contains { $0.contains("غير معروفة") }, true)
    }

    func testPressureEventsAreExplicitAndExpireWithoutInventingNormal() {
        let observer = PerformanceMemoryPressure(observeSystem: false)
        expectNil(observer.observation(at: 100))
        observer.record([.normal, .warning, .critical], at: 100)
        expectEqual(observer.observation(at: 101)?.level, .critical)
        observer.record(.normal, at: 99) // Out-of-order events cannot overwrite a newer observation.
        expectEqual(observer.observation(at: 101)?.level, .critical)
        observer.record(.normal, at: 102)
        expectEqual(observer.observation(at: 103)?.level, .normal)
        expectNil(observer.observation(at: 101))
        expectNil(observer.observation(at: 163))
        observer.record([], at: 164)
        expectNil(observer.observation(at: 164))
        expectNil(MemoryPressureLevel.from([]))
    }

    func testStaleAndFuturePressureDoesNotDriveAdvice() {
        let cpu: [Double?] = [nil, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
        let stale = performance(cpu, pressure: .init(level: .critical, uptime: 1))
        let future = performance(cpu, pressure: .init(level: .critical, uptime: 200))
        expectNil(stale.worstPressure); expectNil(future.worstPressure)
        let now = Date()
        let pressure = performance(cpu, pressure: .init(level: .warning, uptime: 100), at: now)
        let evidence = DiagnosticEvidence(diskTotal: 100, diskFree: 50, cleanupState: .notScanned,
            cleanupBytes: 0, scannedAt: nil, performance: pressure)
        let plan = DiagnosisEngine.plan(goal: .slowdown, evidence: evidence, now: now)
        expectEqual(plan.steps.first?.action, .monitor)
        expectEqual(plan.steps.first?.reason.contains("تنبيه ضغط ذاكرة"), true)
        expectEqual(plan.steps.contains { $0.action == .cleanup }, false)
        let oldPlan = DiagnosisEngine.plan(goal: .slowdown, evidence: evidence, now: now.addingTimeInterval(301))
        expectEqual(oldPlan.steps.first?.reason.contains("تنبيه ضغط ذاكرة"), false)
    }

    func testProcessIntervalsRejectPIDReuseResetsAndImpossibleDeltas() {
        func counter(_ seconds: Double, start: UInt64 = 1) -> PerformanceProcessCounter {
            .init(pid: 42, startSeconds: start, startMicroseconds: 0, name: "Fixture", cpuSeconds: seconds)
        }
        let before = PerformanceProcessSnapshot(uptime: 10, counters: [counter(5)], unreadable: 0, truncated: false)
        func after(_ counter: PerformanceProcessCounter, uptime: Double = 12) -> PerformanceProcessSnapshot {
            .init(uptime: uptime, counters: [counter], unreadable: 0, truncated: false)
        }
        let usage = PerformanceProcessSnapshot.usages(before: before, after: after(counter(7.5)), cpuCount: 4)
        expectEqual(usage.first?.cpuCores, 1.25)
        expectEqual(PerformanceProcessSnapshot.usages(before: before, after: after(counter(8, start: 2)), cpuCount: 4).count, 0)
        expectEqual(PerformanceProcessSnapshot.usages(before: before, after: after(counter(4)), cpuCount: 4).count, 0)
        expectEqual(PerformanceProcessSnapshot.usages(before: before, after: after(counter(100)), cpuCount: 4).count, 0)
        expectEqual(PerformanceProcessSnapshot.usages(before: before, after: after(counter(6), uptime: 20), cpuCount: 4).count, 0)
        expectEqual(PerformanceProcessSnapshot.usages(before: before, after: after(counter(.nan)), cpuCount: 4).count, 0)
    }

    func testSwapGrowthIsAByteDifferenceAndMissingEndpointsStayUnknown() {
        let cpu: [Double?] = [nil, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2]
        expectEqual(performance(cpu, swap: [100, 110, 120, 130, 140, 150, 200]).swapGrowth, 100)
        expectEqual(performance(cpu, swap: [200, 200, 200, 200, 200, 200, 100]).swapGrowth, -100)
        expectNil(performance(cpu, swap: [nil, 110, 120, 130, 140, 150, 200]).swapGrowth)
        expectNil(performance(cpu, swap: [-1, 110, 120, 130, 140, 150, 200]).swapGrowth)
        expectNil(performance(cpu).worstPressure)
    }

    func testLongerCaptureCoverageAndMatchedComparisonDurations() {
        let now = Date()
        let cpu: [Double?] = [nil] + Array(repeating: 0.2, count: 15)
        let longer = performance(cpu, at: now)
        expectEqual(longer.isSufficient, true)
        let shorter = performance([nil, 0.2, 0.2, 0.2, 0.2, 0.2, 0.2], at: now.addingTimeInterval(-40))
        expectEqual(PerformanceReport.comparison(before: shorter, after: longer, now: now).contains("نفس مدة"), true)
        let sparse = performance([nil] + Array(repeating: nil, count: 10) + Array(repeating: 0.9, count: 5))
        expectEqual(sparse.isSufficient, false)
        let excess = performance([nil] + Array(repeating: 0.1, count: 100))
        expectEqual(excess.isSufficient, false)
        expectNil(excess.averageCPU)
    }

    func testPerformanceEvidenceRejectsIncompleteStaleAndReversedComparisons() {
        let now = Date()
        func report(_ cpu: Double?, _ date: Date, duration: Double = 12) -> PerformanceReport {
            .init(capturedAt: date, samples: (0..<7).map { index in
                .init(uptime: Double(index) * duration / 6, cpu: index == 0 ? nil : cpu,
                      compressedBytes: nil, swapBytes: nil, thermal: nil)
            })
        }
        let before = report(0.9, now.addingTimeInterval(-30))
        let after = report(0.3, now)
        let measured = DiagnosisEngine.plan(goal: .slowdown, evidence: .init(diskTotal: 100, diskFree: 50,
            cleanupState: .notScanned, cleanupBytes: 0, scannedAt: nil, performance: after), now: now)
        expectEqual(measured.facts.contains { $0.contains("متوسط معالج 30") }, true)
        let stale = DiagnosisEngine.plan(goal: .slowdown, evidence: .init(diskTotal: 100, diskFree: 50,
            cleanupState: .notScanned, cleanupBytes: 0, scannedAt: nil, performance: after), now: now.addingTimeInterval(301))
        expectEqual(stale.facts.contains { $0.contains("متوسط معالج") }, false)
        expectEqual(before.isSufficient, true)
        expectEqual(report(nil, now).isSufficient, false)
        expectEqual(report(0.9, now, duration: 2).isSufficient, false)
        expectEqual(report(0.9, now, duration: 600).isSufficient, false)
        expectEqual(report(.nan, now).averageCPU, nil)
        expectEqual(report(1.1, now).averageCPU, nil)
        expectEqual(before.summary.contains("مرتفع"), true)
        expectEqual(PerformanceReport.comparison(before: before, after: after, now: now).contains("حمل المعالج أقل"), true)
        expectEqual(PerformanceReport.comparison(before: after, after: before, now: now).contains("محتاجة"), true)
        expectEqual(PerformanceReport.comparison(before: before, after: after, now: now.addingTimeInterval(301)).contains("محتاجة"), true)
        expectEqual(PerformanceReport.comparison(before: report(0.9, now.addingTimeInterval(-1801)), after: after, now: now).contains("محتاجة"), true)
        expectEqual(after.isFresh(at: now.addingTimeInterval(-1)), false)
    }

    func testLivePerformanceSamplerStartsWithoutInventingCPU() {
        var sampler = PerformanceSampler()
        let first = sampler.sample()
        expectNil(first.cpu)
        expectEqual(first.uptime > 0, true)
        if let swap = first.swapBytes { expectEqual(swap >= 0, true) }
        if let compressed = first.compressedBytes { expectEqual(compressed >= 0, true) }
        if let thermal = first.thermal { expectEqual((0...3).contains(thermal), true) }
    }

    func testAppleBundlesProtectedInHomeAndInsideBundle() throws {
        let bundle = root.appendingPathComponent("Apple.app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.apple.fixture"], format: .xml, options: 0)
        try plist.write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        expectEqual(SafetyGuard.reason(bundle), "تطبيق نظام من Apple")
        expectEqual(SafetyGuard.reason(bundle.appendingPathComponent("Contents/Info.plist")), "تطبيق نظام من Apple")
    }

    func testAppleDataOnlyAllowsSpecificCacheAndMailDescendants() {
        let home = FS.home
        func reason(_ path: String) -> String? { SafetyGuard.reason(home.appendingPathComponent(path)) }
        expectNil(reason("Library/Containers/com.apple.fixture/Data/Library/Caches/a"))
        expectNotNil(reason("Library/Containers/com.apple.mail/Data/Library/Mail Downloads/a"))
        expectNotNil(reason("Library/Containers/com.apple.fixture/Documents/Caches/a"))
        expectNotNil(reason("Library/Application Support/com.apple.fixture/Caches/a"))
        expectNotNil(reason("Library/Containers/com.apple.fixture/Data/Library/Caches"))
        expectNotNil(reason("Library/Containers/com.apple.fixture/Data/Library/Mail Downloads/a"))
        expectNotNil(reason("Library/Keychains/login.keychain-db"))
        expectNotNil(reason("Library/Application Support/Sweeply/History/fixture.json"))
    }

    func testEssentialDevelopmentAndBackupRootsProtected() {
        for path in ["Library/Developer/Xcode/DerivedData", "Library/Developer/CoreSimulator/Caches"] {
            expectNotNil(SafetyGuard.reason(FS.home.appendingPathComponent(path)), path)
            expectNil(SafetyGuard.reason(FS.home.appendingPathComponent(path + "/fixture")), path)
        }
        for path in ["Library/Developer/Xcode/Archives", "Library/Application Support/MobileSync/Backup"] {
            expectNotNil(SafetyGuard.reason(FS.home.appendingPathComponent(path)), path)
            expectNotNil(SafetyGuard.reason(FS.home.appendingPathComponent(path + "/fixture")), path)
        }
    }

    func testCriticalFilesCanNeverMove() throws {
        for path in [".ssh/id_rsa", ".gnupg/a", ".aws/credentials", "Library/Mobile Documents/com~apple~CloudDocs/thesis.pages",
                     "Library/CloudStorage/GoogleDrive/a", "Library/Mail/V10/a", "Library/Messages/chat.db", "Library/Photos/a",
                     "Library/Safari/Bookmarks.plist", "Library/Application Support/MobileSync/Backup/phone/a",
                     "Library/Application Support/AddressBook/a", "Pictures/Photos Library.photoslibrary", "Pictures/Photos Library.photoslibrary/database/a",
                     "Music/Music Library.musiclibrary", "Documents/vault.kdbx", "Downloads/server.pem", "Downloads/apple.p12",
                     "Desktop/project/.git", "Desktop/project/.git/config", "Desktop/project/.env", "Documents/wallet.dat"] {
            expectEqual(SafetyGuard.reason(FS.home.appendingPathComponent(path)), SafetyGuard.criticalMessage)
        }
        expectEqual(SafetyGuard.reason(URL(fileURLWithPath: "/Applications/XAMPP/xamppfiles/var/mysql/db_university")), SafetyGuard.criticalMessage)
        expectEqual(SafetyGuard.reason(URL(fileURLWithPath: "/Applications/XAMPP")), SafetyGuard.criticalMessage)
        // Edit history that lives under a cache name never moves, but a trashed copy can go back.
        for path in [".cache/hyperframes", ".cache/hyperframes/history/a"] {
            expectEqual(SafetyGuard.reason(FS.home.appendingPathComponent(path)), SafetyGuard.criticalMessage)
            expectNil(SafetyGuard.reason(FS.home.appendingPathComponent(path), restoring: true), path)
        }
        expectNil(SafetyGuard.reason(FS.home.appendingPathComponent(".cache/hyperframes-other")))
        expectNotNil(SafetyGuard.reason(FS.home.appendingPathComponent(".ssh/id_rsa"), restoring: true))
        expectEqual(SafetyGuard.reason(FS.home.appendingPathComponent("Library/Mobile Documents/..")), SafetyGuard.reason(FS.home.appendingPathComponent("Library")))
        for path in ["Library/Caches/net.example", "Library/Logs/net.example", "Downloads/fixture.dmg", "Documents/report.pdf", "Desktop/photo.jpg"] {
            expectNil(SafetyGuard.criticalReason(FS.home.appendingPathComponent(path)), path)
        }
        let root = FS.home.appendingPathComponent("Library/Caches/sweeply-fixture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("inner/.git"), withIntermediateDirectories: true)
        expectNil(SafetyGuard.criticalInsideReason(root), "Rebuildable folders are not walked")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("critical-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary.appendingPathComponent("plain"), withIntermediateDirectories: true)
        expectNil(SafetyGuard.criticalInsideReason(temporary), "Plain folder moves")
        try FileManager.default.createDirectory(at: temporary.appendingPathComponent("plain/album.photoslibrary"), withIntermediateDirectories: true)
        expectNotNil(SafetyGuard.criticalInsideReason(temporary), "Folder holding a library stays")
        let project = temporary.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        expectNotNil(SafetyGuard.criticalInsideReason(project), "Project with history stays")
    }

    func testSystemAndHomePrefixBoundaries() {
        expectNotNil(SafetyGuard.reason(URL(fileURLWithPath: "/System/Library")))
        expectNotNil(SafetyGuard.reason(FS.home))
        expectNotNil(SafetyGuard.reason(URL(fileURLWithPath: FS.home.path + "-other/file")))
        expectNil(SafetyGuard.reason(FS.home.appendingPathComponent("Downloads/fixture.dmg")))
    }

    func testRunningApplicationAndAncestorProtected() {
        let app = FS.home.appendingPathComponent("Applications/Fixture.app")
        expectNotNil(SafetyGuard.runningApplicationReason(app, runningBundles: [app]))
        expectNotNil(SafetyGuard.runningApplicationReason(app.appendingPathComponent("Contents/Info.plist"), runningBundles: [app]))
        expectNotNil(SafetyGuard.runningApplicationReason(app.deletingLastPathComponent(), runningBundles: [app]))
        expectNil(SafetyGuard.runningApplicationReason(FS.home.appendingPathComponent("Applications/Fixture.app.backup"), runningBundles: [app]))
    }

    func testHashReadErrorNeverProducesPartialDigest() {
        var calls = 0
        expectThrows(try DuplicateFinder.digest(limit: nil) { _ in
            calls += 1
            if calls == 1 { return Data("partial".utf8) }
            throw CocoaError(.fileReadUnknown)
        })
    }

    func testStreamingHashCrossesChunkBoundaries() throws {
        let size = 2 * 1_048_576 + 17
        func streamed(_ limit: Int?) throws -> (hash: String, count: Int) {
            var remaining = size
            return try DuplicateFinder.digest(limit: limit) { requested in
                expectEqual(requested <= 1_048_576, true)
                let count = min(requested, remaining)
                remaining -= count
                return Data(repeating: 97, count: count)
            }
        }
        let full = try streamed(nil)
        expectEqual(full.count, size)
        expectEqual(full.hash, "c2273a45bd6d19d2714b8279b1fd1123bb746e7f7f6331085fb6ecaa30164546")
        let prefix = try streamed(1_048_576 + 3)
        expectEqual(prefix.count, 1_048_576 + 3)
        expectEqual(prefix.hash, "f5e25b6b994188fdb721357d459785dc479934edfd40f95658a45ab2ce2d8027")
    }

    func testHashAndLimit() throws {
        let file = root.appendingPathComponent("a")
        try Data("abc".utf8).write(to: file)
        expectEqual(DuplicateFinder.hash(file, limit: nil), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        expectEqual(DuplicateFinder.hash(file, limit: 2), "fb8e20fc2e4c3f248c60c39bd652f3c1347298bb977b8b4d5903b85055620603")
        expectNil(DuplicateFinder.hash(root.appendingPathComponent("missing"), limit: nil))
    }

    func testDuplicateRootsAndSymlinksDoNotCreateExtraCopies() throws {
        let child = root.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let data = Data(repeating: 42, count: 120_000)
        try data.write(to: root.appendingPathComponent("original"))
        try data.write(to: child.appendingPathComponent("copy"))
        try Data(repeating: 43, count: 120_000).write(to: root.appendingPathComponent("different"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: child.appendingPathComponent("copy"))
        let groups = DuplicateFinder.scan(roots: [root, child])
        expectEqual(groups.count, 1)
        expectEqual(groups.first?.items.count, 2)
        expectEqual(groups.first?.items.filter(\.recommended).count, 1)
    }
    func testJunkNeverOffersUserOwnedData() throws {
        let library = URL(fileURLWithPath: "/fixture/Library")
        let rules = JunkScanner.rules(library: library)
        expectEqual(rules.map { String($0.3.path.dropFirst(library.path.count + 1)) },
                    ["Caches", "Logs", "Developer/Xcode/DerivedData", "Developer/CoreSimulator/Caches"])
        expectEqual(rules.allSatisfy { $0.4 }, true)
    }
    func testMissingAndEmptyDirectoriesHaveDifferentReports() throws {
        let empty = ScanContext()
        expectEqual(FS.children(root, context: empty).count, 0)
        expectEqual(ScanReport(value: [], context: empty).outcome, .completed)
        let missing = ScanContext()
        _ = FS.children(root.appendingPathComponent("missing"), context: missing)
        expectEqual(missing.snapshot.issues.first?.kind, .missing)
        expectEqual(ScanReport(value: [], context: missing).outcome, .partial)
        let optional = ScanContext()
        _ = FS.children(root.appendingPathComponent("optional"), context: optional, optional: true)
        expectEqual(optional.snapshot.issueCount, 0)
    }

    func testPermissionDeniedIsNotAnEmptySuccess() throws {
        let denied = root.appendingPathComponent("denied")
        try FileManager.default.createDirectory(at: denied, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: denied.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        let context = ScanContext()
        _ = FS.children(denied, context: context, optional: true)
        expectEqual(context.snapshot.issues.first?.kind, .permission)
        expectEqual(ScanReport(value: [], context: context).outcome, .partial)
    }

    func testInstallerFilesAreNeverRecommended() throws {
        let downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let installer = downloads.appendingPathComponent("Just-downloaded.dmg")
        try Data(repeating: 42, count: 8192).write(to: installer)
        let context = ScanContext()
        let items = JunkScanner.scan(home: root, context: context).flatMap(\.items)
        expectEqual(items.count, 1)
        expectEqual(items.first?.url, installer)
        expectEqual(items.first?.recommended, false)
        expectEqual(context.snapshot.issueCount, 0)
    }

    func testCancellationStopsHashReads() {
        let context = ScanContext()
        var reads = 0
        expectThrows(try DuplicateFinder.digest(limit: nil, context: context) { _ in
            reads += 1
            context.cancel()
            return Data("first".utf8)
        })
        expectEqual(reads, 1)
        expectEqual(ScanReport(value: [], context: context).outcome, .cancelled)
    }

    func testCancelledTraversalDoesNoWorkAndSymlinksAreNotFollowed() throws {
        let directory = root.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 42, count: 8192).write(to: directory.appendingPathComponent("file"))
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
        expectEqual(FS.size(of: link), 0)
        let context = ScanContext(); context.cancel()
        expectEqual(FS.size(of: directory, context: context), 0)
        expectEqual(LargeOldScanner.scan(roots: [root], minBytes: 1, olderThanDays: nil, context: context).count, 0)
        expectEqual(context.snapshot.inspected, 0)
    }

    func testLargeScanDeduplicatesOverlapAndHonorsExplicitHiddenRoot() throws {
        let child = root.appendingPathComponent("child")
        let hidden = root.appendingPathComponent(".explicit")
        for directory in [child, hidden] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 42, count: 8192).write(to: directory.appendingPathComponent("file"))
        }
        let items = LargeOldScanner.scan(roots: [root, child, hidden], minBytes: 1, olderThanDays: nil)
        expectEqual(items.count, 2)
        expectEqual(Set(items.map(\.url)).count, 2)
    }

    func testIssueSamplesAreBoundedAndErrorsAreDeduplicated() {
        let context = ScanContext()
        for i in 0..<150 {
            let url = root.appendingPathComponent(String(i))
            context.record(url, error: CocoaError(.fileReadNoPermission))
            context.record(url, error: CocoaError(.fileReadNoPermission))
        }
        expectEqual(context.snapshot.issueCount, 150)
        expectEqual(context.snapshot.issues.count, 100)
    }

    func testCoverageSurvivesSampleCapAndOlderReports() throws {
        let context = ScanContext()
        let paths = (0..<35).map { root.appendingPathComponent("scope-\($0)") }
        context.describeScope("Fixture scope", paths: paths)
        for i in 0..<100 { context.record(root.appendingPathComponent("missing-\(i)"), error: POSIXError(.ENOENT)) }
        let denied = root.appendingPathComponent("denied")
        context.record(denied, error: POSIXError(.EACCES))
        context.record(denied, error: POSIXError(.EPERM))
        let report = ScanReport(value: 0, context: context)
        let encoded = try JSONEncoder().encode(report)
        let restored = try JSONDecoder().decode(ScanReport<Int>.self, from: encoded)
        expectEqual(restored.progress.coverageScope?.paths.count, 30)
        expectEqual(restored.progress.coverageScope?.totalPaths, 35)
        expectEqual(restored.progress.issueCount, 101)
        expectEqual(restored.progress.permissionIssueCount, 1)
        expectEqual(restored.progress.sampledPermissionCount, 0)
        expectEqual(restored.progress.hasPermissionIssues, true)
        var old = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        var progress = old["progress"] as! [String: Any]
        progress.removeValue(forKey: "coverageScope")
        progress.removeValue(forKey: "permissionIssueCount")
        old["progress"] = progress
        let legacy = try JSONDecoder().decode(ScanReport<Int>.self, from: JSONSerialization.data(withJSONObject: old))
        expectNil(legacy.progress.coverageScope)
        expectNil(legacy.progress.permissionIssueCount)
        expectEqual(legacy.outcome, .partial)
    }

    private func fixtureFile(_ name: String, content: String = "same content") throws -> URL {
        let url = root.appendingPathComponent(name)
        try FS.fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }

    func testReplacedFileIsRejectedEvenAtSamePath() throws {
        let url = try fixtureFile("file")
        let item = CleanItem(url: url, size: 12)
        expectNil(FileActionValidator.reason(item, selection: [item]))
        try Data("replacement".utf8).write(to: url, options: .atomic)
        expectNotNil(FileActionValidator.reason(item, selection: [item]))
    }

    func testSymlinkReplacementIsRejected() throws {
        let url = try fixtureFile("file")
        let other = try fixtureFile("other")
        let item = CleanItem(url: url, size: 12)
        try FS.fm.removeItem(at: url)
        try FS.fm.createSymbolicLink(at: url, withDestinationURL: other)
        expectNotNil(FileActionValidator.reason(item, selection: [item]))
    }

    func testDuplicateSurvivorIsVerifiedAtExecution() throws {
        let first = try fixtureFile("a")
        let second = try fixtureFile("b")
        let digest = DuplicateFinder.hash(first, limit: nil)!
        let item = CleanItem(url: first, size: 12, duplicateProof: DuplicateProof(digest: digest, peers: [first, second]))
        expectNil(FileActionValidator.reason(item, selection: [item]))
        try Data("changed survivor".utf8).write(to: second)
        expectNotNil(FileActionValidator.reason(item, selection: [item]))
        try FS.fm.removeItem(at: second)
        expectNotNil(FileActionValidator.reason(item, selection: [item]))
    }

    func testSelectingAllDuplicatesIsBlockedByExecutor() throws {
        let first = try fixtureFile("a"), second = try fixtureFile("b")
        let proof = DuplicateProof(digest: DuplicateFinder.hash(first, limit: nil)!, peers: [first, second])
        let a = CleanItem(url: first, size: 12, duplicateProof: proof)
        let b = CleanItem(url: second, size: 12, duplicateProof: proof)
        expectNotNil(FileActionValidator.reason(a, selection: [a,b]))
    }

    func testHardLinksAreNotSoldAsSeparateCopies() throws {
        let first = try fixtureFile("a")
        try FS.fm.linkItem(at: first, to: root.appendingPathComponent("hard-link"))
        expectEqual(DuplicateFinder.scan(roots: [root], minBytes: 1).count, 0)
    }

    func testOverlappingPlanDoesNotHideDuplicateConstraint() throws {
        let first = try fixtureFile("parent/a"), second = try fixtureFile("parent/b")
        let proof = DuplicateProof(digest: DuplicateFinder.hash(first, limit: nil)!, peers: [first, second])
        let child = CleanItem(url: first, size: 12, duplicateProof: proof)
        let parent = CleanItem(url: first.deletingLastPathComponent(), size: 24)
        let adjacent = CleanItem(url: root.appendingPathComponent("parent-other"), size: 0)
        expectEqual(FileActionValidator.normalized([child, parent, adjacent]).count, 2)
        expectNotNil(FileActionValidator.reason(parent, selection: [parent, child]))
    }

    func testHistoryPresenceKeepsHistoricalOutcome() throws {
        let original = try fixtureFile("data/file.txt")
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = root.appendingPathComponent("fixture-trash-file")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        let entry = try journal.listing().entries.first!
        expectEqual(JournalTrashPresence.read(entry), .matching)
        expectEqual(JournalTrashPresence.read(entry, snapshot: { _ in throw POSIXError(.EACCES) }), .unreadable)
        expectEqual(JournalTrashPresence.read(entry, snapshot: { _ in throw POSIXError(.EPERM) }), .unreadable)
        expectEqual(JournalTrashPresence.read(entry, snapshot: { _ in throw POSIXError(.EIO) }), .unreadable)
        let elsewhere = root.appendingPathComponent("externally-moved")
        try FS.fm.moveItem(at: destination, to: elsewhere)
        expectEqual(JournalTrashPresence.read(entry), .missing)
        expectEqual(try journal.listing().entries.first?.status, .moved)
        try Data("replacement".utf8).write(to: destination)
        expectEqual(JournalTrashPresence.read(entry), .changed)
        try FS.fm.removeItem(at: destination)
        try FS.fm.createSymbolicLink(at: destination, withDestinationURL: elsewhere)
        expectEqual(JournalTrashPresence.read(entry), .changed)
        expectEqual(JournalTrashPresence.missing.blocksDirectRestore, true)
        expectEqual(JournalTrashPresence.unreadable.blocksDirectRestore, false)
        expectEqual(try Data(contentsOf: elsewhere), Data("same content".utf8))
    }

    func testJournalPersistsAndRestoresWithoutOverwriting() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let directory = root.appendingPathComponent("journal")
        let journal = OperationJournal(directory: directory)
        let item = CleanItem(url: original, size: 12)
        let id = try journal.plan(item, batchID: UUID())
        expectEqual(try journal.listing().entries.first?.status, .planned)
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        _ = try fixtureFile("data/file.txt", content: "keep original replacement")
        let reopened = OperationJournal(directory: directory)
        let restored = try reopened.restore(id, trashRoot: trash)
        expectEqual(restored.lastPathComponent, "file (restored 1).txt")
        expectEqual(try String(contentsOf: original, encoding: .utf8), "keep original replacement")
        expectEqual(try String(contentsOf: restored, encoding: .utf8), "same content")
        expectEqual(try reopened.listing().entries.first?.status, .restored)
    }

    func testChangedTrashAndUnexpectedRootsCannotBeRestored() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        expectThrows(try journal.restore(id, trashRoot: root.appendingPathComponent("other-trash")))
        try Data("changed".utf8).write(to: destination)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
    }

    func testTrashChangeTimeUpdateDoesNotBlockRestore() throws {
        let original = try fixtureFile("data/file.txt", content: "same content")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        let before = try FileSnapshot.read(destination)
        // An extended attribute changes only the change time, as macOS does after a Trash move.
        usleep(20_000)
        expectEqual(setxattr(destination.path, "app.sweeply.check", "x", 1, 0, 0), 0)
        expectEqual(before.matches(destination), false)
        expectEqual(try journal.restore(id, trashRoot: trash), original)
        expectEqual(try String(contentsOf: original, encoding: .utf8), "same content")
    }

    func testRestoreRefusesReplacedTrashIdentity() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        // Keep the old inode alive, so a replacement cannot accidentally reuse it.
        try FS.fm.moveItem(at: destination, to: trash.appendingPathComponent("held-original"))
        try Data("same content".utf8).write(to: destination)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(try journal.listing().entries.first?.status, .moved)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
    }

    func testRestoreRefusesSymlinkAndChangedMode() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        let before = try FileSnapshot.read(destination)
        try FS.fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: destination.path)
        expectThrows(try journal.restore(id, trashRoot: trash))
        try FS.fm.setAttributes([.posixPermissions: Int(before.mode & 0o777)], ofItemAtPath: destination.path)
        let held = trash.appendingPathComponent("held-original")
        try FS.fm.moveItem(at: destination, to: held)
        try FS.fm.createSymbolicLink(at: destination, withDestinationURL: held)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
    }

    func testCorruptedJournalIsReportedAndRetained() throws {
        let directory = root.appendingPathComponent("journal")
        try FS.fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let corrupt = directory.appendingPathComponent(UUID().uuidString + ".json")
        try Data("corrupted".utf8).write(to: corrupt)
        let journal = OperationJournal(directory: directory)
        expectEqual(try journal.listing().unreadableCount, 1)
        expectEqual(try String(contentsOf: corrupt, encoding: .utf8), "corrupted")
    }

    func testJournalFailureBlocksMoveBeforeItStarts() throws {
        let notifications = InvocationCounter()
        let token = NotificationCenter.default.addObserver(forName: TrashService.didMoveItemsNotification, object: nil, queue: nil) { _ in notifications.increment() }
        defer { NotificationCenter.default.removeObserver(token) }

        let original = try fixtureFile("data/file")
        let badDirectory = try fixtureFile("journal-is-file")
        let journal = OperationJournal(directory: badDirectory)
        var called = false
        let result = TrashService.moveToTrash([CleanItem(url: original, size: 12)], journal: journal, move: { _ in
            called = true; return nil
        })
        expectEqual(called, false)
        expectEqual(result.trashed.count, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(FS.fm.fileExists(atPath: original.path), true)
        expectEqual(notifications.value, 0)
    }

    func testExecutorMovesParentOnlyOnceAndRecordsDestination() throws {
        let notifications = InvocationCounter()
        let token = NotificationCenter.default.addObserver(forName: TrashService.didMoveItemsNotification, object: nil, queue: nil) { note in
            // The health watch tells a cache cleanup from any other move by these places.
            if (note.userInfo?[TrashService.movedItemsKey] as? [URL])?.isEmpty == false { notifications.increment() }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let child = try fixtureFile("data/file")
        let parent = child.deletingLastPathComponent()
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        var moves = 0
        let result = TrashService.moveToTrash([CleanItem(url: child, size: 12), CleanItem(url: parent, size: 12)], journal: journal, trashRoot: trash, move: { url in
            guard url.path.hasPrefix(self.root.path + "/") else { throw JournalError(text: "fixture boundary") }
            moves += 1
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FS.fm.moveItem(at: url, to: destination)
            return destination
        })
        expectEqual(moves, 1)
        expectEqual(result.trashed, [parent])
        expectEqual(try journal.listing().entries.first?.canRestore, true)
        expectEqual(notifications.value, 1)
    }

    func testChangedReviewedFileNeverReachesMover() throws {
        let original = try fixtureFile("file")
        let item = CleanItem(url: original, size: 12)
        try Data("new content".utf8).write(to: original, options: .atomic)
        var moved = false
        let result = TrashService.moveToTrash([item], journal: OperationJournal(directory: root.appendingPathComponent("journal")), move: { _ in moved = true; return nil })
        expectEqual(moved, false)
        expectEqual(result.failed.count, 1)
    }

    func testMixedMoveResultsAreJournaledIndependently() throws {
        let notifications = InvocationCounter()
        let token = NotificationCenter.default.addObserver(forName: TrashService.didMoveItemsNotification, object: nil, queue: nil) { _ in notifications.increment() }
        defer { NotificationCenter.default.removeObserver(token) }

        let good = try fixtureFile("data/good.txt")
        let bad = try fixtureFile("data/bad.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let result = TrashService.moveToTrash([CleanItem(url: good, size: 12), CleanItem(url: bad, size: 12)], journal: journal, trashRoot: trash, move: { url in
            if url == bad { throw CocoaError(.fileWriteUnknown) }
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FS.fm.moveItem(at: url, to: destination)
            return destination
        })
        expectEqual(result.trashed, [good])
        expectEqual(result.failed.map(\.url), [bad])
        expectEqual(result.freed, 12)
        let entries = try journal.listing().entries
        expectEqual(entries.count, 2)
        expectEqual(Set(entries.map(\.batchID)).count, 1)
        expectEqual(entries.first { $0.originalURL == good }?.status, .moved)
        expectEqual(entries.first { $0.originalURL == bad }?.status, .failed)
        expectEqual(FS.fm.fileExists(atPath: bad.path), true)
        let moved = entries.first { $0.originalURL == good }!
        expectEqual(try journal.restore(moved.id, trashRoot: trash), good)
        expectEqual(notifications.value, 1)
    }

    func testPostMoveJournalFailureIsWarningNotFalseMoveFailure() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let history = root.appendingPathComponent("journal")
        let retainedHistory = root.appendingPathComponent("retained-journal")
        let journal = OperationJournal(directory: history)
        let result = TrashService.moveToTrash([CleanItem(url: original, size: 12)], journal: journal, trashRoot: trash, move: { url in
            try FS.fm.moveItem(at: history, to: retainedHistory)
            try Data("synthetic journal write failure".utf8).write(to: history)
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FS.fm.moveItem(at: url, to: destination)
            return destination
        })
        expectEqual(result.trashed, [original])
        expectEqual(result.failed.count, 0)
        expectEqual(result.warnings.count, 1)
        expectEqual(result.freed, 12)
        expectEqual(try OperationJournal(directory: retainedHistory).listing().entries.first?.status, .planned)
        expectEqual(FS.fm.fileExists(atPath: trash.appendingPathComponent("file.txt").path), true)
    }

    func testNewExclusionAtExecutionPreventsMoveAndRecordsFailure() throws {
        let original = try fixtureFile("data/file.txt")
        let item = CleanItem(url: original, size: 12)
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        var calls = 0
        let result = TrashService.moveToTrash([item], before: { _ in
            var arguments = previous
            arguments[ExclusionPolicy.defaultsKey] = [original.path]
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }, journal: journal, move: { _ in calls += 1; return nil })
        expectEqual(calls, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(result.trashed.count, 0)
        expectEqual(try journal.listing().entries.first?.status, .failed)
        expectEqual(FS.fm.fileExists(atPath: original.path), true)
    }

    func testMissingSourceNeverReachesMoverOrSuccessJournal() throws {
        let original = try fixtureFile("data/file.txt")
        let item = CleanItem(url: original, size: 12)
        try FS.fm.removeItem(at: original)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        var calls = 0
        let result = TrashService.moveToTrash([item], journal: journal, move: { _ in calls += 1; return nil })
        expectEqual(calls, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(result.freed, 0)
        expectEqual(try journal.listing().entries.isEmpty, true)
    }

    func testRestoreRefusesMissingOriginalParentWithoutInventingSuccess() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        try FS.fm.removeItem(at: original.deletingLastPathComponent())
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(try journal.listing().entries.first?.status, .moved)
        expectEqual(FS.fm.fileExists(atPath: destination.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
    }

    func testInPlaceContentChangeIsRejectedWithoutReplacingIdentity() throws {
        let original = try fixtureFile("data/file.txt", content: "original bytes")
        let item = CleanItem(url: original, size: 14)
        let handle = try FileHandle(forWritingTo: original)
        try handle.write(contentsOf: Data("modified bytes".utf8))
        try handle.close()
        expectEqual(try FileSnapshot.read(original).identityKey, item.snapshot?.identityKey)
        var calls = 0
        let result = TrashService.moveToTrash([item], journal: OperationJournal(directory: root.appendingPathComponent("journal")), move: { _ in calls += 1; return nil })
        expectEqual(calls, 0)
        expectEqual(result.trashed.count, 0)
        expectEqual(result.failed.count, 1)
        expectEqual(try String(contentsOf: original, encoding: .utf8), "modified bytes")
    }

    func testNewExclusionAlsoBlocksRestoreWithoutChangingMovedStatus() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let destination = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: destination)
        try journal.moved(id, destination: destination)
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        var arguments = previous
        arguments[ExclusionPolicy.defaultsKey] = [original.path]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(try journal.listing().entries.first?.status, .moved)
        expectEqual(FS.fm.fileExists(atPath: destination.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
    }

    func testRestoreProtectsTheActualConflictDestination() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        _ = try fixtureFile("data/file.txt", content: "keep existing original")
        let conflict = original.deletingLastPathComponent().appendingPathComponent("file (restored 1).txt")
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        var arguments = previous; arguments[ExclusionPolicy.defaultsKey] = [conflict.path]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: moved.path), true)
        expectEqual(FS.fm.fileExists(atPath: conflict.path), false)
        expectEqual(try journal.listing().entries.first?.status, .moved)
        expectEqual(try String(contentsOf: original, encoding: .utf8), "keep existing original")
    }

    func testRestoreHonorsExclusionOnTheTrashSource() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        var arguments = previous; arguments[ExclusionPolicy.defaultsKey] = [moved.path]
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: moved.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
        expectEqual(try journal.listing().entries.first?.status, .moved)
    }

    func testPostRestoreJournalFailureDoesNotHideSuccessfulRestore() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"), writeRecord: { data, url in
            let entry = try JSONDecoder().decode(JournalEntry.self, from: data)
            if entry.status == .restored { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        })
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        let result = try journal.restoreResult(id, trashRoot: trash)
        expectEqual(result.destination, original)
        expectEqual(result.warning?.contains("اترجع فعلًا"), true)
        expectEqual(result.message.contains(original.path), true)
        expectEqual(try String(contentsOf: original, encoding: .utf8), "same content")
        expectEqual(FS.fm.fileExists(atPath: moved.path), false)
        expectEqual(try journal.listing().entries.first?.status, .restoring)
        expectEqual(try journal.listing().entries.first?.canRestore, false)
    }

    func testRestoreRechecksTheParentAfterTheJournalCheckpoint() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let parent = original.deletingLastPathComponent()
        let held = root.appendingPathComponent("held-parent")
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"), writeRecord: { data, url in
            try data.write(to: url, options: .atomic)
            if try JSONDecoder().decode(JournalEntry.self, from: data).status == .restoring {
                try FS.fm.moveItem(at: parent, to: held)
                try FS.fm.createDirectory(at: parent, withIntermediateDirectories: true)
            }
        })
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: moved.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
        expectEqual(try journal.listing().entries.first?.status, .moved)
    }

    func testRestoreRechecksExclusionsAfterTheJournalCheckpoint() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let previous = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"), writeRecord: { data, url in
            try data.write(to: url, options: .atomic)
            if try JSONDecoder().decode(JournalEntry.self, from: data).status == .restoring {
                var arguments = previous; arguments[ExclusionPolicy.defaultsKey] = [original.path]
                UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            }
        })
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: moved.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
        expectEqual(try journal.listing().entries.first?.status, .moved)
    }

    func testFailedRestoreCheckpointPreventsTheFilesystemMove() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"), writeRecord: { data, url in
            if try JSONDecoder().decode(JournalEntry.self, from: data).status == .restoring {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .atomic)
        })
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(FS.fm.fileExists(atPath: moved.path), true)
        expectEqual(FS.fm.fileExists(atPath: original.path), false)
        expectEqual(try journal.listing().entries.first?.status, .moved)
    }

    func testRestoreNeverOverwritesALateConflict() throws {
        let original = try fixtureFile("data/file.txt")
        let trash = root.appendingPathComponent("fixture-trash")
        try FS.fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"), writeRecord: { data, url in
            try data.write(to: url, options: .atomic)
            if try JSONDecoder().decode(JournalEntry.self, from: data).status == .restoring {
                try Data("late conflicting file".utf8).write(to: original)
            }
        })
        let id = try journal.plan(CleanItem(url: original, size: 12), batchID: UUID())
        let moved = trash.appendingPathComponent("file.txt")
        try FS.fm.moveItem(at: original, to: moved)
        try journal.moved(id, destination: moved)
        expectThrows(try journal.restore(id, trashRoot: trash))
        expectEqual(try String(contentsOf: original, encoding: .utf8), "late conflicting file")
        expectEqual(try String(contentsOf: moved, encoding: .utf8), "same content")
        expectEqual(try journal.listing().entries.first?.status, .moved)
    }

    func testNormalizationPreservesAliasAndComponentBoundaries() throws {
        let child = try fixtureFile("data/folder/child.txt")
        let adjacent = try fixtureFile("data/folder-adjacent/keep.txt")
        let folder = child.deletingLastPathComponent()
        let alias = root.appendingPathComponent("alias")
        try FS.fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        let aliasedChild = alias.appendingPathComponent("child.txt")
        let input = [CleanItem(url: child, size: 12), CleanItem(url: alias, size: 12),
                     CleanItem(url: aliasedChild, size: 12), CleanItem(url: adjacent, size: 12)]
        let result = FileActionValidator.normalized(input)
        expectEqual(Set(result.map(\.url)), Set([alias, adjacent]))
        expectEqual(result.count, 2)
        expectEqual(FileActionValidator.normalized([input[0], input[0]]).count, 1)
        // A lexically shorter child alias must not introduce a new choice of selected parent.
        // Preserve the old ordering contract; identity/duplicate checks still use the full input.
        let longerParent = CleanItem(url: folder, size: 12)
        var reference: [CleanItem] = []
        for item in [input[2], longerParent].sorted(by: { $0.url.path.count < $1.url.path.count }) {
            if !reference.contains(where: { FileActionValidator.covers($0.url, item.url) }) { reference.append(item) }
        }
        expectEqual(FileActionValidator.normalized([input[2], longerParent]).map(\.url), reference.map(\.url))
    }

    func testDiagnosisRoutesUserGoalsAndKeepsUnsupportedRequestsHonest() {
        expectEqual(DiagnosisEngine.inferGoal("المساحة بتخلص"), .storage)
        expectEqual(DiagnosisEngine.inferGoal("الماك بطيء"), .slowdown)
        expectEqual(DiagnosisEngine.inferGoal("برامج بتفتح لوحدها"), .startup)
        expectEqual(DiagnosisEngine.inferGoal("عايز اشيل تطبيق"), .applications)
        expectEqual(DiagnosisEngine.inferGoal("عندي فيروس"), .unsupported)
        let evidence = DiagnosticEvidence(diskTotal: 1000, diskFree: 500, cleanupState: .notScanned, cleanupBytes: 0, scannedAt: nil)
        let slow = DiagnosisEngine.plan(goal: .slowdown, evidence: evidence)
        expectEqual(slow.steps.first?.action, .monitor)
        expectEqual(slow.steps.contains { $0.action == .cleanup }, false)
        let unknown = DiagnosisEngine.plan(goal: .unsupported, evidence: evidence)
        expectEqual(unknown.steps.contains { $0.action == .cleanup }, false)
        expectEqual(unknown.limitations.isEmpty, false)
    }

    func testDiagnosisDoesNotTrustPartialOrStaleMeasurements() {
        let now = Date()
        let partial = DiagnosisEngine.plan(goal: .storage, evidence: .init(diskTotal: 0, diskFree: 0, cleanupState: .partial, cleanupBytes: 999, scannedAt: now))
        expectEqual(partial.facts.count, 0)
        expectEqual(partial.limitations.count, 2)
        let stale = DiagnosisEngine.plan(goal: .general, evidence: .init(diskTotal: 1000, diskFree: 500, cleanupState: .completed, cleanupBytes: 999, scannedAt: now.addingTimeInterval(-3600)), now: now)
        expectEqual(stale.facts.count, 1)
        expectEqual(stale.limitations.count, 1)
    }

    func testRealTrashRoundTripForOwnedFixtureOnly() throws {
        let original = try fixtureFile("owned-trash-roundtrip-" + root.lastPathComponent + ".txt")
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        // Register this owned path in the captured evidence log before the OS move.
        print("OWNED_REAL_TRASH_SOURCE " + original.path)
        fflush(stdout)
        let result = TrashService.moveToTrash([CleanItem(url: original, size: 12)], journal: journal)
        let entries = try journal.listing().entries
        // Never enumerate or delete arbitrary Trash contents, including if this check fails.
        defer {
            if !FS.fm.fileExists(atPath: original.path), let destination = entries.first?.trashURL {
                try? FS.fm.moveItem(at: destination, to: original)
            }
        }
        guard result.trashed == [original], let entry = entries.first, entry.canRestore else {
            throw JournalError(text: "Real Trash round trip unavailable: " + result.failed.map(\.reason).joined(separator: "; "))
        }
        let restored = try journal.restore(entry.id)
        expectEqual(restored, original)
        expectEqual(try String(contentsOf: restored, encoding: .utf8), "same content")
        expectEqual(try journal.listing().entries.first?.status, .restored)
    }

}

var failures = 0
func expectNil<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    if value != nil { failures += 1; print("FAIL \(file):\(line) expected nil \(message)") }
}
func expectNotNil<T>(_ value: T?, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    if value == nil { failures += 1; print("FAIL \(file):\(line) expected non-nil \(message)") }
}
func expectEqual<T: Equatable>(_ value: T, _ expected: T, file: StaticString = #filePath, line: UInt = #line) {
    if value != expected { failures += 1; print("FAIL \(file):\(line) expected \(expected), got \(value)") }
}
func expectThrows<T>(_ expression: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line) {
    do { _ = try expression(); failures += 1; print("FAIL \(file):\(line) expected read error") } catch { }
}

let checks = SafetyChecks()
var cases: [(String, () throws -> Void)] = [
    ("Scan coverage counts beyond the sample cap and decodes older reports", checks.testCoverageSurvivesSampleCapAndOlderReports),
    ("Adobe media cache counts only known regular files", checks.testPremiereCacheMeasuresOnlyKnownRegularFiles),
    ("Adobe media cache handles missing, excluded and bounded scans", checks.testPremiereCacheBoundariesAndCancellation),
    ("Apple app bundles and bundle contents", checks.testAppleBundlesProtectedInHomeAndInsideBundle),
    ("Apple data allowlist", checks.testAppleDataOnlyAllowsSpecificCacheAndMailDescendants),
    ("Development and backup roots", checks.testEssentialDevelopmentAndBackupRootsProtected),
    ("Exclusion boundaries, aliases and ancestor protection", checks.testExclusionsRespectBoundariesAliasesAndAncestorActions),
    ("Excluded subtree pruning across scanners", checks.testTraversalPrunesExcludedSubtreesAndExplicitRoots),
    ("Launch discovery errors, exclusions and Trash early cancellation", checks.testLaunchDiscoveryReportsMalformedPlistsAndHonorsExclusions),
    ("Space/app cancellation and space read errors", checks.testSpaceScanCancellationAndPermissionReports),
    ("Uninstaller strict names and manual data selection", checks.testUninstallerUsesStrictPatternsAndManualDataSelection),
    ("Repeated ownership errors remain incomplete", checks.testOwnershipRepeatedErrorsStayIncomplete),
    ("Vendor links leave ownership complete unless they leave the roots", checks.testVendorLinksLeaveOwnershipComplete),
    ("Shallow folder alias cannot hide a bundled owner", checks.testShallowDirectoryAliasCannotHideAnOwnerInsideABundle),
    ("Actually walked vendor aliases keep coverage", checks.testDirectoryAliasToAWalkedVendorFolderKeepsOwnershipCoverage),
    ("Shallow alias to unwalked deep target blocks ownership", checks.testShallowDirectoryAliasToAnUnwalkedDeepTargetRemainsBlocking),
    ("Damaged deep app claims its name without blocking other data", checks.testDeepDamagedBundleClaimsItsNameWithoutBlockingUnrelatedData),
    ("Damaged deep app name protects ID-named data", checks.testDeepDamagedBundleNameProtectsIdentifierNamedData),
    ("Wrapped and identifierless apps claim data but cannot be removed", checks.testWrappedAndIdentifierlessAppsClaimDataButCannotBeRemoved),
    ("Only deep vendor gaps leave leftovers available", checks.testOnlyDeepVendorGapsLeaveLeftoversAvailable),
    ("A regular file named .app is not a bundle", checks.testRegularFileNamedAppIsNotABundle),
    ("A wrapped link leaving its bundle stays a gap", checks.testWrappedLinkLeavingItsBundleStaysAGap),
    ("A bundle without Info names the missing file", checks.testBundleWithoutInfoReportsTheMissingFile),
    ("Deep grouped owners protect scan and execution", checks.testDeepGroupedOwnersBlockDataAndExecution),
    ("Application aliases are ownership only", checks.testApplicationAliasesAreOwnershipOnlyAndDeduplicated),
    ("Alias retargeting rechecks ownership", checks.testUnrelatedAliasAllowsDataButRetargetedOwnerBlocksExecution),
    ("Excluded and broken aliases remain gaps", checks.testExcludedAliasTargetAndBrokenAliasesRemainGaps),
    ("Ownership traversal limits and cancellation", checks.testOwnershipTraversalLimitsAndCancellationAreExplicit),
    ("Breadth-first inventory preserves root coverage under budget", checks.testOwnershipBudgetDoesNotStarveRootApplications),
    ("Bounded coverage reasons explain hidden leftovers", checks.testOwnershipGapSamplesAreBoundedAndExplained),
    ("Duplicate bundle owners and name collision protection", checks.testUninstallerProtectsDuplicateIDsAndCollidingNames),
    ("Display names cannot claim another bundle ID", checks.testDisplayNamesCannotClaimAnotherApplicationsIdentifier),
    ("Ownership is rechecked after pre-move hooks", checks.testOwnershipIsRecheckedAfterTheBeforeHook),
    ("Uninstaller stale metadata and symlink rejection", checks.testUninstallerRejectsChangedMetadataAndSymlinkCandidates),
    ("Incomplete ownership inventory protects data", checks.testIncompleteOwnershipInventoryDoesNotOfferData),
    ("Excluded apps remain possible data owners", checks.testExcludedApplicationDoesNotBecomeAnInvisibleDataOwner),
    ("Execution rechecks ownership and moves app last", checks.testExecutionRechecksNewOwnersAndKeepsAppUntilDataMoved),
    ("Parent selection preserves uninstall constraints", checks.testParentSelectionCannotHideUninstallOwnershipConstraints),
    ("Legacy cached item compatibility", checks.testOldCachedCleanItemsDecodeWithoutUninstallProof),
    ("Lower CPU cannot hide worsening memory/thermal evidence", checks.testLowerCPUDoesNotHideWorsePressureOrHeat),
    ("Missing pressure remains unknown in comparisons", checks.testComparisonKeepsMissingMemoryPressureUnknown),
    ("Thermal advice validates values and freshness", checks.testThermalAdviceNeedsValidFreshEvidence),
    ("Time-weighted CPU and invalid timeline rejection", checks.testCPUWeightsIntervalsAndRejectsInvalidTimeline),
    ("Process coverage, name safety and partial visibility", checks.testProcessRankingRequiresCoverageAndExplainsPartialVisibility),
    ("Sustained CPU versus spikes and unknown memory pressure", checks.testSustainedLoadIsNotInferredFromOneSpikeOrRAMSize),
    ("Explicit pressure transitions, expiry and ordering", checks.testPressureEventsAreExplicitAndExpireWithoutInventingNormal),
    ("Stale/future pressure cannot drive advice", checks.testStaleAndFuturePressureDoesNotDriveAdvice),
    ("PID reuse, CPU counter resets and impossible deltas", checks.testProcessIntervalsRejectPIDReuseResetsAndImpossibleDeltas),
    ("Swap growth semantics and missing data", checks.testSwapGrowthIsAByteDifferenceAndMissingEndpointsStayUnknown),
    ("Long capture coverage and comparison window matching", checks.testLongerCaptureCoverageAndMatchedComparisonDurations),
    ("Performance comparison validity and freshness", checks.testPerformanceEvidenceRejectsIncompleteStaleAndReversedComparisons),
    ("Live sampler availability and warm-up", checks.testLivePerformanceSamplerStartsWithoutInventingCPU),
    ("System and home path boundaries", checks.testSystemAndHomePrefixBoundaries),
    ("Running application protection", checks.testRunningApplicationAndAncestorProtected),
    ("Hash read failures", checks.testHashReadErrorNeverProducesPartialDigest),
    ("SHA-256 and partial digest", checks.testHashAndLimit),
    ("Streaming hash crosses chunk boundaries", checks.testStreamingHashCrossesChunkBoundaries),
    ("Duplicate roots and symbolic links", checks.testDuplicateRootsAndSymlinksDoNotCreateExtraCopies),
    ("Junk never offers user-owned data", checks.testJunkNeverOffersUserOwnedData),
    ("Critical files can never move", checks.testCriticalFilesCanNeverMove),
    ("Missing versus empty directories", checks.testMissingAndEmptyDirectoriesHaveDifferentReports),
    ("Actual permission-denied directory", checks.testPermissionDeniedIsNotAnEmptySuccess),
    ("Manual-only installer selection", checks.testInstallerFilesAreNeverRecommended),
    ("Cancellation inside hash reads", checks.testCancellationStopsHashReads),
    ("Cancelled traversal and root symlinks", checks.testCancelledTraversalDoesNoWorkAndSymlinksAreNotFollowed),
    ("Overlapping and explicit hidden roots", checks.testLargeScanDeduplicatesOverlapAndHonorsExplicitHiddenRoot),
    ("Bounded and deduplicated issue samples", checks.testIssueSamplesAreBoundedAndErrorsAreDeduplicated),
    ("Replaced file identity rejection", checks.testReplacedFileIsRejectedEvenAtSamePath),
    ("Symlink replacement rejection", checks.testSymlinkReplacementIsRejected),
    ("Execution-time duplicate survivor content", checks.testDuplicateSurvivorIsVerifiedAtExecution),
    ("All-duplicate selection blocked in executor", checks.testSelectingAllDuplicatesIsBlockedByExecutor),
    ("Hard links are one file identity", checks.testHardLinksAreNotSoldAsSeparateCopies),
    ("Parent selection preserves duplicate constraints", checks.testOverlappingPlanDoesNotHideDuplicateConstraint),
    ("History observes current location without rewriting history", checks.testHistoryPresenceKeepsHistoricalOutcome),
    ("Persistent restore and conflict preservation", checks.testJournalPersistsAndRestoresWithoutOverwriting),
    ("Changed Trash item and unexpected root rejection", checks.testChangedTrashAndUnexpectedRootsCannotBeRestored),
    ("Trash change time update does not block restore", checks.testTrashChangeTimeUpdateDoesNotBlockRestore),
    ("Restore rejects a replaced Trash identity", checks.testRestoreRefusesReplacedTrashIdentity),
    ("Restore rejects mode changes and symlink substitution", checks.testRestoreRefusesSymlinkAndChangedMode),
    ("Corrupt history retained and reported", checks.testCorruptedJournalIsReportedAndRetained),
    ("Journal failure blocks move", checks.testJournalFailureBlocksMoveBeforeItStarts),
    ("One move per parent and recorded destination", checks.testExecutorMovesParentOnlyOnceAndRecordsDestination),
    ("Stale file never reaches mover", checks.testChangedReviewedFileNeverReachesMover),
    ("Mixed batch move/failure journal and restore", checks.testMixedMoveResultsAreJournaledIndependently),
    ("Post-move history failure stays a warning", checks.testPostMoveJournalFailureIsWarningNotFalseMoveFailure),
    ("Execution-time exclusion refuses move and records failure", checks.testNewExclusionAtExecutionPreventsMoveAndRecordsFailure),
    ("Missing source is never a successful move", checks.testMissingSourceNeverReachesMoverOrSuccessJournal),
    ("Missing restore parent does not invent success", checks.testRestoreRefusesMissingOriginalParentWithoutInventingSuccess),
    ("In-place content edit never reaches mover", checks.testInPlaceContentChangeIsRejectedWithoutReplacingIdentity),
    ("New exclusion also blocks restore", checks.testNewExclusionAlsoBlocksRestoreWithoutChangingMovedStatus),
    ("Restore checks the conflict destination exclusion", checks.testRestoreProtectsTheActualConflictDestination),
    ("Restore honors Trash-source exclusion", checks.testRestoreHonorsExclusionOnTheTrashSource),
    ("Post-restore journal failure preserves real success", checks.testPostRestoreJournalFailureDoesNotHideSuccessfulRestore),
    ("Restore rechecks parent after journal checkpoint", checks.testRestoreRechecksTheParentAfterTheJournalCheckpoint),
    ("Restore rechecks exclusions after journal checkpoint", checks.testRestoreRechecksExclusionsAfterTheJournalCheckpoint),
    ("Failed restore checkpoint prevents move", checks.testFailedRestoreCheckpointPreventsTheFilesystemMove),
    ("Restore preserves a late conflicting file", checks.testRestoreNeverOverwritesALateConflict),
    ("Selection normalization preserves aliases and path boundaries", checks.testNormalizationPreservesAliasAndComponentBoundaries),
    ("Goal routing and unsupported diagnostic requests", checks.testDiagnosisRoutesUserGoalsAndKeepsUnsupportedRequestsHonest),
    ("Partial and stale evidence limits", checks.testDiagnosisDoesNotTrustPartialOrStaleMeasurements),
]
if ProcessInfo.processInfo.environment["SWEEPLY_TEST_PRESERVE_PERMISSIONS"] == "1" {
    let permissionCases: Set<String> = [
        "Space/app cancellation and space read errors",
        "Incomplete ownership inventory protects data",
        "Actual permission-denied directory",
        "Restore rejects mode changes and symlink substitution",
    ]
    cases.removeAll { name, _ in
        if permissionCases.contains(name) { print("SKIP Permission-changing fixture: \(name)"); return true }
        return false
    }
}
if ProcessInfo.processInfo.environment["SWEEPLY_TEST_REAL_TRASH"] == "1" {
    cases.append(("Real macOS Trash round trip (owned fixture only)", checks.testRealTrashRoundTripForOwnedFixtureOnly))
}
for (name, run) in cases {
    let previous = failures
    do {
        try checks.setUpWithError()
        defer { try? checks.tearDownWithError() }
        try run()
    } catch { failures += 1; print("FAIL \(name): \(error)") }
    if failures == previous { print("PASS \(name)") }
}

final class InvocationCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@MainActor
func testCoordinator() async {
    let counter = InvocationCounter()
    let gate = DispatchSemaphore(value: 0)
    let job = ScanCoordinator<Int>()
    let first = Task { @MainActor in
        await job.run { context in
            counter.increment(); context.visit()
            _ = gate.wait(timeout: .now() + 5)
            return 42
        }
    }
    while !job.isRunning { await Task.yield() }
    var joined = false
    let second = Task { @MainActor in
        joined = true
        return await job.run { _ in counter.increment(); return 99 }
    }
    while !joined { await Task.yield() }
    gate.signal()
    expectEqual(await first.value.value, 42)
    expectEqual(await second.value.value, 42)
    expectEqual(counter.value, 1)
    expectEqual(job.isRunning, false)
    expectEqual(job.report?.outcome, .completed)
    print("PASS Shared concurrent callers use one worker")

    let work = Task { @MainActor in
        await job.run { context in
            while !context.isCancelled {
                context.visit()
                Thread.sleep(forTimeInterval: 0.001)
            }
            return 7
        }
    }
    while !job.isRunning { await Task.yield() }
    job.cancel()
    expectEqual(job.isCancelling, true)
    let cancelled = await work.value
    expectEqual(cancelled.outcome, .cancelled)
    expectEqual(job.report?.outcome, .cancelled)
    expectEqual(job.isRunning, false)
    print("PASS Cancellation reaches the worker and is published")
    let restarted = await job.run { _ in 8 }
    expectEqual(restarted.value, 8)
    expectEqual(restarted.outcome, .completed)
    expectEqual(job.isCancelling, false)
    print("PASS A cancelled job can restart cleanly")
}
// Deliberately block only the test's actor to exercise a queued publication.
// Keep blocking primitives in this synchronous helper, not an async function.
func finishWorkerBeforePublication(_ gate: DispatchSemaphore, returned: DispatchSemaphore) -> DispatchTimeoutResult {
    gate.signal()
    let result = returned.wait(timeout: .now() + 5)
    Thread.sleep(forTimeInterval: 0.05)
    return result
}

@MainActor
func testCancellationBeforePublication() async throws {
    let previousFailures = failures
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".late-cancel-cache-" + UUID().uuidString)
    defer { try? FS.fm.removeItem(at: directory) }
    let cache = ScanCache(directory: directory)
    let policy = ExclusionPolicy(urls: [])
    try await cache.save(ScanReport(value: 55, context: ScanContext()), key: .junk,
                         configuration: "late-cancel", exclusions: policy)
    let gate = DispatchSemaphore(value: 0)
    let returned = DispatchSemaphore(value: 0)
    let job = ScanCoordinator<Int>()
    let work = Task { @MainActor in
        await job.run { context in
            _ = gate.wait(timeout: .now() + 5)
            context.visit()
            returned.signal()
            return 73
        }
    }
    while !job.isRunning { await Task.yield() }
    var joined = false
    let observer = Task { @MainActor in
        joined = true
        return await job.run { _ in -1 }
    }
    while !joined { await Task.yield() }
    // Hold only the test's main actor while the worker finishes. This reproduces a
    // cancel action handled before the queued completion is published to the UI.
    expectEqual(finishWorkerBeforePublication(gate, returned: returned), .success)
    job.cancel()
    expectEqual(job.isCancelling, true)
    let result = await work.value
    expectEqual(result.outcome, .cancelled)
    let observed = await observer.value
    expectEqual(observed.outcome, .cancelled)
    expectEqual(job.report?.outcome, .cancelled)
    try await cache.save(observed, key: .junk, configuration: "late-cancel", exclusions: policy)
    expectEqual(try await cache.load(Int.self, key: .junk, configuration: "late-cancel", exclusions: policy)?.value, 55)
    let next = await job.run { _ in 84 }
    expectEqual(next.outcome, .completed)
    expectEqual(next.value, 84)
    expectEqual(job.report?.value, 84)
    if failures == previousFailures { print("PASS Cancellation accepted before publication reaches all consumers and restarts cleanly") }
}
try await testCancellationBeforePublication()

@MainActor
func testScanPersistence() async throws {
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".cache-check-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let cache = ScanCache(directory: directory)
    let empty = ExclusionPolicy(urls: [])
    expectNil(try await cache.load([CleanGroup].self, key: .junk, configuration: "test", exclusions: empty))
    let item = CleanItem(url: directory.appendingPathComponent("fixture"), size: 20, recommended: false,
                         duplicateProof: .init(digest: "fixture-digest", peers: [directory.appendingPathComponent("peer")]))
    let context = ScanContext(); context.visit()
    context.record(directory, error: CocoaError(.fileReadNoPermission))
    let report = ScanReport(value: [CleanGroup(title: "Fixture", subtitle: "Test", symbol: "folder", items: [item])], context: context)
    try await cache.save(report, key: .junk, configuration: "test", exclusions: empty)
    let restored = try await ScanCache(directory: directory).load([CleanGroup].self, key: .junk, configuration: "test", exclusions: empty)
    expectEqual(restored?.value.first?.items.first?.id, item.id)
    expectEqual(restored?.value.first?.items.first?.duplicateProof, item.duplicateProof)
    expectEqual(restored?.outcome, .partial)
    expectEqual(restored?.progress.issueCount, 1)
    expectEqual(restored?.finishedAt, report.finishedAt)
    expectNil(try await cache.load([CleanGroup].self, key: .junk, configuration: "different", exclusions: empty))
    expectNil(try await cache.load([CleanGroup].self, key: .junk, configuration: "test", exclusions: ExclusionPolicy(urls: [directory])))
    print("PASS Persistent scan round trip preserves identities, errors, dates and scope")
    let cancelled = ScanContext(); cancelled.cancel()
    try await cache.save(ScanReport(value: [CleanGroup](), context: cancelled), key: .junk, configuration: "test", exclusions: empty)
    expectEqual(try await cache.load([CleanGroup].self, key: .junk, configuration: "test", exclusions: empty)?.value.count, 1)
    print("PASS Cancelled scans never overwrite the last saved result")
    let job = ScanCoordinator<[CleanGroup]>()
    job.restore(report)
    expectEqual(job.isRestored, true)
    expectEqual(job.report?.outcome, .partial)
    job.reset(); expectEqual(job.isRestored, false)
    _ = await job.run { _ in [] }
    expectEqual(job.isRestored, false)
    print("PASS Restored coordinator state resets before a new live scan")
    let url = directory.appendingPathComponent("junk.json")
    try Data("broken-json".utf8).write(to: url)
    do { _ = try await cache.load([CleanGroup].self, key: .junk, configuration: "test", exclusions: empty); failures += 1 }
    catch { expectEqual(try Data(contentsOf: url), Data("broken-json".utf8)) }
    print("PASS Corrupt cache is reported and retained")
    try Data().write(to: directory.appendingPathComponent("not-a-directory"))
    let blocked = ScanCache(directory: directory.appendingPathComponent("not-a-directory"))
    do { try await blocked.save(report, key: .junk, configuration: "test", exclusions: empty); failures += 1 }
    catch { /* reported; caller retains the live report */ }
    print("PASS Cache write errors are surfaced")
}
try await testScanPersistence()

func testDuplicateSnapshotBudgetPreservesThePreviousReport() async throws {
    let previousFailures = failures
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".duplicate-budget-" + UUID().uuidString)
    defer { try? FS.fm.removeItem(at: directory) }
    let cache = ScanCache(directory: directory)
    let policy = ExclusionPolicy(urls: [])
    let small = ScanReport(value: [CleanGroup](), context: ScanContext(exclusions: policy))
    try await cache.save(small, key: .duplicates, configuration: "budget", exclusions: policy)
    let saved = try Data(contentsOf: directory.appendingPathComponent("duplicates.json"))
    let peers = (0..<250).map { URL(fileURLWithPath: "/owned-budget/" + String(repeating: "p", count: 450) + "/copy-\($0)") }
    let items = peers.map { CleanItem(url: $0, size: 1, captureIdentity: false, duplicateProof: .init(digest: "fixture", peers: peers)) }
    let context = ScanContext(exclusions: policy)
    let large = ScanReport(value: [CleanGroup(title: "large", subtitle: "fixture", symbol: "doc", items: items)], context: context)
    do {
        try await cache.save(large, key: .duplicates, configuration: "budget", exclusions: policy)
        failures += 1; print("FAIL Oversized duplicate snapshot should be refused")
    } catch { expectEqual((error as NSError).code, NSFileWriteOutOfSpaceError) }
    expectEqual(try Data(contentsOf: directory.appendingPathComponent("duplicates.json")), saved)
    context.cancel()
    try await cache.save(ScanReport(value: large.value, context: context), key: .duplicates, configuration: "budget", exclusions: policy)
    expectEqual(try Data(contentsOf: directory.appendingPathComponent("duplicates.json")), saved)
    let boundedPeers = Array(peers.prefix(2))
    let boundedItems = boundedPeers.map { CleanItem(url: $0, size: 1, captureIdentity: false,
        duplicateProof: .init(digest: "fixture", peers: boundedPeers)) }
    let bounded = ScanReport(value: [CleanGroup(title: "small", subtitle: "fixture", symbol: "doc", items: boundedItems)], context: ScanContext(exclusions: policy))
    try await cache.save(bounded, key: .duplicates, configuration: "budget", exclusions: policy)
    let loaded = try await cache.load([CleanGroup].self, key: .duplicates, configuration: "budget", exclusions: policy)
    expectEqual(loaded?.value.first?.items.first?.duplicateProof, boundedItems.first?.duplicateProof)
    if failures == previousFailures { print("PASS Duplicate snapshot budget preserves old data, cancellation and complete proofs") }
}
try await testDuplicateSnapshotBudgetPreservesThePreviousReport()
@MainActor
func testPerformanceCaptureCancellation() async {
    let capture = PerformanceCapture()
    capture.start()
    capture.start() // A second caller joins, never starts overlapping work.
    while capture.sampleCount == 0 { await Task.yield() }
    expectEqual(capture.running, true)
    capture.cancel()
    expectEqual(capture.running, false)
    expectEqual(capture.cancelled, true)
    expectNil(capture.report)
    capture.keepBaseline()
    expectNil(capture.baseline)
    capture.start()
    while capture.sampleCount == 0 { await Task.yield() }
    expectEqual(capture.cancelled, false)
    expectEqual(capture.running, true)
    capture.cancel()
    try? await Task.sleep(for: .milliseconds(20))
    expectNil(capture.report)
    print("PASS Capture cancellation discards partial samples and permits restart")
}
@MainActor
func testLivePerformanceMeasurements() async {
    func processCPUTime() -> Double {
        var value = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &value) == 0 else { return .nan }
        return Double(value.tv_sec) + Double(value.tv_nsec) / 1_000_000_000
    }
    let pid = getpid()
    let first = PerformanceProcesses.snapshot().counters.first { $0.pid == pid }
    let clockBefore = processCPUTime()
    var checksum = 0.0
    for index in 1...3_000_000 { checksum += sin(Double(index)) }
    let clockElapsed = processCPUTime() - clockBefore
    let last = PerformanceProcesses.snapshot().counters.first { $0.pid == pid }
    expectEqual(checksum.isFinite, true)
    if let first, let last, clockElapsed > 0.01 {
        let ratio = (last.cpuSeconds - first.cpuSeconds) / clockElapsed
        expectEqual((0.75...1.5).contains(ratio), true)
        print("PASS Live process CPU agrees with the process CPU clock (ratio \(String(format: "%.3f", ratio)))")
    } else { failures += 1; print("FAIL Live own-process counters unavailable") }
    let capture = PerformanceCapture()
    capture.start()
    let deadline = ProcessInfo.processInfo.systemUptime + 22
    while capture.running && ProcessInfo.processInfo.systemUptime < deadline {
        try? await Task.sleep(for: .milliseconds(100))
    }
    expectEqual(capture.running, false)
    expectEqual(capture.sampleCount, 7)
    expectEqual(capture.report?.isSufficient, true)
    capture.keepBaseline()
    expectEqual(capture.baseline?.capturedAt, capture.report?.capturedAt)
    print("PASS Live 12-second actor-based capture completes with valid samples")
}
let livePerformance = ProcessInfo.processInfo.environment["SWEEPLY_TEST_LIVE_PERFORMANCE"] == "1"
if livePerformance { await testLivePerformanceMeasurements() }
await testPerformanceCaptureCancellation()
await testCoordinator()
print("\(cases.count + 11 + (livePerformance ? 2 : 0)) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
