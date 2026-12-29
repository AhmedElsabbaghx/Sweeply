// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
var checks = 0, failures = 0
func expect(_ condition: Bool, _ name: String) { checks += 1; if condition { print("PASS", name) } else { failures += 1; print("FAIL", name) } }
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".finder-replies-" + UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
@MainActor
func trial(_ name: String, action: @escaping (URL, URL) throws -> TrashService.FinderReply, expected: JournalEntry.Status, unchanged: Bool) async throws {
 let caseRoot = root.appendingPathComponent(name);try FileManager.default.createDirectory(at: caseRoot, withIntermediateDirectories: true)
 let file = caseRoot.appendingPathComponent("owned.txt");try Data("owned fixture".utf8).write(to:file)
 let journal = OperationJournal(directory:caseRoot.appendingPathComponent("history"))
 var callbackError: Error?
 let result = await TrashService.moveToTrashWithFinder([CleanItem(url:file,size:13)], journal:journal, recycle:{ _ in
  do { return try action(file,caseRoot) } catch { callbackError=error;return .init(destination:nil,error:"fixture error") }
 })
 if let callbackError { throw callbackError }
 let entries = try journal.listing().entries
 expect(result.trashed.isEmpty, name + " never invents confirmed move")
 expect(expected == .failed ? result.failed.count == 1 && result.uncertain.isEmpty : result.uncertain.count == 1 && result.failed.isEmpty, name + " separates refusal from uncertainty")
 expect(entries.count==1 && entries.first?.status==expected, name + " persists correct certainty")
 expect(entries.first?.canRestore==false, name + " offers no automatic restore without destination")
 if unchanged { expect(try Data(contentsOf:file)==Data("owned fixture".utf8),name + " preserves unchanged source") }
}
try await trial("command-denied",action:{ _,_ in .init(destination:nil,error:"denied") },expected:.failed,unchanged:true)
try await trial("empty-reply",action:{ _,_ in .init(destination:nil,error:nil) },expected:.failed,unchanged:true)
try await trial("moved-then-reply-error",action:{ file,base in try FileManager.default.moveItem(at:file,to:base.appendingPathComponent("owned-stash"));return .init(destination:nil,error:"reply failed") },expected:.planned,unchanged:false)
try await trial("changed-source",action:{ file,_ in try Data("edited fixture".utf8).write(to:file);return .init(destination:nil,error:"reply failed") },expected:.planned,unchanged:false)
try await trial("outside-trash",action:{ file,base in let dst=base.appendingPathComponent("owned-stash");try FileManager.default.moveItem(at:file,to:dst);return .init(destination:dst,error:nil) },expected:.planned,unchanged:false)
try await trial("unchanged-with-path-reply",action:{ _,_ in .init(destination:TrashService.trashURL.appendingPathComponent("no-file-is-created"),error:nil) },expected:.failed,unchanged:true)
try await trial("trash-root-reply",action:{ file,base in try FileManager.default.moveItem(at:file,to:base.appendingPathComponent("owned-stash"));return .init(destination:TrashService.trashURL,error:nil) },expected:.planned,unchanged:false)
try await trial("non-file-reply",action:{ file,base in try FileManager.default.moveItem(at:file,to:base.appendingPathComponent("owned-stash"));return .init(destination:URL(string:"https://invalid.example/owned")!,error:nil) },expected:.planned,unchanged:false)
// No real Trash or Finder call occurs above; the injected command touches only its case root.
try FileManager.default.removeItem(at:root)
print("\(checks) checks, \(failures) failures")
exit(failures==0 ? 0:1)
