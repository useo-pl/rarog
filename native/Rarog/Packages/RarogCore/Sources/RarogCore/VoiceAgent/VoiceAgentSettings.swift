import Foundation
import Observation

// Ustawienia agenta głosowego na urządzeniu. Właściciel: agent głosowy.
//
// Klucz API OpenAI i model rozmowy trzyma serwer Raroga (jak klucz Soniox); na rozmowę apka dostanie od serwera
// tylko klucz krótkotrwały. Tu są wyłącznie decyzje tego urządzenia:
// - Jedyna droga do włączenia to zgoda z ekranu zgody (`acceptConsent`); przełącznik bez zgody wraca do „wyłączone”.
//   Zgoda dotyczy wersji tekstu (`consentVersion`): zgoda na starszy tekst przy starcie znaczy brak zgody.
// - Wyłączenie kasuje zgodę, więc ponowne włączenie znów pyta.
// - The voice conversation across sessions has its own consent with its own version (`sessionsConsentVersion`),
//   given and withdrawn apart from the consent above. Its text adds to the voice agent's, so the mode runs only
//   with both (`sessionsAllowed`); the conversation at a session needs only the consent above.
// - The loop across sessions (the app reports finished sessions by voice, the microphone stays open in standby) runs
//   only on the mode's text that names it (`loopConsentVersion`, `loopAllowed`). The mode itself runs on either text,
//   and withdrawing the mode's consent removes both, because one stored number holds the version of the mode's text.
// - Soniox reading speed from `speechSpeeds`; it applies from the next conversation.
// - Whether a running conversation or dictation survives the background (`BackgroundRecording`) rides along: device
//   state, not a choice, and nothing of it is stored.
// Ekran: `RarogUI/Views/VoiceAgent/`.

/// Ustawienia agenta głosowego na tym urządzeniu.
@MainActor
@Observable
public final class VoiceAgentSettings {
  /// Wersja tekstu zgody (`voiceAgent.consent.*` w katalogu RarogUI). Zmiana tego, co idzie do OpenAI albo gdzie
  /// żyje klucz, ją podnosi. Wersja 2: klucz OpenAI na serwerze Raroga, telefon dostaje klucz krótkotrwały.
  /// Version 3: when the server offers Soniox speech, the text of the agent's answers goes to Soniox in the EU to be
  /// read aloud (`voiceAgent.consent.speech`); a consent to version 2 no longer turns the feature on.
  /// Version 4: Soniox always reads the answers (no OpenAI voice), so the Soniox sentence has no condition, and the
  /// cost names the measured price of the text-only conversation and the Soniox account.
  public static let consentVersion = 4
  /// Version of the consent text of the voice conversation across sessions (its own text, apart from
  /// ``consentVersion``).
  public static let sessionsConsentVersion = 1
  /// Version of the mode's consent text that also names the loop across sessions: the app tells by voice when a
  /// session finishes and sends that session's last turn to OpenAI without being asked, and while the conversation
  /// stands by the microphone stays open and its sound keeps going to OpenAI. The mode runs on this text or on
  /// ``sessionsConsentVersion``; only this one allows the loop (``loopAllowed``).
  public static let loopConsentVersion = 2

  @ObservationIgnored private let preferences: VoiceAgentPreferences

  /// Włączone na tym urządzeniu (zgoda na bieżący tekst). Czy serwer daje rozmowę, mówi on sam.
  public private(set) var enabled: Bool
  /// The version of the mode's consent text given on this device (``sessionsConsentVersion`` or
  /// ``loopConsentVersion``); `nil` = none, also for any other stored number.
  private var sessionsConsent: Int?
  /// The voice conversation across sessions has the consent to one of its texts on this device. Stored apart from
  /// ``enabled``: the conversation at a session needs only its own consent, and turning the voice agent off
  /// (``disable()``) leaves this one stored.
  public var sessionsEnabled: Bool { sessionsConsent != nil }
  /// The voice conversation across sessions may run on this device: the voice agent is on and the mode has its
  /// consent. The mode's text names only what it adds to the voice agent's.
  public var sessionsAllowed: Bool { enabled && sessionsEnabled }
  /// The loop across sessions may run on this device: the mode may run and its consent is to the text that names the
  /// loop (``loopConsentVersion``). Whether the server offers the loop: `AppState.loopOn(sonioxAllowed:loopAllowed:)`.
  public var loopAllowed: Bool { sessionsAllowed && sessionsConsent == Self.loopConsentVersion }
  /// Soniox reading speed (`speed` of the start frame), one of ``speechSpeeds``.
  public private(set) var speechSpeed: Double
  /// Whether a running conversation or dictation survives the background on this device (``BackgroundRecording``):
  /// the device's state, not a choice, kept here because every reader of the voice settings needs it.
  public let background: BackgroundRecording

  /// Reading speeds the page offers. Soniox takes 0.7–1.3, 1.0 normal; the owner asked only for faster reading.
  public static let speechSpeeds: [Double] = [1.0, 1.1, 1.2, 1.3]
  public static let defaultSpeechSpeed = 1.0

  public init(preferences: VoiceAgentPreferences, background: BackgroundRecording = BackgroundRecording()) {
    self.preferences = preferences
    self.background = background
    enabled = preferences.consent == Self.consentVersion
    sessionsConsent = preferences.sessionsConsent.flatMap { Self.sessionsConsentVersions.contains($0) ? $0 : nil }
    speechSpeed =
      preferences.speechSpeed.flatMap { Self.speechSpeeds.contains($0) ? $0 : nil } ?? Self.defaultSpeechSpeed
  }

  /// Apka: preferencje w `UserDefaults`; `noTiles`: the device shows no Live Activity tiles (``BackgroundRecording``).
  public static func live(defaults: UserDefaults, noTiles: Bool = false) -> VoiceAgentSettings {
    VoiceAgentSettings(
      preferences: VoiceAgentPreferences(defaults: defaults), background: BackgroundRecording(noTiles: noTiles))
  }

  /// Testy i tryb testów UI: preferencje w pamięci.
  public static func memory() -> VoiceAgentSettings {
    VoiceAgentSettings(preferences: .memory())
  }

  /// Zgoda z ekranu zgody: włącza funkcję i zapisuje wersję tekstu.
  public func acceptConsent() {
    preferences.consent = Self.consentVersion
    enabled = true
  }

  /// Wyłączenie: kasuje zgodę.
  public func disable() {
    preferences.consent = nil
    enabled = false
  }

  /// The consent of the mode across sessions to the text without the loop: stores the version of that text, so the
  /// loop stays off (``loopAllowed``).
  public func acceptSessionsConsent() {
    storeSessionsConsent(Self.sessionsConsentVersion)
  }

  /// The consent of the mode across sessions to the text that names the loop: only the accept button of a page that
  /// showed that text calls it. The mode may run and so may the loop.
  public func acceptLoopConsent() {
    storeSessionsConsent(Self.loopConsentVersion)
  }

  /// Withdrawing the consent of the mode across sessions, whichever text it was to: the mode and the loop both lose
  /// it, and a running conversation across sessions ends.
  public func withdrawSessionsConsent() {
    preferences.sessionsConsent = nil
    sessionsConsent = nil
  }

  /// The texts of the mode's consent that let the mode run.
  private static let sessionsConsentVersions: Set<Int> = [sessionsConsentVersion, loopConsentVersion]

  private func storeSessionsConsent(_ version: Int) {
    preferences.sessionsConsent = version
    sessionsConsent = version
  }

  /// Reading speed from ``speechSpeeds``; any other value — no change.
  public func choose(speechSpeed: Double) {
    guard Self.speechSpeeds.contains(speechSpeed) else { return }
    preferences.speechSpeed = speechSpeed
    self.speechSpeed = speechSpeed
  }
}
