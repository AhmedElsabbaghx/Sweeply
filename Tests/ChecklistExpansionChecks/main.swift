// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

func group(_ digest: String?, title: String = "same.dat", symbol: String = "doc", count: Int = 2) -> CleanGroup {
    let urls = (0..<count).map { URL(fileURLWithPath: "/owned-fixture/\(digest ?? title)/\($0)") }
    return CleanGroup(title: title, subtitle: "fixture", symbol: symbol, items: urls.map {
        CleanItem(url: $0, size: 1, captureIdentity: false,
                  duplicateProof: digest.map { DuplicateProof(digest: $0, peers: urls) })
    })
}
var checks = 0
var failures = 0
func check(_ condition: Bool, _ label: String) {
    checks += 1
    if condition { print("PASS \(label)") } else { failures += 1; print("FAIL \(label)") }
}
let a = group("content-A"), b = group("content-B")
var expandedState = ChecklistExpansion()
expandedState.setExpanded(false, for: a, defaultExpanded: true)
check(!expandedState.isExpanded(a, defaultExpanded: true) && expandedState.isExpanded(b, defaultExpanded: true), "Same basename, different contents collapse independently")
var closed = ChecklistExpansion()
closed.setExpanded(true, for: a, defaultExpanded: false)
check(closed.isExpanded(a, defaultExpanded: false) && !closed.isExpanded(b, defaultExpanded: false), "Same basename, different contents expand independently")
check(group("content-A").id != a.id && !expandedState.isExpanded(group("content-A"), defaultExpanded: true), "New scan UUID preserves disclosure for the same content")
check(!expandedState.isExpanded(group("content-A", count: 3), defaultExpanded: true), "An added copy does not discard the person's disclosure choice")
check(!expandedState.isExpanded(group("content-A", title: "renamed.dat"), defaultExpanded: true), "Changed representative filename preserves the content group's choice")
expandedState.setExpanded(true, for: a, defaultExpanded: true)
check(expandedState.isExpanded(a, defaultExpanded: true) && expandedState.isExpanded(b, defaultExpanded: true), "Returning to the default does not alter another group")
var categories = ChecklistExpansion()
let cache = group(nil, title: "Caches", symbol: "shippingbox")
categories.setExpanded(true, for: cache, defaultExpanded: false)
check(categories.isExpanded(group(nil, title: "Caches", symbol: "shippingbox", count: 4), defaultExpanded: false), "Junk category survives changed scan membership")
check(!categories.isExpanded(group(nil, title: "Logs", symbol: "doc"), defaultExpanded: false), "Unrelated junk categories retain their own disclosure")
check(!categories.isExpanded(group(nil, title: "Caches", symbol: "doc"), defaultExpanded: false), "Same label with a different category identity stays independent")
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
