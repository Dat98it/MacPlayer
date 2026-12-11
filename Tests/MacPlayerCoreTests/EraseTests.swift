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
}
