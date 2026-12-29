// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A single file or folder that can be moved to the Trash.
struct CleanItem: Identifiable, Hashable, Sendable, Codable {
    var id = UUID()
    let url: URL
    let size: Int64
    var modified: Date? = nil
    var detail: String? = nil
    /// Whether the item is pre-selected after a scan.
    var recommended: Bool = true

    let snapshot: FileSnapshot?
    var duplicateProof: DuplicateProof?
    var uninstallProof: UninstallProof?
    var browserCacheProof: BrowserCacheProof?
    /// The app or tool folder this cache belongs to. Moving waits until nothing uses it.
    var cacheOwner: String?

    init(url: URL, size: Int64, modified: Date? = nil, detail: String? = nil,
         recommended: Bool = true, snapshot: FileSnapshot? = nil, captureIdentity: Bool = true, duplicateProof: DuplicateProof? = nil, uninstallProof: UninstallProof? = nil, browserCacheProof: BrowserCacheProof? = nil, cacheOwner: String? = nil) {
        self.url = url
        self.size = size
        self.modified = modified
        self.detail = detail
        self.recommended = recommended
        self.snapshot = snapshot ?? (captureIdentity ? (try? FileSnapshot.read(url)) : nil)
        self.duplicateProof = duplicateProof
        self.uninstallProof = uninstallProof
        self.browserCacheProof = browserCacheProof
        self.cacheOwner = cacheOwner
    }

    var name: String { url.lastPathComponent }
}

struct CleanGroup: Identifiable, Sendable, Codable {
    var id = UUID()
    let title: String
    let subtitle: String
    let symbol: String
    var items: [CleanItem]

    var total: Int64 { items.reduce(0) { $0 + $1.size } }
}

extension Int64 {
    var bytes: String { ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: AppLanguage.locale).format(self) }
}

extension Array where Element == CleanItem {
    var totalSize: Int64 { reduce(0) { $0 + $1.size } }
}
