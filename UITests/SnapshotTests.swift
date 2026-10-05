import XCTest

/// Drives TapPony through Scan, a profile, Rules, Tags and History to capture the
/// App Store screenshots. Run by `fastlane screenshots` through the TapPonySnapshots
/// scheme. The app seeds its own demo data when launched with -seedDemo (see
/// App/Model/DemoSeed.swift), so no tag, network or typing is involved.
///
/// Chrome is localized, so the test never looks things up by visible text: tabs by
/// position, rows by accessibilityIdentifier, and screens by their back button or the
/// "HTTP 200" headline, which reads the same in every language.
final class SnapshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCaptureScreenshots() throws {
        let app = XCUIApplication()
        setupSnapshot(app)
        app.launchArguments += ["-seedDemo"]
        app.launch()

        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 15))

        XCTAssertTrue(app.staticTexts["HTTP 200"].waitForExistence(timeout: 15))
        snapshot("01Scan")

        tabs.buttons.element(boundBy: 1).tap()
        let profileRow = app.buttons["profileRow"].firstMatch
        XCTAssertTrue(profileRow.waitForExistence(timeout: 10))
        profileRow.tap()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        snapshot("02Profile")
        back.tap()

        let rulesRow = app.buttons["rulesRow"].firstMatch
        XCTAssertTrue(rulesRow.waitForExistence(timeout: 10))
        rulesRow.tap()
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).waitForExistence(timeout: 10))
        snapshot("03Rules")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        tabs.buttons.element(boundBy: 2).tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10))
        snapshot("04Tags")

        tabs.buttons.element(boundBy: 3).tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10))
        snapshot("05History")
    }
}
