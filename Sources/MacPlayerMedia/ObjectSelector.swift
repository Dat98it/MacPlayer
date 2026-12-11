import CoreGraphics
import CoreImage
import CoreML
import Foundation
import MacPlayerCore
import Vision

/// Selecting a thing in a photo by clicking on it (0.24.1): Segment Anything 2.1 Small (Meta, Apache-2.0; Core ML by Apple), built
/// into the app, run on this Mac only. The picture is looked at once (the image encoder, ~1 s); every click after that is quick (the
/// prompt encoder and the mask decoder). Clicks are points on the thing (to select) or off it (to take a part away).
public final class ObjectSelector: @unchecked Sendable {
    public enum Failure: Error, CustomStringConvertible {
        case model, run
        public var description: String {
            switch self {
            case .model: return "The object selection model is missing or cannot be loaded."
            case .run: return "The object could not be selected in this picture."
            }
        }
    }

    /// A click: where (fractions of the upright photo from its top-left) and whether it is on the thing (true) or off it.
    public struct Point: Equatable, Sendable {
        public var x: Double, y: Double, on: Bool
        public init(x: Double, y: Double, on: Bool) { self.x = x; self.y = y; self.on = on }
    }

    public static let shared = ObjectSelector()
    static let side = 1024
    /// The decoder takes up to 15 prompt tokens: 14 clicks and the padding one.
    public static let maxPoints = 14

    private let lock = NSLock()
    private var models: (encoder: MLModel, prompt: MLModel, decoder: MLModel)?
    private var looked: (key: String, features: MLFeatureProvider)?

    static let names = ["SAM2_1SmallImageEncoderFLOAT16", "SAM2_1SmallPromptEncoderFLOAT16", "SAM2_1SmallMaskDecoderFLOAT16"]

    /// The app ships compiled models; tests and development builds may compile the fetched packages.
    public static func modelLocations() throws -> [URL] {
        var urls: [URL] = []
        for n in names {
            if let u = Bundle.main.url(forResource: n, withExtension: "mlmodelc", subdirectory: "Models/SAM2") { urls.append(u); continue }
            if let dir = ProcessInfo.processInfo.environment["MACPLAYER_SAM_MODELS"] {
                let base = URL(fileURLWithPath: dir)
                for ext in ["mlmodelc", "mlpackage"] where FileManager.default.fileExists(atPath: base.appendingPathComponent("\(n).\(ext)").path) {
                    urls.append(base.appendingPathComponent("\(n).\(ext)")); break
                }
                if urls.count == names.firstIndex(of: n)! + 1 { continue }
            }
            #if DEBUG
            let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/Models/SAM2/\(n).mlpackage", isDirectory: true)
            if FileManager.default.fileExists(atPath: source.path) { urls.append(source); continue }
            #endif
            throw Failure.model
        }
        return urls
    }

    public static var isAvailable: Bool { (try? modelLocations()) != nil }

    private func loaded() throws -> (encoder: MLModel, prompt: MLModel, decoder: MLModel) {
        if let m = models { return m }
        let urls = try Self.modelLocations()
        let config = MLModelConfiguration()
        config.computeUnits = .all
        var made: [MLModel] = []
        for u in urls {
            let compiled = u.pathExtension == "mlmodelc" ? u : try MLModel.compileModel(at: u)
            guard let m = try? MLModel(contentsOf: compiled, configuration: config) else { throw Failure.model }
            made.append(m)
        }
        let m = (made[0], made[1], made[2])
        models = m
        return m
    }

    /// Looks at a picture once (kept for the next clicks on the same `key`).
    public func prepare(_ cg: CGImage, key: String) throws {
        lock.lock(); defer { lock.unlock() }
        if looked?.key == key { return }
        let m = try loaded()
        guard let c = m.encoder.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
              let value = try? MLFeatureValue(cgImage: cg, constraint: c, options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]),
              let input = try? MLDictionaryFeatureProvider(dictionary: ["image": value]),
              let out = try? m.encoder.prediction(from: input) else { throw Failure.run }
        looked = (key, out)
    }

    /// The selected thing as a mask of `width` × `height` (row 0 at the top; 1 = the thing), for the clicks on the prepared picture.
    public func mask(points: [Point], width: Int, height: Int) throws -> [UInt8] {
        lock.lock(); defer { lock.unlock() }
        guard let feats = looked?.features, !points.isEmpty else { throw Failure.run }
        let m = try loaded()
        let n = min(points.count, Self.maxPoints)
        guard let pts = try? MLMultiArray(shape: [1, NSNumber(value: n), 2], dataType: .float32),
              let labels = try? MLMultiArray(shape: [1, NSNumber(value: n)], dataType: .float32) else { throw Failure.run }
        for (i, p) in points.prefix(n).enumerated() {
            pts[[0, NSNumber(value: i), 0]] = NSNumber(value: Float(p.x * Double(Self.side)))
            pts[[0, NSNumber(value: i), 1]] = NSNumber(value: Float(p.y * Double(Self.side)))
            labels[[0, NSNumber(value: i)]] = NSNumber(value: Float(p.on ? 1 : 0))
        }
        guard let prompt = try? m.prompt.prediction(from: MLDictionaryFeatureProvider(dictionary: ["points": pts, "labels": labels])),
              let sparse = prompt.featureValue(for: "sparse_embeddings")?.multiArrayValue,
              let dense = prompt.featureValue(for: "dense_embeddings")?.multiArrayValue,
              let s0 = feats.featureValue(for: "feats_s0")?.multiArrayValue, let s1 = feats.featureValue(for: "feats_s1")?.multiArrayValue,
              let emb = feats.featureValue(for: "image_embedding")?.multiArrayValue,
              let decoded = try? m.decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "image_embedding": emb, "sparse_embedding": sparse, "dense_embedding": dense, "feats_s0": s0, "feats_s1": s1])),
              let masks = decoded.featureValue(for: "low_res_masks")?.multiArrayValue,
              let scores = decoded.featureValue(for: "scores")?.multiArrayValue else { throw Failure.run }
        // The decoder offers three readings of the clicks (part, whole, larger); the one it rates best.
        var best = 0
        for k in 1..<3 where scores[[0, NSNumber(value: k)]].floatValue > scores[[0, NSNumber(value: best)]].floatValue { best = k }
        let lw = masks.shape[3].intValue, lh = masks.shape[2].intValue
        var logits = [Float](repeating: 0, count: lw * lh)
        for y in 0..<lh { for x in 0..<lw { logits[y * lw + x] = masks[[0, NSNumber(value: best), NSNumber(value: y), NSNumber(value: x)]].floatValue } }
        return Self.upscale(logits, lw, lh, to: width, height)
    }

    /// The decoder's 256 × 256 logits enlarged to the photo (bilinear), cut at 0.
    static func upscale(_ l: [Float], _ lw: Int, _ lh: Int, to w: Int, _ h: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h)
        let sx = Double(lw) / Double(w), sy = Double(lh) / Double(h)
        out.withUnsafeMutableBufferPointer { o in
            for y in 0..<h {
                let gy = max(0, (Double(y) + 0.5) * sy - 0.5), y0 = min(lh - 1, Int(gy)), y1 = min(lh - 1, y0 + 1), ty = Float(gy - Double(y0))
                for x in 0..<w {
                    let gx = max(0, (Double(x) + 0.5) * sx - 0.5), x0 = min(lw - 1, Int(gx)), x1 = min(lw - 1, x0 + 1), tx = Float(gx - Double(x0))
                    let v = (l[y0 * lw + x0] * (1 - tx) + l[y0 * lw + x1] * tx) * (1 - ty) + (l[y1 * lw + x0] * (1 - tx) + l[y1 * lw + x1] * tx) * ty
                    if v > 0 { o[y * w + x] = 1 }
                }
            }
        }
        return out
    }
}
