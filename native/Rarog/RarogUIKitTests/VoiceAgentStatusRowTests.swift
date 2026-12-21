@testable import RarogUI
import UIKit
import XCTest

/// The time left in the status row of a voice conversation on the session screen (`VoiceAgentStatusRow`), with a
/// recording place of the test's own on a microphone center of the test's own and a clock the test moves, and the
/// sentence's ink in the field's status pill. Owner: voice agent.
@MainActor
final class VoiceAgentStatusRowTests: XCTestCase {
  /// A conversation as the row's screen holds it: no end before it is ready, the use it reports once it is.
  private final class Conversation: DictationHost {
    var microphoneUse: MicrophoneUse?
    private weak var center: DictationCenter?

    var endsAt: Date? { microphoneUse?.endsAt }

    func ready(endsAt: Date) {
      microphoneUse = MicrophoneUse(
        kind: .conversation, audio: true, openAI: true, soniox: false, phase: .listening, subject: .allSessions,
        endsAt: endsAt)
    }

    func handOff() {}
    func claimed(by center: DictationCenter) { self.center = center }
    func report() { center?.changed(self) }
  }

  private final class Clock {
    var now = Date(timeIntervalSince1970: 10_000)
  }

  /// Catches a row that takes the conversation's end when the screen wires it: a conversation has no end before it
  /// is ready, and readiness need not wire the row again (a conversation muted before it was ready keeps its
  /// indicator), so the time would never show in the last minutes.
  func testTheTimeLeftShowsForAnEndThatCameAfterTheRowWasWired() {
    let clock = Clock()
    let center = DictationCenter()
    let model = VoiceAgentTimeLeft(center: center, now: { clock.now })
    let conversation = Conversation()
    let row = VoiceAgentStatusRow()
    row.timeLeft(model, of: conversation) { [weak conversation] in conversation?.endsAt }
    row.render(.listening)
    XCTAssertNil(row.shownTimeLeft, "no end yet")

    let end = clock.now.addingTimeInterval(301)
    conversation.ready(endsAt: end)
    center.claim(conversation)
    conversation.report()
    XCTAssertNil(row.shownTimeLeft, "301 s before the end: no time")
    clock.now += 1
    conversation.report()
    XCTAssertEqual(row.shownTimeLeft, end, "the threshold's report shows the time without a new wiring")

    conversation.microphoneUse = nil
    conversation.report()
    XCTAssertNil(row.shownTimeLeft, "the end removes the time")
  }

  /// Catches a row that shows the time of another conversation's end: the model follows whatever holds the
  /// microphone, and the row shows only its own conversation's end.
  func testTheTimeLeftOfAnotherConversationDoesNotShow() {
    let clock = Clock()
    let center = DictationCenter()
    let model = VoiceAgentTimeLeft(center: center, now: { clock.now })
    let mine = Conversation()
    let other = Conversation()
    let row = VoiceAgentStatusRow()
    row.timeLeft(model, of: mine) { [weak mine] in mine?.endsAt }
    row.render(.listening)
    other.ready(endsAt: clock.now.addingTimeInterval(200))
    center.claim(other)
    other.report()
    XCTAssertNotNil(model.endsAt, "the other conversation is in its last minutes")
    XCTAssertNil(row.shownTimeLeft)
  }

  /// Catches a sentence under AA in the status pill: there it holds 4.5:1 on the pill's fill in both themes in every
  /// tone (the light theme's `run` and `wait` do not), and the dot alone carries the tone; back in the card's band the
  /// sentence takes the state's tone again. The place may come before the state or after it.
  func testSentenceHoldsContrastInThePillAndTakesTheToneInTheBand() throws {
    let row = VoiceAgentStatusRow()
    let sentence = try XCTUnwrap(
      row.subviews.compactMap { $0 as? UILabel }.first { $0.accessibilityIdentifier == "composer.voice.status" })
    let fill = try XCTUnwrap(ComposerStatusPill().backgroundColor)
    func assertHolds(_ moment: String) {
      for style in [UIUserInterfaceStyle.dark, .light] {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let ratio = JumpToBottomBarTests.contrast(
          sentence.textColor.resolvedColor(with: traits), fill.resolvedColor(with: traits))
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(moment), \(style == .dark ? "dark" : "light")")
      }
    }
    row.fit(.pill)
    for state in [VoiceAgentIndicator.connecting, .listening, .answering, .muted] {
      row.render(state)
      assertHolds("the pill, then \(state)")
    }
    row.fit(.band)
    XCTAssertEqual(sentence.textColor, VoiceStatusView.color(.err), "the band: the tone of the muted state")
    row.render(.listening)
    row.fit(.pill)
    assertHolds("listening, then the pill")
  }
}
