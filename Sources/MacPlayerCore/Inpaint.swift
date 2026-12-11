import Foundation

/// Removing things from a photo (0.24.0): the person paints over what should go; the painted part is filled from the rest of the
/// picture so that it looks as if nothing had been there.
///
/// The fill is the classic "image completion" of Wexler, Shechtman and Irani with Barnes et al.'s PatchMatch for the search (what
/// content-aware fill tools are built on): over a pyramid from coarse to fine, every small square (patch) touching the hole is matched
/// to the most similar square of the untouched picture, and each hole pixel becomes the weighted vote of the matches covering it. The
/// coarse levels settle the large shapes (where the floor ends, where the tree goes on), the fine ones bring back real texture.
/// Foundation only, deterministic (a fixed seed: the same paint on the same photo gives the same pixels, so a preview and a saved
/// file agree).

/// One stroke of the eraser brush, in fractions of the (upright) photo: x from the left, y from the top; the radius is a fraction
/// of the photo's shorter side, so a stroke means the same at any size.
public struct EraseStroke: Codable, Equatable, Sendable {
    public var points: [EraseDot]
    public var radius: Double
    public init(points: [EraseDot], radius: Double) { self.points = points; self.radius = radius }
}

public struct EraseDot: Codable, Equatable, Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// A click on the photo when picking a thing (0.24.1): where (fractions of the upright photo from the top-left) and whether it
/// is on the thing (true) or on something next to it that is not part of it.
public struct EraseClick: Codable, Equatable, Sendable {
    public var x: Double, y: Double, on: Bool
    public init(x: Double, y: Double, on: Bool = true) { self.x = x; self.y = y; self.on = on }
}

/// One thing picked by clicking (0.24.1): the clicks that outline it (the picture is cut along its edges by the object selection
/// model), to remove or to keep.
public struct ErasePick: Codable, Equatable, Sendable {
    public var clicks: [EraseClick]
    public var keep: Bool
    public init(clicks: [EraseClick], keep: Bool = false) { self.clicks = clicks; self.keep = keep }
}

/// One use of "Remove": everything marked before pressing it, filled together. Painted strokes and picked things to remove; painted
/// strokes and picked things to keep (never touched, even where a removal reaches over them).
public struct EraseStep: Codable, Equatable, Sendable {
    public var strokes: [EraseStroke]
    public var picks: [ErasePick]
    public var keepStrokes: [EraseStroke]
    public init(strokes: [EraseStroke], picks: [ErasePick] = [], keepStrokes: [EraseStroke] = []) {
        self.strokes = strokes; self.picks = picks; self.keepStrokes = keepStrokes
    }

    public var isEmpty: Bool { strokes.isEmpty && picks.filter { !$0.keep }.isEmpty }
    /// Anything marked at all (to remove or to keep).
    public var hasMarks: Bool { !strokes.isEmpty || !picks.isEmpty || !keepStrokes.isEmpty }

    /// Steps written as text (for the command-line probe and the debug steps): "&" between steps, "|" between marks; a mark is a
    /// stroke "x,y;x,y…@r", a stroke to keep "k:x,y;…@r", a picked thing "p:x,y,+;x,y,-…" or a thing to keep "kp:x,y,+…".
    public static func parse(_ text: String) -> [EraseStep] {
        text.split(separator: "&").map { stepText in
            var step = EraseStep(strokes: [])
            for raw in stepText.split(separator: "|") {
                var mark = Substring(raw), keep = false, pick = false
                if mark.hasPrefix("kp:") { keep = true; pick = true; mark = mark.dropFirst(3) }
                else if mark.hasPrefix("p:") { pick = true; mark = mark.dropFirst(2) }
                else if mark.hasPrefix("k:") { keep = true; mark = mark.dropFirst(2) }
                if pick {
                    let clicks = mark.split(separator: ";").compactMap { c -> EraseClick? in
                        let v = c.split(separator: ","); guard v.count >= 2, let x = Double(v[0]), let y = Double(v[1]) else { return nil }
                        return EraseClick(x: x, y: y, on: v.count < 3 || v[2] != "-")
                    }
                    if !clicks.isEmpty { step.picks.append(ErasePick(clicks: clicks, keep: keep)) }
                    continue
                }
                let parts = mark.split(separator: "@"); guard parts.count == 2, let r = Double(parts[1]) else { continue }
                let pts = parts[0].split(separator: ";").compactMap { p -> EraseDot? in
                    let v = p.split(separator: ",").compactMap { Double($0) }; return v.count == 2 ? EraseDot(x: v[0], y: v[1]) : nil }
                if keep { step.keepStrokes.append(EraseStroke(points: pts, radius: r)) } else { step.strokes.append(EraseStroke(points: pts, radius: r)) }
            }
            return step
        }
    }

    enum CodingKeys: String, CodingKey { case strokes, picks, keepStrokes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        strokes = try c.decodeIfPresent([EraseStroke].self, forKey: .strokes) ?? []
        picks = try c.decodeIfPresent([ErasePick].self, forKey: .picks) ?? []
        keepStrokes = try c.decodeIfPresent([EraseStroke].self, forKey: .keepStrokes) ?? []
    }
    // Written as 0.24.0 wrote it when there are only strokes (projects and finished pictures stay the same).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(strokes, forKey: .strokes)
        if !picks.isEmpty { try c.encode(picks, forKey: .picks) }
        if !keepStrokes.isEmpty { try c.encode(keepStrokes, forKey: .keepStrokes) }
    }
}

public enum EraseMask {
    /// The painted strokes as a mask of `width` × `height` (row 0 at the top): 1 where the photo is to be filled. Grown by `grow`
    /// pixels, because a painted outline rarely covers the soft edge and the shadow of the thing.
    public static func rasterize(_ strokes: [EraseStroke], width: Int, height: Int, grow: Int = 0) -> [UInt8] {
        var m = [UInt8](repeating: 0, count: width * height)
        let short = Double(min(width, height))
        func disc(_ cx: Double, _ cy: Double, _ r: Double) {
            let x0 = max(0, Int((cx - r).rounded(.down))), x1 = min(width - 1, Int((cx + r).rounded(.up)))
            let y0 = max(0, Int((cy - r).rounded(.down))), y1 = min(height - 1, Int((cy + r).rounded(.up)))
            guard x0 <= x1, y0 <= y1 else { return }
            let r2 = r * r
            for y in y0...y1 {
                let dy = Double(y) + 0.5 - cy
                for x in x0...x1 {
                    let dx = Double(x) + 0.5 - cx
                    if dx * dx + dy * dy <= r2 { m[y * width + x] = 1 }
                }
            }
        }
        for s in strokes {
            let r = max(0.5, s.radius * short) + Double(grow)
            let pts = s.points.map { ($0.x * Double(width), $0.y * Double(height)) }
            guard let first = pts.first else { continue }
            disc(first.0, first.1, r)
            for (a, b) in zip(pts, pts.dropFirst()) {
                // Discs close enough together to make a solid band between two points.
                let d = ((b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1)).squareRoot()
                let n = max(1, Int(d / max(0.5, r * 0.35)))
                for i in 1...n {
                    let t = Double(i) / Double(n)
                    disc(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, r)
                }
            }
        }
        return m
    }

    /// The mask with every unmarked island of at most `maxArea` pixels that the mask encloses marked too. Two picked things
    /// that meet leave a sliver between their selections (a strand of hair between two people), and the fill around it
    /// kept it as a dark speck.
    public static func fillingSmallHoles(_ m: [UInt8], width w: Int, height h: Int, maxArea: Int) -> [UInt8] {
        var out = m, seen = [Bool](repeating: false, count: w * h), stack: [Int] = [], island: [Int] = []
        for start in 0..<(w * h) where m[start] == 0 && !seen[start] {
            seen[start] = true; stack = [start]; island.removeAll(keepingCapacity: true)
            var touchesEdge = false
            while let i = stack.popLast() {
                if island.count <= maxArea { island.append(i) }
                let x = i % w, y = i / w
                if x == 0 || y == 0 || x == w - 1 || y == h - 1 { touchesEdge = true }
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                    let j = ny * w + nx
                    if m[j] == 0 && !seen[j] { seen[j] = true; stack.append(j) }
                }
            }
            if !touchesEdge && island.count <= maxArea { for i in island { out[i] = 1 } }
        }
        return out
    }

    /// The mask grown by `r` pixels every way (a square reach, two quick passes).
    public static func dilate(_ m: [UInt8], width w: Int, height h: Int, by r: Int) -> [UInt8] {
        guard r > 0 else { return m }
        var tmp = [UInt8](repeating: 0, count: w * h), out = [UInt8](repeating: 0, count: w * h)
        m.withUnsafeBufferPointer { src in tmp.withUnsafeMutableBufferPointer { t in
            for y in 0..<h {
                let row = y * w
                var last = -1_000_000
                for x in 0..<w { if src[row + x] != 0 { last = x }; if x - last <= r { t[row + x] = 1 } }
                last = 1_000_000
                for x in stride(from: w - 1, through: 0, by: -1) { if src[row + x] != 0 { last = x }; if last - x <= r { t[row + x] = 1 } }
            }
        } }
        tmp.withUnsafeBufferPointer { src in out.withUnsafeMutableBufferPointer { o in
            for x in 0..<w {
                var last = -1_000_000
                for y in 0..<h { if src[y * w + x] != 0 { last = y }; if y - last <= r { o[y * w + x] = 1 } }
                last = 1_000_000
                for y in stride(from: h - 1, through: 0, by: -1) { if src[y * w + x] != 0 { last = y }; if last - y <= r { o[y * w + x] = 1 } }
            }
        } }
        return out
    }

    /// The smallest rectangle holding every masked pixel, nil for an empty mask.
    public static func bounds(_ m: [UInt8], width: Int, height: Int) -> (x: Int, y: Int, width: Int, height: Int)? {
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where m[row + x] != 0 {
                if x < x0 { x0 = x }; if x > x1 { x1 = x }
                if y < y0 { y0 = y }; if y > y1 { y1 = y }
            }
        }
        return x1 < 0 ? nil : (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }
}

/// A picture as three floats a pixel (0…255), row 0 at the top.
public struct RGBImage: Equatable, Sendable {
    public var width: Int, height: Int
    public var pixels: [Float]
    public init(width: Int, height: Int, pixels: [Float]) { self.width = width; self.height = height; self.pixels = pixels }
    public init(width: Int, height: Int) { self.init(width: width, height: height, pixels: [Float](repeating: 0, count: width * height * 3)) }
}

public enum Inpainter {
    /// Settings. The defaults are what was tuned on real photos.
    public struct Options: Sendable {
        /// Patch side (odd).
        public var patch = 7
        /// The longest side the work is done at: a bigger hole is filled on a smaller copy of its surroundings, then put back.
        public var workSide = 1400
        /// How far around the hole the picture is looked at, as a share of the hole's own size (and at least `minContext` pixels).
        public var context = 1.2
        public var minContext = 48
        public var seed: UInt64 = 0x5EED_1234_ABCD
        public init() {}
    }

    /// Fills the masked pixels of `image` (mask 1 = fill). Everything else is left exactly as it was.
    public static func fill(_ image: RGBImage, mask: [UInt8], options: Options = Options(), progress: ((Double) -> Bool)? = nil) -> RGBImage {
        let W = image.width, H = image.height
        guard let b = EraseMask.bounds(mask, width: W, height: H) else { return image }
        // The part of the picture the work looks at: the hole and its surroundings.
        let pad = max(options.minContext, Int(Double(max(b.width, b.height)) * options.context))
        let rx0 = max(0, b.x - pad), ry0 = max(0, b.y - pad)
        let rx1 = min(W, b.x + b.width + pad), ry1 = min(H, b.y + b.height + pad)
        let rw = rx1 - rx0, rh = ry1 - ry0
        var region = RGBImage(width: rw, height: rh)
        var rmask = [UInt8](repeating: 0, count: rw * rh)
        for y in 0..<rh {
            for x in 0..<rw {
                let s = ((ry0 + y) * W + rx0 + x), d = y * rw + x
                region.pixels[d * 3] = image.pixels[s * 3]; region.pixels[d * 3 + 1] = image.pixels[s * 3 + 1]; region.pixels[d * 3 + 2] = image.pixels[s * 3 + 2]
                rmask[d] = mask[s]
            }
        }
        // A big region is worked on smaller, then the fill is put back at full size.
        let scale = min(1.0, Double(options.workSide) / Double(max(rw, rh)))
        var work = region, wmask = rmask
        if scale < 1 {
            let ww = max(8, Int((Double(rw) * scale).rounded())), wh = max(8, Int((Double(rh) * scale).rounded()))
            work = resample(region, to: ww, wh)
            wmask = resampleMask(rmask, rw, rh, to: ww, wh)
        }
        var filled = complete(work, mask: wmask, options: options, progress: progress)
        if scale < 1 { filled = resample(filled, to: rw, rh) }
        // Only the hole changes; a pixel-wide soft seam where the fill meets the picture.
        var out = image
        let soft = softEdge(rmask, rw, rh)
        for y in 0..<rh {
            for x in 0..<rw {
                let d = y * rw + x
                let a = soft[d]
                guard a > 0 else { continue }
                let s = (ry0 + y) * W + rx0 + x
                for c in 0..<3 {
                    out.pixels[s * 3 + c] = image.pixels[s * 3 + c] * (1 - a) + filled.pixels[d * 3 + c] * a
                }
            }
        }
        return out
    }

    // MARK: The completion itself

    /// Multi-scale completion of the whole of `img` (the region), holes where `mask` is 1.
    static func complete(_ img: RGBImage, mask: [UInt8], options: Options, progress: ((Double) -> Bool)?) -> RGBImage {
        // The pyramid: halve until the hole is a few patches across (or the picture is small).
        var images = [img], masks = [mask]
        let p = options.patch
        while true {
            let last = images.last!, lm = masks.last!
            guard let hb = EraseMask.bounds(lm, width: last.width, height: last.height) else { break }
            if max(hb.width, hb.height) <= p * 3 || min(last.width, last.height) < p * 6 { break }
            let (di, dm) = downsample(last, lm)
            images.append(di); masks.append(dm)
        }
        var rng = Rand(options.seed)
        let levels = images.count
        // The coarsest level starts from the hole's surroundings flowed inwards.
        var cur = diffuse(images[levels - 1], masks[levels - 1])
        var nnf: NNF? = nil
        var done = 0.0
        let totalWork = (0..<levels).reduce(0.0) { $0 + Double(images[$1].width * images[$1].height) }
        for level in stride(from: levels - 1, through: 0, by: -1) {
            let lm = masks[level]
            if level < levels - 1 {
                // Up one level: the picture's own pixels where they are known, the coarse fill (enlarged) in the hole.
                var up = upsample(cur, to: images[level].width, images[level].height)
                let src = images[level]
                for i in 0..<(src.width * src.height) where lm[i] == 0 {
                    up.pixels[i * 3] = src.pixels[i * 3]; up.pixels[i * 3 + 1] = src.pixels[i * 3 + 1]; up.pixels[i * 3 + 2] = src.pixels[i * 3 + 2]
                }
                cur = up
                nnf = nnf.map { $0.upscaled(to: cur.width, cur.height) }
            }
            let field = Field(image: cur, mask: lm, patch: p)
            var f = nnf ?? NNF(field: field, rng: &rng)
            f.fixInvalid(field: field, rng: &rng)
            // More rounds at the coarse levels (cheap, and where the shapes are decided), fewer at the fine ones.
            let em = level == levels - 1 ? 8 : (level == 0 ? 3 : 4)
            for round in 0..<em {
                field.image = cur
                field.knownOnly = level == levels - 1 && round == 0
                f.refresh(field: field)
                f.search(field: field, rng: &rng, iterations: round == 0 ? 6 : 3)
                cur = vote(field: field, nnf: f)
                if let progress {
                    let share = Double(images[level].width * images[level].height) / totalWork
                    if !progress(min(0.99, done + share * Double(round + 1) / Double(em))) { return cur }
                }
            }
            field.knownOnly = false
            if true {
                // The last word at full detail: every hole pixel copied from where its own patch's best match puts it. Averaging the
                // overlapping matches smooths texture away (a filled floor looked blurred next to the real one); copying keeps the
                // grain, and the averaged rounds before it have already made the matches agree with each other.
                field.image = cur
                f.refresh(field: field)
                f.search(field: field, rng: &rng, iterations: 2)
                cur = copyCentres(field: field, nnf: f)
            }
            done += Double(images[level].width * images[level].height) / totalWork
            nnf = f
        }
        return cur
    }

    /// The picture being filled at one level, with what can be used as a source.
    final class Field {
        var image: RGBImage
        let mask: [UInt8]
        let w: Int, h: Int, r: Int
        /// Patch centres whose square touches the hole (they get a match).
        let targets: [Int32]
        /// Whether a patch centred here lies wholly in the known picture (it can be a source).
        let source: [Bool]
        let sources: [Int32]
        init(image: RGBImage, mask: [UInt8], patch: Int) {
            self.image = image; self.mask = mask; w = image.width; h = image.height; r = patch / 2
            // Distance to the hole via a square dilation by r: a target touches the hole; a source does not.
            var near = [UInt8](repeating: 0, count: w * h)
            // Separable dilation (rows, then columns).
            var tmp = [UInt8](repeating: 0, count: w * h)
            for y in 0..<h {
                var last = -10_000
                for x in 0..<w { if mask[y * w + x] != 0 { last = x }; if x - last <= r { tmp[y * w + x] = 1 } }
                last = 10_000
                for x in stride(from: w - 1, through: 0, by: -1) { if mask[y * w + x] != 0 { last = x }; if last - x <= r { tmp[y * w + x] = 1 } }
            }
            for x in 0..<w {
                var last = -10_000
                for y in 0..<h { if tmp[y * w + x] != 0 { last = y }; if y - last <= r { near[y * w + x] = 1 } }
                last = 10_000
                for y in stride(from: h - 1, through: 0, by: -1) { if tmp[y * w + x] != 0 { last = y }; if last - y <= r { near[y * w + x] = 1 } }
            }
            var t: [Int32] = [], src = [Bool](repeating: false, count: w * h), list: [Int32] = []
            for y in 0..<h {
                for x in 0..<w {
                    let i = y * w + x
                    if near[i] != 0 { t.append(Int32(i)) }
                    else if x >= r, y >= r, x < w - r, y < h - r { src[i] = true; list.append(Int32(i)) }
                }
            }
            // A thin picture with no whole patch outside the hole: the edge pixels outside it become sources anyway.
            if list.isEmpty { for i in 0..<(w * h) where near[i] == 0 { src[i] = true; list.append(Int32(i)) } }
            targets = t; source = src; sources = list
        }

        /// When set, only the target's known pixels count (the first round at the coarsest level: the hole holds only a smooth
        /// guess then, and comparing it made every patch pick the same flattest source — a flat grey fill).
        var knownOnly = false

        /// Sum of squared differences between the patches centred at `a` and `b` (stops once over `limit`), as if over a whole patch.
        @inline(__always) func distance(_ a: Int, _ b: Int, limit: Float) -> Float {
            let ax = a % w, ay = a / w, bx = b % w, by = b / w
            var d: Float = 0, n = 0
            let full = (2 * r + 1) * (2 * r + 1)
            return image.pixels.withUnsafeBufferPointer { px in
                for dy in -r...r {
                    let ya = min(h - 1, max(0, ay + dy)), yb = min(h - 1, max(0, by + dy))
                    for dx in -r...r {
                        let xa = min(w - 1, max(0, ax + dx)), xb = min(w - 1, max(0, bx + dx))
                        if knownOnly && mask[ya * w + xa] != 0 { continue }
                        let ia = (ya * w + xa) * 3, ib = (yb * w + xb) * 3
                        let e0 = px[ia] - px[ib], e1 = px[ia + 1] - px[ib + 1], e2 = px[ia + 2] - px[ib + 2]
                        d += e0 * e0 + e1 * e1 + e2 * e2; n += 1
                    }
                    if !knownOnly, d > limit { return d }
                }
                // A patch wholly in the hole has nothing to compare yet: every source is as good (it keeps its random match).
                return knownOnly ? (n == 0 ? 0 : d * Float(full) / Float(n)) : d
            }
        }
    }

    /// For every target patch: the source patch it is matched to, and how far they differ.
    struct NNF {
        var match: [Int32]          // indexed like `field.targets`
        var cost: [Float]
        var w: Int, h: Int
        var targets: [Int32]

        init(field: Field, rng: inout Rand) {
            w = field.w; h = field.h; targets = field.targets
            match = targets.map { _ in field.sources[rng.below(field.sources.count)] }
            cost = [Float](repeating: .infinity, count: targets.count)
        }

        /// This field, enlarged to a picture of w × h (the matches keep pointing at the same place, twice as far).
        func upscaled(to nw: Int, _ nh: Int) -> NNF {
            var copy = self
            var byPos = [Int32](repeating: -1, count: w * h)
            for (k, t) in targets.enumerated() { byPos[Int(t)] = match[k] }
            copy.w = nw; copy.h = nh
            copy.targets = []; copy.match = []; copy.cost = []
            // Filled in by `fixInvalid` for the new targets: each looks up the coarse match of its coarse position.
            copy.coarse = byPos; copy.coarseW = w; copy.coarseH = h
            return copy
        }
        var coarse: [Int32]? = nil
        var coarseW = 0, coarseH = 0

        /// Makes the field fit the targets of `field`: carried over from the coarser level when there is one, random otherwise; any
        /// match that is no longer a source is replaced.
        mutating func fixInvalid(field: Field, rng: inout Rand) {
            if targets != field.targets {
                var m: [Int32] = []
                m.reserveCapacity(field.targets.count)
                for t in field.targets {
                    let tx = Int(t) % field.w, ty = Int(t) / field.w
                    var pick: Int32 = -1
                    if let c = coarse {
                        let cx = min(coarseW - 1, tx / 2), cy = min(coarseH - 1, ty / 2)
                        let cm = c[cy * coarseW + cx]
                        if cm >= 0 {
                            let mx = min(field.w - 1, Int(cm) % coarseW * 2 + (tx & 1)), my = min(field.h - 1, Int(cm) / coarseW * 2 + (ty & 1))
                            pick = Int32(my * field.w + mx)
                        }
                    }
                    m.append(pick)
                }
                targets = field.targets; match = m; cost = [Float](repeating: .infinity, count: m.count)
                w = field.w; h = field.h; coarse = nil
            }
            for k in 0..<match.count where match[k] < 0 || !field.source[Int(match[k])] {
                match[k] = field.sources[rng.below(field.sources.count)]
            }
        }

        mutating func refresh(field: Field) {
            for k in 0..<targets.count { cost[k] = field.distance(Int(targets[k]), Int(match[k]), limit: .infinity) }
        }

        /// PatchMatch: neighbours' good matches spread (shifted by one), then random tries in shrinking windows around the current one.
        mutating func search(field: Field, rng: inout Rand, iterations: Int) {
            var slot = [Int32](repeating: -1, count: w * h)
            for (k, t) in targets.enumerated() { slot[Int(t)] = Int32(k) }
            let maxRadius = max(w, h)
            for it in 0..<iterations {
                let forward = it % 2 == 0
                let order = forward ? Array(0..<targets.count) : Array((0..<targets.count).reversed())
                let step = forward ? -1 : 1
                for k in order {
                    let t = Int(targets[k]), tx = t % w, ty = t / w
                    var best = match[k], bestCost = cost[k]
                    // Propagation from the left/right and up/down neighbour.
                    for (nx, ny, sx, sy) in [(tx + step, ty, -step, 0), (tx, ty + step, 0, -step)] {
                        guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                        let ns = slot[ny * w + nx]
                        guard ns >= 0 else { continue }
                        let nm = Int(match[Int(ns)])
                        let cx = nm % w + sx, cy = nm / w + sy
                        guard cx >= 0, cy >= 0, cx < w, cy < h else { continue }
                        let c = cy * w + cx
                        guard field.source[c], Int32(c) != best else { continue }
                        let d = field.distance(t, c, limit: bestCost)
                        if d < bestCost { bestCost = d; best = Int32(c) }
                    }
                    // Random search around the best so far.
                    var radius = maxRadius
                    let bx = Int(best) % w, by = Int(best) / w
                    while radius >= 1 {
                        let cx = min(w - 1, max(0, bx + rng.between(-radius, radius)))
                        let cy = min(h - 1, max(0, by + rng.between(-radius, radius)))
                        let c = cy * w + cx
                        if field.source[c] {
                            let d = field.distance(t, c, limit: bestCost)
                            if d < bestCost { bestCost = d; best = Int32(c) }
                        }
                        radius /= 2
                    }
                    match[k] = best; cost[k] = bestCost
                }
            }
        }
    }

    /// Each hole pixel: the weighted mean of what the patches covering it say, closer matches counting more.
    static func vote(field: Field, nnf: NNF) -> RGBImage {
        let w = field.w, h = field.h, r = field.r
        var acc = [Float](repeating: 0, count: w * h * 3), weight = [Float](repeating: 0, count: w * h)
        // Similarity scale from the matches themselves (a robust middle), so the weighting is the same at any brightness.
        let sorted = nnf.cost.filter { $0.isFinite }.sorted()
        // A low quantile: the best matches decide, poor ones barely count (a high one averaged everything into a blur).
        let sigma2 = max(1, sorted.isEmpty ? 1 : sorted[sorted.count / 4])
        let mask = field.mask
        field.image.pixels.withUnsafeBufferPointer { px in
            for k in 0..<nnf.targets.count {
                let t = Int(nnf.targets[k]), m = Int(nnf.match[k])
                let tx = t % w, ty = t / w, mx = m % w, my = m / w
                let wgt = exp(-nnf.cost[k] / (2 * sigma2)) + 1e-6
                for dy in -r...r {
                    let y = ty + dy, sy = my + dy
                    guard y >= 0, y < h, sy >= 0, sy < h else { continue }
                    for dx in -r...r {
                        let x = tx + dx, sx = mx + dx
                        guard x >= 0, x < w, sx >= 0, sx < w else { continue }
                        let i = y * w + x
                        guard mask[i] != 0 else { continue }
                        let s = (sy * w + sx) * 3
                        acc[i * 3] += px[s] * wgt; acc[i * 3 + 1] += px[s + 1] * wgt; acc[i * 3 + 2] += px[s + 2] * wgt
                        weight[i] += wgt
                    }
                }
            }
        }
        var out = field.image
        for i in 0..<(w * h) where mask[i] != 0 && weight[i] > 0 {
            out.pixels[i * 3] = acc[i * 3] / weight[i]; out.pixels[i * 3 + 1] = acc[i * 3 + 1] / weight[i]; out.pixels[i * 3 + 2] = acc[i * 3 + 2] / weight[i]
        }
        return out
    }

    /// Each hole pixel takes the pixel its own patch's match is centred on.
    static func copyCentres(field: Field, nnf: NNF) -> RGBImage {
        var out = field.image
        let px = field.image.pixels
        for k in 0..<nnf.targets.count {
            let t = Int(nnf.targets[k])
            guard field.mask[t] != 0 else { continue }
            let m = Int(nnf.match[k])
            out.pixels[t * 3] = px[m * 3]; out.pixels[t * 3 + 1] = px[m * 3 + 1]; out.pixels[t * 3 + 2] = px[m * 3 + 2]
        }
        return out
    }

    // MARK: Helpers

    /// Fills the hole by letting the known colours flow in, ring by ring (a smooth start for the coarsest level).
    static func diffuse(_ img: RGBImage, _ mask: [UInt8]) -> RGBImage {
        let w = img.width, h = img.height
        var out = img
        var known = mask.map { $0 == 0 }
        var remaining = known.filter { !$0 }.count
        while remaining > 0 {
            var next = known, changed = 0
            for y in 0..<h {
                for x in 0..<w where !known[y * w + x] {
                    var s0: Float = 0, s1: Float = 0, s2: Float = 0, n: Float = 0
                    for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= 0, nx < w, ny < h, known[ny * w + nx] else { continue }
                        let j = (ny * w + nx) * 3
                        s0 += out.pixels[j]; s1 += out.pixels[j + 1]; s2 += out.pixels[j + 2]; n += 1
                    }
                    if n > 0 {
                        let i = (y * w + x) * 3
                        out.pixels[i] = s0 / n; out.pixels[i + 1] = s1 / n; out.pixels[i + 2] = s2 / n
                        next[y * w + x] = true; changed += 1
                    }
                }
            }
            known = next; remaining -= changed
            if changed == 0 { break }
        }
        return out
    }

    /// Half size: the mean of the known pixels of each 2×2 block; a block is hole if any of its pixels is.
    static func downsample(_ img: RGBImage, _ mask: [UInt8]) -> (RGBImage, [UInt8]) {
        let w = img.width, h = img.height, nw = max(1, w / 2), nh = max(1, h / 2)
        var out = RGBImage(width: nw, height: nh), m = [UInt8](repeating: 0, count: nw * nh)
        for y in 0..<nh {
            for x in 0..<nw {
                var s0: Float = 0, s1: Float = 0, s2: Float = 0, n: Float = 0, hole = false
                for dy in 0..<2 {
                    for dx in 0..<2 {
                        let sx = min(w - 1, x * 2 + dx), sy = min(h - 1, y * 2 + dy), i = sy * w + sx
                        if mask[i] != 0 { hole = true; continue }
                        s0 += img.pixels[i * 3]; s1 += img.pixels[i * 3 + 1]; s2 += img.pixels[i * 3 + 2]; n += 1
                    }
                }
                let o = y * nw + x
                if hole { m[o] = 1 }
                if n > 0 { out.pixels[o * 3] = s0 / n; out.pixels[o * 3 + 1] = s1 / n; out.pixels[o * 3 + 2] = s2 / n }
            }
        }
        return (out, m)
    }

    /// Bilinear resize.
    static func resample(_ img: RGBImage, to nw: Int, _ nh: Int) -> RGBImage {
        var out = RGBImage(width: nw, height: nh)
        let sx = Double(img.width) / Double(nw), sy = Double(img.height) / Double(nh)
        // Going down a lot: average a box first so fine detail does not alias.
        let src = (sx > 2 || sy > 2) ? boxShrink(img, Int(sx), Int(sy)) : img
        let fx = Double(src.width) / Double(nw), fy = Double(src.height) / Double(nh)
        for y in 0..<nh {
            let gy = max(0, (Double(y) + 0.5) * fy - 0.5), y0 = min(src.height - 1, Int(gy)), y1 = min(src.height - 1, y0 + 1), ty = Float(gy - Double(y0))
            for x in 0..<nw {
                let gx = max(0, (Double(x) + 0.5) * fx - 0.5), x0 = min(src.width - 1, Int(gx)), x1 = min(src.width - 1, x0 + 1), tx = Float(gx - Double(x0))
                for c in 0..<3 {
                    let a = src.pixels[(y0 * src.width + x0) * 3 + c], b = src.pixels[(y0 * src.width + x1) * 3 + c]
                    let d = src.pixels[(y1 * src.width + x0) * 3 + c], e = src.pixels[(y1 * src.width + x1) * 3 + c]
                    out.pixels[(y * nw + x) * 3 + c] = (a * (1 - tx) + b * tx) * (1 - ty) + (d * (1 - tx) + e * tx) * ty
                }
            }
        }
        return out
    }

    static func boxShrink(_ img: RGBImage, _ kx: Int, _ ky: Int) -> RGBImage {
        let kx = max(1, kx), ky = max(1, ky), nw = max(1, img.width / kx), nh = max(1, img.height / ky)
        var out = RGBImage(width: nw, height: nh)
        for y in 0..<nh {
            for x in 0..<nw {
                var s: (Float, Float, Float) = (0, 0, 0)
                for dy in 0..<ky { for dx in 0..<kx {
                    let i = ((y * ky + dy) * img.width + x * kx + dx) * 3
                    s.0 += img.pixels[i]; s.1 += img.pixels[i + 1]; s.2 += img.pixels[i + 2]
                } }
                let n = Float(kx * ky), o = (y * nw + x) * 3
                out.pixels[o] = s.0 / n; out.pixels[o + 1] = s.1 / n; out.pixels[o + 2] = s.2 / n
            }
        }
        return out
    }

    static func upsample(_ img: RGBImage, to nw: Int, _ nh: Int) -> RGBImage { resample(img, to: nw, nh) }

    /// A mask resized: a pixel is hole if any of the source pixels it covers is.
    static func resampleMask(_ m: [UInt8], _ w: Int, _ h: Int, to nw: Int, _ nh: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: nw * nh)
        for y in 0..<h {
            let ny = min(nh - 1, y * nh / h)
            for x in 0..<w where m[y * w + x] != 0 { out[ny * nw + min(nw - 1, x * nw / w)] = 1 }
        }
        return out
    }

    /// 1 inside the hole, falling to 0 over one pixel outside it (a soft seam).
    static func softEdge(_ m: [UInt8], _ w: Int, _ h: Int) -> [Float] {
        var a = m.map { Float($0) }
        for y in 0..<h {
            for x in 0..<w where m[y * w + x] == 0 {
                var near = false
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, ny >= 0, nx < w, ny < h, m[ny * w + nx] != 0 { near = true; break }
                }
                if near { a[y * w + x] = 0.5 }
            }
        }
        return a
    }
}

/// A small fast random generator with a fixed start (the same fill every time).
struct Rand {
    var s: UInt64
    init(_ seed: UInt64) { s = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
    mutating func below(_ n: Int) -> Int { n <= 1 ? 0 : Int(next() % UInt64(n)) }
    mutating func between(_ a: Int, _ b: Int) -> Int { a + below(b - a + 1) }
}
