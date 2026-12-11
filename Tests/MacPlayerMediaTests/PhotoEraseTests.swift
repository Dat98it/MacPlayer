import CoreGraphics
import Foundation
import ImageIO
import Testing
import MacPlayerCore
@testable import MacPlayerMedia

/// Removing things from photos (0.24.0), with the LaMa model when it is present (fetched by Scripts/fetch_inpaint_model.sh).
@Suite(.serialized) struct PhotoEraseTests {
    /// A 900 × 600 picture: a smooth blue-to-green background with a red square at (400, 250), 100 px.
    private func picture() -> CGImage {
        let w = 900, h = 600
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            let red = x >= 400 && x < 500 && y >= 250 && y < 350
            p[i] = red ? 230 : 40; p[i + 1] = red ? 20 : UInt8(60 + x * 120 / w); p[i + 2] = red ? 20 : UInt8(200 - y * 80 / h); p[i + 3] = 255
        } }
        return ctx.makeImage()!
    }

    private func bytes(_ cg: CGImage) -> [UInt8] {
        let w = cg.width, h = cg.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Array(UnsafeBufferPointer(start: ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4), count: w * h * 4))
    }

    /// A stroke covering the square with a little to spare (fractions of 900 × 600; radius of the shorter side).
    private let step = EraseStep(strokes: [EraseStroke(points: [EraseDot(x: 0.47, y: 0.5), EraseDot(x: 0.53, y: 0.5)], radius: 0.1)])

    @Test func groupsFarApartAreFilledApartAndNearOnesTogether() {
        var m = [UInt8](repeating: 0, count: 2000 * 1000)
        for y in 100..<150 { for x in 100..<160 { m[y * 2000 + x] = 1 } }
        for y in 800..<860 { for x in 1800..<1900 { m[y * 2000 + x] = 1 } }
        #expect(LaMaInpainter.crops(mask: m, width: 2000, height: 1000).count == 2, "a watermark in one corner, a person in the other")
        for y in 100..<150 { for x in 175..<200 { m[y * 2000 + x] = 1 } }
        #expect(LaMaInpainter.crops(mask: m, width: 2000, height: 1000).count == 2, "two strokes over one thing are one group")
        for c in LaMaInpainter.crops(mask: m, width: 2000, height: 1000) {
            #expect(c.x >= 0 && c.y >= 0 && c.x + c.width <= 2000 && c.y + c.height <= 1000, "inside the photo: \(c)")
        }
    }

    @Test func theRedSquareGoesAndNothingFarFromItChanges() throws {
        guard LaMaInpainter.isAvailable else { print("LaMa model not fetched: skipped"); return }
        let src = picture()
        let out = PhotoErase.apply([step], to: src)
        #expect(out.width == src.width && out.height == src.height)
        let a = bytes(src), b = bytes(out)
        // Inside the square: no longer red (the background there is blue-green).
        var red = 0
        for y in 260..<340 { for x in 410..<490 { let i = (y * 900 + x) * 4; if b[i] > 150 && b[i + 1] < 90 { red += 1 } } }
        #expect(red < 80, "\(red) of 6400 pixels still red")
        // Far from the painted area: exactly the same pixels.
        var changed = 0
        for y in 0..<600 { for x in 0..<900 where x < 300 || x > 600 || y < 150 || y > 450 {
            let i = (y * 900 + x) * 4; if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] { changed += 1 } } }
        #expect(changed == 0, "\(changed) pixels away from the stroke changed")
    }

    @Test func theSavedPhotoIsThePreviewsPicturesAndTheOriginalIsUntouched() throws {
        guard LaMaInpainter.isAvailable else { print("LaMa model not fetched: skipped"); return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("erase-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("photo.png")
        var o = PhotoExportOptions(); o.format = .png
        try ImageWriter.write(picture(), to: photo, photo: o)
        let before = try Data(contentsOf: photo)
        var look = VideoLook(); look.erase = [step]
        let saved = dir.appendingPathComponent("saved.png")
        try PhotoExporter.export(source: photo, look: look, overlays: [], options: o, to: saved)
        #expect(try Data(contentsOf: photo) == before, "the photo file is not changed")
        // The preview uses the same finished picture.
        let preview = try PhotoErase.cleaned(source: photo, steps: [step])
        let src = CGImageSourceCreateWithURL(saved as CFURL, nil)!, file = CGImageSourceCreateImageAtIndex(src, 0, nil)!
        let p = bytes(preview), f = bytes(file)
        var diff = 0
        for i in stride(from: 0, to: p.count, by: 4) where abs(Int(p[i]) - Int(f[i])) > 2 || abs(Int(p[i + 1]) - Int(f[i + 1])) > 2 { diff += 1 }
        #expect(diff == 0, "\(diff) pixels differ between the preview's picture and the saved one")
    }
    @Test func theSameStepsAlwaysNameTheSameFinishedPicture() {
        let steps = EraseStep.parse("p:0.8,0.6;0.7,0.5,-|kp:0.5,0.6|k:0.1,0.1;0.2,0.2@0.01|0.3,0.3@0.02&0.9,0.9@0.01")
        let keys = Set((0..<50).map { _ in PhotoErase.cacheKey(path: "/p.jpg", size: 1, modified: Date(timeIntervalSince1970: 5), steps: steps) })
        #expect(keys.count == 1, "preview and save must find the same finished picture: \(keys.count) different keys")
        #expect(Set((0..<50).map { _ in PhotoErase.stepKey("k", steps[...]) }).count == 1)
        // A finished picture is named with how it was filled: after an update, the same marks are filled anew.
        #expect(keys.first!.hasPrefix(PhotoErase.method + "|"))
    }

    @Test func whatIsMarkedToKeepNeverChanges() throws {
        guard LaMaInpainter.isAvailable else { print("LaMa model not fetched: skipped"); return }
        let src = picture()
        // Keep the left half of the red square; the stroke covers all of it.
        var keepStep = step
        keepStep.keepStrokes = [EraseStroke(points: [EraseDot(x: 0.46, y: 0.5)], radius: 0.07)]
        let out = PhotoErase.apply([keepStep], to: src)
        let a = bytes(src), b = bytes(out)
        let (_, keep) = try PhotoErase.masks(keepStep, on: src, key: "t")
        var changed = 0
        for i in 0..<(900 * 600) where keep![i] != 0 { if a[i * 4] != b[i * 4] || a[i * 4 + 1] != b[i * 4 + 1] || a[i * 4 + 2] != b[i * 4 + 2] { changed += 1 } }
        #expect(changed == 0, "\(changed) kept pixels changed")
        // The part not kept is filled (the kept half of the square stays and is context for it).
        var filled = 0
        for y in 260..<340 { for x in 480..<520 { let i = (y * 900 + x) * 4; if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] { filled += 1 } } }
        #expect(filled > 2000, "\(filled) pixels filled right of the kept part")
    }
}

/// Picking a thing by clicking on it (0.24.1), with SAM 2.1 when it is present (fetched by Scripts/fetch_sam_model.sh).
@Suite(.serialized) struct ObjectSelectorTests {
    @Test func aClickOnADiscSelectsTheDiscAndNotTheBackground() throws {
        guard ObjectSelector.isAvailable else { print("SAM model not fetched: skipped"); return }
        let w = 800, h = 600
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.55, green: 0.6, blue: 0.65, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1)); ctx.fillEllipse(in: CGRect(x: 450, y: 200, width: 200, height: 200))
        let cg = ctx.makeImage()!
        try ObjectSelector.shared.prepare(cg, key: "disc-test")
        // The disc's centre (550, 300) in fractions from the top-left.
        let m = try ObjectSelector.shared.mask(points: [.init(x: 550.0 / 800, y: 300.0 / 600, on: true)], width: w, height: h)
        var inDisc = 0, total = 0, outside = 0
        for y in 0..<h { for x in 0..<w {
            let d = ((Double(x) - 550) * (Double(x) - 550) + (Double(y) - 300) * (Double(y) - 300)).squareRoot()
            if d < 90 { total += 1; if m[y * w + x] != 0 { inDisc += 1 } }
            if d > 115 && m[y * w + x] != 0 { outside += 1 }
        } }
        #expect(Double(inDisc) / Double(total) > 0.95, "\(inDisc) of \(total) disc pixels")
        #expect(outside < 2000, "\(outside) background pixels selected")
    }
}
