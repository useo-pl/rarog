import Foundation
import RarogContract
@testable import RarogCore
@testable import RarogUI
import UIKit
import XCTest

/// Dictation into the message field on the real `ComposerView`: a focused field takes the dictated words at its caret
/// and the caret follows them; an unfocused field shows no caret, so the words go at its end. Under the dictation-first
/// rule (`DictationFirstPolicy`) the session screen keeps the dictation at the cursor while it records: a caret moved
/// mid-recording takes the rest there. Owner: dictation.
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

  /// A held dictation shortcut is one press: its key repeat would stop the recording it started half a second earlier.
  func testHeldDictationShortcutDoesNotRepeat() throws {
    let session = try SessionLayoutTests.makeSession(safeBottom: 0)
    defer { session.window.isHidden = true }
    let command = try XCTUnwrap(session.controller.voiceKeyCommands.first)
    XCTAssertEqual(command.repeatBehavior, .nonRepeatable)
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

  // MARK: - Dictation at the cursor on the session screen

  /// Apple speech: a caret moved mid-recording ends the dictated stretch where it stands, the recognition starts a new
  /// task, and the next words go in at the new caret. The voice agent offered or not, the field's selection reaches
  /// the dictation (the agent's own selection handler keeps the one before it).
  func testCaretMovedMidRecordingTakesTheRestThereOnApple() async throws {
    for agent in [false, true] {
      let screen = try Screen(route: .system, voiceAgent: agent)
      defer { screen.close() }
      let field = screen.composer.textView
      screen.composer.text = "A B"
      field.selectedRange = NSRange(location: 3, length: 0)
      screen.dictation.toggle()
      let first = try await screen.speechTask()
      first.partial("x")
      let shown = await waitUntil { field.text == "A B x" }
      XCTAssertTrue(shown, "agent \(agent): at the caret: \(field.text ?? "")")

      field.selectedRange = NSRange(location: 1, length: 0)
      let reopened = await waitUntil { screen.speech.task !== first }
      XCTAssertTrue(reopened, "agent \(agent): the caret move rebases the recognition")
      let second = try XCTUnwrap(screen.speech.task)
      XCTAssertTrue(first.cancelled, "agent \(agent): the old task goes")
      second.partial("y")
      let moved = await waitUntil { field.text == "A y B x" }
      XCTAssertTrue(moved, "agent \(agent): the rest at the new caret: \(field.text ?? "")")
      XCTAssertEqual(field.selectedRange, NSRange(location: 3, length: 0), "agent \(agent): the caret follows")
      try await screen.finish()
      XCTAssertEqual(field.text, "A y B x", "agent \(agent): the end keeps both stretches")
    }
  }

  /// The floating row's Delete and Paste mid-recording are edits at the caret: the dictated stretch ends there once,
  /// and the next words go in after the edit.
  func testFloatingRowEditsMidRecordingRebaseAtTheCaret() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let controller = screen.fixture.controller
    controller.traitOverrides.userInterfaceIdiom = .phone
    controller.updateTraitsIfNeeded()
    controller.keyboardRuleChanged()
    let row = screen.composer.floatingRow
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.selectedRange = NSRange(location: 3, length: 0)
    screen.dictation.toggle()
    let first = try await screen.speechTask()
    first.partial("xy")
    let shown = await waitUntil { field.text == "A B xy" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")

    row.delete.sendActions(for: .touchDown)
    row.delete.sendActions(for: .touchUpInside)
    XCTAssertEqual(field.text, "A B x", "Delete removes the last dictated character")
    let rebased = await waitUntil { screen.speech.task !== first }
    XCTAssertTrue(rebased, "Delete in the stretch rebases")
    let second = try XCTUnwrap(screen.speech.task)
    second.partial("z")
    let afterDelete = await waitUntil { field.text == "A B x z" }
    XCTAssertTrue(afterDelete, "the next words after the delete: \(field.text ?? "")")

    row.pasteboardItems = { [NSItemProvider(object: "Q" as NSString)] }
    row.paste.sendActions(for: .primaryActionTriggered)
    let pasted = await waitUntil { field.text == "A B x zQ" }
    XCTAssertTrue(pasted, "Paste at the caret in the stretch: \(field.text ?? "")")
    let third = await waitUntil { screen.speech.task !== second }
    XCTAssertTrue(third, "Paste rebases")
    try XCTUnwrap(screen.speech.task).partial("w")
    let afterPaste = await waitUntil { field.text == "A B x zQ w" }
    XCTAssertTrue(afterPaste, "the next words after the paste: \(field.text ?? "")")
    try await screen.finish()
  }

  /// Soniox: the same caret move cuts the stream, so the words after it go in at the new caret.
  func testCaretMovedMidRecordingTakesTheRestThereOnSoniox() async throws {
    let screen = try Screen(route: .soniox, voiceAgent: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.selectedRange = NSRange(location: 3, length: 0)
    screen.dictation.toggle()
    let socket = try await screen.socket()
    socket.message(#"{"tokens":[{"text":"x","is_final":true,"start_ms":0,"end_ms":300}]}"#)
    let shown = await waitUntil { field.text == "A B x" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")

    field.selectedRange = NSRange(location: 1, length: 0)
    // Soniox confirms the word it showed again after a pause: the cut keeps it out of the new stretch.
    socket.message(#"{"tokens":[{"text":"x","is_final":true,"start_ms":0,"end_ms":300}]}"#)
    socket.message(#"{"tokens":[{"text":" y","is_final":true,"start_ms":400,"end_ms":700}]}"#)
    let moved = await waitUntil { field.text == "A y B x" }
    XCTAssertTrue(moved, "the rest at the new caret: \(field.text ?? "")")
    XCTAssertEqual(field.selectedRange, NSRange(location: 3, length: 0), "the caret follows")
  }

  /// The dictation writes only its own stretch: the field reports each write with the stretch's range, never the
  /// whole field, and the text around it stays as it was.
  func testDictationReplacesOnlyItsStretch() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let composer = screen.composer
    let field = composer.textView
    composer.text = "Popraw testy"
    field.selectedRange = NSRange(location: 7, length: 0)
    var edits: [NSRange] = []
    let replace = composer.onReplace
    composer.onReplace = {
      if let edit = composer.dictationEdit { edits.append(edit) }
      replace?()
    }
    screen.dictation.toggle()
    let task = try await screen.speechTask()
    task.partial("szyb")
    task.partial("szybko")
    let shown = await waitUntil { field.text == "Popraw szybko testy" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    XCTAssertEqual(edits, [NSRange(location: 7, length: 0), NSRange(location: 7, length: 5)], "the stretch only")
    XCTAssertEqual(field.selectedRange, NSRange(location: 13, length: 0))
  }

  /// Typing at the caret mid-recording: the field reports the selection and the edit in UIKit's own order, and the
  /// recording rebases once, from the edit; the next words go in after the typed text.
  func testTypingMidRecordingRebasesOnceWhateverTheOrderOfSelectionAndEdit() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let composer = screen.composer
    let field = composer.textView
    composer.text = "A B"
    field.selectedRange = NSRange(location: 1, length: 0)
    var order: [String] = []
    let selection = composer.onSelectionChange
    composer.onSelectionChange = {
      order.append("selection")
      selection?()
    }
    let edit = composer.onEdit
    composer.onEdit = {
      order.append("edit")
      edit?()
    }
    screen.dictation.toggle()
    let first = try await screen.speechTask()
    first.partial("x")
    let shown = await waitUntil { field.text == "A x B" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    XCTAssertEqual(field.selectedRange, NSRange(location: 3, length: 0))

    order = []
    let asked = field.delegate?.textView?(field, shouldChangeTextIn: field.selectedRange, replacementText: ",")
    XCTAssertEqual(asked, true)
    field.insertText(",")
    XCTAssertEqual(Set(order), ["selection", "edit"], "both reported: \(order)")
    let second = try XCTUnwrap(screen.speech.task)
    XCTAssertTrue(second !== first, "the edit rebases")
    XCTAssertTrue(first.cancelled)
    second.partial("y")
    let next = await waitUntil { field.text == "A x, y B" }
    XCTAssertTrue(next, "after the typed comma: \(field.text ?? "")")
    XCTAssertTrue(screen.speech.task === second, "one rebase, not one per callback")
  }

  /// The field types its own punctuation into dictated text (a straight apostrophe becomes a curly one): that is
  /// still the recording's stretch, so the next results replace it instead of adding the whole dictation again.
  func testPunctuationTheFieldChangesInDictatedTextKeepsOneStretch() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.dictation.toggle()
    let task = try await screen.speechTask()
    let steps = ["It didn't", "It didn't re", "It didn't read -- \"so", "It didn't read -- \"so\" far"]
    for step in steps {
      task.partial(step)
      let last = step.split(separator: " ").last.map(String.init)?.filter(\.isLetter) ?? ""
      let shown = await waitUntil { (field.text ?? "").filter(\.isLetter).hasSuffix(last) }
      XCTAssertTrue(shown, "\(step): \(field.text ?? "")")
      XCTAssertEqual(
        (field.text ?? "").filter(\.isLetter), step.filter(\.isLetter), "\(step): \(field.text ?? "")")
      XCTAssertEqual(
        field.selectedRange, NSRange(location: (field.text as NSString).length, length: 0), "\(step): the caret follows")
    }
    XCTAssertTrue(screen.speech.task === task, "no rebase")
  }

  /// A drag of the caret over several places mid-recording rebases once: the stretch ends at the first move, and
  /// later moves only carry the empty new stretch along.
  func testCaretDragRebasesOnce() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.composer.text = "Ala ma kota"
    field.selectedRange = NSRange(location: 11, length: 0)
    screen.dictation.toggle()
    let first = try await screen.speechTask()
    first.partial("x")
    let shown = await waitUntil { field.text == "Ala ma kota x" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    field.selectedRange = NSRange(location: 8, length: 0)
    let second = try XCTUnwrap(screen.speech.task)
    XCTAssertTrue(second !== first, "the first move rebases")
    for location in [7, 6, 5, 3] { field.selectedRange = NSRange(location: location, length: 0) }
    XCTAssertTrue(screen.speech.task === second, "later moves do not reopen the recognition")
    second.partial(" y")
    let moved = await waitUntil { field.text == "Ala y ma kota x" }
    XCTAssertTrue(moved, "at the last caret: \(field.text ?? "")")
  }

  /// A recording that ends while the person holds a selection (Stop, Send, the microphone taken, the background)
  /// puts its last words in at the last place the caret stood, and the selection stays on the same text.
  func testEndingWithASelectionPutsTheLastWordsAtTheLastAnchor() async throws {
    for ending in Ending.allCases {
      let screen = try Screen(route: .system, voiceAgent: false)
      defer { screen.close() }
      let field = screen.composer.textView
      screen.composer.text = "A B"
      field.selectedRange = NSRange(location: 1, length: 0)
      screen.dictation.toggle()
      let task = try await screen.speechTask()
      task.partial("x")
      let shown = await waitUntil { field.text == "A x B" }
      XCTAssertTrue(shown, "\(ending): at the caret: \(field.text ?? "")")
      field.selectedRange = NSRange(location: 4, length: 1)
      XCTAssertTrue(screen.speech.task === task, "\(ending): a selection waits, nothing rebases")
      task.partial("x y")
      let grown = await waitUntil { field.text == "A x y B" }
      XCTAssertTrue(grown, "\(ending): the stretch keeps growing in place: \(field.text ?? "")")
      XCTAssertEqual(field.selectedRange, NSRange(location: 6, length: 1), "\(ending): the selection stays on B")
      task.tail = "x y z"
      switch ending {
      case .stop:
        screen.dictation.toggle()
      case .send:
        screen.composer.onSend?()
      case .microphoneTaken:
        task.partial("x y z")
        _ = await waitUntil { field.text == "A x y z B" }
        screen.dictation.handOff()
      case .background:
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
      }
      let ended = await waitUntil { !screen.dictation.isActive }
      XCTAssertTrue(ended, "\(ending): the recording ended")
      if ending == .background {
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
      }
      if ending == .send {
        let sent = await waitUntil { screen.fixture.calls.read(\.sends) == ["A x y z B"] }
        XCTAssertTrue(sent, "\(ending): the message: \(screen.fixture.calls.read(\.sends))")
        continue
      }
      XCTAssertEqual(field.text, "A x y z B", "\(ending): the last words at the last anchor")
      XCTAssertEqual(field.selectedRange, NSRange(location: 8, length: 1), "\(ending): the selection stays on B")
    }
  }

  /// Outside the dictation-first rule the field keeps today's rule: the caret the field had at the start, and a caret
  /// moved mid-recording changes nothing.
  func testOutsideTheRuleACaretMoveChangesNothing() async throws {
    let screen = try Screen(route: .system, voiceAgent: false, dictationFirst: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.selectedRange = NSRange(location: 3, length: 0)
    screen.dictation.toggle()
    let task = try await screen.speechTask()
    task.partial("x")
    let shown = await waitUntil { field.text == "A B x" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    field.selectedRange = NSRange(location: 1, length: 0)
    task.partial("x y")
    let grown = await waitUntil { field.text == "A B x y" }
    XCTAssertTrue(grown, "at the start's caret: \(field.text ?? "")")
    XCTAssertTrue(screen.speech.task === task, "no rebase")
  }

  /// The screen's own rule: a phone without a hardware keyboard keeps the dictation at the cursor; the same phone
  /// with a hardware keyboard keeps the caret of the start.
  func testTheScreensRuleFollowsThePhoneAndItsHardwareKeyboard() async throws {
    let screen = try Screen(route: .system, voiceAgent: false, dictationFirst: nil)
    defer { screen.close() }
    let controller = screen.fixture.controller
    controller.traitOverrides.userInterfaceIdiom = .phone
    controller.updateTraitsIfNeeded()
    controller.hardwareKeyboard = { false }
    XCTAssertTrue(controller.dictationFirst, "a phone without a hardware keyboard")
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.selectedRange = NSRange(location: 3, length: 0)
    screen.dictation.toggle()
    let first = try await screen.speechTask()
    first.partial("x")
    let shown = await waitUntil { field.text == "A B x" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    field.selectedRange = NSRange(location: 1, length: 0)
    XCTAssertTrue(screen.speech.task !== first, "at the cursor: the caret move rebases")
    try await screen.finish()

    controller.hardwareKeyboard = { true }
    XCTAssertFalse(controller.dictationFirst, "a hardware keyboard")
    field.selectedRange = NSRange(location: (field.text as NSString).length, length: 0)
    screen.dictation.toggle()
    let next = try await screen.speechTask()
    next.partial("z")
    let appended = await waitUntil { field.text?.hasSuffix(" z") == true }
    XCTAssertTrue(appended, "at the caret of the start: \(field.text ?? "")")
    field.selectedRange = NSRange(location: 1, length: 0)
    XCTAssertTrue(screen.speech.task === next, "the caret of the start: no rebase")
  }

  /// A recording started in a field without focus writes at its end; the field taking focus with its caret elsewhere
  /// takes the next words at that caret, though no selection change follows the focus.
  func testFocusTakenMidRecordingTakesTheRestAtTheCaret() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.resignFirstResponder()
    field.selectedRange = NSRange(location: 1, length: 0)
    screen.dictation.toggle()
    let first = try await screen.speechTask()
    first.partial("x")
    let shown = await waitUntil { field.text == "A B x" }
    XCTAssertTrue(shown, "an unfocused field: at the end: \(field.text ?? "")")
    XCTAssertTrue(field.becomeFirstResponder())
    XCTAssertEqual(field.selectedRange, NSRange(location: 1, length: 0), "the caret where it stood")
    let reopened = await waitUntil { screen.speech.task !== first }
    XCTAssertTrue(reopened, "the focus rebases the recognition")
    try XCTUnwrap(screen.speech.task).partial(" y")
    let moved = await waitUntil { field.text == "A y B x" }
    XCTAssertTrue(moved, "the rest at the caret: \(field.text ?? "")")
  }

  /// A caret moved while the recording finishes changes nothing: the last words go where the caret stood before,
  /// and the recognition keeps its task, so they are not lost.
  func testCaretMovedWhileFinishingKeepsTheLastWordsInPlace() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let field = screen.composer.textView
    screen.composer.text = "A B"
    field.selectedRange = NSRange(location: 3, length: 0)
    screen.dictation.toggle()
    let task = try await screen.speechTask()
    task.partial("x")
    let shown = await waitUntil { field.text == "A B x" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    task.holdsEnd = true
    task.tail = "x y"
    screen.dictation.toggle()
    let finishing = await waitUntil { task.audioEnded }
    XCTAssertTrue(finishing, "the recording finishes")
    field.selectedRange = NSRange(location: 1, length: 0)
    XCTAssertTrue(screen.speech.task === task, "no rebase while finishing")
    task.answerEnd()
    let ended = await waitUntil { !screen.dictation.isActive }
    XCTAssertTrue(ended, "the recording ended")
    XCTAssertEqual(field.text, "A B x y", "the last words in place")
    XCTAssertEqual(field.selectedRange, NSRange(location: 1, length: 0), "the caret where the person put it")
  }

  /// A field locked while the recording finishes (a decision, the end of the session) still takes the last words.
  func testLockedFieldTakesTheLastWords() async throws {
    let screen = try Screen(route: .system, voiceAgent: false)
    defer { screen.close() }
    let composer = screen.composer
    let field = composer.textView
    composer.text = "A B"
    field.selectedRange = NSRange(location: 1, length: 0)
    screen.dictation.toggle()
    let task = try await screen.speechTask()
    task.partial("x")
    let shown = await waitUntil { field.text == "A x B" }
    XCTAssertTrue(shown, "at the caret: \(field.text ?? "")")
    task.holdsEnd = true
    task.tail = "x y"
    // The session ends: the store locks the field, so every render of the screen keeps it locked. A lock set on the
    // view alone would come undone at the screen's next render (`renderComposer`), which may land before the last
    // words.
    try screen.state("done")
    let finishing = await waitUntil { task.audioEnded }
    XCTAssertTrue(finishing, "the lock ends the recording")
    XCTAssertFalse(composer.isEditable, "the store locked the field")
    var editableAtWrite: [Bool] = []
    let replace = composer.onReplace
    composer.onReplace = {
      editableAtWrite.append(field.isEditable)
      replace?()
    }
    task.answerEnd()
    let ended = await waitUntil { !screen.dictation.isActive }
    XCTAssertTrue(ended, "the recording ended")
    XCTAssertEqual(editableAtWrite.first, false, "the last words came into the locked field")
    XCTAssertEqual(field.text, "A x y B", "the last words in the locked field")
  }
}

/// How a recording ends while the person holds a selection.
private enum Ending: CaseIterable {
  case stop, send, microphoneTaken, background
}

/// The session screen (`CommandSuggestionsKeysTests.Fixture`, the field focused) whose dictation runs on the fakes,
/// with the dictation-first rule set as the test says (`nil`: the screen's own reading).
@MainActor
private final class Screen {
  let fixture: CommandSuggestionsKeysTests.Fixture
  private let fakes = SessionVoiceFakes()

  init(route: DictationChoice, voiceAgent: Bool, dictationFirst: Bool? = true) throws {
    fixture = try CommandSuggestionsKeysTests.Fixture(
      state: "waiting-input", voice: fakes.services(), routes: { $0.onVoiceToken = { voiceToken } })
    let store = fixture.store
    let version = #"{"version":"0.1.0","protocolVersion":3,"serverStartId":"test","voiceEnabled":true,"#
      + #""companionEnabled":true,"companionSpeech":true}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    store.attachDictation(.memory(sonioxAllowed: true, choice: route))
    if voiceAgent { store.voiceAgent.acceptConsent() }
    fixture.controller.renderVoiceAgent(store.state)
    XCTAssertEqual(
      fixture.controller.voiceAgentEntry(store.state) == .enabled, voiceAgent, "the voice agent offered: \(voiceAgent)")
    if let dictationFirst { dictation.dictationFirst = { dictationFirst } }
    // The dictation-first rule holds on a phone without a hardware keyboard. The simulator reports the Mac's keyboard
    // (`GCKeyboard`) a moment after the test process starts, so the screen's own reading changes mid-class. With that
    // keyboard, a field the test unfocuses leaves the keys to the screen, and the screen's next render hands them back
    // to the field (`claimKeyboardForCards`) before the first words.
    fixture.controller.hardwareKeyboard = { false }
  }

  var composer: ComposerView { fixture.controller.composer }
  var dictation: ComposerDictation { fixture.controller.dictation }
  var speech: RouteSpeech { fakes.speech }

  func speechTask() async throws -> RouteSpeechTask {
    let ready = await waitUntil { self.fakes.speech.task?.cancelled == false }
    XCTAssertTrue(ready, "a recognition task")
    return try XCTUnwrap(fakes.speech.task)
  }

  func socket() async throws -> RouteSocket {
    let ready = await waitUntil { self.fakes.sockets.last?.isOpen == true }
    XCTAssertTrue(ready, "the socket opened")
    return try XCTUnwrap(fakes.sockets.last)
  }

  /// The session's state changes on the server (`session-changed`).
  func state(_ state: String) throws {
    let session = #"""
      {"id":"s1","cwd":"/Users/demo/project","title":"project","state":"\#(state)",
       "stateSince":"2026-10-17T10:00:01.000Z","createdAt":"2026-10-17T10:00:00.000Z",
       "lastActivityAt":"2026-10-17T10:00:01.000Z"}
      """#
    try DecisionDockTests.frame(
      fixture.store, #"{"type":"session-changed","session":\#(session)}"#, source: .global)
  }

  /// The second tap ends the recording; waits for its end.
  func finish() async throws {
    dictation.toggle()
    let done = await waitUntil { !self.dictation.isActive }
    XCTAssertTrue(done, "the recording ended")
  }

  func close() {
    dictation.leave()
    fixture.close()
  }
}

private let voiceToken: VoiceToken = {
  let json = #"""
    {"apiKey":"snx_temp_test_a","expiresAt":"2026-08-23T12:00:00.000Z",
     "webSocketUri":"wss://stt-rt.eu.soniox.com/transcribe-websocket","model":"stt-rt-v6","maxSessionSeconds":900,
     "config":{"languageHints":["pl","en"],"audioFormat":"pcm_s16le","sampleRate":16000,"numChannels":1}}
    """#
  // swiftlint:disable:next force_try
  return try! JSONDecoder().decode(VoiceToken.self, from: Data(json.utf8))
}()

@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: @MainActor () -> Bool) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  while !condition() {
    if ContinuousClock.now > deadline { return false }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return true
}
