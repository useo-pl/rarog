import Foundation
import RarogContract
import RarogContractFixtures
import RarogCore
@testable import RarogUI
import Testing

// The live dialog card model: which card carries it, the Enter line, the keys it may send now, and the sentence after
// a key. Owner: cards.

/// A session of the golden live card snapshot (`sessions-snapshot.live-dialog.json`): `herdr-w9-p21` is a permission
/// with the cursor on a lasting option and every key, `herdr-w9-p22` a question cut at the top without Enter.
private func golden(_ id: String) throws -> SessionSummary {
  let data = try GoldenFrames.shared.dataField("sessions-snapshot.live-dialog.json")
  let frame = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  let sessions = try #require(frame["sessions"] as? [[String: Any]])
  let session = try #require(sessions.first { $0["id"] as? String == id })
  return try JSONDecoder().decode(SessionSummary.self, from: JSONSerialization.data(withJSONObject: session))
}

private let permissionSession = "herdr-w9-p21"
private let questionSession = "herdr-w9-p22"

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

  @Test("Enter is off between a key and its answer; the answer brings the next view with its keys")
  func enterOffWhileKeyWaits() throws {
    var state = Sample.state(session: try golden(permissionSession))
    let live = try #require(state.liveDialog(for: permissionSession))
    let wait = DialogLiveWait(view: DialogLiveView(live), key: .down)
    state.apply(.dialogLive(.keyStarted(sessionId: permissionSession, wait: wait)), now: Sample.now)
    let waiting = try #require(dialog(state, permissionSession)?.live)
    #expect(!waiting.enabled(.enter) && !waiting.enabled(.escape) && waiting.keys.isEmpty)
    #expect(waiting.waiting == .down)
    #expect(waiting.waitingLine == "Wysłano ↓ → czekam na terminal.")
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
