import Foundation
import RarogContract
@testable import RarogCore
@testable import RarogUI
import Testing

// The Merge of a ready thread on its Inbox card: when the card stands, and the two taps of its Merge. Owner:
// coordination.

private enum F {
  static let checked = String(repeating: "a", count: 40)

  /// Thread `s1` of coordinator `C` with merge state `merge`, its Inbox result head (with `merge` when `headMerge`), and
  /// coordinator `C` in `coordinatorState`.
  static func state(
    merge: String? = "ready", headMerge: Bool = true, coordinatorState: String = "waiting-input",
    checked: String = F.checked
  ) -> AppState {
    let mergeField = merge.map { #","merge":{"state":"\#($0)","commits":3,"files":6,"since":"\#(Sample.iso(60))"}"# } ?? ""
    let thread = Sample.session(
      id: "s1", title: "atlas", label: "[A] Checkout bug", state: "waiting-input",
      extra: #""coordination":{"role":"thread","name":"Fix checkout","coordinatorId":"C"\#(mergeField)}"#,
      worktree: "fix-checkout")
    var state = Sample.state(session: thread)
    let lead = Sample.session(
      id: "C", title: "atlas", label: "Coordinator", state: coordinatorState,
      extra: #""coordination":{"role":"coordinator","threads":1}"#)
    state.sessions[lead.id] = lead
    state.transcripts[lead.id] = TranscriptState()
    let headMergeField = headMerge ? #","merge":{"name":"Fix checkout","coordinatorId":"C","checked":"\#(checked)"}"# : ""
    state.inbox.heads["s1"] = Sample.decode(InboxHead.self, #"""
      {"sessionId":"s1","turnId":"t1","version":"v1","kind":"result","state":"waiting-input",
       "at":"\#(Sample.iso(60))"\#(headMergeField)}
      """#)
    return state
  }

  @MainActor
  static func tap(_ state: AppState, _ arm: InboxMergeArm?, at seconds: TimeInterval) -> InboxMergeTap {
    InboxMerge.tap(state: state, sessionId: "s1", arm: arm, now: Sample.now.addingTimeInterval(seconds))
  }

  static func arm(_ tap: InboxMergeTap) throws -> InboxMergeArm {
    guard case let .armed(arm) = tap else { throw Failure.notArmed(tap) }
    return arm
  }

  enum Failure: Error { case notArmed(InboxMergeTap) }
}

@MainActor
@Suite("Inbox: the Merge of a ready thread in two taps")
struct InboxMergeTests {
  @Test("the card stands on a result head with merge of a ready thread with its coordinator, with its numbers")
  func stands() throws {
    let card = try #require(InboxMerge.card(state: F.state(), sessionId: "s1"))
    #expect(card.detail == UICopy.coordinationReadyCardDetail(commits: 3, files: 6))
    #expect(InboxMerge.card(state: F.state(headMerge: false), sessionId: "s1") == nil, "a head without merge")
    #expect(InboxMerge.card(state: F.state(merge: "merging"), sessionId: "s1") == nil, "the coordinator merges")
    #expect(InboxMerge.card(state: F.state(merge: nil), sessionId: "s1") == nil, "no merge state on the thread")
  }

  @Test("the first tap arms (Sure?), a second within 5 s sends the Merge prompt with the head's name and coordinator")
  func secondTapSends() throws {
    let state = F.state()
    let arm = try F.arm(F.tap(state, nil, at: 0))
    #expect(InboxMerge.isArmed(arm, state: state, sessionId: "s1", now: Sample.now.addingTimeInterval(4.9)))
    #expect(F.tap(state, arm, at: 4.9) == .send(ThreadMergeRequest(coordinatorId: "C", name: "Fix checkout")))
  }

  @Test("after 5 s Merge is back at its start: no Sure?, and the next tap arms again instead of sending")
  func windowEnds() throws {
    let state = F.state()
    let arm = try F.arm(F.tap(state, nil, at: 0))
    #expect(!InboxMerge.isArmed(arm, state: state, sessionId: "s1", now: Sample.now.addingTimeInterval(5)))
    let again = try F.arm(F.tap(state, arm, at: 5))
    #expect(again.until == Sample.now.addingTimeInterval(10))
  }

  @Test("an arming belongs to its card: a newly checked commit or another card does not inherit Sure?")
  func armingBelongsToCard() throws {
    let arm = try F.arm(F.tap(F.state(), nil, at: 0))
    let rechecked = F.state(checked: String(repeating: "b", count: 40))
    #expect(!InboxMerge.isArmed(arm, state: rechecked, sessionId: "s1", now: Sample.now))
    #expect(try F.arm(F.tap(rechecked, arm, at: 1)).until == Sample.now.addingTimeInterval(6))
    #expect(!InboxMerge.isArmed(arm, state: F.state(), sessionId: "s2", now: Sample.now))
  }

  @Test("a thread that left ready since the first tap sends nothing")
  func leftReady() throws {
    let arm = try F.arm(F.tap(F.state(), nil, at: 0))
    #expect(F.tap(F.state(merge: "merging"), arm, at: 1) == .nothing)
  }

  /// Catches an Inbox without Merge after a start from the cache: the fresh list said the thread was ready, but the
  /// thread never opened still waited for its first transcript, which the Inbox reads only for decision cards, so the
  /// result card stood without its ready card until the thread screen was opened.
  @Test("after a start from the cache the card stands on a fresh list without the thread's transcript, Merge muted")
  func standsWithoutTheThreadsTranscript() throws {
    var state = F.state()
    state.listCache.awaitingTranscripts = ["s1", "C"]
    let card = try #require(InboxMerge.card(state: state, sessionId: "s1"))
    #expect(card.mergeMuted, "the coordinator is not fresh yet: Merge reads it first")
    let arm = try F.arm(F.tap(state, nil, at: 0))
    #expect(F.tap(state, arm, at: 1) == .send(ThreadMergeRequest(coordinatorId: "C", name: "Fix checkout")))
    state.listCache.staleSince = Sample.now
    #expect(InboxMerge.card(state: state, sessionId: "s1") == nil, "a list from the cache shows nothing to act on")
  }

  /// Catches a reply field left on the card of a thread the coordinator merges: the thread screen hides its field, and
  /// the card's field sent to the thread.
  @Test("merging and merged close the card's reply field: the card leads to the session; ready keeps the field")
  func mergeClosesTheReplyField() {
    #expect(F.state().inboxCardModels.first?.footer == .reply)
    for merge in ["merging", "merged"] {
      #expect(F.state(merge: merge).inboxCardModels.first?.footer == .openSession, "\(merge)")
    }
  }

  @Test("a coordinator on a permission: the tap neither arms nor sends, the line says where to answer")
  func blockedCoordinator() {
    let state = F.state(coordinatorState: "waiting-permission")
    #expect(InboxMerge.card(state: state, sessionId: "s1")?.mergeMuted == true)
    #expect(F.tap(state, nil, at: 0) == .line(MergeCardLine(text: UICopy.coordinationMergeBlockedPermission, isError: false)))
  }
}
