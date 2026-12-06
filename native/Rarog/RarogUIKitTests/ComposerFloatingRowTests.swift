@testable import RarogUI
import UIKit
import UniformTypeIdentifiers
import XCTest

/// The message field's floating row on a real `SessionViewController` (`ComposerFloatingRow`,
/// `ComposerView+FloatingRow`): under keyboard on demand it stands over the card with Paste, Delete and Keyboard and
/// the control row loses its keyboard button; outside the rule (the iPad, a hardware keyboard) the row is gone and the
/// control row keeps its button. Delete removes what Backspace would and repeats while held; Paste routes the
/// pasteboard's items like the field's own paste. The real paste control and the keyboard:
/// `ComposerFloatingRowUITests`.
/// Owner: message field.
@MainActor
final class ComposerFloatingRowTests: XCTestCase {
  private typealias Fixture = CommandSuggestionsKeysTests.Fixture

  /// The session screen with the field focused; the simulator reports the Mac's keyboard at some moment of the test
  /// process, so the reading is pinned.
  private func screen(hardwareKeyboard: Bool = false, idiom: UIUserInterfaceIdiom = .phone) throws -> Fixture {
    let fixture = try Fixture(state: "waiting-input")
    fixture.controller.traitOverrides.userInterfaceIdiom = idiom
    fixture.controller.updateTraitsIfNeeded()
    fixture.controller.hardwareKeyboard = { hardwareKeyboard }
    fixture.controller.keyboardRuleChanged()
    fixture.controller.view.layoutIfNeeded()
    return fixture
  }

  private func row(_ fixture: Fixture) -> ComposerFloatingRow { fixture.composer.floatingRow }

  /// Under the rule the row stands over the card's trailing corner with all three buttons, and the control row has no
  /// keyboard button; a hardware keyboard and the iPad take the row away and give the control row its button back.
  func testRowUnderTheRuleAndTheBarButtonOutsideIt() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let composer = fixture.composer
    XCTAssertTrue(composer.textView.isFirstResponder)
    XCTAssertFalse(row(fixture).isHidden, "the row under the rule")
    for item in [row(fixture).paste, row(fixture).delete, row(fixture).keyboard] as [UIView] {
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
    XCTAssertTrue(row(fixture).paste.isHidden, "Paste hides")
    XCTAssertTrue(row(fixture).delete.isHidden, "Delete hides")
    XCTAssertFalse(row(fixture).keyboard.isHidden, "Keyboard stays")
    let list = fixture.composer.suggestionsView
    let keyboard = row(fixture).keyboard
    XCTAssertLessThanOrEqual(
      list.convert(list.bounds, to: nil).maxY, keyboard.convert(keyboard.bounds, to: nil).minY, "the list over the row")
    fixture.composer.text = ""
    XCTAssertFalse(row(fixture).paste.isHidden, "the list gone: Paste back")
    XCTAssertFalse(row(fixture).delete.isHidden, "and Delete")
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

  /// Paste through the paste control's target: text, an address, text before an address, an image to the strip; an
  /// item that fails to load changes nothing. The target takes text, addresses and attachments by their types.
  func testPasteRoutesItemsLikeTheFieldsPaste() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let target = row(fixture).pasteTarget
    let field = fixture.composer.textView

    fixture.composer.text = "see "
    field.selectedRange = NSRange(location: 4, length: 0)
    target.paste([NSItemProvider(object: "two words" as NSString)])
    fixture.wait("text at the caret") { fixture.composer.text == "see two words" }

    fixture.composer.text = ""
    target.paste([NSItemProvider(object: try XCTUnwrap(URL(string: "https://example.com/a%20b")) as NSURL)])
    fixture.wait("an address alone") { fixture.composer.text == "https://example.com/a%20b" }

    fixture.composer.text = ""
    let both = NSItemProvider(object: "https://example.com/a b" as NSString)
    both.registerObject(try XCTUnwrap(URL(string: "https://example.com/a%20b")) as NSURL, visibility: .all)
    target.paste([both])
    fixture.wait("text before an address") { fixture.composer.text == "https://example.com/a b" }

    fixture.composer.text = "kept"
    let denied = NSItemProvider()
    denied.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { done in
      done(nil, CocoaError(.userCancelled))
      return nil
    }
    XCTAssertTrue(target.canPaste([denied]), "a text item enables Paste")
    target.paste([denied])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.composer.text, "kept", "a denied paste changes nothing")

    let image = NSItemProvider(object: Self.image())
    XCTAssertTrue(target.canPaste([image]), "an image enables Paste")
    target.paste([image])
    fixture.wait("the image in the strip") { !fixture.composer.strip.isHidden }
    XCTAssertEqual(fixture.composer.text, "kept", "the text stays")

    XCTAssertFalse(target.canPaste([]), "an empty pasteboard")
    fixture.composer.isEditable = false
    target.paste([NSItemProvider(object: "x" as NSString)])
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    XCTAssertEqual(fixture.composer.text, "kept", "a field that takes no text takes no paste")
  }

  /// The band of the row beside its buttons passes a touch to the transcript; the buttons take theirs.
  func testBandBesideTheRowPassesTouchesToTheTranscript() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let view = fixture.controller.view!
    let keyboard = row(fixture).keyboard
    let paste = row(fixture).paste
    let onKeyboard = keyboard.convert(CGPoint(x: keyboard.bounds.midX, y: keyboard.bounds.midY), to: view)
    let hitKeyboard = try XCTUnwrap(view.hitTest(onKeyboard, with: nil))
    XCTAssertTrue(hitKeyboard.isDescendant(of: keyboard), "Keyboard takes its tap: \(hitKeyboard)")
    let beside = paste.convert(CGPoint(x: -60, y: paste.bounds.midY), to: view)
    let hit = try XCTUnwrap(view.hitTest(beside, with: nil))
    XCTAssertFalse(hit.isDescendant(of: fixture.composer), "beside the row: not the field (\(hit))")
    XCTAssertFalse(hit === fixture.controller.footStack, "nor the foot")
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

  private static func image() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }
  }
}
