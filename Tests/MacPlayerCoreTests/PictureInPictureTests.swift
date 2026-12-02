import Testing
@testable import MacPlayerCore

struct PictureInPictureTests {
    let screen = PiPRect(x: 0, y: 0, width: 1440, height: 875)   // a laptop's visible screen, under the menu bar

    @Test func eachSiteHasItsOwnPlaceAndFilesShareOne() {
        #expect(PiPLayout.key(linkHost: "www.YouTube.com") == "site:youtube.com")
        #expect(PiPLayout.key(linkHost: "youtube.com") == "site:youtube.com")
        #expect(PiPLayout.key(linkHost: "cdn.example.org") == "site:cdn.example.org")
        #expect(PiPLayout.key(linkHost: nil) == "files" && PiPLayout.key(linkHost: "  ") == "files")
    }

    @Test func theWindowKeepsThePicturesShapeAndAUsefulSize() {
        let first = PiPLayout.size(width: PiPLayout.defaultWidth(screen: screen), aspect: 16.0 / 9, screen: screen)
        #expect(first.width == 360 && first.height == 203, "a quarter of the screen: \(first)")
        let tiny = PiPLayout.size(width: 50, aspect: 16.0 / 9, screen: screen)
        #expect(tiny.width == PiPLayout.minimumWidth)
        let huge = PiPLayout.size(width: 5000, aspect: 16.0 / 9, screen: screen)
        #expect(huge.width <= 1440 * 0.6 && huge.height <= 875 * 0.6 + 1, "never more than 60 % of the screen: \(huge)")
        // A phone video (9:16) is limited by the screen's height, not its width.
        let tall = PiPLayout.size(width: 600, aspect: 9.0 / 16, screen: screen)
        #expect(tall.height <= 875 * 0.6 + 1 && abs(tall.width / tall.height - 9.0 / 16) < 0.01, "\(tall)")
        // A shape not known yet: 16:9.
        #expect(PiPLayout.size(width: 400, aspect: 0, screen: screen).height == 225)
    }

    @Test func theWindowSitsInItsCornerAndGoesToTheNearestOneWhenLetGo() {
        let f = PiPLayout.frame(width: 360, height: 203, corner: .bottomRight, in: screen)
        #expect(f == PiPRect(x: 1440 - 16 - 360, y: 16, width: 360, height: 203))
        let t = PiPLayout.frame(width: 360, height: 203, corner: .topLeft, in: PiPRect(x: 1440, y: 25, width: 1920, height: 1055))
        #expect(t.x == 1456 && t.y == 25 + 1055 - 16 - 203, "a second screen to the right: \(t)")
        #expect(PiPLayout.nearestCorner(of: PiPRect(x: 900, y: 600, width: 360, height: 203), in: screen) == .topRight)
        #expect(PiPLayout.nearestCorner(of: PiPRect(x: 100, y: 100, width: 360, height: 203), in: screen) == .bottomLeft)
        #expect(PiPLayout.nearestCorner(of: PiPRect(x: 200, y: 500, width: 360, height: 203), in: screen) == .topLeft)
        #expect(PiPLayout.nearestCorner(of: PiPRect(x: 1000, y: 50, width: 360, height: 203), in: screen) == .bottomRight)
    }

    @Test func itOpensByItselfOnlyForAPlayingPictureAndGoesBackOnlyIfItCameByItself() {
        #expect(PiPAuto.opens(enabled: true, playing: true, hasPicture: true, alreadyOpen: false))
        #expect(!PiPAuto.opens(enabled: false, playing: true, hasPicture: true, alreadyOpen: false), "turned off in Settings")
        #expect(!PiPAuto.opens(enabled: true, playing: false, hasPicture: true, alreadyOpen: false), "paused")
        #expect(!PiPAuto.opens(enabled: true, playing: true, hasPicture: false, alreadyOpen: false), "a song or a photo")
        #expect(!PiPAuto.opens(enabled: true, playing: true, hasPicture: true, alreadyOpen: true))
        #expect(PiPAuto.closesOnReturn(openedAutomatically: true) && !PiPAuto.closesOnReturn(openedAutomatically: false))
    }

    @Test func placesAreRememberedPerSourceAndTheSettingDefaultsToOn() {
        final class Dict: PreferenceStoring {
            var d: [String: Any] = [:]
            func object(forKey key: String) -> Any? { d[key] }
            func set(_ value: Any?, forKey key: String) { d[key] = value }
        }
        let p = AppPreferences(store: Dict())
        #expect(p.pipAutomatic)
        #expect(p.pipPlacement(for: "files") == nil)
        p.setPipPlacement(PiPPlacement(width: 480.4, corner: .topLeft), for: "site:youtube.com")
        p.setPipPlacement(PiPPlacement(width: 320, corner: .bottomRight), for: "files")
        #expect(p.pipPlacement(for: "site:youtube.com") == PiPPlacement(width: 480, corner: .topLeft))
        #expect(p.pipPlacement(for: "files") == PiPPlacement(width: 320, corner: .bottomRight))
        for i in 0..<70 { p.setPipPlacement(PiPPlacement(width: 300, corner: .topRight), for: "site:s\(i).com") }
        #expect(((p.store.object(forKey: "pipPlacements") as? [String: String])?.count ?? 0) <= 51, "the list stays small")
        #expect(p.pipPlacement(for: "site:s69.com") != nil, "the newest is kept")
        p.pipAutomatic = false
        #expect(!p.pipAutomatic)
    }
}
