import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import UIKit
import XCTest

/// The message field of a screen under an open drawer, the list's or the right panel's, acts on no key that reaches
/// it: Tab and ↓ leave the suggestion list alone, Shift+Return and Cmd+Return add no line to the hidden draft and ↑
/// takes no queue back from the server. Once the drawer closes, the same keys act again. Owner: app shell.
extension MainSplitViewTests {
  /// The drawer takes the keys one main-loop turn after it opens, so in that gap the field still has the caret and its
  /// suggestion list stands. The bug it catches: only Return read the cover, so Tab put the picked command into the
  /// hidden draft, Shift+Return a new line, and ↑ on the emptied field took the queue back.
  func testTheCoveredMessageFieldsKeysActOnNothing() throws {
    for drawer in Self.drawers {
      let takeBacks = Calls()
      var transport = Self.keysTransport(Calls(), Calls())
      transport.onCommands = { _ throws(TransportError) in
        CommandList(revision: "r1", commands: [
          CommandChoice(name: "clear", kind: .local, source: .builtin),
          CommandChoice(name: "compact", kind: .local, source: .builtin),
        ])
      }
      transport.onTakeBackQueue = { id, _ throws(TransportError) in
        takeBacks.ids.withLock { $0.append(id) }
        throw .http(APIFailure(status: 409, code: "conflict", message: "Test: no take-back."))
      }
      let rig = try Rig(width: 669, height: 951, transport: transport)
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "running")
      session.hardwareKeyboard = { false }
      // The command list loads for the viewed session only; the rig's root does not mark it viewed.
      rig.store.dispatch(.viewSession("a"))
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(drawer.name): the caret in the message field")
      field.insertText("/c")
      XCTAssertTrue(Self.until { session.composer.commandSuggestionsOpen }, "\(drawer.name): the list over the field")
      let tab = try Self.fieldKey(field, "\t")
      let down = try Self.fieldKey(field, UIKeyCommand.inputDownArrow)
      let up = try Self.fieldKey(field, UIKeyCommand.inputUpArrow)
      let lineBreaks = [try Self.fieldKey(field, "\r", .shift), try Self.fieldKey(field, "\r", .command)]

      drawer.open(rig)
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(drawer.name): the drawer covers the screen")
      XCTAssertTrue(session.composer.commandSuggestionsOpen, "\(drawer.name): the list stands until the field lets go")
      for key in [tab, down] {
        XCTAssertFalse(
          field.canPerformAction(try XCTUnwrap(key.action), withSender: key),
          "\(drawer.name): \(key.input ?? "") is not the covered field's")
        field.perform(try XCTUnwrap(key.action), with: key)
      }
      for key in lineBreaks {
        // Claimed and swallowed: a key the field let go of would reach the text editor and break the line there.
        XCTAssertTrue(
          field.canPerformAction(try XCTUnwrap(key.action), withSender: key), "\(drawer.name): the field keeps the key")
        field.perform(try XCTUnwrap(key.action), with: key)
      }
      XCTAssertEqual(session.composer.text, "/c", "\(drawer.name): nothing went into the hidden draft")

      session.composer.text = ""
      let entry = OutboxEntry(sessionId: "a", text: "queued", createdAt: Date())
      rig.store.dispatch(.outboxEnqueued(entry))
      rig.store.dispatch(.outboxQueued(entry.id, at: Date()))
      XCTAssertFalse(
        field.canPerformAction(try XCTUnwrap(up.action), withSender: up), "\(drawer.name): ↑ is not the covered field's")
      field.perform(try XCTUnwrap(up.action), with: up)
      rig.spin()
      XCTAssertEqual(takeBacks.ids.withLock { $0 }, [], "\(drawer.name): no queue taken back under the drawer")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      XCTAssertTrue(
        field.canPerformAction(try XCTUnwrap(up.action), withSender: up), "\(drawer.name): ↑ is the field's again")
      field.perform(try XCTUnwrap(up.action), with: up)
      XCTAssertTrue(
        Self.until { takeBacks.ids.withLock { $0 } == ["a"] }, "\(drawer.name): ↑ takes the queue back uncovered")
      let shift = lineBreaks[0]
      field.perform(try XCTUnwrap(shift.action), with: shift)
      XCTAssertTrue(session.composer.text.contains("\n"), "\(drawer.name): Shift+Return breaks the line uncovered")
    }
  }

  /// Cmd+X with a selection in the message field, pressed while either drawer opens and the field still has the caret,
  /// cuts nothing from the hidden draft, and the field refuses its own Cut and Paste, so the key that the screen's
  /// shortcut leaves does not reach the text editor's Cut either. Once the drawer closes, Cut and Paste are the
  /// field's again. The bug it catches: the shortcut picked Cut from the focused field's selection before it read the
  /// cover, and cut the draft the user could not see.
  func testCmdXUnderADrawerCutsNothingFromTheCoveredDraft() throws {
    let cut = #selector(UIResponderStandardEditActions.cut(_:))
    let paste = #selector(UIResponderStandardEditActions.paste(_:))
    UIPasteboard.general.string = "pasted"
    for drawer in Self.drawers {
      let rig = try Rig(width: 669, height: 951, transport: Self.keysTransport(Calls(), Calls()))
      defer { rig.close() }
      let session = try Self.openSession(rig, state: "waiting-input")
      session.hardwareKeyboard = { false }
      let field = session.composer.textView
      XCTAssertTrue(field.becomeFirstResponder(), "\(drawer.name): the caret in the message field")
      field.insertText("draft")
      field.selectedRange = NSRange(location: 0, length: 5)
      let command = try XCTUnwrap(session.tabKeyCommands.first, "\(drawer.name): Cmd+X")
      let action = try XCTUnwrap(command.action)
      XCTAssertTrue(field.canPerformAction(paste, withSender: nil), "\(drawer.name): Paste is the field's uncovered")

      drawer.open(rig)
      XCTAssertTrue(rig.navigation.drawerCoversScreen(rig.store.state), "\(drawer.name): the drawer covers the screen")
      XCTAssertTrue(field.isFirstResponder, "\(drawer.name): the field keeps the caret until the drawer takes it")
      XCTAssertFalse(
        session.canPerformAction(action, withSender: command), "\(drawer.name): Cmd+X is neither Cut nor close")
      session.perform(action, with: command)
      XCTAssertFalse(field.canPerformAction(cut, withSender: nil), "\(drawer.name): the covered field refuses Cut")
      XCTAssertFalse(field.canPerformAction(paste, withSender: nil), "\(drawer.name): the covered field refuses Paste")
      rig.spin()
      XCTAssertEqual(session.composer.text, "draft", "\(drawer.name): nothing cut from the hidden draft")

      SessionSearchUIKitTests.press(UIKeyCommand.inputEscape, in: rig.window)
      rig.spin()
      EscapeGrace.reset()
      XCTAssertFalse(drawer.isOpen(rig), "\(drawer.name): Esc closes the drawer")
      field.selectedRange = NSRange(location: 0, length: 5)
      XCTAssertTrue(field.canPerformAction(cut, withSender: nil), "\(drawer.name): Cut is the field's again")
      XCTAssertTrue(field.canPerformAction(paste, withSender: nil), "\(drawer.name): Paste is the field's again")
      XCTAssertTrue(session.canPerformAction(action, withSender: command), "\(drawer.name): Cmd+X is the screen's again")
    }
  }

  /// The message field's own key command for `input` with `modifiers`, the one the system calls.
  static func fieldKey(
    _ field: UITextView, _ input: String, _ modifiers: UIKeyModifierFlags = []
  ) throws -> UIKeyCommand {
    try XCTUnwrap(
      field.keyCommands?.first { $0.input == input && $0.modifierFlags == modifiers }, "the field's \(input) key")
  }
}
