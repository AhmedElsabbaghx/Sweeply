// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Keep disclosure choices stable for refreshed values without coupling same-named duplicate groups.
struct ChecklistExpansion {
    private enum Key: Hashable {
        case duplicate(String)
        case category(title: String, symbol: String)
    }
    private var flipped: Set<Key> = []

    func isExpanded(_ group: CleanGroup, defaultExpanded: Bool) -> Bool {
        flipped.contains(key(group)) != defaultExpanded
    }

    mutating func setExpanded(_ expanded: Bool, for group: CleanGroup, defaultExpanded: Bool) {
        let key = key(group)
        if expanded == defaultExpanded { flipped.remove(key) }
        else { flipped.insert(key) }
    }

    private func key(_ group: CleanGroup) -> Key {
        if let digest = group.items.first?.duplicateProof?.digest { return .duplicate(digest) }
        return .category(title: group.title, symbol: group.symbol)
    }
}
