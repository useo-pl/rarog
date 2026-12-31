import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The Inbox card as the screen draws it, the new-cards pill and the Inbox route of the navigation.

private func head(
  _ sessionId: String = "s1", version: String = "v1", kind: String = "result", state: String = "waiting-input",
  dialog: String? = nil
) -> InboxHead {
  let dialogField = dialog.map { #","dialog":"\#($0)""# } ?? ""
  return Sample.decode(InboxHead.self, #"""
    {"sessionId":"\#(sessionId)","turnId":"t1","version":"\#(version)","kind":"\#(kind)","state":"\#(state)",
     "at":"\#(Sample.iso(60))"\#(dialogField)}
    """#)
}

private func card(
  for sessionId: String, kind: String = "result", state: String = "waiting-input", dialog: String? = nil,
  text: String = "Done."
) -> InboxCard {
  let dialogField = dialog.map { #","dialog":\#($0)"# } ?? ""
  let escaped = String(data: try! JSONEncoder().encode(text), encoding: .utf8)!
  return Sample.decode(InboxCard.self, #"""
    {"sessionId":"\#(sessionId)","turnId":"t1","version":"v1","kind":"\#(kind)","state":"\#(state)",
     "at":"\#(Sample.iso(60))","text":\#(escaped),"truncated":false\#(dialogField)}
    """#)
}

private func model(
  _ sessionId: String = "s1", version: String = "v1", kind: String = "result", state: String = "waiting-input",
  dialog: String? = nil, cardDialog: String? = nil, held: Bool = false, decision: Bool = false,
  sessionState: String? = nil, extra: String = ""
) -> InboxCardModel {
  let head = head(sessionId, version: version, kind: kind, state: state, dialog: dialog)
  let session = Sample.session(id: sessionId, state: sessionState ?? state, extra: extra)
  return InboxCardModel(
    head: head, session: session, card: card(for: sessionId, kind: kind, state: state, dialog: cardDialog), held: held,
    decision: decision, freshResult: false, takesReply: head.takesReply(of: session),
    takesVoice: head.takesVoice(of: session, access: .open))
}

@MainActor
@Suite("Inbox card model, new-cards pill and route")
struct InboxCardModelTests {
  @Test("what stands under the message: decision buttons, the pane dialog, Open session, the reply field, or nothing")
  func footer() {
    #expect(model(kind: "decision", state: "waiting-permission", dialog: "permission", decision: true).footer == .decision)
    #expect(model(kind: "decision", state: "waiting-permission", dialog: "permission").footer == .openSession)
    #expect(
      model(kind: "decision", state: "waiting-permission", dialog: "panel", cardDialog: #"{"kind":"panel"}"#).footer
        == .paneDialog)
    #expect(model(kind: "result").footer == .reply, "only a result card takes a reply")
    #expect(
      model(kind: "result", extra: #""termId":"0123456789abcdef""#).footer == .openSession,
      "a session in a Rarog terminal has no transcript for the reply's echo: its card leads to the session")
    #expect(model(kind: "failed", state: "error").footer == InboxCardModel.Footer.none)
  }

  @Test("the voice agent button: result and decision cards of a session with a transcript; no stop, no terminal session")
  func voiceButton() {
    #expect(model(kind: "result").voice)
    #expect(model(kind: "decision", state: "waiting-permission", dialog: "permission", decision: true).voice)
    #expect(model(kind: "decision", state: "waiting-question", dialog: "question").voice)
    #expect(!model(kind: "failed", state: "error").voice, "a stop has no conversation")
    #expect(
      !model(kind: "result", extra: #""termId":"0123456789abcdef""#).voice,
      "a session in a Rarog terminal has no transcript for the conversation")
    #expect(
      !model(kind: "decision", state: "waiting-permission", dialog: "permission", extra: #""termId":"0123456789abcdef""#)
        .voice)
  }

  @Test("a held card of a working session cannot be removed; any card of a standing session can")
  func removable() {
    #expect(model().removable)
    #expect(model(held: true).removable)
    #expect(!model(held: true, sessionState: "running").removable)
    #expect(model(sessionState: "running").removable)
  }

  // Catches also: ⌫ removing the focused card under a drawer, open or on its way open from a lift, before the drawer's
  // key responder takes the keyboard.
  @Test("⌫ removes the focused card only when it can be removed, nobody types and no sheet or drawer covers the screen")
  func keyRemovalTarget() {
    let cards = [model("a"), model("b", held: true, sessionState: "running")]
    let target = { (focused: String?, typing: Bool, sheet: Bool, drawer: Bool) in
      InboxCardModel.keyRemovalTarget(
        focused: focused, cards: cards, typing: typing, sheetAbove: sheet, drawerAbove: drawer)?.id
    }
    #expect(target("a", false, false, false) == "a")
    #expect(target(nil, false, false, false) == nil, "no focused card: the key is not the Inbox's")
    #expect(target("gone", false, false, false) == nil, "the focused card left the screen")
    #expect(target("b", false, false, false) == nil, "a held card of a working session cannot be removed")
    #expect(target("a", true, false, false) == nil, "a field keeps its own ⌫")
    #expect(target("a", false, true, false) == nil, "a sheet over the screen takes the keys")
    #expect(target("a", false, false, true) == nil, "a drawer over the screen takes the keys")
  }

  @Test("the header is the list row: same state word and the session name for the toast")
  func header() {
    let card = model(kind: "decision", state: "waiting-permission", dialog: "permission")
    #expect(card.row.status == RowStatus(Sample.session(state: "waiting-permission")))
    #expect(card.name == "willow · zapis notatek")
    #expect(card.text == "Done.")
  }

  @Test("a new card below the top makes the pill with its state; the top clears it; held cards are not new")
  func newCardsPill() {
    var pill = InboxNewCards()
    let first = [model("a", state: "waiting-input")]
    pill.update(first, atTop: false)
    #expect(pill.side(first) == nil)

    let arrived = [model("b", kind: "decision", state: "waiting-permission")] + first
    pill.update(arrived, atTop: false)
    let side = pill.side(arrived)
    #expect(side?.waiting == 1)
    #expect(side?.count == 1)
    #expect(side?.target == .session("b"))

    let heldChange = [model("b", kind: "decision", state: "waiting-permission"), model("a", version: "v2", held: true)]
    pill.update(heldChange, atTop: false)
    #expect(pill.side(heldChange)?.count == 1)

    pill.reachedTop()
    #expect(pill.side(heldChange) == nil)

    let atTop = [model("c", kind: "failed", state: "error")] + heldChange
    pill.update(atTop, atTop: true)
    #expect(pill.side(atTop) == nil)
  }

  // Catches: holds that end when the drawer opens or closes over the session opened from a card, a way back through
  // the list's Inbox entry that ends them for a moment (the core would drop the held cards and their texts), and
  // holds that outlive another screen.
  @Test("the list as a drawer: Open session replaces the Inbox, the drawer keeps the holds, the Inbox entry returns")
  func drawerReplacesTheInbox() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    navigation.openInbox()
    navigation.openSessionFromInbox("s1")
    #expect(navigation.detail == .session("s1"), "the session replaces the Inbox")
    #expect(navigation.inboxStands, "the holds of the Inbox stay")

    navigation.toggleList()
    #expect(navigation.drawerOpen)
    #expect(navigation.inboxStands, "the open drawer keeps the holds")
    navigation.toggleList()
    #expect(navigation.inboxStands, "the toggle's close keeps the holds")
    navigation.toggleList()
    navigation.closeDrawerFromOutside()
    #expect(navigation.inboxStands, "a tap beside the drawer keeps the holds")
    navigation.toggleList()
    navigation.selectSession("s1")
    #expect(navigation.inboxStands, "the same session picked in the drawer keeps the holds")
    #expect(navigation.detail == .session("s1"))

    navigation.toggleList()
    navigation.openInbox()
    #expect(navigation.detail == .inbox, "the list's Inbox entry brings the Inbox back")
    #expect(navigation.inboxStands)
    #expect(!navigation.drawerOpen, "the screen picked in the drawer stands uncovered")

    navigation.openSessionFromInbox("s1")
    navigation.toggleList()
    navigation.selectSession("s2")
    #expect(!navigation.inboxStands, "another screen ends the holds")
  }

  // Catches: the session opened from a card that stands in a Rarog terminal losing the holds when its screen takes
  // the terminal's route, and the same screen picked again in the list (its session route, which the terminal's route
  // takes back at once) ending them for that moment.
  @Test("the session opened from a card keeps the holds on its terminal's route, also picked again in the drawer")
  func hostedSessionPickedAgainKeepsTheInbox() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = AppState(clientBuild: 1)
    state.sessions["s1"] = Sample.session(state: "waiting-input", extra: #""termId":"0123456789abcdef""#)
    navigation.noteListPlacement(.drawer)
    navigation.openInbox()
    navigation.openSessionFromInbox("s1")
    navigation.settleHostedRoute(state)
    #expect(navigation.detail == .terminal("0123456789abcdef"), "the screen takes its terminal's route")
    #expect(navigation.inboxBehindSession, "the holds of the Inbox stay on the terminal's route")
    navigation.toggleList()
    navigation.selectSession("s1")
    #expect(navigation.inboxStands, "the same session picked again keeps the holds")
    navigation.settleHostedRoute(state)
    #expect(navigation.detail == .terminal("0123456789abcdef"))
    #expect(navigation.inboxStands, "back on the terminal's route the holds stay")

    navigation.selectSession("s2")
    #expect(!navigation.inboxStands, "another session ends the holds")
  }

  @Test("the transcript stream follows the voice target only while the Inbox is on screen; a session on screen wins")
  func voiceTargetStream() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.openInbox()
    #expect(navigation.transcriptSessionId == nil, "the Inbox alone opens no session stream")
    navigation.setInboxVoiceTarget("s1")
    #expect(navigation.transcriptSessionId == "s1")
    #expect(navigation.selectedSessionId == nil, "the list selection and the session screen do not follow it")
    navigation.openSessionFromInbox("s2")
    #expect(navigation.transcriptSessionId == "s2")
    navigation.openInbox()
    #expect(navigation.transcriptSessionId == "s1")
    navigation.openList()
    #expect(navigation.transcriptSessionId == nil, "off the Inbox a stale target opens nothing")
    navigation.openInbox()
    navigation.setInboxVoiceTarget(nil)
    #expect(navigation.transcriptSessionId == nil)
  }

  @Test("the Inbox has no inspector, no project and no terminal route")
  func noInspector() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var state = AppState(clientBuild: 1)
    state.sessions["s1"] = Sample.session()
    navigation.openInbox()
    #expect(navigation.inspectorSession(state) == nil)
    #expect(navigation.currentProjectCwd(state) == nil)
    #expect(navigation.terminalRoute(state) == nil)
    #expect(!navigation.shortcutMenu(state).canToggleInspector)
  }
}
