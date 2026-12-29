// Copyright (C) 2026 Ahmed Elsabbagh
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AppKit
import Carbon

@main
struct Checks {
    @MainActor static func main() {
        var count = 0, failures = 0
        func check(_ ok: Bool, _ label: String) {
            count += 1
            if !ok { failures += 1; print("FAIL \(label)") }
        }
        func event(_ reason: NSAppleEventDescriptor? = nil, eventClass: AEEventClass = AEEventClass(kCoreEventClass),
                   id: AEEventID = AEEventID(kAEQuitApplication)) -> NSAppleEventDescriptor {
            let e = NSAppleEventDescriptor(eventClass: eventClass, eventID: id, targetDescriptor: nil,
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if let reason { e.setParam(reason, forKeyword: AEKeyword(kAEQuitReason)) }
            return e
        }
        let lifetime = AppLifetime()
        check(!lifetime.explicitExitRequested, "fresh launch is resident")
        check(!lifetime.shouldTerminate(event: nil), "ordinary terminate without an event is rejected")
        check(!lifetime.shouldTerminate(event: event()), "plain Dock/Apple-event Quit does not terminate")
        for reason in [kAEQuitAll, kAEShutDown, kAERestart, kAEReallyLogOut] {
            check(lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(enumCode: OSType(reason)))), "documented session reason \(reason) is allowed")
            check(lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(typeCode: OSType(reason)))), "type-coded session reason \(reason) is allowed")
        }
        check(!lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(enumCode: OSType(kAEOpenDocuments)))), "unknown reason cannot authorize ordinary exit")
        check(lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(int32: Int32(kAEShutDown)))), "integer-coded documented session reason passes through")
        check(!lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(int32: 0))), "unknown integer reason still cannot quit")
        let attributed = event()
        attributed.setAttribute(NSAppleEventDescriptor(typeCode: OSType(kAEShutDown)), forKeyword: AEKeyword(kAEQuitReason))
        check(lifetime.shouldTerminate(event: attributed), "session reason carried as event attribute passes through")
        check(!lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(enumCode: OSType(kAEShutDown)), eventClass: 0)), "wrong event class cannot authorize exit")
        check(!lifetime.shouldTerminate(event: event(NSAppleEventDescriptor(enumCode: OSType(kAEShutDown)), id: AEEventID(kAEOpenApplication))), "wrong event ID cannot authorize exit")
        var terminations = 0, observedIntent = false
        lifetime.requestExit {
            observedIntent = lifetime.explicitExitRequested
            terminations += 1
        }
        check(terminations == 1 && observedIntent, "explicit button sets intent before one termination call")
        check(lifetime.shouldTerminate(event: nil), "explicit button authorizes real app termination")
        let fresh = AppLifetime()
        check(!fresh.shouldTerminate(event: nil), "exit intent does not persist across launches")
        var reopens = 0
        fresh.registerReopen { reopens += 1 }
        fresh.reopen()
        check(reopens == 1 && !fresh.explicitExitRequested, "reopening invokes scene action without exit intent")
        fresh.registerReopen { reopens += 10 }
        fresh.reopen()
        check(reopens == 11, "latest scene bridge replaces rather than duplicates the callback")
        var settings = 0
        fresh.openSettings()
        fresh.registerSettings { settings += 1 }
        fresh.openSettings()
        check(settings == 1 && reopens == 11, "settings use their own scene action")
        check(LoginLaunch.needsRepair(recorded: "/gone/Sweeply", exists: { _ in false }), "a login agent for a moved app is repaired")
        check(!LoginLaunch.needsRepair(recorded: "/kept/Sweeply", exists: { _ in true }), "a login agent for an existing copy is left alone")
        let agent = LoginLaunch.agent(executable: "/owned/test/Sweeply")
        check(agent["KeepAlive"] == nil, "no keepalive daemon can respawn the app after explicit/forced exit")
        print("\(count) checks, \(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
