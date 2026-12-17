import Foundation
@testable import RarogUI
import Testing

// Where the voice conversation across sessions stands (`VoiceAgentSessionsPlacement`), what stands above the screen
// and in the session screen's header, and what the session list's header shows of it
// (`VoiceAgentSessionsListHeader`), without a view. The content itself: `VoiceAgentSessionsBarContentTests`.
// Owner: voice agent.

@Suite("voice conversation across sessions: the list header or the session header")
struct VoiceAgentSessionsBarPlacementTests {
  static let running = VoiceAgentSessionsBarContent(indicator: .listening, running: true)
  static let prompt = VoiceAgentShownPrompt(project: "atlas", name: "demo", text: "Run the tests\nthen report")

  /// A screen of the app: whether a screen is open, whether the list is hidden beside or over it, and which headers
  /// stand on screen there. Every route of `DetailView` (the Inbox's too) has the session header; the list stands
  /// alone with no screen open, beside the screen in its column, or as the open drawer over it.
  struct Screen: Sendable, CustomTestStringConvertible {
    let name: String
    let detailOnTop: Bool
    let listHidden: Bool
    let place: VoiceAgentSessionsPlacement
    var testDescription: String { name }

    var listVisible: Bool { !listHidden }
    var sessionVisible: Bool { detailOnTop }
  }

  /// Every layout and route: the list alone, a screen with the drawer closed or open, the column shown or hidden,
  /// the Inbox on the route or a session (also one opened from an Inbox card, and a terminal route, which stand on the
  /// session header alike).
  static let screens: [Screen] = [
    Screen(name: "phone list alone", detailOnTop: false, listHidden: false, place: .listHeader),
    Screen(name: "phone session or terminal, drawer closed", detailOnTop: true, listHidden: true,
           place: .sessionHeader),
    Screen(name: "phone session, drawer open", detailOnTop: true, listHidden: false, place: .listHeader),
    Screen(name: "phone Inbox, drawer closed", detailOnTop: true, listHidden: true, place: .sessionHeader),
    Screen(name: "phone Inbox, drawer open", detailOnTop: true, listHidden: false, place: .listHeader),
    Screen(name: "iPad list beside a session or the Inbox", detailOnTop: true, listHidden: false, place: .listHeader),
    Screen(name: "iPad list beside nothing chosen", detailOnTop: false, listHidden: false, place: .listHeader),
    Screen(name: "iPad session or Inbox, list column hidden", detailOnTop: true, listHidden: true,
           place: .sessionHeader),
  ]

  // Catches: a screen without a header that carries the circle (the running conversation could not be ended there),
  // and the circle in the session header where the list header stands beside or over it.
  @Test("every screen: the header on screen that shows the conversation", arguments: screens)
  func place(screen: Screen) {
    let place = VoiceAgentSessionsPlacement.of(listHidden: screen.listHidden)
    #expect(place == screen.place)
    switch place {
    case .listHeader: #expect(screen.listVisible, "the list header on screen")
    case .sessionHeader: #expect(screen.sessionVisible && !screen.listVisible, "the session header alone")
    }
  }

  // Catches: the lit circle twice (the list header beside the session header on iPad), nowhere, or in a header that
  // is off screen; an end sentence lost or shown twice; a waiting prompt's card missing or twice; and anything above
  // the screen while the conversation only runs, which would move the screen at every start.
  @Test("every screen: one circle while the conversation runs, one end sentence after it, one prompt card",
    arguments: screens)
  func invariant(screen: Screen) {
    let prompting = VoiceAgentSessionsBarContent(indicator: .listening, running: true, prompt: Self.prompt)
    let ended = VoiceAgentSessionsBarContent(indicator: .ended(.speechOff), running: false)
    let place = screen.place
    for content in [nil, Self.running, prompting, ended] {
      let name = "\(screen.name), \(String(describing: content))"
      // The list header and its strip do not read the place: they stand where the list is on screen.
      let list = screen.listVisible ? VoiceAgentSessionsListHeader.make(content: content, action: nil) : nil
      var circles = 0, sentences = 0, cards = 0
      if case .circle = list?.trailing { circles += 1 }
      if screen.sessionVisible, place.sessionHeaderCircle(content) != nil { circles += 1 }
      switch list?.strip {
      case .prompt: cards += 1
      case .notice: sentences += 1
      case .none?, nil: break
      }
      switch place.above(content) {
      case let .notice(indicator):
        #expect(indicator == content?.indicator, "\(name): the end sentence's own state")
        sentences += 1
      case let .prompt(prompted):
        #expect(prompted.prompt != nil, "\(name): the card above the screen only with a waiting prompt")
        cards += 1
      case nil:
        break
      }
      let running = content?.running ?? false
      #expect(circles == (running ? 1 : 0), "\(name): \(circles) lit circles")
      #expect(sentences == (content != nil && !running ? 1 : 0), "\(name): \(sentences) end sentences")
      #expect(cards == (content?.prompt == nil ? 0 : 1), "\(name): \(cards) prompt cards")
      if content == Self.running {
        #expect(place.above(content) == nil, "\(name): nothing above the screen while the conversation only runs")
      }
    }
  }

  @Test("the session header's circle takes the state's indicator")
  func headerCircleIndicator() {
    let answering = VoiceAgentSessionsBarContent(indicator: .answering, running: true)
    #expect(VoiceAgentSessionsPlacement.sessionHeader.sessionHeaderCircle(answering) == .answering)
    #expect(VoiceAgentSessionsPlacement.listHeader.sessionHeaderCircle(answering) == nil)
  }

  // Catches: a header that swaps the title for the state or leaves the waveform glyph while the conversation runs,
  // so the lit circle that ends it is nowhere on the list screen, and a strip that pushes the list down while the
  // conversation only runs.
  @Test("a running conversation: the title stays and the lit circle in the state's tone stands in place of the glyph",
    arguments: [VoiceAgentIndicator.connecting, .listening, .answering, .muted])
  func running(indicator: VoiceAgentIndicator) {
    let content = VoiceAgentSessionsBarContent(indicator: indicator, running: true)
    let header = VoiceAgentSessionsListHeader.make(content: content, action: .running)
    #expect(header == VoiceAgentSessionsListHeader(trailing: .circle(indicator), strip: .none))
  }

  // Catches: a waiting prompt whose card does not stand under the header, and a card that does not say what the
  // user answers now that no state sentence stands in the header.
  @Test("a waiting prompt: the lit circle stays and the card in the strip opens with the question")
  func waitingPrompt() throws {
    let content = VoiceAgentSessionsBarContent(
      indicator: .listening, running: true, prompt: Self.prompt)
    let header = VoiceAgentSessionsListHeader.make(content: content, action: .running)
    #expect(header == VoiceAgentSessionsListHeader(trailing: .circle(.listening), strip: .prompt(Self.prompt)))
    let caption = try #require(content.stripPromptCaption)
    #expect(caption.question == UICopy.voiceAgentSessionsPromptQuestion)
    #expect(caption.question + caption.tail == UICopy.list([caption.question, "atlas", "demo"], .dot))
    let plain = VoiceAgentSessionsBarContent(indicator: .listening, running: true)
    #expect(plain.stripPromptCaption == nil)
  }

  // Catches: an end sentence with no place on the list screen, and a header that keeps the lit circle after the
  // end.
  @Test("after the end: the glyph comes back and the end sentence stands in the strip",
    arguments: [VoiceAgentIndicator.closed(.background), .ended(.speechFailed)])
  func ended(indicator: VoiceAgentIndicator) {
    let header = VoiceAgentSessionsListHeader.make(
      content: VoiceAgentSessionsBarContent(indicator: indicator, running: false), action: .start)
    #expect(header == VoiceAgentSessionsListHeader(trailing: .glyph, strip: .notice(indicator)))
    #expect(indicator.tone == .err, "the strip's dot in the error tone")
  }

  @Test("no conversation: the glyph where the mode is offered, nothing where it is not, no strip")
  func idle() {
    for action in [VoiceAgentSessionsListAction.start, .consent] {
      #expect(
        VoiceAgentSessionsListHeader.make(content: nil, action: action)
          == VoiceAgentSessionsListHeader(trailing: .glyph, strip: .none))
    }
    for action in [VoiceAgentSessionsListAction.hidden, nil] {
      #expect(
        VoiceAgentSessionsListHeader.make(content: nil, action: action)
          == VoiceAgentSessionsListHeader(trailing: .none, strip: .none))
    }
  }

  // Catches: a conversation that still runs after the mode stopped being offered (its end follows the store's next
  // change) losing the circle that ends it, and an owner that runs before the slot hands its state on showing the
  // waveform glyph, whose tap would end it.
  @Test("a running conversation keeps the lit circle where the mode is no longer offered and before its state")
  func runningWithoutTheMode() {
    let action = VoiceAgentSessionsListAction.make(entry: .hidden, isActive: true)
    #expect(action == .running)
    #expect(VoiceAgentSessionsListHeader.make(content: Self.running, action: action).trailing == .circle(.listening))
    #expect(VoiceAgentSessionsListHeader.make(content: nil, action: action).trailing == .circle(.connecting))
  }

  // Catches: the feed the root writes over the whole screen changing at every open and close of the list's drawer
  // while nothing of the conversation moves, which sends every reader under the root a new environment at each flip;
  // and a running conversation's circle that stays behind in the session header when the list comes over it.
  @Test("the feed changes with the drawer only where a running conversation's circle moves between the headers")
  func feedAcrossPlacements() {
    let prompting = VoiceAgentSessionsBarContent(indicator: .listening, running: true, prompt: Self.prompt)
    let ended = VoiceAgentSessionsBarContent(indicator: .ended(.speechOff), running: false)
    for (content, moves) in [(nil, false), (ended, false), (Self.running, true), (prompting, true)] {
      let list = VoiceAgentSessionsFeed(content: content, placement: .listHeader, dismiss: {})
      let session = VoiceAgentSessionsFeed(content: content, placement: .sessionHeader, dismiss: {})
      #expect((list != session) == moves, "\(String(describing: content))")
      #expect(list.sessionHeaderCircle == nil, "no circle in the session header under the list")
      #expect(session.sessionHeaderCircle == (moves ? content?.indicator : nil))
    }
  }
}
