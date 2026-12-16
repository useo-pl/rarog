import Foundation
import RarogContract
import RarogContractFixtures
import RarogCore
@testable import RarogUI
import Testing

// The live dialog card model: which card carries it, the Enter line, the keys it may send now, and the sentence after
// a key. Owner: cards.

/// A session of the golden live card snapshot (`sessions-snapshot.live-dialog.json`): `herdr-w9-p21` is a permission
/// with the cursor on a lasting option and every key, `herdr-w9-p22` a question cut at the top without Enter,
/// `herdr-w9-p23` a question form whose tabs the side keys ← → switch.
private func golden(_ id: String) throws -> SessionSummary {
  let data = try GoldenFrames.shared.dataField("sessions-snapshot.live-dialog.json")
  let frame = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  let sessions = try #require(frame["sessions"] as? [[String: Any]])
  let session = try #require(sessions.first { $0["id"] as? String == id })
  return try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: session))
}

/// The session of a golden `session-changed` frame.
private func changed(_ name: String) throws -> SessionSummary {
  let data = try GoldenFrames.shared.dataField(name)
  let frame = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  let session = try #require(frame["session"])
  return try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: session))
}

private let permissionSession = "herdr-w9-p21"
private let questionSession = "herdr-w9-p22"
private let formSession = "herdr-w9-p23"

@Suite("live dialog card: carrier, Enter line, keys, sentence after a key")
struct LiveDialogCardTests {
  private func rows(_ state: AppState, _ sessionId: String, ui: TranscriptUIState = TranscriptUIState())
    -> [TranscriptRow]
  {
    TranscriptRows.build(state: state, sessionId: sessionId, ui: ui)
  }

  private func dialog(_ state: AppState, _ sessionId: String, ui: TranscriptUIState = TranscriptUIState())
    -> HerdrDialogCardModel?
  {
    rows(state, sessionId, ui: ui).compactMap { row in
      if case let .herdrDialog(card) = row { card } else { nil }
    }.first
  }

  @Test("Enter goes only when the server takes it; without it the card says why and keeps Esc and the arrows")
  func enterOnlyFromKeys() throws {
    let question = try #require(dialog(Sample.state(session: try golden(questionSession)), questionSession)?.live)
    #expect(!question.enabled(.enter))
    #expect(question.enabled(.escape) && question.enabled(.up) && question.enabled(.down))
    #expect(question.refusal == UICopy.refuseMessage(.unreadable))
    #expect(question.enterLine == nil && question.operation == nil)
    #expect(question.hiddenLine == "Nie widać 12 linii wyżej")

    let permission = try #require(dialog(Sample.state(session: try golden(permissionSession)), permissionSession)?.live)
    #expect(permission.enabled(.enter) && permission.refusal == nil)
    #expect(permission.enterLine == "Enter wyśle: Yes, and don't ask again for pnpm test commands in ~/project")
    #expect(permission.lasting)
    #expect(permission.enterSpoken
      == "Enter wyśle: Yes, and don't ask again for pnpm test commands in ~/project · zapisze na stałe")
    #expect(permission.hiddenLine == "Nie widać części dialogu wyżej")
    #expect(permission.operation == "pnpm test --filter server \\\n  --reporter=dot")
    #expect(permission.cursorLine == 5)
  }

  @Test("the row draws Esc ↑ ↓ before Enter, and never Enter among the system keys, whatever the server takes")
  func keysBeforeEnter() throws {
    for id in [permissionSession, questionSession] {
      let card = try #require(dialog(Sample.state(session: try golden(id)), id)?.live)
      #expect(card.keysBeforeEnter == [.escape, .up, .down])
    }
  }

  @Test("side keys from the server: ← → after the arrows, on while the card takes keys, drawn while a key waits")
  func sideKeys() throws {
    var state = Sample.state(session: try golden(formSession))
    let card = try #require(dialog(state, formSession)?.live)
    #expect(card.keysBeforeEnter.map(\.rawValue) == ["escape", "up", "down", "left", "right"])
    #expect(card.enabled(.left) && card.enabled(.right) && card.enabled(.enter))

    let wait = DialogLiveWait(view: DialogLiveView(card.live), key: .left)
    state.apply(.dialogLive(.keyStarted(sessionId: formSession, wait: wait)), now: Sample.now)
    let waiting = try #require(dialog(state, formSession)?.live)
    #expect(waiting.keysBeforeEnter.map(\.rawValue) == ["escape", "up", "down", "left", "right"], "the row keeps its keys")
    #expect(!waiting.enabled(.left) && !waiting.enabled(.right))
    #expect(waiting.waitingLine == "Wysłano ←. Czekam na terminal.")
  }

  @Test("a side key the app does not know drops out alone: the card stays with the keys it knows")
  func unknownSideKey() throws {
    let session = try changed("session-changed.live-dialog-unknown-side-key.json")
    let card = try #require(dialog(Sample.state(session: session), session.id)?.live)
    #expect(card.keysBeforeEnter.map(\.rawValue) == ["escape", "up", "down", "right"])
    #expect(card.enabled(.right) && !card.enabled(.left))
  }

  @Test("the side keys' names: glyphs in a sentence, words for VoiceOver in both languages")
  func sideKeyNames() {
    #expect(UICopy.liveDialogKeyName(.left) == "←" && UICopy.liveDialogKeyName(.right) == "→")
    #expect(UICopy.liveDialogKeySpoken(.left) == "Strzałka w lewo")
    #expect(UICopy.liveDialogKeySpoken(.right) == "Strzałka w prawo")
    #expect(L("terminal.arrowLeft", language: .en) == "Left Arrow")
    #expect(L("terminal.arrowRight", language: .en) == "Right Arrow")
  }

  @Test("Enter is off between a key and its answer; the answer brings the next view with its keys")
  func enterOffWhileKeyWaits() throws {
    var state = Sample.state(session: try golden(permissionSession))
    let live = try #require(state.liveDialog(for: permissionSession))
    let wait = DialogLiveWait(view: DialogLiveView(live), key: .down)
    state.apply(.dialogLive(.keyStarted(sessionId: permissionSession, wait: wait)), now: Sample.now)
    let waiting = try #require(dialog(state, permissionSession)?.live)
    #expect(!waiting.enabled(.enter) && !waiting.enabled(.escape) && waiting.keys.isEmpty)
    #expect(waiting.waiting == .down)
    #expect(waiting.waitingLine == "Wysłano ↓. Czekam na terminal.")
    #expect(!CardKeys.escapeDenies(.herdrDialog(try #require(dialog(state, permissionSession)))))

    var next = live
    next.rev += 1
    state.apply(
      .dialogLive(.keyAnswered(sessionId: permissionSession, attempt: wait.attempt, live: next)), now: Sample.now)
    let answered = try #require(dialog(state, permissionSession)?.live)
    #expect(answered.live.rev == live.rev + 1)
    #expect(answered.enabled(.enter) && answered.waiting == nil && answered.waitingLine == nil)
    #expect(CardKeys.escapeDenies(.herdrDialog(try #require(dialog(state, permissionSession)))))
  }

  @Test("a key with an unknown result keeps Enter on and the Enter line, next to the uncertain sentence")
  func uncertainKeepsEnterLine() throws {
    var state = Sample.state(session: try golden(permissionSession))
    let live = try #require(state.liveDialog(for: permissionSession))
    let wait = DialogLiveWait(view: DialogLiveView(live), key: .enter)
    state.apply(.dialogLive(.keyStarted(sessionId: permissionSession, wait: wait)), now: Sample.now)
    state.apply(
      .dialogLive(.keySettled(sessionId: permissionSession, attempt: wait.attempt, uncertain: true)), now: Sample.now)
    let card = try #require(dialog(state, permissionSession)?.live)
    #expect(card.uncertainLine == UICopy.liveDialogUncertain && card.waitingLine == nil)
    #expect(card.enabled(.enter))
    #expect(card.enterLine == "Enter wyśle: Yes, and don't ask again for pnpm test commands in ~/project")
  }

  @Test("a card without the field is built as before; the field adds only the live card")
  func noFieldAsBefore() throws {
    var session = try golden(permissionSession)
    let withField = try #require(dialog(Sample.state(session: session), permissionSession))
    session.herdrDialogLive = nil
    let without = try #require(dialog(Sample.state(session: session), permissionSession))
    #expect(without.live == nil)
    var stripped = withField
    stripped.live = nil
    #expect(stripped == without)
  }

  @Test("on permission cards the live card goes to the first card without an approve action, never a card with one")
  func permissionCarrier() throws {
    var state = Sample.state(session: try golden(permissionSession))
    state.transcripts[permissionSession]?.pendingPermissions = [
      Sample.permission(sessionId: permissionSession, permId: "p1"),
      Sample.permission(sessionId: permissionSession, permId: "p2", extra: #""canAllow":false"#),
      Sample.permission(sessionId: permissionSession, permId: "p3", extra: #""canAllow":false"#),
    ]
    let cards = rows(state, permissionSession).compactMap { row in
      if case let .permission(card) = row { card } else { nil }
    }
    #expect(cards.map(\.permId) == ["p1", "p2", "p3"])
    #expect(cards.map { $0.live != nil } == [false, true, false])
    #expect(cards[1].live?.live == state.liveDialog(for: permissionSession))
  }

  /// A question of `sessionId` whose options the phone cannot pick, the shape of the pause after an API refusal: every
  /// option is terminal-only and none is an exit. `options` replaces the option list.
  private func pauseQuestion(
    _ qId: String, options: String? = nil, custom: Bool = false, sessionId: String = questionSession
  ) -> QuestionRequest {
    let shown = options ?? #"""
      {"label":"Stop and wait for a limit reset","terminalOnly":true,"role":"answer"},
      {"label":"Switch to extra usage","terminalOnly":true,"role":"answer"}
      """#
    return Sample.decode(QuestionRequest.self, #"""
      {"qId":"\#(qId)","sessionId":"\#(sessionId)","createdAt":"\#(Sample.iso(5))",
       "channel":"\#(QuestionChannel.keys.rawValue)","customAnswer":\#(custom),
       "questions":[{"question":"Session paused","header":"Paused","multiSelect":false,
       "options":[\#(shown)]}]}
      """#)
  }

  private func questionCards(_ rows: [TranscriptRow]) -> [QuestionCardModel] {
    rows.compactMap { row in
      if case let .question(card) = row { card } else { nil }
    }
  }

  @Test("a question the phone cannot answer carries the live card, in the transcript and in the dock")
  func questionCarrier() throws {
    var state = Sample.state(session: try golden(questionSession))
    state.transcripts[questionSession]?.pendingQuestions = [pauseQuestion("q1")]
    let rows = rows(state, questionSession)
    let card = try #require(questionCards(rows).first)
    #expect(card.live?.live == state.liveDialog(for: questionSession))
    #expect(!card.interactive)
    #expect(!rows.contains { if case .herdrDialog = $0 { true } else { false } })
    let docked = TranscriptRows.dockRow(
      state: state, sessionId: questionSession, ui: TranscriptUIState(), card: .question(qId: "q1"))
    let dockedCard = try #require(docked.map { questionCards([$0]) }?.first)
    #expect(dockedCard.live == card.live)
  }

  @Test("a question with a way to answer from the phone keeps its card: a selectable option, an exit, a custom answer")
  func answerableQuestionNoCarrier() throws {
    var state = Sample.state(session: try golden(questionSession))
    state.transcripts[questionSession]?.pendingQuestions = [
      pauseQuestion("q1", options: #"""
        {"label":"Only this once","role":"answer"},{"label":"Always","terminalOnly":true,"role":"answer"}
        """#),
      pauseQuestion("q2", options: #"""
        {"label":"Always","terminalOnly":true,"role":"answer"},{"label":"Leave","role":"exit"}
        """#),
      pauseQuestion("q3", custom: true),
    ]
    let cards = questionCards(rows(state, questionSession))
    #expect(cards.map(\.qId) == ["q1", "q2", "q3"])
    #expect(cards.map { $0.live == nil } == [true, true, true])
    #expect(cards.map(\.interactive) == [true, true, true])
  }

  @Test("a permission card without an approve action keeps the live card next to a question that cannot be answered")
  func permissionCarrierFirst() throws {
    var state = Sample.state(session: try golden(questionSession))
    state.transcripts[questionSession]?.pendingPermissions = [
      Sample.permission(sessionId: questionSession, permId: "p1", extra: #""canAllow":false"#)
    ]
    state.transcripts[questionSession]?.pendingQuestions = [pauseQuestion("q1")]
    let rows = rows(state, questionSession)
    let permission = try #require(rows.compactMap { row in
      if case let .permission(card) = row { card } else { nil }
    }.first)
    #expect(permission.live != nil)
    #expect(questionCards(rows).first?.live == nil)
  }

  @Test("Esc on a question card showing the live card goes to the dialog; on any other question card it stays")
  func escapeOnQuestionCarrier() throws {
    var state = Sample.state(session: try golden(questionSession))
    state.transcripts[questionSession]?.pendingQuestions = [pauseQuestion("q1"), pauseQuestion("q2", custom: true)]
    let cards = rows(state, questionSession).filter { if case .question = $0 { true } else { false } }
    #expect(cards.map(CardKeys.escapeDenies) == [true, false])
  }

  /// A consent channel card of the permission session in `state`.
  private func channel(_ permId: String, state: String = "pending", allow: Bool, extra: String = "")
    -> PermissionRequest
  {
    Sample.permission(
      sessionId: permissionSession, permId: permId,
      extra: #""channel":"\#(PermissionChannel.hook.rawValue)","state":"\#(state)","canAllow":\#(allow)"#
        + (extra.isEmpty ? "" : "," + extra))
  }

  private func permissionCards(_ state: AppState) -> [PermissionCardModel] {
    rows(state, permissionSession).compactMap { row in
      if case let .permission(card) = row { card } else { nil }
    }
  }

  @Test("a consent channel card without an approve action carries the live card with Enter; one with approve never")
  func channelCarrier() throws {
    var state = Sample.state(session: try golden(permissionSession))
    state.transcripts[permissionSession]?.pendingPermissions = [channel("k1", allow: true), channel("k2", allow: false)]
    let cards = permissionCards(state)
    #expect(cards.map(\.permId) == ["k1", "k2"])
    #expect(cards.map(\.hookChannel) == [true, true])
    #expect(cards.map { $0.live != nil } == [false, true])
    let live = try #require(cards[1].live)
    #expect(live.enabled(.enter))
    #expect(live.enterLine == "Enter wyśle: Yes, and don't ask again for pnpm test commands in ~/project")
  }

  @Test("a channel card past its decision never carries the live card: the screen card after it does",
        arguments: ["claimed", "unknown"])
  func staleChannelCard(_ phase: String) throws {
    var state = Sample.state(session: try golden(permissionSession))
    state.transcripts[permissionSession]?.pendingPermissions = [
      channel("k1", state: phase, allow: false),
      Sample.permission(sessionId: permissionSession, permId: "p2", extra: #""canAllow":false"#),
    ]
    let cards = permissionCards(state)
    #expect(cards.map(\.permId) == ["k1", "p2"])
    #expect(cards.map { $0.live != nil } == [false, true])
  }

  @Test("a channel card left past its decision does not hide the next dialog: the dialog card next to it has the keys",
        arguments: ["claimed", "unknown"])
  func leftoverChannelCardAlone(_ phase: String) throws {
    var state = Sample.state(session: try golden(permissionSession))
    state.transcripts[permissionSession]?.pendingPermissions = [channel("k1", state: phase, allow: false)]
    let cards = permissionCards(state)
    #expect(cards.map(\.permId) == ["k1"])
    #expect(cards[0].live == nil)
    let live = try #require(dialog(state, permissionSession)?.live)
    #expect(live.live == state.liveDialog(for: permissionSession))
  }

  @Test("next to a leftover channel card the dialog card never doubles a card that carries or operates the dialog",
        arguments: ["screen-carrier", "screen-approve", "question-carrier", "unsupported", "no-field"])
  func leftoverChannelCardNoDouble(_ next: String) throws {
    var session = try golden(permissionSession)
    if next == "no-field" { session.herdrDialogLive = nil }
    var state = Sample.state(session: session)
    var pending = [channel("k1", state: "unknown", allow: false)]
    switch next {
    case "screen-carrier":
      pending.append(Sample.permission(sessionId: permissionSession, permId: "p2", extra: #""canAllow":false"#))
    case "screen-approve": pending.append(Sample.permission(sessionId: permissionSession, permId: "p2"))
    case "question-carrier":
      state.transcripts[permissionSession]?.pendingQuestions = [pauseQuestion("q1", sessionId: permissionSession)]
    case "unsupported": pending = [channel("k1", allow: false, extra: #""notes":["network-open"]"#)]
    default: break
    }
    state.transcripts[permissionSession]?.pendingPermissions = pending
    let rows = rows(state, permissionSession)
    let lives = rows.compactMap { row -> LiveDialogCardModel? in
      switch row {
      case let .permission(card): card.live
      case let .question(card): card.live
      case let .herdrDialog(card): card.live
      default: nil
      }
    }
    #expect(dialog(state, permissionSession) == nil)
    let carried = ["screen-carrier", "question-carrier"].contains(next)
    #expect(lives.count == (carried ? 1 : 0))
  }

  @Test("an unsupported channel card keeps its sentence and gets no keys, even when the server takes Enter")
  func unsupportedChannelCard() throws {
    var state = Sample.state(session: try golden(permissionSession))
    #expect(state.liveDialog(for: permissionSession)?.keys.contains(.enter) == true)
    state.transcripts[permissionSession]?.pendingPermissions = [
      channel("k1", allow: false, extra: #""notes":["network-open"]"#)
    ]
    let card = try #require(permissionCards(state).first)
    #expect(card.live == nil)
    #expect(card.consentStatus == UICopy.consentState(.unsupported))
  }

  @Test("a check box option: Enter toggles it, and the first sentence says so")
  func checkBox() throws {
    var session = try golden(questionSession)
    session.herdrDialogLive?.cursorLabel = "[ ] Posypka"
    let card = try #require(dialog(Sample.state(session: session), questionSession)?.live)
    #expect(card.enterLine == "Enter przełączy: [ ] Posypka")
    #expect(card.lead == UICopy.liveDialogLeadToggle)
    #expect(LiveDialogCards.isCheckBox("[✔] Polewa") && !LiveDialogCards.isCheckBox("2. Yes [beta]"))
  }

  /// The boxes the server reads as a check box (`SCREEN_SIGNATURES.optionCheckbox` in
  /// `server/src/herdr/dialogs/screen/signatures.ts`), which it keeps in `cursorLabel`; the label may follow the box
  /// with or without a space, and the app also takes a leading option number.
  static let checkBoxLabels: [String] = ["[ ]", "[x]", "[X]", "[✓]", "[✔]", "☐", "☑", "☒"].flatMap { box in
    ["\(box) Posypka", "\(box)Posypka", "3. \(box) Posypka"]
  }

  @Test("every box the server reads as a check box makes Enter toggle", arguments: checkBoxLabels)
  func checkBoxForms(_ label: String) {
    #expect(LiveDialogCards.isCheckBox(label))
  }

  @Test("a bracket that is not a check box at the start of the label does not", arguments: [
    "2. Yes [beta]", "[beta] Posypka", "Yes [x]", "[] Posypka", "Posypka ☐",
  ])
  func notCheckBox(_ label: String) {
    #expect(!LiveDialogCards.isCheckBox(label))
  }

  @Test("the sentence after a key: a refusal before any key says why, a key that went or may have gone says nothing")
  func noteAfterKey() throws {
    #expect(LiveDialogCards.note(.sent) == nil && LiveDialogCards.note(.uncertain) == nil)
    #expect(LiveDialogCards.note(.screenChanged) == UICopy.liveDialogScreenChanged)
    #expect(LiveDialogCards.note(.refused(reason: .inFlight, message: "x")) == UICopy.refuseMessage(.inFlight))
    #expect(LiveDialogCards.note(.refused(reason: nil, message: "Busy.")) == "Busy.")
    var ui = TranscriptUIState()
    ui.liveDialogNote = LiveDialogNote(id: "lv:3f9a0c2e7b41", text: UICopy.liveDialogScreenChanged)
    let card = try #require(dialog(Sample.state(session: try golden(permissionSession)), permissionSession, ui: ui))
    #expect(card.live?.note == UICopy.liveDialogScreenChanged)
  }

  @Test("the sentence after a key stays on every view of its occurrence and never shows on another occurrence")
  func noteBoundToOccurrence() throws {
    var session = try golden(permissionSession)
    let occurrence = try #require(session.herdrDialogLive?.id)
    var ui = TranscriptUIState()
    ui.liveDialogNote = LiveDialogNote(id: occurrence, text: UICopy.liveDialogExpired)
    session.herdrDialogLive?.rev += 1
    let nextView = Sample.state(session: session)
    #expect(dialog(nextView, permissionSession, ui: ui)?.live?.note == UICopy.liveDialogExpired)
    #expect(LiveDialogCards.kept(ui.liveDialogNote, state: nextView, sessionId: permissionSession) != nil)
    #expect(!LiveDialogCards.isLate(occurrence, state: nextView, sessionId: permissionSession))

    // Another occurrence within the same wait (`stateSince` unchanged).
    session.herdrDialogLive?.id = "lv:0000000b0b0b"
    let other = Sample.state(session: session)
    #expect(dialog(other, permissionSession, ui: ui)?.live?.note == nil)
    #expect(LiveDialogCards.kept(ui.liveDialogNote, state: other, sessionId: permissionSession) == nil)
    #expect(LiveDialogCards.isLate(occurrence, state: other, sessionId: permissionSession))

    // No card: the screen drops the sentence, and the answer is not late (VoiceOver still hears why).
    session.herdrDialogLive = nil
    let none = Sample.state(session: session)
    #expect(LiveDialogCards.kept(ui.liveDialogNote, state: none, sessionId: permissionSession) == nil)
    #expect(!LiveDialogCards.isLate(occurrence, state: none, sessionId: permissionSession))
  }
}
