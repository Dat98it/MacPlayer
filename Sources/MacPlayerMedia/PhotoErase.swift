import CoreGraphics
import CoreImage
import ImageIO
import Foundation
import MacPlayerCore

/// Removing things from a photo (0.24.0): the bridge between pictures (`CGImage`) and the fill (`Inpainter`, Core).
public enum PhotoErase {
    /// How much a painted area is grown before filling, as a share of the photo's shorter side (the soft edge and a thin
    /// shadow of the thing are taken with it), at least 2 pixels.
    public static let growShare = 0.004

    /// The picture as floats (sRGB-encoded values, as stored), row 0 at the top.
    public static func rgb(from cg: CGImage) -> RGBImage {
        let w = cg.width, h = cg.height
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cg.colorSpace?.model == .rgb ? cg.colorSpace! : space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return RGBImage(width: w, height: h) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var out = RGBImage(width: w, height: h)
        guard let data = ctx.data else { return out }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        out.pixels.withUnsafeMutableBufferPointer { o in
            for i in 0..<(w * h) { o[i * 3] = Float(p[i * 4]); o[i * 3 + 1] = Float(p[i * 4 + 1]); o[i * 3 + 2] = Float(p[i * 4 + 2]) }
        }
        return out
    }

    public static func cgImage(from img: RGBImage, colorSpace: CGColorSpace?) -> CGImage? {
        let w = img.width, h = img.height
        let space = (colorSpace?.model == .rgb ? colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let data = ctx.data else { return nil }
        let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        img.pixels.withUnsafeBufferPointer { s in
            for i in 0..<(w * h) {
                p[i * 4] = UInt8(max(0, min(255, s[i * 3].rounded())))
                p[i * 4 + 1] = UInt8(max(0, min(255, s[i * 3 + 1].rounded())))
                p[i * 4 + 2] = UInt8(max(0, min(255, s[i * 3 + 2].rounded())))
                p[i * 4 + 3] = 255
            }
        }
        return ctx.makeImage()
    }

    /// How much a picked thing is grown (its outline from the selection model is close but soft, and a thing has a halo and a
    /// shadow), as a share of the shorter side.
    public static let pickGrowShare = 0.005
    /// A large thing is grown more: by this share of its own size (the square root of its area). Out of focus, the edge of a
    /// person melts into a wide soft rim the selection does not take, and a rim left behind is drawn back in as a ghost.
    nonisolated(unsafe) public static var pickGrowBySize = Double(ProcessInfo.processInfo.environment["MACPLAYER_PICK_GROW"] ?? "") ?? 0.06

    /// Unmarked islands enclosed by picked things, up to this share of the short side squared, are removed too.
    nonisolated(unsafe) public static var holeShare = Double(ProcessInfo.processInfo.environment["MACPLAYER_HOLE_SHARE"] ?? "") ?? 0.02
    /// How far (× the small growth) a picked thing to keep gives way to a removed thing it touches.
    nonisolated(unsafe) public static var keepShrink = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEEP_SHRINK"] ?? "") ?? 1.6
    /// ...and this far where the removed thing lies on the kept one (inside its outline closed by `keepCloseShare` of the short side).
    nonisolated(unsafe) public static var keepShrinkOver = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEEP_SHRINK_OVER"] ?? "") ?? 12
    static let keepCloseShare = 0.04

    /// The painted part of one step at this picture's size, grown a little (strokes only).
    public static func mask(_ step: EraseStep, width: Int, height: Int) -> [UInt8] {
        let grow = max(2, Int((Double(min(width, height)) * growShare).rounded()))
        return EraseMask.rasterize(step.strokes, width: width, height: height, grow: grow)
    }

    /// What one step fills and what it keeps, on this picture: painted strokes and picked things to remove (grown), less what is
    /// painted or picked to keep. `key` names the picture for the selection model (the same picture is looked at once).
    public static func masks(_ step: EraseStep, on cg: CGImage, key: String) throws -> (fill: [UInt8], keep: [UInt8]?) {
        let w = cg.width, h = cg.height
        var fill = mask(step, width: w, height: h)
        let painted: [UInt8]? = step.keepStrokes.isEmpty ? nil : EraseMask.rasterize(step.keepStrokes, width: w, height: h)
        var keep = painted
        if !step.picks.isEmpty {
            try ObjectSelector.shared.prepare(cg, key: key)
            func select(_ pick: ErasePick) throws -> [UInt8] {
                try ObjectSelector.shared.mask(points: pick.clicks.map { ObjectSelector.Point(x: $0.x, y: $0.y, on: $0.on) }, width: w, height: h)
            }
            for pick in step.picks where pick.keep && !pick.clicks.isEmpty {
                let m = try select(pick)
                if keep == nil { keep = m } else { for i in 0..<m.count where m[i] != 0 { keep![i] = 1 } }
            }
            let base = max(2, Int((Double(min(w, h)) * pickGrowShare).rounded()))
            var removed = [UInt8](repeating: 0, count: w * h)
            for pick in step.picks where !pick.keep && !pick.clicks.isEmpty {
                let m = try select(pick)
                for i in 0..<m.count where m[i] != 0 { removed[i] = 1 }
                let area = m.reduce(0) { $0 + Int($1) }
                let grow = max(base, Int((Double(area).squareRoot() * pickGrowBySize).rounded()))
                let g = EraseMask.dilate(m, width: w, height: h, by: grow)
                for i in 0..<g.count where g[i] != 0 { fill[i] = 1 }
            }
            // Slivers between picked things (hair between two people) are removed with them; what is kept still wins below.
            let hole = Int(Double(min(w, h)) * holeShare)
            fill = EraseMask.fillingSmallHoles(fill, width: w, height: h, maxArea: hole * hole)
            // A picked thing to keep gives up a few pixels where it meets a thing removed: the two selections meet softly, and the
            // removed thing's rim and shadow on it (a thumb pressed into a sleeve) stayed as a dark line. What is painted to keep
            // is kept exactly.
            let shrink = Int((Double(base) * keepShrink).rounded())
            if shrink > 0, let kept = keep {
                var near = EraseMask.dilate(removed, width: w, height: h, by: shrink)
                // Where the removed thing lies ON the kept one (a hand on a sleeve: inside the kept thing's closed outline), it
                // shades it well past its rim; that shade stayed as a dark patch with a hard edge against the fill. There the
                // kept thing gives way further and is drawn on. Where the two only meet at their outlines, it does not: drawn
                // on there, a sleeve ran on as a red streak.
                let wide = Int((Double(base) * keepShrinkOver).rounded())
                if wide > shrink {
                    let c = max(8, Int(Double(min(w, h)) * keepCloseShare))
                    let grown = EraseMask.dilate(kept, width: w, height: h, by: c)
                    let outside = EraseMask.dilate(grown.map { $0 == 0 ? 1 : 0 }, width: w, height: h, by: c)
                    let over = removed.indices.map { UInt8(removed[$0] != 0 && outside[$0] == 0 ? 1 : 0) }
                    let far = EraseMask.dilate(over, width: w, height: h, by: wide)
                    for i in 0..<far.count where far[i] != 0 { near[i] = 1 }
                }
                for i in 0..<near.count where near[i] != 0 && painted?[i] ?? 0 == 0 { keep![i] = 0 }
            }
        }
        if let keep { for i in 0..<fill.count where keep[i] != 0 { fill[i] = 0 } }
        return (fill, keep)
    }

    /// The photo with every step filled in turn (each one sees the result of the ones before). `progress` gets 0…1 over all of
    /// them and returns false to stop (the picture as far as it got is returned). `key` names the photo (for the selection model).
    /// With the LaMa network when it is there (built into the app); the patch-based fill otherwise (a development build without
    /// the model, or a model that failed to load).
    public static func apply(_ steps: [EraseStep], to cg: CGImage, key: String = UUID().uuidString, progress: ((Double) -> Bool)? = nil) -> CGImage {
        guard !steps.isEmpty else { return cg }
        var out = cg
        for (k, step) in steps.enumerated() {
            let report: (Double) -> Bool = { p in progress?((Double(k) + p) / Double(steps.count)) ?? true }
            guard let (m, keep) = try? masks(step, on: out, key: stepKey(key, steps.prefix(k))) else { continue }
            if LaMaInpainter.isAvailable, let filled = try? LaMaInpainter.fill(out, mask: m, keep: keep, progress: report) { out = filled; continue }
            var img = Inpainter.fill(rgb(from: out), mask: m, progress: report)
            if let keep {
                let o = rgb(from: out)
                for i in 0..<keep.count where keep[i] != 0 { for c in 0..<3 { img.pixels[i * 3 + c] = o.pixels[i * 3 + c] } }
            }
            out = cgImage(from: img, colorSpace: out.colorSpace) ?? out
        }
        return out
    }

    /// JSON with its keys in a fixed order: the same steps always give the same text (a plain encoder may order the keys
    /// differently from one call to the next, and the preview and the saved photo then each did the work again).
    static var stableEncoder: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }

    /// The name of the picture a step works on: the photo and the steps before it.
    public static func stepKey(_ key: String, _ before: ArraySlice<EraseStep>) -> String {
        let body = (try? stableEncoder.encode(Array(before))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "\(key)#\(body)"
    }

    /// Which way the photo is filled (for the debug output and the handover notes).
    public static var engine: String { LaMaInpainter.isAvailable ? "LaMa" : "patch" }

    // MARK: Finished pictures, kept

    private static let lock = NSLock()
    nonisolated(unsafe) private static var memory: [String: CGImage] = [:]
    nonisolated(unsafe) private static var order: [String] = []

    /// Where finished pictures are kept between runs (the temporary folder: they are made again when gone).
    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("macplayer-erased", isDirectory: true) }

    static func fileName(for key: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        return String(format: "%016llx.png", h)
    }

    /// The whole photo, upright, with the steps done, at its full size. Done once for a photo and its steps; kept in memory and
    /// in the temporary folder, so the preview and the saved file are the same pixels and reopening a project is quick.
    public static func cleaned(source: URL, steps: [EraseStep], progress: ((Double) -> Bool)? = nil) throws -> CGImage {
        let attrs = try? FileManager.default.attributesOfItem(atPath: source.path)
        let key = cacheKey(path: source.path, size: (attrs?[.size] as? NSNumber)?.int64Value ?? 0, modified: attrs?[.modificationDate] as? Date ?? .distantPast, steps: steps)
        lock.lock()
        if let hit = memory[key] { lock.unlock(); return hit }
        lock.unlock()
        let file = folder.appendingPathComponent(fileName(for: key))
        if let src = CGImageSourceCreateWithURL(file as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { remember(key, img); return img }
        let cg = try original(source)
        let done = apply(steps, to: cg, key: photoKey(source), progress: progress)
        remember(key, done)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, done, nil); _ = CGImageDestinationFinalize(dest)
        }
        return done
    }

    /// The photo upright at its full size, as the removals start from.
    public static func original(_ source: URL) throws -> CGImage {
        let key = photoKey(source)
        lock.lock()
        if let o = lastOriginal, o.key == key { lock.unlock(); return o.image }
        lock.unlock()
        let cg = try decode(source)
        lock.lock(); lastOriginal = (key, cg); lock.unlock()
        return cg
    }
    nonisolated(unsafe) private static var lastOriginal: (key: String, image: CGImage)?

    static func decode(_ source: URL) throws -> CGImage {
        let loaded = try PhotoLoader.full(url: source)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let space = loaded.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let cg = context.createCGImage(loaded.image, from: loaded.image.extent, format: .RGBA8, colorSpace: space) else { throw PhotoError.unreadable(source.lastPathComponent) }
        return cg
    }

    /// The photo with `steps` done, as the next step starts from (the photo itself when there are none).
    public static func base(source: URL, steps: [EraseStep], progress: ((Double) -> Bool)? = nil) throws -> CGImage {
        steps.isEmpty ? try original(source) : try cleaned(source: source, steps: steps, progress: progress)
    }

    /// The photo file as a name for the selection model (path, size, date).
    public static func photoKey(_ source: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: source.path)
        return "\(source.path)|\((attrs?[.size] as? NSNumber)?.int64Value ?? 0)|\((attrs?[.modificationDate] as? Date ?? .distantPast).timeIntervalSince1970)"
    }

    /// What a click selects on the picture the next step starts from, at `width` × `height` (for showing it).
    public static func pickMask(_ pick: ErasePick, base: CGImage, source: URL, steps: [EraseStep], width: Int, height: Int) throws -> [UInt8] {
        try ObjectSelector.shared.prepare(base, key: stepKey(photoKey(source), steps[...]))
        return try ObjectSelector.shared.mask(points: pick.clicks.map { ObjectSelector.Point(x: $0.x, y: $0.y, on: $0.on) }, width: width, height: height)
    }

    /// Already done (in memory), without doing it.
    public static func cachedOnly(source: URL, steps: [EraseStep]) -> CGImage? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: source.path)
        let key = cacheKey(path: source.path, size: (attrs?[.size] as? NSNumber)?.int64Value ?? 0, modified: attrs?[.modificationDate] as? Date ?? .distantPast, steps: steps)
        lock.lock(); defer { lock.unlock() }
        return memory[key]
    }

    private static func remember(_ key: String, _ img: CGImage) {
        lock.lock(); defer { lock.unlock() }
        memory[key] = img
        order.removeAll { $0 == key }; order.append(key)
        // A few full-size photos at most (each can be ~100 MB in memory).
        while order.count > 3 { memory[order.removeFirst()] = nil }
    }

    /// A key for a finished picture: the photo file (path, size, date) and the steps.
    /// Names how pictures are filled: changed whenever the result of the same marks changes, so a finished picture kept from an
    /// older version is not shown again (0.25.2: 0.25.1's fills came back after an update, unchanged).
    static let method = "fill-0.25.2-r7"

    public static func cacheKey(path: String, size: Int64, modified: Date, steps: [EraseStep]) -> String {
        let body = (try? stableEncoder.encode(steps)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "\(method)|\(path)|\(size)|\(modified.timeIntervalSince1970)|\(body)"
    }
}
