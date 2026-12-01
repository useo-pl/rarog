import Foundation

// The hour of a voice conversation: one deadline from its start, the app's sentence that the end is near, and the end
// cue. Owner: voice agent. The session: `VoiceAgentSession.swift`; the app's sentence: `sayByApp`
// (`RealtimeConversation+AppSpeech.swift`).
//
// Rules:
// - OpenAI ends a Realtime session 60 minutes after it opens, without warning. So every voice conversation (session
//   screen, Inbox card, across sessions, with or without the loop) ends ``VoiceAgentSession/sessionLimit`` seconds
//   after its start, with `RealtimeConversation.End.sessionLimit`, whose asleep reason is `sessionLimit`. The start
//   comes before the OpenAI socket opens, so the end always comes before OpenAI's.
// - One deadline per conversation, on the conversation's monotonic clock: no phase, standby, mute, answer, utterance,
//   engine restart or second `start()` moves it. Each new conversation gets its own; the timers of an ended one never
//   touch the next.
// - ``VoiceAgentSession/endsAt`` is the date of that deadline, fixed at the start, while the conversation is ready;
//   `nil` before readiness and after the end. The app's microphone carries it with the phase (`MicrophoneUse.endsAt`).
// - ``VoiceAgentSession/endWarning`` seconds before the end the microphone's observers hear once that the last
//   minutes began (the phase stays), and the app's sentence `UICopy.voiceAgentEndingSoon` becomes due. It goes at the
//   first moment the conversation is at the thread boundary and no prompt waits for the user's word (the host's
//   `promptWaits`, or the core's prompt in the message field), before anything the host orders or says at that moment;
//   a host order or sentence then is refused and waits for the next arrival at the boundary. It goes once: once
//   Soniox took it, a cut or a drop does not bring it back. It never goes with less than
//   ``VoiceAgentSession/endWarningCutoff`` seconds left. Like every app sentence it is no answer and no question:
//   standby stays, the prompt consent does not move, nothing is sent.
// - At the deadline the end cue (``VoiceAgentSession/endCue``) plays on the cue player, and the end follows once it
//   played out whole (`RealtimeAudio.cueSeconds`), so the audio closes after the cue. Meanwhile the port refuses
//   orders, sentences, cues and standby. A conversation that is not ready at the deadline ends at once, with no cue.

/// The hour's state of one conversation of a ``VoiceAgentSession``.
@MainActor
struct VoiceAgentHour {
  /// Number of the conversation the timers belong to; each start and each end moves it.
  var number = 0
  /// The end on the conversation's clock (`VoiceScheduler.now`), and its date; `nil` outside a conversation.
  var deadline: TimeInterval?
  var endsAt: Date?
  var endTimer: VoiceTimer?
  var warningTimer: VoiceTimer?
  /// The sentence that the end is near is due and was not said yet.
  var announcementOwed = false
  /// The end cue plays; the end follows it.
  var ending = false

  mutating func cancelTimers() {
    endTimer?.cancel()
    endTimer = nil
    warningTimer?.cancel()
    warningTimer = nil
  }
}

extension VoiceAgentSession {
  /// Seconds a conversation lasts at most, from its start: 30 s short of OpenAI's 60 minutes.
  static let sessionLimit: TimeInterval = 3570
  /// Seconds before the end at which the app says that the end is near and the views may show the time left.
  static let endWarning: TimeInterval = 300
  /// With fewer seconds left the sentence that the end is near is dropped.
  static let endWarningCutoff: TimeInterval = 15
  /// The cue the conversation's end plays out before the audio closes.
  static let endCue = RealtimeCue.standby

  /// When the running conversation ends, as a date for the views (the Live Activity counts down to it); `nil` while it
  /// is not ready (connecting, refused, ended).
  var endsAt: Date? { isReady ? hour.endsAt : nil }

  /// A conversation starts: its deadline from now, and the timers of the sentence and of the end.
  func startHour() {
    hour.cancelTimers()
    hour.number += 1
    let number = hour.number
    hour.deadline = scheduler.now + Self.sessionLimit
    hour.endsAt = Date().addingTimeInterval(Self.sessionLimit)
    hour.announcementOwed = false
    hour.ending = false
    hour.warningTimer = scheduler.schedule(after: Self.sessionLimit - Self.endWarning) { [weak self] in
      guard let self, self.hour.number == number, self.isActive else { return }
      self.hour.warningTimer = nil
      self.hour.announcementOwed = true
      // The last minutes begin: the microphone's observers learn it, with the same phase and deadline.
      self.microphoneCenter?.changed(self)
      self.announceEndIfDue()
    }
    hour.endTimer = scheduler.schedule(after: Self.sessionLimit) { [weak self] in
      guard let self, self.hour.number == number, self.isActive else { return }
      self.hour.endTimer = nil
      self.endHour(number)
    }
  }

  /// The conversation ended: nothing of its hour stays.
  func hourOver() {
    hour.cancelTimers()
    hour.number += 1
    hour.deadline = nil
    hour.endsAt = nil
    hour.announcementOwed = false
    hour.ending = false
  }

  /// The deadline passed: the end cue, then the end once the cue played out.
  private func endHour(_ number: Int) {
    hour.announcementOwed = false
    let audio = conversation.dependencies.audio
    guard isReady else {
      conversation.end(.sessionLimit)
      return
    }
    hour.ending = true
    audio.cue(Self.endCue)
    hour.endTimer = scheduler.schedule(after: audio.cueSeconds(Self.endCue)) { [weak self] in
      guard let self, self.hour.number == number, self.isActive else { return }
      self.hour.endTimer = nil
      self.conversation.end(.sessionLimit)
    }
  }

  /// The conversation reached the thread boundary: the due sentence goes first, then the host hears of the arrival.
  func reachedBoundary() {
    announceEndIfDue()
    host.atBoundary()
  }

  /// Says the sentence that the end is near when it is due and the moment is free (the rules above).
  func announceEndIfDue() {
    guard hour.announcementOwed, !hour.ending, let deadline = hour.deadline else { return }
    guard deadline - scheduler.now >= Self.endWarningCutoff else {
      hour.announcementOwed = false
      return
    }
    guard isReady, conversation.atThreadBoundary, !host.promptWaits, conversation.fieldPrompt == nil else { return }
    hour.announcementOwed = false
    if !conversation.sayByApp(UICopy.voiceAgentEndingSoon) { hour.announcementOwed = true }
  }
}
