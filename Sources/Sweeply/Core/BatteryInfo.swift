// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit.ps

struct BatteryStatus: Equatable {
    var percent: Int
    var charging: Bool
    var onPower: Bool
}

struct BatteryHealth: Equatable {
    var maximumCapacity: Int?
    var cycles: Int?
    var condition: String?

    /// Reads the labels of the English system report, which macOS prints whatever the display language.
    static func parse(_ report: String) -> BatteryHealth {
        var health = BatteryHealth()
        for raw in report.split(separator: "\n") {
            let parts = raw.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "Maximum Capacity": health.maximumCapacity = Int(parts[1].replacingOccurrences(of: "%", with: ""))
            case "Cycle Count": health.cycles = Int(parts[1])
            case "Condition": health.condition = parts[1]
            default: break
            }
        }
        return health
    }
}

enum BatteryInfo {
    static func status() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let values = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  values[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = values[kIOPSCurrentCapacityKey] as? Int, let maximum = values[kIOPSMaxCapacityKey] as? Int, maximum > 0
            else { continue }
            return BatteryStatus(percent: current * 100 / maximum,
                                 charging: values[kIOPSIsChargingKey] as? Bool ?? false,
                                 onPower: values[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    static func health() -> BatteryHealth {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPPowerDataType"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return BatteryHealth() }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return BatteryHealth.parse(String(decoding: data, as: UTF8.self))
    }
}
