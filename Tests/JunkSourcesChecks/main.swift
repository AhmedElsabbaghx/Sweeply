// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Compiled with the Core sources by test-junk-sources.sh. Works only inside its own temporary fixture folder.
var failures = 0, checks = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let fm = FileManager.default
// Inside the user's home, as real scans are: the safety rules refuse anything elsewhere.
let home = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/junk-fixture-\(UUID().uuidString)").resolvingSymlinksInPath()
let library = home.appendingPathComponent("Library")
try fm.createDirectory(at: library, withIntermediateDirectories: true)

let now = Date()
@discardableResult
func file(_ path: String, bytes: Int = 200_000, daysAgo: Double = 0, contents: Data? = nil) -> URL {
    let url = home.appendingPathComponent(path)
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! (contents ?? Data(repeating: 7, count: bytes)).write(to: url)
    try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-daysAgo * 86_400)], ofItemAtPath: url.path)
    return url
}
func age(_ path: String, days: Double) {
    try! fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: home.appendingPathComponent(path).path)
}
func app(_ name: String, id: String) {
    let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name, "CFBundlePackageType": "APPL"]
    file("Applications/\(name).app/Contents/Info.plist", contents: try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
    file("Applications/\(name).app/Contents/MacOS/\(name)", bytes: 100)
}
func environment(_ use: FolderUse = FolderUse(), installed: Set<String> = [], containers: Bool = false) -> JunkEnvironment {
    JunkEnvironment(use: { use }, isInstalled: { installed.contains($0) }, applicationRoots: [home.appendingPathComponent("Applications")],
                    now: { now }, readsContainers: { containers })
}
func scan(_ environment: JunkEnvironment = environment(), exclusions: [URL] = []) -> (groups: [CleanGroup], context: ScanContext) {
    let context = ScanContext(exclusions: .init(urls: exclusions))
    return (JunkScanner.scan(home: home, context: context, environment: environment), context)
}
func item(_ groups: [CleanGroup], _ path: String) -> CleanItem? {
    let url = home.appendingPathComponent(path).standardizedFileURL
    return groups.flatMap(\.items).first { $0.url.standardizedFileURL == url }
}

// An empty home has nothing to report and nothing missing.
let empty = scan()
expect(empty.groups.isEmpty && empty.context.snapshot.issueCount == 0, "An empty home is a complete scan with no findings")

// Caches kept beside app data need proof that the folder is a Chromium profile.
file("Library/Application Support/Editor/Cache/data"); file("Library/Application Support/Editor/Local State", bytes: 10)
file("Library/Application Support/Editor/CachedData/x"); file("Library/Application Support/Editor/User/settings.json", bytes: 10)
file("Library/Application Support/Editor/Partitions/web/Code Cache/y"); file("Library/Application Support/Editor/Partitions/web/Cookies", bytes: 10)
file("Library/Application Support/Notes/Cache/my-important-notes")
file("Library/Application Support/Google/Chrome/Default/Cache/z"); file("Library/Application Support/Google/Chrome/Default/Preferences", bytes: 10)
file("Library/Application Support/com.apple.thing/Cache/a"); file("Library/Application Support/com.apple.thing/Local State", bytes: 10)
file("Library/Application Support/Spotify/PersistentCache/song")
var found = scan().groups
expect(item(found, "Library/Application Support/Editor/Cache")?.recommended == true, "A Chromium app's cache is found and suggested")
expect(item(found, "Library/Application Support/Editor/CachedData") != nil, "Compiled code cache is found")
expect(item(found, "Library/Application Support/Editor/Partitions/web/Code Cache") != nil, "Partition caches are found")
expect(item(found, "Library/Application Support/Editor/User") == nil, "Settings beside the cache are never listed")
expect(item(found, "Library/Application Support/Notes/Cache") == nil, "A folder merely named Cache is not assumed to be one")
expect(!found.flatMap(\.items).contains { $0.url.path.contains("/Google/Chrome/") }, "Browser profiles stay on their own screen")
expect(!found.flatMap(\.items).contains { $0.url.path.contains("com.apple.thing") }, "Apple app data is never listed")
expect(item(found, "Library/Application Support/Spotify/PersistentCache")?.recommended == false, "Offline songs are listed but not suggested")

// A cache in use is not suggested, and moving it is refused.
file("Library/Caches/com.example.player/blob"); file("Library/Caches/com.example.idle/blob")
let player = FolderUse(programs: [.init(name: "Player", bundleID: "com.example.player")])
found = scan(environment(player)).groups
expect(item(found, "Library/Caches/com.example.player")?.recommended == false, "A running app's cache is not suggested")
expect(item(found, "Library/Caches/com.example.player")?.detail?.contains("Player") == true, "The reason names the running app")
let holding = FolderUse(openPaths: [home.appendingPathComponent("Library/Caches/com.example.idle/blob").path: "worker"])
found = scan(environment(holding)).groups
expect(item(found, "Library/Caches/com.example.idle")?.recommended == false, "A cache holding an open file is not suggested")
expect(item(found, "Library/Caches/com.example.player")?.recommended == true, "Other caches are not affected")
expect(found.filter { $0.items.contains { $0.url.path.contains("/Application Support/") } }.count == 1, "App data caches appear once")

let held = home.appendingPathComponent("Library/Caches/com.example.idle/blob")
let handle = try FileHandle(forReadingFrom: held)
let reader = Process()
reader.executableURL = URL(fileURLWithPath: "/usr/bin/tail"); reader.arguments = ["-f", held.path]; reader.standardOutput = FileHandle.nullDevice
try reader.run()
Thread.sleep(forTimeInterval: 0.3)
let live = FolderUse.openPaths(under: home.path)
expect(live[held.path] == "tail", "Open files are read from the real process list")
let candidate = CleanItem(url: held.deletingLastPathComponent(), size: 1, recommended: true, cacheOwner: "com.example.idle")
expect(FolderUse(openPaths: live).program(using: candidate.url, owner: candidate.cacheOwner) == "tail", "The program holding the folder is named")
expect(FolderUse(openPaths: live).program(using: home.appendingPathComponent("Library/Caches/com.example.player"), owner: "com.example.player") == nil, "A sibling folder is free")
reader.terminate(); reader.waitUntilExit(); try handle.close()

// Program names.
let chrome = FolderUse.Program(name: "Google Chrome", bundleID: "com.google.Chrome", bundleName: "Google Chrome", executable: "Google Chrome")
expect(chrome.owns("com.google.Chrome") && chrome.owns("Google") && chrome.owns("com.google.Chrome.helper"), "An app owns its identifier, vendor folder and helpers")
expect(!chrome.owns("com.googlex.other") && !chrome.owns("Goo") && !chrome.owns("com"), "Similar names are not owned")

// Xcode device files: the latest for each device is kept unticked.
for name in ["iPhone14,5 27.0.1 (24A446)", "iPhone14,5 26.9 (23J10)", "iPhone14,5 9.1 (1A1)", "iPad16,3 26.1 (23B80)"] {
    file("Library/Developer/Xcode/iOS DeviceSupport/\(name)/Symbols/lib")
}
file("Library/Developer/Xcode/UserData/Previews/build"); file("Library/Developer/Xcode/UserData/KeyBindings/mine.idekeybindings")
file("Library/Developer/Xcode/Archives/app.xcarchive/data"); file("Library/Developer/CoreSimulator/Caches/x/y")
found = scan().groups
let support = "Library/Developer/Xcode/iOS DeviceSupport/"
expect(item(found, support + "iPhone14,5 27.0.1 (24A446)")?.recommended == false, "The latest version for a device is not suggested")
expect(item(found, support + "iPhone14,5 26.9 (23J10)")?.recommended == true && item(found, support + "iPhone14,5 9.1 (1A1)")?.recommended == true, "Older versions are suggested")
expect(item(found, support + "iPad16,3 26.1 (23B80)")?.recommended == false, "Each device has its own latest version")
expect(item(found, "Library/Developer/Xcode/UserData/Previews") != nil, "SwiftUI previews are found")
expect(!found.flatMap(\.items).contains { $0.url.path.contains("KeyBindings") || $0.url.path.contains("Archives") }, "Key bindings and archives are never listed")

// Developer caches, unknown tools and models.
file(".npm/_npx/tool"); file(".npmrc", bytes: 10); file("Library/pnpm/store/v3/x"); file(".cargo/registry/cache/x"); file(".cargo/credentials.toml", bytes: 10)
file(".cache/uv/wheel", bytes: 2_000_000); file(".cache/mystery/thing", bytes: 2_000_000); file(".m2/repository/jar"); file(".m2/settings.xml", bytes: 10)
file(".cache/whisper.cpp/model.bin", bytes: 6_000_000); file(".cache/huggingface/hub/models--a--b/blobs/x", bytes: 6_000_000)
file(".cache/hyperframes/history/p/blobs/x", bytes: 6_000_000); file(".ollama/models/blobs/x", bytes: 6_000_000); file(".ollama/id_ed25519", bytes: 10)
file(".codex/cache/catalog", bytes: 200_000); file(".codex/sessions/chat.jsonl"); file(".claude/projects/chat.jsonl"); file(".claude/debug/log", bytes: 200_000)
found = scan().groups
expect(item(found, ".npm/_npx")?.recommended == true && item(found, "Library/pnpm/store")?.recommended == true, "Package manager caches are suggested")
expect(item(found, ".cache/uv")?.recommended == true, "A known tool's cache is suggested")
expect(item(found, ".cache/mystery") == nil, "An unknown tool's folder may hold the only copy of something, so it is not listed")
expect(item(found, ".m2/repository")?.recommended == false, "Maven's folder may hold local builds, so it is not suggested")
let models = [".cache/whisper.cpp/model.bin", ".cache/huggingface/hub/models--a--b", ".ollama/models"].map { item(found, $0) }
expect(models.allSatisfy { $0?.recommended == false }, "AI models are listed and never suggested")
expect(item(found, ".cache/whisper.cpp") == nil && item(found, ".cache/huggingface") == nil, "A model is not listed a second time as a tool cache")
expect(!found.flatMap(\.items).contains { $0.url.path.contains("hyperframes") }, "Edit history kept in a cache folder is never listed")
let mine = scan(exclusions: [".cache/whisper.cpp", ".cache/huggingface"].map { home.appendingPathComponent($0) }).groups
expect(item(mine, ".ollama/models") != nil && !mine.flatMap(\.items).contains { item in ["whisper", "huggingface"].contains { item.url.path.contains($0) } },
       "A person who excludes their models stops seeing them, and only them")
file(".cache/huggingface/hub/blobs/shared", bytes: 6_000_000)
found = scan().groups
expect(item(found, ".cache/huggingface/hub") != nil && item(found, ".cache/huggingface/hub/models--a--b") == nil, "Models sharing one store are offered together")
expect(item(found, ".codex/cache")?.recommended == false && item(found, ".claude/debug")?.recommended == false, "AI tool files are listed and never suggested")
let names = found.flatMap(\.items).map(\.url.path)
expect(!names.contains { $0.contains("sessions") || $0.contains("projects") || $0.contains("credentials") || $0.contains("settings.xml") || $0.hasSuffix(".npmrc") }, "Chats, sign-ins and settings are never listed")
let every = found.flatMap(\.items).map(\.url.standardizedFileURL.path)
expect(Set(every).count == every.count, "Nothing is listed twice")
expect(!every.contains { a in every.contains { $0 != a && $0.hasPrefix(a + "/") } }, "No item contains another")

// Downloads.
file("Downloads/App.dmg"); file("Downloads/old.crdownload", daysAgo: 10); file("Downloads/new.crdownload", daysAgo: 1); file("Downloads/report.pdf")
file("Library/iTunes/iPhone Software Updates/iPhone_27.ipsw")
found = scan().groups
expect(item(found, "Downloads/App.dmg")?.recommended == false, "Installers are never suggested")
expect(item(found, "Downloads/old.crdownload")?.recommended == true, "A download that stopped long ago is suggested")
expect(item(found, "Downloads/new.crdownload")?.recommended == false, "A recent unfinished download is only listed")
expect(item(found, "Downloads/report.pdf") == nil, "Ordinary downloads are never listed")
expect(item(found, "Library/iTunes/iPhone Software Updates/iPhone_27.ipsw")?.recommended == true, "Used device software is suggested")
let busy = FolderUse(openPaths: [home.appendingPathComponent("Downloads/old.crdownload").path: "Browser"])
expect(item(scan(environment(busy)).groups, "Downloads/old.crdownload")?.recommended == false, "A download still being written is not suggested")

// Leftovers of removed apps.
app("Kept", id: "com.kept.app")
let settings = try PropertyListSerialization.data(fromPropertyList: ["a": 1], format: .binary, options: 0)
file("Library/Preferences/com.gone.editor.plist", daysAgo: 90, contents: settings); file("Library/Preferences/com.gone.recent.plist", daysAgo: 5, contents: settings)
file("Library/Preferences/com.kept.app.plist", daysAgo: 90, contents: settings); file("Library/Preferences/com.kept.helper.plist", daysAgo: 90, contents: settings)
file("Library/Preferences/com.elsewhere.app.plist", daysAgo: 90, contents: settings); file("Library/Preferences/com.apple.finder.plist", daysAgo: 90, contents: settings)
file("Library/Preferences/com.segment.storage.key.plist", daysAgo: 90, contents: settings); file("Library/Preferences/plain.plist", daysAgo: 90, contents: settings)
file("Library/Preferences/com.serviced.agent.plist", daysAgo: 90, contents: settings); file("Library/LaunchAgents/com.serviced.agent.plist", contents: settings)
let known: Set<String> = ["com.elsewhere.app"]
found = scan(environment(installed: known)).groups
let gone = item(found, "Library/Preferences/com.gone.editor.plist")
expect(gone != nil && gone?.recommended == false, "A removed app's settings are listed and never suggested")
expect(item(found, "Library/Preferences/com.gone.recent.plist") == nil, "Recently used files are not called leftovers")
expect(item(found, "Library/Preferences/com.kept.app.plist") == nil && item(found, "Library/Preferences/com.kept.helper.plist") == nil, "Files from an installed app's maker are kept")
expect(item(found, "Library/Preferences/com.elsewhere.app.plist") == nil, "An app macOS knows elsewhere is not removed")
expect(item(found, "Library/Preferences/com.serviced.agent.plist") == nil, "A maker with a background service is kept")
expect(item(found, "Library/Preferences/com.apple.finder.plist") == nil && item(found, "Library/Preferences/plain.plist") == nil
    && item(found, "Library/Preferences/com.segment.storage.key.plist") == nil, "Apple, unclear and library names are not leftovers")
let running = FolderUse(programs: [.init(name: "Gone Helper", bundleID: "com.gone.helper")])
expect(item(scan(environment(running, installed: known)).groups, "Library/Preferences/com.gone.editor.plist") == nil, "A running program from the same maker means it is not removed")
let locked = home.appendingPathComponent("Applications/Private")
try fm.createDirectory(at: locked, withIntermediateDirectories: true)
try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
expect(item(scan(environment(installed: known)).groups, "Library/Preferences/com.gone.editor.plist") == nil, "Nothing is called a leftover while an app folder is unreadable")
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)

// Damaged settings.
file("Library/Preferences/com.kept.broken.plist", contents: Data("not a property list {".utf8)); file("Library/Preferences/com.kept.json.plist", contents: Data("{\"a\":1}".utf8))
let secret = file("Library/Preferences/com.kept.secret.plist", contents: Data("garbage".utf8))
try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: secret.path)
found = scan(environment(installed: known)).groups
expect(item(found, "Library/Preferences/com.kept.broken.plist")?.recommended == false, "Damaged settings are listed and never suggested")
expect(item(found, "Library/Preferences/com.kept.json.plist") == nil, "Settings in another valid format are not damaged")
expect(item(found, "Library/Preferences/com.kept.secret.plist") == nil, "Unreadable is not damaged")
try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secret.path)

// Sandboxed apps are read only with permission.
file("Library/Containers/com.box.app/Data/Library/Caches/web/x", bytes: 2_000_000); file("Library/Containers/com.box.app/Data/Documents/novel.txt", bytes: 2_000_000)
file("Library/Containers/com.apple.Notes/Data/Library/Caches/x", bytes: 2_000_000)
expect(!scan().groups.flatMap(\.items).contains { $0.url.path.contains("/Containers/") }, "Containers are not opened without Full Disk Access")
found = scan(environment(containers: true)).groups
expect(item(found, "Library/Containers/com.box.app/Data/Library/Caches/web") != nil, "Sandboxed caches are found with Full Disk Access")
expect(found.flatMap(\.items).filter { $0.url.path.contains("/Containers/") }.count == 1, "Nothing else in a container is listed")

// Exclusions and cancellation.
let excluded = home.appendingPathComponent("Library/Application Support/Editor/Cache")
found = scan(exclusions: [excluded]).groups
expect(item(found, "Library/Application Support/Editor/Cache") == nil && item(found, "Library/Application Support/Editor/CachedData") != nil, "An excluded cache is skipped alone")
let stopped = ScanContext(); stopped.cancel()
expect(JunkScanner.scan(home: home, context: stopped, environment: environment()).isEmpty && stopped.snapshot.inspected == 0, "A cancelled scan reads nothing")

// exit() skips deferred work, so the fixture is removed here.
try? fm.removeItem(at: home)
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
