import AppKit
import Combine
import SwiftUI
import MacPlayerCore
import MacPlayerMedia

/// How things are marked for removal (0.24.1): picked by clicking on them (the selection model finds their edges) or painted.
enum EraseMode: String, CaseIterable { case pick, brush }

/// Removing things from a photo (0.24.0; picking and keeping 0.24.1): click on what should go (or paint over it), press Remove. The
/// photo file is never changed; the project keeps the marks, and every removal is one undo.
struct ErasePane: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        if session.photoAnimation != nil {
            Text(L("Objects can be removed from still photos only.")).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            ToolCard(title: L("Remove Objects"), icon: "eraser", onReset: session.eraseSteps.isEmpty ? nil : { session.restoreErasedPhoto() }) {
                if ObjectSelector.isAvailable {
                    Picker(L("Mark by"), selection: $session.eraseMode) {
                        Label(L("Click on Objects"), systemImage: "hand.tap").tag(EraseMode.pick)
                        Label(L("Paint"), systemImage: "paintbrush.pointed").tag(EraseMode.brush)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                Picker(L("Marks are"), selection: $session.eraseKeep) {
                    Text(L("To Remove")).tag(false)
                    Text(L("To Keep")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
                .help(L("Mark what must stay untouched (a person next to what goes): it is never changed."))
                Text(hint).font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if session.eraseMode == .brush {
                    SliderRow(title: L("Brush size"), value: Binding(get: { session.eraseBrush * 100 }, set: { session.eraseBrush = $0 / 100 }), range: 0.5...12, format: "%.1f %%")
                } else {
                    HStack(spacing: 8) {
                        SwiftUI.Button { session.eraseStartNewThing() } label: { Label(L("Another Object"), systemImage: "plus.viewfinder") }
                            .disabled(session.eraseDraft.picks.isEmpty).pointerStyle(.link)
                            .help(L("The next click picks another object (or hold ⇧ while clicking)"))
                        if session.eraseSelecting { ProgressView().controlSize(.small).accessibilityLabel(L("Selecting")) }
                    }
                }
                if let p = session.eraseProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: p).accessibilityLabel(L("Removing"))
                        Text(L("Removing… (on this Mac, a few seconds)")).font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    SwiftUI.Button { session.applyErase() } label: { Label(L("Remove"), systemImage: "eraser.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(session.eraseDraft.isEmpty || session.eraseProgress != nil || session.eraseSelecting)
                        .keyboardShortcut(.return, modifiers: [])
                        .pointerStyle(.link)
                        .help(L("Remove what is marked (Return)"))
                    SwiftUI.Button { session.eraseUndoMark() } label: { Image(systemName: "arrow.uturn.backward") }
                        .controlSize(.large).disabled(!session.eraseDraft.hasMarks).pointerStyle(.link)
                        .help(L("Take back the last click or stroke"))
                        .accessibilityLabel(L("Take back the last click or stroke"))
                    SwiftUI.Button { session.clearErasePending() } label: { Label(L("Clear Marks"), systemImage: "xmark.circle") }
                        .controlSize(.large).disabled(!session.eraseDraft.hasMarks).pointerStyle(.link)
                }
                if !session.eraseSteps.isEmpty {
                    HStack {
                        Text(LF("Removed %d times", session.eraseSteps.count)).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button(L("Restore Original Photo")) { session.restoreErasedPhoto() }.buttonStyle(.borderless).font(.caption)
                    }
                }
            }
            Text(L("Everything runs on this Mac only (the SAM 2.1 and LaMa models, built into MacPlayer). The photo file itself is never changed: save the result with Export."))
                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        switch (session.eraseMode, session.eraseKeep) {
        case (.pick, false): return L("Click on what should go; click again on a part it missed, ⌥-click on a part it took by mistake. ⇧-click picks another object.")
        case (.pick, true): return L("Click on what must stay (a person, a face) so it is never touched, even where the removal reaches over it.")
        case (.brush, false): return L("Paint over what should go — a person, a hand, writing — then press Remove. Paint a little past its edges.")
        case (.brush, true): return L("Paint over what must stay untouched next to what goes.")
        }
    }
}

/// The brush on the photo: painted strokes in see-through red, and a ring the size of the brush under the mouse. Takes the
/// mouse only while the Remove Objects tool is open.
@MainActor
final class EraseBrushView: NSView {
    private weak var session: EditorSession?
    private weak var host: PhotoHostView?
    private var bag = Set<AnyCancellable>()
    private var hover: CGPoint?

    init(session: EditorSession, host: PhotoHostView) {
        self.session = session; self.host = host
        super.init(frame: .zero)
        session.$eraseDraft.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$eraseOverlay.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$eraseKeep.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$eraseMode.receive(on: DispatchQueue.main).sink { [weak self] _ in DispatchQueue.main.async { self?.needsDisplay = true; self?.window?.invalidateCursorRects(for: self ?? NSView()) } }.store(in: &bag)
        session.$eraseBrush.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$activeTool.receive(on: DispatchQueue.main).sink { [weak self] _ in DispatchQueue.main.async { self?.needsDisplay = true; self?.window?.invalidateCursorRects(for: self ?? NSView()) } }.store(in: &bag)
        session.$photoImage.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        setAccessibilityLabel(L("Mark what to remove"))
    }

    required init?(coder: NSCoder) { fatalError() }

    private var active: Bool { session?.photoEraseEditing ?? false }

    override func hitTest(_ point: NSPoint) -> NSView? { active ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A point of this view as a place on the photo (fractions from the top-left).
    func photoPoint(_ p: CGPoint) -> EraseDot? {
        guard let r = host?.pictureRect(), r.width > 1, r.height > 1 else { return nil }
        return EraseDot(x: min(1, max(0, (p.x - r.minX) / r.width)), y: min(1, max(0, (r.maxY - p.y) / r.height)))
    }

    private func viewPoint(_ d: EraseDot, in r: CGRect) -> CGPoint { CGPoint(x: r.minX + d.x * r.width, y: r.maxY - d.y * r.height) }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard active, let s = session, let r = host?.pictureRect(), r.contains(p), let d = photoPoint(p) else { return }
        if s.eraseMode == .pick {
            s.eraseClick(at: d, subtract: event.modifierFlags.contains(.option), newThing: event.modifierFlags.contains(.shift))
        } else {
            s.beginEraseStroke(at: d)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hover = p
        guard active, session?.eraseMode == .brush, let d = photoPoint(p) else { return }
        session?.continueEraseStroke(to: d)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hover = convert(event.locationInWindow, from: nil); if active { needsDisplay = true } }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func resetCursorRects() { if active { addCursorRect(bounds, cursor: session?.eraseMode == .pick ? .pointingHand : .crosshair) } }

    override func draw(_ dirtyRect: NSRect) {
        guard active, let s = session, let r = host?.pictureRect(), r.width > 1 else { return }
        let short = min(r.width, r.height)
        let cg = NSGraphicsContext.current?.cgContext
        cg?.saveGState(); cg?.clip(to: r)            // only on the photo (a stroke near its edge stops there)
        // What the clicks select (red: goes, green: stays), as the selection model found it.
        if let o = s.eraseOverlay, !s.eraseDraft.picks.isEmpty {
            cg?.saveGState(); cg?.setAlpha(0.45); cg?.draw(o.image, in: r); cg?.restoreGState()
        }
        // Strokes: each kind in one see-through layer, so where they cross is not darker (what will go is one area).
        for (strokes, colour) in [(s.eraseDraft.strokes, NSColor.systemRed), (s.eraseDraft.keepStrokes, NSColor.systemGreen)] where !strokes.isEmpty {
            cg?.saveGState(); cg?.setAlpha(0.45); cg?.beginTransparencyLayer(auxiliaryInfo: nil)
            colour.setStroke(); colour.setFill()
            for stroke in strokes {
                let width = max(1, stroke.radius * short * 2)
                let pts = stroke.points.map { viewPoint($0, in: r) }
                guard let first = pts.first else { continue }
                let path = NSBezierPath()
                path.move(to: first)
                if pts.count == 1 { path.appendOval(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width)) }
                for p in pts.dropFirst() { path.line(to: p) }
                path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
                // A stroke is a fat line; a single dot a filled disc.
                if pts.count == 1 { path.fill() } else { path.stroke() }
            }
            cg?.endTransparencyLayer(); cg?.restoreGState()
        }
        // The clicks: a white dot with + (part of the thing) or − (not part of it).
        for pick in s.eraseDraft.picks {
            for c in pick.clicks {
                let p = viewPoint(EraseDot(x: c.x, y: c.y), in: r)
                let dot = NSBezierPath(ovalIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
                (c.on ? (pick.keep ? NSColor.systemGreen : NSColor.systemRed) : NSColor.darkGray).setFill(); dot.fill()
                NSColor.white.setStroke(); dot.lineWidth = 2; dot.stroke()
                let sign = NSBezierPath()
                sign.move(to: CGPoint(x: p.x - 3.5, y: p.y)); sign.line(to: CGPoint(x: p.x + 3.5, y: p.y))
                if c.on { sign.move(to: CGPoint(x: p.x, y: p.y - 3.5)); sign.line(to: CGPoint(x: p.x, y: p.y + 3.5)) }
                sign.lineWidth = 1.8; sign.stroke()
            }
        }
        cg?.restoreGState()
        guard s.eraseMode == .brush else { return }
        // The brush under the mouse.
        if let h = hover, r.contains(h) {
            let d = s.eraseBrush * short * 2
            let ring = NSBezierPath(ovalIn: CGRect(x: h.x - d / 2, y: h.y - d / 2, width: d, height: d))
            ring.lineWidth = 1.5
            NSColor.white.withAlphaComponent(0.9).setStroke(); ring.stroke()
            let inner = NSBezierPath(ovalIn: CGRect(x: h.x - d / 2 + 1.5, y: h.y - d / 2 + 1.5, width: d - 3, height: d - 3))
            inner.lineWidth = 1; NSColor.black.withAlphaComponent(0.5).setStroke(); inner.stroke()
        }
    }
}
