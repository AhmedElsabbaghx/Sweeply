// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// Bytes moved by the Mac's own network ports since it started. Only totals are read, never what was sent.
struct NetworkCounters: Equatable, Sendable {
    struct Port: Equatable, Sendable { var received: UInt64; var sent: UInt64 }
    var ports: [String: Port] = [:]

    /// Wi-Fi, Ethernet and phone ports. Virtual ones such as a VPN carry the same bytes a second time.
    static func counts(_ interface: String) -> Bool { interface.hasPrefix("en") || interface.hasPrefix("pdp_ip") }

    static func current() -> NetworkCounters? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        // A port may appear between the two calls.
        size += 4_096
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return nil }
        var total = NetworkCounters()
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                defer { offset += Int(header.ifm_msglen) }
                guard Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size else { continue }
                let port = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(port.ifm_index), &name) != nil, counts(String(cString: name)) else { continue }
                total.ports[String(cString: name)] = .init(received: port.ifm_data.ifi_ibytes, sent: port.ifm_data.ifi_obytes)
            }
        }
        return total
    }
}

/// Bytes per second between two readings.
struct NetworkSpeed: Equatable, Sendable {
    let download: Double
    let upload: Double

    init?(from old: NetworkCounters, to new: NetworkCounters, seconds: TimeInterval) {
        guard seconds > 0.2 else { return nil }
        var received = 0.0, sent = 0.0
        for (name, port) in new.ports {
            // A port that has just appeared has no earlier total to compare with.
            guard let before = old.ports[name] else { continue }
            received += Self.moved(from: before.received, to: port.received, seconds: seconds)
            sent += Self.moved(from: before.sent, to: port.sent, seconds: seconds)
        }
        download = received / seconds
        upload = sent / seconds
    }

    /// macOS cuts these totals to 32 bits for apps outside the system, so they start over every 4 GB.
    /// A drop too large for any port to have moved in that time is a replaced port, not traffic.
    static func moved(from old: UInt64, to new: UInt64, seconds: TimeInterval) -> Double {
        if new >= old { return Double(new - old) }
        guard old < 1 << 32 else { return 0 }
        let wrapped = Double((1 << 32) - old + new)
        return wrapped <= 1_250_000_000 * seconds ? wrapped : 0
    }

    static func text(_ bytesPerSecond: Double) -> String {
        let amount = ByteCountFormatStyle(style: .file, spellsOutZero: false, locale: AppLanguage.locale).format(Int64(max(bytesPerSecond, 0).rounded()))
        return AppLanguage.text("\(amount)/ث", "\(amount)/s")
    }
}
