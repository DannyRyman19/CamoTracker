import XCTest

/// The App Store's Lock Screen shot and the preview's Lock Screen take, driven
/// by Tools/screenshots/make.sh and Tools/preview/make.sh (skipped otherwise).
/// simctl can't lock a simulator; a UI test can, and can tap the Live
/// Activity's Done button on the Lock Screen.
///
/// The scripts pass, through xcodebuild's TEST_RUNNER_ prefix:
///   SS_LOCK      "shot" or "take"
///   SS_LANG      the app's language (en, de, ...), SS_LOCALE its region
///   SS_SIGNAL    a folder on the Mac the two sides hand off through:
///                the test writes `locked` once the Lock Screen is up; for a
///                take it then waits for `go` (recording started) and taps
///                Done; it ends once `done` appears
final class LockScreenShotUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    func testLockScreen() throws {
        guard let kind = env["SS_LOCK"], let signal = env["SS_SIGNAL"] else {
            throw XCTSkip("Only for the App Store screenshots and preview")
        }
        let folder = URL(fileURLWithPath: signal)
        let lang = env["SS_LANG"] ?? "en"
        let app = XCUIApplication()
        // Premium (Lock Screen challenges are Premium): opening the weapon
        // starts its Live Activity (the seed switches the card on, following
        // the last opened)
        // The still: the FINN LMG partway into its last Special camo. The take: the Kastov
        // 762 in Warzone, which the preview seed leaves two camos short, so
        // its ✓ finishes one and the next comes up
        app.launchEnvironment = kind == "take"
            ? ["MW4_PREMIUM": "1", "SS_SCREEN": "warzone", "SS_WEAPON": "3"]
            : ["MW4_PREMIUM": "1", "SS_SCREEN": "multiplayer", "SS_WEAPON": "9"]
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", env["SS_LOCALE"] ?? "en_US"]
        app.launch()
        // The weapon art off the CDN, and the card's pictures saved for it
        sleep(16)

        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(2)
        // Wakes the screen on the Lock Screen (a second press would unlock)
        XCUIDevice.shared.press(.home)
        sleep(3)

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // A fresh simulator asks once whether the app may show Live
        // Activities, under the card: Allow (the second of its two buttons,
        // whatever the language)
        // whatever the language). It can take a few seconds to appear.
        let ask = springboard.buttons.matching(identifier: "swipe-action-button-identifier")
        if ask.element(boundBy: 1).waitForExistence(timeout: 6) {
            ask.element(boundBy: 1).tap()
            sleep(2)
        }
        // The system's own notifications (a fresh simulator's Apple
        // Intelligence one): swiped away, then Clear (the last action)
        let notes = springboard.descendants(matching: .any).matching(identifier: "NotificationShortLookView")
        for attempt in 0..<4 {
            let note = notes.firstMatch
            guard note.waitForExistence(timeout: attempt == 0 ? 3 : 1) else { break }
            note.swipeLeft()
            sleep(1)
            let actions = springboard.buttons.matching(identifier: "swipe-action-button-identifier")
            if actions.count > 0 { actions.element(boundBy: actions.count - 1).tap() }
            sleep(2)
        }
        // A tap on the wallpaper keeps the screen lit for the capture (it
        // dims after a few idle seconds)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        sleep(1)
        try? springboard.debugDescription.write(to: folder.appendingPathComponent("springboard.txt"), atomically: true, encoding: .utf8)
        FileManager.default.createFile(atPath: folder.appendingPathComponent("locked").path, contents: nil)

        if kind == "take" {
            wait(for: "go", in: folder, seconds: 60)
            // The card's ✓, the only button on it (its label is translated),
            // half a second after go. iOS takes a few seconds to wake the app
            // and redraw the card, so the take runs on after it
            let card = springboard.descendants(matching: .any).matching(identifier: "activity-content-view").firstMatch
            let done = card.descendants(matching: .button).firstMatch
            usleep(500_000)
            if done.waitForExistence(timeout: 5) { done.tap() }
        }
        wait(for: "done", in: folder, seconds: 120)
        XCUIDevice.shared.press(.home)
    }

    private func wait(for file: String, in folder: URL, seconds: Int) {
        let path = folder.appendingPathComponent(file).path
        for _ in 0..<(seconds * 4) where !FileManager.default.fileExists(atPath: path) {
            usleep(250_000)
        }
    }
}
