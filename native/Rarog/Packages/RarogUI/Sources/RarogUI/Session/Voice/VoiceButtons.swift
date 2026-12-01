#if os(iOS)
import UIKit

// The dictation mic (`docs/design.md`: Stop, mic and paper clip flat, the dot carries the color); the status row is in
// `VoiceStatusView.swift`. Owner: dictation.

/// Mikrofon pola: w rzędzie kontrolek, tuż przed „Wyślij” (`ComposerView.installVoice`). Nagranie kończy drugie
/// stuknięcie i tekst zostaje w polu. Osobnego „×” anulowania nie ma —
/// podyktowany tekst poprawia się w polu jak każdy inny.
@MainActor
final class VoiceButtons {
  let mic = RingButton(type: .system)
  /// Podpowiedź „Mikrofon (⌥⌘M)” po najechaniu kursorem.
  private(set) var tip: ShortcutTipTracker?

  var onMic: (() -> Void)?

  init() {
    // Dictation is the main way in, so the mic (`RingButton.plated`) is as big as Send with a brighter icon than the
    // other control circles; the white fill stays with a filled Send.
    mic.translatesAutoresizingMaskIntoConstraints = false
    mic.plated = true
    // Szerokość 999, nie 1000: schowany mikrofon dostaje od stosu rzędu kontrolek szerokość 0 z priorytetem 1000 — jak
    // „Schowaj klawiaturę” w `ComposerActionBar`.
    let width = mic.widthAnchor.constraint(equalToConstant: Self.side)
    width.priority = .required - 1
    NSLayoutConstraint.activate([width, mic.heightAnchor.constraint(equalToConstant: Self.side)])
    mic.accessibilityIdentifier = "composer.mic"
    mic.accessibilityLabel = UICopy.voiceMic
    mic.largeContentTitle = UICopy.voiceMic
    mic.showsLargeContentViewer = true
    mic.addAction(UIAction { [weak self] _ in self?.onMic?() }, for: .primaryActionTriggered)
    tip = ShortcutTipTracker(view: mic, line: ShortcutTipLine(UICopy.voiceMic, .dictation))
    render(available: false, recording: false, enabled: true)
  }

  /// `available` = mikrofon na miejscu (gospodarz pola wiadomości daje go zawsze: brak dyktowania na serwerze
  /// zmienia trasę, nie chowa mikrofonu); `recording` = mikrofon otwarty albo się otwiera; `enabled` = pole przyjmuje
  /// tekst. `conversationMuted`: a voice agent conversation runs (`nil` = none), so the mic mutes it instead of
  /// dictating.
  func render(available: Bool, recording: Bool, enabled: Bool, conversationMuted: Bool? = nil) {
    if let muted = conversationMuted, !recording {
      renderMute(muted: muted)
      return
    }
    mic.accessibilityLabel = UICopy.voiceMic
    mic.largeContentTitle = UICopy.voiceMic
    mic.isHidden = !available && !recording
    mic.isEnabled = recording || enabled
    // W nagraniu obrys i ikona w kolorze stanu, bez wypełnienia (docs/design.md, `.composer__mic--on`).
    mic.configuration = Self.ringed(symbol: recording ? "mic.fill" : "mic")
    mic.tone = recording ? Palette.err : nil
    // Cechy ustawione ręką zastępują systemowe — wygaszenie trzeba nazwać samemu (audyt dostępności).
    var traits: UIAccessibilityTraits = recording ? [.button, .selected] : .button
    if !mic.isEnabled { traits.insert(.notEnabled) }
    mic.accessibilityTraits = traits
    mic.accessibilityHint = recording ? UICopy.voiceMicStopHint : UICopy.voiceMicHint
  }

  /// The mic during a voice agent conversation: a crossed microphone that mutes it; muted, it is lit like
  /// dictation's recording (ring and icon in the state color, selected).
  private func renderMute(muted: Bool) {
    mic.isHidden = false
    mic.isEnabled = true
    mic.configuration = Self.ringed(symbol: muted ? "mic.slash.fill" : "mic.slash")
    mic.tone = muted ? Palette.err : nil
    mic.accessibilityTraits = muted ? [.button, .selected] : .button
    mic.accessibilityLabel = muted ? UICopy.voiceAgentUnmute : UICopy.voiceAgentMute
    mic.largeContentTitle = mic.accessibilityLabel
    mic.accessibilityHint = nil
  }

  /// The mic's side: the same as Send; the touch target grows to 44 pt.
  static let side: CGFloat = SendButton.side

  /// Okrągła płytka; kolory płytki, kreski i ikony (w nagraniu kolor stanu) daje `RingButton.tone`.
  private static func ringed(symbol: String) -> UIButton.Configuration {
    var config = configuration(symbol: symbol, color: Palette.muted)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    config.cornerStyle = .capsule
    config.contentInsets = .zero
    return config
  }

  private static func configuration(symbol: String, color: UIColor) -> UIButton.Configuration {
    var config = UIButton.Configuration.plain()
    config.image = UIImage(systemName: symbol)
    config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
    config.baseForegroundColor = color
    return config
  }
}
#endif
