import Foundation
import Observation
import RarogContract
import RarogCore

// The consent flow of the voice conversation across sessions from the session list button. Owner: voice agent.
// Without UIKit, so `swift test` checks it on macOS (`VoiceAgentSessionsConsentFlowTests`); the sheet that shows it:
// `VoiceAgentSessionsConsentSheet.swift`.
//
// - With the voice agent turned off the flow shows the voice agent's consent first, then the mode's; with it on, only
//   the mode's. Each consent is stored by its own accept button: "Agree and Turn On" turns the voice agent on, as on
//   the Settings page, even when the mode's consent is declined after it.
// - A mode's consent that stays stored while the voice agent is off (`VoiceAgentSettings.disable()` keeps it) is not
//   asked again: after the voice agent's consent the conversation starts.
// - The flow ends with a start exactly once, after the last consent; a decline or the close button ends it with no
//   start and stores nothing more.
// - The loop across sessions (`loopOffered`: the server offers it, `AppState.companionLoopOffered`): the mode's page
//   shows the text that names the loop, and its accept stores that text's version (`acceptLoopConsent`). A mode's
//   consent to the text without the loop gets the loop's page at a start (`Step.loop`, the same text): its accept
//   stores the loop's version, its second button starts the conversation without the loop and stores nothing, and
//   the close button starts nothing. The question comes again at the next start. A server without the loop asks
//   nothing new. The version stored is always the version of the text on screen: `loopOffered` is fixed at the
//   flow's start.

@MainActor
@Observable
final class VoiceAgentSessionsConsentFlow {
  /// The consent page on screen.
  enum Step: Sendable, Equatable {
    /// The voice agent's consent (the Settings page's text).
    case voiceAgent
    /// The mode's own consent.
    case sessions
    /// The mode's consent is to the text without the loop and the server offers the loop: the text that names it,
    /// with a second button that starts without the loop.
    case loop
  }

  /// The page on screen; `nil` = the flow ended (the sheet closes).
  private(set) var step: Step?

  @ObservationIgnored private let settings: VoiceAgentSettings
  @ObservationIgnored private let loopOffered: Bool
  @ObservationIgnored private let start: @MainActor () -> Void

  /// `loopOffered`: the server offers the loop across sessions; `start`: the conversation's start, called once when
  /// the last consent is given or the loop is declined.
  init(settings: VoiceAgentSettings, loopOffered: Bool = false, start: @escaping @MainActor () -> Void) {
    self.settings = settings
    self.loopOffered = loopOffered
    self.start = start
    step = Self.firstStep(settings, loopOffered: loopOffered)
  }

  /// The first page the flow needs; `nil` when every consent it asks for is given.
  static func firstStep(_ settings: VoiceAgentSettings, loopOffered: Bool = false) -> Step? {
    if !settings.enabled { return .voiceAgent }
    return modeStep(settings, loopOffered: loopOffered)
  }

  /// A start asks for the loop's consent first: the server offers the loop, the mode's consent is given and the loop
  /// is not allowed, so that consent is to the text without the loop (read with the voice agent on: at a start and
  /// after the voice agent's page). The session list's button opens the consent sheet instead of starting
  /// (`VoiceAgentSessionsListAction.tap(_:navigation:asksLoop:)`).
  static func asksLoop(_ settings: VoiceAgentSettings, loopOffered: Bool) -> Bool {
    loopOffered && settings.sessionsEnabled && !settings.loopAllowed
  }

  /// The page after the voice agent's consent.
  private static func modeStep(_ settings: VoiceAgentSettings, loopOffered: Bool) -> Step? {
    if !settings.sessionsEnabled { return .sessions }
    if asksLoop(settings, loopOffered: loopOffered) { return .loop }
    return nil
  }

  /// "Agree and Turn On" on the voice agent's page: the voice agent is on; the mode's page or the loop's follows
  /// unless the consent it asks for is stored.
  func acceptVoiceAgent() {
    guard step == .voiceAgent else { return }
    settings.acceptConsent()
    if let next = Self.modeStep(settings, loopOffered: loopOffered) {
      step = next
    } else {
      finish()
    }
  }

  /// "Agree and Start" on the mode's page or the loop's: the version of the text on screen is stored and the
  /// conversation starts.
  func acceptSessions() {
    guard step == .sessions || step == .loop else { return }
    if loopOffered {
      settings.acceptLoopConsent()
    } else {
      settings.acceptSessionsConsent()
    }
    finish()
  }

  /// The loop page's second button: the conversation starts without the loop and nothing is stored, so the next start
  /// asks again.
  func declineLoop() {
    guard step == .loop else { return }
    finish()
  }

  /// Cancel on the voice agent's or the mode's page, the close button or the dismiss gesture: no start.
  func cancel() {
    step = nil
  }

  /// The page's text: the voice agent's consent with its own accept button, or the mode's with "Agree and Start".
  func content(language: CopyLanguage = .current) -> VoiceAgentConsentContent? {
    switch step {
    case .voiceAgent:
      VoiceAgentConsentContent(
        title: UICopy.voiceAgentConsentTitle(language: language),
        paragraphs: UICopy.voiceAgentConsentParagraphs(language: language),
        accept: UICopy.voiceAgentConsentAccept(language: language),
        cancel: UICopy.voiceAgentConsentCancel(language: language))
    case .sessions:
      VoiceAgentConsentContent(
        title: UICopy.voiceAgentSessionsConsentTitle(language: language),
        paragraphs: UICopy.voiceAgentSessionsConsentParagraphs(loop: loopOffered, language: language),
        accept: UICopy.voiceAgentSessionsConsentStart(language: language),
        cancel: UICopy.voiceAgentConsentCancel(language: language))
    case .loop:
      VoiceAgentConsentContent(
        title: UICopy.voiceAgentSessionsConsentTitle(language: language),
        paragraphs: UICopy.voiceAgentSessionsConsentParagraphs(loop: true, language: language),
        accept: UICopy.voiceAgentSessionsConsentStart(language: language),
        cancel: UICopy.voiceAgentSessionsConsentStartWithoutReports(language: language))
    case nil:
      nil
    }
  }

  private func finish() {
    step = nil
    start()
  }
}
