import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The thread screen of a coordinator's thread: the ready card and its Merge, the field under it, `merging` with the
// field hidden, and the quiet MERGED card in place of the field. Owner: coordination.

private enum F {
  /// The `coordination` field of a thread of coordinator `coordinator` with a merge `state`.
  static func thread(
    _ state: String?, coordinator: String? = "C", commits: Int = 3, files: Int = 6, outcome: String? = nil
  ) -> String {
    let coordinatorField = coordinator.map { #","coordinatorId":"\#($0)""# } ?? ""
    let outcomeField = outcome.map { #","outcome":"\#($0)""# } ?? ""
    let mergeField = state.map {
      #","merge":{"state":"\#($0)","commits":\#(commits),"files":\#(files),"since":"\#(Sample.iso(60))"\#(outcomeField)}"#
    } ?? ""
    return #""coordination":{"role":"thread","name":"Fix checkout"\#(coordinatorField)\#(mergeField)}"#
  }

  /// Thread `s1` (`label` differs from its thread name) in `sessionState`, and coordinator `C` in `coordinatorState`.
  static func state(
    merge: String?, threadState: String = "waiting-input", coordinatorState: String? = "waiting-input",
    commits: Int = 3, files: Int = 6, outcome: String? = nil, coordinator: String? = "C"
  ) -> AppState {
    let thread = Sample.session(
      id: "s1", title: "atlas", label: "[A] Checkout bug", state: threadState,
      extra: Self.thread(merge, coordinator: coordinator, commits: commits, files: files, outcome: outcome),
      worktree: "fix-checkout")
    var state = Sample.state(session: thread)
    if let coordinatorState {
      let lead = Sample.session(
        id: "C", title: "atlas", label: "Coordinator", state: coordinatorState,
        extra: #""coordination":{"role":"coordinator","threads":1}"#)
      state.sessions[lead.id] = lead
      state.transcripts[lead.id] = TranscriptState()
    }
    return state
  }

  static func card(_ state: AppState) -> MergeCardModel? { MergeCards.make(state: state, sessionId: "s1") }

  static func foot(_ state: AppState) -> FootContent { FootContent.make(state: state, sessionId: "s1", ui: TranscriptUIState()) }

  static func withCoordination(_ state: AppState) throws -> AppState {
    var state = state
    let version = try JSONDecoder().decode(
      VersionInfo.self,
      from: Data(#"{"version":"1","protocolVersion":3,"serverStartId":"s","capabilities":["coordination"]}"#.utf8))
    state.capabilities = Capabilities(version)
    return state
  }
}

@Suite("thread screen: the ready card, merging and the MERGED card")
struct MergeCardModelTests {
  @Test("ready with a live coordinator: the card with its numbers and an unmuted Merge, the field stays under it")
  func readyLive() throws {
    let state = F.state(merge: "ready")
    let card = try #require(F.card(state))
    #expect(card.phase == .ready)
    #expect(card.detail == UICopy.coordinationReadyCardDetail(commits: 3, files: 6))
    #expect(!card.mergeMuted && card.outcome == nil)
    #expect(F.foot(state) == .composer)
  }

  @Test("Merge with a live coordinator sends the Merge prompt with the thread name to the coordinator; sent = no line")
  func mergePrompt() throws {
    let card = try #require(F.card(F.state(merge: "ready")))
    #expect(card.request == ThreadMergeRequest(coordinatorId: "C", name: "Fix checkout"))
    #expect(card.request?.prompt == "Merge: Fix checkout")
    #expect(MergeCards.line(.accepted(UUID()), coordinator: nil) == nil)
  }

  @Test("coordinator on a permission: Merge muted, the tap says where to answer")
  func mutedOnPermission() throws {
    let state = F.state(merge: "ready", coordinatorState: "waiting-permission")
    let card = try #require(F.card(state))
    #expect(card.mergeMuted)
    // The tap goes through the coordinator's send block, as its message field would.
    let block = try #require(state.sendBlock(for: "C"))
    let line = MergeCards.line(.blocked(block), coordinator: state.sessions["C"])
    #expect(line == MergeCardLine(text: UICopy.coordinationMergeBlockedPermission, isError: false))
  }

  @Test("coordinator on a question or interrupted: its own sentence; another block: the coordinator field's sentence")
  func mutedOtherwise() throws {
    let question = F.state(merge: "ready", coordinatorState: "waiting-question")
    let block = try #require(question.sendBlock(for: "C"))
    #expect(MergeCards.line(.blocked(block), coordinator: question.sessions["C"])?.text
      == UICopy.coordinationMergeBlockedQuestion)
    let interrupted = F.state(merge: "ready", coordinatorState: "interrupted")
    #expect(try #require(F.card(interrupted)).mergeMuted)
    #expect(MergeCards.line(.blocked(.stateCard(.interrupted)), coordinator: interrupted.sessions["C"])?.text
      == UICopy.coordinationMergeBlockedInterrupted)
    let lead = interrupted.sessions["C"]
    #expect(MergeCards.line(.blocked(.herdrUnavailable), coordinator: lead)?.text
      == UICopy.sendBlock(.herdrUnavailable, session: lead))
  }

  /// Catches a card that hides why Merge cannot reach the coordinator after a start from the cache: the thread is
  /// fresh, the coordinator was never opened and waits for its transcript, and the gate's refusal read as a lost
  /// connection.
  @Test("coordinator not fresh after a start from the cache: Merge muted, a refused tap says the state is coming")
  func coordinatorNotFresh() throws {
    var state = F.state(merge: "ready")
    state.listCache.awaitingTranscripts = ["C"]
    let card = try #require(F.card(state))
    #expect(card.mergeMuted && card.request != nil)
    let refused = SendOutcome.refused(UUID(), code: nil, message: "No connection")
    #expect(MergeCards.line(refused, coordinator: state.sessions["C"], coordinatorStale: state.sessionStale("C"))
      == MergeCardLine(text: UICopy.staleAction, isError: false))
    #expect(MergeCards.line(refused, coordinator: state.sessions["C"])?.isError == true, "a fresh coordinator's refusal")
  }

  @Test("a refused or unconfirmed Merge says so under the card")
  func refusedAndUnconfirmed() {
    #expect(MergeCards.line(.refused(UUID(), code: nil, message: nil), coordinator: nil)
      == MergeCardLine(text: UICopy.refusedFallback, isError: true))
    #expect(MergeCards.line(.unconfirmed(UUID()), coordinator: nil)?.text == UICopy.unconfirmed)
  }

  @Test("a Merge the coordinator ended without merging: the card stands with the server's line")
  func notMerged() throws {
    let card = try #require(F.card(F.state(merge: "ready", outcome: "not-merged")))
    #expect(card.outcome == UICopy.coordinationOutcomeNotMerged)
    #expect(card.request != nil)
  }

  @Test("merging: the card without Merge and the field hidden")
  func merging() throws {
    let state = F.state(merge: "merging")
    let card = try #require(F.card(state))
    #expect(card.phase == .merging && card.request == nil)
    #expect(state.mergeClosesField("s1"))
    #expect(F.foot(state) == .merging)
  }

  /// Catches a hidden field that still takes text and sends: the foot hides it while the coordinator merges and under
  /// the MERGED card, but dictation kept recording into it and a Send from the Lock Screen sent its draft. The thread
  /// waits for input, so the session's own state would let the field send.
  @Test("merging and merged close the hidden field: no text, no dictation, no send; ready keeps it open")
  func closedField() {
    for merge in ["merging", "merged"] {
      let state = F.state(merge: merge)
      let field = ComposerModel.make(state: state, sessionId: "s1")
      #expect(!field.editable && !field.sendable, "\(merge)")
    }
    let ready = ComposerModel.make(state: F.state(merge: "ready"), sessionId: "s1")
    #expect(ready.editable && ready.sendable)
    // Without the coordinator the merging card goes and the field comes back, open.
    #expect(ComposerModel.make(state: F.state(merge: "merging", coordinatorState: nil), sessionId: "s1").editable)
  }

  @Test("no card: coordinator closed, no coordinator, no merge state, a list from the cache; the field comes back")
  func noCard() {
    let gone = F.state(merge: "merging", coordinatorState: nil)
    #expect(F.card(gone) == nil && F.foot(gone) == .composer)
    #expect(F.card(F.state(merge: "ready", coordinator: nil)) == nil)
    #expect(F.card(F.state(merge: nil)) == nil)
    var stale = F.state(merge: "merging")
    stale.listCache.awaitingTranscripts = ["s1"]
    #expect(F.card(stale) == nil)
  }

  @Test("Show Changes only when the server shows the branch changes")
  func showChanges() throws {
    #expect(F.card(F.state(merge: "ready"))?.showsChanges == false)
    #expect(F.card(try F.withCoordination(F.state(merge: "ready")))?.showsChanges == true)
  }

  @Test("merged: the quiet MERGED card with Remove from List in place of the field, also over a closed pane")
  func merged() throws {
    for threadState in ["done", "waiting-input", "resumable"] {
      let state = F.state(merge: "merged", threadState: threadState)
      let card = try #require(StateCards.make(state: state, sessionId: "s1"), "\(threadState)")
      #expect(card.eyebrow == UICopy.coordinationMergedCardEyebrow, "\(threadState)")
      #expect(card.text == UICopy.coordinationMergedCardBody, "\(threadState)")
      #expect(card.tone == .quiet && card.actions == .removeFromList, "\(threadState)")
      #expect(F.foot(state) == .stateCard, "\(threadState)")
      #expect(F.card(state) == nil, "\(threadState)")
    }
  }

  @Test("merged on a deleted branch (0 commits, 0 files): the same MERGED card, also without the coordinator")
  func mergedDeletedBranch() throws {
    let state = F.state(merge: "merged", threadState: "done", coordinatorState: nil, commits: 0, files: 0)
    #expect(try #require(StateCards.make(state: state, sessionId: "s1")).actions == .removeFromList)
    #expect(F.card(state) == nil)
  }
}
