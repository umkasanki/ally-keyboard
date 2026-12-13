//
//  FullScreenVideo.swift
//  AllyKeyboard
//
//  Is a film playing full screen right now? Two signs, both needed:
//
//  1. Something holds a "keep the display on" power assertion. Players and
//     browsers take one while video plays and drop it on pause (Chrome names it
//     "Video Wake Lock").
//  2. That same process shows a window the size of a whole screen.
//
//  The second sign is what tells a player from a keep-awake tool: Amphetamine
//  holds the same assertion all day, but has no full-screen window. Safari's
//  video plays in a WebKit helper process with no windows of its own, so for a
//  WebKit helper the front application's windows count instead.
//
//  Read on 2026-12-13 from Chrome playing a film full screen: assertion
//  NoDisplaySleepAssertion "Video Wake Lock" held by Google Chrome, gone on
//  pause; a layer-0 window of exactly the screen's size.
//

import AppKit
import IOKit.pwr_mgt

enum FullScreenVideo {

    /// The assertion types that keep the display awake.
    private static let displayAssertions: Set<String> = [
        "NoDisplaySleepAssertion", "PreventUserIdleDisplaySleep",
    ]

    static func isPlaying() -> Bool {
        let holders = displayAwakeHolders()
        guard !holders.isEmpty else { return false }
        let fullScreen = fullScreenWindowOwners()
        guard !fullScreen.isEmpty else { return false }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for (pid, name) in holders {
            if fullScreen.contains(pid) { return true }
            if name.hasPrefix("com.apple.WebKit"), let front, fullScreen.contains(front) { return true }
        }
        return false
    }

    /// Processes holding a display assertion, with their names.
    private static func displayAwakeHolders() -> [(pid_t, String)] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
              let byProcess = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var holders: [(pid_t, String)] = []
        for (pid, assertions) in byProcess {
            for assertion in assertions {
                guard let type = assertion["AssertType"] as? String,
                      displayAssertions.contains(type) else { continue }
                holders.append((pid.int32Value, assertion["Process Name"] as? String ?? ""))
                break
            }
        }
        return holders
    }

    /// Processes with an ordinary (layer 0) window the size of one of the screens.
    private static func fullScreenWindowOwners() -> Set<pid_t> {
        let sizes = NSScreen.screens.map { $0.frame.size }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return [] }
        var owners = Set<pid_t>()
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { continue }
            if sizes.contains(where: { abs($0.width - width) < 2 && abs($0.height - height) < 2 }) {
                owners.insert(pid)
            }
        }
        return owners
    }
}
