import GameController
import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import UIKit
import XCTest

/// With a hardware keyboard the message field takes the focus on entry to a session, also when the field turns
/// editable only after the screen appeared (list and transcript from the cache after a cold start) or the keyboard is
/// reported late. The late focus never takes the keyboard from another field. Real `SessionViewController` in a key
/// window; helpers from `DecisionDockTests`. Owner: session screen, keyboard.
@MainActor
final class SessionEntryFocusTests: XCTestCase {
  typealias D = DecisionDockTests

  /// The entry after a cold start, picked in the session list: the field is read-only on appearing, the list keeps the
  /// keys, and the field takes the focus when the session's fresh transcript arrives.
  func testFieldTakesFocusWhenCachedSessionTurnsFresh() throws {
    let store = try Self.cachedStore()
    let fixture = Self.host(store, keyboard: { true })
    defer { Self.close(fixture) }
    let list = ListStandIn(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
    fixture.window.addSubview(list)
    XCTAssertTrue(list.becomeFirstResponder(), "the session list holds the keys")
    XCTAssertFalse(fixture.controller.composer.isEditable, "the cached session's field is read-only")
    XCTAssertFalse(fixture.controller.composer.textView.isFirstResponder, "no focus on a read-only field")

    try Self.freshen(store)
    D.waitRender(fixture) { $0.composer.isEditable }
    D.waitRender(fixture) { $0.composer.textView.isFirstResponder }
  }

  /// The keyboard reported after the screen appeared: the field takes the focus on the keyboard's connection, also
  /// while the coalesced keyboard still reads as absent right after the note.
  func testFieldTakesFocusWhenKeyboardConnectsLate() throws {
    let fixture = Self.host(try D.makeStore(messages: 3, state: "waiting-input"), keyboard: { false })
    defer { Self.close(fixture) }
    XCTAssertTrue(fixture.controller.composer.isEditable)
    XCTAssertFalse(fixture.controller.composer.textView.isFirstResponder, "no keyboard, no focus")

    NotificationCenter.default.post(name: .GCKeyboardDidConnect, object: nil)
    D.waitRender(fixture) { $0.composer.textView.isFirstResponder }
  }

  /// Another field took the keyboard while the cached session waited: the late focus leaves it there.
  func testLateFocusLeavesAnotherFieldAlone() throws {
    let store = try Self.cachedStore()
    let fixture = Self.host(store, keyboard: { true })
    defer { Self.close(fixture) }
    let other = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
    fixture.window.addSubview(other)
    XCTAssertTrue(other.becomeFirstResponder(), "another field takes the keyboard")

    try Self.freshen(store)
    D.waitRender(fixture) { $0.composer.isEditable }
    D.spin(0.2)
    XCTAssertTrue(other.isFirstResponder, "the other field keeps the keyboard")
    XCTAssertFalse(fixture.controller.composer.textView.isFirstResponder)
  }

  // MARK: - Helpers

  /// A responder that takes keys without typing text, as the session list does.
  final class ListStandIn: UIView {
    override var canBecomeFirstResponder: Bool { true }
  }

  /// A logged-in store whose list and session `s1` come from the cache, as at a cold start.
  static func cachedStore() throws -> RarogStore {
    let store = RarogStore.live(
      config: RarogConfig(baseURL: URL(string: "http://127.0.0.1:9")!, clientLabel: "test·Rarog", build: 1),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    store.dispatch(.loggedIn)
    let session = try JSONDecoder().decode(
      SessionSummary.self, from: Data(D.session(state: "waiting-input", since: 0).utf8))
    store.dispatch(.listCache(.restored(CachedList(sessions: [session], savedAt: Date()))))
    store.dispatch(.viewSession("s1"))
    XCTAssertTrue(store.state.sessionStale("s1"), "the session waits for its fresh transcript")
    return store
  }

  /// The global stream's fresh list and the session stream's transcript arrive.
  static func freshen(_ store: RarogStore) throws {
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try D.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#, source: .global)
    try D.frame(
      store, #"{"type":"sessions-snapshot","sessions":[\#(D.session(state: "waiting-input", since: 0))]}"#,
      source: .global)
    store.dispatch(.streamOpened(.session(id: "s1"), resumedWithCursor: false))
    try D.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"s1","messages":[\#(D.messages(3))],
       "pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("s1"))
  }

  /// The screen with its seams set before it appears, in a key window. UIKit gives the screen itself the keys there;
  /// from the screen the field takes them on any render (`claimKeyboardForCards`), so the tests hand them elsewhere.
  static func host(_ store: RarogStore, keyboard: @escaping @MainActor () -> Bool) -> D.Fixture {
    let controller = SessionViewController(store: store, sessionId: "s1", drafts: ComposerDrafts())
    controller.hardwareKeyboard = keyboard
    let window = UIWindow(frame: CGRect(origin: .zero, size: D.pad))
    controller.currentResponder = { [weak window] in window.flatMap(SessionSearchUIKitTests.firstResponder) }
    window.rootViewController = controller
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    D.spin(0.1)
    window.layoutIfNeeded()
    return D.Fixture(controller: controller, store: store, window: window)
  }

  static func close(_ fixture: D.Fixture) {
    fixture.window.endEditing(true)
    fixture.window.isHidden = true
  }
}
