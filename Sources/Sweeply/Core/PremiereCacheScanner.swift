// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin

/// Measures known media cache file types in Adobe's default folder. Adobe apps
/// can share this location, so the scan cannot attribute files to a particular app.
enum PremiereCacheScanner {
    struct Summary: Sendable {
        enum Location: Sendable { case found, missing, excluded, unavailable }

        let location: Location
        let files: Int
        let allocatedBytes: Int64
        let latestModification: Date?
    }

    private struct FileIdentity: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    private static let cacheExtensions: Set<String> = ["cfa", "pek", "ims"]
    private static let maximumDepth = 8

    static func folder(in home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Adobe/Common/Media Cache Files", isDirectory: true)
    }

    static func scan(home: URL = FS.home, context: ScanContext, entryLimit: Int = 20_000) -> Summary {
        let root = folder(in: home)
        context.describeScope(AppLanguage.text("أنواع كاش الوسائط المعروفة في مكان أدوبي الافتراضي.", "Known media-cache types at Adobe's default location."), paths: [root])
        let budget = BrowserFileIO.Budget(entryLimit)
        var files = 0
        var bytes: Int64 = 0
        var newest: Date?
        var countedLinks: Set<FileIdentity> = []
        var limitReported = false
        context.setPhase(AppLanguage.text("بنقيس كاش الوسائط…", "Measuring media cache…"))

        func recordLimit(at url: URL) {
            guard !limitReported else { return }
            limitReported = true
            context.record(url, error: NSError(domain: "Sweeply.PremiereCache", code: 1,
                userInfo: [NSLocalizedDescriptionKey: AppLanguage.text("الفحص وصل لحد القراءة. الحجم المعروض للجزء اللي اتقرا.", "Reading limit reached. Displayed size covers only readable items.")]))
        }

        func walk(_ url: URL, depth: Int) -> BrowserFileIO.Failure? {
            let failure = BrowserFileIO.enumerate(url, home: home, budget: budget, context: context) { entry in
                if entry.isDirectory {
                    if depth < maximumDepth { _ = walk(entry.url, depth: depth + 1) }
                    else { recordLimit(at: entry.url) }
                    return
                }
                let metadata = entry.metadata
                guard metadata.st_mode & S_IFMT == S_IFREG,
                      cacheExtensions.contains(entry.url.pathExtension.lowercased()) else { return }

                files += 1
                let timestamp = metadata.st_mtimespec
                let modified = Date(timeIntervalSince1970: Double(timestamp.tv_sec) + Double(timestamp.tv_nsec) / 1e9)
                newest = newest.map { max($0, modified) } ?? modified

                if metadata.st_nlink > 1 {
                    let identity = FileIdentity(device: metadata.st_dev, inode: metadata.st_ino)
                    guard countedLinks.insert(identity).inserted else { return }
                }
                let blocks = Int64(max(0, metadata.st_blocks))
                let (allocated, allocationOverflow) = blocks.multipliedReportingOverflow(by: 512)
                let (total, totalOverflow) = bytes.addingReportingOverflow(allocated)
                if allocationOverflow || totalOverflow {
                    recordLimit(at: entry.url)
                    bytes = .max
                } else {
                    bytes = total
                }
            }

            switch failure {
            case nil, .excluded, .cancelled: break
            case .missing where depth == 0 && budget.visited == 0: break
            case .limit: recordLimit(at: url)
            case .missing: context.record(url, error: POSIXError(.ENOENT))
            case .io(let code): context.record(url, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
            default:
                context.record(url, error: NSError(domain: "Sweeply.PremiereCache", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: AppLanguage.text("المجلد اتغيّر أثناء الفحص أو فيه رابط لمسار تاني.", "Folder changed during scanning or contains a link to another location.")]))
            }
            return failure
        }

        let location: Summary.Location
        switch walk(root, depth: 0) {
        case nil, .limit, .changed: location = .found
        case .missing where budget.visited == 0: location = .missing
        case .excluded: location = .excluded
        default: location = files > 0 ? .found : .unavailable
        }
        return Summary(location: location, files: files, allocatedBytes: bytes, latestModification: newest)
    }
}
