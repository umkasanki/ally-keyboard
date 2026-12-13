//
//  FullScreenVideo.swift
//  AllyKeyboard
//
//  Is a film playing full screen right now? Two signs, both needed:
//
//  1. Something holds a "keep the display on" power assertion. Players and
//     browsers take one while video plays and drop it on pause (Chrome names it
//     "Video Wake Lock").
//  2. That same process shows a window covering a whole screen: exactly the
//     screen, or, on a display with a camera notch, the screen below the notch.
//
//  The second sign is what tells a player from a keep-awake tool: Amphetamine
//  holds the same assertion all day, but has no full-screen window. Safari's
//  video plays in a WebKit helper process with no windows of its own, so for a
//  WebKit helper the windows of Safari, if it is the front app, count instead.
//
//  What it cannot tell: a browser playing a video in an ordinary window while
//  another of its windows is full screen reads as a film.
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
        let front = NSWorkspace.shared.frontmostApplication
        let frontIsSafari = front?.bundleIdentifier?.hasPrefix("com.apple.Safari") == true
        for (pid, name) in holders {
            if fullScreen.contains(pid) { return true }
            if name.hasPrefix("com.apple.WebKit"), frontIsSafari,
               let front, fullScreen.contains(front.processIdentifier) { return true }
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

    /// Processes with an ordinary (layer 0) window covering one of the screens.
    private static func fullScreenWindowOwners() -> Set<pid_t> {
        // Window bounds are in global display coordinates: origin at the top
        // left of the main display, y down. NSScreen frames have y up.
        guard let mainHeight = NSScreen.screens.first?.frame.maxY else { return [] }
        let screens: [(full: CGRect, belowNotch: CGRect)] = NSScreen.screens.map { screen in
            let f = screen.frame
            let full = CGRect(x: f.minX, y: mainHeight - f.maxY, width: f.width, height: f.height)
            let notch = screen.safeAreaInsets.top
            let below = CGRect(x: full.minX, y: full.minY + notch, width: full.width, height: full.height - notch)
            return (full, below)
        }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return [] }
        var owners = Set<pid_t>()
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let dict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict) else { continue }
            if screens.contains(where: { matches(bounds, $0.full) || matches(bounds, $0.belowNotch) }) {
                owners.insert(pid)
            }
        }
        return owners
    }

    private static func matches(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2
            && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}
