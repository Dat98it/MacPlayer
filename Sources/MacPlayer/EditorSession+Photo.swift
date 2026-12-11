import AppKit
import Foundation
import MacPlayerCore
import MacPlayerMedia

/// A picture opened for looking at and editing. It uses the same session, edit history, panels and renderer as a video; what differs is that
/// the picture is drawn into an image (no player, no timeline) and that it is saved as a picture.
extension EditorSession {
    /// The longest side of the copy the screen preview is drawn from. Bigger than any window needs, so zooming in stays sharp.
    static let photoPreviewPixels = 3200
    /// The longest side of the frames an animation is drawn from.
    static let animationPreviewPixels = 960

    /// The question before the photo of a project is changed; a test answers it without a dialog.
    nonisolated(unsafe) static var confirmReplacePhoto: (NSAlert) -> Bool = { $0.runModal() == .alertFirstButtonReturn }

    var isPhoto: Bool { project.kind == .photo }

    /// A photo opened to look at (the playlist side).
    static func openPhoto(url: URL) async throws -> EditorSession {
        let info = try PhotoLoader.info(url: url)
        let fs = AppEnvironment.shared.fs
        let src = SourceRef(path: url.path, bookmark: Bookmarks.make(url), fingerprint: try? fs.fingerprint(url.path), info: info)
        let project = Project(name: url.deletingPathExtension().lastPathComponent, kind: .photo, sources: [src])
        let s = EditorSession(project: project, projectPath: nil, role: .viewer)
        try await s.attachPhoto(url: url, info: info)
        return s
    }

    // MARK: The one photo of a photo project

    /// An empty photo project gets its photo.
    func choosePhoto(_ url: URL) async {
        switch ProjectRules.canAdd(paths: [url.path], to: project) {
        case .ok: break
        case .photoAlreadyChosen: await replacePhoto(url); return
        default: flash(Self.ruleText(ProjectRules.canAdd(paths: [url.path], to: project)), error: true); return
        }
        do {
            let info = try PhotoLoader.info(url: url)
            let ref = SourceRef(path: url.path, bookmark: Bookmarks.make(url), fingerprint: try? env.fs.fingerprint(url.path), info: info)
            edit("Choose photo", refreshPreview: false) { p in p.sources = [ref]; if p.name.isEmpty { p.name = url.deletingPathExtension().lastPathComponent } }
            try await attachPhoto(url: url, info: info)
            notice = nil
        } catch { flash(LF("“%@” cannot be opened.", url.lastPathComponent) + " " + ((error as? CustomStringConvertible)?.description ?? error.localizedDescription), error: true) }
    }

    /// Puts another photo in the project. The edit stays (colour, effects, text, logos); the crop and the turn start again when the new
    /// photo has another shape. One undo step; the old photo file is not touched.
    func replacePhoto(_ url: URL, ask: Bool = true) async {
        guard isPhoto, ImageFiles.isCandidate(url.path) else { flash(L("Choose a photo."), error: true); return }
        guard let info = try? PhotoLoader.info(url: url), let v = info.primaryVideo else { flash(LF("“%@” cannot be opened.", url.lastPathComponent), error: true); return }
        if ask, !project.sources.isEmpty {
            let a = NSAlert()
            a.messageText = LF("Use “%@” as the photo of this project?", url.lastPathComponent)
            a.informativeText = L("The colour, effects, text and logos stay. The crop and the turn start again if the new photo has another shape. The old photo file is not changed or removed. You can undo this.")
            a.addButton(withTitle: L("Change Photo")); a.addButton(withTitle: L("Cancel"))
            guard Self.confirmReplacePhoto(a) else { return }
        }
        let oldShape = project.sources.first?.info?.primaryVideo.map { Double($0.width) / Double(max(1, $0.height)) }
        let newShape = Double(v.width) / Double(max(1, v.height))
        let ref = SourceRef(path: url.path, bookmark: Bookmarks.make(url), fingerprint: try? env.fs.fingerprint(url.path), info: info)
        edit("Change photo", refreshPreview: false) { p in
            p.sources = [ref]
            if let o = oldShape, abs(o - newShape) > 0.01 { p.look.crop = .full; p.look.rotation = 0; p.look.flipHorizontal = false; p.look.flipVertical = false }
        }
        try? await attachPhoto(url: url, info: info)
        notice = nil
    }

    /// Why media cannot go into this project, in the person's words.
    static func ruleText(_ d: ProjectRules.AddDecision) -> String {
        switch d {
        case .ok: return ""
        case .wrongKind(project: .video): return L("This is a video project: only videos go on its timeline. Photos can be added as layers (File ▸ Add Overlay Picture…).")
        case .wrongKind(project: .photo): return L("This is a photo project: it holds one photo. Make a video project for videos.")
        case .photoAlreadyChosen, .onePhotoOnly: return L("A photo project holds one photo. Make another photo project for the others.")
        case .notMedia: return L("Only videos and photos can be added.")
        }
    }

    func attachPhoto(url: URL, info: MediaInfo) async throws {
        sourceURL = url
        self.info = info
        if let id = project.sources.first?.id { sourceURLs[id] = url; infos[id] = info }
        if project.sources.first?.info != info { mutateQuietly { $0.sources[0].info = info } }
        let max = Self.photoPreviewPixels
        photoAnimation = PhotoLoader.animation(url: url)
        photoFrames = []; photoFrameBases = []
        if let animation = photoAnimation {
            // An animation is drawn from smaller frames (every edit draws all of them).
            let side = Self.animationPreviewPixels
            let frames: [CGImage] = try await Task.detached(priority: .userInitiated) { try (0..<animation.frameCount).map { try PhotoLoader.frame(url: url, index: $0, maxPixel: side) } }.value
            photoFrameBases = frames.map { CIImage(cgImage: $0) }
            photoBase = PhotoLoader.Loaded(image: photoFrameBases[0], pixelWidth: info.primaryVideo?.width ?? frames[0].width, pixelHeight: info.primaryVideo?.height ?? frames[0].height, colorSpace: frames[0].colorSpace)
            photoPlaying = true
        } else {
            photoBase = try await Task.detached(priority: .userInitiated) { try PhotoLoader.preview(url: url, maxPixel: max) }.value
        }
        photoZoom = 1; photoOffset = .zero
        // An animation is saved as one: an animated PNG stays a PNG (all its colours), the others become a GIF (WebP cannot be written).
        if photoAnimation != nil { photoDraft.options.format = PhotoFormat.matching(extension: url.pathExtension) == .png || url.pathExtension.lowercased() == "apng" ? .png : .gif }
        else if let own = PhotoFormat.matching(extension: url.pathExtension) { photoDraft.options.format = own }      // saved in the format it came in unless told otherwise
        if ProcessInfo.processInfo.environment["MACPLAYER_START_TAB"] == nil { activeTool = .picture }
        photoCropRatio = nil
        updateCropEditing(tool: activeTool)
        renderPhoto()
        // Development aid: MACPLAYER_DEV_CROP="x,y,w,h" puts a frame on the picture, to look at the crop tool.
        if let v = ProcessInfo.processInfo.environment["MACPLAYER_DEV_CROP"]?.split(separator: ",").compactMap({ Double($0) }), v.count == 4, project.look.crop.isFull { setPhotoCropFrame(CropRect(x: v[0], y: v[1], width: v[2], height: v[3]), coalesce: nil) }
    }

    /// Draws the picture with the edit as it stands. Several in a row (a slider being dragged) only show the last one.
    func renderPhoto() {
        guard let base = photoBase else { return }
        photoRenderGeneration += 1
        let generation = photoRenderGeneration
        let source = canvasProject                // a drag in progress shows on the photo before it is in the project
        var look = source.look
        if colorCompare { look.color = ColorAdjust() }
        let overlays = source.overlays.filter { !CanvasLift.contains($0.id) }      // a thing being dragged is drawn by the editor until the drop
        if photoCropEditing { look.crop = .full; look.canvas = .source }          // the whole picture, so the frame has all of it to sit on
        // Painting what to remove (0.24.0): the photo as it came, upright, whole, with nothing on it, so the strokes are where they look.
        let erasing = photoEraseEditing
        if erasing { look.crop = .full; look.canvas = .source; look.rotation = 0; look.flipHorizontal = false; look.flipVertical = false }
        let logos = PhotoLogo.load(source.overlayClips.filter { !CanvasLift.contains($0.id) }) { [weak self] path in
            if let i = self?.photoLogoCache[path] { return i }
            let i = PhotoLogo.readImage(path); self?.photoLogoCache[path] = i; return i
        }
        final class Job: @unchecked Sendable { let base: PhotoLoader.Loaded; let look: VideoLook; let overlays: [TextOverlay]; let logos: [PhotoLogo]
            init(_ b: PhotoLoader.Loaded, _ l: VideoLook, _ o: [TextOverlay], _ g: [PhotoLogo]) { base = b; look = l; overlays = o; logos = g } }
        let job = Job(erasedPreview(base), look, erasing ? [] : overlays, photoCropEditing || erasing ? [] : logos)
        let frames = photoFrameBases
        if frames.count > 1 { photoFrames = [] }          // the one edited frame shows at once; the animation comes back when all frames are drawn
        final class Frames: @unchecked Sendable { let list: [CIImage]; init(_ l: [CIImage]) { list = l } }
        let box = Frames(frames)
        Task.detached(priority: .userInitiated) { [weak self] in
            let image = PhotoRenderer.render(base: job.base.image, look: job.look, overlays: job.overlays, logos: job.logos)
            let cg = PhotoRenderer.cgImage(image, colorSpace: job.base.colorSpace)
            await MainActor.run { if let self, self.photoRenderGeneration == generation { self.photoImage = cg; self.photoShownGeneration = generation } }
            guard box.list.count > 1 else { return }
            // An animation: every frame gets the same edit; they replace the one frame when all are ready.
            var drawn: [CGImage] = []
            for f in box.list {
                if await MainActor.run(body: { self?.photoRenderGeneration != generation }) { return }
                if let cg = PhotoRenderer.cgImage(PhotoRenderer.render(base: f, look: job.look, overlays: job.overlays, logos: job.logos), colorSpace: job.base.colorSpace) { drawn.append(cg) }
            }
            await MainActor.run { if let self, self.photoRenderGeneration == generation { self.photoFrames = drawn } }
        }
    }

    /// The size the saved picture has with the edit as it stands (before any size limit).
    var photoOutputSize: CGSize? {
        guard let v = info?.primaryVideo else { return nil }
        return PhotoRenderer.outputSize(source: CGSize(width: v.width, height: v.height), look: project.look)
    }

    /// The size, to the pixel, that saving gives with the edit and the size limit as they stand now.
    var photoSavedSize: (width: Int, height: Int)? {
        guard let v = info?.primaryVideo else { return nil }
        let p = PhotoExporter.plannedSize(width: Double(v.width), height: Double(v.height), look: project.look, maxLongEdge: photoDraft.options.maxLongEdge)
        return (p.width, p.height)
    }

    // MARK: Cropping on the picture

    /// The frame is drawn when a photo is open on its Picture tool and the frame is switched on.
    // MARK: Removing things (0.24.0)

    /// The person is painting what to remove (the Remove Objects tool of a still photo).
    var photoEraseEditing: Bool { isPhoto && activeTool == .erase && photoAnimation == nil }

    /// The steps done so far.
    var eraseSteps: [EraseStep] { project.look.erase ?? [] }

    /// The preview's base with the removals done: ready → that; not yet → the last one ready (or the photo), and the work starts.
    func erasedPreview(_ base: PhotoLoader.Loaded) -> PhotoLoader.Loaded {
        let steps = canvasProject.look.erase ?? []
        guard !steps.isEmpty, photoAnimation == nil, let url = sourceURL else { return base }
        if let e = erasedBase, e.steps == steps { var b = base; b.image = e.image; return b }
        startErase(steps, url: url, previewSize: base.image.extent.size)
        if let e = erasedBase, steps.starts(with: e.steps) { var b = base; b.image = e.image; return b }
        return base
    }

    private func startErase(_ steps: [EraseStep], url: URL, previewSize: CGSize) {
        guard eraseWorking != steps else { return }
        eraseWorking = steps
        eraseProgress = 0
        Task.detached(priority: .userInitiated) { [weak self] in
            let done = try? PhotoErase.cleaned(source: url, steps: steps) { p in
                Task { @MainActor in if self?.eraseWorking == steps { self?.eraseProgress = p } }
                return true
            }
            // The preview's size: the finished photo made as small as the preview copy.
            var small: CIImage?
            if let done {
                let k = Double(previewSize.width) / Double(max(1, done.width))
                let full = CIImage(cgImage: done)
                small = k < 0.999 ? full.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1]) : full
            }
            await MainActor.run {
                guard let self, self.eraseWorking == steps else { return }
                self.eraseWorking = nil; self.eraseProgress = nil
                if let small { self.erasedBase = (steps, small.transformed(by: CGAffineTransform(translationX: -small.extent.minX, y: -small.extent.minY))) }
                else { self.flash(L("The objects could not be removed from this photo."), error: true) }
                self.renderPhoto()
            }
        }
    }

    /// A stroke painted on the photo (fractions of the upright photo, radius of the brush now), to remove or to keep.
    func beginEraseStroke(at p: EraseDot) {
        eraseStrokeKeep = eraseKeep
        let stroke = EraseStroke(points: [p], radius: eraseBrush)
        if eraseKeep { eraseDraft.keepStrokes.append(stroke) } else { eraseDraft.strokes.append(stroke) }
    }
    func continueEraseStroke(to p: EraseDot) {
        func extend(_ list: inout [EraseStroke]) {
            guard var last = list.popLast() else { return }
            if let q = last.points.last, abs(q.x - p.x) + abs(q.y - p.y) < 0.002 { list.append(last); return }
            last.points.append(p); list.append(last)
        }
        if eraseStrokeKeep { extend(&eraseDraft.keepStrokes) } else { extend(&eraseDraft.strokes) }
    }

    /// A click on the photo in Pick mode: adds to the thing being picked (or takes a part away, `subtract`), or starts another one.
    func eraseClick(at p: EraseDot, subtract: Bool, newThing: Bool) {
        let click = EraseClick(x: p.x, y: p.y, on: !subtract)
        if newThing || eraseNewPick || eraseDraft.picks.last?.keep != eraseKeep || (eraseDraft.picks.last?.clicks.count ?? 0) >= ObjectSelector.maxPoints {
            guard !subtract else { return }          // nothing picked yet to take a part from
            eraseDraft.picks.append(ErasePick(clicks: [click], keep: eraseKeep))
        } else {
            eraseDraft.picks[eraseDraft.picks.count - 1].clicks.append(click)
        }
        eraseNewPick = false
        refreshEraseOverlay()
    }

    /// The next click picks another thing.
    func eraseStartNewThing() { eraseNewPick = true }

    /// Takes back the last click (or, with no clicks, the last stroke).
    func eraseUndoMark() {
        if !eraseDraft.picks.isEmpty {
            eraseDraft.picks[eraseDraft.picks.count - 1].clicks.removeLast()
            if eraseDraft.picks.last?.clicks.isEmpty == true { eraseDraft.picks.removeLast(); eraseNewPick = true }
            refreshEraseOverlay()
        } else if !eraseDraft.keepStrokes.isEmpty, eraseKeep || eraseDraft.strokes.isEmpty { eraseDraft.keepStrokes.removeLast() }
        else if !eraseDraft.strokes.isEmpty { eraseDraft.strokes.removeLast() }
    }

    /// Works out what the picks select (the selection model, on this Mac) and colours it for the photo.
    func refreshEraseOverlay() {
        let draft = eraseDraft
        guard !draft.picks.isEmpty, let url = sourceURL else { eraseOverlay = nil; eraseSelecting = false; return }
        let steps = eraseSteps
        eraseSelecting = true
        Task.detached(priority: .userInitiated) { [weak self] in
            var image: CGImage?
            if let base = try? PhotoErase.base(source: url, steps: steps) {
                let k = min(1, 1400 / Double(max(base.width, base.height)))
                let w = max(1, Int(Double(base.width) * k)), h = max(1, Int(Double(base.height) * k))
                var rgba = [UInt8](repeating: 0, count: w * h * 4)
                for pick in draft.picks {
                    guard let m = try? PhotoErase.pickMask(pick, base: base, source: url, steps: steps, width: w, height: h) else { continue }
                    let c: (UInt8, UInt8, UInt8) = pick.keep ? (52, 199, 89) : (255, 59, 48)
                    for i in 0..<m.count where m[i] != 0 { rgba[i * 4] = c.0; rgba[i * 4 + 1] = c.1; rgba[i * 4 + 2] = c.2; rgba[i * 4 + 3] = 255 }
                }
                if let provider = CGDataProvider(data: Data(rgba) as CFData) {
                    image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                                    shouldInterpolate: true, intent: .defaultIntent)
                }
            }
            await MainActor.run {
                guard let self, self.eraseDraft == draft else { return }
                self.eraseSelecting = false
                if let image { self.eraseOverlay = (draft, image) }
                else { self.eraseOverlay = nil; self.flash(L("The object could not be selected. Paint over it with the brush instead."), error: true) }
            }
        }
    }

    /// Removes what is marked: one step, one undo.
    func applyErase() {
        guard !eraseDraft.isEmpty, eraseProgress == nil else { return }
        let step = eraseDraft
        clearErasePending()
        edit(L("Remove Objects")) { $0.look.erase = ($0.look.erase ?? []) + [step] }
    }

    func clearErasePending() { eraseDraft = EraseStep(strokes: []); eraseOverlay = nil; eraseSelecting = false; eraseNewPick = true }

    /// Back to the photo as it came (every removal undone at once; one undo brings them back).
    func restoreErasedPhoto() {
        guard !eraseSteps.isEmpty else { return }
        clearErasePending()
        edit(L("Restore Original Photo")) { $0.look.erase = nil }
    }

    func updateCropEditing(tool: InspectorTab? = nil, adjusting: Bool? = nil) {
        let editing = isPhoto && (tool ?? activeTool) == .picture && (adjusting ?? photoCropAdjusting)
        // Into or out of the Remove Objects tool the picture is drawn another way (whole and upright while painting).
        if let tool, (tool == .erase) != (activeTool == .erase) { DispatchQueue.main.async { [weak self] in self?.renderPhoto() } }
        guard editing != photoCropEditing else { return }
        photoCropEditing = editing
        renderPhoto()
    }

    /// The picture as it is shown (turned by the quarter turns): its width / height in pixels.
    var photoShownAspect: Double {
        guard let v = info?.primaryVideo else { return 1 }
        let s = CropGeometry.shownSize(width: Double(v.width), height: Double(v.height), rotation: project.look.rotation)
        return s.width / max(1, s.height)
    }

    /// The crop frame as it is on the shown picture.
    var photoCropFrame: CropRect {
        let l = project.look
        return CropGeometry.toDisplay(l.crop, rotation: l.rotation, flipH: l.flipHorizontal, flipV: l.flipVertical)
    }

    /// Sets the crop from a frame on the shown picture.
    func setPhotoCropFrame(_ frame: CropRect, coalesce: String? = "photo-crop") {
        let l = project.look
        let source = CropGeometry.toSource(frame, rotation: l.rotation, flipH: l.flipHorizontal, flipV: l.flipVertical).clamped(minSize: 0.02)
        edit("Crop", coalesce: coalesce, refreshPreview: !photoCropEditing) { $0.look.crop = source }
    }

    /// Keeps the frame in a shape (nil = free) and makes it the largest of that shape, around where it was.
    func setPhotoCropShape(_ ratio: Double?) {
        photoCropRatio = ratio
        guard let ratio else { return }
        setPhotoCropFrame(CropGeometry.largest(ratio: ratio, pictureAspect: photoShownAspect, around: photoCropFrame), coalesce: nil)
    }

    // MARK: Looking

    func photoZoomIn() { photoZoom = min(16, photoZoom * 1.35) }
    func photoZoomOut() { photoZoom = max(1, photoZoom / 1.35); if photoZoom == 1 { photoOffset = .zero } }
    func photoFit() { photoZoom = 1; photoOffset = .zero }
}

// MARK: Saving

/// What the Export tool of a photo is set to; kept in the session so it survives switching tools.
struct PhotoSaveDraft {
    var options = PhotoExportOptions()
    var name = ""
    var folder: String?
    /// Where the last save went, for "Show in Finder".
    var lastSaved: URL?
    var saving = false
}

extension EditorSession {
    /// A free file name in a folder: the wanted one, or with a number added (nothing existing is ever overwritten).
    func freePhotoPath(folder: String, name: String, ext: String) -> String {
        var candidate = PathUtil.join(folder, name + "." + ext), n = 2
        while env.fs.exists(candidate) { candidate = PathUtil.join(folder, "\(name) \(n).\(ext)"); n += 1 }
        return candidate
    }

    /// Saves the photo as the Export tool says: always a NEW file, next to the photo or in the chosen folder (never over anything).
    /// Written to a temporary file, checked, and only then moved into place. The original photo is never changed.
    func savePhoto() {
        guard let url = sourceURL, isPhoto, !photoDraft.saving else { return }
        let draft = photoDraft, options = draft.options
        let look = project.look, overlays = project.overlays, layers = project.overlayClips
        let target = photoSavedSize ?? (width: 0, height: 0)
        let estimate = Int64(target.width) * Int64(target.height) * (options.format.isLossy ? 1 : 4) + 200_000
        let produce: SafeSaver.Produce = { temp in
            _ = try await Task.detached(priority: .userInitiated) { try PhotoExporter.export(source: url, look: look, overlays: overlays, layers: layers, options: options, to: URL(fileURLWithPath: temp)) }.value
        }
        let expectedFrames = options.format.keepsAnimation ? photoAnimation?.frameCount : nil
        let verify: SafeSaver.Verify = { temp in
            guard let info = try? PhotoLoader.info(url: URL(fileURLWithPath: temp)), info.primaryVideo?.width == target.width, info.primaryVideo?.height == target.height else {
                throw SaveError.verificationFailed("the saved picture cannot be read back at the expected size")
            }
            if let n = expectedFrames, PhotoLoader.animation(url: URL(fileURLWithPath: temp))?.frameCount != n {
                throw SaveError.verificationFailed("the saved animation does not have all its frames")
            }
        }
        let saver = env.saver, fs = env.fs

        let folder = draft.folder ?? env.prefs.lastExportFolder ?? PathUtil.directory(of: url.path)
        let base = draft.name.trimmingCharacters(in: .whitespaces).isEmpty ? url.deletingPathExtension().lastPathComponent + env.prefs.copySuffix : draft.name
        let destination = freePhotoPath(folder: folder, name: base, ext: options.format.fileExtension)
        photoDraft.saving = true
        Task {
            defer { photoDraft.saving = false }
            do {
                let outcome = try await saver.saveCopy(sourcePath: url.path, destination: destination, overwrite: false, estimatedBytes: estimate, produce: produce, verify: verify)
                _ = fs
                photoDraft.lastSaved = URL(fileURLWithPath: outcome.finalPath)
                flash(LF("Saved %@", PathUtil.fileName(of: outcome.finalPath)))
            } catch { flash(ErrorText.localized((error as? CustomStringConvertible)?.description ?? error.localizedDescription), error: true) }
        }
    }
}
