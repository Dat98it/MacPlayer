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

    /// The mask of one step at this picture's size, grown a little.
    public static func mask(_ step: EraseStep, width: Int, height: Int) -> [UInt8] {
        let grow = max(2, Int((Double(min(width, height)) * growShare).rounded()))
        return EraseMask.rasterize(step.strokes, width: width, height: height, grow: grow)
    }

    /// The photo with every step filled in turn (each one sees the result of the ones before). `progress` gets 0…1 over all of
    /// them and returns false to stop (the picture as far as it got is returned).
    /// With the LaMa network when it is there (built into the app); the patch-based fill otherwise (a development build without
    /// the model, or a model that failed to load).
    public static func apply(_ steps: [EraseStep], to cg: CGImage, progress: ((Double) -> Bool)? = nil) -> CGImage {
        guard !steps.isEmpty else { return cg }
        var out = cg
        for (k, step) in steps.enumerated() {
            let m = mask(step, width: out.width, height: out.height)
            let report: (Double) -> Bool = { p in progress?((Double(k) + p) / Double(steps.count)) ?? true }
            if LaMaInpainter.isAvailable, let filled = try? LaMaInpainter.fill(out, mask: m, progress: report) { out = filled; continue }
            let img = Inpainter.fill(rgb(from: out), mask: m, progress: report)
            out = cgImage(from: img, colorSpace: out.colorSpace) ?? out
        }
        return out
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
        let loaded = try PhotoLoader.full(url: source)
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let space = loaded.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let cg = context.createCGImage(loaded.image, from: loaded.image.extent, format: .RGBA8, colorSpace: space) else { throw PhotoError.unreadable(source.lastPathComponent) }
        let done = apply(steps, to: cg, progress: progress)
        remember(key, done)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, done, nil); _ = CGImageDestinationFinalize(dest)
        }
        return done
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
    public static func cacheKey(path: String, size: Int64, modified: Date, steps: [EraseStep]) -> String {
        let body = (try? JSONEncoder().encode(steps)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "\(path)|\(size)|\(modified.timeIntervalSince1970)|\(body)"
    }
}
