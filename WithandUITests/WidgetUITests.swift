import XCTest

/// Puts the week widget on the simulator's Home Screen and saves what it looks like.
final class WidgetUITests: XCTestCase {
    private let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func shot(_ name: String) {
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/shots/\(name).png"))
        try? board.debugDescription.write(toFile: "/tmp/shots/\(name).txt", atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func tap(_ query: XCUIElementQuery, _ labels: [String], wait: TimeInterval = 6) -> Bool {
        let match = query.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        guard match.waitForExistence(timeout: wait) else { return false }
        match.tap()
        return true
    }

    func testWidget() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launch()
        sleep(3)
        shot("1-launch")
        tap(board.buttons, ["Allow Full Access", "フルアクセスを許可"])
        sleep(4)
        shot("2-app")
        XCUIDevice.shared.press(.home)
        sleep(2)
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 2.5)
        sleep(1)
        shot("3-jiggle")
        tap(board.buttons, ["Edit"])
        sleep(1)
        tap(board.buttons, ["Add Widget"])
        sleep(3)
        shot("4-gallery")
        let search = board.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) { search.tap(); search.typeText("Withand") }
        sleep(2)
        shot("5-search")
        let result = board.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Withand'")).allElementsBoundByIndex.last { $0.isHittable }
        result?.tap()
        sleep(5)
        shot("6-preview")
        let add = board.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).allElementsBoundByIndex.last { $0.isHittable }
        add?.tap()
        sleep(3)
        XCUIDevice.shared.press(.home)
        sleep(12)
        shot("7-home")
        app.activate()
        sleep(2)
        app.navigationBars.buttons.allElementsBoundByIndex.last?.tap()
        sleep(2)
        let row = app.staticTexts["ウィジェット"].firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        sleep(3)
        shot("8-settings")
        app.swipeUp()
        sleep(1)
        shot("9-status")
    }

    func testMonthPicker() {
        let app = XCUIApplication()
        app.launch()
        sleep(3)
        tap(board.buttons, ["Allow Full Access", "フルアクセスを許可"])
        sleep(4)
        app.buttons.matching(NSPredicate(format: "label CONTAINS '年' AND label CONTAINS '月'")).firstMatch.tap()
        sleep(2)
        shot("p1-months")
        let year = app.buttons.matching(NSPredicate(format: "label MATCHES '[0-9]{4}年.*' AND NOT label CONTAINS '月'")).firstMatch
        let before = year.label
        year.tap()
        sleep(2)
        shot("p2-wheel")
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 3))
        wheel.swipeUp()
        sleep(3)
        shot("p3-spun")
        XCTAssertNotEqual(year.label, before)
        year.tap()
        sleep(2)
        shot("p4-back")
    }
}
