// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Darwin
struct Sample: Codable { let iteration: Int; let elapsed: Double; let visited: Int; let groups: Int; let scanSeconds: Double }
struct Evidence: Codable { var status: String; let duration: Double; let root: String; var samples: [Sample] }
guard CommandLine.arguments.count == 4 else { fatalError("usage: owned-documents output duration-seconds") }
let root = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL.resolvingSymlinksInPath()
let output = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
let duration = Double(CommandLine.arguments[3])!
guard root.path.contains("/phase-three-qa/home/owned_long_path_"), root.lastPathComponent == "Documents", duration >= 60, duration <= 86400 else { fatalError("owned fixture root/duration required") }
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let cache = ScanCache(directory: output.appendingPathComponent("cache"))
let start = ProcessInfo.processInfo.systemUptime
var evidence = Evidence(status: "running", duration: duration, root: root.path, samples: [])
func save() throws { try JSONEncoder().encode(evidence).write(to: output.appendingPathComponent("evidence.json"), options: .atomic) }
do {
 repeat {
  let scanStart = ProcessInfo.processInfo.systemUptime
  let context = ScanContext()
  let groups = DuplicateFinder.scan(roots: [root], context: context)
  guard context.snapshot.issueCount == 0 && !context.isCancelled, groups.count == 2, groups.allSatisfy({ $0.items.count == 2 }), groups.flatMap(\.items).filter(\.recommended).count == 2 else { throw NSError(domain: "UnexpectedOwnedScan", code: 1) }
  let report = ScanReport(value: groups, context: context)
  try await cache.save(report, key: .duplicates, configuration: "longrun", exclusions: report.exclusions)
  let loaded = try await cache.load([CleanGroup].self, key: .duplicates, configuration: "longrun", exclusions: report.exclusions)
  guard loaded?.value.count == 2 else { throw NSError(domain: "CacheRoundtrip", code: 2) }
  let cancelled = ScanContext(); cancelled.cancel()
  guard DuplicateFinder.scan(roots: [root], context: cancelled).isEmpty else { throw NSError(domain: "CancelledWork", code: 3) }
  let now = ProcessInfo.processInfo.systemUptime
  evidence.samples.append(Sample(iteration: evidence.samples.count + 1, elapsed: now - start, visited: context.snapshot.inspected, groups: groups.count, scanSeconds: now - scanStart))
  try save()
  let remaining = duration - (ProcessInfo.processInfo.systemUptime - start)
  if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(min(60, remaining) * 1_000_000_000)) }
 } while ProcessInfo.processInfo.systemUptime - start < duration
 evidence.status = "passed"; try save(); print("PASS longrun", evidence.samples.count, "cycles", ProcessInfo.processInfo.systemUptime - start)
} catch { evidence.status = "failed: " + String(describing: error); try? save(); print(evidence.status); exit(1) }
