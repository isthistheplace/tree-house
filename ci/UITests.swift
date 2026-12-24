import XCTest
final class UITests: XCTestCase {
    let app = XCUIApplication()
    func shot(_ n: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    override func setUp() { continueAfterFailure = true }
    func launch() { app.launchEnvironment["TREEHOUSE_DATA"] = "/tmp/thdata"; app.launch() }
    func value(_ s: String) -> String { app.sliders[s].firstMatch.value as? String ?? "?" }

    /// Scrolls the row of panel names until one is on screen, then taps it.
    func panel(_ n: String) {
        let b = app.buttons[n].firstMatch; XCTAssertTrue(b.waitForExistence(timeout: 5), n); guard b.exists else { return }
        let w = app.frame.width
        for _ in 0..<6 {
            let f = b.frame; if f.minX >= 0, f.maxX <= w { break }
            let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: w / 2, dy: f.midY))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: f.minX < 0 ? 130 : -130, dy: 0))); sleep(1)
        }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: b.frame.midX, dy: b.frame.midY)).tap()
    }

    func testEditing() {
        launch(); sleep(2); shot("01 library")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'test.jpg'")).firstMatch.tap()
        XCTAssertTrue(app.sliders["Exposure"].waitForExistence(timeout: 20)); sleep(3); shot("02 light")
        let s = app.sliders["Exposure"].firstMatch, before = value("Exposure")
        let mid = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        mid.press(forDuration: 0.05, thenDragTo: mid.withOffset(CGVector(dx: 60, dy: 0))); sleep(2); shot("03 exposure dragged")
        print("EXPOSURE", before, value("Exposure")); XCTAssertNotEqual(before, value("Exposure"))
        let v = value("Contrast"), c = app.sliders["Contrast"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: -80))); sleep(1); shot("04 scrolled")
        print("CONTRAST", v, value("Contrast")); XCTAssertEqual(v, value("Contrast"))
        for n in ["White balance", "Color", "Color wheels", "Tone curve", "Effects", "Color mixer", "Detail", "Histogram"] {
            panel(n); sleep(1); shot("05 " + n)
        }
        let photo = app.images["Photo"].firstMatch
        photo.doubleTap(); sleep(1); shot("06 zoomed"); photo.pinch(withScale: 0.3, velocity: -1); sleep(1); shot("07a pinched"); sleep(6); shot("07b pinched later")
        app.buttons["Crop"].firstMatch.tap(); sleep(2); shot("08 crop")
        app.buttons["Masks"].firstMatch.tap(); sleep(1); shot("09 masks")
        app.buttons["Radial gradient"].firstMatch.tap(); sleep(2); shot("10a radial 2s"); sleep(10); shot("10b radial 12s")
        let me = app.sliders["Exposure"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        me.press(forDuration: 0.05, thenDragTo: me.withOffset(CGVector(dx: -80, dy: 0))); sleep(8); shot("10c radial darker")
        panel("Add a mask"); app.buttons["Brush"].firstMatch.tap(); sleep(1)
        let p = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.4)); p.press(forDuration: 0.05, thenDragTo: p.withOffset(CGVector(dx: 90, dy: 40))); sleep(2); shot("11a brush 2s"); sleep(10); shot("11b brush 12s")
        app.buttons["Blur"].firstMatch.tap(); sleep(1); app.buttons["Tilt-shift"].firstMatch.tap(); sleep(2); shot("12 blur")
        app.buttons["More"].firstMatch.tap(); sleep(1); shot("13 menu"); app.buttons["Presets…"].firstMatch.tap(); sleep(1)
        app.buttons["Save these edits as a preset"].firstMatch.tap(); sleep(2); shot("14 save preset")
        app.textFields.firstMatch.tap(); app.typeText("Look"); app.buttons["Save"].firstMatch.tap(); sleep(2)
        app.buttons["Export"].firstMatch.tap(); sleep(3); shot("15 export")
        app.buttons["Save to Photos"].firstMatch.tap(); sleep(3)
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard"); shot("16 permission")
        if sb.buttons["Allow"].waitForExistence(timeout: 60) { sb.buttons["Allow"].tap() }
        XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 20)); shot("17 saved")
        app.buttons["Export"].firstMatch.tap(); sleep(2); app.buttons["Share"].firstMatch.tap(); sleep(6); shot("18a share"); sleep(15); shot("18b share later"); print("Test Case state", app.state.rawValue)
        app.terminate(); launch(); sleep(2)
        shot("19 relaunched"); XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Edited'")).firstMatch.exists)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'test.jpg'")).firstMatch.tap(); sleep(4)
        XCTAssertNotEqual(before, value("Exposure")); shot("20 edits kept")
        app.buttons["Back to all photos"].firstMatch.tap(); sleep(2); shot("21 back")
    }
    func testPicker() {
        app.launch(); sleep(2); shot("30 empty"); app.buttons["Choose from Photos"].tap(); sleep(6); shot("31 picker")
        // The picker lists its photos before they can be tapped, so wait for the loading screen to go, then tap by position.
        let i = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        XCTAssertTrue(i.waitForExistence(timeout: 30))
        for _ in 0..<30 { if i.isHittable { break }; sleep(2) }
        shot("31a loaded"); print("Test Case picker hittable", i.isHittable)
        let f = i.frame; app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
        sleep(2); shot("31b chosen")
        for l in ["Add", "Done"] where app.buttons[l].exists { app.buttons[l].firstMatch.tap(); break }
        XCTAssertTrue(app.sliders["Exposure"].waitForExistence(timeout: 30)); sleep(3); shot("32 imported")
    }
}
