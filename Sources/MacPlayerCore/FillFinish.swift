import Foundation

/// What is done to a filled area after the network has filled it (0.25.0–0.25.2), so that nobody can tell anything was there:
///
/// 1. Grain. The network works at 800 pixels; a large area enlarged back is smoother than the photo's own noise. For every pixel
///    of the hole the place of the photo whose coarse look and amount of fine detail match the fill there best is found
///    (PatchMatch, Barnes et al.), and that place's fine detail is added: capped per step (`grainCap`), no wider than
///    `detailMaxRadius`, and no more of it than the photo has around the hole. Copied in full or from too wide a band it pasted
///    leaf patterns into plain fills and swirls into blurred backgrounds.
///    Then texture (0.25.2): where the hole covered part of something kept (a hand on a knitted sleeve), the coarser detail of
///    the kept thing itself (`textureCap`), near it and only where the fill has its colour.
/// 2. The edge. Only the hole changes, with a ramp of about twice the enlargement (`rampWidth`); nothing marked to keep changes.
///
/// A colour match at the seam (the photo-minus-fill difference in a ring outside the hole, spread inwards) was tried and removed:
/// where the ring touched a kept red sleeve it tinted a whole fill teal.
///
/// Pixels are three floats (0…255) a pixel, row 0 at the top. Deterministic (fixed seed).
public enum FillFinish {
    /// The largest step of copied detail (0…255 levels).
    nonisolated(unsafe) public static var grainCap = Float(ProcessInfo.processInfo.environment["MACPLAYER_GRAIN_CAP"] ?? "") ?? 8
    /// How much of the found detail is added (1 = all of it).
    nonisolated(unsafe) public static var detailStrength = Double(ProcessInfo.processInfo.environment["MACPLAYER_DETAIL_STRENGTH"] ?? "") ?? 1.0
    /// How wide the detail band is, as a multiple of the enlargement.
    nonisolated(unsafe) public static var detailBand = Double(ProcessInfo.processInfo.environment["MACPLAYER_DETAIL_BAND"] ?? "") ?? 2.0

    /// The widest the detail band gets, in pixels: grain is fine; wider, a large fill in a blurred background got swirls.
    nonisolated(unsafe) public static var detailMaxRadius = Int(ProcessInfo.processInfo.environment["MACPLAYER_DETAIL_MAXR"] ?? "") ?? 2

    /// The texture band (what is kept, carried into the hole next to it): the largest step copied (0 turns it off).
    nonisolated(unsafe) public static var textureCap = Float(ProcessInfo.processInfo.environment["MACPLAYER_TEXTURE_CAP"] ?? "") ?? 24
    /// How far into the hole from what is kept (× the enlargement), and how close in colour (levels).
    nonisolated(unsafe) public static var textureReach = Double(ProcessInfo.processInfo.environment["MACPLAYER_TEXTURE_REACH"] ?? "") ?? 50
    nonisolated(unsafe) public static var textureColour = Float(ProcessInfo.processInfo.environment["MACPLAYER_TEXTURE_COLOUR"] ?? "") ?? 20

    /// Kept colour: how far round (× the enlargement) the kept thing's colour is taken, and how different a hue (largest
    /// difference of a channel's share, 0…1) still counts as the same.
    nonisolated(unsafe) public static var keptColourRadius = Double(ProcessInfo.processInfo.environment["MACPLAYER_KEPT_RADIUS"] ?? "") ?? 12
    nonisolated(unsafe) static var fillScale = Int(ProcessInfo.processInfo.environment["MACPLAYER_FILL_SCALE"] ?? "") ?? 3
    nonisolated(unsafe) public static var keptHue = Float(ProcessInfo.processInfo.environment["MACPLAYER_KEPT_HUE"] ?? "") ?? 0.2

    /// How much a place's amount of fine detail counts in matching, against its coarse colour.
    nonisolated(unsafe) public static var detailMatch = Float(ProcessInfo.processInfo.environment["MACPLAYER_DETAIL_MATCH"] ?? "") ?? 108

    /// How wide the ramp at the hole's rim is, as a multiple of the enlargement (the network's edge is that much softer).
    nonisolated(unsafe) public static var rampWidth = Double(ProcessInfo.processInfo.environment["MACPLAYER_RAMP"] ?? "") ?? 2.0

    public static func finish(fill: [Float], original: [Float], hole: [UInt8], keep: [UInt8]?, inside: [UInt8]? = nil, width w: Int,
                              height h: Int, upscale: Double, seed: UInt64 = 0x5EED) -> [Float] {
        let n = w * h
        precondition(fill.count == n * 3 && original.count == n * 3 && hole.count == n)
        var known = [Float](repeating: 0, count: n)
        var anyHole = false
        for i in 0..<n { if hole[i] == 0 { known[i] = 1 } else { anyHole = true } }
        guard anyHole else { return original }
        let distIn = distance(hole.map { $0 == 0 }, w, h)     // inside the hole: how far from the photo
        let distOut = distance(hole.map { $0 != 0 }, w, h)    // outside: how far from the hole

        var out = fill
        // 0. The colour of what is kept, where the hole is inside it (a hand on a sleeve): the network guessed the covered part a
        // brighter red than the sleeve round it. Its coarse colour is taken from the kept thing nearby, only where the fill is of
        // the same hue (a gap between an arm and a body may show the chair behind; that stays as filled).
        if let keep, let inside, inside.contains(where: { $0 != 0 }) {
            matchKept(&out, original: original, keep: keep, inside: inside, width: w, height: h, upscale: upscale)
        }
        // 0b. No coarser detail than the photo round it: the network paints at 800 pixels and its fill is enlarged, so over a
        // smooth, out-of-focus background its brush marks became blotches several pixels wide (a painted look at 1:1).
        if calmBand > 0 { calm(&out, original: original, hole: hole, known: known, width: w, height: h, upscale: upscale) }
        // 1. Grain from the photo itself.
        let band = Int((upscale * detailBand).rounded())
        let r = max(1, min(detailMaxRadius, band))
        let strength = Float(min(1, max(0.45, (upscale - 0.6) / 1.4)) * detailStrength)
        if strength > 0 {
            addDetail(&out, original: original, hole: hole, distOut: distOut, width: w, height: h, radius: r, cap: grainCap,
                      strength: strength, seed: seed)
            // Texture of what is kept, where the hole covered part of it: the coarser detail between the grain and the network's
            // own sharpness (a knit), copied from the kept thing only, near it only, and only where the fill has its colour. A hand
            // on a sleeve came back as a smooth patch. (Everywhere, this band pasted shards into blurred backgrounds.)
            if band > r + 1, textureCap > 0, let keep, keep.contains(where: { $0 != 0 }) {
                let distKeep = distance(keep.map { $0 != 0 }, w, h)
                let reach = Float(upscale * textureReach)
                addDetail(&out, original: original, hole: hole, distOut: distOut, width: w, height: h, radius: band, cap: textureCap,
                          finer: r, from: { keep[$0] != 0 }, to: { distKeep[$0] < reach }, colourLimit: textureColour,
                          strength: strength, seed: seed &+ 1)
            }
        }

        // 2. Into the photo: the hole only, a short ramp at its rim, nothing that is kept.
        let ramp = Float(max(1.5, upscale * rampWidth))
        var result = original
        for i in 0..<n where hole[i] != 0 {
            var a = min(1, distIn[i] / ramp)
            if let keep, keep[i] != 0 { a = 0 }
            guard a > 0 else { continue }
            for c in 0..<3 { result[i * 3 + c] = original[i * 3 + c] * (1 - a) + min(255, max(0, out[i * 3 + c])) * a }
        }
        return result
    }

    // MARK: Calm

    /// The fill's detail between fine grain and `calmBand` × the enlargement is turned down to the amount the photo has there
    /// nearby (measured over known pixels within `calmReach` × that size). It is never turned up here.
    nonisolated(unsafe) public static var calmBand = Double(ProcessInfo.processInfo.environment["MACPLAYER_CALM_BAND"] ?? "") ?? 6
    nonisolated(unsafe) public static var calmReach = Double(ProcessInfo.processInfo.environment["MACPLAYER_CALM_REACH"] ?? "") ?? 8

    static func calm(_ img: inout [Float], original: [Float], hole: [UInt8], known: [Float], width w: Int, height h: Int, upscale: Double) {
        let n = w * h
        let s = max(2, Int((upscale * calmBand).rounded()))
        let reach = max(16, Int(Double(s) * calmReach))
        // Detail = the picture less its blur, split into brightness and colour; each amount = the blurred size of that part.
        // (Over a dark chair the fill's blotches were mostly of colour: green, orange and purple specks the photo did not have.)
        struct Amounts { var detail: [Float]; var luma: [Float]; var chroma: [Float]; var weight: [Float] }
        func amounts(_ v: [Float], _ weight: [Float]) -> Amounts {
            let low = maskedBlur(v, weight, w, h, radius: s)
            var d = [Float](repeating: 0, count: n * 3), al = [Float](repeating: 0, count: n), ac = [Float](repeating: 0, count: n)
            for i in 0..<n where weight[i] != 0 {
                for c in 0..<3 { d[i * 3 + c] = v[i * 3 + c] - low[i * 3 + c] }
                let l = 0.299 * d[i * 3] + 0.587 * d[i * 3 + 1] + 0.114 * d[i * 3 + 2]
                al[i] = abs(l)
                ac[i] = (abs(d[i * 3] - l) + abs(d[i * 3 + 1] - l) + abs(d[i * 3 + 2] - l)) / 3
            }
            let (ml, mw) = maskedBlur1(al, weight, w, h, radius: reach)
            let (mc, _) = maskedBlur1(ac, weight, w, h, radius: reach)
            return Amounts(detail: d, luma: ml, chroma: mc, weight: mw)
        }
        let holeW = hole.map { Float($0 != 0 ? 1 : 0) }
        let photo = amounts(original, known)
        let filled = amounts(img, holeW)
        // Far inside a large hole no known pixel is within reach: use the photo's amounts over the whole part.
        var tl: Float = 0, tc: Float = 0, count: Float = 0
        for i in 0..<n where known[i] != 0 && photo.weight[i] > 0.05 { tl += photo.luma[i]; tc += photo.chroma[i]; count += 1 }
        let overallL = count > 0 ? tl / count : 0, overallC = count > 0 ? tc / count : 0
        for i in 0..<n where hole[i] != 0 {
            let near = photo.weight[i] > 0.02
            let wantL = (near ? photo.luma[i] : overallL) + 0.5, wantC = (near ? photo.chroma[i] : overallC) + 0.5
            let gl = filled.luma[i] > wantL ? wantL / filled.luma[i] : 1
            let gc = filled.chroma[i] > wantC ? wantC / filled.chroma[i] : 1
            guard gl < 1 || gc < 1 else { continue }
            let d = (filled.detail[i * 3], filled.detail[i * 3 + 1], filled.detail[i * 3 + 2])
            let l = 0.299 * d.0 + 0.587 * d.1 + 0.114 * d.2
            img[i * 3] -= l * (1 - gl) + (d.0 - l) * (1 - gc)
            img[i * 3 + 1] -= l * (1 - gl) + (d.1 - l) * (1 - gc)
            img[i * 3 + 2] -= l * (1 - gl) + (d.2 - l) * (1 - gc)
        }
    }

    // MARK: Kept colour

    static func matchKept(_ img: inout [Float], original: [Float], keep: [UInt8], inside: [UInt8], width w: Int, height h: Int,
                          upscale: Double) {
        let n = w * h
        let radius = max(8, Int(upscale * keptColourRadius))
        let weight = keep.map { Float($0 != 0 ? 1 : 0) }
        let (kept, kw) = maskedBlur(original, weight, w, h, radius: radius, weightOut: true)
        let filled = maskedBlur(img, inside.map { Float($0 != 0 ? 1 : 0) }, w, h, radius: max(2, radius / fillScale))
        var gate = [Float](repeating: 0, count: n)
        for i in 0..<n where inside[i] != 0 && kw[i] > 1e-3 {
            let a = i * 3
            let sk = kept[a] + kept[a + 1] + kept[a + 2] + 1, sf = filled[a] + filled[a + 1] + filled[a + 2] + 1
            var d: Float = 0
            for c in 0..<3 { d = max(d, abs(kept[a + c] / sk - filled[a + c] / sf)) }
            gate[i] = min(1, max(0, 2 - 2 * d / keptHue))
        }
        // Softly from where it applies to where it does not.
        let soft = boxBlur(gate, w, h, 1, radius: max(2, Int(upscale * 2)), passes: 2)
        for i in 0..<n where soft[i] > 0.001 && inside[i] != 0 {
            for c in 0..<3 { img[i * 3 + c] += (kept[i * 3 + c] - filled[i * 3 + c]) * soft[i] }
        }
    }

    // MARK: Detail

    /// Adds the photo's detail between `finer` (0: the pixels themselves) and `r` to the fill, `cap` the largest step. `from` limits
    /// the places it is copied from, `to` the pixels it is added to; with a `colourLimit` (levels), only where the place's coarse
    /// colour is that close to the fill's (fully at half of it).
    static func addDetail(_ img: inout [Float], original: [Float], hole: [UInt8], distOut: [Float], width w: Int, height h: Int,
                          radius r: Int, cap grainCap: Float, finer: Int = 0, from: ((Int) -> Bool)? = nil, to: ((Int) -> Bool)? = nil,
                          colourLimit: Float = 0, strength: Float, seed: UInt64) {
        let n = w * h
        var known = [Float](repeating: 0, count: n)
        for i in 0..<n where hole[i] == 0 { known[i] = 1 }
        // The photo's coarse look and its detail (from photo pixels only); the fill's coarse look.
        let lo = maskedBlur(original, known, w, h, radius: r)
        let original = finer > 0 ? maskedBlur(original, known, w, h, radius: finer) : original
        let lf = boxBlur(img, w, h, 3, radius: r, passes: 2)
        // Patches a little larger than the detail: 3 × 3 samples, `step` apart.
        let step = max(2, r * 2)
        let margin = step + 1
        var sources: [Int32] = []
        var isSource = [Bool](repeating: false, count: n)
        for y in margin..<max(margin, h - margin) {
            for x in margin..<max(margin, w - margin) {
                let i = y * w + x
                if hole[i] == 0 && distOut[i] > Float(margin + r) && from?(i) ?? true { isSource[i] = true; sources.append(Int32(i)) }
            }
        }
        guard sources.count > 16 else { return }
        var targets: [Int32] = []
        for i in 0..<n where hole[i] != 0 && to?(i) ?? true { targets.append(Int32(i)) }
        guard !targets.isEmpty else { return }
        // How much fine detail the photo has around the hole (its own pixels only, spread over the hole) and at every place: a
        // blurred background next to a sharp tree got the tree's detail as swirls. Places are matched on it too, and no more of it
        // is added than the photo has nearby.
        var own = [Float](repeating: 0, count: n)
        var ownSum: Double = 0
        for q in sources { let i = Int(q); var a: Float = 0
            for c in 0..<3 { a += abs(min(grainCap, max(-grainCap, original[i * 3 + c] - lo[i * 3 + c]))) }
            own[i] = a / 3; ownSum += Double(own[i]) }
        let ownMean = Float(ownSum / Double(sources.count))
        let wide = max(8, r * 8)
        let nearby = maskedBlur1(own, isSource.map { $0 ? 1 : 0 }, w, h, radius: wide)
        var want = [Float](repeating: ownMean, count: n)
        for t in targets { let p = Int(t); if nearby.weights[p] > 1e-3 { want[p] = nearby.values[p] } }
        let at = maskedBlur1(own, isSource.map { $0 ? 1 : 0 }, w, h, radius: max(2, r * 2)).values
        var rnd = Rand(seed)
        var nnf = [Int32](repeating: -1, count: n)
        var cost = [Float](repeating: .infinity, count: n)
        let offs: [(Int, Int)] = [(-step, -step), (0, -step), (step, -step), (-step, 0), (0, 0), (step, 0), (-step, step), (0, step), (step, step)]

        lf.withUnsafeBufferPointer { F in lo.withUnsafeBufferPointer { L in
            func d(_ p: Int, _ q: Int, _ best: Float) -> Float {
                let px = p % w, py = p / w, qx = q % w, qy = q / w
                let e = at[q] - want[p]
                var s: Float = e * e * detailMatch
                for (ox, oy) in offs {
                    let ax = min(w - 1, max(0, px + ox)), ay = min(h - 1, max(0, py + oy))
                    let a = (ay * w + ax) * 3, b = ((qy + oy) * w + qx + ox) * 3
                    let d0 = F[a] - L[b], d1 = F[a + 1] - L[b + 1], d2 = F[a + 2] - L[b + 2]
                    s += d0 * d0 + d1 * d1 + d2 * d2
                    if s >= best { return s }
                }
                return s
            }
            for t in targets {
                let p = Int(t), q = Int(sources[rnd.below(sources.count)])
                nnf[p] = Int32(q); cost[p] = d(p, q, .infinity)
            }
            let maxR = max(w, h)
            for iter in 0..<5 {
                let forward = iter % 2 == 0
                let dir = forward ? 1 : -1
                for k in 0..<targets.count {
                    let p = Int(targets[forward ? k : targets.count - 1 - k])
                    let px = p % w, py = p / w
                    var best = Int(nnf[p]), bestCost = cost[p]
                    func tryq(_ q: Int) {
                        guard q >= 0, q < n, isSource[q], q != best else { return }
                        let c = d(p, q, bestCost)
                        if c < bestCost { bestCost = c; best = q }
                    }
                    // Neighbours' matches, moved along (what makes the copied detail hang together).
                    let nx = px - dir, ny = py - dir
                    if nx >= 0, nx < w { let m = Int(nnf[py * w + nx]); if m >= 0 { let mx = m % w + dir; if mx >= 0, mx < w { tryq(m + dir) } } }
                    if ny >= 0, ny < h { let m = Int(nnf[ny * w + px]); if m >= 0 { tryq(m + dir * w) } }
                    // Looking further and further closer.
                    var rad = maxR
                    let bx = best % w, by = best / w
                    while rad >= 1 {
                        let qx = min(w - 1, max(0, bx + rnd.between(-rad, rad))), qy = min(h - 1, max(0, by + rnd.between(-rad, rad)))
                        tryq(qy * w + qx)
                        rad /= 2
                    }
                    nnf[p] = Int32(best); cost[p] = bestCost
                }
            }
        } }
        // The matched places' fine detail. Grain, not pattern: each step is capped (copied in full, a branch's or a pot's edges came
        // out as a pattern of leaves in a large plain fill).
        var add = [Float](repeating: 0, count: n * 3)
        var amount = [Float](repeating: 0, count: n)
        for t in targets {
            let p = Int(t), q = Int(nnf[p])
            guard q >= 0 else { continue }
            var a: Float = 0
            for c in 0..<3 {
                let v = min(grainCap, max(-grainCap, original[q * 3 + c] - lo[q * 3 + c]))
                add[p * 3 + c] = v; a += abs(v)
            }
            amount[p] = a / 3
        }
        let found = boxBlur(amount, w, h, 1, radius: max(2, r * 2), passes: 2)
        for t in targets {
            let p = Int(t)
            var s = found[p] > want[p] && found[p] > 1e-4 ? want[p] / found[p] : 1
            if colourLimit > 0 {
                let e = at[Int(nnf[p])] - want[p]
                let rms = max(0, cost[p] - e * e * detailMatch) / 27
                s *= min(1, max(0, 2 - 2 * rms.squareRoot() / colourLimit))
            }
            for c in 0..<3 { img[p * 3 + c] += add[p * 3 + c] * s * strength }
        }
    }

    // MARK: Helpers

    /// How far each pixel is from the nearest `true` one (0 on them), in pixels (a two-pass chamfer, close to the real distance).
    public static func distance(_ set: [Bool], _ w: Int, _ h: Int) -> [Float] {
        let big: Float = 1e9, diag: Float = 1.4142
        var d = set.map { $0 ? 0 : big }
        d.withUnsafeMutableBufferPointer { D in
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x
                var v = D[i]
                if x > 0 { v = min(v, D[i - 1] + 1) }
                if y > 0 {
                    v = min(v, D[i - w] + 1)
                    if x > 0 { v = min(v, D[i - w - 1] + diag) }
                    if x < w - 1 { v = min(v, D[i - w + 1] + diag) }
                }
                D[i] = v
            } }
            for y in stride(from: h - 1, through: 0, by: -1) { for x in stride(from: w - 1, through: 0, by: -1) {
                let i = y * w + x
                var v = D[i]
                if x < w - 1 { v = min(v, D[i + 1] + 1) }
                if y < h - 1 {
                    v = min(v, D[i + w] + 1)
                    if x < w - 1 { v = min(v, D[i + w + 1] + diag) }
                    if x > 0 { v = min(v, D[i + w - 1] + diag) }
                }
                D[i] = v
            } }
        }
        return d
    }

    /// A blur that only sees the pixels with weight (the values elsewhere do not count).
    static func maskedBlur(_ v: [Float], _ weight: [Float], _ w: Int, _ h: Int, radius: Int) -> [Float] {
        maskedBlur(v, weight, w, h, radius: radius, weightOut: true).values
    }

    static func maskedBlur(_ v: [Float], _ weight: [Float], _ w: Int, _ h: Int, radius: Int, weightOut: Bool) -> (values: [Float], weights: [Float]) {
        let n = w * h
        var vw = [Float](repeating: 0, count: n * 3)
        for i in 0..<n where weight[i] != 0 { for c in 0..<3 { vw[i * 3 + c] = v[i * 3 + c] * weight[i] } }
        let bv = boxBlur(vw, w, h, 3, radius: radius, passes: 2)
        let bw = boxBlur(weight, w, h, 1, radius: radius, passes: 2)
        var out = [Float](repeating: 0, count: n * 3)
        for i in 0..<n where bw[i] > 1e-6 { for c in 0..<3 { out[i * 3 + c] = bv[i * 3 + c] / bw[i] } }
        return (out, bw)
    }

    /// `maskedBlur` for one channel.
    static func maskedBlur1(_ v: [Float], _ weight: [Float], _ w: Int, _ h: Int, radius: Int) -> (values: [Float], weights: [Float]) {
        let n = w * h
        var vw = [Float](repeating: 0, count: n)
        for i in 0..<n where weight[i] != 0 { vw[i] = v[i] * weight[i] }
        let bv = boxBlur(vw, w, h, 1, radius: radius, passes: 2)
        let bw = boxBlur(weight, w, h, 1, radius: radius, passes: 2)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n where bw[i] > 1e-6 { out[i] = bv[i] / bw[i] }
        return (out, bw)
    }

    /// A box blur (repeated: close to a Gaussian), `c` interleaved channels, the edges held.
    static func boxBlur(_ a: [Float], _ w: Int, _ h: Int, _ c: Int, radius r: Int, passes: Int) -> [Float] {
        guard r > 0 else { return a }
        var cur = a, tmp = [Float](repeating: 0, count: a.count)
        let norm = 1 / Float(2 * r + 1)
        for _ in 0..<passes {
            cur.withUnsafeBufferPointer { S in tmp.withUnsafeMutableBufferPointer { T in
                for y in 0..<h { for ch in 0..<c {
                    let row = y * w
                    var s: Float = 0
                    for k in -r...r { s += S[(row + min(w - 1, max(0, k))) * c + ch] }
                    for x in 0..<w {
                        T[(row + x) * c + ch] = s * norm
                        s += S[(row + min(w - 1, x + r + 1)) * c + ch] - S[(row + max(0, x - r)) * c + ch]
                    }
                } }
            } }
            tmp.withUnsafeBufferPointer { S in cur.withUnsafeMutableBufferPointer { T in
                for x in 0..<w { for ch in 0..<c {
                    var s: Float = 0
                    for k in -r...r { s += S[(min(h - 1, max(0, k)) * w + x) * c + ch] }
                    for y in 0..<h {
                        T[(y * w + x) * c + ch] = s * norm
                        s += S[(min(h - 1, y + r + 1) * w + x) * c + ch] - S[(max(0, y - r) * w + x) * c + ch]
                    }
                } }
            } }
        }
        return cur
    }
}
