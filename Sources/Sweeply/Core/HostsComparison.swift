// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation

/// A comparison of two explicitly selected snapshots. Differences provide no app attribution.
struct HostsComparison: Sendable {
    enum ReadError: Error { case unreadable, tooLarge, invalidText }
    static let maximumBytes = 64 * 1024
    static let previewLimit = 100

    struct Changes: Sendable {
        var count = 0
        var preview: [String] = []

        mutating func append(_ line: Data) {
            count += 1
            if preview.count < HostsComparison.previewLimit {
                preview.append(String(decoding: line, as: UTF8.self))
            }
        }
    }

    let added: Changes
    let removed: Changes

    static func compare(before: URL, after: URL) throws -> Self {
        let older = try lines(from: before)
        let newer = try lines(from: after)
        return Self(added: difference(newer, from: older), removed: difference(older, from: newer))
    }

    private static func lines(from url: URL) throws -> [Data] {
        guard url.isFileURL else { throw ReadError.unreadable }
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw ReadError.unreadable }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var initial = stat()
        guard fstat(descriptor, &initial) == 0, initial.st_mode & S_IFMT == S_IFREG else {
            throw ReadError.unreadable
        }
        guard initial.st_size <= maximumBytes else { throw ReadError.tooLarge }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else { throw ReadError.tooLarge }
        var final = stat()
        guard fstat(descriptor, &final) == 0, final.st_size == data.count,
              initial.st_size == final.st_size,
              initial.st_mtimespec.tv_sec == final.st_mtimespec.tv_sec,
              initial.st_mtimespec.tv_nsec == final.st_mtimespec.tv_nsec,
              initial.st_ctimespec.tv_sec == final.st_ctimespec.tv_sec,
              initial.st_ctimespec.tv_nsec == final.st_ctimespec.tv_nsec else {
            throw ReadError.unreadable
        }
        guard let text = String(data: data, encoding: .utf8),
              text.unicodeScalars.allSatisfy({ scalar in
                  let category = scalar.properties.generalCategory
                  return scalar == "\t" || scalar == "\n" || scalar == "\r"
                      || (category != .control && category != .format
                          && category != .lineSeparator && category != .paragraphSeparator)
              }) else { throw ReadError.invalidText }

        return text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }).compactMap { line in
            let start = line.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = start.first, first != "#" else { return nil }
            return Data(line.utf8)
        }
    }

    private static func difference(_ lines: [Data], from other: [Data]) -> Changes {
        var available = other.reduce(into: [Data: Int]()) { $0[$1, default: 0] += 1 }
        var changes = Changes()
        for line in lines {
            if let remaining = available[line], remaining > 0 {
                available[line] = remaining - 1
            } else {
                changes.append(line)
            }
        }
        return changes
    }
}
