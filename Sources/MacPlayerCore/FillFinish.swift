import Foundation

/// What is done to a filled area after the network has filled it (0.25.0; 0.25.1), so that nobody can tell anything was there:
///
/// 1. Grain. The network works at 800 pixels; a large area enlarged back is smoother than the photo's own noise. For every pixel
///    of the hole the place of the photo whose coarse look and amount of fine detail match the fill there best is found
///    (PatchMatch, Barnes et al.), and that place's fine detail is added: capped per step (`grainCap`), no wider than
///    `detailMaxRadius`, and no more of it than the photo has around the hole. Copied in full or from too wide a band it pasted
///    leaf patterns into plain fills and swirls into blurred backgrounds.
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

    /// How much a place's amount of fine detail counts in matching, against its coarse colour.
    nonisolated(unsafe) public static var detailMatch = Float(ProcessInfo.processInfo.environment["MACPLAYER_DETAIL_MATCH"] ?? "") ?? 108

    /// How wide the ramp at the hole's rim is, as a multiple of the enlargement (the network's edge is that much softer).
    nonisolated(unsafe) public static var rampWidth = Double(ProcessInfo.processInfo.environment["MACPLAYER_RAMP"] ?? "") ?? 2.0

    public static func finish(fill: [Float], original: [Float], hole: [UInt8], keep: [UInt8]?, width w: Int, height h: Int,
                              upscale: Double, seed: UInt64 = 0x5EED) -> [Float] {
        let n = w * h
        precondition(fill.count == n * 3 && original.count == n * 3 && hole.count == n)
        var known = [Float](repeating: 0, count: n)
        var anyHole = false
        for i in 0..<n { if hole[i] == 0 { known[i] = 1 } else { anyHole = true } }
        guard anyHole else { return original }
        let distIn = distance(hole.map { $0 == 0 }, w, h)     // inside the hole: how far from the photo
        let distOut = distance(hole.map { $0 != 0 }, w, h)    // outside: how far from the hole

        var out = fill
        // 1. Grain from the photo itself.
        let r = max(1, min(detailMaxRadius, Int((upscale * detailBand).rounded())))
        let strength = Float(min(1, max(0.45, (upscale - 0.6) / 1.4)) * detailStrength)
        if strength > 0 { addDetail(&out, original: original, hole: hole, distOut: distOut, width: w, height: h, radius: r, strength: strength, seed: seed) }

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

    // MARK: Detail

    static func addDetail(_ img: inout [Float], original: [Float], hole: [UInt8], distOut: [Float], width w: Int, height h: Int,
                          radius r: Int, strength: Float, seed: UInt64) {
        let n = w * h
        var known = [Float](repeating: 0, count: n)
        for i in 0..<n where hole[i] == 0 { known[i] = 1 }
        // The photo's coarse look and fine detail (from photo pixels only); the fill's coarse look.
        let lo = maskedBlur(original, known, w, h, radius: r)
        let lf = boxBlur(img, w, h, 3, radius: r, passes: 2)
        // Patches a little larger than the detail: 3 × 3 samples, `step` apart.
        let step = max(2, r * 2)
        let margin = step + 1
        var sources: [Int32] = []
        var isSource = [Bool](repeating: false, count: n)
        for y in margin..<max(margin, h - margin) {
            for x in margin..<max(margin, w - margin) {
                let i = y * w + x
                if hole[i] == 0 && distOut[i] > Float(margin + r) { isSource[i] = true; sources.append(Int32(i)) }
            }
        }
        guard sources.count > 16 else { return }
        var targets: [Int32] = []
        for i in 0..<n where hole[i] != 0 { targets.append(Int32(i)) }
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
            let s = found[p] > want[p] && found[p] > 1e-4 ? want[p] / found[p] : 1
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
