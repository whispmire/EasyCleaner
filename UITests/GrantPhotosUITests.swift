import XCTest

/// CI helper: grants full photo-library access by tapping the system dialog,
/// because `simctl privacy grant` is not honoured by recent simulators.
final class GrantPhotosUITests: XCTestCase {
    func testGrantFullPhotoAccess() {
        let app = XCUIApplication()
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let requestButton = app.buttons["Разрешить доступ к фото"]
        if requestButton.waitForExistence(timeout: 15) {
            requestButton.tap()
        }

        var tapped = false
        for _ in 0..<20 where !tapped {
            for root in [springboard, app] {
                let allow = root.buttons["Allow Full Access"]
                if allow.exists {
                    allow.tap()
                    tapped = true
                    break
                }
            }
            if !tapped { sleep(1) }
        }
        // iOS can show a second confirmation for full access.
        for root in [springboard, app] {
            let confirm = root.buttons["Allow Full Access"]
            if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        }
        XCTAssertTrue(tapped, "Photo permission dialog not found")
        XCTAssertTrue(app.navigationBars["HeronaCleaner"].waitForExistence(timeout: 20),
                      "Home screen did not appear after granting access")
    }
}
