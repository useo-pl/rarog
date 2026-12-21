@testable import RarogUI
import UIKit
import UniformTypeIdentifiers
import XCTest

/// The message field's floating row on a real `SessionViewController` (`ComposerFloatingRow`,
/// `ComposerView+FloatingRow`): under keyboard on demand it stands over the card with Search, Paste, Delete, Enter and
/// Keyboard and the control row loses its keyboard button; outside the rule (the iPad, a hardware keyboard) the row is
/// gone and the control row keeps its button. Delete removes what Backspace would and repeats while held; Enter
/// inserts a line break and never sends; Paste routes the pasteboard's items like the field's own paste; Search opens
/// the session search with the focus by the keyboard and leaves the field alone. The real pasteboard with its prompt
/// and the keyboard: `ComposerFloatingRowUITests`.
/// Owner: message field.
@MainActor
final class ComposerFloatingRowTests: XCTestCase {
  private typealias Fixture = CommandSuggestionsKeysTests.Fixture

  /// The session screen with the field focused and a session search, as the app gives it; the simulator reports the
  /// Mac's keyboard at some moment of the test process, so the reading is pinned.
  private func screen(hardwareKeyboard: Bool = false, idiom: UIUserInterfaceIdiom = .phone) throws -> Fixture {
    let fixture = try Fixture(state: "waiting-input")
    fixture.controller.search = SessionSearch()
    fixture.controller.installSessionSearch()
    fixture.controller.traitOverrides.userInterfaceIdiom = idiom
    fixture.controller.updateTraitsIfNeeded()
    fixture.controller.hardwareKeyboard = { hardwareKeyboard }
    fixture.controller.keyboardRuleChanged()
    fixture.controller.view.layoutIfNeeded()
    return fixture
  }

  private func row(_ fixture: Fixture) -> ComposerFloatingRow { fixture.composer.floatingRow }

  /// Under the rule the row stands over the card's trailing corner with all five buttons, and the control row has no
  /// keyboard button; a hardware keyboard and the iPad take the row away and give the control row its button back.
  func testRowUnderTheRuleAndTheBarButtonOutsideIt() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let composer = fixture.composer
    XCTAssertTrue(composer.textView.isFirstResponder)
    XCTAssertFalse(row(fixture).isHidden, "the row under the rule")
    let buttons = [row(fixture).search, row(fixture).paste, row(fixture).delete, row(fixture).enter, row(fixture).keyboard]
    for item in buttons as [UIView] {
      XCTAssertFalse(item.isHidden)
      XCTAssertGreaterThanOrEqual(item.bounds.width, 44, "a 44 pt target")
      XCTAssertGreaterThanOrEqual(item.bounds.height, 44, "a 44 pt target")
    }
    XCTAssertTrue(composer.actionBar.hideKeyboardButton.isHidden, "no keyboard button in the control row")
    let card = try XCTUnwrap(composer.textView.superview)
    let rowFrame = row(fixture).convert(row(fixture).bounds, to: composer)
    let cardFrame = card.convert(card.bounds, to: composer)
    XCTAssertLessThanOrEqual(rowFrame.maxY, cardFrame.minY, "over the card")
    XCTAssertEqual(rowFrame.maxX, cardFrame.maxX, accuracy: 0.5, "at its trailing corner")

    fixture.controller.hardwareKeyboard = { true }
    fixture.controller.keyboardRuleChanged()
    fixture.controller.view.layoutIfNeeded()
    XCTAssertTrue(row(fixture).isHidden, "a hardware keyboard: no row")
    XCTAssertFalse(composer.actionBar.hideKeyboardButton.isHidden, "the control row's button back")
    let atTop = card.convert(card.bounds, to: composer)
    XCTAssertEqual(atTop.minY, 0, accuracy: 0.5, "the card at the field's top again")

    let pad = try screen(idiom: .pad)
    defer { pad.close() }
    XCTAssertTrue(row(pad).isHidden, "the iPad: no row")
  }

  /// The row stands also without focus; a field that takes no text has none.
  func testRowFollowsTheFieldNotItsFocus() throws {
    let fixture = try screen()
    defer { fixture.close() }
    fixture.composer.textView.resignFirstResponder()
    XCTAssertFalse(row(fixture).isHidden, "without focus")
    fixture.composer.isEditable = false
    XCTAssertTrue(row(fixture).isHidden, "a field that takes no text")
    fixture.composer.isEditable = true
    XCTAssertFalse(row(fixture).isHidden)
  }

  /// With the command suggestions showing only Keyboard stays, and the list stands over the row.
  func testSuggestionsLeaveOnlyKeyboard() throws {
    let fixture = try screen()
    defer { fixture.close() }
    try fixture.type("/c")
    XCTAssertFalse(row(fixture).isHidden, "the row stays")
    XCTAssertTrue(row(fixture).search.isHidden, "Search hides")
    XCTAssertTrue(row(fixture).paste.isHidden, "Paste hides")
    XCTAssertTrue(row(fixture).delete.isHidden, "Delete hides")
    XCTAssertTrue(row(fixture).enter.isHidden, "Enter hides")
    XCTAssertFalse(row(fixture).keyboard.isHidden, "Keyboard stays")
    let list = fixture.composer.suggestionsView
    let keyboard = row(fixture).keyboard
    XCTAssertLessThanOrEqual(
      list.convert(list.bounds, to: nil).maxY, keyboard.convert(keyboard.bounds, to: nil).minY, "the list over the row")
    fixture.composer.text = ""
    XCTAssertFalse(row(fixture).search.isHidden, "the list gone: Search back")
    XCTAssertFalse(row(fixture).paste.isHidden, "and Paste")
    XCTAssertFalse(row(fixture).delete.isHidden, "and Delete")
    XCTAssertFalse(row(fixture).enter.isHidden, "and Enter")
  }

  /// Keyboard asks for the system keyboard and gives it back, the focus and the caret kept; it names what it does.
  func testKeyboardSwapsTheInputView() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = fixture.composer.textView
    fixture.composer.text = "one two"
    field.selectedRange = NSRange(location: 3, length: 0)
    XCTAssertNotNil(field.inputView, "no keyboard")
    XCTAssertEqual(row(fixture).keyboard.accessibilityLabel, UICopy.showKeyboard)
    row(fixture).keyboard.sendActions(for: .primaryActionTriggered)
    XCTAssertNil(field.inputView, "the system keyboard")
    XCTAssertEqual(field.selectedRange, NSRange(location: 3, length: 0), "caret kept")
    fixture.composer.systemKeyboardShown = true
    XCTAssertEqual(row(fixture).keyboard.accessibilityLabel, UICopy.hideKeyboard)
    row(fixture).keyboard.sendActions(for: .primaryActionTriggered)
    XCTAssertNotNil(field.inputView, "down again")
    XCTAssertTrue(field.isFirstResponder, "focus kept")
  }

  /// Delete removes one character, a whole emoji (joined and a flag) and a selection; undo brings each back.
  func testDeleteRemovesWhatBackspaceWouldAndUndoBringsItBack() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = fixture.composer.textView
    let cases: [(text: String, selection: NSRange, after: String)] = [
      ("abc", NSRange(location: 3, length: 0), "ab"),
      ("a👩‍👩‍👧b", NSRange(location: ("a👩‍👩‍👧" as NSString).length, length: 0), "ab"),
      ("x🇵🇱", NSRange(location: ("x🇵🇱" as NSString).length, length: 0), "x"),
      ("one two three", NSRange(location: 4, length: 4), "one three"),
      ("abc", NSRange(location: 0, length: 0), "abc"),
    ]
    for item in cases {
      fixture.composer.text = item.text
      field.undoManager?.removeAllActions()
      field.selectedRange = item.selection
      row(fixture).delete.sendActions(for: .touchDown)
      row(fixture).delete.sendActions(for: .touchUpInside)
      XCTAssertEqual(fixture.composer.text, item.after, "Delete in \(item.text)")
      guard item.after != item.text else { continue }
      let undo = try XCTUnwrap(field.undoManager)
      XCTAssertTrue(undo.canUndo, "undo for \(item.text)")
      undo.undo()
      XCTAssertEqual(fixture.composer.text, item.text, "undo after \(item.text)")
    }
  }

  /// Delete reports its edit like a key (the voice conversation and dictation follow the field by it).
  func testDeleteIsReportedAsAnEdit() throws {
    let fixture = try screen()
    defer { fixture.close() }
    fixture.composer.text = "abc"
    var edits: [NSRange] = []
    let previous = fixture.composer.onEdit
    fixture.composer.onEdit = {
      if let edit = fixture.composer.lastEdit { edits.append(edit.range) }
      previous?()
    }
    row(fixture).delete.sendActions(for: .touchDown)
    row(fixture).delete.sendActions(for: .touchUpInside)
    XCTAssertEqual(edits, [NSRange(location: 2, length: 1)])
  }

  /// A held Delete repeats; lifting the finger stops it, and so does the screen going away mid-hold.
  func testHeldDeleteRepeatsAndStops() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let row = row(fixture)
    row.repeatDelay = 0.05
    row.repeatInterval = 0.02
    fixture.composer.text = String(repeating: "a", count: 200)
    row.delete.sendActions(for: .touchDown)
    fixture.wait("several deletes") { fixture.composer.text.count <= 195 }
    row.delete.sendActions(for: .touchUpInside)
    XCTAssertFalse(row.repeating, "the finger lifted")
    let lifted = fixture.composer.text.count
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(fixture.composer.text.count, lifted, "no delete after the finger lifted")

    row.delete.sendActions(for: .touchDown)
    fixture.wait("repeating again") { row.repeating && fixture.composer.text.count < lifted - 1 }
    fixture.window.rootViewController = UIViewController()
    XCTAssertFalse(row.repeating, "the screen went away")
    let away = fixture.composer.text.count
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    XCTAssertEqual(fixture.composer.text.count, away, "no delete after the screen went away")
  }

  /// Paste's tap pastes the pasteboard's items the field's paste way: text, an address, text before an address, an
  /// image to the strip; an item that fails to load (a denied paste) and an empty pasteboard change nothing. A field
  /// that takes no text never reads the pasteboard. The real pasteboard and its prompt: `ComposerFloatingRowUITests`.
  func testPasteRoutesItemsLikeTheFieldsPaste() throws {
    let fixture = try screen()
    defer {
      fixture.close()
      // The pasted image lands on the process-wide shelf; a later test on the same session would see its strip.
      AttachmentShelf.shared.removeAll()
    }
    let row = row(fixture)
    let field = fixture.composer.textView
    var items: [NSItemProvider] = []
    var reads = 0
    row.pasteboardItems = {
      reads += 1
      return items
    }
    let tap = { (next: [NSItemProvider]) in
      items = next
      row.paste.sendActions(for: .primaryActionTriggered)
    }

    fixture.composer.text = "see "
    field.selectedRange = NSRange(location: 4, length: 0)
    tap([NSItemProvider(object: "two words" as NSString)])
    fixture.wait("text at the caret") { fixture.composer.text == "see two words" }

    fixture.composer.text = ""
    tap([NSItemProvider(object: try XCTUnwrap(URL(string: "https://example.com/a%20b")) as NSURL)])
    fixture.wait("an address alone") { fixture.composer.text == "https://example.com/a%20b" }

    fixture.composer.text = ""
    let both = NSItemProvider(object: "https://example.com/a b" as NSString)
    both.registerObject(try XCTUnwrap(URL(string: "https://example.com/a%20b")) as NSURL, visibility: .all)
    tap([both])
    fixture.wait("text before an address") { fixture.composer.text == "https://example.com/a b" }

    fixture.composer.text = "kept"
    let denied = NSItemProvider()
    denied.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { done in
      done(nil, CocoaError(.userCancelled))
      return nil
    }
    tap([denied])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.composer.text, "kept", "a denied paste changes nothing")

    tap([])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.composer.text, "kept", "an empty pasteboard changes nothing")

    tap([NSItemProvider(object: Self.image())])
    fixture.wait("the image in the strip") { !fixture.composer.strip.isHidden }
    XCTAssertEqual(fixture.composer.text, "kept", "the text stays")

    fixture.composer.isEditable = false
    let before = reads
    tap([NSItemProvider(object: "x" as NSString)])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.composer.text, "kept", "a field that takes no text takes no paste")
    XCTAssertEqual(reads, before, "and does not read the pasteboard")
  }

  /// The five buttons, Search, Paste, Delete, Enter and Keyboard from left to right, draw circles of one width,
  /// narrower than their touch targets, which stay at least 44 pt; the circles stand as far apart as the control row's
  /// buttons. At the folded Duo's width (466 pt) it draws the screen for the eye (`RAROG_SCREENSHOT_DIR`, the test's
  /// attachment).
  func testEqualCirclesInTouchTargets() throws {
    let fixture = try screen()
    defer { fixture.close() }
    fixture.window.frame.size.width = 466
    fixture.composer.text = "first line\nsecond line"
    // Long enough for the control row's keyboard button to finish its hide animation (0.2 s) before the drawing.
    for _ in 0..<4 {
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      fixture.controller.view.setNeedsLayout()
      fixture.controller.view.layoutIfNeeded()
    }
    try draw(fixture.window, name: "floating-row-466")
    let row = row(fixture)
    var widths: [CGFloat] = []
    let buttons = [row.search, row.paste, row.delete, row.enter, row.keyboard]
    let lefts = buttons.map { $0.convert($0.bounds, to: row).minX }
    XCTAssertEqual(lefts, lefts.sorted(), "Search, Paste, Delete, Enter, Keyboard from left to right")
    for button in buttons {
      let insets = try XCTUnwrap(button.configuration?.background.backgroundInsets, "\(button)")
      let circle = button.bounds.width - insets.leading - insets.trailing
      XCTAssertEqual(circle, button.bounds.height - insets.top - insets.bottom, "\(button): a circle")
      XCTAssertGreaterThanOrEqual(button.bounds.width, 44, "\(button): a 44 pt target")
      XCTAssertGreaterThanOrEqual(button.bounds.height, 44, "\(button): a 44 pt target")
      widths.append(circle)
    }
    XCTAssertEqual(widths, [32, 32, 32, 32, 32], "five 32 pt circles")
    let circles = buttons.map { $0.convert($0.bounds, to: row).insetBy(dx: ComposerFloatingRow.inset, dy: 0) }
    for (left, right) in zip(circles, circles.dropFirst()) {
      XCTAssertEqual(right.minX - left.maxX, fixture.composer.actionBar.spacing, accuracy: 0.5, "the control row's gap")
    }
  }

  /// Enter puts a line break in place of the caret or the selection, never sends, and names what it does.
  func testEnterBreaksTheLineAndNeverSends() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = fixture.composer.textView
    XCTAssertEqual(row(fixture).enter.accessibilityLabel, UICopy.newLine)
    let cases: [(text: String, selection: NSRange, after: String, caret: Int)] = [
      ("abc", NSRange(location: 2, length: 0), "ab\nc", 3),
      ("abcd", NSRange(location: 1, length: 2), "a\nd", 2),
    ]
    for item in cases {
      fixture.composer.text = item.text
      field.selectedRange = item.selection
      row(fixture).enter.sendActions(for: .primaryActionTriggered)
      XCTAssertEqual(fixture.composer.text, item.after, "Enter in \(item.text)")
      XCTAssertEqual(field.selectedRange, NSRange(location: item.caret, length: 0), "caret after the break")
    }
    // A send would reach the transport asynchronously.
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.calls.read(\.sendCalls), 0, "Enter never sends")
    XCTAssertEqual(fixture.composer.text, "a\nd", "the text stays in the field")
  }

  /// Enter on a field without focus gives it focus with the keyboard still down and breaks the line at its caret.
  func testEnterOnAnUnfocusedFieldKeepsTheKeyboardDown() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = fixture.composer.textView
    fixture.composer.text = "abc"
    field.selectedRange = NSRange(location: 3, length: 0)
    field.resignFirstResponder()
    row(fixture).enter.sendActions(for: .primaryActionTriggered)
    XCTAssertTrue(field.isFirstResponder, "focus")
    XCTAssertNotNil(field.inputView, "no keyboard")
    XCTAssertEqual(fixture.composer.text, "abc\n")
  }

  /// The band of the row beside its buttons passes a touch to the transcript; the buttons take theirs.
  func testBandBesideTheRowPassesTouchesToTheTranscript() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let view = fixture.controller.view!
    let keyboard = row(fixture).keyboard
    let first = row(fixture).search
    let onKeyboard = keyboard.convert(CGPoint(x: keyboard.bounds.midX, y: keyboard.bounds.midY), to: view)
    let hitKeyboard = try XCTUnwrap(view.hitTest(onKeyboard, with: nil))
    XCTAssertTrue(hitKeyboard.isDescendant(of: keyboard), "Keyboard takes its tap: \(hitKeyboard)")
    let beside = first.convert(CGPoint(x: -60, y: first.bounds.midY), to: view)
    let hit = try XCTUnwrap(view.hitTest(beside, with: nil))
    XCTAssertFalse(hit.isDescendant(of: fixture.composer), "beside the row: not the field (\(hit))")
    XCTAssertFalse(hit === fixture.controller.footStack, "nor the foot")
  }

  /// A touch 20 pt beside a button's centre, outside its drawn circle, reaches the button. That Paste then pastes:
  /// `ComposerFloatingRowUITests`.
  func testTouchBesideTheCircleReachesItsButton() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let view = fixture.controller.view!
    let row = row(fixture)
    for button in [row.search, row.paste, row.delete, row.enter, row.keyboard] as [UIControl] {
      for offset in [CGVector(dx: -20, dy: 0), CGVector(dx: 0, dy: 20), CGVector(dx: 0, dy: -20)] {
        let point = button.convert(
          CGPoint(x: button.bounds.midX + offset.dx, y: button.bounds.midY + offset.dy), to: view)
        let hit = try XCTUnwrap(view.hitTest(point, with: nil), "\(button) at \(offset)")
        XCTAssertTrue(hit.isDescendant(of: button), "\(offset) beside the circle reaches \(button): \(hit)")
      }
    }
  }

  /// Paste and Delete on a field without focus give it focus (no keyboard) and act at its caret.
  func testRowFocusesAnUnfocusedFieldWithoutTheKeyboard() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = fixture.composer.textView
    fixture.composer.text = "abc"
    field.resignFirstResponder()
    row(fixture).delete.sendActions(for: .touchDown)
    row(fixture).delete.sendActions(for: .touchUpInside)
    XCTAssertTrue(field.isFirstResponder, "focus")
    XCTAssertNotNil(field.inputView, "no keyboard")
    XCTAssertEqual(fixture.composer.text, "ab")
  }

  /// Search opens the session search over every project as the app hosts it. With the on-screen keyboard down the
  /// window's receiver takes the focus, so no keyboard comes; with it up the search field takes it. The message field
  /// keeps its draft and is not given the focus.
  func testSearchOpensTheWindowWithTheFocusByTheKeyboard() throws {
    for keyboardUp in [false, true] {
      let name = keyboardUp ? "keyboard up" : "keyboard down"
      let rig = try MainSplitViewTests.Rig(width: 402, height: 874, horizontal: .compact)
      defer { rig.close() }
      let session = try MainSplitViewTests.openSession(rig, state: "waiting-input")
      session.traitOverrides.userInterfaceIdiom = .phone
      session.updateTraitsIfNeeded()
      session.hardwareKeyboard = { false }
      session.keyboardRuleChanged()
      rig.spin()
      let composer = session.composer
      composer.text = "draft"
      if keyboardUp {
        composer.floatingRow.keyboard.sendActions(for: .primaryActionTriggered)
        composer.systemKeyboardShown = true
      }
      let search = composer.floatingRow.search
      XCTAssertFalse(search.isHidden, "\(name): Search in the row")
      XCTAssertEqual(search.accessibilityLabel, UICopy.shortcutSearch, "\(name): named like the list's magnifier")
      search.sendActions(for: .primaryActionTriggered)
      rig.spin()
      XCTAssertTrue(rig.search.windowShown, "\(name): the window")
      XCTAssertNil(rig.search.machine.scope, "\(name): over every project")
      let holder = MainSplitViewTests.keyHolder(in: rig.window)
      if keyboardUp {
        XCTAssertTrue(holder is SessionSearchTextField, "\(name): the search field: \(String(describing: holder))")
      } else {
        XCTAssertTrue(holder is SessionSearchKeyResponder, "\(name): the receiver: \(String(describing: holder))")
      }
      XCTAssertFalse(composer.textView.isFirstResponder, "\(name): the message field has no focus")
      XCTAssertEqual(composer.text, "draft", "\(name): the draft stays")
    }
  }

  private func draw(_ window: UIWindow, name: String) throws {
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    let attachment = XCTAttachment(image: image)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    if let dir = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"], !dir.isEmpty {
      let url = URL(fileURLWithPath: dir).appending(path: "\(name).png")
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try XCTUnwrap(image.pngData(), "PNG").write(to: url)
    }
  }

  private static func image() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }
  }
}
