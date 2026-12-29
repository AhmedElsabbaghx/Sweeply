// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine

struct ExclusionPolicy: Codable, Sendable, Equatable {
    static let defaultsKey = "scanExcludedPaths.v1"
    let paths: [String]
    init(urls: [URL]) {
        paths = Array(Set(urls.filter(\.isFileURL).flatMap {
            [$0.standardizedFileURL.path, Self.canonicalPath($0)]
        })).sorted()
    }
    /// Foundation leaves a missing leaf unresolved; resolve its nearest existing ancestor.
    private static func canonicalPath(_ url: URL) -> String {
        var ancestor = url.standardizedFileURL
        var missing: [String] = []
        while ancestor.path != "/", (try? FileSnapshot.read(ancestor)) == nil {
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        var resolved = ancestor.resolvingSymlinksInPath()
        for component in missing.reversed() { resolved.appendPathComponent(component) }
        return resolved.standardizedFileURL.path
    }
    static var current: Self {
        if let policy = AdminTrash.workerExclusions { return policy }
        return .init(urls: (UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []).map { URL(fileURLWithPath: $0) })
    }
    private func covers(_ parent: String, _ child: String) -> Bool {
        parent == child || (parent == "/" ? child.hasPrefix("/") : child.hasPrefix(parent + "/"))
    }
    func excludes(_ url: URL) -> Bool {
        let candidates = [url.standardizedFileURL.path, Self.canonicalPath(url)]
        return paths.contains { parent in candidates.contains { covers(parent, $0) } }
    }
    /// A parent cannot be moved either: it would carry the excluded descendant with it.
    func blocksAction(_ url: URL) -> Bool {
        let candidates = [url.standardizedFileURL.path, Self.canonicalPath(url)]
        return paths.contains { excluded in candidates.contains { covers(excluded, $0) || covers($0, excluded) } }
    }
}

/// Same answers as ExclusionPolicy.excludes for entries reached without following links,
/// without resolving every path. Each entry's canonical path is the canonical root plus its suffix.
struct SpaceExclusionFilter: Sendable {
    private let paths: [String]
    private let lexicalRoot: String
    private let canonicalRoot: String

    init(policy: ExclusionPolicy, root: URL) {
        paths = policy.paths
        lexicalRoot = root.standardizedFileURL.path
        canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    func excludes(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        guard Self.covers(lexicalRoot, path) else { return true }
        let suffix = path.dropFirst(lexicalRoot.count)
        let canonical = canonicalRoot == "/" ? "/" + suffix.drop(while: { $0 == "/" }) : canonicalRoot + suffix
        return paths.contains { Self.covers($0, path) || Self.covers($0, canonical) }
    }

    private static func covers(_ parent: String, _ child: String) -> Bool {
        parent == child || (parent == "/" ? child.hasPrefix("/") : child.hasPrefix(parent + "/"))
    }
}

@MainActor
final class ScanExclusions: ObservableObject {
    static let shared = ScanExclusions()
    @Published private(set) var paths: [String]
    private init() { paths = UserDefaults.standard.stringArray(forKey: ExclusionPolicy.defaultsKey) ?? [] }
    func add(_ urls: [URL]) {
        paths = Array(Set(paths + urls.filter(\.isFileURL).map { $0.standardizedFileURL.path })).sorted()
        UserDefaults.standard.set(paths, forKey: ExclusionPolicy.defaultsKey)
    }
    func remove(_ path: String) {
        paths.removeAll { $0 == path }
        UserDefaults.standard.set(paths, forKey: ExclusionPolicy.defaultsKey)
    }
}
