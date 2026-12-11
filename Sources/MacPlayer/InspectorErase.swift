import AppKit
import Combine
import SwiftUI
import MacPlayerCore
import MacPlayerMedia

/// Removing things from a photo (0.24.0): paint over what should go, press Remove. The photo file is never changed; the project
/// keeps the strokes, and every removal is one undo.
struct ErasePane: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        if session.photoAnimation != nil {
            Text(L("Objects can be removed from still photos only.")).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            ToolCard(title: L("Remove Objects"), icon: "eraser", onReset: session.eraseSteps.isEmpty ? nil : { session.restoreErasedPhoto() }) {
                Text(L("Paint over what should go — a person, a hand, writing — then press Remove. Paint a little past its edges."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                SliderRow(title: L("Brush size"), value: Binding(get: { session.eraseBrush * 100 }, set: { session.eraseBrush = $0 / 100 }), range: 0.5...12, format: "%.1f %%")
                if let p = session.eraseProgress {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: p).accessibilityLabel(L("Removing"))
                        Text(L("Removing… (on this Mac, a few seconds)")).font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    SwiftUI.Button { session.applyErase() } label: { Label(L("Remove"), systemImage: "eraser.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(session.erasePending.isEmpty || session.eraseProgress != nil)
                        .keyboardShortcut(.return, modifiers: [])
                        .pointerStyle(.link)
                        .help(L("Remove what is painted (Return)"))
                    SwiftUI.Button { session.clearErasePending() } label: { Label(L("Clear Painting"), systemImage: "xmark.circle") }
                        .controlSize(.large).disabled(session.erasePending.isEmpty).pointerStyle(.link)
                }
                if !session.eraseSteps.isEmpty {
                    HStack {
                        Text(LF("Removed %d times", session.eraseSteps.count)).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button(L("Restore Original Photo")) { session.restoreErasedPhoto() }.buttonStyle(.borderless).font(.caption)
                    }
                }
            }
            Text(L("Removal runs on this Mac only (the LaMa model, built into MacPlayer). The photo file itself is never changed: save the result with Export."))
                .font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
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
        session.$erasePending.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$eraseBrush.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        session.$activeTool.receive(on: DispatchQueue.main).sink { [weak self] _ in DispatchQueue.main.async { self?.needsDisplay = true; self?.window?.invalidateCursorRects(for: self ?? NSView()) } }.store(in: &bag)
        session.$photoImage.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }.store(in: &bag)
        setAccessibilityLabel(L("Paint what to remove"))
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
        guard active, let s = session, let d = photoPoint(convert(event.locationInWindow, from: nil)) else { return }
        s.beginEraseStroke(at: d)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hover = p
        guard active, let d = photoPoint(p) else { return }
        session?.continueEraseStroke(to: d)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hover = convert(event.locationInWindow, from: nil); if active { needsDisplay = true } }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func resetCursorRects() { if active { addCursorRect(bounds, cursor: .crosshair) } }

    override func draw(_ dirtyRect: NSRect) {
        guard active, let s = session, let r = host?.pictureRect(), r.width > 1 else { return }
        let short = min(r.width, r.height)
        // All strokes in one see-through layer, so where they cross is not darker (what will go is one area).
        let cg = NSGraphicsContext.current?.cgContext
        cg?.saveGState(); cg?.clip(to: r)            // only on the photo (a stroke near its edge stops there)
        cg?.setAlpha(0.45); cg?.beginTransparencyLayer(auxiliaryInfo: nil)
        NSColor.systemRed.setStroke(); NSColor.systemRed.setFill()
        for stroke in s.erasePending {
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
