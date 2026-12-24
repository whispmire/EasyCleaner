import XCTest

/// Presses the real buttons: nothing may leave the library without protection being switched off,
/// a selection made by the user and a confirmation in the system dialog.
final class SafetyUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func button(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func systemButton(_ labels: [String]) -> XCUIElement? {
        for _ in 0..<20 {
            for root in [springboard, app] {
                for label in labels where root.buttons[label].exists { return root.buttons[label] }
            }
            sleep(1)
        }
        return nil
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testNothingIsDeletedWithoutConsent() {
        continueAfterFailure = false
        app.launchArguments = ["-route", "duplicates"]
        app.launch()

        let pick = app.buttons["Выбрать лишние"]
        XCTAssertTrue(pick.waitForExistence(timeout: 60), "no duplicate group")
        shot("groups")
        XCTAssertFalse(button("Удалить").isEnabled, "photos are preselected")

        // 1. Protection on: the delete button only shows a notice.
        pick.tap()
        button("Удалить").tap()
        XCTAssertTrue(app.alerts["Включена защита галереи"].waitForExistence(timeout: 10))
        shot("locked")
        app.alerts.buttons["Понятно"].tap()
        XCTAssertTrue(app.staticTexts["1 группа"].exists)

        // 2. Protection off, system dialog refused: still nothing deleted.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        button("Выключить").tap()
        button("Разрешить изменения").tap()
        XCTAssertTrue(button("Включить").waitForExistence(timeout: 10))
        button("Дубликаты").tap()
        XCTAssertTrue(pick.waitForExistence(timeout: 10))
        pick.tap()
        button("Удалить").tap()
        guard let refuse = systemButton(["Don’t Allow", "Don't Allow", "Cancel"]) else { return XCTFail("no system dialog") }
        shot("system-dialog")
        refuse.tap()
        sleep(2)
        XCTAssertTrue(app.staticTexts["1 группа"].exists, "group vanished after refusal")

        // 3. Confirmed: only now the extras go.
        button("Удалить").tap()
        guard let confirm = systemButton(["Delete", "Allow"]) else { return XCTFail("no system dialog") }
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Всё чисто"].waitForExistence(timeout: 20), "extras were not deleted")
        shot("deleted")

        // Icon and name as they look on the phone.
        XCUIDevice.shared.press(.home)
        sleep(2)
        shot("home-screen")
    }
}
