import XCTest

final class WalletFlowTests: XCTestCase {
    @MainActor
    func testOnboardWithOneAddressAndSwitchWallet() {
        let app = XCUIApplication()
        app.launchEnvironment["XMR_UI_TEST_ID"] = UUID().uuidString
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
        let dashboard = XCTAttachment(screenshot: app.screenshot())
        dashboard.name = "Dashboard"
        dashboard.lifetime = .keepAlways
        add(dashboard)

        app.terminate()
        app.launch()
        XCTAssertTrue(active.waitForExistence(timeout: 10))
        XCTAssertEqual(active.label, "4AAAAAAA…AAAAAAAA")
        XCTAssertTrue(original.waitForExistence(timeout: 10))

        app.buttons["Settings"].firstMatch.tap()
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
        XCTAssertFalse(original.exists)
        app.buttons["Settings"].firstMatch.tap()
        let earlier = app.buttons["watch-4AAAAAAA…AAAAAAAA"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        earlier.tap()
        XCTAssertTrue(active.waitForExistence(timeout: 8))
        XCTAssertEqual(active.label, "4AAAAAAA…AAAAAAAA")
        XCTAssertTrue(original.waitForExistence(timeout: 10))
    }
}
