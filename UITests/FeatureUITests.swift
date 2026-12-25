import XCTest

/// Goes through every section the way a person does. Runs after SafetyUITests and the `-seed` launch.
final class FeatureUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    // MARK: Helpers

    private func button(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func text(_ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    private func need(_ e: XCUIElement, _ timeout: TimeInterval = 20, line: UInt = #line) {
        if !e.waitForExistence(timeout: timeout) {
            shot("missing-line-\(line)")
            XCTFail("not found: \(e)", line: line)
        }
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func open(_ route: String?, _ extra: [String] = []) {
        app.terminate()
        app.launchArguments = (route.map { ["-route", $0] } ?? []) + extra
        app.launch()
    }

    private func unlock() {
        open(nil)
        need(app.navigationBars["HeronaCleaner"])
        if button("Выключить").waitForExistence(timeout: 3) {
            button("Выключить").tap()
            need(button("Разрешить изменения"))
            button("Разрешить изменения").tap()
        }
        need(button("Включить"))
    }

    private func confirmDeletion(line: UInt = #line) {
        for _ in 0..<90 {
            for root in [springboard, app] where root.buttons["Delete"].exists {
                root.buttons["Delete"].tap()
                return
            }
            sleep(1)
        }
        shot("no-dialog-line-\(line)")
        XCTFail("no system dialog", line: line)
    }

    // MARK: Sections

    func test1Screenshots() {
        unlock()
        open("screenshots")
        need(text("3 скриншота"))
        app.buttons["Открыть"].firstMatch.tap()
        need(app.buttons["Готово"])
        app.buttons["Готово"].tap()
        app.buttons["Выбрать все"].tap()
        need(button("Удалить 3"))
        app.buttons["Снять все"].tap()
        need(button("Удалить 0"))
        XCTAssertFalse(button("Удалить 0").isEnabled)
        app.buttons["Выбрать все"].tap()
        shot("screenshots")
        button("Удалить 3").tap()
        confirmDeletion()
        need(app.staticTexts["Пусто"])
    }

    func test2LivePhotos() {
        unlock()
        open("live")
        need(app.buttons["Выбрать все"])
        app.buttons["Выбрать все"].tap()
        shot("live")
        button("В фото").tap()
        need(app.buttons["Превратить"])
        app.buttons["Превратить"].tap()
        confirmDeletion()
        need(app.alerts["Готово"], 60)
        XCTAssertTrue(text("Сконвертировано: 3.").exists)
        shot("live-done")
        app.alerts.buttons["OK"].tap()
        need(app.staticTexts["Live Photo нет"])
    }

    func test3Months() {
        unlock()
        open("months")
        need(app.staticTexts["Разбор по месяцам"])
        sleep(1)
        app.cells.element(boundBy: 1).tap()
        need(app.staticTexts["К удалению: 0"])
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45))
        middle.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.45)))
        need(app.staticTexts["К удалению: 1"])
        shot("months-card")
        button("Отменить последнее").tap()
        need(app.staticTexts["К удалению: 0"])
        app.buttons["К удалению"].tap()
        need(app.staticTexts["К удалению: 1"])
        // "Keep" swipe from the very edge: a decision, not a way out.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)))
        need(app.staticTexts["К удалению: 1"])
        // Leaving with marks asks first.
        app.buttons["Назад"].tap()
        need(app.buttons["Выйти"])
        shot("months-leave")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
        need(app.staticTexts["К удалению: 1"])
        app.buttons["Готово"].tap()
        need(app.staticTexts["Отмечено 1 фото"])
        shot("months-summary")
        button("Удалить отмеченные").tap()
        confirmDeletion()
        need(app.staticTexts["Удалено 1 фото"])
        app.buttons["Назад"].tap()
        need(app.staticTexts["Разбор по месяцам"])
    }

    func test4Compress() {
        unlock()
        open("videos")
        need(text("сначала самые большие"), 60)
        app.cells.containing(NSPredicate(format: "label CONTAINS '1080×1920'")).firstMatch.tap()
        need(button("Сжать 1"))
        button("Сжать 1").tap()

        need(app.buttons["Попробовать на 10 секундах"])
        shot("compress-sheet")
        app.buttons["Попробовать на 10 секундах"].tap()
        need(app.navigationBars["Сравнение"], 120)
        sleep(2)
        shot("trial")
        app.buttons["Оригинал"].tap()
        sleep(1)
        app.navigationBars["Сравнение"].buttons["Готово"].tap()

        // Stopped half-way: nothing is saved.
        let go = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Сжать' AND label CONTAINS '≈'")).firstMatch
        need(go)
        go.tap()
        need(app.buttons["Отмена"])
        app.buttons["Отмена"].tap()
        need(text("Сжато: 0 из 1."), 60)
        app.alerts.buttons["OK"].tap()

        // Whole way, original deleted.
        need(button("Сжать 1"))
        button("Сжать 1").tap()
        button("Среднее").tap()
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(app.switches.firstMatch.value as? String, "1")
        need(go)
        go.tap()
        sleep(3)
        shot("compressing")
        confirmDeletion()
        need(text("Экономия ≈"), 60)
        shot("compressed")
        app.alerts.buttons["OK"].tap()
        need(text("Сжатая копия"))
        shot("videos-after")
        app.buttons["Смотреть"].firstMatch.tap()
        need(app.buttons["Готово"])
    }

    func test5GroupsAndSettings() {
        open("similar")
        need(text("Лишних:"), 60)
        let start = app.buttons.matching(identifier: "Выбрать лишние").count
        XCTAssertGreaterThan(start, 0)
        app.buttons["Открыть"].firstMatch.tap()
        need(app.buttons["Отметить к удалению"])
        app.buttons["Отметить к удалению"].tap()
        need(app.buttons["Не удалять"])
        app.swipeLeft()
        need(app.buttons["Отметить к удалению"])
        shot("viewer")
        app.buttons["Оставить все"].tap()
        need(button("Удалить 0"), 5)
        shot("similar-after-keep")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Настройки"].tap()
        need(button("Снова показывать скрытые группы (1)"))
        shot("settings")
        button("Снова показывать скрытые группы (1)").tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.45)
        app.buttons["Готово"].tap()
        need(app.buttons["Проверить новые фото"])
        app.buttons["Проверить новые фото"].tap()
        sleep(3)
        button("Похожие фото").tap()
        need(app.buttons["Выбрать лишние"])
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "Выбрать лишние").count, start)

        // Everything again from zero.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Настройки"].tap()
        button("Сканировать заново с нуля").tap()
        need(app.buttons["Сбросить и сканировать"])
        app.buttons["Сбросить и сканировать"].tap()
        need(app.staticTexts["Можно освободить"], 120)
    }

    func test6LargeText() {
        let big = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        for route in [nil, "similar", "videos", "months"] {
            open(route, big)
            sleep(6)
            shot("large-text-\(route ?? "home")")
        }
    }
}
