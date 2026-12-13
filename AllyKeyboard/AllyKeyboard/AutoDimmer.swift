//
//  AutoDimmer.swift
//  AllyKeyboard
//
//  Fades the keyboard and the launcher almost away when they are not needed,
//  in one of two ways. Both asked for on 2026-12-13, with a 0.3 s transition.
//
//  Inactive: the pointer has not moved for a while (5 minutes unless set
//  otherwise in Settings), so nobody is at the Mac.
//  Any movement brings them back at once. A head pointer never holds perfectly
//  still, so movement under a few points does not count.
//
//  Film: a video plays full screen. Movement no longer counts — the pointer
//  is moved to pause or seek without wanting the keyboard. Only the pointer on
//  one of this app's windows brings them back; 30 s after it last was there
//  they fade again. Leaving full screen, or pausing, brings them back.
//
//  It only decides *when*; `onChange` does the fading.
//

import AppKit

final class AutoDimmer {

    /// How visible a faded window stays: enough to find it, not enough to see it.
    static let fadedAlpha: CGFloat = 0.1
    static let transition: TimeInterval = 0.3
    /// During a film: how long after the pointer last was on our windows they fade again.
    static let videoDelay: TimeInterval = 30
    /// Otherwise: how long the pointer must stay still. Set from Settings.
    var idleDelay: TimeInterval = 5 * 60 { didSet { if tick != nil { everySecond() } } }
    /// Movement smaller than this (points) is a head pointer's tremor, not use.
    static let idleTolerance: CGFloat = 3

    /// Called with true to fade, false to show.
    var onChange: ((Bool) -> Void)?

    private(set) var isDimmed = false
    /// A film is playing full screen (and the video fade is on).
    private(set) var isVideoPlaying = false

    var fadesDuringVideo = false { didSet { update() } }
    var fadesWhenIdle = false {
        didSet {
            // Switched on just now: the stillness counts from now, not from
            // whenever the pointer last moved while it was off.
            if fadesWhenIdle, !oldValue { restartIdle() }
            update()
        }
    }

    private var lastOnUs = Date.distantPast
    private var stillSince = Date()
    private var stillAt = NSEvent.mouseLocation
    private var tick: Timer?
    private var monitors: [Any] = []
    private var spaceObserver: NSObjectProtocol?

    // Cost: nothing polls the pointer quickly. Movement arrives as events, only
    // while the mouse moves, and each costs a distance check (a window hit test
    // during a film). Everything else — is a film playing, has the time run
    // out — is one check a second, on a timer the system may coalesce. That
    // check also looks at where the pointer is, for movement no event reports:
    // a pointer warped by a driver, or moved over this app's own windows.

    /// Start or stop watching to match the two settings.
    private func update() {
        let wanted = fadesDuringVideo || fadesWhenIdle
        if wanted, tick == nil {
            restartIdle()
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.everySecond() }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            tick = timer
            let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
            if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
                self?.pointerMoved()
            }) { monitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
                self?.pointerMoved(); return event
            }) { monitors.append(local) }
            // Entering or leaving full screen is checked at once, not up to a second later.
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.everySecond() }
        } else if !wanted, tick != nil {
            tick?.invalidate(); tick = nil
            monitors.forEach(NSEvent.removeMonitor); monitors = []
            if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
            spaceObserver = nil
        }
        everySecond()
    }

    private func everySecond() {
        setVideoPlaying(fadesDuringVideo && FullScreenVideo.isPlaying())
        let now = Date()
        if isVideoPlaying {
            // Resting on our window without moving still counts as using it.
            if pointerOnUs() { lastOnUs = now }
            setDimmed(now.timeIntervalSince(lastOnUs) >= Self.videoDelay)
        } else if fadesWhenIdle {
            pointerMoved()
            if now.timeIntervalSince(stillSince) >= idleDelay { setDimmed(true) }
        } else {
            setDimmed(false)
        }
    }

    private func pointerMoved() {
        if isVideoPlaying {
            guard pointerOnUs() else { return }
            lastOnUs = Date()
            setDimmed(false)
        } else if fadesWhenIdle {
            let mouse = NSEvent.mouseLocation
            guard hypot(mouse.x - stillAt.x, mouse.y - stillAt.y) > Self.idleTolerance else { return }
            restartIdle()
            setDimmed(false)
        }
    }

    /// On one of this app's windows in the current space. Not the menu bar
    /// item: its window sits along the top edge, where a film's controls are.
    private func pointerOnUs() -> Bool {
        let mouse = NSEvent.mouseLocation
        return NSApp.windows.contains {
            $0.isVisible && $0.isOnActiveSpace && $0.frame.contains(mouse)
                && !String(describing: type(of: $0)).contains("StatusBar")
        }
    }

    private func setVideoPlaying(_ playing: Bool) {
        guard playing != isVideoPlaying else { return }
        isVideoPlaying = playing
        // The film has just started: fade now, unless the pointer is here.
        // It has just stopped: show, and idle counts from now, not from before.
        if playing {
            lastOnUs = .distantPast
        } else {
            restartIdle()
            setDimmed(false)
        }
    }

    private func restartIdle() {
        stillSince = Date()
        stillAt = NSEvent.mouseLocation
    }

    private func setDimmed(_ dimmed: Bool) {
        guard dimmed != isDimmed else { return }
        isDimmed = dimmed
        onChange?(dimmed)
    }
}
