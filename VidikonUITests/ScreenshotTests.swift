import XCTest

final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-UITestDemo", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
        dismissAlerts()
    }

    func testCaptureStoreScreenshots() throws {
        XCTAssertTrue(app.staticTexts["Добро пожаловать"].waitForExistence(timeout: 12))
        save("01-welcome")

        button("Проверка адреса").tap()
        XCTAssertTrue(app.staticTexts["Проверка адреса"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Улица"].waitForExistence(timeout: 8))
        waitUntilGone("Загружаем адреса…")
        save("02-address-check")
        tapBack()

        XCTAssertTrue(button("Тарифы Видикон").waitForExistence(timeout: 6))
        button("Тарифы Видикон").tap()
        XCTAssertTrue(app.staticTexts["Тарифы Видикон"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Интернет"].waitForExistence(timeout: 10))
        save("03-tariffs")
        tapBack()

        XCTAssertTrue(app.buttons["Войти"].waitForExistence(timeout: 6))
        app.buttons["Войти"].tap()
        XCTAssertTrue(app.staticTexts["Вход"].waitForExistence(timeout: 6))
        save("04-login")

        let login = app.textFields.element(boundBy: 0)
        XCTAssertTrue(login.waitForExistence(timeout: 4))
        login.tap()
        login.typeText("000000")
        let password = app.secureTextFields.element(boundBy: 0)
        XCTAssertTrue(password.waitForExistence(timeout: 4))
        password.tap()
        password.typeText("demo-pass")
        app.buttons["Войти"].tap()

        let greeting = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Добр'")).firstMatch
        XCTAssertTrue(greeting.waitForExistence(timeout: 10))
        save("05-greeting")
        if greeting.exists { greeting.tap() }

        XCTAssertTrue(app.staticTexts["Баланс"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["1 500,00"].waitForExistence(timeout: 8))
        save("06-balance")

        app.buttons["Платежи"].tap()
        XCTAssertTrue(app.buttons["История платежей"].waitForExistence(timeout: 6))
        save("07-payments")

        app.buttons["История платежей"].tap()
        XCTAssertTrue(app.staticTexts["История платежей"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 500,00'")).firstMatch.waitForExistence(timeout: 8))
        save("08-payment-history")
        tapBack()

        app.buttons["Услуги"].tap()
        XCTAssertTrue(app.staticTexts["Тарифы и услуги"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Интернет-700'")).firstMatch.waitForExistence(timeout: 8))
        save("09-services")

        app.buttons["Новости"].tap()
        XCTAssertTrue(app.staticTexts["Новости"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Плановые работы'")).firstMatch.waitForExistence(timeout: 10))
        save("10-news")

        app.buttons["Помощь"].tap()
        XCTAssertTrue(app.staticTexts["Помощь"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Нужна помощь?"].waitForExistence(timeout: 6))
        save("11-help")
    }

    private func save(_ name: String) {
        dismissAlerts()
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// У кнопок приветствия составной accessibility-label («Проверка адреса,
    /// Введите свой адрес…»), поэтому ищем по префиксу, а не по точному имени.
    private func button(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func tapBack() {
        let back = app.buttons["Назад"]
        if back.waitForExistence(timeout: 4) {
            back.tap()
        }
    }

    private func waitUntilGone(_ text: String) {
        let node = app.staticTexts[text]
        let deadline = Date().addingTimeInterval(8)
        while node.exists && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private func dismissAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for title in ["Разрешить", "Allow", "Не разрешать", "Don't Allow", "OK"] {
            let button = springboard.buttons[title]
            if button.exists { button.tap() }
        }
        if app.alerts.buttons["OK"].exists { app.alerts.buttons["OK"].tap() }
        if app.alerts.buttons["Разрешить"].exists { app.alerts.buttons["Разрешить"].tap() }
    }
}
