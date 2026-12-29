// Walks through the app with the buttons of the remote and takes pictures on the way.
// YouTube refuses videos to data centers, so the player shows Apple's test video here.

import XCTest

@MainActor
final class RemoteTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = true }

    private func start(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
    }

    private func press(_ button: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times {
            XCUIRemote.shared.press(button)
            Thread.sleep(forTimeInterval: 0.45)
        }
    }

    private func picture(_ name: String, after seconds: Double = 1) {
        Thread.sleep(forTimeInterval: seconds)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// What the remote would press now.
    private var chosen: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    func testHome() {
        start("-mode", "dark")
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 30))
        picture("home", after: 8)
        press(.down, 2)
        picture("home-topics")
        press(.down)
        picture("home-card")
        press(.right, 2)
        press(.down, 2)
        picture("home-further")
        press(.up, 6)
        picture("home-back-up")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testTabs() {
        start("-mode", "light", "-color", "green")
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 30))
        press(.right)
        picture("tab-search", after: 3)
        press(.right)
        picture("tab-subscriptions", after: 2)
        press(.right)
        picture("tab-library", after: 2)
        press(.right)
        picture("tab-settings", after: 2)
        press(.down, 3)
        picture("settings-row")
    }

    func testSettings() {
        start("-mode", "dark", "-tab", "settings")
        // For iOS a button that can be on or off is a switch.
        let shorts = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Hide Shorts'")).firstMatch
        XCTAssertTrue(shorts.waitForExistence(timeout: 20))
        for _ in 0..<14 where !shorts.hasFocus { press(.down) }
        XCTAssertTrue(shorts.hasFocus, "The remote doesn't get to Hide Shorts")
        picture("settings-shorts")
        let before = shorts.label
        press(.select)
        XCTAssertNotEqual(shorts.label, before, "Hide Shorts doesn't switch")
        press(.select)
        press(.down, 1)
        press(.select)
        picture("settings-menu", after: 1.5)
        press(.menu)
        press(.down, 4)
        picture("settings-end")
    }

    func testSignIn() {
        start("-mode", "dark", "-tab", "library")
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 20))
        press(.down, 2)
        press(.select)
        picture("sign-in", after: 8)
        press(.menu)
        picture("sign-in-closed", after: 2)
        XCTAssertTrue(app.buttons["Sign in"].waitForExistence(timeout: 5))
    }

    func testSearch() {
        start("-mode", "dark", "-tab", "search")
        press(.down)
        picture("search-keyboard", after: 3)
        press(.select)
        press(.right, 3)
        press(.select)
        picture("search-results", after: 7)
    }

    func testVideo() {
        start("-mode", "dark", "-demo", "YES")
        picture("player", after: 14)
        press(.select)
        picture("player-controls")
        press(.up)
        picture("player-menus")
        press(.select)
        picture("player-menu-open")
        press(.menu)
        press(.down, 2)
        picture("player-info")
        // However deep someone is, the menu button leads out again.
        for _ in 0..<6 where !app.buttons["Music"].exists { press(.menu) }
        picture("player-closed", after: 2)
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 10), "The player doesn't close")
    }

    /// A video YouTube refuses here has to end in words and a way out, not in a black screen.
    func testRefusedVideo() {
        start("-mode", "dark")
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 8)
        press(.down, 3)
        picture("video-card")
        press(.select)
        picture("video-opening", after: 0.3)
        picture("video-after", after: 15)
        press(.menu, 2)
        picture("video-closed", after: 2)
        XCTAssertEqual(app.state, .runningForeground)
    }
}
