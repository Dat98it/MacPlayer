import Foundation
import Testing
@testable import MacPlayerCore

struct EraseTests {
    @Test func aStrokeBecomesASolidBandOfItsWidth() {
        // A horizontal stroke across the middle of a 200 × 100 picture, radius 10 % of the shorter side (10 px).
        let s = EraseStroke(points: [EraseDot(x: 0.2, y: 0.5), EraseDot(x: 0.8, y: 0.5)], radius: 0.1)
        let m = EraseMask.rasterize([s], width: 200, height: 100)
        #expect(m[50 * 200 + 100] == 1, "on the line")
        #expect(m[42 * 200 + 100] == 1 && m[58 * 200 + 100] == 1, "within the radius")
        #expect(m[35 * 200 + 100] == 0 && m[65 * 200 + 100] == 0, "beyond it")
        #expect(m[50 * 200 + 25] == 0 && m[50 * 200 + 175] == 0, "the band ends with the stroke (a round end)")
        let grown = EraseMask.rasterize([s], width: 200, height: 100, grow: 5)
        #expect(grown[36 * 200 + 100] == 1, "grown by 5 px")
        let b = EraseMask.bounds(m, width: 200, height: 100)
        #expect(b.map { abs($0.x - 30) <= 1 && abs($0.width - 140) <= 2 && abs($0.y - 40) <= 1 } == true, "\(String(describing: b))")
        #expect(EraseMask.bounds([UInt8](repeating: 0, count: 10), width: 5, height: 2) == nil)
    }

    @Test func aDotIsADiscAndStrokesKeepTheirMeaningAtAnySize() {
        let dot = EraseStroke(points: [EraseDot(x: 0.5, y: 0.5)], radius: 0.05)
        let small = EraseMask.rasterize([dot], width: 100, height: 100), big = EraseMask.rasterize([dot], width: 400, height: 400)
        let a = small.filter { $0 != 0 }.count, b = big.filter { $0 != 0 }.count
        #expect(abs(Double(b) / Double(a) - 16) < 1.5, "four times the size, sixteen times the area: \(a) \(b)")
    }

    @Test func oldProjectsOpenWithoutRemovalsAndRemovalsAreKept() throws {
        let old = #"{"crop":{"x":0,"y":0,"width":1,"height":1},"rotation":0}"#
        let look = try JSONDecoder().decode(VideoLook.self, from: Data(old.utf8))
        #expect(look.erase == nil && !look.changesPicture)
        var edited = look
        edited.erase = [EraseStep(strokes: [EraseStroke(points: [EraseDot(x: 0.1, y: 0.2), EraseDot(x: 0.3, y: 0.4)], radius: 0.02)])]
        #expect(edited.changesPicture, "a removal changes the picture")
        let back = try JSONDecoder().decode(VideoLook.self, from: JSONEncoder().encode(edited))
        #expect(back.erase == edited.erase)
    }

    @Test func theFallbackFillTouchesOnlyTheHoleAndContinuesTheSurroundings() {
        // Vertical stripes 8 px wide; a 20 × 20 hole in the middle.
        let w = 120, h = 90
        var img = RGBImage(width: w, height: h)
        for y in 0..<h { for x in 0..<w { let v: Float = (x / 8) % 2 == 0 ? 40 : 200; for c in 0..<3 { img.pixels[(y * w + x) * 3 + c] = v } } }
        let truth = img
        var mask = [UInt8](repeating: 0, count: w * h)
        for y in 35..<55 { for x in 50..<70 { mask[y * w + x] = 1; for c in 0..<3 { img.pixels[(y * w + x) * 3 + c] = 255 } } }
        let out = Inpainter.fill(img, mask: mask)
        var outsideSame = true, err: Float = 0, n: Float = 0
        for i in 0..<(w * h) {
            let x = i % w, y = i / w
            let far = x < 48 || x > 71 || y < 33 || y > 56          // the soft seam is one pixel wide
            if far, (0..<3).contains(where: { out.pixels[i * 3 + $0] != img.pixels[i * 3 + $0] }) { outsideSame = false }
            if mask[i] != 0 { err += abs(out.pixels[i * 3] - truth.pixels[i * 3]); n += 1 }
        }
        #expect(outsideSame, "nothing outside the hole changes")
        // The hole held white (255); the stripes average 120. Filled from the stripes it is far closer to them than white was.
        #expect(err / n < 60, "mean error \(err / n) per pixel")
    }
    // MARK: 0.24.1: picking, keeping, finishing

    @Test func aStrokesOnlyStepIsWrittenAsBeforeAndPicksRoundTrip() throws {
        let old = EraseStep(strokes: [EraseStroke(points: [EraseDot(x: 0.1, y: 0.2)], radius: 0.02)])
        let json = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(!json.contains("picks") && !json.contains("keepStrokes"), "0.24.0 projects and finished pictures keep their keys: \(json)")
        let fromOld = try JSONDecoder().decode(EraseStep.self, from: Data(#"{"strokes":[{"points":[{"x":0.5,"y":0.5}],"radius":0.1}]}"#.utf8))
        #expect(fromOld.picks.isEmpty && fromOld.keepStrokes.isEmpty && fromOld.strokes.count == 1)
        let parsed = EraseStep.parse("p:0.8,0.6;0.7,0.5,-|kp:0.5,0.6|k:0.1,0.1;0.2,0.2@0.01|0.3,0.3@0.02&0.9,0.9@0.01")
        #expect(parsed.count == 2)
        #expect(parsed[0].picks == [ErasePick(clicks: [EraseClick(x: 0.8, y: 0.6), EraseClick(x: 0.7, y: 0.5, on: false)]), ErasePick(clicks: [EraseClick(x: 0.5, y: 0.6)], keep: true)])
        #expect(parsed[0].keepStrokes.count == 1 && parsed[0].strokes.count == 1 && parsed[1].strokes.count == 1)
        #expect(try JSONDecoder().decode(EraseStep.self, from: JSONEncoder().encode(parsed[0])) == parsed[0])
        #expect(EraseStep(strokes: [], picks: [ErasePick(clicks: [EraseClick(x: 0.5, y: 0.5)], keep: true)]).isEmpty, "only things to keep: nothing to remove")
    }

    @Test func dilationReachesExactlyThatFar() {
        var m = [UInt8](repeating: 0, count: 21 * 21)
        m[10 * 21 + 10] = 1
        let d = EraseMask.dilate(m, width: 21, height: 21, by: 3)
        #expect(d.filter { $0 != 0 }.count == 49)
        #expect(d[7 * 21 + 7] == 1 && d[6 * 21 + 10] == 0)
    }

    @Test func aSmallGapEnclosedByTheMaskIsFilledAndALargeOneOrOneAtTheEdgeIsNot() {
        let w = 60, h = 40
        var m = [UInt8](repeating: 0, count: w * h)
        for y in 5..<35 { for x in 5..<55 { m[y * w + x] = 1 } }
        for y in 10..<13 { for x in 10..<13 { m[y * w + x] = 0 } }      // 9 px sliver inside
        for y in 15..<30 { for x in 30..<50 { m[y * w + x] = 0 } }      // 300 px lake inside
        for y in 0..<20 { m[y * w + 20] = 0 }                           // a cut reaching the edge
        let f = EraseMask.fillingSmallHoles(m, width: w, height: h, maxArea: 50)
        #expect(f[11 * w + 11] == 1, "the sliver is filled")
        #expect(f[20 * w + 40] == 0, "a big unmarked part stays")
        #expect(f[10 * w + 20] == 0 && f[0] == 0, "what reaches the edge stays")
        #expect(zip(m, f).allSatisfy { $0 <= $1 }, "nothing marked is unmarked")
    }

    /// A flat grey photo with fine noise; the network's fill is the right shade +25 and smooth.
    private func noisyFlat(_ w: Int, _ h: Int) -> [Float] {
        var r = SplitMix(7)
        return (0..<(w * h * 3)).map { _ in 120 + Float(r.next() % 21) - 10 }
    }

    @Test func theFinishKeepsTheFillsShadeAddsGrainAndChangesOnlyTheHoleLessWhatIsKept() {
        let w = 160, h = 120
        let original = noisyFlat(w, h)
        var hole = [UInt8](repeating: 0, count: w * h), keep = [UInt8](repeating: 0, count: w * h)
        for y in 40..<80 { for x in 50..<110 { hole[y * w + x] = 1 } }
        for y in 40..<80 { for x in 50..<60 { keep[y * w + x] = 1 } }
        let fill = [Float](repeating: 145, count: w * h * 3)
        let out = FillFinish.finish(fill: fill, original: original, hole: hole, keep: keep, width: w, height: h, upscale: 2)
        var outside = 0, kept = 0, sum: Float = 0, sq: Float = 0, n: Float = 0
        for i in 0..<(w * h) {
            let changed = (0..<3).contains { out[i * 3 + $0] != original[i * 3 + $0] }
            if hole[i] == 0 && changed { outside += 1 }
            if keep[i] != 0 && changed { kept += 1 }
            let x = i % w, y = i / w
            if x >= 70 && x < 100 && y >= 50 && y < 70 { sum += out[i * 3]; sq += out[i * 3] * out[i * 3]; n += 1 }
        }
        #expect(outside == 0 && kept == 0, "outside \(outside), kept \(kept) pixels changed")
        let mean = sum / n, sd = (sq / n - mean * mean).squareRoot()
        #expect(abs(mean - 145) < 4, "the fill's shade is kept (no colour match: it tinted fills next to a kept sleeve): \(mean)")
        #expect(sd > 2, "the photo's grain is there, not a flat patch: sd \(sd)")
    }

    /// Where the hole covered part of something kept (a hand on a knitted sleeve), the kept thing's texture is carried into the
    /// fill next to it, and nothing kept changes.
    @Test func aHoleInsideAKeptTextureGetsThatTexture() {
        let w = 200, h = 160
        var original = [Float](repeating: 0, count: w * h * 3)
        var keep = [UInt8](repeating: 0, count: w * h), hole = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            let knit: Float = (x / 10 + y / 10) % 2 == 0 ? 150 : 110      // a coarse check, like a knit seen close up
            for c in 0..<3 { original[i * 3 + c] = x < 140 ? knit : 60 }
            if x < 140 { keep[i] = 1 }
            if x >= 70 && x < 110 && y >= 60 && y < 100 { hole[i] = 1; keep[i] = 0 }
        } }
        let fill = [Float](repeating: 130, count: w * h * 3)
        let out = FillFinish.finish(fill: fill, original: original, hole: hole, keep: keep, width: w, height: h, upscale: 5)
        var sum: Float = 0, sq: Float = 0, n: Float = 0, kept = 0
        for i in 0..<(w * h) {
            if keep[i] != 0 && (0..<3).contains(where: { out[i * 3 + $0] != original[i * 3 + $0] }) { kept += 1 }
            let x = i % w, y = i / w
            if x >= 78 && x < 102 && y >= 68 && y < 92 { sum += out[i * 3]; sq += out[i * 3] * out[i * 3]; n += 1 }
        }
        let mean = sum / n, sd = max(0, sq / n - mean * mean).squareRoot()
        #expect(kept == 0, "\(kept) kept pixels changed")
        #expect(sd > 4, "the knit goes on into the fill: sd \(sd)")
    }

    /// Inside a kept thing the fill takes the thing's colour (the network guessed a covered part of a sleeve brighter), but a
    /// fill of another hue there (a chair seen between an arm and a body) stays as it was filled.
    @Test func aFillInsideAKeptThingTakesItsColourOnlyWhenOfItsHue() {
        let w = 160, h = 120
        var original = [Float](repeating: 0, count: w * h * 3)
        var keep = [UInt8](repeating: 0, count: w * h), hole = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { original[i * 3] = 120; original[i * 3 + 1] = 25; original[i * 3 + 2] = 30; keep[i] = 1 }
        for y in 40..<80 { for x in 30..<70 { hole[y * w + x] = 1; keep[y * w + x] = 0 } }
        for y in 40..<80 { for x in 100..<140 { hole[y * w + x] = 1; keep[y * w + x] = 0 } }
        var fill = original
        for y in 40..<80 { for x in 30..<70 { let i = (y * w + x) * 3; fill[i] = 200; fill[i + 1] = 40; fill[i + 2] = 50 } }     // brighter red
        for y in 40..<80 { for x in 100..<140 { let i = (y * w + x) * 3; fill[i] = 110; fill[i + 1] = 100; fill[i + 2] = 90 } }  // grey-brown
        let out = FillFinish.finish(fill: fill, original: original, hole: hole, keep: keep, inside: hole, width: w, height: h, upscale: 2)
        let red = out[(60 * w + 50) * 3], grey = out[(60 * w + 120) * 3 + 1]
        #expect(abs(red - 120) < 12, "the covered part of the sleeve has the sleeve's red: \(red)")
        #expect(abs(grey - 100) < 3, "another thing seen there keeps its colour: \(grey)")
    }

    /// A hole in a smooth part of the photo gets no more grain than is around it, however much there is elsewhere (a blurred
    /// background next to a sharp tree got the tree's detail as swirls).
    @Test func aHoleInASmoothPartGetsNoMoreGrainThanIsAroundIt() {
        let w = 200, h = 120
        var original = noisyFlat(w, h)
        for y in 0..<h { for x in 90..<w { for c in 0..<3 { original[(y * w + x) * 3 + c] = 120 } } }
        var hole = [UInt8](repeating: 0, count: w * h)
        for y in 40..<80 { for x in 140..<175 { hole[y * w + x] = 1 } }
        let fill = [Float](repeating: 120, count: w * h * 3)
        let out = FillFinish.finish(fill: fill, original: original, hole: hole, keep: nil, width: w, height: h, upscale: 2)
        var sum: Float = 0, sq: Float = 0, n: Float = 0
        for y in 45..<75 { for x in 145..<170 { let v = out[(y * w + x) * 3]; sum += v; sq += v * v; n += 1 } }
        let mean = sum / n, sd = max(0, sq / n - mean * mean).squareRoot()
        #expect(sd < 1.5, "smooth stays smooth: sd \(sd)")
    }

    @Test func blotchesTheNetworkPaintedOverASmoothBackgroundAreCalmedAndItsShadeKept() {
        // A smooth grey background; the fill has the right shade but coarse blotches of brightness and colour (8-px squares).
        let w = 240, h = 160
        let original = [Float](repeating: 120, count: w * h * 3)
        var hole = [UInt8](repeating: 0, count: w * h)
        for y in 40..<120 { for x in 80..<160 { hole[y * w + x] = 1 } }
        var fill = original
        var r = SplitMix(3)
        for by in stride(from: 0, to: h, by: 8) { for bx in stride(from: 0, to: w, by: 8) {
            let l = Float(r.next() % 41) - 20, c = Float(r.next() % 31) - 15
            for y in by..<min(h, by + 8) { for x in bx..<min(w, bx + 8) {
                let i = (y * w + x) * 3; fill[i] += l + c; fill[i + 1] += l - c; fill[i + 2] += l
            } }
        } }
        func spread(_ img: [Float], _ ch: Int) -> (mean: Float, sd: Float) {
            var sum: Float = 0, sq: Float = 0, n: Float = 0
            for y in 50..<110 { for x in 90..<150 { let v = img[(y * w + x) * 3 + ch]; sum += v; sq += v * v; n += 1 } }
            let m = sum / n; return (m, max(0, sq / n - m * m).squareRoot())
        }
        let before = spread(fill, 0), after = FillFinish.finish(fill: fill, original: original, hole: hole, keep: nil, width: w, height: h, upscale: 2)
        let a = spread(after, 0), g = spread(after, 1)
        #expect(a.sd < before.sd * 0.4, "blotches calmed: sd \(before.sd) → \(a.sd)")
        #expect(abs(a.mean - 120) < 4 && abs(g.mean - 120) < 4, "shade kept: \(a.mean), \(g.mean)")
    }
}

private struct SplitMix {
    var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func next() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
}
