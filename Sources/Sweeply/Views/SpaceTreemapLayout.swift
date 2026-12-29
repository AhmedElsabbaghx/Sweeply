// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CoreGraphics

/// Pure geometry for the space map. Tile area shows measured size only, never reclaimable space.
enum SpaceTreemap {
    struct Item: Equatable {
        let id: String
        let size: Int64
        /// Partial measurements keep their own tile so a read problem can't hide inside a group.
        let pinned: Bool
    }

    struct Plan: Equatable {
        var visible: [Item] = []
        var groupedCount = 0
        var groupedSize: Int64 = 0
        /// Items with no measured size have no area; the view must point to them elsewhere.
        var zeroSized: [Item] = []
    }

    /// `omitted` is measured space from children the scanner only counted; it joins the group so the map keeps the same total.
    static func plan(_ items: [Item], omitted: (count: Int, size: Int64) = (0, 0), maxTiles: Int = 48, minShare: Double = 0.004) -> Plan {
        var plan = Plan()
        let measured = items.filter { $0.size > 0 }.sorted { $0.size > $1.size }
        plan.zeroSized = items.filter { $0.size <= 0 }
        let total = measured.reduce(0.0) { $0 + Double($1.size) }
        let limit = max(maxTiles, 1)
        var candidates: [Item] = []
        for item in measured {
            if item.pinned || (plan.visible.count + candidates.count < limit && Double(item.size) >= total * minShare) {
                plan.visible.append(item)
            } else {
                candidates.append(item)
            }
        }
        // One leftover needs no group: its name is more useful than "one smaller item".
        if candidates.count == 1, omitted.count == 0 {
            plan.visible.append(candidates[0])
            plan.visible.sort { $0.size > $1.size }
        } else {
            plan.groupedCount = candidates.count
            plan.groupedSize = candidates.reduce(0) { $0 &+ $1.size }
            if omitted.size > 0 {
                plan.groupedCount += omitted.count
                plan.groupedSize &+= omitted.size
            }
        }
        return plan
    }

    /// Squarified treemap. Results keep the input order; sizes are expected largest first.
    static func layout(_ sizes: [Double], in bounds: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: sizes.count)
        let total = sizes.reduce(0) { $0 + max($1, 0) }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return result }
        let scale = Double(bounds.width * bounds.height) / total
        let areas = sizes.map { max($0, 0) * scale }
        var free = bounds
        var start = 0
        while start < areas.count {
            let side = Double(min(free.width, free.height))
            guard side > 0 else { break }
            var end = start + 1
            var rowArea = areas[start]
            while end < areas.count {
                let current = worstRatio(areas[start..<end], area: rowArea, side: side)
                let next = worstRatio(areas[start...end], area: rowArea + areas[end], side: side)
                guard next <= current else { break }
                rowArea += areas[end]
                end += 1
            }
            let thickness = CGFloat(rowArea / side)
            var along: CGFloat = 0
            for index in start..<end {
                let length = rowArea > 0 ? CGFloat(areas[index] / rowArea * side) : 0
                result[index] = free.width >= free.height
                    ? CGRect(x: free.minX, y: free.minY + along, width: thickness, height: length)
                    : CGRect(x: free.minX + along, y: free.minY, width: length, height: thickness)
                along += length
            }
            free = free.width >= free.height
                ? CGRect(x: free.minX + thickness, y: free.minY, width: max(free.width - thickness, 0), height: free.height)
                : CGRect(x: free.minX, y: free.minY + thickness, width: free.width, height: max(free.height - thickness, 0))
            start = end
        }
        return result
    }

    /// Mirrors a tile horizontally so the largest item starts at the leading edge in RTL.
    static func mirrored(_ rect: CGRect, width: CGFloat) -> CGRect {
        CGRect(x: width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    private static func worstRatio(_ row: ArraySlice<Double>, area: Double, side: Double) -> Double {
        guard area > 0, side > 0, let largest = row.max(), let smallest = row.min(), smallest > 0 else { return .infinity }
        let squaredSide = side * side, squaredArea = area * area
        return max(squaredSide * largest / squaredArea, squaredArea / (squaredSide * smallest))
    }
}
