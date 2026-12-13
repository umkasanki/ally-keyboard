//
//  VideoDimmer.swift
//  AllyKeyboard
//
//  While a film plays full screen, the keyboard and the launcher fade almost
//  away so they do not sit on the picture. The pointer on any of this app's
//  windows brings them back at once; 30 s after it last was there they fade
//  again. Leaving full screen, or pausing, brings them back for good.
//  Asked for on 2026-12-13, with a 0.3 s transition both ways.
//
//  It only decides *when*; `onChange` does the fading.
//

import AppKit

final class VideoDimmer {

    /// How visible a faded window stays: enough to find it, not enough to see it.
    static let fadedAlpha: CGFloat = 0.1
    static let transition: TimeInterval = 0.3
    /// How long after the pointer last was on the keyboard it fades again.
    static let idleDelay: TimeInterval = 30

    /// Called with true to fade, false to show.
    var onChange: ((Bool) -> Void)?

    private(set) var isDimmed = false
    private var videoPlaying = false
    private var lastActivity = Date.distantPast
    private var videoCheck: Timer?
    private var pointerCheck: Timer?
    private var spaceObserver: NSObjectProtocol?

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            isEnabled ? start() : stop()
        }
    }

    private func start() {
        // Once a second is quick enough to follow play and pause; a change of
        // space (entering or leaving full screen) is checked at once.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.checkVideo() }
        RunLoop.main.add(timer, forMode: .common)
        videoCheck = timer
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.checkVideo() }
        checkVideo()
    }

    private func stop() {
        videoCheck?.invalidate(); videoCheck = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        setVideoPlaying(false)
    }

    private func checkVideo() { setVideoPlaying(FullScreenVideo.isPlaying()) }

    private func setVideoPlaying(_ playing: Bool) {
        guard playing != videoPlaying else { return }
        videoPlaying = playing
        if playing {
            // The film has just started: fade now, unless the pointer is here.
            lastActivity = .distantPast
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.checkPointer() }
            RunLoop.main.add(timer, forMode: .common)
            pointerCheck = timer
            checkPointer()
        } else {
            pointerCheck?.invalidate(); pointerCheck = nil
            setDimmed(false)
        }
    }

    /// Ten times a second while a film plays: is the pointer on one of our windows?
    private func checkPointer() {
        let mouse = NSEvent.mouseLocation
        let onUs = NSApp.windows.contains { $0.isVisible && $0.frame.contains(mouse) }
        if onUs {
            lastActivity = Date()
            setDimmed(false)
        } else if Date().timeIntervalSince(lastActivity) >= Self.idleDelay {
            setDimmed(true)
        }
    }

    private func setDimmed(_ dimmed: Bool) {
        guard dimmed != isDimmed else { return }
        isDimmed = dimmed
        onChange?(dimmed)
    }
}
