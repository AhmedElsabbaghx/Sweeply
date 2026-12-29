// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation

/// What the junk scan asks the Mac about. Tests replace it with fixed answers.
struct JunkEnvironment: Sendable {
    var use: @Sendable () -> FolderUse
    /// Whether macOS knows an app with this identifier anywhere, including outside the Applications folders.
    var isInstalled: @Sendable (String) -> Bool
    var applicationRoots: [URL]
    var now: @Sendable () -> Date
    /// Looking inside another app's container makes macOS ask the user, unless Sweeply has Full Disk Access.
    var readsContainers: @Sendable () -> Bool

    static var live: JunkEnvironment {
        JunkEnvironment(use: { FolderUse.current() },
                        isInstalled: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil },
                        applicationRoots: ApplicationInventory.defaultRoots, now: { Date() },
                        readsContainers: { DiskAccess.full })
    }
}

/// Turns one known place into a reviewable item: measured, checked against the safety rules, and
/// unticked whenever its size is incomplete or a running program still uses it.
struct JunkCollector {
    let context: ScanContext
    let use: FolderUse

    func item(_ url: URL, detail: String? = nil, recommended: Bool, owner: String? = nil, minimum: Int64 = 1) -> CleanItem? {
        guard !context.isCancelled, !context.exclusions.blocksAction(url), SafetyGuard.canTrash(url) else { return nil }
        let before = context.snapshot.issueCount
        let size = FS.size(of: url, context: context)
        guard size >= max(minimum, 1), !context.isCancelled else { return nil }
        let complete = context.snapshot.issueCount == before
        let program = owner == nil ? nil : use.program(using: url, owner: owner)
        var note = detail
        if !complete { note = AppLanguage.text("الحجم المقاس جزئي — راجع صلاحيات القراءة", "Partially measured size — review read permissions") }
        if let program { note = AppLanguage.text("برنامج \(program) شغال دلوقتي؛ اقفله علشان تقدر تنضف الملفات دي", "\(program) is running. Quit it to clean these files") }
        return CleanItem(url: url, size: size, modified: FS.modified(url), detail: note,
                         recommended: complete && program == nil && recommended, cacheOwner: owner)
    }

    /// An absent folder is normal: most people have only some of these tools.
    func exists(_ url: URL) -> Bool {
        do { _ = try url.resourceValues(forKeys: [.isDirectoryKey]); return true }
        catch { context.record(url, error: error, optional: true); return false }
    }

    func folders(_ url: URL) -> [URL] {
        FS.children(url, context: context, optional: true).filter {
            let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }
}

/// Caches that apps keep beside their own data, so a look at ~/Library/Caches alone misses them.
/// Most are Chromium's: a folder counts only when its neighbours prove it is a Chromium profile.
enum AppDataCaches {
    static let names: Set<String> = [
        "Cache", "Cache.noindex", "Code Cache", "GPUCache", "GPUPersistentCache", "ShaderCache", "GrShaderCache",
        "GraphiteDawnCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "component_crx_cache",
        "CachedData", "CachedExtensionVSIXs", "CachedProfilesData",
    ]
    static let profileMarkers: Set<String> = [
        "Local Storage", "Session Storage", "Local State", "Preferences", "Cookies", "Network Persistent State", "blob_storage",
    ]
    /// Known caches with a layout of their own.
    static var special: [(path: String, owner: String, recommended: Bool, note: String?)] {
        [
            ("Google/GoogleUpdater/crx_cache", "GoogleUpdater", true, AppLanguage.text("نسخ قديمة من تحديثات Google", "Old copies of Google updates")),
            ("Spotify/PersistentCache", "Spotify", false, AppLanguage.text("فيها الأغاني المحمّلة للسماع من غير إنترنت", "Includes songs downloaded for offline listening")),
        ]
    }

    static func items(support: URL, collector: JunkCollector) -> [CleanItem] {
        // Browsers have their own screen, which checks each profile.
        let browsers = BrowserDefinition.catalog.compactMap { browser -> String? in
            if case .chromium(let root) = browser.layout { return support.appendingPathComponent(root).standardizedFileURL.path }
            return nil
        }
        var items: [CleanItem] = []
        func inspect(_ folder: URL, app: String, depth: Int) {
            guard !collector.context.isCancelled, !browsers.contains(folder.standardizedFileURL.path) else { return }
            guard let content = try? FS.fm.contentsOfDirectory(atPath: folder.path), content.count <= 2_000 else { return }
            let isProfile = !profileMarkers.isDisjoint(with: content)
            for name in content.sorted() where !name.hasPrefix(".") {
                let child = folder.appendingPathComponent(name)
                guard (try? FileSnapshot.read(child))?.isDirectory == true else { continue }
                if isProfile, names.contains(name) {
                    // Several of these folders are simply called "Cache", so the row says whose it is.
                    let place = String(folder.path.dropFirst(support.path.count + 1))
                    if let item = collector.item(child, detail: AppLanguage.text("ملفات \(place) المؤقتة", "Temporary \(place) files"), recommended: true, owner: app, minimum: 100_000) { items.append(item) }
                } else if depth < 3 || (depth < 5 && ["Default", "Partitions"].contains(folder.lastPathComponent)) {
                    inspect(child, app: app, depth: depth + 1)
                }
            }
        }
        for app in collector.folders(support) where !app.lastPathComponent.lowercased().hasPrefix("com.apple.") {
            inspect(app, app: app.lastPathComponent, depth: 1)
        }
        for known in special {
            let url = support.appendingPathComponent(known.path)
            guard collector.exists(url) else { continue }
            if let item = collector.item(url, detail: known.note, recommended: known.recommended, owner: known.owner) { items.append(item) }
        }
        return items
    }
}

/// Sandboxed apps keep their caches inside their own container.
enum ContainerCaches {
    static func items(library: URL, collector: JunkCollector) -> [CleanItem] {
        var items: [CleanItem] = []
        for container in collector.folders(library.appendingPathComponent("Containers")) where !container.lastPathComponent.lowercased().contains("com.apple.") {
            let id = container.lastPathComponent
            // The Caches folder itself stays: a sandboxed app may expect to find it.
            for url in FS.children(container.appendingPathComponent("Data/Library/Caches"), context: collector.context, optional: true) {
                guard !collector.context.isCancelled else { return items }
                if let item = collector.item(url, detail: id, recommended: true, owner: id, minimum: 1_000_000) { items.append(item) }
            }
        }
        return items
    }
}

/// Files Xcode copies or builds and can make again.
enum XcodeJunk {
    static let supportFolders = ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport", "macOS DeviceSupport"]

    /// Each device leaves one folder per system version. The latest stays unticked, since Xcode copies it again on the next connection.
    static func deviceSupport(library: URL, collector: JunkCollector) -> [CleanItem] {
        let xcode = library.appendingPathComponent("Developer/Xcode")
        var items: [CleanItem] = []
        for place in supportFolders {
            var newest: [String: (version: String, url: URL)] = [:]
            let folders = collector.folders(xcode.appendingPathComponent(place))
            for folder in folders {
                let (model, version) = split(folder.lastPathComponent)
                if let known = newest[model], known.version.compare(version, options: .numeric) != .orderedAscending { continue }
                newest[model] = (version, folder)
            }
            for folder in folders {
                let latest = newest[split(folder.lastPathComponent).model]?.url == folder
                let note = latest
                    ? AppLanguage.text("آخر إصدار للجهاز ده؛ Xcode هينسخه تاني لما توصّل الجهاز", "Latest version for this device. Xcode copies it again when the device is connected")
                    : AppLanguage.text("إصدار قديم للجهاز ده", "Older version for this device")
                if let item = collector.item(folder, detail: note, recommended: !latest, owner: "Xcode") { items.append(item) }
            }
        }
        for (path, note) in [("UserData/Previews", AppLanguage.text("معاينات SwiftUI المؤقتة", "Temporary SwiftUI previews")),
                             ("iOS Device Logs", AppLanguage.text("سجلات أجهزة قديمة", "Old device logs")),
                             ("DocumentationCache", AppLanguage.text("كاش التوثيق", "Documentation cache"))] {
            let url = xcode.appendingPathComponent(path)
            if collector.exists(url), let item = collector.item(url, detail: note, recommended: true, owner: "Xcode", minimum: 100_000) { items.append(item) }
        }
        return items
    }

    /// "iPhone14,5 27.0.1 (24A446)" is a model followed by its version. Older folders carry the version alone.
    static func split(_ name: String) -> (model: String, version: String) {
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].first?.isLetter == true else { return ("", name) }
        return (parts[0], parts[1])
    }
}

enum DeveloperCaches {
    /// Download and build caches that each tool fills again by itself.
    static let paths = [".npm/_cacache", ".npm/_npx", ".cache/pip", ".cache/yarn", ".gradle/caches", ".cocoapods/repos", ".pnpm-store",
                        "Library/pnpm/store", ".bun/install/cache", ".cargo/registry/cache", ".cargo/registry/src", "go/pkg/mod/cache",
                        ".nuget/packages", ".composer/cache", ".pub-cache/hosted", ".ivy2/cache", ".android/cache", ".electron-gyp",
                        ".node-gyp", ".swiftpm/cache", ".terraform.d/plugin-cache", ".hex/packages"]
    /// Children of ~/.cache that belong to common tools and rebuild without losing anything.
    static let known: Set<String> = ["uv", "node", "typescript", "prisma", "puppeteer", "ms-playwright", "electron", "electron-builder", "go-build",
                                     "pre-commit", "pypoetry", "deno", "bazel", "ccache", "sccache", "black", "mypy", "ruff", "matplotlib", "fontconfig",
                                     "zig", "turbo", "nx", "jest", "vite", "webpack", "composer", "helm", "pkg", "yt-dlp", "gh", "starship"]

    static func items(home: URL, collector: JunkCollector) -> [CleanItem] {
        var items = paths.compactMap { path -> CleanItem? in
            let url = home.appendingPathComponent(path)
            guard !collector.context.isCancelled, collector.exists(url) else { return nil }
            return collector.item(url, detail: "~/" + path, recommended: true, owner: url.lastPathComponent)
        }
        // Local builds published to Maven's folder exist nowhere else.
        let maven = home.appendingPathComponent(".m2/repository")
        if collector.exists(maven), let item = collector.item(maven, detail: AppLanguage.text("ممكن يكون فيها حزم انت بنيتها على جهازك", "May include packages you built on this Mac"), recommended: false, owner: "maven") { items.append(item) }
        return items
    }

    /// ~/.cache is where command-line tools keep files they can do without. Unknown tools are shown, never ticked.
    static func others(home: URL, collector: JunkCollector) -> [CleanItem] {
        let covered = Set((paths.filter { $0.hasPrefix(".cache/") } + LocalModels.folders.filter { $0.path.hasPrefix(".cache/") }.map(\.path))
            .map { $0.split(separator: "/")[1].lowercased() } + ["huggingface"])
        return collector.folders(home.appendingPathComponent(".cache")).compactMap { folder in
            let name = folder.lastPathComponent
            guard !covered.contains(name.lowercased()) else { return nil }
            let recognized = known.contains(name.lowercased())
            return collector.item(folder, detail: recognized ? "~/.cache/" + name : AppLanguage.text("كاش أداة؛ ممكن تنزّل ملفاتها تاني لما تحتاجها", "A tool's cache. It may download these files again when needed"),
                                  recommended: recognized, owner: name, minimum: 1_000_000)
        }
    }
}

/// What AI coding tools leave behind. Chats, sessions, memories and settings live in other folders and are never listed.
enum AIToolJunk {
    static var folders: [(path: String, tool: String, note: String)] {
        let copies = AppLanguage.text("نسخ مؤقتة؛ الأداة بتنزّلها تاني", "Temporary copies. The tool downloads them again")
        let logs = AppLanguage.text("سجلات لتتبع الأعطال", "Troubleshooting logs")
        return [(".codex/cache", "codex", copies), (".codex/.tmp", "codex", copies), (".codex/log", "codex", logs),
                (".claude/cache", "claude", copies), (".claude/debug", "claude", logs), (".claude/telemetry", "claude", logs)]
    }

    static func items(home: URL, collector: JunkCollector) -> [CleanItem] {
        folders.compactMap { folder in
            let url = home.appendingPathComponent(folder.path)
            guard !collector.context.isCancelled, collector.exists(url) else { return nil }
            return collector.item(url, detail: folder.note, recommended: false, owner: folder.tool, minimum: 100_000)
        }
    }
}

/// Downloaded AI models. They are large and replaceable, but only their owner knows which are still needed.
enum LocalModels {
    /// `perItem` lists each model on its own; otherwise the tool's folder only makes sense as a whole.
    static var folders: [(path: String, tool: String, depth: Int)] {
        [(".ollama/models", "Ollama", 0), (".lmstudio/models", "LM Studio", 2), (".cache/lm-studio/models", "LM Studio", 2),
         (".cache/whisper.cpp", "whisper.cpp", 1), (".cache/whisper", "Whisper", 1), (".cache/torch", "PyTorch", 0),
         (".cache/gpt4all", "GPT4All", 1), (".cache/clip", "CLIP", 1), ("Library/Application Support/nomic.ai/GPT4All", "GPT4All", 1),
         (".cache/huggingface/xet", "Hugging Face", 0), (".cache/huggingface/datasets", "Hugging Face", 1)]
    }

    static func items(home: URL, collector: JunkCollector) -> [CleanItem] {
        func note(_ tool: String) -> String {
            AppLanguage.text("موديل \(tool)؛ هيحتاج تنزيل من جديد لو استخدمته", "\(tool) model. It must be downloaded again if you use it")
        }
        func models(_ folder: URL, depth: Int) -> [URL] {
            guard depth > 0 else { return [folder] }
            let children = FS.children(folder, context: collector.context, optional: true).filter { !$0.lastPathComponent.hasPrefix(".") }
            return depth == 1 ? children : children.flatMap { models($0, depth: depth - 1) }
        }
        var items: [CleanItem] = []
        for folder in folders {
            let url = home.appendingPathComponent(folder.path)
            guard !collector.context.isCancelled, collector.exists(url) else { continue }
            items += models(url, depth: folder.depth).compactMap {
                collector.item($0, detail: note(folder.tool), recommended: false, owner: folder.tool, minimum: 5_000_000)
            }
        }
        // Hugging Face links each model to files that may sit in one shared store, so then only the whole folder is meaningful.
        let hub = home.appendingPathComponent(".cache/huggingface/hub")
        if collector.exists(hub) {
            let shared = FS.fm.fileExists(atPath: hub.appendingPathComponent("blobs").path)
            items += (shared ? [hub] : collector.folders(hub).filter { $0.lastPathComponent.contains("--") }).compactMap {
                collector.item($0, detail: note("Hugging Face"), recommended: false, owner: "huggingface", minimum: 5_000_000)
            }
        }
        return items
    }
}

/// Installers, downloads that stopped half way, and device software already installed.
enum DownloadLeftovers {
    static let installers: Set<String> = ["dmg", "pkg", "mpkg", "xip", "ipsw"]
    static let unfinished: Set<String> = ["crdownload", "part", "partial", "download", "opdownload", "aria2"]

    static func items(home: URL, now: Date, collector: JunkCollector) -> [CleanItem] {
        var items: [CleanItem] = []
        for url in FS.children(home.appendingPathComponent("Downloads"), context: collector.context, optional: true) {
            let kind = url.pathExtension.lowercased()
            if installers.contains(kind) {
                if let item = collector.item(url, detail: AppLanguage.text("ملف تثبيت — الاحتياج ليه مش معروف؛ اختاره يدويًا", "Installer file — need is unknown. Select manually."), recommended: false) { items.append(item) }
            } else if unfinished.contains(kind) {
                let days = FS.modified(url).map { now.timeIntervalSince($0) / 86_400 } ?? 0
                // A browser may still resume a recent one.
                let note = days >= 7 ? AppLanguage.text("تنزيل وقف قبل ما يكمل من أكتر من أسبوع", "Download stopped over a week ago")
                    : AppLanguage.text("تنزيل ناقص؛ ممكن المتصفح لسه يقدر يكمّله", "Unfinished download. Your browser may still resume it")
                if let item = collector.item(url, detail: note, recommended: days >= 7, owner: url.lastPathComponent) { items.append(item) }
            }
        }
        for device in ["iPhone", "iPad", "iPod"] {
            for url in FS.children(home.appendingPathComponent("Library/iTunes/\(device) Software Updates"), context: collector.context, optional: true)
            where url.pathExtension.lowercased() == "ipsw" {
                if let item = collector.item(url, detail: AppLanguage.text("نظام جهاز اتنزّل للتحديث؛ Apple بتنزّله تاني عند الحاجة", "Device software downloaded for an update. Apple provides it again when needed"), recommended: true) { items.append(item) }
            }
        }
        return items
    }
}

/// Files named after an app that is no longer on this Mac. Never ticked: settings may matter if the app comes back.
enum RemovedAppLeftovers {
    static let places: [(dir: String, suffix: String)] = [
        ("Preferences", ".plist"), ("HTTPStorages", ""), ("Saved Application State", ".savedState"), ("WebKit", ""),
        ("Application Support", ""), ("Application Scripts", ""), ("Cookies", ".binarycookies"),
    ]
    static let topLevels: Set<String> = ["com", "org", "net", "io", "app", "dev", "co", "me", "ai", "de", "uk", "fr", "it", "nl", "es", "ch", "jp",
                                        "cn", "tv", "us", "ca", "au", "eu", "se", "pl", "xyz", "info", "company", "design", "studio", "tech", "software", "cloud", "pro", "one", "so", "sh", "gg"]
    static let quietDays = 60.0
    /// Written by a library inside some other app, so no app carries the name even while it is in use.
    static let libraries = ["com.segment", "com.crashlytics", "com.firebase", "com.google", "com.facebook", "com.amplitude", "com.mixpanel", "com.bugsnag",
                            "io.sentry", "com.launchdarkly", "com.plausiblelabs", "org.sparkle-project", "com.adjust", "com.appsflyer", "com.braze",
                            "com.revenuecat", "io.intercom", "com.hackemist", "com.microsoft", "org.swift", "org.python", "org.nodejs", "com.electron"]

    /// The identifier in a file name, when the name is one. Command-line tools and shared groups are left alone.
    static func identifier(_ filename: String, suffix: String) -> String? {
        guard suffix.isEmpty || filename.hasSuffix(suffix) else { return nil }
        var name = String(filename.dropLast(suffix.count))
        if name.hasSuffix(".binarycookies") { name = String(name.dropLast(14)) }
        let parts = name.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, topLevels.contains(String(parts[0])), ApplicationInventory.validIdentifier(name),
              parts[1] != "apple", parts.last != "cli", !name.lowercased().contains("com.apple.") else { return nil }
        return name
    }

    static func items(library: URL, environment: JunkEnvironment, collector: JunkCollector) -> [CleanItem] {
        let context = collector.context
        let inventory = ApplicationInventory.read(roots: environment.applicationRoots, context: ScanContext(exclusions: context.exclusions))
        // An app we could not read might own any of these.
        guard inventory.ownershipKnown, !context.isCancelled else { return [] }
        func vendor(_ id: String) -> String { id.lowercased().split(separator: ".").prefix(2).joined(separator: ".") }
        var present = Set(inventory.apps.map { vendor($0.bundleID) })
        present.formUnion(libraries + ["app.sweeply"])
        for program in collector.use.programs { program.aliases.filter { $0.contains(".") }.forEach { present.insert(vendor($0)) } }
        for folder in [library.appendingPathComponent("LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")] {
            for file in FS.children(folder, optional: true) { present.insert(vendor(file.deletingPathExtension().lastPathComponent)) }
        }
        var known: [String: Bool] = [:]
        func installed(_ id: String) -> Bool {
            // "com.vendor.app.helper" belongs to com.vendor.app as well.
            let parts = id.split(separator: ".")
            return (3...parts.count).contains { count in
                let candidate = parts.prefix(count).joined(separator: ".")
                if let answer = known[candidate] { return answer }
                let answer = environment.isInstalled(candidate)
                known[candidate] = answer
                return answer
            }
        }
        var items: [CleanItem] = []
        for place in places {
            for url in FS.children(library.appendingPathComponent(place.dir), context: context, optional: true) {
                guard !context.isCancelled else { return items }
                guard let id = identifier(url.lastPathComponent, suffix: place.suffix), !present.contains(vendor(id)),
                      let modified = FS.modified(url), environment.now().timeIntervalSince(modified) >= quietDays * 86_400,
                      !installed(id) else { continue }
                if let item = collector.item(url, detail: AppLanguage.text("مفيش تطبيق على الجهاز بالاسم \(id)", "No app on this Mac is named \(id)"), recommended: false, owner: id) { items.append(item) }
            }
        }
        return items
    }
}

/// Settings files their own app can no longer read, usually after a crash while saving.
enum DamagedPreferences {
    static func items(library: URL, collector: JunkCollector) -> [CleanItem] {
        FS.children(library.appendingPathComponent("Preferences"), context: collector.context, optional: true).compactMap { url in
            guard !collector.context.isCancelled, url.pathExtension == "plist", !url.lastPathComponent.lowercased().hasPrefix("com.apple."),
                  let snapshot = try? FileSnapshot.read(url), snapshot.isRegularFile, snapshot.size > 0, snapshot.size <= 4 * 1024 * 1024,
                  // Unreadable is not damaged: macOS keeps some of these private.
                  let data = try? Data(contentsOf: url),
                  (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) == nil,
                  (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) == nil else { return nil }
            return collector.item(url, detail: AppLanguage.text("الملف تالف والتطبيق بتاعه مش هيعرف يقراه؛ هيعمل واحد جديد", "Damaged, so its app cannot read it. The app creates a new one"), recommended: false)
        }
    }
}
