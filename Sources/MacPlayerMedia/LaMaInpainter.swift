import CoreGraphics
import CoreImage
import CoreML
import Foundation
import MacPlayerCore

/// Removing things from a photo with the LaMa inpainting network (0.24.0; Core ML, Apache-2.0, built into the app, run on this
/// Mac only). The network sees an 800 × 800 picture: each group of painted areas is cut out of the photo with room around it,
/// filled at that size, enlarged back, and only the painted pixels (with a soft edge) go into the photo. Everything else stays
/// exactly as it was.
public enum LaMaInpainter {
    public enum Failure: Error, CustomStringConvertible {
        case model, run
        public var description: String {
            switch self {
            case .model: return "The object removal model is missing or cannot be loaded."
            case .run: return "The object removal could not be done on this picture."
            }
        }
    }

    static let side = 800
    /// How much of the photo around a painted group the network sees, as a multiple of the group's size: enough to know what
    /// is behind, not so much that the 800-pixel picture loses its detail (2× made a 1700-pixel arm come out as a blur).
    nonisolated(unsafe) static var contextScale = Double(ProcessInfo.processInfo.environment["MACPLAYER_LAMA_CONTEXT"] ?? "") ?? 1.3

    /// The app ships a compiled model; tests and development builds may compile the fetched package.
    public static func modelLocation() throws -> URL {
        if let url = Bundle.main.url(forResource: "LaMa", withExtension: "mlmodelc", subdirectory: "Models") { return url }
        #if DEBUG
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Models/LaMa.mlpackage", isDirectory: true)
        if FileManager.default.fileExists(atPath: source.path) { return source }
        #endif
        if let dev = ProcessInfo.processInfo.environment["MACPLAYER_LAMA_MODEL"], FileManager.default.fileExists(atPath: dev) { return URL(fileURLWithPath: dev) }
        throw Failure.model
    }

    public static var isAvailable: Bool { (try? modelLocation()) != nil }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var loaded: MLModel?

    /// Loaded once (compiling a package takes a few seconds the first time).
    static func model() throws -> MLModel {
        lock.lock(); defer { lock.unlock() }
        if let m = loaded { return m }
        let url = try modelLocation()
        let compiled = url.pathExtension == "mlmodelc" ? url : try MLModel.compileModel(at: url)
        let config = MLModelConfiguration()
        config.computeUnits = .all        // as the model was converted and checked
        guard let m = try? MLModel(contentsOf: compiled, configuration: config) else { throw Failure.model }
        loaded = m
        return m
    }

    /// One area to fill: where it is cut from the photo (pixels, row 0 at the top).
    struct Crop: Equatable { var x: Int, y: Int, width: Int, height: Int }

    /// The groups of painted pixels, each with the part of the photo it is filled from: the painted area and as much again
    /// around it (at least 512 pixels across), square when the photo allows. Groups whose parts overlap are done together.
    static func crops(mask: [UInt8], width w: Int, height h: Int) -> [Crop] {
        // Groups on a coarse grid (cells of 8 pixels), so finding them is quick on a large photo.
        let cell = 8, gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
        var grid = [Bool](repeating: false, count: gw * gh)
        for y in 0..<h { let row = y * w, gy = y / cell; for x in 0..<w where mask[row + x] != 0 { grid[gy * gw + x / cell] = true } }
        var seen = [Bool](repeating: false, count: gw * gh)
        var boxes: [(Int, Int, Int, Int)] = []
        for start in 0..<(gw * gh) where grid[start] && !seen[start] {
            var stack = [start]; seen[start] = true
            var x0 = gw, y0 = gh, x1 = 0, y1 = 0
            while let c = stack.popLast() {
                let cx = c % gw, cy = c / gw
                x0 = min(x0, cx); y0 = min(y0, cy); x1 = max(x1, cx); y1 = max(y1, cy)
                // Near neighbours (3 cells) count as one group: two strokes over one thing.
                for dy in -3...3 { for dx in -3...3 {
                    let nx = cx + dx, ny = cy + dy
                    guard nx >= 0, ny >= 0, nx < gw, ny < gh else { continue }
                    let n = ny * gw + nx
                    if grid[n] && !seen[n] { seen[n] = true; stack.append(n) }
                } }
            }
            boxes.append((x0 * cell, y0 * cell, min(w, (x1 + 1) * cell), min(h, (y1 + 1) * cell)))
        }
        func crop(for b: (Int, Int, Int, Int)) -> Crop {
            let bw = b.2 - b.0, bh = b.3 - b.1
            var side = max(512, Int(Double(max(bw, bh)) * contextScale))
            side = min(side, max(w, h))
            let cw = min(w, max(side, bw + 32)), ch = min(h, max(side, bh + 32))
            let cx = (b.0 + b.2) / 2, cy = (b.1 + b.3) / 2
            let x = min(max(0, cx - cw / 2), w - cw), y = min(max(0, cy - ch / 2), h - ch)
            return Crop(x: x, y: y, width: cw, height: ch)
        }
        var out = boxes.map(crop)
        // Merge crops that overlap (filling one would change the other's surroundings).
        var merged = true
        while merged {
            merged = false
            outer: for i in 0..<out.count { for j in (i + 1)..<out.count {
                let a = out[i], b = out[j]
                if a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height {
                    out[i] = crop(for: (min(a.x, b.x), min(a.y, b.y), max(a.x + a.width, b.x + b.width), max(a.y + a.height, b.y + b.height)))
                    out.remove(at: j); merged = true; break outer
                }
            } }
        }
        return out
    }

    /// The photo with the masked pixels (1 = fill) filled by the network. `progress` gets 0…1 and may stop the work (false).
    public static func fill(_ cg: CGImage, mask: [UInt8], progress: ((Double) -> Bool)? = nil) throws -> CGImage {
        let w = cg.width, h = cg.height
        let model = try model()
        let regions = crops(mask: mask, width: w, height: h)
        guard !regions.isEmpty else { return cg }
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        var photo = CIImage(cgImage: cg)
        let space = cg.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let maskImage = ciMask(mask, width: w, height: h)
        for (k, r) in regions.enumerated() {
            if let progress, !progress(Double(k) / Double(regions.count)) { break }
            // Core Image counts rows from the bottom.
            let rect = CGRect(x: r.x, y: h - r.y - r.height, width: r.width, height: r.height)
            let sx = Double(side) / Double(r.width), sy = Double(side) / Double(r.height)
            let toModel = CGAffineTransform(translationX: -rect.minX, y: -rect.minY).concatenating(CGAffineTransform(scaleX: sx, y: sy))
            let square = CGRect(x: 0, y: 0, width: side, height: side)
            let picture = photo.cropped(to: rect).transformed(by: toModel).cropped(to: square)
            // The mask at the network's size, a little wider (scaling would otherwise leave a soft rim of the thing).
            let holeSmall = maskImage.cropped(to: rect).transformed(by: toModel).cropped(to: square)
                .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 2]).cropped(to: square)
            guard let pcg = context.createCGImage(picture, from: square, format: .RGBA8, colorSpace: space),
                  let mcg = context.createCGImage(holeSmall, from: square, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { throw Failure.run }
            let inputs = model.modelDescription.inputDescriptionsByName
            guard let ic = inputs["image"]?.imageConstraint, let mc = inputs["mask"]?.imageConstraint,
                  let features = try? MLDictionaryFeatureProvider(dictionary: [
                    "image": MLFeatureValue(cgImage: pcg, constraint: ic, options: nil),
                    "mask": MLFeatureValue(cgImage: binary(mcg) ?? mcg, constraint: mc, options: nil)]),
                  let result = try? model.prediction(from: features),
                  let buffer = result.featureValue(for: "output")?.imageBufferValue else { throw Failure.run }
            // Back to the crop's size and place.
            let filled = CIImage(cvPixelBuffer: buffer)
                .transformed(by: CGAffineTransform(scaleX: 1 / sx, y: 1 / sy).concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
                .cropped(to: rect)
            // Only the painted part changes, with an edge as soft as the enlargement (a hard edge showed as a line).
            let soft = max(1.5, 0.6 / min(sx, sy))
            let alpha = maskImage.cropped(to: rect)
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: soft])
                .cropped(to: rect)
            photo = filled.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: photo, kCIInputMaskImageKey: alpha.clampedToExtent()])
                .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
            // Each region is put into pixels before the next (the next one may sit next to this one).
            if regions.count > 1, let flat = context.createCGImage(photo, from: photo.extent, format: .RGBA8, colorSpace: space) { photo = CIImage(cgImage: flat) }
        }
        _ = progress?(1)
        guard let out = context.createCGImage(photo, from: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: space) else { throw Failure.run }
        return out
    }

    /// The mask as a grey picture (white = fill) in Core Image's coordinates.
    static func ciMask(_ m: [UInt8], width w: Int, height h: Int) -> CIImage {
        var bytes = m.map { $0 != 0 ? UInt8(255) : 0 }
        let data = Data(bytes: &bytes, count: bytes.count)
        // Like a CGImage, the first row of the bytes is the top of the picture (no flip).
        return CIImage(bitmapData: data, bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    }

    /// Black or white only (the network was trained on hard masks).
    static func binary(_ cg: CGImage) -> CGImage? {
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = ctx.data else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = data.bindMemory(to: UInt8.self, capacity: w * h)
        for i in 0..<(w * h) { p[i] = p[i] > 20 ? 255 : 0 }
        return ctx.makeImage()
    }
}
