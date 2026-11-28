import Foundation
import Testing

@testable import RarogUI

@Suite("dictation at the caret")
struct VoiceFieldTextCaretTests {
  @Test("the dictation goes in at the caret, the text after it stays after the dictated words")
  func middle() {
    let field = VoiceFieldText(field: "Popraw testy", caret: 6)
    let buffers = VoiceBuffers(committed: "szybko")
    #expect(field.value(buffers) == "Popraw szybko testy")
    #expect(field.end(buffers) == 13)
  }

  @Test("a caret at the start: one space before the text that follows, none before punctuation")
  func separators() {
    #expect(VoiceFieldText(field: "testy", caret: 0).value(VoiceBuffers(committed: "Popraw")) == "Popraw testy")
    #expect(VoiceFieldText(field: "Zrób to.", caret: 7).value(VoiceBuffers(committed: "teraz")) == "Zrób to teraz.")
  }

  @Test("a caret at the end or no caret appends as before; nothing dictated leaves the field untouched")
  func end() {
    let buffers = VoiceBuffers(committed: "Dyktuję")
    #expect(VoiceFieldText(field: "Notatka", caret: 7).value(buffers) == "Notatka Dyktuję")
    #expect(VoiceFieldText(field: "Notatka").value(buffers) == "Notatka Dyktuję")
    let field = VoiceFieldText(field: "Popraw testy", caret: 6)
    #expect(field.value(.empty) == "Popraw testy")
    #expect(field.end(.empty) == 6)
  }

  @Test("a caret inside an emoji moves to the emoji's start")
  func emoji() {
    #expect(VoiceFieldText(field: "a👍b", caret: 2).value(VoiceBuffers(committed: "x")) == "a x👍b")
  }

  @Test("typing before the text after the caret keeps it there; an edit inside it sends the dictation to the end")
  func edits() {
    var field = VoiceFieldText(field: "Popraw testy", caret: 6)
    field.wrote(VoiceBuffers(committed: "szybko"))
    let before = field.edited(field: "Popraw szybko, testy", edit: NSRange(location: 13, length: 0))
    #expect(before)
    #expect(field.value(VoiceBuffers(committed: " i dobrze")) == "Popraw szybko, i dobrze testy")
    let inside = field.edited(field: "Popraw szybko, tests", edit: NSRange(location: 19, length: 1))
    #expect(inside)
    #expect(field.value(VoiceBuffers(committed: " dalej")) == "Popraw szybko, tests dalej")
  }

  @Test("the space the dictation put before the text after the caret stays out of the base after an edit")
  func gapAfterEdit() {
    var field = VoiceFieldText(field: "A tests", caret: 2)
    field.wrote(VoiceBuffers(provisional: "do"))
    #expect(field.written == "A do tests")
    let edited = field.edited(field: "B do tests", edit: NSRange(location: 0, length: 1))
    #expect(edited)
    #expect(field.value(VoiceBuffers(committed: "ing")) == "B doing tests", "a word cut by the edit goes on whole")
    #expect(field.end(VoiceBuffers(committed: "ing")) == 7)
  }

  @Test("the dictated words end before the space in front of the text after the caret")
  func endBeforeGap() {
    let field = VoiceFieldText(field: "Popraw testy", caret: 7)
    let buffers = VoiceBuffers(committed: "szybko")
    #expect(field.value(buffers) == "Popraw szybko testy")
    #expect(field.end(buffers) == 13)
  }

  @Test("replacing the text after the caret, even with the same ending, sends the dictation to the end")
  func suffixReplaced() {
    var field = VoiceFieldText(field: "Do it.", caret: 5)
    field.wrote(VoiceBuffers(committed: "now"))
    #expect(field.written == "Do it now.")
    let replaced = field.edited(field: "Do it now! Done.", edit: NSRange(location: 9, length: 1))
    #expect(replaced)
    #expect(field.value(VoiceBuffers(committed: " Next")) == "Do it now! Done. Next")
    var code = VoiceFieldText(field: "Do it.", caret: 5)
    code.wrote(VoiceBuffers(committed: "now"))
    let fromCode = code.edited(field: "Draft.", edit: NSRange(location: 0, length: 10))
    #expect(fromCode)
    #expect(code.value(VoiceBuffers(committed: " Next")) == "Draft. Next", "text from code replaces the whole field")
  }

  @Test("a caret at the end of the dictated words follows them, one before stays, one after moves with the text")
  func caret() {
    let region = VoiceRegion(oldEnd: 7, newEnd: 13)
    let move = { (old: NSRange) in voiceCaret(old: old, region: region, oldLength: 12, newLength: 19) }
    #expect(move(NSRange(location: 7, length: 0)) == NSRange(location: 13, length: 0))
    #expect(move(NSRange(location: 2, length: 1)) == NSRange(location: 2, length: 1))
    #expect(move(NSRange(location: 8, length: 2)) == NSRange(location: 15, length: 2))
    let shrink = VoiceRegion(oldEnd: 15, newEnd: 13)
    #expect(voiceCaret(old: NSRange(location: 15, length: 0), region: shrink, oldLength: 21, newLength: 19)
      == NSRange(location: 13, length: 0))
  }

  @MainActor
  @Test("the binding inserts at the field's caret and reports where the dictated text ends after each write")
  func binding() {
    let field = FakeField("Popraw testy")
    field.dictationCaret = 6
    let binding = VoiceFieldBinding(target: field)
    binding.show(VoiceBuffers(committed: "szybko"), final: false)
    #expect(field.text == "Popraw szybko testy")
    #expect(field.region == VoiceRegion(oldEnd: 6, newEnd: 13))
    binding.show(VoiceBuffers(committed: "szybko", provisional: " i"), final: false)
    #expect(field.text == "Popraw szybko i testy")
    #expect(field.region == VoiceRegion(oldEnd: 13, newEnd: 15))
  }
}

@Suite("dictation at the caret: the space before the text after it")
struct VoiceFieldTextGapTests {
  @Test("an empty recorder update between two typed characters keeps the dictation's space out of the base")
  func emptyUpdateBetweenEdits() {
    var field = VoiceFieldText(field: "A tests", caret: 2)
    field.wrote(VoiceBuffers(provisional: "do"))
    #expect(field.edited(field: "A do, tests", edit: NSRange(location: 4, length: 0)) == true)
    field.wrote(.empty)
    #expect(field.edited(field: "A do,x tests", edit: NSRange(location: 5, length: 0)) == true)
    #expect(field.value(VoiceBuffers(committed: " dalej")) == "A do,x dalej tests")
    #expect(field.start == 6)
  }

  @Test("a hypothesis taken back leaves no dictation space, so the person's own space stays in the base")
  func hypothesisTakenBack() {
    var field = VoiceFieldText(field: "A tests", caret: 2)
    field.wrote(VoiceBuffers(provisional: "do"))
    field.wrote(.empty)
    #expect(field.written == "A tests")
    #expect(field.edited(field: "AB tests", edit: NSRange(location: 1, length: 0)) == true)
    #expect(field.value(VoiceBuffers(committed: "x")) == "AB x tests")
  }
}
