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

    /// How wide a band of what is kept is hidden from the network next to a hole, as a share of the photo's shorter side.
    nonisolated(unsafe) static var keepBand = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEEP_BAND"] ?? "") ?? 0.015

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

    /// The photo with the masked pixels (1 = fill) filled by the network, then finished at full size (`FillFinish`: the colour at
    /// the seam, the photo's own fine detail). Pixels marked in `keep` never change. `progress` gets 0…1 and may stop the work.
    public static func fill(_ cg: CGImage, mask: [UInt8], keep: [UInt8]? = nil, progress: ((Double) -> Bool)? = nil) throws -> CGImage {
        let w = cg.width, h = cg.height
        let model = try model()
        let regions = crops(mask: mask, width: w, height: h)
        guard !regions.isEmpty else { return cg }
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        let space = cg.colorSpace?.model == .rgb ? cg.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        var photo = PixelBuffer(cg, space: space)
        for (k, r) in regions.enumerated() {
            if let progress, !progress(Double(k) / Double(regions.count)) { break }
            guard let cropCG = photo.image(x: r.x, y: r.y, width: r.width, height: r.height) else { throw Failure.run }
            let original = photo.rgb(x: r.x, y: r.y, width: r.width, height: r.height)
            var holeCrop = [UInt8](repeating: 0, count: r.width * r.height)
            var keepCrop: [UInt8]? = keep == nil ? nil : [UInt8](repeating: 0, count: r.width * r.height)
            for y in 0..<r.height {
                let src = (r.y + y) * w + r.x, dst = y * r.width
                for x in 0..<r.width {
                    holeCrop[dst + x] = mask[src + x]
                    if let keep { keepCrop![dst + x] = keep[src + x] }
                }
            }
            // What is kept next to the hole is hidden from the network in a thin band: seeing the very edge of a kept sleeve, it
            // drew the sleeve on into the hole; not seeing it, it places that edge itself, and the kept pixels go back as they were.
            var modelHole = holeCrop
            if let kc = keepCrop {
                let band = EraseMask.dilate(holeCrop, width: r.width, height: r.height, by: max(4, Int(Double(min(w, h)) * keepBand)))
                for i in 0..<modelHole.count where kc[i] != 0 && band[i] != 0 { modelHole[i] = 1 }
            }
            let filled = try infer(model, picture: cropCG, hole: modelHole, context: context, space: space)
            let upscale = Double(max(r.width, r.height)) / Double(side)
            let finished = FillFinish.finish(fill: filled, original: original, hole: holeCrop, keep: keepCrop,
                                             width: r.width, height: r.height, upscale: upscale)
            photo.setRGB(finished, x: r.x, y: r.y, width: r.width, height: r.height)
        }
        _ = progress?(1)
        guard let done = photo.image(x: 0, y: 0, width: w, height: h) else { throw Failure.run }
        return done
    }

    /// The network on one part of the photo (any size: made 800 × 800 and back), the hole (1 = fill) at the part's size. The
    /// part filled, as floats at its own size.
    static func infer(_ model: MLModel, picture: CGImage, hole: [UInt8], context: CIContext, space: CGColorSpace) throws -> [Float] {
        let cw = picture.width, ch = picture.height
        let sx = Double(side) / Double(cw), sy = Double(side) / Double(ch)
        let toModel = CGAffineTransform(scaleX: sx, y: sy)
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        let small = CIImage(cgImage: picture).transformed(by: toModel).cropped(to: square)
        // The mask at the network's size, a little wider (scaling would otherwise leave a soft rim of the thing).
        let holeSmall = ciMask(hole, width: cw, height: ch).transformed(by: toModel).cropped(to: square)
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 2]).cropped(to: square)
        guard let pcg = context.createCGImage(small, from: square, format: .RGBA8, colorSpace: space),
              let mcg = context.createCGImage(holeSmall, from: square, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray()) else { throw Failure.run }
        let inputs = model.modelDescription.inputDescriptionsByName
        guard let ic = inputs["image"]?.imageConstraint, let mc = inputs["mask"]?.imageConstraint,
              let features = try? MLDictionaryFeatureProvider(dictionary: [
                "image": MLFeatureValue(cgImage: pcg, constraint: ic, options: nil),
                "mask": MLFeatureValue(cgImage: binary(mcg) ?? mcg, constraint: mc, options: nil)]),
              let result = try? model.prediction(from: features),
              let buffer = result.featureValue(for: "output")?.imageBufferValue else { throw Failure.run }
        // Back to the part's size (Lanczos: as sharp as an enlargement gets).
        let back = CIImage(cvPixelBuffer: buffer)
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 1 / sy, kCIInputAspectRatioKey: sy / sx])
        let placed = back.transformed(by: CGAffineTransform(translationX: -back.extent.minX, y: -back.extent.minY))
            .clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: cw, height: ch))
        guard let fcg = context.createCGImage(placed, from: CGRect(x: 0, y: 0, width: cw, height: ch), format: .RGBA8, colorSpace: space) else { throw Failure.run }
        return PixelBuffer(fcg, space: space).rgb()
    }

    /// A picture as bytes (RGBA, row 0 at the top) in its own colour space, to change parts of it in place.
    struct PixelBuffer {
        let width: Int, height: Int, space: CGColorSpace
        var bytes: [UInt8]
        init(_ cg: CGImage, space: CGColorSpace) {
            width = cg.width; height = cg.height; self.space = space
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let (w, h) = (width, height)
            bytes.withUnsafeMutableBytes { b in
                if let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
        }
        func rgb(x: Int = 0, y: Int = 0, width cw: Int? = nil, height ch: Int? = nil) -> [Float] {
            let cw = cw ?? width, ch = ch ?? height
            var out = [Float](repeating: 0, count: cw * ch * 3)
            for yy in 0..<ch { for xx in 0..<cw {
                let s = ((y + yy) * width + x + xx) * 4, d = (yy * cw + xx) * 3
                out[d] = Float(bytes[s]); out[d + 1] = Float(bytes[s + 1]); out[d + 2] = Float(bytes[s + 2])
            } }
            return out
        }
        mutating func setRGB(_ v: [Float], x: Int, y: Int, width cw: Int, height ch: Int) {
            for yy in 0..<ch { for xx in 0..<cw {
                let d = ((y + yy) * width + x + xx) * 4, s = (yy * cw + xx) * 3
                for c in 0..<3 { bytes[d + c] = UInt8(max(0, min(255, v[s + c].rounded()))) }
            } }
        }
        func image(x: Int, y: Int, width cw: Int, height ch: Int) -> CGImage? {
            var part = [UInt8](repeating: 255, count: cw * ch * 4)
            for yy in 0..<ch {
                let s = ((y + yy) * width + x) * 4
                part.replaceSubrange((yy * cw * 4)..<((yy + 1) * cw * 4), with: bytes[s..<(s + cw * 4)])
            }
            guard let provider = CGDataProvider(data: Data(part) as CFData) else { return nil }
            return CGImage(width: cw, height: ch, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: cw * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                           shouldInterpolate: false, intent: .defaultIntent)
        }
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
