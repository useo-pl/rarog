#if os(iOS)
@testable import RarogTerminal
import RarogUI
@preconcurrency import SwiftTerm
import Testing
import UIKit

// A surface whose keys something over the screen holds (`keysHeld`, a drawer over the terminal): nothing the user types
// leaves it, also what SwiftTerm encodes and repeats itself, while the emulator's own bytes (replies to the program's
// queries, focus reports) still go out. Synthetic bytes. Owner: terminal.

@MainActor
// Serialized like the arrow series tests: scene and keyboard notifications are global.
@Suite("terminal: a surface with its keys held sends only the emulator's own bytes (iOS)", .serialized)
struct SwiftTermSurfaceKeysHeldTests {
  private final class Recorder {
    var sent: [String] = []
    var ends: [TerminalKeyRepeatEnd] = []
    var held: Bool

    init(held: Bool) { self.held = held }
  }

  /// A surface in a window whose keys are held while `recorder.held` says so, wired through the protocol like the
  /// screen wires it; a short arrow beat (30 ms pause, then every 10 ms) and `GCKeyboard` "unknown".
  private func hosted(held: Bool) -> (SwiftTermSurface, Recorder, UIWindow) {
    let surface = makeSurface()
    let recorder = Recorder(held: held)
    let terminal: any TerminalSurface = surface
    terminal.onInput = { recorder.sent.append($0) }
    terminal.onKeyRepeatEnded = { recorder.ends.append($0) }
    terminal.keysHeld = { recorder.held }
    surface.keyRepeatTiming = (delay: .milliseconds(30), interval: .milliseconds(10), ceiling: .seconds(5))
    surface.keyIsPressed = { _ in nil }
    return (surface, recorder, host(surface))
  }

  /// Backspace and a letter from the keyboard, a key SwiftTerm encodes itself (its own key repeat sends the same way)
  /// and Home from a hardware keyboard, which the surface sends itself.
  private func type(on surface: SwiftTermSurface) {
    surface.deleteBackward()
    surface.insertText("a")
    surface.send(txt: "\u{1B}[15~")
    surface.pressesBegan([HardwarePress(.keyboardHome)], with: nil)
  }

  @Test("keys held: Backspace, a letter, a key SwiftTerm encodes and Home put nothing on `onInput`")
  func typingGoesNowhere() {
    let (surface, recorder, window) = hosted(held: true)
    defer { window.isHidden = true }
    type(on: surface)
    #expect(recorder.sent.isEmpty, "\(recorder.sent)")
  }

  @Test("keys not held: the same input goes out")
  func typingGoesOut() {
    let (surface, recorder, window) = hosted(held: false)
    defer { window.isHidden = true }
    type(on: surface)
    #expect(recorder.sent == ["\u{7F}", "a", "\u{1B}[15~", "\u{1B}OH"])
  }

  // A notification from another suite can stop a series first, so the tests below check what went out and the count
  // of repeats, not the stop's reason.
  @Test("a series started before the keys are held stops at its next beat, with nothing more sent")
  func seriesStopsWhenHeld() async {
    let (surface, recorder, window) = hosted(held: false)
    defer { window.isHidden = true }
    surface.beginArrowRepeat(keyCode: .keyboardDownArrow, bytes: "\u{1B}[B")
    recorder.held = true
    await waitUntil { surface.arrowRepeat == nil }
    #expect(surface.arrowRepeat == nil, "the series stopped")
    #expect(recorder.sent == ["\u{1B}[B"], "only the press before the cover: \(recorder.sent)")
    #expect(recorder.ends.count == 1)
    #expect(recorder.ends.first?.repeats == 0)
  }

  @Test("an arrow pressed while the keys are held sends nothing, and its series stops at the first beat")
  func arrowWhileHeldSendsNothing() async {
    let (surface, recorder, window) = hosted(held: true)
    defer { window.isHidden = true }
    surface.beginArrowRepeat(keyCode: .keyboardUpArrow, bytes: "\u{1B}[A")
    await waitUntil { surface.arrowRepeat == nil }
    #expect(surface.arrowRepeat == nil, "the series stopped")
    #expect(recorder.sent.isEmpty, "\(recorder.sent)")
    #expect(recorder.ends.first?.repeats == 0)
  }

  @Test("keys held: the emulator's reply to a cursor position query goes out, a letter after it does not")
  func emulatorReplyGoesOut() {
    let (surface, recorder, window) = hosted(held: true)
    defer { window.isHidden = true }
    surface.feed(Data("abc\u{1B}[6n".utf8))
    surface.insertText("x")
    #expect(recorder.sent == ["\u{1B}[1;4R"], "the cursor stands in row 1, column 4")
  }

  @Test("keys held: the focus-out report the program asked for goes out when the surface gives up the keys")
  func focusOutGoesOut() throws {
    let (surface, recorder, window) = hosted(held: false)
    defer { window.isHidden = true }
    window.makeKeyAndVisible()
    try #require(surface.becomeFirstResponder(), "the surface holds the keys")
    surface.feed(Data("\u{1B}[?1004h".utf8))
    #expect(recorder.sent == ["\u{1B}[I"], "the program asked for focus reports and got the current focus")
    recorder.sent.removeAll()
    recorder.held = true
    #expect(surface.resignFirstResponder())
    #expect(recorder.sent == ["\u{1B}[O"])
  }

  /// SwiftTerm's text input as the keyboard sees it through `UITextInput`: the text it keeps of what was typed (it
  /// composes the next letters with it), the caret in it and whether a composition is marked.
  private struct TextInput: Equatable {
    let text: String?
    let caret: Int?
    let marked: Bool

    init(_ text: String?, caret: Int?, marked: Bool = false) {
      self.text = text
      self.caret = caret
      self.marked = marked
    }

    @MainActor init(of surface: SwiftTermSurface) {
      let document = surface.textRange(from: surface.beginningOfDocument, to: surface.endOfDocument)
      let caret = surface.selectedTextRange.map { surface.offset(from: surface.beginningOfDocument, to: $0.start) }
      self.init(document.flatMap { surface.text(in: $0) }, caret: caret, marked: surface.markedTextRange != nil)
    }
  }

  @Test("keys held: a letter and Backspace leave SwiftTerm's text input as the program has it")
  func textInputUntouched() {
    let (surface, recorder, window) = hosted(held: false)
    defer { window.isHidden = true }
    surface.insertText("ls")
    #expect(TextInput(of: surface) == TextInput("ls", caret: 2))
    recorder.held = true
    surface.deleteBackward()
    #expect(TextInput(of: surface) == TextInput("ls", caret: 2), "Backspace deletes nothing kept")
    surface.insertText("우")
    #expect(TextInput(of: surface) == TextInput("ls", caret: 2), "the letter is not kept")
    #expect(recorder.sent == ["ls"])
  }

  /// The keyboard commits a composition (`unmarkText`) under the cover: the program never gets it, so SwiftTerm keeps
  /// no trace of it, marked or committed, and the first Backspace after the cover costs the program one character,
  /// not one per composed letter.
  @Test("keys held: a composition committed under the cover is not kept; Backspace after the cover sends one")
  func compositionCommittedUnderTheCover() {
    let (surface, recorder, window) = hosted(held: false)
    defer { window.isHidden = true }
    surface.insertText("ls")
    surface.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
    #expect(TextInput(of: surface) == TextInput("lsかな", caret: 4, marked: true), "a composition is marked")
    recorder.held = true
    surface.unmarkText()
    #expect(TextInput(of: surface) == TextInput("ls", caret: 2))
    recorder.held = false
    surface.deleteBackward()
    #expect(recorder.sent == ["ls", "\u{7F}"])
  }
}

/// A hardware key press. `UIPress` and `UIKey` have no initializer for a given key, so the test subclasses both.
private final class HardwarePress: UIPress {
  private let hardwareKey: UIKey

  init(_ code: UIKeyboardHIDUsage) {
    hardwareKey = HardwareKey(code)
    super.init()
  }

  override var key: UIKey? { hardwareKey }
}

private final class HardwareKey: UIKey {
  private let code: UIKeyboardHIDUsage

  init(_ code: UIKeyboardHIDUsage) {
    self.code = code
    super.init()
  }

  required init?(coder: NSCoder) { nil }

  override var keyCode: UIKeyboardHIDUsage { code }
  override var modifierFlags: UIKeyModifierFlags { [] }
  override var characters: String { "" }
  override var charactersIgnoringModifiers: String { "" }
}
#endif
