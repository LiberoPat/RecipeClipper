import XCTest

/// The Pantry tab (#51): type an item, run it out (#194) and it goes on the
/// grocery list by itself, with the Groceries tab's basket tag, which takes it off again (#146).
/// No row button since 2026-09-29: the sheet and the swipes change the stock. A touch and hold
/// starts selecting (#258).
final class PantryUITests: RecipeUITestCase {

    private var tabBar: XCUIElement { app.tabBars.firstMatch }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private var onListTag: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "onList-")).firstMatch
    }

    func testRunningOutPutsAnItemOnGroceriesAndTheTagTakesItOff() {
        launch(.empty)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let field = require(app.textFields["Add to the pantry"], "Add to the pantry")
        field.tap()
        field.typeText("milk\n")
        require(text("Dairy & eggs"), "the dairy aisle")

        require(pantryRow("milk"), "milk").swipeLeft()
        require(app.buttons["Ran out"], "the swipe's Ran out").tap()
        require(pantryRow("milk", "Run out"), "milk, run out")
        require(text("Run out"), "the Run out section")
        let tag = require(onListTag, "the basket tag")
        XCTAssertEqual(tag.label, "On your grocery list")
        require(pantryRow("milk", "On your grocery list"), "the row, read with the tag")
        assertAbsent(app.buttons["Undo"], "a snackbar") // pantryListSwitch off (#465): silent, as before

        require(tabBar.buttons["Groceries"], "the Groceries tab").tap()
        require(button(containing: "milk"), "milk on the list")

        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        require(onListTag, "the basket tag").tap()
        requireGone(onListTag, "the tag, once off the list")
        require(tabBar.buttons["Groceries"], "the Groceries tab").tap()
        requireGone(button(containing: "milk"), "milk, off the list")
    }

    private var lowTag: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'low-'")).firstMatch
    }

    private func pantryRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), ")).firstMatch
    }

    /// The row as VoiceOver reads it, holding `state` ("Run out", "In stock", …).
    private func pantryRow(_ name: String, _ state: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "\(name), ", ", \(state)")).firstMatch
    }

    /// An amount typed before the name (#302): the field's example shows once it's focused, and
    /// "3 onions" is a row for onions with 3 on the right, read after the name.
    func testAnAmountTypedWithTheNameShowsOnTheRight() {
        launch(.empty)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let field = require(app.textFields["Add to the pantry"], "Add to the pantry")
        field.tap()
        XCTAssertEqual(field.placeholderValue, "e.g. 3 onions")
        field.typeText("3 onions\n")

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "onions, 3, ")).firstMatch
        require(row, "onions, with 3")
    }

    /// Every state is reachable from something visible: tapping the row opens its sheet, whose
    /// stock control applies at once (#194).
    func testTheEditSheetMarksItRunningLow() {
        launch(.empty)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let field = require(app.textFields["Add to the pantry"], "Add to the pantry")
        field.tap()
        field.typeText("garlic\n")

        require(pantryRow("garlic"), "garlic").tap()
        let control = require(app.segmentedControls["pantryEditStock"], "the sheet's stock control")
        requireState(control.buttons["In stock"], "isSelected == true", "In stock, selected")
        control.buttons["Running low"].tap()
        requireState(control.buttons["Running low"], "isSelected == true", "Running low, selected")
        require(app.buttons["pantryEditSave"], "Save").tap()
        require(lowTag, "the Low tag")
        require(onListTag, "the basket tag")
    }

    /// Ask with a switch (#465): no switch in stock; Running low shows "Add to grocery list" on;
    /// turned off, the line comes off at once and the item stays low, with no tag. A swipe's Ran
    /// out then adds it, saying so with an Undo, which takes the line back off.
    func testTheEditSheetAsksWithASwitch() {
        launch(.empty, flags: ["pantryListSwitch"], extraArguments: ["-uiTestHoldUndo"])
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let field = require(app.textFields["Add to the pantry"], "Add to the pantry")
        field.tap()
        field.typeText("garlic\n")

        require(pantryRow("garlic"), "garlic").tap()
        let control = require(app.segmentedControls["pantryEditStock"], "the sheet's stock control")
        assertAbsent(app.switches["pantryEditAddToList"], "the switch, in stock")
        control.buttons["Running low"].tap()
        let toggle = require(app.switches["pantryEditAddToList"], "the Add to grocery list switch")
        requireState(toggle, "value == '1'", "the switch, on")
        // At its trailing edge, where the switch is.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        requireState(toggle, "value == '0'", "the switch, off")
        require(app.buttons["pantryEditSave"], "Save").tap()
        require(lowTag, "the Low tag")
        requireGone(onListTag, "the basket tag, with the switch off")

        require(pantryRow("garlic"), "garlic").swipeLeft()
        require(app.buttons["Ran out"], "the swipe's Ran out").tap()
        require(text("Added garlic to groceries"), "the swipe's snackbar")
        require(onListTag, "the basket tag")
        require(app.buttons["Undo"], "Undo").tap()
        requireGone(onListTag, "the basket tag, after Undo")
        require(pantryRow("garlic", "Run out"), "garlic, still run out")
    }

    // MARK: - Counts at the top (#286)

    /// Three counts under the title, each read as one ("2, Run out"); a tap scrolls to the Run
    /// out section. While selecting they stay put, off.
    func testACountJumpsToItsRowsAndIsOffWhileSelecting() {
        launch(.walkthroughPantry)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let runOut = require(app.buttons["pantryCount-runOut"], "the Run out count")
        XCTAssertTrue(runOut.label.hasSuffix("Run out"), runOut.label)
        XCTAssertTrue(require(app.buttons["pantryCount-inStock"], "the In stock count").label.hasSuffix("In stock"))
        XCTAssertTrue(require(app.buttons["pantryCount-runningLow"], "the Running low count").label.hasSuffix("Running low"))
        runOut.tap()
        requireState(text("Run out"), "isHittable == true", "the Run out heading, scrolled to")
        XCTAssertLessThan(text("Run out").frame.maxY, tabBar.frame.minY, "the Run out heading, above the tab bar")
        require(pantryRow("garlic", "Run out"), "garlic, run out")

        for _ in 0..<3 { app.swipeDown() }
        reveal(pantryRow("soy sauce"), "soy sauce").press(forDuration: 0.8)
        requireState(selectedCount, "label == '1 selected'", "1 selected")
        requireState(app.buttons["pantryCount-inStock"], "isEnabled == false", "the In stock count, off while selecting")
        require(app.buttons["exitSelection"], "✕").tap()
        requireState(app.buttons["pantryCount-inStock"], "isEnabled == true", "the In stock count, on again")
    }

    // MARK: - Selecting several (#258)

    private var selectedCount: XCUIElement { app.staticTexts["selectedCount"] }

    /// A touch and hold starts selecting with that row checked; taps check two more; Remove takes
    /// all three with one Undo, which puts them all back.
    /// The launch holds the snackbar until Undo (`-uiTestHoldUndo`): on CI the queries between
    /// it showing and Undo being tapped once took past its ten seconds (2026-12-16).
    func testSelectThreeRemoveAndUndo() {
        launch(.walkthroughPantry, extraArguments: ["-uiTestHoldUndo"])
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        require(pantryRow("soy sauce"), "the pantry")
        reveal(pantryRow("garlic"), "garlic").press(forDuration: 0.8)
        requireState(selectedCount, "label == '1 selected'", "1 selected")
        reveal(pantryRow("onions"), "onions").tap()
        reveal(pantryRow("chicken thighs"), "chicken thighs").tap()
        requireState(selectedCount, "label == '3 selected'", "3 selected")
        assertAbsent(app.segmentedControls["pantryEditStock"], "the edit sheet, while selecting")

        require(app.buttons["removeSelected"], "Remove").tap()
        requireGone(selectedCount, "the selection bar")
        require(text("3 items removed"), "the snackbar")
        assertAbsent(pantryRow("onions"), "onions, removed")
        require(app.buttons["Undo"], "Undo").tap()
        require(pantryRow("onions"), "onions, back")
        require(pantryRow("garlic"), "garlic, back")
        require(pantryRow("chicken thighs"), "chicken thighs, back")
    }

    /// A touch and hold, then a drag down without lifting, checks every row it passes (#258).
    func testATouchAndHoldThenADragChecksARun() {
        launch(.walkthroughPantry)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        let first = reveal(pantryRow("chicken thighs"), "chicken thighs")
        let last = require(pantryRow("onions"), "onions")
        first.press(forDuration: 0.8, thenDragTo: last)
        let label = require(selectedCount, "the selection bar").label
        XCTAssertNotEqual(label, "1 selected", "the drag checked more than the row it began on")
        require(app.buttons["exitSelection"], "✕").tap()
        requireGone(selectedCount, "the selection bar")
    }

    // MARK: - Moves between sections (#203)

    /// The `walkthroughPantry` kitchen's aisles, as headed, and the Run out heading.
    private let headings = [
        "Fruit & vegetables", "Meat", "Dairy & eggs", "Pasta, rice & grains", "Oils, sauces & condiments", "Run out",
    ]
    private let items = [
        "chicken thighs", "white vinegar", "soy sauce", "garlic", "basmati rice", "olive oil", "onions", "milk",
    ]

    /// Moving a row between sections leaves it under the right heading, with no blank row left
    /// behind and the Run out heading shown while anything has run out (#203): Restock (garlic is
    /// run out in the seed) and Run out from the edit sheet's control (the row's touch-and-hold
    /// menu did these until #258), Running low from a swipe, and the sheet again.
    func testMovesBetweenSectionsRedrawTheList() {
        launch(.walkthroughPantry)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        require(pantryRow("soy sauce"), "the pantry")
        requireLaidOut(["garlic": "Run out", "milk": "Run out", "soy sauce": "Oils, sauces & condiments"])

        reveal(pantryRow("garlic"), "garlic").tap()
        require(app.segmentedControls["pantryEditStock"], "the sheet's stock control").buttons["In stock"].tap()
        require(app.buttons["pantryEditSave"], "Save").tap()
        require(pantryRow("garlic", "In stock"), "garlic, back in stock")
        requireLaidOut(["garlic": "Fruit & vegetables", "onions": "Fruit & vegetables", "milk": "Run out"])

        reveal(pantryRow("soy sauce"), "soy sauce").tap()
        require(app.segmentedControls["pantryEditStock"], "the sheet's stock control").buttons["Run out"].tap()
        require(app.buttons["pantryEditSave"], "Save").tap()
        require(pantryRow("soy sauce", "Run out"), "soy sauce, run out")
        requireLaidOut(["soy sauce": "Run out", "milk": "Run out", "olive oil": "Oils, sauces & condiments"])

        reveal(pantryRow("basmati rice"), "basmati rice").swipeLeft()
        require(app.buttons["Running low"], "the swipe's Running low").tap()
        require(lowTag, "the Low tag")
        requireLaidOut(["basmati rice": "Pasta, rice & grains", "soy sauce": "Run out"])

        reveal(pantryRow("soy sauce"), "soy sauce").tap()
        let control = require(app.segmentedControls["pantryEditStock"], "the sheet's stock control")
        control.buttons["In stock"].tap()
        require(app.buttons["pantryEditSave"], "Save").tap()
        require(pantryRow("soy sauce", "In stock"), "soy sauce, back in stock")
        requireLaidOut(["soy sauce": "Oils, sauces & condiments", "milk": "Run out", "garlic": "Fruit & vegetables"])
    }

    /// The walkthrough's case (#203): a swipe's action moves its own row out of its section while
    /// the swipe closes. Back and forth a few times, as the timing varies. This checks the tree,
    /// which can be right while the screen isn't (the swiped cell left drawn in its old place,
    /// #203, #216); XCUITest's screenshots showed it right too, so only a recording of the
    /// walkthrough (ios-25) shows that.
    func testSwipeMovesRedrawTheList() {
        launch(.walkthroughPantry)
        require(tabBar.buttons["Pantry"], "the Pantry tab").tap()
        require(pantryRow("soy sauce"), "the pantry")
        for _ in 0..<3 {
            reveal(pantryRow("garlic"), "garlic").swipeRight()
            require(app.buttons["Restock"], "the swipe's Restock").tap()
            requireLaidOut(["garlic": "Fruit & vegetables", "milk": "Run out"])
            reveal(pantryRow("garlic"), "garlic").swipeLeft()
            require(app.buttons["Ran out"], "the swipe's Ran out").tap()
            requireLaidOut(["garlic": "Run out", "onions": "Fruit & vegetables"])
        }
    }

    private func reveal(_ element: XCUIElement, _ what: String) -> XCUIElement {
        for _ in 0..<3 where !(element.exists && element.isHittable) { app.swipeUp() }
        for _ in 0..<4 where !(element.exists && element.isHittable) { app.swipeDown() }
        // Hittable even under the tab bar, where a swipe would land on the bar: drag until it
        // clears it.
        for _ in 0..<4 where element.exists && element.frame.maxY > tabBar.frame.minY - 8 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            _ = element.waitForExistence(timeout: 0.6)
        }
        // Likewise the selection bar, which lies over the top of the list while selecting
        // (#258): a tap on a row under it lands on the bar (its ✕ ended the selection once the
        // counts, #286, moved the rows).
        for _ in 0..<4 where element.exists && element.frame.minY < selectionBarBottom {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
            _ = element.waitForExistence(timeout: 0.6)
        }
        return require(element, what)
    }

    /// The bottom of the selection bar, or the top of the screen when not selecting.
    private var selectionBarBottom: CGFloat {
        let buttons = [app.buttons["exitSelection"], app.buttons["removeSelected"]].filter(\.exists)
        return buttons.map(\.frame.maxY).max().map { $0 + 8 } ?? 0
    }

    /// Each named row sits under its heading (the nearest one above it), and no gap in the list
    /// is tall enough to be a blank row. Checked where the list stands, then from the top, then
    /// twice scrolled down.
    private func requireLaidOut(_ expected: [String: String], file: StaticString = #filePath, line: UInt = #line) {
        var placed = Set<String>()
        for pass in 0..<4 {
            if pass == 1 { for _ in 0..<3 { app.swipeDown() } } else if pass > 1 { app.swipeUp() }
            let visible = settled(expected)
            for problem in problems(visible, expected) { XCTFail(problem, file: file, line: line) }
            for (index, entry) in visible.enumerated() where !entry.heading && expected[entry.name] != nil {
                if visible[..<index].contains(where: \.heading) { placed.insert(entry.name) }
            }
        }
        XCTAssertEqual(placed, Set(expected.keys), "the rows seen under a heading", file: file, line: line)
        if expected.values.contains("Run out") {
            // The heading itself, not the Run out count box over the list (#286).
            let shown = { self.onScreen().contains { $0.heading && $0.name == "Run out" } }
            for _ in 0..<4 where !shown() { app.swipeUp() }
            XCTAssertTrue(shown(), "the Run out heading", file: file, line: line)
        }
    }

    private typealias Entry = (name: String, heading: Bool, frame: CGRect)

    /// What's on screen once the move's animation and the scroll have settled: snapshots of the
    /// tree until two in a row agree and show `expected` laid out, or five seconds pass (then the
    /// last, for the checks to report). A fixed 1.5 s pause stood here; on a slow CI simulator
    /// each one that ran out also cost XCTest's failure triage (up to 20 s), and with 24 of them
    /// `testSwipeMovesRedrawTheList` ran past its five minutes (2026-12-01, 12-04, 12-16).
    private func settled(_ expected: [String: String], within: TimeInterval = 5) -> [Entry] {
        let deadline = Date().addingTimeInterval(within)
        var last = onScreen()
        while Date() < deadline {
            let next = onScreen()
            let still = next.count == last.count
                && zip(next, last).allSatisfy { $0.name == $1.name && $0.frame == $1.frame }
            if still && problems(next, expected).isEmpty { return next }
            last = next
        }
        return last
    }

    /// What's wrong with the list as `visible` shows it: a gap tall enough to be a blank row, or a
    /// named row under the wrong heading (the nearest one above it). Rows off screen aren't judged.
    private func problems(_ visible: [Entry], _ expected: [String: String]) -> [String] {
        var found: [String] = []
        for (a, b) in zip(visible, visible.dropFirst()) where b.frame.minY - a.frame.maxY >= 30 {
            found.append("a blank row between \(a.name) and \(b.name)")
        }
        for (index, entry) in visible.enumerated() where !entry.heading {
            guard let want = expected[entry.name], let heading = visible[..<index].last(where: \.heading) else { continue }
            if heading.name != want { found.append("\(entry.name)'s heading: \(heading.name), not \(want)") }
        }
        return found
    }

    /// The headings and rows fully on screen, top to bottom, from one snapshot of the tree. Asking each element
    /// for `exists` and `frame` costs a round trip to the app every time: about a hundred per
    /// check, which took each test above to nine minutes on CI (#296).
    private func onScreen() -> [Entry] {
        guard let root = try? app.snapshot() else { return [] }
        var found: [Entry] = []
        var seen = Set<String>()
        func visit(_ node: XCUIElementSnapshot) {
            // The count boxes over the list (#286) read "Run out" too: not a heading.
            if node.identifier.hasPrefix("pantryCount-") { return }
            // The first match of each, in tree order, as `firstMatch` took it.
            if node.elementType == .staticText, headings.contains(node.label), seen.insert(node.label).inserted {
                if root.frame.contains(node.frame) { found.append((node.label, true, node.frame)) }
            } else if node.elementType == .button,
                      let item = items.first(where: { node.label.hasPrefix("\($0), ") }), seen.insert(item).inserted {
                if root.frame.contains(node.frame) { found.append((item, false, node.frame)) }
            }
            node.children.forEach(visit)
        }
        visit(root)
        return found.sorted { $0.frame.minY < $1.frame.minY }
    }
}

