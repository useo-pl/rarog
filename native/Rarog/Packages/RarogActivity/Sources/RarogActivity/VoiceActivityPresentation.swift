import Foundation

// Copy, colour and glyph of the voice Live Activity from its state, outside `#if os(iOS)` so the macOS tests run it
// (`VoiceActivityPresentationTests`). The views stand in `VoiceActivityViews.swift`. Owner: voice agent.

/// What the voice Live Activity shows for one state.
public struct VoiceActivityPresentation: Sendable, Equatable {
  public typealias State = VoiceActivityAttributes.ContentState

  /// The buttons the tile and the expanded Dynamic Island offer.
  public enum Controls: Sendable, Equatable {
    /// One End capsule: a voice conversation.
    case end
    /// Stop and Send, two round icon buttons: a dictation that records.
    case stopAndSend
    /// None: a dictation that is being sent or whose send failed.
    case none
    /// Resume, one capsule that opens the app with ``VoiceActivityPresentation/resumeLink``: the asleep conversation.
    case resume
  }

  /// What the system timer on the activity counts.
  public enum Timer: Sendable, Equatable {
    /// Up from the recording's start; at `stop` it stops and stays (`nil` = it runs).
    case up(from: Date, stop: Date?)
    /// Down to a conversation's end over `from...to`; the system timer stops at zero there.
    case down(from: Date, to: Date)
  }

  public let state: State
  /// What the timer counts: a conversation with an end counts down to it, everything else counts up. `nil` = no
  /// timer: the asleep conversation, whose tile counts nothing.
  public let timer: Timer?
  /// A conversation's tile still shown after its end, which only a stopped process leaves (the state's end is its stale
  /// date): it is dimmed and offers no End, since nothing records any more. Never the asleep tile, which stands on
  /// purpose after the end.
  public let dimmed: Bool
  /// The phase the activity shows: the state's, except a stale ``State/Phase/sending``, which shows
  /// ``State/Phase/unconfirmed``. The state of a send carries a stale date, and the system marks it stale also when
  /// the app's process stopped before the outcome, so the tile does not keep saying "Sending…".
  public let phase: State.Phase
  /// What records: "Voice agent" or "Dictation" (the small line before the timer).
  public let kindWord: String
  /// The kind word with the tile's separator, before the timer: "Voice agent · "; the kind word alone without a timer.
  public let lead: String
  /// What the recording does (the large word).
  public let phaseWord: String
  /// What the recording is about, one muted line: "All sessions", the session's project and name joined by the
  /// tile's dot, or "One session" for a session the app cannot name; a waiting prompt puts "Say yes or no" first, so
  /// a long name is what the line cuts. A failed or unconfirmed send says "Check the app" alone.
  public let subjectLine: String
  /// The button that ends the recording, also its VoiceOver label: End for a conversation, Stop for a dictation (its
  /// text stays in the field).
  public let endWord: String
  /// VoiceOver label of a dictation's Send button.
  public let sendWord: String
  /// The buttons this phase offers.
  public let controls: Controls
  /// VoiceOver label of the text part: the kind, the phase and the subject in words, and "Time left" where the timer
  /// counts down.
  public let spoken: String
  /// SF Symbol of the glyph in the tinted circle.
  public let symbol: String
  /// Colour of the phase in the dark theme the activity is pinned to, the tones of the app's voice agent status:
  /// green while it listens (`runPair`), blue while it answers and for a dictation (`newPair`), amber while it works,
  /// reads a session, a prompt waits for the user's word or a dictation is being sent (`waitPair`), red while muted
  /// and when a send failed or was not confirmed (`errPair`), grey while the conversation stands by and once it fell
  /// asleep (`quietPair`, the app's `muted2`).
  public let tint: UInt32

  /// `isStale` is the system's flag of the shown content (`context.isStale` in the widget extension).
  public init(_ state: State, isStale: Bool = false) {
    self.state = state
    let phase: State.Phase = isStale && state.phase == .sending ? .unconfirmed : state.phase
    self.phase = phase
    let asleep = phase == .asleep
    let end = state.kind == .conversation && !asleep ? state.endsAt : nil
    if asleep {
      timer = nil
    } else if let end {
      // A tile that appeared after the end shows zero: a range that starts past its end would trap.
      timer = .down(from: min(state.startedAt, end), to: end)
    } else {
      timer = .up(from: state.startedAt, stop: state.stoppedAt)
    }
    dimmed = isStale && end != nil
    sendWord = L("voiceActivity.send")
    switch state.kind {
    case .conversation:
      kindWord = L("voiceActivity.kind.conversation")
      endWord = L("voiceActivity.end")
    case .dictation:
      kindWord = L("voiceActivity.kind.dictation")
      endWord = L("voiceActivity.stop")
    }
    switch (phase, state.kind) {
    case (.asleep, _): controls = state.resume == nil ? .none : .resume
    case (.sending, _), (.notSent, _), (.unconfirmed, _): controls = .none
    case (_, .conversation) where dimmed: controls = .none
    case (_, .conversation): controls = .end
    case (_, .dictation): controls = .stopAndSend
    }
    switch phase {
    case .listening:
      phaseWord = L("voiceActivity.phase.listening")
      symbol = "waveform"
      tint = LiveActivityPalette.runPair.dark
    case .answering:
      phaseWord = L("voiceActivity.phase.answering")
      symbol = "waveform"
      tint = LiveActivityPalette.newPair.dark
    case .working:
      phaseWord = L("voiceActivity.phase.working")
      symbol = "ellipsis"
      tint = LiveActivityPalette.waitPair.dark
    case .reading:
      phaseWord = L("voiceActivity.phase.reading")
      symbol = "ellipsis"
      tint = LiveActivityPalette.waitPair.dark
    case .prompt:
      phaseWord = L("voiceActivity.phase.prompt")
      symbol = "waveform"
      tint = LiveActivityPalette.waitPair.dark
    case .muted:
      phaseWord = L("voiceActivity.phase.muted")
      symbol = "mic.slash.fill"
      tint = LiveActivityPalette.errPair.dark
    case .standby:
      phaseWord = L("voiceActivity.phase.standby")
      symbol = "ear"
      tint = LiveActivityPalette.quietPair.dark
    case .dictating:
      phaseWord = L("voiceActivity.phase.dictating")
      symbol = "mic.fill"
      tint = LiveActivityPalette.newPair.dark
    case .sending:
      phaseWord = L("voiceActivity.phase.sending")
      symbol = "arrow.up"
      tint = LiveActivityPalette.waitPair.dark
    case .notSent:
      phaseWord = L("voiceActivity.phase.notSent")
      symbol = "exclamationmark"
      tint = LiveActivityPalette.errPair.dark
    case .unconfirmed:
      phaseWord = L("voiceActivity.phase.unconfirmed")
      symbol = "questionmark"
      tint = LiveActivityPalette.errPair.dark
    case .asleep:
      phaseWord = L("voiceActivity.phase.asleep")
      symbol = "moon.zzz.fill"
      tint = LiveActivityPalette.quietPair.dark
    }
    let subject = Self.subjectParts(state, phase: phase)
    subjectLine = LiveActivityPresentation.list(subject, .dot)
    lead = timer == nil ? kindWord : kindWord + L("liveActivity.list.dot")
    // The timer is the label's value: where it counts down, VoiceOver hears first that the figure is the time left.
    let timeLeft = end == nil ? [] : [L("voiceActivity.timeLeft")]
    spoken = LiveActivityPresentation.list([kindWord, phaseWord] + subject + timeLeft, .comma)
  }

  /// The address of the asleep conversation's Resume button, `rarog://resume/<value>`, which the app reads in
  /// `PushRouting.resumeValue(url:)`; `nil` without a resume value. Computed, so the value stays out of the
  /// presentation's printed form.
  public var resumeLink: URL? {
    guard phase == .asleep, let resume = state.resume else { return nil }
    var parts = URLComponents()
    parts.scheme = LiveActivityPresentation.scheme
    parts.host = Self.resumeHost
    parts.path = "/" + resume.text
    return parts.url
  }

  /// The host of the Resume button's address.
  public static let resumeHost = "resume"

  /// VoiceOver label and text of the Resume button.
  public var resumeWord: String { L("voiceActivity.resume") }

  /// The parts of the subject line: the answer a waiting prompt asks for, then what the recording is about. A failed
  /// send points to the app instead: its text may stand in the message field, a draft or the send queue.
  private static func subjectParts(_ state: State, phase: State.Phase) -> [String] {
    if phase == .notSent || phase == .unconfirmed { return [L("voiceActivity.subject.checkTheApp")] }
    var parts: [String]
    switch state.scope {
    case .allSessions:
      parts = [L("voiceActivity.subject.allSessions")]
    case .session:
      parts = [state.project, state.name].compactMap { $0 }
      if parts.isEmpty { parts = [L("voiceActivity.subject.oneSession")] }
    }
    if phase == .prompt { parts.insert(L("voiceActivity.subject.sayYesOrNo"), at: 0) }
    return parts
  }
}
