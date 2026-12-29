// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CoreGraphics

// Compiled with Views/SpaceTreemapLayout.swift by test-space-map.sh; kept apart from the core suite's owner.
var failures = 0, checks = 0
func expect(_ condition: Bool, _ name: String) {
    checks += 1
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}
typealias Item = SpaceTreemap.Item
let bounds = CGRect(x: 0, y: 0, width: 500, height: 300)

func covers(_ sizes: [Double], _ rect: CGRect) -> Bool {
    let rects = SpaceTreemap.layout(sizes, in: rect)
    let total = sizes.reduce(0, +), area = Double(rect.width * rect.height)
    for (size, tile) in zip(sizes, rects) where abs(Double(tile.width * tile.height) - size / total * area) > max(area * 1e-6, 0.01) { return false }
    let inset = rect.insetBy(dx: -0.01, dy: -0.01)
    guard rects.allSatisfy({ inset.contains($0) }) else { return false }
    for i in rects.indices { for j in rects.indices where j > i {
        let overlap = rects[i].insetBy(dx: 0.01, dy: 0.01).intersection(rects[j].insetBy(dx: 0.01, dy: 0.01))
        if !overlap.isNull, overlap.width > 0, overlap.height > 0 { return false }
    } }
    return true
}

expect(covers([60, 30, 10], bounds), "Tile area is proportional, bounded and non-overlapping")
expect(covers((1...48).reversed().map(Double.init), bounds), "Many tiles still partition the map")
expect(covers([9e15, 3e12, 7e9, 1e6, 4096], bounds), "Terabyte to kilobyte ranges stay proportional")
expect(covers([5], bounds), "One item fills the map")
expect(SpaceTreemap.layout([], in: bounds).isEmpty, "No items produce no tiles")
let withOmitted = SpaceTreemap.plan([.init(id: "a", size: 100, pinned: false), .init(id: "b", size: 90, pinned: false)], omitted: (5000, 40))
expect(withOmitted.groupedCount == 5000 && withOmitted.groupedSize == 40 && withOmitted.visible.count == 2, "Omitted children join the group with their exact count and size")
let omittedZero = SpaceTreemap.plan([.init(id: "a", size: 100, pinned: false)], omitted: (7, 0))
expect(omittedZero.groupedCount == 0 && omittedZero.groupedSize == 0, "Omitted items with no measured size draw no group")
expect(SpaceTreemap.layout([0, 0], in: bounds).allSatisfy { $0 == .zero }, "Zero sizes produce no area")
expect(SpaceTreemap.layout([3, 1], in: .zero).allSatisfy { $0 == .zero }, "A collapsed map is safe")
let squares = SpaceTreemap.layout([1, 1, 1, 1], in: CGRect(x: 0, y: 0, width: 200, height: 200))
expect(squares.allSatisfy { abs($0.width - 100) < 0.01 && abs($0.height - 100) < 0.01 }, "Equal items in a square are squares")
let mirrored = SpaceTreemap.mirrored(CGRect(x: 0, y: 10, width: 100, height: 20), width: 500)
expect(mirrored == CGRect(x: 400, y: 10, width: 100, height: 20), "RTL mirroring starts at the right edge")

let tiny = (0..<5).map { Item(id: "t\($0)", size: 10, pinned: false) }
var plan = SpaceTreemap.plan([Item(id: "big", size: 1_000_000, pinned: false)] + tiny)
expect(plan.visible.map(\.id) == ["big"] && plan.groupedCount == 5 && plan.groupedSize == 50, "Very small items are grouped with an exact total")
plan = SpaceTreemap.plan([Item(id: "big", size: 1_000_000, pinned: false), Item(id: "partial", size: 10, pinned: true)] + tiny)
expect(plan.visible.contains { $0.id == "partial" } && plan.groupedCount == 5, "A partial measurement is never hidden in a group")
plan = SpaceTreemap.plan([Item(id: "big", size: 1_000_000, pinned: false), Item(id: "one", size: 10, pinned: false)])
expect(plan.visible.map(\.id) == ["big", "one"] && plan.groupedCount == 0, "A single leftover keeps its name")
plan = SpaceTreemap.plan([Item(id: "a", size: 0, pinned: false), Item(id: "locked", size: 0, pinned: true), Item(id: "b", size: 5, pinned: false)])
expect(plan.visible.map(\.id) == ["b"] && plan.zeroSized.map(\.id) == ["a", "locked"], "Unmeasured items are reported, not drawn")
plan = SpaceTreemap.plan((0..<200).map { Item(id: "\($0)", size: 1000, pinned: false) }, maxTiles: 48)
expect(plan.visible.count == 48 && plan.groupedCount == 152, "The tile count stays bounded")
let allGrouped = SpaceTreemap.plan((0..<1000).map { Item(id: "dense-\($0)", size: 1000, pinned: false) })
expect(allGrouped.visible.isEmpty && allGrouped.groupedCount == 1000 && allGrouped.groupedSize == 1_000_000,
       "A group-only dense folder retains its measured area and exact count")
expect(SpaceTreemap.plan([]) == SpaceTreemap.Plan(), "An empty folder has an empty plan")

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
