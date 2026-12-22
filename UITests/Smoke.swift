import XCTest

final class Smoke: XCTestCase {
    func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(name).png"))
    }

    func testEveryScreenOpens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let row = app.staticTexts["Demo"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "seeded project missing")
        shot("1library")
        row.tap()
        XCTAssertTrue(app.staticTexts["Info.plist"].waitForExistence(timeout: 20), "project screen")
        shot("2project")
        for (item, name) in [("Info.plist", "3plist"), ("Files and assets", "4files"), ("Dylibs and frameworks", "5libs"),
                             ("Patch binary", "6patch"), ("Hex editor", "7hex"), ("Entitlements", "8ent"), ("Sign and export", "9export")] {
            let link = app.staticTexts[item].firstMatch
            var tries = 0
            while !link.isHittable && tries < 4 { app.swipeUp(); tries += 1 }
            link.tap()
            sleep(3)
            XCTAssertEqual(app.state, .runningForeground, "crashed opening \(item)")
            shot(name)
            if item == "Sign and export" {
                app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Ad-hoc")).firstMatch.tap()
                app.buttons["Build IPA"].firstMatch.tap()
                sleep(8)
                shot("A-built")
                XCTAssertFalse(app.alerts.firstMatch.exists, "signing failed: \(app.alerts.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label))")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }
        app.tabBars.buttons["Certificates"].tap()
        shot("B-certs")
    }
}
