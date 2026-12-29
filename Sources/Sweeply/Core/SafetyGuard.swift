// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The single gate every trash operation passes through.
/// Only paths inside the user's home folder or /Applications are allowed;
/// system locations (including everything SIP protects) are always refused.
enum SafetyGuard {
    static let forbiddenPrefixes = [
        "/System", "/usr", "/bin", "/sbin", "/private", "/var", "/etc", "/dev",
        "/cores", "/opt", "/Library", "/Volumes/Recovery",
    ]

    /// Folders that may contain cleanable things but must never be trashed themselves.
    static let protectedHomeFolders = [
        "", "/Library", "/Desktop", "/Documents", "/Downloads", "/Pictures", "/Movies", "/Music",
        "/Public", "/Applications", "/.Trash", "/Library/Caches", "/Library/Logs",
        "/Library/Preferences", "/Library/Application Support", "/Library/LaunchAgents",
        "/Library/Containers", "/Library/Group Containers", "/Library/Developer",
        "/Library/Mobile Documents", "/Library/Keychains", "/Library/Mail", "/Library/Messages",
        "/Library/Developer/Xcode", "/Library/Developer/Xcode/DerivedData",
        "/Library/Developer/Xcode/Archives", "/Library/Developer/CoreSimulator",
        "/Library/Developer/CoreSimulator/Caches", "/Library/Application Support/MobileSync",
        "/Library/Application Support/MobileSync/Backup",
        // Caches inside these are offered one by one; the folders also hold settings, sign-ins or chats.
        "/Library/Developer/Xcode/iOS DeviceSupport", "/Library/Developer/Xcode/UserData", "/Library/iTunes", "/Library/pnpm",
        "/.cache", "/.config", "/.local", "/.claude", "/.codex", "/.gemini", "/.cursor", "/.ollama", "/.lmstudio",
        "/.cargo", "/.m2", "/.android", "/.swiftpm", "/.terraform.d", "/.docker", "/go",
    ]

    /// Things a person would be badly hurt to lose. No screen, selection or confirmation can move these.
    static let criticalHomePaths = [
        "/.ssh", "/.gnupg", "/.aws", "/.kube", "/.password-store",
        "/Library/Keychains", "/Library/Mobile Documents", "/Library/CloudStorage", "/Library/Mail", "/Library/Messages",
        "/Library/Photos", "/Library/Accounts", "/Library/Calendars", "/Library/Safari", "/Library/Passes",
        "/Library/Application Support/MobileSync/Backup", "/Library/Application Support/AddressBook",
        "/Library/Developer/Xcode/Archives", "/Library/Containers/com.apple.mail",
        // Xcode shows the files of a connected iPhone or iPad here. They are on the device, not on this Mac.
        "/Library/Developer/CoreDevice",
    ]
    /// Named like a cache, but holding work that exists nowhere else: HyperFrames keeps every project's edit history here.
    /// Never moved, yet a copy already in the Trash can still go back.
    static let keptHomePaths = ["/.cache/hyperframes"]
    static let criticalSystemPaths = ["/Applications/XAMPP/xamppfiles/var"]
    /// Whole libraries, password stores, private keys and wallets, wherever they live.
    static let criticalExtensions: Set<String> = [
        "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "aplibrary", "logicx", "keychain", "keychain-db",
        "kdbx", "agilekeychain", "opvault", "pem", "key", "p12", "pfx", "ovpn",
    ]
    static let criticalNames: Set<String> = [".git", "id_rsa", "id_ed25519", "id_ecdsa", "wallet.dat", ".env"]
    /// Inside another folder only the unmistakable ones count. Apps and packages routinely ship harmless .pem or .key files.
    static let criticalInsideExtensions: Set<String> = [
        "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "aplibrary", "logicx", "keychain", "keychain-db", "kdbx", "agilekeychain", "opvault",
    ]
    static let criticalInsideNames: Set<String> = [".git", ".ssh", "id_rsa", "id_ed25519", "wallet.dat"]
    static var criticalMessage: String {
        AppLanguage.text("ملف مهم جدًا ومحمي. Sweeply مش بينقله أبدًا.", "A critical protected file. Sweeply never moves it.")
    }
    /// Rebuildable folders where a stray name inside means nothing.
    static let rebuildableHomePaths = [
        "/Library/Caches", "/Library/Logs", "/Library/Developer/Xcode/DerivedData", "/Library/Developer/CoreSimulator/Caches",
        "/.npm", "/.cache", "/.gradle", "/.cocoapods", "/.pnpm-store", "/Library/pnpm/store", "/.bun/install/cache",
        "/.cargo/registry", "/go/pkg/mod/cache", "/.nuget/packages", "/.composer/cache", "/.pub-cache/hosted", "/.ivy2/cache", "/.m2/repository",
        "/.android/cache", "/.electron-gyp", "/.node-gyp", "/.swiftpm/cache", "/.terraform.d/plugin-cache", "/.hex/packages",
        "/.codex/cache", "/.codex/.tmp", "/.codex/log", "/.claude/cache", "/.claude/debug", "/.claude/telemetry",
        "/Library/Developer/Xcode/iOS DeviceSupport", "/Library/Developer/Xcode/watchOS DeviceSupport", "/Library/Developer/Xcode/tvOS DeviceSupport",
        "/Library/Developer/Xcode/visionOS DeviceSupport", "/Library/Developer/Xcode/macOS DeviceSupport",
        "/Library/Developer/Xcode/UserData/Previews", "/Library/Developer/Xcode/DocumentationCache", "/Library/Developer/Xcode/iOS Device Logs",
    ]
    static let insideCheckLimit = 200_000

    static func criticalReason(_ url: URL) -> String? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = FS.home.standardizedFileURL.resolvingSymlinksInPath().path
        let roots = criticalHomePaths.map { home + $0 } + criticalSystemPaths
        for root in roots {
            // The Mail attachments folder used to be offered; a parent of a critical path is refused as well.
            if path == root || path.hasPrefix(root + "/") || root.hasPrefix(path + "/") {
                if path == home { continue }
                return criticalMessage
            }
        }
        for component in path.split(separator: "/").map(String.init) {
            let lower = component.lowercased()
            if criticalNames.contains(lower) { return criticalMessage }
            if let dot = lower.lastIndex(of: "."), criticalExtensions.contains(String(lower[lower.index(after: dot)...])) {
                return criticalMessage
            }
        }
        return nil
    }

    static func isKept(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = FS.home.standardizedFileURL.resolvingSymlinksInPath().path
        return keptHomePaths.contains { path == home + $0 || path.hasPrefix(home + $0 + "/") }
    }

    /// Looks inside a folder before it moves, so a project with its history or a folder holding a Photos library stays put.
    /// Runs on the move itself, not during scans, because it walks the folder.
    static func criticalInsideReason(_ url: URL) -> String? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = FS.home.standardizedFileURL.resolvingSymlinksInPath().path
        for root in rebuildableHomePaths where path == home + root || path.hasPrefix(home + root + "/") { return nil }
        guard url.pathExtension.lowercased() != "app",
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [], errorHandler: { _, _ in true })
        else { return nil }
        var seen = 0
        for case let child as URL in walker {
            seen += 1
            if seen > insideCheckLimit { return AppLanguage.text("الفولدر كبير جدًا ومقدرناش نتأكد إنه مفيهوش ملفات مهمة، فما اتنقلش.", "The folder is too large to verify that it contains no critical files. It was not moved.") }
            let name = child.lastPathComponent.lowercased()
            if criticalInsideNames.contains(name) || criticalInsideExtensions.contains(child.pathExtension.lowercased()) {
                return AppLanguage.text("الفولدر فيه ملفات مهمة جدًا، فما اتنقلش.", "The folder contains critical files. It was not moved.")
            }
        }
        return nil
    }

    static func canTrash(_ url: URL) -> Bool {
        reason(url) == nil
    }

    /// Covers a running bundle, its contents, and folders containing it.
    static func runningApplicationReason(_ url: URL, runningBundles: [URL]) -> String? {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        for bundle in runningBundles {
            let appPath = bundle.standardizedFileURL.resolvingSymlinksInPath().path
            if path == appPath || path.hasPrefix(appPath + "/") || appPath.hasPrefix(path + "/") {
                return AppLanguage.text("التطبيق شغال — اقفله الأول", "App is running — quit it first")
            }
        }
        return nil
    }

    /// Returns why a path is refused, or nil when it is safe to move to the Trash.
    static func reason(_ url: URL, restoring: Bool = false) -> String? {
        if let critical = criticalReason(url) { return critical }
        if !restoring, isKept(url) { return criticalMessage }
        if ExclusionPolicy.current.blocksAction(url) { return AppLanguage.text("عنصر مستثنى أو مجلد يحتوي على استثناء", "Excluded item or a folder containing an exclusion") }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let home = FS.home.standardizedFileURL.resolvingSymlinksInPath().path

        if forbiddenPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
            return AppLanguage.text("مسار نظام محمي", "Protected system path")
        }
        if protectedHomeFolders.contains(where: { path == home + $0 }) || path == "/Applications" {
            return AppLanguage.text("فولدر أساسي مينفعش يتشال", "Essential folder cannot be removed")
        }
        if path == home + "/Library/Keychains" || path.hasPrefix(home + "/Library/Keychains/") {
            return AppLanguage.text("الـ Keychain محمي", "Keychain is protected")
        }
        let history = home + "/Library/Application Support/Sweeply"
        if path == history || path.hasPrefix(history + "/") { return AppLanguage.text("سجل Sweeply وبيانات الاسترجاع محمية", "Sweeply history and recovery data are protected") }
        // Apple's own app data (Mail, Notes, Photos…) stays untouched; only caches and Mail downloads inside it are allowed.
        for dataDir in ["/Library/Containers/", "/Library/Group Containers/", "/Library/Application Support/", "/Library/Preferences/"] {
            let root = home + dataDir
            guard path.hasPrefix(root) else { continue }
            let relative = String(path.dropFirst(root.count))
            let components = relative.split(separator: "/").map(String.init)
            let owner = components.first?.lowercased() ?? ""
            if owner.contains("com.apple.") {
                let nested = components.dropFirst().joined(separator: "/")
                let isCache = dataDir == "/Library/Containers/" && nested.hasPrefix("Data/Library/Caches/")
                let isMailDownload = dataDir == "/Library/Containers/" && owner == "com.apple.mail"
                    && nested.hasPrefix("Data/Library/Mail Downloads/")
                if !isCache && !isMailDownload { return AppLanguage.text("بيانات تطبيق من Apple", "Apple app data") }
            }
        }
        let inHome = path.hasPrefix(home + "/")
        let inApps = path.hasPrefix("/Applications/")
        guard inHome || inApps else { return AppLanguage.text("برّه المسارات المسموحة", "Outside permitted paths") }

        // Check every enclosing app bundle, even in ~/Applications or a custom home folder.
        // Otherwise a scanner could offer a file *inside* an Apple application for removal.
        var ancestor = URL(fileURLWithPath: path)
        while ancestor.path != "/" {
            if ancestor.pathExtension.lowercased() == "app",
               let id = Bundle(url: ancestor)?.bundleIdentifier?.lowercased(),
               id.hasPrefix("com.apple.") {
                return AppLanguage.text("تطبيق نظام من Apple", "Apple system app")
            }
            ancestor.deleteLastPathComponent()
        }
        return nil
    }
}
