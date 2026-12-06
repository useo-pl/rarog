@testable import RarogUI
import UIKit
import XCTest

/// The message field's keyboard on demand on a real `SessionViewController` (`ComposerView+Keyboard`,
/// `SessionViewController+KeyboardOnDemand`): under the dictation-first rule the field's input view is an empty view,
/// so focus gives a caret and no keyboard; the keyboard button asks for the system keyboard and gives it back, the
/// focus and caret kept; the request ends with the focus; a hardware keyboard or the iPad keeps the system keyboard.
/// The test host shows no keyboard, so the tests read the input view; the keyboard itself is
/// `KeyboardOnDemandUITests`. Owner: message field.
@MainActor
final class ComposerKeyboardOnDemandTests: XCTestCase {
  private typealias Fixture = CommandSuggestionsKeysTests.Fixture

  /// The session screen on a phone without a hardware keyboard, the field without focus. The simulator reports the
  /// Mac's keyboard (`GCKeyboard`) at some moment of the test process, so the reading is pinned.
  private func screen(hardwareKeyboard: Bool = false, idiom: UIUserInterfaceIdiom = .phone) throws -> Fixture {
    let fixture = try Fixture(state: "waiting-input")
    fixture.composer.textView.resignFirstResponder()
    fixture.controller.traitOverrides.userInterfaceIdiom = idiom
    fixture.controller.updateTraitsIfNeeded()
    fixture.controller.hardwareKeyboard = { hardwareKeyboard }
    fixture.controller.keyboardRuleChanged()
    return fixture
  }

  private func field(_ fixture: Fixture) -> ComposerTextView { fixture.composer.textView }

  private func keyboardButton(_ fixture: Fixture) -> UIButton { fixture.composer.floatingRow.keyboard }

  /// Under the rule: no keyboard on focus. The keyboard button asks for it and gives it back; the field keeps its
  /// focus and caret both ways.
  func testFocusHasNoKeyboardAndTheButtonSwapsWithTheCaretKept() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = field(fixture)
    fixture.composer.text = "one two three"
    XCTAssertTrue(field.becomeFirstResponder(), "the field takes focus")
    XCTAssertNotNil(field.inputView, "focus under the rule: the empty input view, no keyboard")
    field.selectedRange = NSRange(location: 4, length: 0)

    keyboardButton(fixture).sendActions(for: .primaryActionTriggered)
    XCTAssertNil(field.inputView, "the button asks for the system keyboard")
    XCTAssertTrue(field.isFirstResponder, "focus kept")
    XCTAssertEqual(field.selectedRange, NSRange(location: 4, length: 0), "caret kept")

    keyboardButton(fixture).sendActions(for: .primaryActionTriggered)
    XCTAssertNotNil(field.inputView, "again: the keyboard goes down")
    XCTAssertTrue(field.isFirstResponder, "focus kept")
    XCTAssertEqual(field.selectedRange, NSRange(location: 4, length: 0), "caret kept")
  }

  /// The button on a field without focus gives it focus with the keyboard (the strip of a folded phone stands also
  /// while the field has none).
  func testButtonOnAnUnfocusedFieldFocusesItWithTheKeyboard() throws {
    let fixture = try screen()
    defer { fixture.close() }
    XCTAssertFalse(field(fixture).isFirstResponder)
    fixture.composer.toggleKeyboard()
    XCTAssertTrue(field(fixture).isFirstResponder, "the field takes focus")
    XCTAssertNil(field(fixture).inputView, "with the system keyboard")
  }

  /// The request lasts one focus: after the field lost focus with the keyboard up, focus from code (Send, a queue
  /// take-back, a card's keys, a drawer giving the keys back) brings no keyboard.
  func testFocusFromCodeAfterTheKeyboardWasUpBringsNone() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = field(fixture)
    fixture.composer.toggleKeyboard()
    XCTAssertNil(field.inputView, "the keyboard asked for")
    field.resignFirstResponder()
    XCTAssertNotNil(field.inputView, "focus lost: the empty input view back")
    XCTAssertTrue(field.becomeFirstResponder(), "focus from code")
    XCTAssertNotNil(field.inputView, "no keyboard")
  }

  /// The list's drawer opening over the screen lowers a requested keyboard; the field keeps its focus.
  func testListDrawerOpeningLowersTheKeyboard() throws {
    let fixture = try screen()
    defer { fixture.close() }
    fixture.composer.toggleKeyboard()
    XCTAssertNil(field(fixture).inputView)
    fixture.controller.listDrawerChanged(open: true)
    XCTAssertNotNil(field(fixture).inputView, "the drawer opened: no keyboard")
    XCTAssertTrue(field(fixture).isFirstResponder, "focus kept")
    fixture.controller.listDrawerChanged(open: false)
    XCTAssertNotNil(field(fixture).inputView, "the drawer closed: still no keyboard")
  }

  /// A hardware keyboard connected while the field has focus without a keyboard: the system input view comes back at
  /// once; disconnected again, the field is back on the rule.
  func testHardwareKeyboardWhileFocusedRestoresTheSystemInputView() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let field = field(fixture)
    XCTAssertTrue(field.becomeFirstResponder())
    XCTAssertNotNil(field.inputView, "under the rule")
    fixture.controller.hardwareKeyboard = { true }
    fixture.controller.keyboardRuleChanged()
    XCTAssertNil(field.inputView, "a hardware keyboard: the system input view")
    XCTAssertTrue(field.isFirstResponder, "focus kept")
    let barButton = fixture.composer.actionBar.hideKeyboardButton
    XCTAssertFalse(barButton.isHidden, "the control row's button back")
    XCTAssertEqual(barButton.accessibilityLabel, UICopy.hideKeyboard, "it hides, as today")
    fixture.controller.hardwareKeyboard = { false }
    fixture.controller.keyboardRuleChanged()
    XCTAssertNotNil(field.inputView, "the keyboard disconnected: on demand again")
  }

  /// Outside the rule (a hardware keyboard, the iPad) the field has the system keyboard and the button takes the
  /// focus away, as before.
  func testOutsideTheRuleTheFieldKeepsTheSystemKeyboard() throws {
    for (hardware, idiom) in [(true, UIUserInterfaceIdiom.phone), (false, .pad)] {
      let fixture = try screen(hardwareKeyboard: hardware, idiom: idiom)
      defer { fixture.close() }
      let field = field(fixture)
      XCTAssertTrue(field.becomeFirstResponder())
      XCTAssertNil(field.inputView, "hardware keyboard \(hardware), \(idiom.rawValue): the system keyboard")
      fixture.composer.toggleKeyboard()
      XCTAssertFalse(field.isFirstResponder, "the button hides the keyboard by taking the focus away")
    }
  }

  /// Under the rule the button names what it does from the keyboard layout guide's reading.
  func testButtonFollowsTheKeyboardShownSignal() throws {
    let fixture = try screen()
    defer { fixture.close() }
    XCTAssertTrue(field(fixture).becomeFirstResponder())
    fixture.composer.systemKeyboardShown = false
    XCTAssertEqual(keyboardButton(fixture).accessibilityLabel, UICopy.showKeyboard)
    fixture.composer.systemKeyboardShown = true
    XCTAssertEqual(keyboardButton(fixture).accessibilityLabel, UICopy.hideKeyboard)
  }

  /// The header reads the screen's field (`ComposerKeyboardChrome`): offered under the rule, not with a hardware
  /// keyboard; the strip's button acts on the attached screen; an old screen's detach leaves a new one alone.
  func testChromeFollowsTheAttachedScreen() throws {
    let fixture = try screen()
    defer { fixture.close() }
    let chrome = ComposerKeyboardChrome()
    fixture.controller.keyboardChrome = chrome
    fixture.controller.attachKeyboardChrome()
    fixture.wait("offered") { chrome.available }
    XCTAssertFalse(chrome.shown, "the test host shows no keyboard")

    chrome.toggle()
    XCTAssertTrue(field(fixture).isFirstResponder, "the strip's button focuses the field")
    XCTAssertNil(field(fixture).inputView, "with the keyboard")

    fixture.controller.hardwareKeyboard = { true }
    fixture.controller.keyboardRuleChanged()
    fixture.wait("not offered with a hardware keyboard") { !chrome.available }

    let other = try screen()
    defer { other.close() }
    other.controller.keyboardChrome = chrome
    other.controller.attachKeyboardChrome()
    fixture.wait("the new screen's field") { chrome.available }
    fixture.controller.detachKeyboardChrome()
    XCTAssertTrue(chrome.available, "an old screen's detach leaves the new one")
    other.controller.detachKeyboardChrome()
    XCTAssertFalse(chrome.available, "detached")
  }
}
