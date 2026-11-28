@testable import RarogUI
import UIKit
import XCTest

/// Dictation into the message field on the real `ComposerView`: a focused field takes the dictated words at its caret
/// and the caret follows them; an unfocused field shows no caret, so the words go at its end. Owner: dictation.
@MainActor
final class ComposerDictationTests: XCTestCase {
  private func composer(_ text: String) -> (ComposerView, UIWindow) {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
    let composer = ComposerView(frame: CGRect(x: 0, y: 0, width: 390, height: 160))
    window.addSubview(composer)
    window.isHidden = false
    composer.text = text
    return (composer, window)
  }

  func testFocusedFieldTakesDictationAtCaretAndCaretFollows() {
    let (composer, window) = composer("Popraw testy")
    defer { window.isHidden = true }
    XCTAssertTrue(composer.textView.becomeFirstResponder(), "the field takes focus")
    composer.textView.selectedRange = NSRange(location: 7, length: 0)
    let binding = VoiceFieldBinding(target: composer)

    binding.show(VoiceBuffers(committed: "szybko"), final: false)
    XCTAssertEqual(composer.textView.text, "Popraw szybko testy")
    XCTAssertEqual(composer.textView.selectedRange, NSRange(location: 13, length: 0), "right after the last word")

    // The field reports typing through `onEdit` while it still knows the edited range, as the recording hears it.
    var rebased = false
    var edit: NSRange?
    composer.onEdit = {
      edit = composer.dictationEdit
      rebased = binding.fieldChanged()
    }
    // The keyboard asks the delegate before the edit; `insertText` from code does not, so the test asks it as UIKit
    // does.
    let field = composer.textView
    XCTAssertEqual(field.delegate?.textView?(field, shouldChangeTextIn: field.selectedRange, replacementText: ","), true)
    field.insertText(",")
    XCTAssertEqual(composer.textView.text, "Popraw szybko, testy", "a comma typed next sticks to the word")
    XCTAssertEqual(edit, NSRange(location: 13, length: 0), "the edit stands before the old text")
    XCTAssertTrue(rebased, "typing rebases the recording")
    binding.show(VoiceBuffers(committed: " i dobrze"), final: true)
    XCTAssertEqual(composer.textView.text, "Popraw szybko, i dobrze testy", "the rest goes in before the old text")
    XCTAssertEqual(composer.textView.selectedRange, NSRange(location: 23, length: 0))
  }

  func testUnfocusedFieldTakesDictationAtEnd() {
    let (composer, window) = composer("Popraw testy")
    defer { window.isHidden = true }
    composer.textView.selectedRange = NSRange(location: 6, length: 0)
    XCTAssertFalse(composer.textView.isFirstResponder)
    let binding = VoiceFieldBinding(target: composer)

    binding.show(VoiceBuffers(committed: "szybko"), final: true)
    XCTAssertEqual(composer.textView.text, "Popraw testy szybko")
  }
}
