import Foundation
import Testing

@testable import RarogUI

// Dictation at the cursor under the dictation-first rule: one test per row of the anchor's rules and one per end of a
// recording with a selection held. Owner: dictation.

/// The field after applying a write the way the field does.
private func apply(_ write: DictationAnchor.Write?, to field: String) -> String {
  guard let write else { return field }
  return (field as NSString).replacingCharacters(in: write.range, with: write.replacement)
}

private func caretAt(_ location: Int) -> NSRange { NSRange(location: location, length: 0) }

@Suite("dictation at the cursor: the anchor's rules")
struct DictationAnchorTests {
  @Test("a recording in a focused field starts at its caret, with an empty stretch")
  func startFocused() {
    var anchor = DictationAnchor(field: "A B", caret: 1)
    #expect(anchor.segment == NSRange(location: 1, length: 0))
    let write = anchor.write("x", selection: caretAt(1))
    #expect(apply(write, to: "A B") == "A x B")
    #expect(write?.range == NSRange(location: 1, length: 0))
  }

  @Test("a recording in an unfocused field starts at its end")
  func startUnfocused() {
    var anchor = DictationAnchor(field: "A B", caret: nil)
    #expect(anchor.segment == NSRange(location: 3, length: 0))
    #expect(apply(anchor.write("x", selection: caretAt(0)), to: "A B") == "A B x")
  }

  @Test("words with the caret at the stretch's end replace only the stretch; the caret follows the words")
  func wordsReplaceTheStretch() {
    var anchor = DictationAnchor(field: "Popraw testy", caret: 7)
    let first = anchor.write("szyb", selection: caretAt(7))
    #expect(apply(first, to: "Popraw testy") == "Popraw szyb testy")
    #expect(first?.selection == caretAt(11), "before the space in front of the old text")
    let second = anchor.write("szybko", selection: caretAt(11))
    #expect(second?.range == NSRange(location: 7, length: 5), "the stretch with its space, nothing else")
    #expect(second?.replacement == "szybko ")
    #expect(second?.selection == caretAt(13))
    #expect(anchor.field == "Popraw szybko testy")
    #expect(anchor.write("szybko", selection: caretAt(13)) == nil, "the same words write nothing")
  }

  @Test("a hypothesis taken back shrinks the stretch, and its own spaces go with it")
  func hypothesisTakenBack() {
    var anchor = DictationAnchor(field: "A B", caret: 1)
    _ = anchor.write("x", selection: caretAt(1))
    let back = anchor.write("", selection: caretAt(3))
    #expect(back?.range == NSRange(location: 1, length: 2))
    #expect(apply(back, to: "A x B") == "A B")
    #expect(back?.selection == caretAt(1))
    #expect(anchor.segment == NSRange(location: 1, length: 0))
  }

  @Test("a caret moved elsewhere ends the stretch there and starts an empty one at the caret; the words go on there")
  func caretMoved() {
    var anchor = DictationAnchor(field: "A B", caret: 3)
    _ = anchor.write("x", selection: caretAt(3))
    #expect(anchor.field == "A B x")
    let rebase1 = anchor.moved(selection: caretAt(1), field: "A B x")
    #expect(rebase1, "the stretch had words: rebase")
    #expect(anchor.segment == NSRange(location: 1, length: 0))
    let next = anchor.write(" y", selection: caretAt(1))
    #expect(apply(next, to: "A B x") == "A y B x", "the words come with their own space after a rebase")
    #expect(next?.selection == caretAt(3))
  }

  @Test("a caret dragged over the field rebases once: later moves carry the empty stretch")
  func drag() {
    var anchor = DictationAnchor(field: "Ala ma kota", caret: nil)
    _ = anchor.write("x", selection: caretAt(11))
    let field = anchor.field
    let rebase2 = anchor.moved(selection: caretAt(8), field: field)
    #expect(rebase2)
    for place in [7, 6, 5, 3] {
      let rebase = anchor.moved(selection: caretAt(place), field: field)
      #expect(!rebase)
    }
    #expect(apply(anchor.write(" y", selection: caretAt(3)), to: field) == "Ala y ma kota x")
  }

  @Test("a selection that is not empty waits: the stretch keeps its place and the selection stays on its text")
  func selectionWaits() {
    var anchor = DictationAnchor(field: "A B C", caret: 1)
    _ = anchor.write("x", selection: caretAt(1))
    #expect(anchor.field == "A x B C")
    let selection = NSRange(location: 4, length: 1)
    let rebase3 = anchor.moved(selection: selection, field: "A x B C")
    #expect(!rebase3)
    let write = anchor.write("x y", selection: selection)
    #expect(apply(write, to: "A x B C") == "A x y B C")
    #expect(write?.selection == NSRange(location: 6, length: 1), "still on B")
    let rebase4 = anchor.moved(selection: caretAt(9), field: "A x y B C")
    #expect(rebase4, "collapsed elsewhere: the stretch ends")
  }

  @Test("a selection over the place of an empty stretch moves with the text after it")
  func selectionAtAnEmptyStretch() {
    var anchor = DictationAnchor(field: "A B C", caret: 2)
    let write = anchor.write("x", selection: NSRange(location: 2, length: 1))
    #expect(apply(write, to: "A B C") == "A x B C")
    #expect(write?.selection == NSRange(location: 4, length: 1), "still on B")
  }

  @Test("the dictation's own write and a caret at the end of its words change nothing")
  func ownWrite() {
    var anchor = DictationAnchor(field: "A", caret: nil)
    _ = anchor.write("x", selection: caretAt(1))
    let before = anchor
    let rebase5 = anchor.moved(selection: caretAt(3), field: "A x")
    #expect(!rebase5)
    let rebase6 = anchor.edited(field: "A x", edit: NSRange(location: 1, length: 0), selection: caretAt(3))
    #expect(!rebase6)
    #expect(anchor == before)
  }

  @Test("a selection reported before its edit waits for the edit, which settles the caret")
  func selectionBeforeItsEdit() {
    var anchor = DictationAnchor(field: "A B", caret: 1)
    _ = anchor.write("x", selection: caretAt(1))
    // Typing "," right after the words: the field already holds it when the selection reports first.
    let rebase7 = anchor.moved(selection: caretAt(4), field: "A x, B")
    #expect(!rebase7)
    #expect(anchor.segment == NSRange(location: 1, length: 2), "nothing moved yet")
    let rebase8 = anchor.edited(field: "A x, B", edit: NSRange(location: 3, length: 0), selection: caretAt(4))
    #expect(rebase8)
    #expect(anchor.segment == NSRange(location: 4, length: 0))
    let rebase9 = anchor.moved(selection: caretAt(4), field: "A x, B")
    #expect(!rebase9, "the selection after its edit: nothing")
    #expect(apply(anchor.write(" y", selection: caretAt(4)), to: "A x, B") == "A x, y B")
  }

  @Test("an edit before the stretch moves it; the caret at the words' end keeps the recording going without a rebase")
  func editBefore() {
    var anchor = DictationAnchor(field: "Alq ma", caret: nil)
    _ = anchor.write("kota", selection: caretAt(6))
    #expect(anchor.field == "Alq ma kota")
    // Autocorrection fixes an earlier word while the caret stays after the dictated words.
    let rebase = anchor.edited(field: "Ala ma kota", edit: NSRange(location: 2, length: 1), selection: caretAt(11))
    #expect(!rebase)
    #expect(anchor.segment == NSRange(location: 6, length: 5))
    #expect(apply(anchor.write("kota i psa", selection: caretAt(11)), to: "Ala ma kota") == "Ala ma kota i psa")
  }

  @Test("an edit before the stretch with the caret at the edit: the stretch moves, ends, and goes on at the caret")
  func editBeforeAtTheCaret() {
    var anchor = DictationAnchor(field: "A B", caret: nil)
    _ = anchor.write("x", selection: caretAt(3))
    let rebase10 = anchor.edited(field: "AZ B x", edit: NSRange(location: 1, length: 0), selection: caretAt(2))
    #expect(rebase10)
    #expect(anchor.segment == NSRange(location: 2, length: 0))
    #expect(apply(anchor.write(" y", selection: caretAt(2)), to: "AZ B x") == "AZ y B x")
  }

  @Test("backspace before an empty stretch keeps the recording at the caret without a rebase")
  func backspaceAtAnEmptyStretch() {
    var anchor = DictationAnchor(field: "AB C", caret: 2)
    let rebase11 = anchor.edited(field: "A C", edit: NSRange(location: 1, length: 1), selection: caretAt(1))
    #expect(!rebase11)
    #expect(anchor.segment == NSRange(location: 1, length: 0))
    #expect(apply(anchor.write("x", selection: caretAt(1)), to: "A C") == "A x C")
  }

  @Test("an edit touching the stretch ends it; the words go on at the caret")
  func editTouching() {
    var anchor = DictationAnchor(field: "A B", caret: 1)
    _ = anchor.write("dobrze", selection: caretAt(1))
    #expect(anchor.field == "A dobrze B")
    // The person deletes the last letter of a dictated word.
    let rebase12 = anchor.edited(field: "A dobrz B", edit: NSRange(location: 7, length: 1), selection: caretAt(7))
    #expect(rebase12)
    #expect(anchor.segment == NSRange(location: 7, length: 0))
    #expect(apply(anchor.write(" i", selection: caretAt(7)), to: "A dobrz B") == "A dobrz i B")
  }

  @Test("an edit after the stretch ends it; the words go on at the caret, never at the end of the field")
  func editAfter() {
    var anchor = DictationAnchor(field: "A B C", caret: 1)
    _ = anchor.write("x", selection: caretAt(1))
    #expect(anchor.field == "A x B C")
    let rebase13 = anchor.edited(field: "A x B! C", edit: NSRange(location: 5, length: 0), selection: caretAt(6))
    #expect(rebase13)
    #expect(anchor.segment == NSRange(location: 6, length: 0))
    #expect(apply(anchor.write(" y", selection: caretAt(6)), to: "A x B! C") == "A x B! y C")
  }

  @Test("text from code ends the stretch; the words go on at the caret, or at the end of an unfocused field")
  func replacedFromCode() {
    var focused = DictationAnchor(field: "A", caret: nil)
    _ = focused.write("x", selection: caretAt(1))
    let rebase14 = focused.edited(field: "Szkic B", edit: NSRange(location: 0, length: 3), selection: caretAt(5))
    #expect(rebase14)
    #expect(focused.segment == NSRange(location: 5, length: 0))
    var unfocused = DictationAnchor(field: "A", caret: nil)
    _ = unfocused.write("x", selection: caretAt(1))
    let rebase15 = unfocused.edited(field: "Szkic B", edit: nil, selection: nil)
    #expect(rebase15)
    #expect(unfocused.segment == NSRange(location: 7, length: 0))
  }

  @Test("a field without focus keeps its stretch in place when text before it changes")
  func focusLost() {
    var anchor = DictationAnchor(field: "A B", caret: 1)
    _ = anchor.write("x", selection: caretAt(1))
    let rebase16 = anchor.edited(field: "AA x B", edit: NSRange(location: 0, length: 0), selection: nil)
    #expect(!rebase16)
    #expect(anchor.segment == NSRange(location: 2, length: 2))
    #expect(apply(anchor.write("x y", selection: caretAt(0)), to: "AA x B") == "AA x y B")
  }

  @Test("separators: one space after a word for the first words, none after a space or at the start")
  func separators() {
    #expect(DictationAnchor.piece("x", head: "A", tail: "", fresh: true).text == " x")
    #expect(DictationAnchor.piece(" x", head: "A", tail: "", fresh: false).text == " x")
    #expect(DictationAnchor.piece(" x", head: "A ", tail: "", fresh: false).text == "x")
    #expect(DictationAnchor.piece(" x", head: "", tail: "B", fresh: false).text == "x ")
    #expect(DictationAnchor.piece("x", head: "A", tail: ".", fresh: true).text == " x", "punctuation stays glued")
    #expect(DictationAnchor.piece(" ", head: "A ", tail: "B", fresh: false).text == "", "only spaces: nothing")
  }

  @Test("a place inside a composed character moves to its start")
  func emoji() {
    var anchor = DictationAnchor(field: "a👍b", caret: 2)
    #expect(apply(anchor.write("x", selection: caretAt(2)), to: "a👍b") == "a x👍b")
  }

  /// Swift's `String ==` takes canonically equivalent text as equal although its UTF-16 places differ: compared that
  /// way, a decomposed "é" before the stretch composed into one unit goes unseen, the stretch keeps its old place and
  /// the next write replaces the text after it.
  @Test("a canonically equivalent edit before the stretch moves it; the text after the stretch stays")
  func canonicalEquivalence() {
    let decomposed = "e\u{301}B"
    var anchor = DictationAnchor(field: decomposed, caret: 2)
    let first = anchor.write("x", selection: caretAt(2))
    let written = apply(first, to: decomposed)
    #expect(Array(written.utf16) == Array("e\u{301} x B".utf16))
    #expect(anchor.segment == NSRange(location: 2, length: 3))
    let composed = "\u{E9} x B"
    let rebase = anchor.edited(field: composed, edit: NSRange(location: 0, length: 2), selection: nil)
    #expect(!rebase)
    #expect(anchor.segment == NSRange(location: 1, length: 3), "the stretch moves with the shorter prefix")
    let next = apply(anchor.write("x y", selection: caretAt(0)), to: composed)
    #expect(Array(next.utf16) == Array("\u{E9} x y B".utf16))
    let otherText = "\u{E9} x y B".decomposedStringWithCanonicalMapping
    let movedOnOtherText = anchor.moved(selection: caretAt(0), field: otherText)
    #expect(!movedOnOtherText, "a field whose UTF-16 differs from the anchor's waits for its edit")
  }
}

/// A message field as the binding sees it: text, selection, focus and the range writes.
@MainActor
final class FakeCursorField: DictationCursorTarget {
  private(set) var text: String
  var isComposing = false
  var dictationSelection: NSRange
  var dictationFocused = true
  private(set) var dictationEdit: NSRange?
  /// The ranges of the dictation's writes.
  private(set) var writes: [NSRange] = []
  var onReplace: (() -> Void)?
  /// The field stores what it is given with its own punctuation, as a text view with smart punctuation does.
  var smart: (String) -> String = { $0 }

  init(_ text: String, caret: Int) {
    self.text = text
    dictationSelection = NSRange(location: caret, length: 0)
  }

  /// The caret rule of the start writes the whole field; the binding at the cursor never calls it.
  func writeDictation(_ value: String, region: VoiceRegion) {
    replace(NSRange(location: 0, length: (text as NSString).length), with: value)
  }

  func replaceDictation(_ range: NSRange, with replacement: String, selection: NSRange) {
    writes.append(range)
    replace(range, with: smart(replacement))
    dictationSelection = selection
  }

  /// A change from code or the keyboard, reported with its range.
  func replace(_ range: NSRange, with replacement: String, caret: Int? = nil) {
    text = (text as NSString).replacingCharacters(in: range, with: replacement)
    if let caret { dictationSelection = NSRange(location: caret, length: 0) }
    dictationEdit = range
    onReplace?()
    dictationEdit = nil
  }
}

/// How a recording ends while the person holds a selection, as the message field's dictation drives the binding: the
/// second tap, Send and the background end with the recorder's final view; a microphone taken writes the hypothesis
/// as text.
enum CursorEnding: CaseIterable {
  case stop, send, background, microphoneTaken

  @MainActor
  func end(_ binding: DictationCursorBinding, _ buffers: VoiceBuffers) {
    switch self {
    case .stop, .send, .background: binding.show(buffers, final: true)
    case .microphoneTaken: binding.write(SonioxText.fold(buffers))
    }
  }
}

@MainActor
@Suite("dictation at the cursor: the binding to the field")
struct DictationCursorBindingTests {
  @Test(
    "a recording that ends while a selection is held puts its last words at the last place",
    arguments: CursorEnding.allCases)
  func endingWithASelection(ending: CursorEnding) {
    let field = FakeCursorField("A B", caret: 1)
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(committed: "x"), final: false)
    #expect(field.text == "A x B")
    field.dictationSelection = NSRange(location: 4, length: 1)
    #expect(!binding.selectionChanged(), "a selection waits")
    ending.end(binding, VoiceBuffers(committed: "x", provisional: " y"))
    #expect(field.text == "A x y B")
    #expect(field.dictationSelection == NSRange(location: 6, length: 1), "the selection stays on B")
  }

  @Test("the binding writes the stretch's range only and does not hear its own write")
  func rangeWrites() {
    let field = FakeCursorField("Popraw testy", caret: 7)
    let binding = DictationCursorBinding(target: field)
    var rebases = 0
    field.onReplace = { if binding.fieldChanged() { rebases += 1 } }
    binding.show(VoiceBuffers(provisional: "szyb"), final: false)
    binding.show(VoiceBuffers(provisional: "szybko"), final: false)
    #expect(field.text == "Popraw szybko testy")
    #expect(field.writes == [NSRange(location: 7, length: 0), NSRange(location: 7, length: 5)])
    #expect(rebases == 0)
    #expect(!binding.selectionChanged(), "the caret after the words")
  }

  @Test("a caret move in a focused field rebases; in an unfocused field it is not heard")
  func caretMoves() {
    let field = FakeCursorField("A B", caret: 3)
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(committed: "x"), final: false)
    field.dictationFocused = false
    field.dictationSelection = NSRange(location: 0, length: 0)
    #expect(!binding.selectionChanged(), "without focus the stretch stays")
    binding.show(VoiceBuffers(committed: "x y"), final: false)
    #expect(field.text == "A B x y")
    field.dictationFocused = true
    field.dictationSelection = NSRange(location: 1, length: 0)
    #expect(binding.selectionChanged())
    binding.show(VoiceBuffers(committed: " z"), final: false)
    #expect(field.text == "A z B x y")
  }

  @Test("typing mid-recording ends the stretch; the next words go in after the typed text")
  func typing() {
    let field = FakeCursorField("A B", caret: 1)
    let binding = DictationCursorBinding(target: field)
    var rebases = 0
    field.onReplace = { if binding.fieldChanged() { rebases += 1 } }
    binding.show(VoiceBuffers(committed: "x"), final: false)
    field.replace(NSRange(location: 3, length: 0), with: ",", caret: 4)
    #expect(rebases == 1)
    binding.show(VoiceBuffers(committed: " y"), final: false)
    #expect(field.text == "A x, y B")
  }

  @Test("punctuation the field changes in the dictated words stays in the stretch, between the text around it")
  func smartPunctuation() {
    let field = FakeCursorField("A B", caret: 1)
    field.smart = { $0.replacingOccurrences(of: "'", with: "’").replacingOccurrences(of: "--", with: "—") }
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(provisional: "didn't"), final: false)
    binding.show(VoiceBuffers(provisional: "didn't -- re"), final: false)
    #expect(field.text == "A didn’t — re B")
    #expect(field.dictationSelection == NSRange(location: 13, length: 0), "right after the last word")
    #expect(!binding.selectionChanged(), "the caret still follows the dictation")
    let writes = field.writes.count
    binding.show(VoiceBuffers(committed: "didn't -- re"), final: false)
    #expect(field.writes.count == writes, "the same words are not written again")
    field.dictationSelection = NSRange(location: 14, length: 1)
    binding.show(VoiceBuffers(committed: "didn't -- read -- it"), final: true)
    #expect(field.text == "A didn’t — read — it B")
    #expect(field.dictationSelection == NSRange(location: 21, length: 1), "the selection stays on B")
  }

  @Test("a selection inside the stretch stays on its word when the field shortens the punctuation before it")
  func selectionAfterShortenedPunctuation() {
    let field = FakeCursorField("A B", caret: 1)
    field.smart = { $0.replacingOccurrences(of: "--", with: "—") }
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(provisional: "xx cat"), final: false)
    field.dictationSelection = NSRange(location: 5, length: 3)
    binding.show(VoiceBuffers(provisional: "-- cat"), final: false)
    #expect(field.text == "A — cat B")
    #expect(field.dictationSelection == NSRange(location: 4, length: 3))
  }

  @Test("a change of the dictated words the field does not report never writes the dictation a second time")
  func unreportedChangeInTheStretch() {
    let field = FakeCursorField("A", caret: 1)
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(committed: "teh"), final: false)
    field.replace(NSRange(location: 2, length: 3), with: "the", caret: 5)
    binding.show(VoiceBuffers(committed: "teh cat"), final: true)
    #expect(field.text == "A teh cat")
  }

  /// The field composes a decomposed character before the stretch without reporting it. The binding's check that the
  /// anchor still sees the field must compare UTF-16: `String ==` takes the two as equal, and the write then replaces
  /// the stretch's old range in the shorter text, deleting what follows it.
  @Test("an unreported canonically equivalent change is seen before the write; the text after the stretch stays")
  func unreportedCanonicalChange() {
    let field = FakeCursorField("e\u{301}B", caret: 2)
    let binding = DictationCursorBinding(target: field)
    binding.show(VoiceBuffers(committed: "x"), final: false)
    #expect(Array(field.text.utf16) == Array("e\u{301} x B".utf16))
    field.replace(NSRange(location: 0, length: 2), with: "\u{E9}", caret: 3)
    binding.show(VoiceBuffers(committed: "x y"), final: false)
    #expect(Array(field.text.utf16) == Array("\u{E9} x y B".utf16), "the new word and the text around it: \(field.text)")
    #expect(field.writes.last != NSRange(location: 2, length: 3), "not the stretch's old range")
  }

  @Test("while a character is composed (IME) the words wait; the end of the recording writes them")
  func composing() {
    let field = FakeCursorField("A", caret: 1)
    let binding = DictationCursorBinding(target: field)
    field.isComposing = true
    binding.show(VoiceBuffers(committed: "x"), final: false)
    #expect(field.text == "A")
    binding.show(VoiceBuffers(committed: "x"), final: true)
    #expect(field.text == "A x")
  }
}
