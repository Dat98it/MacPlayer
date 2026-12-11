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
    nonisolated(unsafe) static var keepBand = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEEP_BAND"] ?? "") ?? 0.03

    /// How far a kept thing's outline is closed to tell a hole inside it from one outside it (share of the shorter side).
    nonisolated(unsafe) static var keepClose = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEEP_CLOSE"] ?? "") ?? 0.04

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
    struct Crop: Equatable {
        var x: Int, y: Int, width: Int, height: Int
        /// The group of marked pixels it fills (a box: x0, y0, x1, y1); the rest of the part is only looked at.
        var group: [Int] = []
    }

    /// The groups of painted pixels, each with the part of the photo it is filled from: the painted area and as much again
    /// around it (at least 512 pixels across), square when the photo allows. Groups whose parts overlap are done together.
    /// Two groups whose parts overlap are filled together when the part for both is at most this much longer.
    nonisolated(unsafe) static var mergeGrowth = Double(ProcessInfo.processInfo.environment["MACPLAYER_MERGE_GROWTH"] ?? "") ?? 1.5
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
            return Crop(x: x, y: y, width: cw, height: ch, group: [b.0, b.1, b.2, b.3])
        }
        // Groups whose marked areas overlap are one; so are groups whose parts overlap when together they need a part not much
        // bigger (an arm and its foot: filled apart, the foot's small part saw too little and left a dark smudge). Others stay
        // apart (0.25.2) and are filled one after another, each seeing the ones before filled: merged, a person on the left and
        // an arm on the right of a 24-megapixel photo became one part of all of it, filled at 800 pixels and enlarged seven times.
        var merged = true
        while merged {
            merged = false
            outer: for i in 0..<boxes.count { for j in (i + 1)..<boxes.count {
                let a = boxes[i], b = boxes[j]
                let u = (min(a.0, b.0), min(a.1, b.1), max(a.2, b.2), max(a.3, b.3))
                let ca = crop(for: a), cb = crop(for: b), cu = crop(for: u)
                let marksMeet = a.0 < b.2 && b.0 < a.2 && a.1 < b.3 && b.1 < a.3
                let looksMeet = ca.x < cb.x + cb.width && cb.x < ca.x + ca.width && ca.y < cb.y + cb.height && cb.y < ca.y + ca.height
                let small = Double(max(cu.width, cu.height)) <= mergeGrowth * Double(max(ca.width, ca.height, cb.width, cb.height))
                if marksMeet || (looksMeet && small) {
                    boxes[i] = u
                    boxes.remove(at: j); merged = true; break outer
                }
            } }
        }
        // Small ones first: a large one then sees them filled round it.
        let out = boxes.sorted { ($0.2 - $0.0) * ($0.3 - $0.1) < ($1.2 - $1.0) * ($1.3 - $1.1) }.map(crop)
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
        func fillRegion(_ r: Crop, hole mask: [UInt8]) throws {
            guard let cropCG = photo.image(x: r.x, y: r.y, width: r.width, height: r.height) else { throw Failure.run }
            let original = photo.rgb(x: r.x, y: r.y, width: r.width, height: r.height)
            var holeCrop = [UInt8](repeating: 0, count: r.width * r.height)
            // Marked pixels of other groups are unknown to the network here too (a person next to the one being filled would be
            // drawn back in), but they are filled by their own part, later, with this one's fill round them.
            var later = [UInt8](repeating: 0, count: r.width * r.height)
            var keepCrop: [UInt8]? = keep == nil ? nil : [UInt8](repeating: 0, count: r.width * r.height)
            for y in 0..<r.height {
                let src = (r.y + y) * w + r.x, dst = y * r.width
                let gy = r.y + y, inGroupRow = r.group.isEmpty || (gy >= r.group[1] && gy < r.group[3])
                for x in 0..<r.width {
                    let gx = r.x + x
                    holeCrop[dst + x] = mask[src + x]
                    if mask[src + x] != 0 && !(inGroupRow && (r.group.isEmpty || (gx >= r.group[0] && gx < r.group[2]))) { later[dst + x] = 1 }
                    if let keep { keepCrop![dst + x] = keep[src + x] }
                }
            }
            // What is kept next to a hole outside it is hidden from the network in a thin band: seeing the very edge of a kept
            // sleeve, it drew the sleeve on into the background; not seeing it, it places that edge itself, and the kept pixels go
            // back as they were. Where the hole is inside the kept thing (a hand on a sleeve: inside its outline closed), the
            // network does see it all round, or the sleeve came back as a smooth patch with a hard rim.
            var modelHole = holeCrop
            var holeInside: [UInt8]?
            if let kc = keepCrop, kc.contains(where: { $0 != 0 }) {
                let cw = r.width, ch = r.height
                let close = max(8, Int(Double(min(w, h)) * keepClose))
                let grown = EraseMask.dilate(kc, width: cw, height: ch, by: close)
                let outside = EraseMask.dilate(grown.map { $0 == 0 ? 1 : 0 }, width: cw, height: ch, by: close)
                var holeOutside = holeCrop
                for i in 0..<holeOutside.count where outside[i] == 0 { holeOutside[i] = 0 }
                holeInside = holeCrop.indices.map { holeCrop[$0] != 0 && outside[$0] == 0 ? 1 : 0 }
                let band = EraseMask.dilate(holeOutside, width: cw, height: ch, by: max(4, Int(Double(min(w, h)) * keepBand)))
                for i in 0..<modelHole.count where kc[i] != 0 && band[i] != 0 { modelHole[i] = 1 }
            }
            let filled = try infer(model, picture: cropCG, hole: modelHole, context: context, space: space)
            let upscale = Double(max(r.width, r.height)) / Double(side)
            let finished = FillFinish.finish(fill: filled, original: original, hole: holeCrop, keep: keepCrop, inside: holeInside,
                                             width: r.width, height: r.height, upscale: upscale)
            var result = finished
            for i in 0..<later.count where later[i] != 0 { for c in 0..<3 { result[i * 3 + c] = original[i * 3 + c] } }
            photo.setRGB(result, x: r.x, y: r.y, width: r.width, height: r.height)
        }
        for (k, r) in regions.enumerated() {
            if let progress, !progress(Double(k) / Double(regions.count)) { break }
            try fillRegion(r, hole: mask)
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
