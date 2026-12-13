//
//  ViewController.swift
//  AllyKeyboard
//

import Cocoa
import AllyKeyboardCore

extension NSColor {
    /// The appearance every colour in this keyboard is resolved in.
    ///
    /// Dark is a requirement here, not a preference: the keyboard is read at a
    /// glance while being aimed at with a head tracker, and it must not change
    /// under the user because the rest of the desktop did.
    static let keyboardAppearance = NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()

    /// Resolve to a `CGColor` in that appearance, never in the view's.
    ///
    /// This used to resolve against `view.effectiveAppearance`, on the reasoning
    /// that it would stay correct even if the app stopped forcing dark. Measured
    /// 2026-10-09: launched while the desktop was light, the window frame and the
    /// bars came up light anyway, and switching the desktop back to dark did not
    /// repair them — a `CGColor` in a layer never re-resolves. Asking for the dark
    /// variant outright removes both failures, because nothing is left to depend on.
    var darkCGColor: CGColor {
        var resolved = cgColor
        NSColor.keyboardAppearance.performAsCurrentDrawingAppearance { resolved = self.cgColor }
        return resolved
    }

    /// The same, as an `NSColor`, for the places AppKit resolves on our behalf.
    /// `NSWindow.backgroundColor` keeps the dynamic colour and resolves it when it
    /// draws, so it has to be handed one that is already decided.
    var darkResolved: NSColor {
        var out = self
        NSColor.keyboardAppearance.performAsCurrentDrawingAppearance {
            out = usingColorSpace(.sRGB) ?? self
        }
        return out
    }
}

// MARK: - CustomStatusBar

/// The keyboard's root view.
///
/// **The pointer over it is whatever the application underneath asked for**,
/// and there is nothing to be done about that: macOS draws the cursor of the
/// active application and of no other, and this one is a non-activating panel
/// so that a key press does not take focus from the document. Every way of
/// setting the cursor from an inactive application was measured and found inert
/// on 2026-09-27 — `NSCursor.set`, cursor rects, `cursorUpdate:`, and the
/// private `SLSSetSystemDefinedCursor`, which reports success and changes
/// nothing. Taking the front genuinely does work and shipped for a week; it was
/// removed on 2026-10-03 because the price was documents losing their focused
/// field while the pointer rested on the keys. `PLAN.md` has the whole account,
/// so that it is not attempted a third time.
/// An NSButton that shows a pointing-hand cursor on hover.
final class PointerButton: NSButton {
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking = tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { if !KeyButton.isDraggingWindow { NSCursor.pointingHand.set() } }
    override func mouseExited (with event: NSEvent) { if !KeyButton.isDraggingWindow { NSCursor.arrow.set() } }
}

final class CustomStatusBar: NSView {

    private let titleIcon   = NSImageView()
    private let minimizeBtn = PointerButton()

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = AppConfig.Colors.statusBarBg.darkCGColor
        setupTitle()
        setupMinimizeButton()
        var constraints: [NSLayoutConstraint] = [
            titleIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleIcon.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.50),
            minimizeBtn.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.5),
            minimizeBtn.widthAnchor.constraint(equalTo: minimizeBtn.heightAnchor, multiplier: 3),
            minimizeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            minimizeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ]
        // Keep the glyph's aspect ratio (3-row keyboard is wider than tall).
        if let image = titleIcon.image, image.size.height > 0 {
            let aspect = image.size.width / image.size.height
            constraints.append(titleIcon.widthAnchor.constraint(equalTo: titleIcon.heightAnchor, multiplier: aspect))
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func setupTitle() {
        titleIcon.translatesAutoresizingMaskIntoConstraints = false
        titleIcon.imageScaling = .scaleProportionallyUpOrDown
        if let image = NSImage(named: "keyboard-glyph") {
            image.isTemplate = true
            titleIcon.image = image
            titleIcon.contentTintColor = NSColor(white: 1.0, alpha: 1.0)
        }
        addSubview(titleIcon)
    }

    private func setupMinimizeButton() {
        minimizeBtn.isBordered             = false
        minimizeBtn.wantsLayer             = true
        minimizeBtn.layer?.cornerRadius    = 6
        minimizeBtn.layer?.backgroundColor = NSColor.systemYellow.cgColor
        minimizeBtn.layer?.masksToBounds   = true
        minimizeBtn.translatesAutoresizingMaskIntoConstraints = false
        minimizeBtn.title = ""
        minimizeBtn.target = self
        minimizeBtn.action = #selector(minimizeTapped)
        addSubview(minimizeBtn)
    }

    @objc private func minimizeTapped() { (NSApp.delegate as? AppDelegate)?.hideKeyboard() }

    private var dragStart: NSPoint = .zero
    private var winOrigin: NSPoint = .zero
    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        winOrigin = window?.frame.origin ?? .zero
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        KeyButton.isDraggingWindow = true
        let now = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: winOrigin.x + now.x - dragStart.x, y: winOrigin.y + now.y - dragStart.y))
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) { KeyButton.isDraggingWindow = false; NSCursor.arrow.set() }
    override var mouseDownCanMoveWindow: Bool { false }
}

// MARK: - DragHandle

private class DragHandle: NSView {

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = AppConfig.Colors.dragBarBg.darkCGColor
    }

    override func draw(_ dirtyRect: NSRect) {
        let dotDiameter: CGFloat = 6
        let dotGap:      CGFloat = 8
        let totalWidth = 3 * dotDiameter + 2 * dotGap
        var x = (bounds.width - totalWidth) / 2
        let y = (bounds.height - dotDiameter) / 2

        NSColor(white: 1.0, alpha: 0.5).setFill()
        for _ in 0..<3 {
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: dotDiameter, height: dotDiameter)).fill()
            x += dotDiameter + dotGap
        }
    }

    private var dragStart: NSPoint = .zero
    private var winOrigin: NSPoint = .zero
    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        winOrigin = window?.frame.origin ?? .zero
    }
    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        KeyButton.isDraggingWindow = true
        let now = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: winOrigin.x + now.x - dragStart.x, y: winOrigin.y + now.y - dragStart.y))
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) { KeyButton.isDraggingWindow = false; NSCursor.arrow.set() }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = (NSApp.delegate as? AppDelegate)?.makeContextMenu() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
}

// MARK: - KeyButton

/// Custom keyboard key with dark styling, hover highlight, and red press feedback.
final class KeyButton: NSButton {

    private var isHovered = false
    var isActive = false { didSet { updateBackground() } }
    /// Chosen with the arrow keys (a suggestion row): lit as under the pointer.
    var isPicked = false { didSet { updateBackground() } }
    /// Overrides the resting background (e.g. suggestion rows blend into the keyboard bg).
    var normalColorOverride: NSColor? { didSet { updateBackground() } }
    /// Told when the pointer comes onto the key (true) and leaves it (false) —
    /// for a face drawn as an attributed title, which the glyph dimming does not
    /// reach: the balloon's rows brighten their text this way.
    var onHoverChange: ((Bool) -> Void)?

    /// Secondary symbol drawn in the top-right corner of the key (e.g. shifted character).
    var secondaryText: String? { didSet { needsDisplay = true; updateGlyphOffset() } }
    var secondaryFontSize: CGFloat = 8 { didSet { updateGlyphOffset() } }
    /// Character to send when Shift is active (overrides uppercased keyID for punctuation)
    var shiftedChar: String?
    /// When set, the key always types this literal string, regardless of the active layout.
    var literalChar: String?
    /// A Show Phrases key's own list; nil shows the list kept in Settings.
    var phrases: [String]?
    /// A key with a second icon: both faces, and where on the keyboard it is,
    /// so the face it shows outlasts the keyboard being built again.
    var faces: (first: (NSView, CGFloat), second: (NSView, CGFloat))?
    var place = ""

    /// The text glyph, when the glyph is text — see `setKeyText`.
    private(set) var glyphLabel: NSTextField?

    /// A dimmed glyph (text/icon) hosted in a subview so its brightness can animate.
    private var glyphView: NSView?
    private var restGlyphAlpha: CGFloat = 1.0
    private var isPressed = false

    /// When true, dragging the key (beyond a small threshold) moves the keyboard window
    /// instead of typing; a plain click still types. Set for main keyboard keys only.
    var movesWindowOnDrag = false
    private var dragStartScreen: NSPoint = .zero
    private var windowOriginAtDown: NSPoint = .zero
    private var didDrag = false
    private let dragThreshold: CGFloat = 4
    /// When a key-drag last moved the window. A head tracker ends a drag-select with a
    /// synthetic click at the release point — this lets `keyPressed` ignore that stray click.
    static var lastWindowDragEnd: Date = .distantPast
    /// True while the window is being dragged (by a key or a panel) — hover handlers
    /// must not reset the cursor so the "grabbing" cursor holds.
    static var isDraggingWindow = false

    override init(frame: NSRect) { super.init(frame: frame); configure() }
    required init?(coder: NSCoder) { super.init(coder: coder); configure() }

    private var overlayLabel: NSTextField?

    /// Show `text` in place of the key's own face — the F-key a top-row key
    /// is while fn is held — or, with nil, the face again.
    func showOverlay(_ text: String?, fontSize: CGFloat) {
        overlayLabel?.removeFromSuperview()
        overlayLabel = nil
        glyphView?.isHidden = text != nil
        guard let text else { return }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: fontSize, weight: .regular)
        label.textColor = .white
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     label.centerYAnchor.constraint(equalTo: centerYAnchor)])
        overlayLabel = label
    }

    /// Host a glyph that rests dimmed and brightens to full on hover/press.
    func installGlyph(_ view: NSView, restAlpha: CGFloat) {
        title = ""            // hide the button's own default title/image behind the glyph
        image = nil
        glyphView?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let cx = view.centerXAnchor.constraint(equalTo: centerXAnchor)
        let cy = view.centerYAnchor.constraint(equalTo: centerYAnchor)
        NSLayoutConstraint.activate([cx, cy])
        glyphCenterX = cx
        glyphCenterY = cy
        glyphView = view
        glyphLabel = view as? NSTextField
        restGlyphAlpha = restAlpha
        updateGlyphAlpha(animated: false)
        updateGlyphOffset()
    }

    private var glyphCenterX: NSLayoutConstraint?
    private var glyphCenterY: NSLayoutConstraint?

    /// While the small symbol sits in the top-right corner, the main glyph steps
    /// down and to the left so the two do not touch; with no corner symbol (or
    /// with Shift held, when the symbol has become the face) it stays centred.
    private func updateGlyphOffset() {
        let shift: CGFloat = secondaryText == nil ? 0 : (secondaryFontSize * 0.3).rounded()
        glyphCenterX?.constant = -shift
        glyphCenterY?.constant = shift
    }

    /// Set the key's text wherever it actually lives.
    ///
    /// A key's text is a label hosted in a subview, not the button's own title,
    /// so that its brightness can be animated. Relabelling for a new keyboard
    /// layout therefore has to go through here, or it would set a title nobody
    /// draws.
    func setKeyText(_ text: String) {
        if let glyphLabel {
            glyphLabel.stringValue = text
        } else {
            title = text
        }
    }

    /// How bright the key rests. Hover and press still take it to full.
    func setRestAlpha(_ alpha: CGFloat) {
        guard restGlyphAlpha != alpha else { return }
        restGlyphAlpha = alpha
        updateGlyphAlpha(animated: false)
    }

    private func updateGlyphAlpha(animated: Bool) {
        guard let glyphView = glyphView else { return }
        let target: CGFloat = (isHovered || isPressed) ? 1.0 : restGlyphAlpha
        if animated {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; glyphView.animator().alphaValue = target }
        } else {
            glyphView.alphaValue = target
        }
    }

    // Keep the whole key clickable; the glyph subview is decorative.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) != nil ? self : nil
    }


    private func configure() {
        wantsLayer = true
        layer?.cornerRadius = AppConfig.Layout.keyCornerRadius
        layer?.masksToBounds = true
        isBordered = false
        contentTintColor = .white
        updateBackground()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas
            .filter { $0.owner === self }
            .forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true;  updateBackground(); updateGlyphAlpha(animated: true); onHoverChange?(true)
        if !KeyButton.isDraggingWindow { NSCursor.pointingHand.set() }
    }
    override func mouseExited (with event: NSEvent) {
        isHovered = false; updateBackground(); updateGlyphAlpha(animated: true); onHoverChange?(false)
        if !KeyButton.isDraggingWindow { NSCursor.arrow.set() }
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        isPressed = flag
        updateGlyphAlpha(animated: true)
        if flag {
            layer?.backgroundColor = AppConfig.Colors.keyPressed.darkCGColor
        } else {
            updateBackground()
        }
    }

    // Drag-to-move: press + drag past the threshold moves the window (manual move so the
    // "grabbing" cursor holds); a plain click types.
    override func mouseDown(with event: NSEvent) {
        guard movesWindowOnDrag else { super.mouseDown(with: event); return }
        didDrag = false
        dragStartScreen = NSEvent.mouseLocation
        windowOriginAtDown = window?.frame.origin ?? .zero
        highlight(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard movesWindowOnDrag else { super.mouseDragged(with: event); return }
        let now = NSEvent.mouseLocation
        let dx = now.x - dragStartScreen.x, dy = now.y - dragStartScreen.y
        if !didDrag, abs(dx) > dragThreshold || abs(dy) > dragThreshold {
            didDrag = true
            KeyButton.isDraggingWindow = true
            highlight(false)
        }
        if didDrag {
            window?.setFrameOrigin(NSPoint(x: windowOriginAtDown.x + dx, y: windowOriginAtDown.y + dy))
            NSCursor.closedHand.set()           // hold the "grabbing" cursor throughout
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard movesWindowOnDrag else { super.mouseUp(with: event); return }
        highlight(false)
        if didDrag {
            KeyButton.isDraggingWindow = false
            KeyButton.lastWindowDragEnd = Date()
            NSCursor.pointingHand.set()         // back to the hover cursor
        } else {
            performClick(nil)                   // real click — type / toggle
        }
    }

    private func updateBackground() {
        let normal = normalColorOverride ?? AppConfig.Colors.keyNormal
        let bg = isActive ? AppConfig.Colors.keyActive : (isHovered || isPicked) ? AppConfig.Colors.keyHover : normal
        layer?.backgroundColor = bg.darkCGColor
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let text = secondaryText else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: secondaryFontSize, weight: .light),
            .foregroundColor: NSColor(white: 1.0, alpha: 0.75)   // was 0.5: too dim to read at this size
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        // Top-right corner: x from right edge, y from top edge (flipped: y=0 is top in draw)
        let margin: CGFloat = 3
        let x = bounds.width  - size.width  - margin
        let y = margin
        str.draw(at: NSPoint(x: x, y: y))
    }
}

// MARK: - ViewController

class ViewController: NSViewController {

    // MARK: - Key definition

    private struct Key {
        let id:              String      // used for key simulation (CGEvent)
        let title:           String      // primary label on the key face
        let secondary:       String?     // secondary label (top-left, small) — e.g. shifted symbol
        let image:           String?     // SF Symbol — overrides title when set
        let widthMultiplier: CGFloat     // 1.0 = standard key width
        let fontScale:       CGFloat     // title font size multiplier (1.0 = default)
        let fixed:           Bool        // label/output never change with the active layout
        let colored:         Bool        // render the image in full color (not a template tint)
        /// What the key does, when it comes from a layout.
        var action: KeyAction?
        /// A Show Phrases key's own list (nil: the list kept in Settings).
        var phrases: [String]?
        /// The icon after every other press (`KeySpec.secondIcon`).
        var secondImage: String?
        /// Half the row's height (`KeySpec.half`).
        var half: KeyHalf?

        init(_ id: String,
             title: String? = nil,
             secondary: String? = nil,
             image: String? = nil,
             w: CGFloat = 1.0,
             fontScale: CGFloat = 1.0,
             fixed: Bool = false,
             colored: Bool = false) {
            self.id              = id
            self.title           = title ?? id
            self.secondary       = secondary
            self.image           = image
            self.widthMultiplier = w
            self.fontScale       = fontScale
            self.fixed           = fixed
            self.colored         = colored
        }

        /// An empty, non-interactive gap used to keep rows aligned.
        static func spacer(_ w: CGFloat) -> Key { Key("__spacer__", title: "", w: w) }
        var isSpacer: Bool { id == "__spacer__" }

        /// A key of a layout, under the id the rest of the keyboard reads
        /// (`KeyAction.legacyID`). Text typed as is — the top row's
        /// punctuation — is what `fixed` has always meant.
        init(_ spec: KeySpec) {
            let isLiteral: Bool
            if case .literal = spec.action { isLiteral = true } else { isLiteral = false }
            self.init(spec.action.legacyID, title: spec.title, secondary: spec.secondary,
                      image: spec.icon, w: CGFloat(spec.width), fontScale: CGFloat(spec.fontScale),
                      fixed: isLiteral, colored: spec.colored)
            action = spec.action
            phrases = spec.phrases
            secondImage = spec.secondIcon
            half = spec.half
        }
    }


    // MARK: - Scale

    var scale: CGFloat = AppConfig.Layout.keyboardScale {
        didSet {
            guard windowConfigured, let window = view.window else { return }
            let size = keyboardSize
            window.setContentSize(size)
            buildKeyboard()
        }
    }

    // MARK: - Settings

    private let settingsStore = SettingsStore()
    private var settings = Settings()

    var currentSizePercent: Int { settings.sizePercent }

    /// Apply and persist a new size preset (live-resizes the keyboard).
    func applySizePercent(_ percent: Int) {
        settings.sizePercent = percent
        settingsStore.save(settings)
        scale = CGFloat(settings.scale)
    }

    // MARK: - The running-applications panel, as configured

    var currentAppPanelIconSize: Int { settings.appPanelIconSize }
    var currentAppPanelOpacity: Int { settings.appPanelOpacityPercent }
    var currentAppPanelHiddenApps: [String] { settings.appPanelHiddenApps }
    var currentAppPanelAutoHide: Int { settings.appPanelAutoHideSeconds }
    var currentAppPanelHoverZoom: Bool { settings.appPanelHoverZoom }
    var currentAppPanelOutlineWidth: Int { settings.appPanelOutlineWidth }
    var currentAppPanelOutlineGap: Int { settings.appPanelOutlineGap }
    var currentAppPanelIconSpacing: Int { settings.appPanelIconSpacing }
    var currentAppPanelEdgeSpacing: Int { settings.appPanelEdgeSpacing }

    /// Each of these closes the panel if it is open: the next opening then shows
    /// the change, and nobody is left looking at a panel that no longer matches
    /// the settings they are editing.
    func applyAppPanelIconSize(_ pt: Int) {
        settings.appPanelIconSize = pt
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelOpacity(_ percent: Int) {
        settings.appPanelOpacityPercent = percent
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelHiddenApps(_ names: [String]) {
        settings.appPanelHiddenApps = names
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelAutoHide(_ seconds: Int) {
        settings.appPanelAutoHideSeconds = seconds
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelHoverZoom(_ on: Bool) {
        settings.appPanelHoverZoom = on
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelOutlineWidth(_ pt: Int) {
        settings.appPanelOutlineWidth = pt
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelOutlineGap(_ pt: Int) {
        settings.appPanelOutlineGap = pt
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelIconSpacing(_ pt: Int) {
        settings.appPanelIconSpacing = pt
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    func applyAppPanelEdgeSpacing(_ pt: Int) {
        settings.appPanelEdgeSpacing = pt
        settingsStore.save(settings)
        appSwitcher.hide()
    }

    var currentHideFromCapture: Bool { settings.hideFromCapture }

    var currentFadeDuringVideo: Bool { settings.fadeDuringVideo }

    var currentFadeWhenIdle: Bool { settings.fadeWhenIdle }

    var currentIdleFadeMinutes: Int { settings.idleFadeMinutes }

    func applyIdleFadeMinutes(_ minutes: Int) {
        settings.idleFadeMinutes = minutes
        settingsStore.save(settings)
    }

    func applyFadeWhenIdle(_ on: Bool) {
        settings.fadeWhenIdle = on
        settingsStore.save(settings)
    }

    func applyFadeDuringVideo(_ on: Bool) {
        settings.fadeDuringVideo = on
        settingsStore.save(settings)
    }

    func applyHideFromCapture(_ on: Bool) {
        settings.hideFromCapture = on
        settingsStore.save(settings)
        AppConfig.Capture.hidden = on
        AppConfig.Capture.applyToOpenWindows()
    }

    var currentStartCollapsed: Bool { settings.startCollapsed }

    func applyStartCollapsed(_ on: Bool) {
        settings.startCollapsed = on
        settingsStore.save(settings)
    }

    var currentShowHideSlide: Bool { settings.showHideSlide }
    var currentShowHideFade: Bool { settings.showHideFade }

    func applyShowHideSlide(_ on: Bool) {
        settings.showHideSlide = on
        settingsStore.save(settings)
    }

    func applyShowHideFade(_ on: Bool) {
        settings.showHideFade = on
        settingsStore.save(settings)
    }

    var currentTheme: String { settings.theme }

    /// Apply and persist a background theme; repaints the window, panels and keys live.
    func applyTheme(_ raw: String) {
        settings.theme = raw
        settingsStore.save(settings)
        AppConfig.Colors.theme = AppConfig.Theme(rawValue: raw) ?? .darkSystem
        view.layer?.backgroundColor = AppConfig.Colors.keyboardBg.darkCGColor
        view.window?.backgroundColor = AppConfig.Colors.statusBarBg.darkResolved
        buildKeyboard()   // rebuild keys + panels with the new palette
    }

    var currentShowSuggestions: Bool { settings.showSuggestions }

    func applyShowSuggestions(_ on: Bool) {
        settings.showSuggestions = on
        settingsStore.save(settings)
        if !on { hideSuggestions() }
    }

    var currentSpaceAfterSuggestion: Bool { settings.spaceAfterSuggestion }

    func applySpaceAfterSuggestion(_ on: Bool) {
        settings.spaceAfterSuggestion = on
        settingsStore.save(settings)
    }

    var currentLearnWords: Bool { settings.learnWords }

    func applyLearnWords(_ on: Bool) {
        settings.learnWords = on
        settingsStore.save(settings)
    }

    var currentLearnedWords: [String] { vocabulary.learnedWords() }

    func applyLearnedWordsEdit(added: [String], removed: [String]) {
        vocabulary.applyListEdit(added: added, removed: removed)
        scheduleVocabularySave()
    }

    /// Writes are gathered up: the whole file is rewritten each time, and at
    /// head-mouse speed a word takes longer than any short delay, so a delay
    /// restarted per word would still write per word. The first change starts
    /// the clock and later ones ride along: at most one write a minute, and
    /// one at quit.
    private func scheduleVocabularySave() {
        guard vocabularySave == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: false) { [weak self] _ in
            self?.saveVocabularyNow()
        }
        RunLoop.main.add(timer, forMode: .common)
        vocabularySave = timer
    }

    /// Write the vocabulary — the words offered now, nothing typed only once
    /// or twice — and drop what has faded away. Also called at quit.
    /// Lets go of armed ⇧ ⌘ ⌥ ⌃ fn, here and in the system.
    func disarmModifiers() { clearOneShotModifiers() }

    func saveVocabularyNow() {
        vocabularySave?.invalidate()
        vocabularySave = nil
        guard vocabularyLoaded else { return }
        vocabulary.forgetFaded()
        vocabularyStore.save(vocabulary.persisted())
        nextWords.forgetFaded()
        nextWordsStore.save(nextWords.persisted())
    }

    var currentSuggestNextWord: Bool { settings.suggestNextWord }

    func applySuggestNextWord(_ on: Bool) {
        settings.suggestNextWord = on
        settingsStore.save(settings)
    }

    /// How many word pairs are offered now, for Settings.
    var learnedPairCount: Int { nextWords.offeredCount() }

    /// Forget every word pair learned — at once, on disk too.
    func forgetWordPairs() {
        nextWords = NextWords()
        nextWordsStore.save(nextWords)
        refreshSuggestions()
    }

    var currentSavedPhrases: [String] { settings.savedPhrases }

    func applySavedPhrases(_ phrases: [String]) {
        settings.savedPhrases = phrases
        settingsStore.save(settings)
    }

    var currentLauncherWidth: Int { settings.launcherWidth }

    func applyLauncherWidth(_ width: Int) {
        settings.launcherWidth = width
        settingsStore.save(settings)
        (NSApp.delegate as? AppDelegate)?.updateLauncherWidth(settings.launcherWidth)
    }

    var currentLauncherOpacity: Int { settings.launcherOpacityPercent }

    func applyLauncherOpacity(_ percent: Int) {
        settings.launcherOpacityPercent = percent
        settingsStore.save(settings)
        (NSApp.delegate as? AppDelegate)?.updateLauncherOpacity(settings.launcherOpacityPercent)
    }

    var currentTopBarShow: Bool { settings.topBarShow }

    func applyTopBarShow(_ show: Bool) {
        settings.topBarShow = show
        settingsStore.save(settings)
        rebuildForBarChange()
    }

    var currentTopBarHeight: Int { settings.topBarHeight }

    /// Apply and persist the top-bar height in points (live-resizes the keyboard window).
    func applyTopBarHeight(_ pt: Int) {
        settings.topBarHeight = pt
        settingsStore.save(settings)
        rebuildForBarChange()
    }

    var currentBottomBarShow: Bool { settings.bottomBarShow }

    func applyBottomBarShow(_ show: Bool) {
        settings.bottomBarShow = show
        settingsStore.save(settings)
        rebuildForBarChange()
    }

    var currentBottomBarHeight: Int { settings.bottomBarHeight }

    func applyBottomBarHeight(_ pt: Int) {
        settings.bottomBarHeight = pt
        settingsStore.save(settings)
        rebuildForBarChange()
    }

    var currentDragToMove: Bool { settings.dragToMove }

    func applyDragToMove(_ on: Bool) {
        settings.dragToMove = on
        settingsStore.save(settings)
        buildKeyboard()   // re-tag keys with the new movesWindowOnDrag flag
    }

    var currentDragCooldownMs: Int { settings.dragCooldownMs }

    func applyDragCooldownMs(_ ms: Int) {
        settings.dragCooldownMs = ms
        settingsStore.save(settings)   // read live in keyPressed; no rebuild needed
    }

    /// Resize the window and rebuild the layout after a bar setting changes.
    private func rebuildForBarChange() {
        guard windowConfigured, let window = view.window else { return }
        window.setContentSize(keyboardSize)
        buildKeyboard()
    }

    // MARK: - Saved phrases (list key)

    // MARK: - Scaled layout values (base constants live in AppConfig.Layout)

    // The layout's own sizes (its file carries them), scaled by the size setting.
    private var keyWidth:         CGFloat { CGFloat(layout.geometry.keyWidth)   * scale }
    private var keyHeight:        CGFloat { CGFloat(layout.geometry.keyHeight)  * scale }
    private var keySpacing:       CGFloat { CGFloat(layout.geometry.keySpacing) * scale }
    private var rowSpacing:       CGFloat { CGFloat(layout.geometry.rowSpacing) * scale }
    private var padding:          CGFloat { CGFloat(layout.geometry.padding)    * scale }
    /// Labels grow with the key: a layout with taller keys gets larger text.
    private var labelScale: CGFloat {
        CGFloat(layout.geometry.keyHeight / KeyboardLayout.Geometry().keyHeight)
    }
    private var keyFontSizePrimary:   CGFloat { AppConfig.Layout.fontSizePrimary   * scale * labelScale }
    private var keyFontSizeSecondary: CGFloat { AppConfig.Layout.fontSizeSecondary * scale * labelScale }
    /// Never below nothing, as `placements(inRow:)` has it: a half key with a
    /// gap wider than the key would come out negative.
    private func keyW(_ key: Key) -> CGFloat {
        key.widthMultiplier == 1.0
            ? keyWidth
            : max(0, keyWidth * key.widthMultiplier + keySpacing * (key.widthMultiplier - 1))
    }

    /// Top minimize strip — a fixed height in points (from Settings).
    private var customStatusBarHeight: CGFloat { settings.topBarShow ? CGFloat(settings.topBarHeight) : 0 }
    /// Bottom drag bar — a fixed height in points, or 0 when hidden.
    private var dragBarHeight: CGFloat { settings.bottomBarShow ? CGFloat(settings.bottomBarHeight) : 0 }

    // MARK: - Keyboard rows

    /// The layout the keyboard is built from. The rows used to be written out
    /// here; they are data now (`KeyboardLayout.extended` in Core is what was
    /// here, key for key; Standard, the default, is a leaner version of it),
    /// so that layouts can be edited and switched. Everything below still works in `Key`s and their ids.
    private var layout: KeyboardLayout = .standard

    /// The user's layouts, one file each; see `LayoutStore`.
    let layoutStore = LayoutStore(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AllyKeyboard/Layouts"))

    /// What each key id does, for actions the id alone cannot carry — a
    /// shortcut written into a layout file, for one.
    private var actionsByID: [String: KeyAction] = [:]

    var activeLayoutID: UUID { layout.id }

    /// Show another layout, in place: the keyboard keeps its top-left corner
    /// (pulled back on screen if the new one is bigger) and is rebuilt.
    func switchLayout(to id: UUID) {
        layout = layoutStore.layout(id: id)
        // Standard too, by id: a missing id means settings from before layouts.
        settings.activeLayoutID = layout.id
        settingsStore.save(settings)
        rebuildForLayout()
    }

    func switchToNextLayout() {
        switchLayout(to: KeyboardLayout.next(after: layout.id, in: layoutStore.loadAll()).id)
    }

    /// Read the active layout again — after its file was edited by hand, or
    /// saved or reset in the editor.
    func reloadLayout() {
        layout = layoutStore.layout(id: layout.id)
        rebuildForLayout()
    }

    /// A copy of the layout on screen, made the active one, to edit.
    func duplicateCurrentLayout() {
        guard let copy = layoutStore.duplicate(layout, name: layout.name + " copy") else { NSSound.beep(); return }
        switchLayout(to: copy.id)
    }

    var activeLayoutName: String { layout.name }

    /// The editor saved or deleted a layout: follow it if it is the one shown.
    /// A deleted user layout gives way to Standard; a reset built-in reloads.
    func layoutChanged(_ id: UUID, deleted: Bool) {
        guard id == layout.id else { return }
        if deleted, KeyboardLayout.builtIn(id: id) == nil {
            switchLayout(to: KeyboardLayout.standardID)
        } else {
            reloadLayout()
        }
    }

    /// Whether the layout on screen is a built-in the user has edited, so
    /// there is a factory one to go back to.
    var activeLayoutIsEditedBuiltIn: Bool { layoutStore.isEdited(layout.id) }

    func resetActiveLayoutToFactory() {
        layoutStore.delete(id: layout.id)
        reloadLayout()
    }

    private func rebuildForLayout() {
        guard windowConfigured, let window = view.window else { return }
        let old = window.frame
        window.setContentSize(keyboardSize)
        var frame = window.frame
        frame.origin = NSPoint(x: old.minX, y: old.maxY - frame.height)
        if let visible = window.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true)
        // Another layout's keys start on their first icon.
        flippedKeys = []
        // A one-shot ⇧ or ⌘ armed on the old keys would act, unlit, on the new.
        clearOneShotModifiers()
        // The suggestion bar took its font from the old keys' height.
        hideSuggestions()
        suggestionPanel?.close()
        suggestionPanel = nil
        buildKeyboard()
        refreshForCurrentLayout()
    }

    /// The layouts to choose from, in a menu at the key that asked.
    private func chooseLayout(from button: NSView) {
        let menu = NSMenu()
        for l in layoutStore.loadAll() {
            let item = NSMenuItem(title: l.name, action: #selector(layoutChosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = l.id
            item.state = l.id == layout.id ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
    }

    @objc private func layoutChosen(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { switchLayout(to: id) }
    }

    private var allRows: [[Key]] { layout.rows.map { row in row.map { Key($0) } } }

    /// A row's width as its keys are laid out (`placements(inRow:)`): ↑ over
    /// ↓, half-height keys sharing a place, count once.
    private func rowPixelWidth(_ row: Int) -> CGFloat {
        let end = layout.placements(inRow: row).map { $0.x + $0.width }.max() ?? 0
        return CGFloat(end) * scale
    }

    private var keyboardSize: NSSize {
        let contentW = layout.rows.indices.map { rowPixelWidth($0) }.max() ?? 0
        let w = contentW + padding * 2
        let statusBarH = AppConfig.useCustomTitleBar ? customStatusBarHeight : 0
        let h = CGFloat(allRows.count) * (keyHeight + rowSpacing) - rowSpacing + padding * 2 + dragBarHeight + statusBarH
        return NSSize(width: w, height: h)
    }

    // MARK: - Shift state

    private var isShifted = false {
        didSet {
            shiftButtons.forEach {
                $0.isActive = isShifted
                if !isShifted { $0.state = .off }
            }
            // The faces follow, as they do for Caps Lock. Without this the keys
            // stayed lowercase while Shift was held and the next keystroke
            // arrived uppercase anyway — the keyboard disagreeing with itself.
            relabelForCurrentLayout()
            // ⇧ is held in the system too, for a ⇧-click selection. Any click
            // on the keyboard lets that go (see `installClickDismissMonitors`)
            // while ⇧ still applies to the next key here; a click elsewhere
            // uses it and turns ⇧ off.
            KeySender.holdShift(isShifted)
        }
    }
    private var shiftButtons: [KeyButton] = []

    // MARK: - Modifier state (Ctrl / Alt / Cmd — sticky, one-shot like Shift)

    private static let modifierIDs: Set<String> = ["Ctrl", "Alt", "Cmd", "Fn"]

    /// How bright a key rests, by the only rule there is: **a letter is bright,
    /// everything else recedes.** Asked for on 2026-10-02 so that the thing
    /// actually aimed at while typing is the brightest thing on the keyboard.
    ///
    /// It has to be decided from the character the key *currently shows*, not
    /// from a list of keys: in the Russian layout `[`, `;`, `'`, `,` and `.`
    /// are the letters х, ж, э, б and ю, and a list would leave them dim while
    /// they carry letters. So it is recomputed on every layout change.
    /// Being compared on the device, 2026-10-09: 0.80 read easily but stood too
    /// close to a letter's 1.0, 0.72 was the midpoint, and this is 0.65 again for
    /// a second look at the original.
    /// How much dimmer a half-height key's icon rests than a whole key's.
    static let halfKeyDim: CGFloat = 0.88
    static let dimAlpha: CGFloat = 0.78   // 2026-10-24: 0.70 read too dark once the labels went a weight lighter
    /// Coloured icons carry their own colour through the dimming, and colour
    /// draws the eye on its own, so they rest a little lower than the grey ones
    /// they sit beside. Raised with `dimAlpha` on 2026-10-09: left at 0.5 while
    /// everything else went to 0.72, the right-hand column read as untouched and
    /// simply dark. The rule is the gap, not the number — keep one.
    static let coloredDimAlpha: CGFloat = 0.78
    /// The backtick key rests dim even while it carries the Russian yo, at the user's request
    /// 2026-11-01: it sits in the number row and reads as part of it. Decided
    /// by keycode, since by text it would be a letter like any other.
    static let dimKeyCodes: Set<CGKeyCode> = [50]
    static func restAlpha(forText text: String, keyCode: CGKeyCode? = nil) -> CGFloat {
        if let keyCode, dimKeyCodes.contains(keyCode) { return dimAlpha }
        // **One** letter, not letters. A label of several characters is always
        // the name of a service key — Esc, Tab, Caps, Home, Up, Down, End, Del
        // — and the first version of this rule left every one of them bright,
        // because "Esc" is spelt with letters too.
        guard text.count == 1, let c = text.first, c.isLetter else { return dimAlpha }
        return 1.0
    }

    private var activeModifiers: Set<String> = [] {
        didSet { holdArmedModifiers() }
    }

    /// ⌘ ⌥ ⌃ stay held in the system while they are armed, for clicks outside
    /// the keyboard (see `KeySender.holdModifiers`). A click on the keyboard
    /// lets them go while it lasts, so the key it presses gets only its own.
    private func holdArmedModifiers() {
        KeySender.holdModifiers(eventFlags(from: activeModifiers)
            .intersection([.maskCommand, .maskAlternate, .maskControl]))
    }
    private var modifierButtons: [String: [KeyButton]] = [:]
    private var langSwitchButtons: [KeyButton] = []

    /// Keys whose label follows the active layout, paired with their keycode.
    private var characterButtons: [(button: KeyButton, keyCode: CGKeyCode)] = []
    /// Keycode keys that are NOT character keys (never relabelled).
    private static let nonCharacterKeys: Set<String> = [
        "Space", "Return", "Tab", "Escape", "Backspace", "Delete",
        "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
        "Home", "End", "PageUp", "PageDown",
    ]

    // MARK: - Word prediction state
    private let suggestionBarSlots = 4
    private var suggestionRowHeight: CGFloat { (keyFontSizePrimary * 1.7).rounded() }
    private let suggestionSpacing: CGFloat = 0
    private var suggestionPanel: NSPanel?
    private var clickMonitors: [Any] = []
    private var appActivation: NSObjectProtocol?
    /// The balloon currently shows saved phrases (from the list key) rather than word predictions.
    private var balloonIsGreetings = false
    private var currentSuggestions: [String] = []
    /// The suggestions, decided in Core (`SuggestionSession`); keys go out
    /// through `KeySenderSink`.
    private lazy var session = SuggestionSession(sink: KeySenderSink())
    private var textTracker: TextTracker { session.tracker }

    /// The user's own words, learned from what is typed and suggested first.
    private let vocabularyStore = UserVocabularyStore(fileURL: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AllyKeyboard/vocabulary.json"))
    private var vocabulary: UserVocabulary {
        get { session.vocabulary }
        set { session.vocabulary = newValue }
    }
    /// Which word the user writes after which (`NextWords`); saved with the
    /// vocabulary, on the same clock.
    private let nextWordsStore = JSONFileStore<NextWords>(fileURL: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AllyKeyboard/next-words.json"))
    private var nextWords: NextWords {
        get { session.nextWords }
        set { session.nextWords = newValue }
    }
    private var vocabularySave: Timer?
    /// A suggestion was just picked with its space, and nothing that may move
    /// the caret has happened since — no key but Shift, Caps Lock, a modifier
    /// or the layout key, no click outside the keyboard window. The space is
    /// still right before the caret, so the next key may take it back
    /// (see `SmartSpace`).
    private var autoSpacePending = false
    /// Keys that leave the auto space pending: they do not touch the text.
    private static let keysKeepingAutoSpace = Set(["Shift", "CapsLock", "LangSwitch"]).union(modifierIDs)
    /// The input language the word being typed was begun in. A word ended by
    /// the layout key would otherwise be checked against the new language.
    private var wordLanguage: String?
    /// Not saved before it is loaded: a save then would overwrite the file
    /// with nothing.
    private var vocabularyLoaded = false
    private let speller = SpellCheckerPredictionEngine()

    // MARK: - Window state

    private let autosaveName   = "AllyKeyboardMain"
    private let hasLaunchedKey = "AllyKeyboard.hasLaunched"
    private var windowConfigured = false

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.wantsLayer = true
        view.layer?.backgroundColor = AppConfig.Colors.keyboardBg.darkCGColor
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard let window = view.window, !windowConfigured else { return }
        settings = settingsStore.load()
        AppConfig.Capture.hidden = settings.hideFromCapture
        window.sharingType = AppConfig.Capture.sharingType
        layoutStore.setAsideUnreadable()
        layout = layoutStore.layout(id: settings.activeLayoutID)
        vocabulary = vocabularyStore.load()
        vocabulary.forgetFaded()
        vocabularyLoaded = true
        nextWords = nextWordsStore.load() ?? NextWords()
        nextWords.forgetFaded()
        session.options = { [unowned self] in
            .init(showSuggestions: settings.showSuggestions, suggestNextWord: settings.suggestNextWord,
                  spaceAfterSuggestion: settings.spaceAfterSuggestion, slots: suggestionBarSlots)
        }
        session.systemSuggestions = { [unowned self] partial, limit in
            speller.language = InputSourceSwitcher.currentLanguageCode()
            return speller.suggestions(for: partial, limit: limit)
        }
        // A password must never be kept, let alone suggested.
        session.mayLearn = { [unowned self] in settings.learnWords && !KeySender.isSecretInput() }
        session.isOwnWord = { [unowned self] word in
            // The language the word was typed in — not the current one, which
            // the layout key may just have changed.
            speller.language = wordLanguage ?? InputSourceSwitcher.currentLanguageCode()
            return UserVocabulary.isOwnWord(word, knownToSystem: speller.knows(word))
        }
        session.onLearned = { [weak self] in self?.scheduleVocabularySave() }
        AppConfig.Colors.theme = AppConfig.Theme(rawValue: settings.theme) ?? .darkSystem
        view.layer?.backgroundColor = AppConfig.Colors.keyboardBg.darkCGColor   // theme now known
        scale = CGFloat(settings.scale)   // windowConfigured still false -> just stores
        windowConfigured = true

        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = AppConfig.Colors.statusBarBg.darkResolved
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        // Non-activating panel: clicking keys must not steal focus from
        // the app the user is typing into.
        if let panel = window as? NSPanel {
            panel.styleMask.insert(.nonactivatingPanel)
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true
        }

        // After the panel block, never before it: `isFloatingPanel` sets the level
        // to `.floating` as a side effect, so a level set earlier is thrown away.
        // Measured on 2026-10-04 — the window was living at 3 while this file
        // asked for 1000, which is why the Applications window covered the keys.
        window.level = AppConfig.Levels.keyboard

        if AppConfig.useCustomTitleBar {
            // Expand content into title bar zone so CustomStatusBar can sit there
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.title = ""
            [NSWindow.ButtonType.closeButton,
             NSWindow.ButtonType.miniaturizeButton,
             NSWindow.ButtonType.zoomButton].forEach {
                window.standardWindowButton($0)?.isHidden = true
            }
        } else {
            window.titlebarAppearsTransparent = true
            window.title = "AllyKeyboard"
            window.standardWindowButton(.zoomButton)?.isEnabled = false
        }

        window.setFrameAutosaveName(autosaveName)
        // setContentSize enforces the scale-based size on every launch.
        // Autosave persists position only (size is always derived from scale).
        let size = keyboardSize
        window.setContentSize(size)
        buildKeyboard()
        refreshForCurrentLayout()
        observeInputSourceChanges()
        observeKeyboardMove()
        installClickDismissMonitors()

        if !UserDefaults.standard.bool(forKey: hasLaunchedKey) {
            UserDefaults.standard.set(true, forKey: hasLaunchedKey)
            window.center()
        }
    }

    // MARK: - Keyboard layout

    /// An icon as a key's glyph and its resting brightness: an SF Symbol in
    /// the tint, or a bundled image — its own colours if the key keeps them.
    private func iconFace(_ name: String, key: Key, symbolSize: CGFloat, tint: NSColor) -> (NSView, CGFloat)? {
        if let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize * key.fontScale, weight: .regular)
            let iv = NSImageView()
            iv.image = sym.withSymbolConfiguration(cfg)
            iv.contentTintColor = tint
            return (iv, Self.dimAlpha)
        }
        guard let asset = NSImage(named: name) else { return nil }
        let h = keyHeight * (key.colored ? 0.55 : 0.4) * key.fontScale
        let sized = (asset.copy() as! NSImage)
        sized.isTemplate = !key.colored          // colored assets keep their own colors
        sized.size = NSSize(width: h * asset.size.width / max(asset.size.height, 1), height: h)
        let iv = NSImageView()
        iv.image = sized
        iv.contentTintColor = tint
        return (iv, key.colored ? Self.coloredDimAlpha : Self.dimAlpha)
    }

    /// Keys with a second icon now showing it, by `KeyButton.place`.
    private var flippedKeys: Set<String> = []

    /// A key with a second icon shows the other one: started, then stopped.
    private func flipFace(_ button: KeyButton) {
        guard let faces = button.faces else { return }
        let showSecond = !flippedKeys.contains(button.place)
        if showSecond { flippedKeys.insert(button.place) } else { flippedKeys.remove(button.place) }
        let face = showSecond ? faces.second : faces.first
        button.installGlyph(face.0, restAlpha: face.1)
    }

    private func buildKeyboard() {
        view.subviews.forEach { $0.removeFromSuperview() }
        shiftButtons = []
        capsButtons = []
        modifierButtons = [:]
        fnLabelButtons = []
        activeModifiers = []
        langSwitchButtons = []
        characterButtons = []
        actionsByID = [:]

        let size       = keyboardSize  // compute once
        let symbolSize = keyFontSizePrimary * 0.85

        if settings.bottomBarShow {
            let handle = DragHandle(frame: NSRect(x: 0, y: 0, width: size.width, height: dragBarHeight))
            view.addSubview(handle)
        }

        if AppConfig.useCustomTitleBar && settings.topBarShow {
            let statusBar = CustomStatusBar(frame: NSRect(
                x: 0,
                y: size.height - customStatusBarHeight,
                width: size.width,
                height: customStatusBarHeight
            ))
            view.addSubview(statusBar)
        }

        for (rowIndex, row) in allRows.enumerated() {
            let flippedRow = allRows.count - 1 - rowIndex
            let y = dragBarHeight + padding + CGFloat(flippedRow) * (keyHeight + rowSpacing)

            // Where each key stands — at the left, centred or stretched, as
            // the layout says (`placements(inRow:)`, shared with the editor).
            let places = layout.placements(inRow: rowIndex)

            for (keyIndex, key) in row.enumerated() {
                let x = padding + CGFloat(places[keyIndex].x) * scale
                let w = CGFloat(places[keyIndex].width) * scale
                if key.isSpacer { continue }   // empty gap, no button
                // A half-height key: the top or bottom half of the row, the
                // row gap between the halves.
                var frame = NSRect(x: x, y: y, width: w, height: keyHeight)
                if let half = key.half {
                    let span = half.span(rowHeight: Double(keyHeight), gap: Double(rowSpacing))
                    frame.size.height = CGFloat(span.height)
                    frame.origin.y = y + keyHeight - CGFloat(span.fromTop + span.height)   // the window counts from below
                }
                let btn = KeyButton(frame: frame)
                btn.identifier = NSUserInterfaceItemIdentifier(key.id)
                if let action = key.action { actionsByID[key.id] = action }
                if let action = key.action, let label = FnLayer.label(for: action) {
                    fnLabelButtons.append((btn, label))
                }
                btn.target     = self
                btn.action     = #selector(keyPressed(_:))
                btn.movesWindowOnDrag = settings.dragToMove   // drag a key to move the keyboard

                if let imageName = key.image,
                   let face = iconFace(imageName, key: key, symbolSize: symbolSize, tint: .white) {
                    // The small arrows of a half-height key rest dimmer: drawn
                    // as brightly as a whole key's icon they glared (the user's
                    // call, 2026-11-16).
                    btn.installGlyph(face.0, restAlpha: key.half != nil ? face.1 * Self.halfKeyDim : face.1)
                    if let second = key.secondImage,
                       let other = iconFace(second, key: key, symbolSize: symbolSize, tint: .white) {
                        btn.faces = (face, other)
                        btn.place = "\(rowIndex):\(keyIndex):\(imageName):\(second)"
                        if flippedKeys.contains(btn.place) { btn.installGlyph(other.0, restAlpha: other.1) }
                    }
                } else {
                    // Single letters look heavier than digits at the same weight (more ink),
                    // so give the letter keys a lighter weight to match the number row.
                    //
                    // A service label is a *word* — Esc, Tab, Caps, Home, Up, Down, End, Del —
                    // and a word carries far more ink than the single character the `.medium`
                    // weight was chosen to even out. Measured on 2026-10-09: all the dim labels
                    // sit at the same 195 of 255 against a letter's 255, so the heaviness the
                    // user was seeing came from the stroke, not the brightness. Words went back
                    // to `.regular`; digits kept `.medium`, which is what it was for.
                    //
                    // 2026-10-24: the whole scale stepped one weight lighter at the user's
                    // request — letters `.light`, digits and symbols `.regular` — and the
                    // service words one step lighter still, `.thin`, so they recede most.
                    //
                    // 2026-11-01: digits went to `.light` with the letters. At `.regular` their
                    // heavier stroke made up for the dimming — measured at 210 of 255 against a
                    // letter's 255, yet read as just as bright — so the dim did not show.
                    let isLetter = key.id.count == 1 && (key.id.first?.isLetter ?? false)
                    let isDigit = key.id.count == 1 && (key.id.first?.isNumber ?? false)
                    let isWord = key.title.count > 1
                    let font = NSFont.systemFont(ofSize: keyFontSizePrimary * key.fontScale * 1.1,
                                                 weight: isWord ? .thin : (isLetter || isDigit ? .light : .regular))
                    // Every text key is a glyph key, not only the dimmed ones:
                    // the brightness has to be able to change when the layout
                    // does, and only a glyph's can.
                    let label = NSTextField(labelWithString: key.title)
                    label.font = font
                    label.textColor = .white
                    label.alignment = .center
                    btn.installGlyph(label, restAlpha: Self.restAlpha(
                        forText: key.title,
                        keyCode: key.fixed ? nil : KeySender.keyCode(for: key.id)))
                }

                // Secondary symbol drawn in top-right corner via KeyButton.draw()
                if let secondary = key.secondary {
                    btn.secondaryText     = secondary
                    btn.secondaryFontSize = keyFontSizeSecondary
                    btn.shiftedChar       = secondary
                }

                if key.id == "Shift" {
                    btn.setButtonType(.toggle)
                    if let altImg = NSImage(systemSymbolName: "shift.fill",
                                           accessibilityDescription: nil) {
                        let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
                        btn.alternateImage = altImg.withSymbolConfiguration(cfg)
                    }
                    shiftButtons.append(btn)
                }

                if key.id == "CapsLock" {
                    btn.isActive = isCapsLockOn   // stays highlighted while Caps is on
                    capsButtons.append(btn)
                }

                if Self.modifierIDs.contains(key.id) {
                    modifierButtons[key.id, default: []].append(btn)
                }

                if key.id == "LangSwitch" {
                    langSwitchButtons.append(btn)
                }
                btn.phrases = key.phrases

                if key.fixed {
                    // Fixed keys always type their own literal and never relabel.
                    btn.literalChar = key.id
                } else if let code = KeySender.keyCode(for: key.id),
                          !Self.nonCharacterKeys.contains(key.id) {
                    characterButtons.append((btn, code))
                }

                view.addSubview(btn)
            }
        }
    }

    // MARK: - Context menu

    override func rightMouseDown(with event: NSEvent) {
        if let menu = (NSApp.delegate as? AppDelegate)?.makeContextMenu() {
            NSMenu.popUpContextMenu(menu, with: event, for: view)
        }
    }

    // MARK: - Actions

    @objc private func keyPressed(_ sender: NSButton) {
        // Whatever the key did, ⌘ ⌥ ⌃ are held again if they are still armed.
        defer { holdArmedModifiers() }
        // Ignore the stray click a head tracker emits at the end of a drag that just moved the window.
        if Date().timeIntervalSince(KeyButton.lastWindowDragEnd) < Double(settings.dragCooldownMs) / 1000 { return }

        guard let key = sender.identifier?.rawValue else {
            assertionFailure("Key button missing identifier — fix buildKeyboard()")
            return
        }
        if let button = sender as? KeyButton { flipFace(button) }

        // Taken here, before any key returns early: AppSwitcher, Hi, Translate
        // and the rest may move the caret or the focus, and then the space is
        // no longer the character before it.
        // ↑ ↓ and Return choose among the suggestions while they are up.
        if pressFnVariant(of: key) { return }
        if handleSuggestionKey(key) { return }

        let autoSpaceWasPending = autoSpacePending
        if (sender as? KeyButton)?.literalChar != nil || !Self.keysKeepingAutoSpace.contains(key) {
            autoSpacePending = false
        }

        // A key that types text types it, whatever the text: "Hi", "Shift" or
        // "Translate" on a layout's Type Text key are words to type, not the
        // keyboard's commands of the same name.
        let literal = (sender as? KeyButton)?.literalChar
        if literal == nil, performCommand(key, sender: sender) { return }

        let smartSpace = autoSpaceWasPending
            ? takeBackAutoSpace(for: key, literal: (sender as? KeyButton)?.literalChar) : .none
        defer { if smartSpace == .moveSpaceAfter { KeySender.sendText(" ") } }

        // Fixed keys (top-row punctuation) type their literal, independent of
        // layout. A modifier makes a one-character one a chord (⌘= zooms), as
        // before; longer text is typed as text, the modifier dropped.
        if let literal, activeModifiers.isEmpty || literal.count > 1 {
            KeySender.sendText(literal)
            literal.forEach { track($0) }
            clearOneShotModifiers()
            refreshSuggestions()
            return
        }

        let modifierFlags = eventFlags(from: activeModifiers)
        // Caps Lock uppercases letters only (Caps XOR Shift), like the real key.
        let isLetter = key.count == 1 && (key.first?.isLetter ?? false)
        let effectiveShift = isLetter ? (isShifted != isCapsLockOn) : isShifted
        KeySender.send(key, shifted: effectiveShift, modifiers: modifierFlags)
        updateTextTracker(key: key, shifted: effectiveShift, hasModifiers: !modifierFlags.isEmpty)

        // One-shot: reset Shift and modifiers after any real keystroke.
        if isShifted { isShifted = false }
        if !activeModifiers.isEmpty {
            activeModifiers.removeAll()
            updateModifierHighlights()
        }
        refreshSuggestions()
    }

    /// One of the user's Shortcuts, by `shortcuts run`, off the main thread.
    private static func runShortcut(_ name: String) {
        guard !name.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    NSLog("AllyKeyboard: shortcut \u{201C}%@\u{201D} failed (status %d)", name, process.terminationStatus)
                }
            } catch {
                NSLog("AllyKeyboard: shortcut could not start: %@", error.localizedDescription)
            }
        }
    }

    /// A key's AppleScript, by `osascript`, off the main thread: a script that
    /// waits (a dialog, an app slow to answer) must not freeze the keyboard.
    /// What it reports back is not shown; errors go to the log.
    private static func runAppleScript(_ source: String) {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            do {
                try process.run()
                // Read to the end before waiting: a script that writes more
                // than the pipe holds would otherwise wait on it for ever.
                let output = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    NSLog("AllyKeyboard: AppleScript failed: %@", String(decoding: output, as: UTF8.self))
                }
            } catch {
                NSLog("AllyKeyboard: AppleScript could not start: %@", error.localizedDescription)
            }
        }
    }

    /// The keys that are commands rather than keystrokes: done here, and true;
    /// false for a key that types. Never asked about a key that types text
    /// (`literalChar`), whose text may be a command's name.
    private func performCommand(_ key: String, sender: NSButton) -> Bool {
        if key == "Shift" {
            isShifted = sender.state == .on
            return true
        }

        if Self.modifierIDs.contains(key) {
            if activeModifiers.contains(key) { activeModifiers.remove(key) }
            else { activeModifiers.insert(key) }
            updateModifierHighlights()
            return true
        }

        if key == "LangSwitch" {
            InputSourceSwitcher.selectNext()
            refreshForCurrentLayout()
            return true
        }

        if key == "HideKeyboard" {
            (NSApp.delegate as? AppDelegate)?.hideKeyboard()
            return true
        }

        if key == "Screenshot" {
            // Out of the way first: the keyboard covers half the screen, and
            // what is being photographed is almost never the keyboard. Then
            // the system's own capture panel, which offers the whole screen, a
            // window or a region — all of them a click, none of them a drag.
            // Hidden from capture or not, the keyboard steps aside: it sits
            // above the capture screen and would cover its bar and the windows
            // to pick. It comes back when the capture is over.
            let app = NSApp.delegate as? AppDelegate
            app?.hideKeyboard()
            // After the window has actually gone, or it is in the picture.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                KeySender.send("Screenshot")
                app?.restoreKeyboardAfterScreenshot()
            }
            return true
        }

        if key == "Blank" { return true }   // empty placeholder key — does nothing

        if key == "CapsLock" {
            toggleCapsLock()
            return true
        }

        if key == "ResizeWidth" {
            if activeModifiers.contains("Ctrl") {
                moveFrontWindowHorizontally(byFraction: -0.1)   // Ctrl+⇄ = move window left
            } else if activeModifiers.contains("Cmd") {
                moveFrontWindowHorizontally(byFraction: 0.1)    // Cmd+⇄ = move window right
            } else {
                let pct = resizeWidthPercents[resizeWidthIdx % resizeWidthPercents.count]
                resizeWidthIdx += 1
                applyFrontWindow(widthPct: pct, heightPct: nil)
            }
            clearOneShotModifiers()
            return true
        }
        if key == "ResizeHeight" {
            if activeModifiers.contains("Ctrl") {
                moveFrontWindowVertically(byFraction: 0.05)     // Ctrl+↕ = move window down
            } else if activeModifiers.contains("Cmd") {
                moveFrontWindowVertically(byFraction: -0.05)    // Cmd+↕ = move window up
            } else {
                let pct = resizeHeightPercents[resizeHeightIdx % resizeHeightPercents.count]
                resizeHeightIdx += 1
                applyFrontWindow(widthPct: nil, heightPct: pct)
            }
            clearOneShotModifiers()
            return true
        }

        if key == "Hi" {
            // This key's own phrases — keys may each have their own list.
            greetingPhrases = (sender as? KeyButton)?.phrases ?? settings.savedPhrases
            showGreetings()
            return true
        }

        if key == Command.nextLayout.rawValue { switchToNextLayout(); return true }
        if key == Command.chooseLayout.rawValue { chooseLayout(from: sender); return true }
        if key == Command.openSettings.rawValue {
            (NSApp.delegate as? AppDelegate)?.openSettings()
            return true
        }

        // Actions that carry what they do: an app to open, a script to run,
        // chords to press in turn.
        switch actionsByID[key] {
        case .openApp(let path)?:
            // "~/Applications/…" in a file written by hand means the home folder.
            let full = (path as NSString).expandingTildeInPath
            if !path.isEmpty, !NSWorkspace.shared.open(URL(fileURLWithPath: full)) {
                NSLog("AllyKeyboard: could not open %@", full)
            }
            return true
        case .appleScript(let source)?:
            Self.runAppleScript(source)
            return true
        case .runShortcut(let name)?:
            Self.runShortcut(name)
            return true
        case .keySequence(let chords)?:
            // Pressed as written: an armed ⇧ or ⌘ is not added to each of
            // them (it would turn Tab, Tab into ⌘Tab, ⌘Tab); it is let go.
            for chord in chords { KeySender.sendShortcut(chord, adding: []) }
            textTracker.discard()
            clearOneShotModifiers()
            refreshSuggestions()
            return true
        default:
            break
        }

        // A chord written into a layout that the keyboard has no key id for.
        // It ends the word, which it may have deleted (⌥⌫, ⌘Z): dropped
        // uncounted, and the suggestions for it go with it.
        if case .shortcut(let chord)? = actionsByID[key], Shortcut.named(key) == nil {
            KeySender.sendShortcut(chord, adding: eventFlags(from: activeModifiers))
            textTracker.discard()
            clearOneShotModifiers()
            refreshSuggestions()
            return true
        }

        if key == Command.spotlight.rawValue {
            KeySender.sendShortcut(Shortcut(keyCode: 49, modifiers: [.command]), adding: [])   // ⌘Space
            clearOneShotModifiers()
            return true
        }
        if key == Command.launchpad.rawValue {
            // Launchpad became "Apps" in macOS 26; whichever this Mac has.
            let apps = URL(fileURLWithPath: "/System/Applications/Apps.app")
            let launchpad = URL(fileURLWithPath: "/System/Applications/Launchpad.app")
            NSWorkspace.shared.open(FileManager.default.fileExists(atPath: apps.path) ? apps : launchpad)
            return true
        }

        if key == Command.missionControl.rawValue {
            // The app itself, which does not depend on the ⌃↑ shortcut being
            // left as it ships.
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
            return true
        }

        if key == "AppSwitcher" {
            appSwitcher.toggle(settings: settings, scale: scale, over: view.window)
            return true
        }

        if key == "Translate" {
            translateSelection()
            return true
        }

        return false
    }

    // MARK: - Window resize (cycle the frontmost window through preset sizes via Accessibility)

    // One button cycles width, the other height (each keeps the other dimension), then
    // recenters horizontally with the top edge 5% down from the visible area.
    private let resizeWidthPercents:  [CGFloat] = [1.0, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3]
    private let resizeHeightPercents: [CGFloat] = [1.0, 0.9, 0.8, 0.7, 0.6, 0.5]
    private var resizeWidthIdx = 0
    private var resizeHeightIdx = 0

    /// Resize the frontmost window: set width and/or height as a fraction of the screen's
    /// visible frame; the unchanged dimension keeps the window's current size.
    private func applyFrontWindow(widthPct: CGFloat?, heightPct: CGFloat?) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let axWindow = winRef, CFGetTypeID(axWindow) == AXUIElementGetTypeID()
        else { return }
        let window = axWindow as! AXUIElement

        guard let screen = NSScreen.main, let primaryH = NSScreen.screens.first?.frame.height else { return }
        let vf = screen.visibleFrame

        // Current size, so we can keep the dimension that isn't being changed.
        var curSize = CGSize.zero
        var curSizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &curSizeRef) == .success,
           let v = curSizeRef { AXValueGetValue(v as! AXValue, .cgSize, &curSize) }

        let w = widthPct.map  { $0 * vf.width }  ?? (curSize.width  > 0 ? curSize.width  : vf.width)
        let h = heightPct.map { $0 * vf.height } ?? (curSize.height > 0 ? curSize.height : vf.height)
        // Full-height windows sit flush at the top; shorter ones drop 5% down.
        let topGap = h >= vf.height - 0.5 ? 0 : vf.height * 0.05
        let rect = NSRect(x: vf.midX - w / 2, y: vf.maxY - topGap - h, width: w, height: h)

        // AppKit (bottom-left, primary-relative) -> Accessibility (top-left of primary display).
        var pos = CGPoint(x: rect.origin.x, y: primaryH - (rect.origin.y + rect.height))
        var size = CGSize(width: rect.width, height: rect.height)
        if let sizeVal = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal) }
        if let posVal  = AXValueCreate(.cgPoint, &pos) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal) }
        if let sizeVal = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal) }
    }

    /// Caps Lock mode: while on, letters type and display uppercase until toggled off.
    /// Implemented internally (applying Shift to letters) rather than via the system
    /// Caps Lock, which macOS restricts from being set programmatically.
    private var isCapsLockOn = false {
        didSet {
            capsButtons.forEach { $0.isActive = isCapsLockOn }
            relabelForCurrentLayout()
        }
    }
    private var capsButtons: [KeyButton] = []

    private func toggleCapsLock() { isCapsLockOn.toggle() }

    /// Reset the one-shot Shift / modifier state (used by keys that return early).
    private func clearOneShotModifiers() {
        if isShifted { isShifted = false }
        if !activeModifiers.isEmpty { activeModifiers.removeAll(); updateModifierHighlights() }
    }

    /// Move the frontmost window horizontally by a fraction of the screen width,
    /// wrapping around the edge; size and vertical position stay put.
    private func moveFrontWindowHorizontally(byFraction f: CGFloat) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let axWindow = winRef, CFGetTypeID(axWindow) == AXUIElementGetTypeID() else { return }
        let window = axWindow as! AXUIElement
        guard let screen = NSScreen.main else { return }
        let vf = screen.visibleFrame

        var pos = CGPoint.zero, size = CGSize.zero
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
           let v = posRef { AXValueGetValue(v as! AXValue, .cgPoint, &pos) }
        if AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let v = sizeRef { AXValueGetValue(v as! AXValue, .cgSize, &size) }

        var newX = pos.x + vf.width * f          // x matches in AX and AppKit coords
        if f < 0, newX < vf.minX { newX = vf.maxX - size.width }             // past left → wrap right
        if f > 0, newX + size.width > vf.maxX { newX = vf.minX }             // past right → wrap left
        var newPos = CGPoint(x: newX, y: pos.y)
        if let v = AXValueCreate(.cgPoint, &newPos) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v)
        }
    }

    /// Move the frontmost window vertically by a fraction of the screen height
    /// (positive = down, in on-screen terms), wrapping around; size/x stay put.
    private func moveFrontWindowVertically(byFraction f: CGFloat) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let axWindow = winRef, CFGetTypeID(axWindow) == AXUIElementGetTypeID() else { return }
        let window = axWindow as! AXUIElement
        guard let screen = NSScreen.main, let primaryH = NSScreen.screens.first?.frame.height else { return }
        let vf = screen.visibleFrame

        var pos = CGPoint.zero, size = CGSize.zero
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
           let v = posRef { AXValueGetValue(v as! AXValue, .cgPoint, &pos) }
        if AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
           let v = sizeRef { AXValueGetValue(v as! AXValue, .cgSize, &size) }

        // AX y grows downward. Visible band top/bottom in AX coords:
        let topAX = primaryH - vf.maxY
        let bottomAX = primaryH - vf.minY
        var newY = pos.y + vf.height * f                     // f>0 (down) increases AX y
        if f > 0, newY + size.height > bottomAX { newY = topAX }             // past bottom → wrap top
        if f < 0, newY < topAX { newY = bottomAX - size.height }             // past top → wrap bottom
        var newPos = CGPoint(x: pos.x, y: newY)
        if let v = AXValueCreate(.cgPoint, &newPos) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v)
        }
    }

    /// Copy the current selection and open it in Google Translate, into the system language.
    private func translateSelection() {
        let pb = NSPasteboard.general
        let previousChange = pb.changeCount
        KeySender.send("Cmd+C")   // copy the current selection
        // Give the frontmost app a moment to write the selection to the pasteboard.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            // Into the user's own language: the first one in System Settings → Language & Region.
            guard pb.changeCount != previousChange,
                  let text = pb.string(forType: .string),
                  let url = TranslateLink.url(for: text,
                                              preferredLanguage: Locale.preferredLanguages.first ?? "en")
            else { return }
            NSWorkspace.shared.open(url)
        }
    }

    private func eventFlags(from mods: Set<String>) -> CGEventFlags {
        var flags: CGEventFlags = []
        if mods.contains("Ctrl") { flags.insert(.maskControl) }
        if mods.contains("Alt")  { flags.insert(.maskAlternate) }
        if mods.contains("Cmd")  { flags.insert(.maskCommand) }
        if mods.contains("Fn")   { flags.insert(.maskSecondaryFn) }
        return flags
    }

    private func updateModifierHighlights() {
        for (id, buttons) in modifierButtons {
            let on = activeModifiers.contains(id)
            buttons.forEach { $0.isActive = on }
        }
        // While fn is held the top row reads F1–F12, as on Apple's keyboard.
        let fn = activeModifiers.contains("Fn")
        for (button, label) in fnLabelButtons {
            button.showOverlay(fn ? label : nil, fontSize: keyFontSizePrimary * 0.8)
        }
    }

    /// Keys that read otherwise while fn is held, and what they read then.
    private var fnLabelButtons: [(KeyButton, String)] = []

    /// A key pressed with fn held that becomes another (`FnLayer`): the F-key,
    /// Home, End, a page key, forward Delete — sent with the other modifiers
    /// held. True when it was done here.
    private func pressFnVariant(of key: String) -> Bool {
        guard activeModifiers.contains("Fn"), let action = actionsByID[key],
              let variant = FnLayer.variant(of: action) else { return false }
        var others = activeModifiers
        others.remove("Fn")
        let flags = eventFlags(from: others)
        switch variant {
        case .shortcut(let chord): KeySender.sendShortcut(chord, adding: flags.union(isShifted ? .maskShift : []))
        case .key(let special): KeySender.send(special.rawValue, shifted: isShifted, modifiers: flags)
        default: return false
        }
        textTracker.reset()                     // the caret may have moved
        autoSpacePending = false
        clearOneShotModifiers()
        refreshSuggestions()
        return true
    }

    // MARK: - Word prediction

    /// Feed the buffer the actual character produced under the current layout.
    private func updateTextTracker(key: String, shifted: Bool, hasModifiers: Bool) {
        // A shortcut ends the word. One that may have deleted it — ⌥⌫, ⌘Z, the
        // keyboard's own Undo key — drops it uncounted, even a picked one; any
        // other (⌘→, ⌘⏎, ⌘W) leaves it. Still held here: the one-shot
        // modifiers are cleared after this.
        if TextTracker.shortcutMayDeleteWord(keyID: key, modifiers: activeModifiers) {
            textTracker.discard()
            return
        }
        if hasModifiers { textTracker.reset(); return }
        switch key {
        case "Space", "Return", "Tab":
            textTracker.handle(.wordBoundary)
        case "Backspace":
            textTracker.handle(.backspace)
        default:
            if let code = KeySender.keyCode(for: key),
               !Self.nonCharacterKeys.contains(key),
               let ch = InputSourceSwitcher.character(forKeyCode: code, shift: shifted, from: InputSourceSwitcher.currentSource()),
               let c = ch.first {
                track(c)
            } else {
                textTracker.reset()   // navigation / non-text key ends the word
            }
        }
    }

    private func refreshSuggestions() {
        let offer = session.offer()
        guard !offer.words.isEmpty else { hideSuggestions(); return }
        showBalloon(offer.words, prefixLength: offer.prefixLength, widthFactor: 0.32, greetings: false)
    }

    // MARK: - Suggestion panel (docked outside the keyboard)

    /// The fade the app puts on its windows (1 = none), so a word balloon made
    /// while the keyboard is faded is faded too.
    private var dimAlpha: CGFloat = 1

    /// Fade the word balloon with the keyboard (the keyboard itself is faded by
    /// the app delegate, together with its show/hide animation).
    func setDim(_ alpha: CGFloat, duration: TimeInterval) {
        dimAlpha = alpha
        guard let panel = suggestionPanel else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            panel.animator().alphaValue = alpha
        }
    }

    private func ensureSuggestionPanel() -> NSPanel {
        if let panel = suggestionPanel { return panel }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: keyHeight + padding),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        // The level goes last: `isFloatingPanel` resets it to `.floating`.
        panel.level = AppConfig.Levels.keyboard
        panel.sharingType = AppConfig.Capture.sharingType
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.worksWhenModal = true          // its words, in the app's own dialogs too
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let bar = SuggestionBarView(frame: NSRect(origin: .zero, size: panel.frame.size),
                                    maxSlots: SuggestionBarView.maxRows, spacing: suggestionSpacing, fontSize: keyFontSizePrimary)
        bar.autoresizingMask = [.width, .height]
        bar.wantsLayer = true
        bar.onSelect = { [weak self] item in self?.balloonSelected(item) }
        panel.contentView = bar
        panel.alphaValue = dimAlpha
        suggestionPanel = panel
        return panel
    }

    private func showSuggestions(_ words: [String]) {
        showBalloon(words, prefixLength: textTracker.currentWord.count,
                    widthFactor: 0.32, greetings: false)
    }

    /// Show the saved phrases in the same docked balloon (top or bottom, where there's room).
    /// The running-applications strip. Ours rather than the system's ⌘-Tab
    /// panel, which cannot restore minimised windows — see `AppSwitcherPanel`.
    private let appSwitcher = AppSwitcherPanel()

    /// The list the last Show Phrases key pressed holds, shown again when
    /// the keyboard moves.
    private var greetingPhrases: [String] = []

    private func showGreetings() {
        let phrases = greetingPhrases
        guard !phrases.isEmpty else { hideSuggestions(); return }
        // Nothing of a phrase has been typed: it rests dimmed whole, and lights
        // up under the pointer, like a prediction's untyped part. It used to be
        // drawn bright throughout, which glared beside the predictions.
        showBalloon(phrases, prefixLength: 0, widthFactor: 0.5, greetings: true)
    }

    private func showBalloon(_ items: [String], prefixLength: Int, widthFactor: CGFloat, greetings: Bool) {
        currentSuggestions = items
        balloonIsGreetings = greetings
        guard !items.isEmpty, let keyboard = view.window else { hideSuggestions(); return }
        let panel = ensureSuggestionPanel()
        let n = items.count
        let tailHeight: CGFloat = 7
        let bodyHeight = CGFloat(n) * suggestionRowHeight + CGFloat(n - 1) * suggestionSpacing
        let size = NSSize(width: keyboard.frame.width * widthFactor, height: bodyHeight + tailHeight)
        let tailOnTop = positionSuggestionPanel(panel, relativeTo: keyboard, size: size)
        balloonCursor.reset(rows: min(n, SuggestionBarView.maxRows), below: tailOnTop)
        (panel.contentView as? SuggestionBarView)?.setSuggestions(
            items, prefixLength: prefixLength,
            tailOnTop: tailOnTop, tailHeight: tailHeight,
            cornerRadius: AppConfig.Layout.keyCornerRadius * scale)
        panel.order(.above, relativeTo: keyboard.windowNumber)
    }

    /// Handle a click on a balloon row: insert a phrase as-is, or apply a word prediction.
    /// The row of the balloon chosen with the arrow keys (`BalloonCursor`).
    private var balloonCursor = BalloonCursor()

    /// ↑ and ↓ walk the balloon's rows while it is up; Return puts in the row
    /// chosen. With no row chosen the arrows and Return do what they always
    /// do, and so do they with a modifier armed. True when the key was used here.
    private func handleSuggestionKey(_ key: String) -> Bool {
        guard !currentSuggestions.isEmpty, suggestionPanel?.isVisible == true,
              activeModifiers.isEmpty, !isShifted,
              let bar = suggestionPanel?.contentView as? SuggestionBarView else { return false }
        switch key {
        case "ArrowDown", "ArrowUp":
            guard balloonCursor.arrow(down: key == "ArrowDown") else { return false }
            bar.pick(balloonCursor.picked)
            return true
        case "Return":
            guard let i = balloonCursor.picked, currentSuggestions.indices.contains(i) else { return false }
            balloonSelected(currentSuggestions[i])
            return true
        default:
            return false
        }
    }

    private func balloonSelected(_ item: String) {
        if balloonIsGreetings {
            KeySender.sendText(item)
            textTracker.reset()
            hideSuggestions()
        } else {
            applySuggestion(item)
        }
    }

    private func hideSuggestions() {
        balloonCursor.reset(rows: 0, below: balloonCursor.below)
        currentSuggestions = []
        suggestionPanel?.orderOut(nil)
    }

    /// Dismiss the suggestion balloon when the user clicks away from the keys —
    /// in another app (global) or on the keyboard's own bars/background (local).
    private func installClickDismissMonitors() {
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideSuggestions()
            // The cursor has moved somewhere else: what is typed next is a new
            // word, not the rest of this one. Dropped unsaved, as navigation is
            // (a picked word still counts, see `TextTracker.adopt`), and the
            // space after a picked word is no longer before the caret.
            self?.textTracker.reset()
            self?.autoSpacePending = false
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            // A click on the keyboard lets go of the system ⇧; the Shift key's
            // own action takes it again if it is turning ⇧ on.
            KeySender.holdShift(false)
            KeySender.holdModifiers([])
            // A click in another of our windows — the App Switcher, a phrase
            // in the balloon, Settings — may move the caret: the auto space is
            // no longer known to be before it. Keys on the keyboard decide for
            // themselves in `keyPressed`, and a suggestion picked sets it anew.
            if let self, event.window !== self.view.window { self.autoSpacePending = false }
            self?.handleLocalClick(event)
            return event
        }
        // A click elsewhere went down as a ⇧-click; once it is up, ⇧ is spent.
        // ⌘ ⌥ ⌃ are not: they stay on, lit, for click after click, until
        // tapped again or spent by a key (see `KeySender.holdModifiers`).
        let shiftClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            guard let self, KeySender.isHoldingShift else { return }
            self.isShifted = false
        }
        // A click on the keyboard that pressed no key (its bar, its background,
        // a drag) still let ⌘ ⌥ ⌃ go: take them again once it is over.
        let localUp = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] event in
            DispatchQueue.main.async { self?.holdArmedModifiers() }
            return event
        }
        clickMonitors = [global, local, shiftClick, localUp].compactMap { $0 }
        // Another application came to the front — the App Switcher, Translate
        // opening the browser, ⌘Tab, the Dock: what is typed next goes
        // elsewhere, so the word is left, as by a click.
        appActivation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.textTracker.reset()
            self?.autoSpacePending = false
        }
    }

    private func handleLocalClick(_ event: NSEvent) {
        guard suggestionPanel?.isVisible == true else { return }
        // Clicking a suggestion selects it — the panel handles that itself.
        if let panel = suggestionPanel, event.window == panel { return }
        // Clicking a key is a normal keystroke (it refreshes suggestions on its own).
        if let window = event.window, window == view.window,
           window.contentView?.hitTest(event.locationInWindow) is KeyButton {
            return
        }
        // Anything else — top/bottom bars, background, another window — dismisses.
        hideSuggestions()
    }

    /// Dock the panel to the keyboard on whichever vertical side has more room.
    /// Docks the balloon to the keyboard; returns true when placed below it
    /// (so the tail should point up).
    @discardableResult
    private func positionSuggestionPanel(_ panel: NSPanel, relativeTo keyboard: NSWindow, size: NSSize) -> Bool {
        let kf = keyboard.frame
        let visible = (keyboard.screen ?? NSScreen.main)?.visibleFrame ?? kf
        let spaceBelow = kf.minY - visible.minY
        let spaceAbove = visible.maxY - kf.maxY
        // Prefer the side that fits the whole balloon; otherwise the roomier side.
        let below: Bool
        if spaceBelow >= size.height { below = true }
        else if spaceAbove >= size.height { below = false }
        else { below = spaceBelow >= spaceAbove }
        // Gap equal to the tail height (padding * 0.7).
        let gap: CGFloat = 2
        var y = below ? (kf.minY - gap - size.height) : (kf.maxY + gap)
        y = max(visible.minY, min(y, visible.maxY - size.height))
        panel.setFrame(NSRect(x: kf.minX + kf.width / 3, y: y, width: size.width, height: size.height), display: true)
        return below
    }

    private func observeKeyboardMove() {
        guard let keyboard = view.window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved),
                                               name: NSWindow.didMoveNotification, object: keyboard)
    }

    @objc private func keyboardMoved() {
        guard let panel = suggestionPanel, panel.isVisible, !currentSuggestions.isEmpty else { return }
        if balloonIsGreetings { showGreetings() } else { showSuggestions(currentSuggestions) }
    }

    /// The key typed right after a suggestion was picked with its space: if it
    /// is punctuation, Return or Tab, erase that space first (and, for
    /// punctuation, the caller types it again after the mark). Called only
    /// while the space is still pending; the key itself has already ended it.
    private func takeBackAutoSpace(for key: String, literal: String?) -> SmartSpace.Action {
        guard activeModifiers.isEmpty else { return .none }
        let typed: Character?
        switch key {
        case "Return": typed = "\r"
        case "Tab":    typed = "\t"
        default:
            if let literal { typed = literal.first }
            else if let code = KeySender.keyCode(for: key), !Self.nonCharacterKeys.contains(key) {
                typed = InputSourceSwitcher.character(forKeyCode: code, shift: isShifted,
                                                      from: InputSourceSwitcher.currentSource())?.first
            } else { typed = nil }
        }
        guard let typed else { return .none }
        let action = SmartSpace.afterSuggestion(typing: typed)
        if action != .none { KeySender.send("Backspace") }
        return action
    }

    /// Feed one typed character to the word buffer, noting whether the word
    /// is being typed somewhere secret. Checked as it is typed, not only when
    /// it ends: the Enter that ends a password may already have moved the focus.
    /// The full check, with its Accessibility query, on a word's first letter;
    /// the cheap one on every letter after; none for punctuation between words.
    private func track(_ c: Character) {
        let startsWord = !textTracker.hasPartialWord
        if startsWord { wordLanguage = InputSourceSwitcher.currentLanguageCode() }
        textTracker.handle(.character(c))
        guard textTracker.hasPartialWord else { return }
        if startsWord ? KeySender.isSecretInput() : KeySender.isSecureInputOn() {
            textTracker.markSecret()
        }
    }

    /// Replace the partial word with the chosen suggestion — then a space, or,
    /// with that off in Settings, nothing: the word stays open to be typed on.
    private func applySuggestion(_ word: String) {
        let spaced = session.pick(word)
        hideSuggestions()
        // The space may be taken back by the next key (`SmartSpace`).
        if spaced { autoSpacePending = true }
        refreshSuggestions()                        // the next words, or the open word's rest
    }

    // MARK: - Language switch

    /// Show the flag of the current keyboard layout.
    private func updateLangFlag() {
        let source = InputSourceSwitcher.currentSource()
        for button in langSwitchButtons {
            // The glyph is replaced rather than the button's image or title:
            // every key hosts its face in a subview now, so that its brightness
            // can be changed, and a button image set underneath one would not
            // be seen. The key rests dimmed either way — it is a service key,
            // not one of the letters the eye is meant to go to.
            if let region = InputSourceSwitcher.regionCode(for: source),
               let base = NSImage(named: "flag_\(region)") {
                // Render as a rounded card with a thin border. flagpack flags are a
                // uniform 4:3, so every language keeps the same shape.
                let h = button.bounds.height * 0.5
                let size = NSSize(width: h * 4.0 / 3.0, height: h)
                let view = NSImageView()
                view.image = Self.roundedCard(base, size: size, cornerRadius: h * 0.2)
                view.imageScaling = .scaleNone
                button.installGlyph(view, restAlpha: Self.dimAlpha)
            } else {
                let label = NSTextField(labelWithString:
                    InputSourceSwitcher.languageAbbrev(for: source))
                label.font = NSFont.systemFont(ofSize: keyFontSizePrimary, weight: .regular)
                label.textColor = .white
                label.alignment = .center
                button.installGlyph(label, restAlpha: Self.dimAlpha)
            }
        }
    }

    /// Draw a flag image as a rounded card with a subtle border.
    private static func roundedCard(_ base: NSImage, size: NSSize, cornerRadius: CGFloat) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
        let clip = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        NSGraphicsContext.current?.saveGraphicsState()
        clip.addClip()
        base.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.current?.restoreGraphicsState()
        clip.lineWidth = 1
        NSColor(white: 1, alpha: 0.35).setStroke()
        clip.stroke()
        image.unlockFocus()
        return image
    }

    /// Refresh everything that depends on the active layout: the flag and the
    /// character-key labels.
    private func refreshForCurrentLayout() {
        updateLangFlag()
        relabelForCurrentLayout()
        textTracker.reset()
        hideSuggestions()
    }

    /// Relabel character keys to match the active keyboard layout (language).
    private func relabelForCurrentLayout() {
        let source = InputSourceSwitcher.currentSource()
        for (button, code) in characterButtons {
            guard let base = InputSourceSwitcher.character(forKeyCode: code, shift: false, from: source),
                  !base.isEmpty else { continue }
            let shifted = InputSourceSwitcher.character(forKeyCode: code, shift: true, from: source)
            // A key with a second symbol of its own — digits, punctuation — as
            // opposed to a letter, whose shifted form is only its capital.
            let symbol = shifted.flatMap { $0 != base && $0.lowercased() != base.lowercased() ? $0 : nil }
            // Letters follow Shift XOR Caps, exactly as the keystroke does — see
            // `effectiveShift` in `keyPressed`. A key with a second symbol shows,
            // while Shift is held, the symbol it will type — full size, the digit
            // gone — and goes back when Shift is released. Caps Lock leaves those
            // alone, as it does on a real keyboard.
            let isLetter = base.count == 1 && (base.first?.isLetter ?? false)
            let shown: String
            if let symbol, isShifted {
                shown = symbol
            } else {
                shown = (isLetter && (isShifted != isCapsLockOn)) ? base.uppercased() : base
            }
            button.setKeyText(shown)
            button.setRestAlpha(Self.restAlpha(forText: shown, keyCode: code))
            // The small corner symbol only when it is not already the face.
            button.secondaryText = isShifted ? nil : symbol
            button.needsDisplay = true
        }
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        if let appActivation { NSWorkspace.shared.notificationCenter.removeObserver(appActivation) }
    }

    private func observeInputSourceChanges() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(inputSourceChanged),
            name: InputSourceSwitcher.changeNotification,
            object: nil)
    }

    @objc private func inputSourceChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshForCurrentLayout() }
    }
}


/// Floating, non-activating panel: clicking keys must never steal focus
/// from the app the user is typing into.
final class KeyboardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Clickable while one of the app's own dialogs is up (a rename, a key's
    /// label): a modal session sends events only to windows that say so, and
    /// this keyboard is how its user types into those dialogs. The suggestion
    /// panel says so too.
    override var worksWhenModal: Bool { get { true } set {} }
}

/// A picked suggestion's keys, into the app being typed into.
private final class KeySenderSink: KeyEventSink {
    func sendBackspace() { KeySender.send("Backspace") }
    func sendText(_ text: String) { KeySender.sendText(text) }
}
