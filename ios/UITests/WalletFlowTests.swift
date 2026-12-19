import XCTest

final class WalletFlowTests: XCTestCase {
    @MainActor
    func testOnboardWithOneAddressAndSwitchWallet() {
        let app = XCUIApplication()
        app.launchEnvironment["XMR_UI_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["XMR_UI_TEST_REFRESH"] = "1"
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let address = app.textFields["walletAddress"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let monitor = app.buttons["monitorWallet"]
        XCTAssertFalse(monitor.isEnabled)
        address.tap()
        address.typeText("4short")
        XCTAssertFalse(monitor.isEnabled)
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "4short".count))
        address.typeText("4" + String(repeating: "A", count: 94))
        XCTAssertTrue(monitor.isEnabled)
        monitor.tap()

        let active = app.staticTexts["activeWallet"]
        XCTAssertTrue(active.waitForExistence(timeout: 15))
        XCTAssertEqual(active.label, "4AAAAAAA…AAAAAAAA")
        XCTAssertTrue(app.descendants(matching: .any)["partialTotals"].firstMatch.waitForExistence(timeout: 10))
        let original = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "0.000829891245 XMR")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["refreshObserver"].exists)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.32))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.81))
        start.press(forDuration: 0.05, thenDragTo: end)
        let refreshed = app.staticTexts.containing(NSPredicate(format: "label == %@", "0.001383272843 XMR")).firstMatch
        XCTAssertTrue(refreshed.waitForExistence(timeout: 12))
        let dashboard = XCTAttachment(screenshot: app.screenshot())
        dashboard.name = "Dashboard"
        dashboard.lifetime = .keepAlways
        add(dashboard)

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["refreshObserver"].exists)
        let preset = openNotificationPreferences(app)
        preset.tap()
        XCTAssertTrue(preset.isSelected)
        XCTAssertTrue(app.buttons["advancedNotifications"].exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(active.waitForExistence(timeout: 10))
        XCTAssertEqual(active.label, "4AAAAAAA…AAAAAAAA")
        XCTAssertTrue(refreshed.waitForExistence(timeout: 10))

        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(openNotificationPreferences(app).isSelected)
        app.buttons["closeWalletPreferences"].tap()
        let change = app.buttons["changeWallet"]
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("8" + String(repeating: "B", count: 94))
        monitor.tap()

        XCTAssertTrue(active.waitForExistence(timeout: 10))
        XCTAssertEqual(active.label, "8BBBBBBB…BBBBBBBB")
        let switched = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "0.000553381598 XMR")).firstMatch
        XCTAssertTrue(switched.waitForExistence(timeout: 10))
        XCTAssertFalse(refreshed.exists)
        app.buttons["Settings"].firstMatch.tap()
        let earlier = app.buttons["watch-4AAAAAAA…AAAAAAAA"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        earlier.tap()
        XCTAssertTrue(active.waitForExistence(timeout: 8))
        XCTAssertEqual(active.label, "4AAAAAAA…AAAAAAAA")
        XCTAssertTrue(refreshed.waitForExistence(timeout: 10))

        app.buttons["Activity"].firstMatch.tap()
        app.buttons["Charts"].firstMatch.tap()
        XCTAssertTrue(app.buttons["chartOptions"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Events over time"].firstMatch.exists)

        app.buttons["Analytics"].firstMatch.tap()
        app.buttons["Charts"].firstMatch.tap()
        XCTAssertTrue(app.buttons["chartOptions"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Revenue"].firstMatch.exists)
    }

    @MainActor
    private func openNotificationPreferences(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["walletPreferences"].tap()
        app.buttons["notificationPreferences"].tap()
        let preset = app.buttons["preset-payoutsAndShares"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        return preset
    }
}
