import AVKit
import AppKit
import Combine
import SwiftUI
import MacPlayerCore

/// Picture in picture (0.23.0): the playing video in a small window that floats over every app and every space, like a
/// browser's. It shows the window's own player (the same `AVPlayer`, a second view of it), so playing goes on without a break and
/// a project's colours, texts and effects are all there.
///
/// It opens by itself when the person leaves a window whose video plays (another app comes to the front, another MacPlayer
/// window, the window goes to the Dock) and goes back into the window when they come back to it. By hand: the transport bar's
/// button, View ▸ Picture in Picture (⌃⌘P), or a right-click on the picture. One at a time.
@MainActor
final class PiPController: NSObject, NSWindowDelegate {
    static let shared = PiPController()

    private(set) var panel: PiPPanel?
    private(set) weak var owner: MainWindowController?
    private(set) weak var session: EditorSession?
    private(set) var openedAutomatically = false
    /// The main window the person was in last: the one whose video floats out when they leave the app.
    private weak var lastKey: MainWindowController?
    private var placementKey = "files"
    private var aspect = 16.0 / 9
    private var bag = Set<AnyCancellable>()

    private var prefs: AppPreferences { AppEnvironment.shared.prefs }

    var isOpen: Bool { panel != nil }

    /// Something to float: a video (or a project with clips) that has a picture. Not a song, not a photo.
    static func hasPicture(_ s: EditorSession) -> Bool {
        !s.isPhoto && !s.isSoundOnly && s.player.player.currentItem != nil
    }

    /// Floating by itself is on in Settings; a throw-away (sandbox) run never does it unless asked for (self-tests switch
    /// windows and apps all the time).
    var automaticEnabled: Bool {
        guard prefs.pipAutomatic else { return false }
        return !AppEnvironment.shared.isSandbox || ProcessInfo.processInfo.environment["MACPLAYER_DEV_PIP"] != nil
    }

    // MARK: Opening and closing

    func toggle(for c: MainWindowController) {
        if owner === c, panel != nil { returnToWindow() } else { open(for: c, automatically: false) }
    }

    func open(for c: MainWindowController, automatically: Bool) {
        guard let s = c.session, Self.hasPicture(s) else { return }
        close(pause: false)
        owner = c; session = s; openedAutomatically = automatically
        placementKey = PiPLayout.key(linkHost: s.remote?.link.host)
        aspect = Self.aspect(of: s)

        let p = PiPPanel()
        p.title = c.window?.title ?? "MacPlayer"
        p.delegate = self
        panel = p
        show(s)
        place(using: prefs.pipPlacement(for: placementKey), screen: c.window?.screen)
        p.orderFrontRegardless()
    }

    /// The floating window shows this session's player, and follows the shape of its picture.
    private func show(_ s: EditorSession) {
        guard let p = panel else { return }
        bag.removeAll()
        session = s
        p.title = owner?.window?.title ?? "MacPlayer"
        let view = PiPView(player: s.player, duration: { [weak s] in s?.duration ?? .zero }, back: { [weak self] in self?.returnToWindow() },
                           close: { [weak self] in self?.close(pause: true) })
        // Previous / next video of the window's playlist (0.23.6).
        let c = owner
        view.controls.videoSteps = { [weak c] in c?.pipVideoSteps() ?? (false, false, false) }
        view.controls.previousVideo.onClick = { [weak c] in c?.stepVideo(forward: false) }
        view.controls.nextVideo.onClick = { [weak c] in c?.stepVideo(forward: true) }
        view.controls.refreshSteps()
        p.contentView = view
        // The picture's shape is known only once the player has read it (a link, a new file).
        s.player.$presentationSize.receive(on: DispatchQueue.main).sink { [weak self] size in
            guard let self, size.width > 1, size.height > 1, abs(size.width / size.height - self.aspect) > 0.01 else { return }
            self.aspect = size.width / size.height
            self.place(using: PiPPlacement(width: Double(self.panel?.frame.width ?? 0), corner: self.currentCorner()), screen: self.panel?.screen)
        }.store(in: &bag)
    }

    // MARK: The next video in the same window

    /// The window that is changing to another video while its picture floats (0.23.5): its old session closing must not close
    /// the floating window.
    private weak var handingOver: MainWindowController?
    private var handOverWait: Timer?

    /// Called before a window replaces its video (a playlist going on to the next one at the end, Next/Previous Video).
    func beginHandOver(from c: MainWindowController) {
        guard panel != nil, owner === c else { return }
        handingOver = c
    }

    /// The window has its new video: the floating window stays where it is and shows it as soon as it has a picture. A song or a
    /// photo has none to float (and nothing within 10 s): then it closes.
    func finishHandOver(to c: MainWindowController) {
        guard handingOver === c else { return }
        handingOver = nil
        handOverWait?.invalidate()
        guard let s = c.session, !s.isPhoto, !s.isProject else { close(pause: false); return }
        let started = Date()
        handOverWait = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self, weak s] t in
            MainActor.assumeIsolated {
                guard let self, let s, self.panel != nil, self.owner === c, c.session === s else { t.invalidate(); return }
                let size = s.player.presentationSize
                if s.isSoundOnly || Date().timeIntervalSince(started) > 10 {
                    t.invalidate(); self.handOverWait = nil; self.close(pause: false)
                } else if size.width > 1, size.height > 1 {
                    t.invalidate(); self.handOverWait = nil
                    self.placementKey = PiPLayout.key(linkHost: s.remote?.link.host)
                    self.show(s)
                }
            }
        }
    }

    /// The × button pauses as it closes (nothing keeps playing out of sight); the other ways leave the video as it was.
    func close(pause: Bool) {
        if pause { session?.player.pause() }
        bag.removeAll()
        settleCheck?.invalidate(); settleCheck = nil
        handOverWait?.invalidate(); handOverWait = nil; handingOver = nil
        if let p = panel { p.delegate = nil; p.orderOut(nil); p.contentView = nil }
        panel = nil; owner = nil; session = nil; openedAutomatically = false
    }

    /// Back into the window it came from (the window's own button, a double-click on the picture): that window comes to the front.
    func returnToWindow() {
        let c = owner
        close(pause: false)
        guard let w = c?.window else { return }
        if w.isMiniaturized { w.deminiaturize(nil) }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: By itself

    /// A main window became the one the person works in: coming back to the floating video's window takes it back in;
    /// leaving a window whose video plays for another MacPlayer window floats it out (as switching tabs in a browser).
    func windowBecameKey(_ c: MainWindowController) {
        defer { lastKey = c }
        if let o = owner, o === c {
            if PiPAuto.closesOnReturn(openedAutomatically: openedAutomatically) { close(pause: false) }
            return
        }
        if let prev = lastKey, prev !== c, prev.window?.isVisible == true { openIfPlaying(prev) }
    }

    /// The person went to another app.
    func appResignedActive() { if let c = lastKey, c.window?.isVisible == true { openIfPlaying(c) } }

    /// The window went to the Dock while its video plays.
    func windowMiniaturized(_ c: MainWindowController) { openIfPlaying(c) }

    /// The video's own session closes (another file, Home, its window closing): its floating window goes with it.
    func sessionClosing(_ s: EditorSession) {
        guard session === s else { return }
        if let h = handingOver, h === owner {
            // Another video takes its place in the same window: keep the floating window; show black until it is ready.
            bag.removeAll(); session = nil
            panel?.contentView = NSView()
            panel?.contentView?.wantsLayer = true
            panel?.contentView?.layer?.backgroundColor = NSColor.black.cgColor
            return
        }
        close(pause: false)
    }

    private func openIfPlaying(_ c: MainWindowController) {
        guard let s = c.session,
              PiPAuto.opens(enabled: automaticEnabled, playing: s.player.isPlaying, hasPicture: Self.hasPicture(s), alreadyOpen: panel != nil && owner === c)
        else { return }
        open(for: c, automatically: true)
    }

    // MARK: Where it is

    private static func aspect(of s: EditorSession) -> Double {
        let size = s.player.presentationSize
        if size.width > 1, size.height > 1 { return size.width / size.height }
        return s.isProject ? s.outputAspect : 16.0 / 9
    }

    private func visible(_ screen: NSScreen?) -> PiPRect {
        let f = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        return PiPRect(x: f.minX, y: f.minY, width: f.width, height: f.height)
    }

    private func place(using placement: PiPPlacement?, screen: NSScreen?) {
        guard let p = panel else { return }
        let vis = visible(screen)
        let size = PiPLayout.size(width: placement.map(\.width) ?? PiPLayout.defaultWidth(screen: vis), aspect: aspect, screen: vis)
        let f = PiPLayout.frame(width: size.width, height: size.height, corner: placement?.corner ?? .bottomRight, in: vis)
        p.contentAspectRatio = NSSize(width: aspect, height: 1)
        p.minSize = NSSize(width: PiPLayout.minimumWidth, height: (PiPLayout.minimumWidth / aspect).rounded())
        placing = true; defer { placing = false }
        p.setFrame(NSRect(x: f.x, y: f.y, width: f.width, height: f.height), display: true)
    }

    /// The screen under the window's middle (right after a drag `window.screen` can still name the screen it came from).
    private func screenUnder(_ p: NSWindow) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(NSPoint(x: p.frame.midX, y: p.frame.midY)) } ?? p.screen
    }

    private func currentCorner() -> PiPCorner {
        guard let p = panel else { return .bottomRight }
        let f = p.frame
        return PiPLayout.nearestCorner(of: PiPRect(x: f.minX, y: f.minY, width: f.width, height: f.height), in: visible(screenUnder(p)))
    }

    /// After a move or a resize: into the nearest corner of the screen it is on, and remembered for this source.
    func snapToCorner(animate: Bool) {
        guard let p = panel else { return }
        let corner = currentCorner(), vis = visible(screenUnder(p))
        let size = PiPLayout.size(width: p.frame.width, aspect: aspect, screen: vis)
        let f = PiPLayout.frame(width: size.width, height: size.height, corner: corner, in: vis)
        placing = true; defer { placing = false }
        p.setFrame(NSRect(x: f.x, y: f.y, width: f.width, height: f.height), display: true, animate: animate)
        prefs.setPipPlacement(PiPPlacement(width: size.width, corner: corner), for: placementKey)
    }

    func windowDidEndLiveResize(_ notification: Notification) { snapToCorner(animate: true) }

    /// Moves done by the app itself (placing, snapping) are not the person's.
    private var placing = false
    private var settleCheck: Timer?

    /// The person drags the window (the window server moves it): once the mouse is let go, into the nearest corner.
    func windowDidMove(_ notification: Notification) {
        guard !placing, panel != nil, settleCheck == nil else { return }
        settleCheck = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    t.invalidate(); self.settleCheck = nil
                    self.snapToCorner(animate: true)
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) { close(pause: false) }

    /// For the debug steps: where things are.
    var debugState: String {
        guard let p = panel else { return "closed" }
        let f = p.frame
        return String(format: "open auto=%@ frame=%.0f,%.0f %.0fx%.0f corner=%@ key=%@ window=%d", openedAutomatically ? "yes" : "no",
                      f.minX, f.minY, f.width, f.height, currentCorner().rawValue, placementKey, p.windowNumber)
    }
}

/// The floating window: no title bar, above other windows, on every space and over full-screen apps, never taking the app to
/// the front when clicked (the person stays in whatever they were doing).
final class PiPPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 203),
                   styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(b)?.isHidden = true }
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .black
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        hasShadow = true
        setAccessibilityLabel(L("Picture in Picture"))
    }

    override var canBecomeKey: Bool { true }
}

/// The picture, and over it, while the mouse is on it, the buttons: close, back to the window, 10 s back, play/pause, 10 s on.
final class PiPView: NSView {
    private let playerView = AVPlayerView()
    let controls: PiPControlsView
    private let player: PlayerController
    private let back: () -> Void

    init(player: PlayerController, duration: @escaping () -> MediaTime, back: @escaping () -> Void, close: @escaping () -> Void) {
        self.player = player
        self.back = back
        controls = PiPControlsView(player: player, duration: duration, back: back, close: close)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerView.player = player.player
        playerView.controlsStyle = .none
        playerView.allowsMagnification = false
        playerView.showsFullScreenToggleButton = false
        addSubview(playerView)
        addSubview(controls)
        controls.alphaValue = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        playerView.frame = bounds
        controls.frame = bounds
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The buttons show while the mouse is on the picture.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { showControls(true) }
    override func mouseExited(with event: NSEvent) { showControls(false); NSCursor.arrow.set() }
    /// For the debug steps: the buttons shown as if the mouse were on the picture.
    var controlsShown: Bool { controls.alphaValue > 0.5 }
    func showControls(_ on: Bool) {
        if on { controls.refreshSteps() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; controls.animator().alphaValue = on ? 1 : 0 }
    }

    // A button takes its click; anywhere else a drag moves the window (letting go puts it into the nearest corner) and a
    // double-click goes back.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        // The buttons' frames are in the (flipped) controls view's own coordinates.
        if let b = controls.control(at: controls.convert(p, from: self)) { return b }
        return bounds.contains(p) ? self : nil
    }

    /// The window server moves the window (0.23.4): the app used to move it itself at every mouse event, on the main thread that
    /// also updates the times, the bar and the editor 30 times a second, so the window trailed the mouse in jerks. The corner it
    /// goes to when let go is found once the drag is over (`PiPController.windowDidMove`).
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { back(); return }
        window?.performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " ": player.togglePlay()
        case String(UnicodeScalar(NSLeftArrowFunctionKey)!): player.skip(seconds: -PiPControlsView.skipSeconds)
        case String(UnicodeScalar(NSRightArrowFunctionKey)!): player.skip(seconds: PiPControlsView.skipSeconds)
        default: super.keyDown(with: event)
        }
    }
}

/// The shade and the buttons over the floating picture. AppKit buttons, not SwiftUI ones: the window never becomes the active
/// app's window (it must not pull MacPlayer to the front), and a SwiftUI button there used its first click only to make the window
/// key — every button needed two clicks (0.23.2, found by the maintainer). These take the first click.
final class PiPControlsView: NSView {
    static let skipSeconds = 10.0
    let close = PiPButton(symbol: "xmark", size: 12, label: L("Close"))
    let back = PiPButton(symbol: "pip.exit", size: 12, label: L("Back to the window"))
    let rewind = PiPButton(symbol: "gobackward.10", size: 15, label: L("Back 10 seconds"))
    let play = PiPButton(symbol: "pause.fill", size: 20, label: L("Pause"))
    let forward = PiPButton(symbol: "goforward.10", size: 15, label: L("Forward 10 seconds"))
    let previousVideo = PiPButton(symbol: "backward.end.fill", size: 13, label: L("Previous Video"))
    let nextVideo = PiPButton(symbol: "forward.end.fill", size: 13, label: L("Next Video"))
    /// Whether the window plays a list, and whether it has a video before / after this one (asked when the buttons show).
    var videoSteps: () -> (shown: Bool, previous: Bool, next: Bool) = { (false, false, false) }
    private var steps: (shown: Bool, previous: Bool, next: Bool) = (false, false, false)
    private var isLive = false
    private let shade = CAGradientLayer()
    private let player: PlayerController
    private var bag = Set<AnyCancellable>()

    var buttons: [PiPButton] { [close, back, previousVideo, rewind, play, forward, nextVideo] }

    /// Asks again which videos are before and after (a list may change while the window floats).
    func refreshSteps() {
        steps = videoSteps()
        previousVideo.isEnabled = steps.previous
        nextVideo.isEnabled = steps.next
        needsLayout = true
    }

    /// The bar to move along the video (0.23.3), with the time played and the whole length above it.
    let scrubber: PiPScrubber
    private let elapsed = NSTextField(labelWithString: "")
    private let total = NSTextField(labelWithString: "")

    init(player: PlayerController, duration: @escaping () -> MediaTime, back goBack: @escaping () -> Void, close shut: @escaping () -> Void) {
        self.player = player
        scrubber = PiPScrubber(player: player, duration: duration)
        super.init(frame: .zero)
        wantsLayer = true
        shade.colors = [NSColor.black.withAlphaComponent(0.55).cgColor, NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.45).cgColor]
        shade.locations = [0, 0.35, 0.65, 1]
        layer?.addSublayer(shade)
        close.onClick = shut
        back.onClick = goBack
        rewind.onClick = { [weak player] in player?.skip(seconds: -Self.skipSeconds) }
        play.onClick = { [weak player] in player?.togglePlay() }
        forward.onClick = { [weak player] in player?.skip(seconds: Self.skipSeconds) }
        buttons.forEach(addSubview)
        for l in [elapsed, total] {
            l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium); l.textColor = .white
            l.shadow = { let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.6); sh.shadowBlurRadius = 2; return sh }()
            addSubview(l)
        }
        total.alignment = .right
        addSubview(scrubber)
        player.$currentTime.receive(on: DispatchQueue.main).sink { [weak self] t in
            guard let self else { return }
            let d = duration()
            self.elapsed.stringValue = Format.duration(self.scrubber.dragTime ?? t)
            self.total.stringValue = Format.duration(d)
            self.scrubber.needsDisplay = true
        }.store(in: &bag)
        player.$isPlaying.receive(on: DispatchQueue.main).sink { [weak self] on in
            self?.play.setSymbol(on ? "pause.fill" : "play.fill", label: on ? L("Pause") : L("Play"))
        }.store(in: &bag)
        // A live stream cannot be moved along.
        player.$isLive.receive(on: DispatchQueue.main).sink { [weak self] live in
            self?.isLive = live; self?.needsLayout = true
            self?.scrubber.isHidden = live; self?.elapsed.isHidden = live; self?.total.isHidden = live
        }.store(in: &bag)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.frame = bounds
        CATransaction.commit()
        let small = 26.0, pad = 8.0
        // Top corners: leaving (close on the left, back to the window on the right), apart from the playing controls.
        close.frame = NSRect(x: pad, y: pad, width: small, height: small)
        back.frame = NSRect(x: bounds.width - pad - small, y: pad, width: small, height: small)
        // The middle row, symmetric around play, the most used biggest: ⏮ (other video) · ↺10 · ▶︎ · ↻10 · ⏭ (other video).
        // All five fit from 300 points (0.23.7: at 380 a usual 373-point window lost ±10 and its ⏮ ⏭ looked like the old 10 s
        // buttons). Only a really small window keeps ⏮ ▶︎ ⏭ (← → still step 10 s); a live stream has no ±10; a single file no ⏮ ⏭.
        let skips = !isLive && bounds.width >= 300
        rewind.isHidden = !skips; forward.isHidden = !skips
        previousVideo.isHidden = !steps.shown; nextVideo.isHidden = !steps.shown
        let row: [(PiPButton, CGFloat)] = [(previousVideo, 30), (rewind, 34), (play, 44), (forward, 34), (nextVideo, 30)].filter { !$0.0.isHidden }
        let gap = min(20.0, max(8.0, bounds.width * 0.035))
        let width = row.reduce(0) { $0 + $1.1 } + gap * CGFloat(max(0, row.count - 1))
        var x = bounds.midX - width / 2
        for (b, size) in row {
            b.frame = NSRect(x: x, y: bounds.midY - size / 2, width: size, height: size)
            x += size + gap
        }
        // Along the bottom: the bar (its clickable height is taller than the line drawn), the times just above it.
        let barHeight = 18.0
        scrubber.frame = NSRect(x: 10, y: bounds.height - barHeight - 4, width: max(0, bounds.width - 20), height: barHeight)
        elapsed.frame = NSRect(x: 14, y: scrubber.frame.minY - 15, width: 90, height: 15)
        total.frame = NSRect(x: bounds.width - 14 - 90, y: scrubber.frame.minY - 15, width: 90, height: 15)
    }

    /// The visible button under a point of this view, if any.
    func button(at p: NSPoint) -> PiPButton? { buttons.first { !$0.isHidden && $0.frame.contains(p) } }

    /// The time shown at once (a drag on the bar), before the player gets there.
    func showTime(_ t: MediaTime) { elapsed.stringValue = Format.duration(t) }

    /// The button or the bar under a point of this view, if any.
    func control(at p: NSPoint) -> NSView? {
        if let b = button(at: p) { return b }
        return !scrubber.isHidden && scrubber.frame.contains(p) ? scrubber : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { control(at: convert(point, from: superview)) }
}

/// The bar along the bottom of the floating picture (0.23.3): what is played in white, a knob at the playhead; a click jumps
/// there, a drag moves along (the picture follows while dragging). It takes the first click like the buttons, and shows the hand.
final class PiPScrubber: NSView {
    private let player: PlayerController
    private let duration: () -> MediaTime
    /// Where a drag is now (the time shown while dragging), nil when not dragging.
    private(set) var dragTime: MediaTime?
    private var lastSeek = Date.distantPast
    private var hovering = false { didSet { needsDisplay = true } }

    init(player: PlayerController, duration: @escaping () -> MediaTime) {
        self.player = player
        self.duration = duration
        super.init(frame: .zero)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L("Position"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The playhead as a share of the length (0…1).
    var fraction: Double {
        let d = duration().seconds
        guard d > 0 else { return 0 }
        return min(1, max(0, (dragTime ?? player.currentTime).seconds / d))
    }

    private var track: NSRect {
        let h: CGFloat = hovering || dragTime != nil ? 5 : 3
        return NSRect(x: 6, y: bounds.midY - h / 2, width: max(0, bounds.width - 12), height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let t = track
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: t, xRadius: t.height / 2, yRadius: t.height / 2).fill()
        let played = NSRect(x: t.minX, y: t.minY, width: t.width * fraction, height: t.height)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: played, xRadius: t.height / 2, yRadius: t.height / 2).fill()
        let r: CGFloat = hovering || dragTime != nil ? 7 : 5
        let knob = NSRect(x: played.maxX - r, y: t.midY - r, width: r * 2, height: r * 2)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.5); sh.shadowBlurRadius = 3; sh.set()
        NSColor.white.setFill(); NSBezierPath(ovalIn: knob).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The time under a point of this view.
    func time(at p: NSPoint) -> MediaTime {
        let t = track, share = t.width > 0 ? min(1, max(0, (p.x - t.minX) / t.width)) : 0
        return MediaTime(seconds: duration().seconds * share, timescale: 600)
    }

    override func mouseDown(with event: NSEvent) {
        guard duration().seconds > 0 else { return }
        move(to: time(at: convert(event.locationInWindow, from: nil)), final: false)
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let t = time(at: convert(e.locationInWindow, from: nil))
            if e.type == .leftMouseUp { move(to: t, final: true); break }
            move(to: t, final: false)
        }
    }

    /// While dragging, the player follows (at most 30 times a second); an exact seek where the mouse is let go.
    private func move(to t: MediaTime, final: Bool) {
        dragTime = final ? nil : t
        needsDisplay = true
        if final {
            Task { await player.seek(to: t) }
        } else if Date().timeIntervalSince(lastSeek) > 1.0 / 30 {
            lastSeek = Date()
            player.scrub(to: t)        // chases the newest place, never a queue of old ones
        }
        (superview as? PiPControlsView)?.showTime(t)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; NSCursor.pointingHand.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
    override func mouseExited(with event: NSEvent) { hovering = false; NSCursor.arrow.set() }
}

/// A round button over the picture: acts on the first click (also when its window is not the key one) and shows the pointing hand.
final class PiPButton: NSButton {
    var onClick: (() -> Void)?

    init(symbol: String, size: CGFloat, label: String) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        contentTintColor = .white
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        target = self
        action = #selector(clicked)
        setSymbol(symbol, label: label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setSymbol(_ symbol: String, label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        toolTip = label
        setAccessibilityLabel(label)
    }

    @objc private func clicked() { onClick?() }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Acts as the mouse goes down (0.23.3): nothing to wait for (a button's own tracking waits for the release, and a release that
    /// went elsewhere left a click without effect), and the press shows for a moment.
    /// A button that cannot act now (no video before or after) is dimmed and takes no click.
    override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.35 } }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
        onClick?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.layer?.backgroundColor = NSColor.black.withAlphaComponent(self.hovering ? 0.7 : 0.45).cgColor
        }
    }
    override func mouseUp(with event: NSEvent) {}

    // The pointing hand: cursor rectangles only work in the key window, and this one rarely is, so the tracking area sets it.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    private var cursor: NSCursor { isEnabled ? .pointingHand : .arrow }
    override func mouseEntered(with event: NSEvent) { hovering = isEnabled; cursor.set() }
    override func mouseMoved(with event: NSEvent) { cursor.set() }
    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseExited(with event: NSEvent) { hovering = false; NSCursor.arrow.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    private(set) var hovering = false {
        didSet { layer?.backgroundColor = NSColor.black.withAlphaComponent(hovering ? 0.7 : 0.45).cgColor }
    }
}

/// The right-click item on the picture (viewers and editors alike).
@MainActor
enum PiPMenu {
    static func item(for s: EditorSession) -> NSMenuItem? {
        guard PiPController.hasPicture(s),
              let c = (NSApp.delegate as? AppDelegate)?.controllers.first(where: { $0.session === s }) else { return nil }
        let open = PiPController.shared.owner === c && PiPController.shared.isOpen
        let item = NSMenuItem(title: open ? L("Exit Picture in Picture") : L("Picture in Picture"), action: #selector(CanvasMenuTarget.run(_:)), keyEquivalent: "")
        let target = CanvasMenuTarget { [weak c] in if let c { PiPController.shared.toggle(for: c) } }
        item.target = target; item.representedObject = target
        return item
    }
}
