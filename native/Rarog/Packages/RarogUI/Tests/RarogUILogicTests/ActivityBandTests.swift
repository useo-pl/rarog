import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The field card's activity band: open from the start of a turn to its end, closed
// while idle; a row that goes blank mid-turn does not close it.

@Suite("activity band of the field card")
struct ActivityBandTests {
  private func state(_ session: String, open: String? = nil) -> AppState {
    var state = Sample.state(
      session: Sample.session(state: session), messages: [Sample.message(seq: 1, role: "user", blocks: Sample.text("zrób"))],
      open: open)
    state.sessionStream = .online
    return state
  }

  private func band(_ state: AppState) -> Bool {
    let row = ActivityRowLine.make(state: state, sessionId: "s1", now: Sample.now)
    return ActivityBand.isOpen(rowHasContent: row != nil, session: state.sessions["s1"]?.state)
  }

  @Test("idle session with an empty row: no band")
  func idle() {
    for session in ["waiting-input", "done", "interrupted", "error", "resumable", "limit-reached"] {
      #expect(!band(state(session)), "\(session)")
    }
    #expect(!ActivityBand.isOpen(rowHasContent: false, session: nil), "unknown session")
  }

  @Test("a turn holds the band: working, starting, a decision inside the turn")
  func turn() {
    #expect(band(state("running")))
    #expect(band(state("starting")))
    #expect(ActivityBand.isOpen(rowHasContent: false, session: .waitingPermission))
    #expect(ActivityBand.isOpen(rowHasContent: false, session: .waitingQuestion))
  }

  @Test("the row goes blank mid-turn (a streaming answer has its own cursor): the band stays")
  func blankMidTurn() {
    let streaming = state("running", open: "piszę…")
    #expect(ActivityRowLine.make(state: streaming, sessionId: "s1", now: Sample.now) == nil, "the row is blank")
    #expect(band(streaming), "the band stays open")
  }

  @Test("a voice conversation opens the band of an idle session")
  func conversation() {
    #expect(ActivityBand.isOpen(rowHasContent: false, session: .waitingInput, conversation: true))
    #expect(ActivityBand.isOpen(rowHasContent: false, session: nil, conversation: true))
    #expect(!ActivityBand.isOpen(rowHasContent: false, session: .waitingInput, conversation: false))
  }

  @Test("a dictation in the field opens the band of an idle session")
  func dictation() {
    #expect(ActivityBand.isOpen(rowHasContent: false, session: .waitingInput, dictating: true))
    #expect(ActivityBand.isOpen(rowHasContent: false, session: nil, dictating: true))
    #expect(!ActivityBand.isOpen(rowHasContent: false, session: .waitingInput, dictating: false))
  }

  @Test("the top line: the voice conversation, then the dictation, then the activity row")
  func topLine() {
    #expect(ActivityBand.line(conversation: true, dictating: true) == .voiceAgent)
    #expect(ActivityBand.line(conversation: true, dictating: false) == .voiceAgent)
    #expect(ActivityBand.line(conversation: false, dictating: true) == .dictation)
    #expect(ActivityBand.line(conversation: false, dictating: false) == .activity)
  }

  @Test("a transient status opens the band outside a turn")
  func transient() {
    #expect(ActivityBand.isOpen(rowHasContent: true, session: .waitingInput))
    #expect(ActivityBand.isOpen(rowHasContent: true, session: nil))
  }

  @Test("the line stands in its own card while the field hides, in the pill beside the floating row, else in the band")
  func place() {
    #expect(ActivityBand.place(fieldShown: false, floatingRow: false) == .card)
    #expect(ActivityBand.place(fieldShown: false, floatingRow: true) == .card)
    #expect(ActivityBand.place(fieldShown: true, floatingRow: true) == .pill)
    #expect(ActivityBand.place(fieldShown: true, floatingRow: false) == .band)
  }

  @Test("in the pill the card has no band, also through a turn, a conversation and a recording")
  func pillClosesTheBand() {
    for session in [SessionState.running, .starting, .waitingPermission, .waitingInput] {
      for (conversation, dictating, content) in [(false, false, true), (true, false, false), (false, true, false)] {
        let layout = ActivityBand.layout(
          place: .pill, rowHasContent: content, session: session, conversation: conversation, dictating: dictating)
        #expect(!layout.bandOpen, "\(session) \(conversation) \(dictating)")
      }
    }
  }

  @Test("the pill shows only while its line has something to say")
  func pillShowsWithContent() {
    func shown(_ content: Bool, _ session: SessionState?, conversation: Bool = false, dictating: Bool = false) -> Bool {
      ActivityBand.layout(
        place: .pill, rowHasContent: content, session: session, conversation: conversation, dictating: dictating
      ).pillShown
    }
    #expect(shown(true, .running), "a working line")
    #expect(!shown(false, .running), "a blank row mid-turn reserves nothing")
    #expect(!shown(false, .waitingInput), "idle")
    #expect(shown(true, .waitingInput), "a transient status")
    #expect(shown(false, .waitingInput, conversation: true), "the conversation's row")
    #expect(shown(false, .waitingInput, dictating: true), "the recording's row")
  }

  @Test("in the band and in the own card the band follows the turn as before, and no pill shows")
  func bandAsBefore() {
    for place in [ActivityBand.Place.band, .card] {
      let working = ActivityBand.layout(place: place, rowHasContent: false, session: .running)
      #expect(working.bandOpen && !working.pillShown, "\(place)")
      let idle = ActivityBand.layout(place: place, rowHasContent: false, session: .waitingInput)
      #expect(!idle.bandOpen && !idle.pillShown, "\(place)")
      let talking = ActivityBand.layout(place: place, rowHasContent: false, session: .waitingInput, conversation: true)
      #expect(talking.bandOpen && !talking.pillShown, "\(place)")
    }
  }
}
