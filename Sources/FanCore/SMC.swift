// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import IOKit

private struct SMCParam {
    var key: UInt32 = 0
    var vers: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
    var limit: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
    var size: UInt32 = 0
    var type: UInt32 = 0
    var attr: UInt8 = 0
    var pad: (UInt8, UInt8, UInt8) = (0, 0, 0)
    var result: UInt8 = 0
    var status: UInt8 = 0
    var command: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
}

public struct FanReading: Equatable, Sendable, Identifiable {
    public let id: Int
    public let rpm: Float
    public let minRPM: Float
    public let maxRPM: Float
    public let mode: UInt8

    /// Position inside the fan's range. A stopped fan reads zero.
    public var share: Double {
        guard maxRPM > minRPM, rpm > 0 else { return 0 }
        return min(max(Double((rpm - minRPM) / (maxRPM - minRPM)), 0), 1)
    }
}

/// Direct access to the System Management Controller. Any user can read; only root can write.
public final class SMC {
    private var connection: io_connect_t = 0

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(connection) }

    private static func code(_ key: String) -> UInt32 { key.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: inout SMCParam) -> SMCParam? {
        var output = SMCParam()
        var size = MemoryLayout<SMCParam>.stride
        let status = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<SMCParam>.stride, &output, &size)
        return status == KERN_SUCCESS && output.result == 0 ? output : nil
    }

    private func info(_ key: String) -> SMCParam? {
        var input = SMCParam()
        input.key = Self.code(key)
        input.command = 9
        return call(&input)
    }

    public func has(_ key: String) -> Bool { info(key) != nil }

    public func read(_ key: String) -> [UInt8]? {
        guard let meta = info(key) else { return nil }
        var input = SMCParam()
        input.key = Self.code(key)
        input.size = meta.size
        input.command = 5
        guard let output = call(&input) else { return nil }
        return withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(meta.size))) }
    }

    public func readByte(_ key: String) -> UInt8? { read(key)?.first }

    public func readFloat(_ key: String) -> Float? {
        guard let bytes = read(key), bytes.count == 4 else { return nil }
        return bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
    }

    @discardableResult
    public func write(_ key: String, _ value: [UInt8]) -> Bool {
        guard let meta = info(key), Int(meta.size) == value.count, value.count <= 32 else { return false }
        var input = SMCParam()
        input.key = Self.code(key)
        input.size = meta.size
        input.command = 6
        withUnsafeMutableBytes(of: &input.bytes) { $0.copyBytes(from: value) }
        return call(&input) != nil
    }

    public func fans() -> [FanReading] {
        guard let count = readByte("FNum") else { return [] }
        return (0..<Int(count)).compactMap { index in
            guard let rpm = readFloat("F\(index)Ac"), let low = readFloat("F\(index)Mn"), let high = readFloat("F\(index)Mx") else { return nil }
            return FanReading(id: index, rpm: rpm, minRPM: low, maxRPM: high, mode: readByte("F\(index)Md") ?? 0)
        }
    }
}
