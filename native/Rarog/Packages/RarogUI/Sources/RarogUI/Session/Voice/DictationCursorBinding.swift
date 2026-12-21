import Foundation

// The message field's recording under the dictation-first rule: the dictation at the cursor (`DictationAnchor`)
// glued to the field, next to the caret rule of the start (`VoiceFieldBinding`). Without UIKit, tested on macOS
// with a fake field. Owner: dictation.

/// One recording glued to its field, as the message field's dictation (`ComposerDictation`) drives it.
@MainActor
protocol DictationFieldBinding: AnyObject {
  /// The recorder's view in the field; while a character is composed (IME) only the end of the recording writes.
  func show(_ buffers: VoiceBuffers, final: Bool)
  /// Writes the buffers now (also a hypothesis made text when the microphone is taken).
  func write(_ buffers: VoiceBuffers)
  /// The field changed (typing, text from code). `true`: the recording starts from empty buffers
  /// (`VoiceRecorder.rebase`).
  func fieldChanged() -> Bool
  /// The field's caret or selection moved. `true`: the recording starts from empty buffers.
  func selectionChanged() -> Bool
}

extension VoiceFieldBinding: DictationFieldBinding {
  /// The caret of the start holds for the whole recording: a caret move changes nothing.
  func selectionChanged() -> Bool { false }
}

/// A field that takes the dictation at its cursor: the message field (`ComposerView`), a fake in tests.
@MainActor
protocol DictationCursorTarget: VoiceTextTarget {
  /// The field's selection in UTF-16 units, also while it has no focus.
  var dictationSelection: NSRange { get set }
  /// The field has focus: its caret shows, and a caret move is the person's.
  var dictationFocused: Bool { get }
  /// Writes `replacement` in place of `range` only, then sets `selection`. The field reports it as a change from code
  /// (`onReplace`) with that range; ``DictationCursorBinding`` recognizes its own write.
  func replaceDictation(_ range: NSRange, with replacement: String, selection: NSRange)
}

/// One recording at the cursor of its field (`DictationAnchor`): each write replaces only the recording's stretch,
/// a caret move or an edit ends the stretch and starts one at the caret.
@MainActor
final class DictationCursorBinding: DictationFieldBinding {
  /// Weak: the field belongs to the screen; a recording without its field writes nothing.
  private weak var target: (any DictationCursorTarget)?
  private var anchor: DictationAnchor
  /// A dictation write runs: the field's reports of this moment are the dictation's own.
  private var writing = false

  init(target: any DictationCursorTarget) {
    self.target = target
    anchor = DictationAnchor(
      field: target.text, caret: target.dictationFocused ? target.dictationSelection.location : nil)
  }

  func show(_ buffers: VoiceBuffers, final: Bool) {
    guard let target, !target.isComposing || final else { return }
    write(buffers)
  }

  func write(_ buffers: VoiceBuffers) {
    guard let target else { return }
    // A change the field did not report is taken before the write, so the write never overwrites the text around the
    // stretch and never adds the whole dictation again.
    if !DictationAnchor.same(target.text, anchor.field) {
      _ = anchor.adopt(field: target.text, selection: target.dictationSelection)
    }
    guard let write = anchor.write(buffers.text, selection: target.dictationSelection) else { return }
    writing = true
    target.replaceDictation(write.range, with: write.replacement, selection: write.selection)
    if !DictationAnchor.same(target.text, anchor.field) {
      target.dictationSelection = anchor.adopt(field: target.text, selection: write.selection)
    }
    writing = false
  }

  func fieldChanged() -> Bool {
    guard !writing, let target else { return false }
    return anchor.edited(field: target.text, edit: target.dictationEdit, selection: focusedSelection)
  }

  func selectionChanged() -> Bool {
    guard !writing, let target, target.dictationFocused else { return false }
    return anchor.moved(selection: target.dictationSelection, field: target.text)
  }

  private var focusedSelection: NSRange? {
    guard let target, target.dictationFocused else { return nil }
    return target.dictationSelection
  }
}
