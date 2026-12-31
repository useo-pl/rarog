import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import Synchronization
import UIKit
import XCTest

// The session search window's project rows over a real screen: what activating the row and its Terminal button does,
// and a terminal the navigation refuses while the window stands. The hosted screen is the window tests' (`hosted`).
// Owner: shortcuts.

@MainActor
extension SessionSearchUIKitTests {
  /// The hosted screen with the terminal on, the host's start wired as the root view wires it, and the window open
  /// with the query "project", which names the project of `s1` and `s2`.
  private func hostedWithProjectRow(routes: (inout UIKitTransport) -> Void = { _ in }) throws -> Hosted {
    let h = try hosted(routes: routes)
    let store = h.screen.store
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let navigation = h.navigation
    h.search.onStart = { SessionSearchHost.start($0, navigation: navigation, store: store) }
    h.shortcuts.search()
    waitFor("the search field holds the caret") { h.field?.isFirstResponder == true }
    let field = try XCTUnwrap(h.field)
    field.insertText("project")
    field.textEdited()
    ProjectTreeListTests.spin()
    return h
  }

  /// A query naming the project adds the row "New Session · project" with its Terminal button, each a 44 pt touch
  /// target. Activating the row starts a session in the project at once and enters it, without the New Session window
  /// and without a terminal; the Terminal button starts a terminal in the project, as the list's New Terminal does,
  /// and no session. Each on its own screen, so one's effect cannot stand for the other's.
  func testProjectRowStartsASessionAndItsTerminalButtonStartsATerminal() throws {
    InboxScreenTests.enableAccessibility()
    let project = "/Users/demo/project"
    let row = "search.project.\(project)"
    let terminal = "search.project.terminal.\(project)"
    for button in [row, terminal] {
      let created = Mutex<[String]>([])
      let h = try hostedWithProjectRow { transport in
        transport.onCreateSession = { body throws(TransportError) in
          created.withLock { $0.append(body.cwd) }
          return try Self.createdSession("new")
        }
      }
      XCTAssertEqual(h.search.machine.projectRows.map(\.id), [project], "the project's row")
      let field = try XCTUnwrap(h.field)
      // Option+Return is the window's own key in the field, not the field's plain Return that would open the row.
      let option = try XCTUnwrap(
        field.keyCommands?.first { $0.input == "\r" && $0.modifierFlags == .alternate }, "Option+Return")
      XCTAssertEqual(SessionSearchKeyTable.key(option, search: h.search), .terminal)
      for id in [row, terminal] {
        let element = try XCTUnwrap(InboxScreenTests.element(id, in: h.window), "\(id) drawn")
        XCTAssertGreaterThanOrEqual(element.accessibilityFrame.height, 44, "\(id): a 44 pt target")
        XCTAssertGreaterThanOrEqual(element.accessibilityFrame.width, 44, "\(id): a 44 pt target")
      }
      let target = try XCTUnwrap(InboxScreenTests.element(button, in: h.window))
      XCTAssertTrue(target.accessibilityActivate(), "\(button) activates")
      waitFor("\(button): the window closes") { !h.search.windowShown }
      if button == row {
        waitFor("the new session on screen") { h.navigation.detail == .session("new") }
        XCTAssertEqual(h.navigation.detail, .session("new"), "the new session on screen")
        XCTAssertEqual(created.withLock { $0 }, [project], "one session, in the project")
      } else {
        guard case let .openingTerminal(opening) = h.navigation.detail else {
          return XCTFail("a terminal opening: \(String(describing: h.navigation.detail))")
        }
        XCTAssertEqual(opening.cwd, project, "in the project")
        XCTAssertEqual(created.withLock { $0 }, [], "the Terminal button starts no session")
      }
      XCTAssertNil(h.navigation.sheet, "no New Session window")
    }
  }

  private nonisolated static func createdSession(_ id: String) throws(TransportError) -> CreateSessionResponse {
    do {
      return try JSONDecoder().decode(
        CreateSessionResponse.self, from: Data(#"{"sessionId":"\#(id)","state":"starting"}"#.utf8))
    } catch {
      throw .invalidResponse("\(error)")
    }
  }

  /// A session start blocked by the server's state (the pane cap): nothing is sent, and the window stands with the
  /// reason inside it, where it is not covered.
  func testBlockedSessionStartKeepsTheWindowAndShowsWhy() throws {
    InboxScreenTests.enableAccessibility()
    let created = Mutex<[String]>([])
    let h = try hostedWithProjectRow { transport in
      transport.onCreateSession = { body throws(TransportError) in
        created.withLock { $0.append(body.cwd) }
        return try Self.createdSession("new")
      }
    }
    let frame = #"""
      {"type":"herdr-status","available":true,"agentCount":2,"readOnly":false,"canLaunch":false,"detail":"Pane cap."}
      """#
    h.screen.store.dispatch(
      .frame(try EventDecoder.decode(Data(frame.utf8)).get().event, source: .global, cursor: nil))
    ProjectTreeListTests.spin()
    let row = try XCTUnwrap(InboxScreenTests.element("search.project./Users/demo/project", in: h.window))
    XCTAssertTrue(row.accessibilityActivate(), "the row activates")
    ProjectTreeListTests.spin()
    XCTAssertTrue(h.search.windowShown, "the window stands")
    XCTAssertEqual(h.navigation.detail, .session("s1"), "no session opens")
    XCTAssertEqual(created.withLock { $0 }, [], "nothing sent")
    let notice = try XCTUnwrap(InboxScreenTests.element("search.notice", in: h.window), "the sentence in the window")
    XCTAssertEqual(notice.accessibilityLabel, "Pane cap.")
  }

  /// A terminal refused at the project's limit (every slot taken): the window stands with its selection and the
  /// caret in its field, and the refusal sentence stands inside the window, where it is not covered.
  func testRefusedTerminalAtTheLimitKeepsTheWindowAndShowsWhy() throws {
    InboxScreenTests.enableAccessibility()
    let h = try hostedWithProjectRow()
    let project = "/Users/demo/project"
    let entries = try (1...TerminalSlot.max).map { slot in
      try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
        {"id":"00000000000000a\#(slot)","cwd":"\#(project)","live":true,"slot":\#(slot),"proc":"zsh","role":"shell"}
        """#.utf8))
    }
    h.screen.store.dispatch(.terminals(.loaded(entries, at: Date())))
    ProjectTreeListTests.spin()
    let selection = try XCTUnwrap(h.search.machine.selection, "a row selected")
    h.search.key(.terminal)
    ProjectTreeListTests.spin()
    XCTAssertTrue(h.search.windowShown, "the window stands")
    XCTAssertEqual(h.search.machine.selection, selection, "the selection stays")
    XCTAssertTrue(h.field?.isFirstResponder == true, "the caret stays in the search field")
    XCTAssertEqual(h.navigation.detail, .session("s1"), "no terminal opens")
    XCTAssertEqual(h.navigation.notice?.text, UICopy.terminalSlotsFull, "the refusal is said")
    let window = try XCTUnwrap(InboxScreenTests.element("search.window", in: h.window), "the search window")
    let notice = try XCTUnwrap(InboxScreenTests.element("search.notice", in: h.window), "the sentence in the window")
    XCTAssertEqual(notice.accessibilityLabel, UICopy.terminalSlotsFull)
    XCTAssertTrue(
      window.accessibilityFrame.contains(notice.accessibilityFrame),
      "inside the window: \(notice.accessibilityFrame) in \(window.accessibilityFrame)")
  }
}
