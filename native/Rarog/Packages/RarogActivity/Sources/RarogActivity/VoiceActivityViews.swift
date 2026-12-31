#if os(iOS)
import AppIntents
import SwiftUI

// Views of the voice Live Activity: the Lock Screen tile and the Dynamic Island pieces. SwiftUI only, no WidgetKit:
// the `RarogWidgets` extension puts them into an `ActivityConfiguration` (background tint, dark theme), and the
// UIKit tests render them with `ImageRenderer` (`VoiceActivityViewTests`). Owner: voice agent.
//
// The tile is one row: the glyph in a circle of the phase's colour; three lines, the small "Voice agent · 0:42", the
// phase word and the muted subject ("All sessions", "atlas · demo"); and the buttons of the phase
// (``VoiceActivityPresentation/controls``): a conversation's End capsule in the error tone, a recording dictation's
// two round icon buttons, Stop (a square, error tone) and Send (an up arrow, the dictation's blue), and none while a
// dictation is being sent or after its send failed. The asleep conversation's ended tile has Resume, a `Link` with
// the resume address in the send tone, and no timer: "Voice agent", "Conversation asleep", the subject. Each intent
// button carries the id of its activity, which the widget extension passes in. A conversation's timer counts down to
// its end (``VoiceActivityAttributes/ContentState/endsAt``) and stays at zero; a dictation's counts up from the state's start and stops for good at its stop
// (``VoiceActivityAttributes/ContentState/stoppedAt``): a failure tile does not keep counting. A conversation's tile
// still shown past its end (stale) is dimmed and has no End. The colours are dark
// values (the activity is pinned to the dark theme like the board), so nothing here depends on the theme. The text
// part is one VoiceOver element with the kind, the phase and the subject in words and the timer as its value; each
// button stays its own element.

extension VoiceActivityPresentation {
  /// The tile's type stops growing at this size, so its three lines keep their row (the board's limit).
  public static let maxTypeSize = LiveActivityPresentation.maxTypeSize
  /// The Dynamic Island has a fixed physical size: its type stays at the board's island limit.
  public static let islandMaxTypeSize = LiveActivityPresentation.islandMaxTypeSize

  /// The phase's colour (``tint``), also the Dynamic Island's keyline.
  public var color: Color { Color(uiColor: LiveActivityPalette.rgb(tint)) }

  /// The End (Stop) button's tone, the same in every phase: it ends what records.
  static var endColor: Color { Color(uiColor: LiveActivityPalette.rgb(LiveActivityPalette.errPair.dark)) }
  /// The Send button's tone: the dictation's blue.
  static var sendColor: Color { Color(uiColor: LiveActivityPalette.rgb(LiveActivityPalette.newPair.dark)) }
  /// Under a button's translucent tone: keeps its word readable where a light wallpaper shows through the tile. On the
  /// solid black Dynamic Island it changes nothing.
  static let buttonGround = Color.black.opacity(0.35)
  /// The buttons' word and glyph: the tile's text colour over the dark tone.
  static var endTextColor: Color { Color(uiColor: LiveActivityPalette.rgb(LiveActivityPalette.textPair.dark)) }
}

/// The glyph of the phase on a circle of its colour.
struct VoiceActivityGlyph: View {
  let presentation: VoiceActivityPresentation
  let size: CGFloat

  var body: some View {
    Image(systemName: presentation.symbol)
      .font(.system(size: size * 0.45, weight: .semibold))
      .foregroundStyle(presentation.color)
      .frame(width: size, height: size)
      .background(Circle().fill(presentation.color.opacity(0.22)))
      .accessibilityHidden(true)
  }
}

/// The system timer of ``VoiceActivityPresentation/timer``: up from the recording's start, or up to its stop, where it
/// stays; or down to a conversation's end, where it stays at zero; nothing without a timer.
struct VoiceActivityTimer: View {
  let timer: VoiceActivityPresentation.Timer?

  var body: some View {
    if let timer { Self.text(timer).monospacedDigit() }
  }

  /// The timer as VoiceOver's value of the text part; empty without a timer.
  static func value(_ timer: VoiceActivityPresentation.Timer?) -> Text {
    timer.map(text) ?? Text(verbatim: "")
  }

  /// A `pauseTime` still ahead lets the timer run until then (SwiftUI, `Text(timerInterval:pauseTime:)`); one
  /// passed shows the value it stopped at. A countdown over `from...to` ends at zero by itself.
  static func text(_ timer: VoiceActivityPresentation.Timer) -> Text {
    switch timer {
    case let .down(from, to):
      return Text(timerInterval: from...to, countsDown: true)
    case let .up(from, stop):
      guard let stop, stop > from else { return Text(from, style: .timer) }
      return Text(timerInterval: from...stop, pauseTime: stop, countsDown: false)
    }
  }
}

/// The buttons of the phase: End, Stop and Send, or nothing; each runs its intent for `activityID`.
struct VoiceActivityControls: View {
  let presentation: VoiceActivityPresentation
  let activityID: String

  var body: some View {
    switch presentation.controls {
    case .end:
      VoiceActivityEndButton(presentation: presentation, activityID: activityID)
    case .stopAndSend:
      HStack(spacing: 8) {
        VoiceActivityIconButton(
          intent: EndVoiceActivityIntent(activityID: activityID), symbol: "stop.fill",
          tone: VoiceActivityPresentation.endColor, label: presentation.endWord)
        VoiceActivityIconButton(
          intent: SendDictationActivityIntent(activityID: activityID), symbol: "arrow.up",
          tone: VoiceActivityPresentation.sendColor, label: presentation.sendWord)
      }
    case .resume:
      if let link = presentation.resumeLink { VoiceActivityResumeButton(link: link, word: presentation.resumeWord) }
    case .none:
      EmptyView()
    }
  }
}

/// Resume on the asleep conversation's tile: a `Link` that opens the app with the resume address, also on an ended
/// tile and with the app's process stopped. The address reaches the app only once the app really opens.
struct VoiceActivityResumeButton: View {
  let link: URL
  let word: String

  var body: some View {
    Link(destination: link) {
      Text(word)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(VoiceActivityPresentation.endTextColor)
        .padding(.horizontal, 16)
        .frame(minWidth: 64, minHeight: 44)
        .background(Capsule().fill(VoiceActivityPresentation.sendColor.opacity(0.28)))
        .background(Capsule().fill(VoiceActivityPresentation.buttonGround))
        .overlay(Capsule().strokeBorder(VoiceActivityPresentation.sendColor.opacity(0.55), lineWidth: 1))
        .contentShape(Capsule())
    }
    .accessibilityLabel(word)
  }
}

/// A round 44 pt icon button of a dictation: runs `intent` in the app's process without opening the app.
struct VoiceActivityIconButton<Intent: AppIntent>: View {
  let intent: Intent
  let symbol: String
  let tone: Color
  let label: String

  var body: some View {
    Button(intent: intent) {
      Image(systemName: symbol)
        .font(.system(size: 17, weight: .bold))
        .foregroundStyle(VoiceActivityPresentation.endTextColor)
        .frame(width: 44, height: 44)
        .background(Circle().fill(tone.opacity(0.28)))
        .background(Circle().fill(VoiceActivityPresentation.buttonGround))
        .overlay(Circle().strokeBorder(tone.opacity(0.55), lineWidth: 1))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// End (Stop for a dictation): runs ``EndVoiceActivityIntent`` in the app's process without opening the app.
struct VoiceActivityEndButton: View {
  let presentation: VoiceActivityPresentation
  let activityID: String

  var body: some View {
    Button(intent: EndVoiceActivityIntent(activityID: activityID)) {
      Text(presentation.endWord)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(VoiceActivityPresentation.endTextColor)
        .padding(.horizontal, 16)
        .frame(minWidth: 64, minHeight: 44)
        .background(Capsule().fill(VoiceActivityPresentation.endColor.opacity(0.28)))
        .background(Capsule().fill(VoiceActivityPresentation.buttonGround))
        .overlay(Capsule().strokeBorder(VoiceActivityPresentation.endColor.opacity(0.55), lineWidth: 1))
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(presentation.endWord)
  }
}

/// The tile on the Lock Screen (and the banner on a device without the Dynamic Island).
public struct VoiceActivityLockScreenView: View {
  let presentation: VoiceActivityPresentation
  let activityID: String

  /// `activityID`: the activity this tile shows (`ActivityViewContext.activityID`), which its buttons carry.
  public init(presentation: VoiceActivityPresentation, activityID: String) {
    self.presentation = presentation
    self.activityID = activityID
  }

  public var body: some View {
    HStack(spacing: 12) {
      VoiceActivityGlyph(presentation: presentation, size: 40)
      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 0) {
          Text(presentation.lead)
          VoiceActivityTimer(timer: presentation.timer)
        }
        .font(.caption)
        .foregroundStyle(LiveActivityPalette.muted(island: false))
        .multilineTextAlignment(.leading)
        Text(presentation.phaseWord)
          .font(.title3.weight(.semibold))
          .foregroundStyle(.primary)
        Text(presentation.subjectLine)
          .font(.caption)
          .foregroundStyle(LiveActivityPalette.muted(island: false))
          .truncationMode(.tail)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(presentation.spoken)
      .accessibilityValue(VoiceActivityTimer.value(presentation.timer))
      VoiceActivityControls(presentation: presentation, activityID: activityID)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .opacity(presentation.dimmed ? 0.7 : 1)
    .dynamicTypeSize(...VoiceActivityPresentation.maxTypeSize)
  }
}

/// Compact Dynamic Island, left of the camera: the glyph.
public struct VoiceActivityCompactLeading: View {
  let presentation: VoiceActivityPresentation

  public init(presentation: VoiceActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    Image(systemName: presentation.symbol)
      .font(.body.weight(.semibold))
      .foregroundStyle(presentation.color)
      .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
      .accessibilityLabel(presentation.spoken)
  }
}

/// Compact Dynamic Island, right of the camera: the timer, capped so it does not take the whole side.
public struct VoiceActivityCompactTrailing: View {
  let presentation: VoiceActivityPresentation

  public init(presentation: VoiceActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    VoiceActivityTimer(timer: presentation.timer)
      .font(.system(.body, design: .rounded, weight: .semibold))
      .foregroundStyle(presentation.color)
      .multilineTextAlignment(.trailing)
      .frame(maxWidth: 64, alignment: .trailing)
      .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
  }
}

/// Minimal Dynamic Island (shared with another activity): the glyph.
public struct VoiceActivityMinimal: View {
  let presentation: VoiceActivityPresentation

  public init(presentation: VoiceActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    Image(systemName: presentation.symbol)
      .font(.body.weight(.semibold))
      .foregroundStyle(presentation.color)
      .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
      .accessibilityLabel(presentation.spoken)
  }
}

/// Expanded Dynamic Island, top left: the glyph and the phase word.
public struct VoiceActivityExpandedLeading: View {
  let presentation: VoiceActivityPresentation

  public init(presentation: VoiceActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    HStack(spacing: 8) {
      VoiceActivityGlyph(presentation: presentation, size: 32)
      Text(presentation.phaseWord)
        .font(.headline)
        .foregroundStyle(.white)
        .lineLimit(1)
    }
    .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(presentation.spoken)
  }
}

/// Expanded Dynamic Island, top right: the timer in the phase's colour.
public struct VoiceActivityExpandedTrailing: View {
  let presentation: VoiceActivityPresentation

  public init(presentation: VoiceActivityPresentation) {
    self.presentation = presentation
  }

  public var body: some View {
    VoiceActivityTimer(timer: presentation.timer)
      .font(.title3.weight(.semibold))
      .foregroundStyle(presentation.color)
      .multilineTextAlignment(.trailing)
      .frame(maxWidth: 96, alignment: .trailing)
      .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
  }
}

/// Expanded Dynamic Island, bottom: the subject line and the buttons of the phase.
public struct VoiceActivityExpandedBottom: View {
  let presentation: VoiceActivityPresentation
  let activityID: String

  /// `activityID`: the activity this view shows (`ActivityViewContext.activityID`), which its buttons carry.
  public init(presentation: VoiceActivityPresentation, activityID: String) {
    self.presentation = presentation
    self.activityID = activityID
  }

  public var body: some View {
    HStack {
      Text(presentation.subjectLine)
        .font(.caption)
        .foregroundStyle(Color.white.opacity(0.6))
        .lineLimit(1)
        .truncationMode(.tail)
        .accessibilityHidden(true)
      Spacer(minLength: 8)
      VoiceActivityControls(presentation: presentation, activityID: activityID)
    }
    .dynamicTypeSize(...VoiceActivityPresentation.islandMaxTypeSize)
  }
}
#endif
