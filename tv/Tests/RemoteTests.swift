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

    /// Anything with these words, whatever kind of thing tvOS makes of it.
    private func thing(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", words)).firstMatch
    }

    /// Down until a video is chosen. "Continue watching" is there or not.
    private func goToVideo() {
        for _ in 0..<8 where !chosen.label.contains("views") { press(.down) }
        XCTAssertTrue(chosen.label.contains("views"), "The remote doesn't get to a video, but to \(chosen.label)")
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
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "The page to sign in doesn't open")
        picture("sign-in", after: 8)
        press(.menu)
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "The page to sign in doesn't close")
        picture("sign-in-closed", after: 1)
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

    /// The menu button leads out of the player, however deep someone is.
    private func leavePlayer() {
        let home = app.buttons["Music"]
        XCTAssertFalse(home.isHittable, "The player never opened")
        for _ in 0..<8 where !home.exists || !home.isHittable {
            press(.menu)
            Thread.sleep(forTimeInterval: 0.8)
        }
        XCTAssertTrue(home.exists && home.isHittable, "The player doesn't close")
    }

    func testVideo() {
        start("-mode", "dark", "-demo", "YES")
        picture("player", after: 14)
        press(.select)
        picture("player-controls")
        press(.up)
        picture("player-menus")
        for number in 1...4 {
            press(.select)
            picture("player-menu-\(number)", after: 0.6)
            press(.menu)
            press(.right)
        }
        press(.menu)
        picture("player-plain", after: 1)
        leavePlayer()
        picture("player-closed", after: 1)
    }

    func testVideoInfo() {
        start("-mode", "dark", "-demo", "YES")
        Thread.sleep(forTimeInterval: 12)
        press(.down)
        picture("player-info")
        press(.right)
        picture("player-chapters")
        press(.right)
        picture("player-more")
        press(.down)
        picture("player-more-card")
        // YouTube doesn't know this one, so it ends in words and not in the old picture.
        press(.select)
        XCTAssertTrue(app.buttons["Close"].waitForExistence(timeout: 20), "The chosen video doesn't open")
        picture("player-more-chosen")
        leavePlayer()
    }

    func testLightPlayer() {
        start("-mode", "light", "-demo", "YES")
        Thread.sleep(forTimeInterval: 12)
        press(.down)
        press(.right, 2)
        picture("player-more-light")
        leavePlayer()
    }

    /// A long press offers the channel, and the menu button leads back to the same card.
    func testChannel() {
        start("-mode", "dark", "-hidesShorts", "YES")
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 8)
        goToVideo()
        picture("shorts-hidden")
        XCUIRemote.shared.press(.select, forDuration: 1.5)
        let channel = thing("Go to channel")
        XCTAssertTrue(channel.waitForExistence(timeout: 5), "A long press offers nothing")
        picture("long-press")
        // The second of two
        press(.down)
        press(.select)
        picture("channel-loading", after: 0.5)
        picture("channel", after: 6)
        press(.down, 2)
        picture("channel-further")
        XCTAssertFalse(app.buttons["Music"].isHittable, "The channel doesn't open")
        for _ in 0..<4 where !app.buttons["Music"].isHittable { press(.menu) }
        picture("channel-back", after: 1.5)
        XCTAssertTrue(app.buttons["Music"].exists, "The menu button leads out of the app")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// A video YouTube refuses here has to end in words and a way out, not in a black screen.
    func testRefusedVideo() {
        start("-mode", "dark")
        XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 8)
        goToVideo()
        picture("video-card")
        press(.select)
        picture("video-opening", after: 0.3)
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 25), "There are no words and no way out")
        picture("video-after")
        press(.menu)
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "The words don't go away")
        picture("video-closed")
        XCTAssertEqual(app.state, .runningForeground)
    }
}
