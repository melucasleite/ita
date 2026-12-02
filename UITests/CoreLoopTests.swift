import XCTest

/// Walks the core loop against the local Supabase stack.
/// Run `tools/dev/reset.sh` first so the farm is in its seeded state.
final class CoreLoopTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(as email: String, tab: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = ["MIKA_EMAIL": email, "MIKA_PASSWORD": "farmfarm", "MIKA_TAB": "\(tab)"]
        app.launch()
        return app
    }

    /// Saves a screenshot when /tmp/mika-shots exists (the simulator shares the Mac's disk).
    private func snap(_ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/mika-shots")
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }

    private func hearts(_ app: XCUIApplication) -> String {
        let chip = app.descendants(matching: .any)["hearts"]
        XCTAssertTrue(chip.waitForExistence(timeout: 15))
        return chip.label
    }

    // Tabs are opened by relaunching on them rather than by tapping the tab bar,
    // because the bar is not a standard tab bar on every device (it moves to the
    // side on an iPhone Duo).
    func testChoreHeartAndRewardLoop() {
        // The caretaker finishes a chore and is paid for it.
        var app = launch(as: "caretaker@mika.test", tab: 0)
        XCTAssertEqual(hearts(app), "10 hearts")
        app.terminate()
        app = launch(as: "caretaker@mika.test", tab: 1)
        let done = app.buttons["Mark done: Do the dishes"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        done.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Ita is happy'")).firstMatch
                .waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Mark done: Do the dishes"].exists)
        app.terminate()
        app = launch(as: "caretaker@mika.test", tab: 0)
        XCTAssertEqual(hearts(app), "20 hearts")

        // The keeper sees it finished and sends a heart.
        app.terminate()
        app = launch(as: "keeper@mika.test", tab: 1)
        let react = app.buttons["React to Do the dishes"]
        XCTAssertTrue(react.waitForExistence(timeout: 15))
        react.tap()
        let sendHeart = app.buttons["Send a heart"]
        XCTAssertTrue(sendHeart.waitForExistence(timeout: 5))
        sendHeart.tap()
        XCTAssertTrue(sendHeart.waitForNonExistence(timeout: 10))

        // The bonus lands, and the caretaker can now afford a reward.
        app.terminate()
        app = launch(as: "caretaker@mika.test", tab: 2)
        let redeemButtons = app.buttons.matching(identifier: "Redeem")
        XCTAssertTrue(redeemButtons.firstMatch.waitForExistence(timeout: 15))
        let before = redeemButtons.count
        redeemButtons.firstMatch.tap()
        // The confirmation adds one more "Redeem" button; it is the last in the hierarchy.
        let appeared = expectation(for: NSPredicate(format: "count == %d", before + 1), evaluatedWith: redeemButtons)
        wait(for: [appeared], timeout: 5)
        redeemButtons.element(boundBy: before).tap()
        XCTAssertTrue(app.staticTexts["YOUR COUPONS"].waitForExistence(timeout: 10))
        app.terminate()
        app = launch(as: "caretaker@mika.test", tab: 0)
        XCTAssertEqual(hearts(app), "15 hearts")
    }

    func testTappingAMetricExplainsIt() {
        for (email, expected) in [
            ("caretaker@mika.test", "Fill it by finishing chores"),
            ("keeper@mika.test", "Lucas fills it by finishing chores"),
        ] {
            let app = launch(as: email, tab: 0)
            let cozy = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Cozy,'")).firstMatch
            XCTAssertTrue(cozy.waitForExistence(timeout: 15))
            cozy.tap()
            XCTAssertTrue(
                app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch
                    .waitForExistence(timeout: 5))
            XCTAssertTrue(
                app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Full: Ita is snug'")).firstMatch.exists)
            snap("tooltip-\(email.prefix(6))")
            app.terminate()
        }

        let app = launch(as: "caretaker@mika.test", tab: 0)
        let chip = app.descendants(matching: .any)["hearts"]
        XCTAssertTrue(chip.waitForExistence(timeout: 15))
        chip.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Spend them in Rewards'")).firstMatch
                .waitForExistence(timeout: 5))
    }

    /// Finds a button, scrolling down for it if needed (grids only build what is on screen).
    private func button(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let element = app.buttons[label]
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.scrollViews.firstMatch.swipeUp(velocity: .slow)
        }
        return element
    }

    func testWardrobeDressesMikaOnBothPhones() {
        var app = launch(as: "caretaker@mika.test", tab: 0)
        XCTAssertTrue(app.descendants(matching: .any)["hearts"].waitForExistence(timeout: 15))
        button("Wardrobe", in: app).tap()

        // Top to bottom: charms, outfits, then what is built on the farm.
        button("Red Bow, Tap to wear", in: app).tap()
        XCTAssertTrue(app.buttons["Red Bow, On"].waitForExistence(timeout: 10))
        button("Farm Overalls, Tap to wear", in: app).tap()
        XCTAssertTrue(app.buttons["Farm Overalls, On"].waitForExistence(timeout: 10))
        snap("wardrobe")
        // Things above her level stay locked, and farm pieces are built rather than worn.
        XCTAssertFalse(button("Festival Dress, Level 24", in: app).isEnabled)
        XCTAssertTrue(button("Flower Bed, Built", in: app).exists)
        app.terminate()

        // The keeper's phone shows the same outfit, and can change it too.
        app = launch(as: "keeper@mika.test", tab: 0)
        XCTAssertTrue(app.descendants(matching: .any)["hearts"].waitForExistence(timeout: 15))
        button("Wardrobe", in: app).tap()
        button("Farm Overalls, On", in: app).tap()
        XCTAssertTrue(app.buttons["Farm Overalls, Tap to wear"].waitForExistence(timeout: 10))
    }

    func testKeeperSaysHowSheFeels() {
        // The keeper sets her own happiness, with a line about why.
        var app = launch(as: "keeper@mika.test", tab: 0)
        var panel = app.descendants(matching: .any)["happiness"]
        XCTAssertTrue(panel.waitForExistence(timeout: 15))
        XCTAssertEqual(panel.label, "My happiness, Tap to set")
        panel.tap()
        let happy = app.buttons["Happy"]
        XCTAssertTrue(happy.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        happy.tap()
        let why = app.textFields["Why? (optional)"]
        why.tap()
        why.typeText("Sunday pancakes")
        snap("happiness-sheet")
        app.buttons["Save"].tap()
        XCTAssertTrue(happy.waitForNonExistence(timeout: 10))
        XCTAssertEqual(panel.label, "My happiness, Happy, Sunday pancakes")
        app.terminate()

        // The caretaker sees it, and a tap explains that only she can move it.
        app = launch(as: "caretaker@mika.test", tab: 0)
        panel = app.descendants(matching: .any)["happiness"]
        XCTAssertTrue(panel.waitForExistence(timeout: 15))
        XCTAssertEqual(panel.label, "Mikaela's happiness, Happy, Sunday pancakes")
        panel.tap()
        XCTAssertTrue(app.staticTexts["Mikaela is feeling happy"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'chores cannot fill'")).firstMatch.exists)
        snap("happiness-caretaker")
    }

    func testUndoingAnAccidentalDone() {
        var app = launch(as: "caretaker@mika.test", tab: 0)
        let before = hearts(app)
        app.terminate()

        // A slip of the thumb, taken straight back from the toast.
        app = launch(as: "caretaker@mika.test", tab: 1)
        let done = app.buttons["Mark done: Take out the trash"]
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        done.tap()
        let undo = app.buttons["Undo: Take out the trash"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        snap("undo-toast")
        undo.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'back on the list'")).firstMatch
                .waitForExistence(timeout: 5))

        // Noticed later instead: the tick on the finished chore offers the same thing, after asking.
        done.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(undo.waitForNonExistence(timeout: 12))
        let tick = app.buttons["Finished: Take out the trash"]
        XCTAssertTrue(tick.exists)
        tick.tap()
        let undoIt = app.buttons["Undo it"]
        XCTAssertTrue(undoIt.waitForExistence(timeout: 5))
        snap("undo-confirm")
        undoIt.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        app.terminate()

        // Not a heart gained or lost.
        app = launch(as: "caretaker@mika.test", tab: 0)
        XCTAssertEqual(hearts(app), before)
        app.terminate()

        // The keeper sees it waiting again, and nothing in the diary says it was ever done.
        app = launch(as: "keeper@mika.test", tab: 1)
        XCTAssertTrue(app.staticTexts["Take out the trash"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["React to Take out the trash"].exists)
    }

    func testCaretakerEditsAndRemovesChores() {
        var app = launch(as: "caretaker@mika.test", tab: 1)
        XCTAssertTrue(app.buttons["Mark done: Tidy the living room"].waitForExistence(timeout: 15))

        // Under Routine, the caretaker has the same menu as the keeper. He renames a chore.
        app.buttons["Routine"].tap()
        let options = app.buttons["Options for Tidy the living room"]
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        snap("routine-caretaker")
        edit.tap()
        let title = app.textFields["Do the dishes"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Tidy the living room")
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Mikaela is told what you change'"))
                .firstMatch.exists)
        // A tap at its right-hand end puts the cursor after the last word.
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(" and hall")
        snap("edit-chore-caretaker")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Options for Tidy the living room and hall"].waitForExistence(timeout: 10))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Mark done: Tidy the living room and hall"].waitForExistence(timeout: 10))

        // A long press on the to-do list reaches the same chore, here to remove one.
        app.staticTexts["Water the plants"].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit chore"].waitForExistence(timeout: 5))
        let remove = app.buttons["Remove chore"]
        XCTAssertTrue(remove.exists)
        snap("todo-chore-menu")
        remove.tap()
        XCTAssertTrue(app.buttons["Mark done: Water the plants"].waitForNonExistence(timeout: 10))
        app.terminate()

        // The keeper's list shows both changes.
        app = launch(as: "keeper@mika.test", tab: 1)
        XCTAssertTrue(app.staticTexts["Tidy the living room and hall"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Water the plants"].exists)
    }

    func testCaretakerAddsAndEditsSpecialTasks() {
        var app = launch(as: "caretaker@mika.test", tab: 1)
        let add = app.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))

        // The caretaker has the Routine / Special choice now, and writes a special task of his own.
        add.tap()
        let special = app.buttons["Special"]
        XCTAssertTrue(special.waitForExistence(timeout: 5))
        special.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Mikaela is told'")).firstMatch
                .waitForExistence(timeout: 5))
        var title = app.textFields["Fix the squeaky door"]
        title.tap()
        title.typeText("Hang the shelf")
        snap("new-special-caretaker")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Mark done: Hang the shelf"].waitForExistence(timeout: 10))

        // A long press on it opens the same editor, filled in.
        app.staticTexts["Hang the shelf"].press(forDuration: 1.2)
        let edit = app.buttons["Edit task"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove"].exists)
        snap("todo-special-menu")
        edit.tap()
        XCTAssertTrue(app.staticTexts["Edit special task"].waitForExistence(timeout: 5))
        title = app.textFields["Fix the squeaky door"]
        XCTAssertEqual(title.value as? String, "Hang the shelf")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        title.typeText(" straight")
        snap("edit-special-caretaker")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Mark done: Hang the shelf straight"].waitForExistence(timeout: 10))

        // The keeper's special task can be edited the same way.
        app.staticTexts["Fix the squeaky door"].press(forDuration: 1.2)
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        title = app.textFields["Fix the squeaky door"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Fix the squeaky door")
        app.buttons["Cancel"].tap()
        app.terminate()

        // The keeper sees his task, and can edit or remove it.
        app = launch(as: "keeper@mika.test", tab: 1)
        let his = app.staticTexts["Hang the shelf straight"]
        XCTAssertTrue(his.waitForExistence(timeout: 15))
        his.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Edit task"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Remove"].exists)
    }

    func testCaretakerRemovesAReward() {
        var app = launch(as: "caretaker@mika.test", tab: 2)
        let options = app.buttons["Options for Sleep-in Saturday"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        options.tap()
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        snap("reward-menu-caretaker")
        remove.tap()
        XCTAssertTrue(app.staticTexts["Sleep-in Saturday"].waitForNonExistence(timeout: 10))
        // The others are untouched, and his own wish can still be withdrawn.
        XCTAssertTrue(app.staticTexts["Pick the movie"].exists)
        XCTAssertTrue(app.buttons["Withdraw Guilt-free game night"].exists)
        app.terminate()

        // It is gone from the keeper's catalog too.
        app = launch(as: "keeper@mika.test", tab: 2)
        XCTAssertTrue(app.staticTexts["Pick the movie"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Sleep-in Saturday"].exists)
    }

    func testSignOutAndBackIn() {
        let app = launch(as: "caretaker@mika.test", tab: 3)
        let signOut = app.buttons["Sign out"]
        XCTAssertTrue(app.staticTexts["Our Farm"].waitForExistence(timeout: 15))
        for _ in 0..<12 where !signOut.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        signOut.tap()

        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText("keeper@mika.test")
        let password = app.secureTextFields["Password"]
        password.tap()
        password.typeText("farmfarm")
        app.buttons["Sign in"].tap()

        // Signed in as the other person, back on the Diary.
        XCTAssertTrue(app.staticTexts["Mikaela · Keeper"].waitForExistence(timeout: 15))
    }
}
