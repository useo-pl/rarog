import Foundation
@testable import RarogUI
import Testing

// Standby in the voice conversation (`VoiceAgentSession.setStandby(_:)` through the host's port): the indicator shows
// it, the length limit stands still while it lasts, its own limit counts from the user's last utterance and ends the
// conversation asleep; the ends that put a conversation to sleep give their reason (`VoiceAgentSession.asleepReason`),
// and the port passes a cue to the audio engine only while the conversation is ready. Fakes: `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice`. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// A host without tools whose end rule the test sets.
@MainActor
private final class StandbyHost: VoiceAgentHost {
  var reason: VoiceAgentWatch.Reason?

  func content() -> RealtimeConversation.Content {
    RealtimeConversation.Content(budget: 1000, instructions: { _ in "Probe." }, update: { nil }, tools: [])
  }

  func startRefusal() -> VoiceAgentWatch.Reason? { nil }
  func endReason() -> VoiceAgentWatch.Reason? { reason }
}

/// The device's audio engine with the cues it was asked to play recorded; everything else goes to the device's fake.
@MainActor
private final class CueAudio: RealtimeAudio {
  let inner: RealtimeFakeAudio
  private(set) var cues: [RealtimeCue] = []

  init(_ inner: RealtimeFakeAudio) { self.inner = inner }

  func start(_ handlers: RealtimeAudioHandlers) async throws(VoiceMicError) { try await inner.start(handlers) }
  func play(_ pcm: Data) { inner.play(pcm) }
  var playedSamples: Int { inner.playedSamples }
  func clearPlayback() -> Int { inner.clearPlayback() }
  func pausePlayback() { inner.pausePlayback() }
  func resumePlayback() { inner.resumePlayback() }
  func stop() { inner.stop() }
  func cue(_ cue: RealtimeCue) { cues.append(cue) }
}

/// A session with a `StandbyHost` on the fake device, its audio engine wrapped by `CueAudio`.
@MainActor
private struct StandbyRig {
  let backend = FakeVoiceAgentBackend()
  let device = VoiceAgentFakeDevice()
  let host = StandbyHost()
  let audio: CueAudio
  let session: VoiceAgentSession

  init() {
    let device = device
    let audio = CueAudio(device.audio)
    self.audio = audio
    session = VoiceAgentSession(
      host: host, backend: backend,
      dependencies: { keys in
        var built = device.dependencies(keys)
        built.audio = audio
        return built
      })
  }

  func ready() async {
    session.start()
    await device.ready(session)
  }

  var clock: ManualScheduler { device.scheduler }

  var endLines: [String] { backend.traces.filter { $0.hasPrefix("voice-agent: ended") } }
}

extension VoiceAgentSessionTests {
  // Catches a standby the session keeps to itself: the circle, the status row and the microphone's phase would say
  // "Listening" while the conversation waits for news.
  @Test("standby on a ready conversation: the indicator stands by, a mute shows muted, off again: listening")
  func standbyIndicator() async {
    let rig = StandbyRig()
    await rig.ready()
    #expect(rig.session.indicator == .listening)
    var shown: [VoiceAgentIndicator?] = []
    rig.session.onIndicator = { shown.append($0) }
    #expect(rig.session.setStandby(true))
    #expect(rig.session.standby)
    #expect(rig.session.indicator == .standby)
    #expect(shown == [.standby])
    rig.session.toggleMute()
    #expect(rig.session.indicator == .muted, "a muted conversation cannot be woken by speech")
    rig.session.toggleMute()
    #expect(rig.session.indicator == .standby)
    #expect(rig.session.setStandby(false))
    #expect(!rig.session.standby && rig.session.indicator == .listening)
  }

  // Catches a port that sets standby on a conversation that is not ready or has ended, so the next start would open
  // on standby.
  @Test("standby and the cue refuse before the start, while connecting and after the end; a new start is not on standby")
  func standbyRefusedWhenNotReady() async {
    let rig = StandbyRig()
    #expect(!rig.session.setStandby(true))
    #expect(!rig.session.cue(.standby))
    rig.session.start()
    #expect(await eventually { !rig.device.sockets.isEmpty })
    #expect(rig.session.isActive && !rig.session.isReady)
    #expect(!rig.session.setStandby(true))
    #expect(!rig.session.cue(.event))
    rig.device.speechSockets.last?.open()
    rig.device.socket.open()
    rig.device.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { rig.session.isReady })
    #expect(!rig.session.standby)
    #expect(rig.session.setStandby(true))
    rig.session.end()
    #expect(!rig.session.standby, "the end clears standby")
    #expect(!rig.session.setStandby(true) && !rig.session.cue(.standby))
    #expect(rig.audio.cues.isEmpty)
    rig.session.start()
    await rig.device.ready(rig.session, socketsBefore: 1)
    #expect(!rig.session.standby && rig.session.indicator == .listening)
  }

  @Test("the cue passes to the audio engine of a ready conversation")
  func standbyCuePlays() async {
    let rig = StandbyRig()
    await rig.ready()
    #expect(rig.session.cue(.standby))
    #expect(rig.session.cue(.event))
    #expect(rig.audio.cues == [.standby, .event])
  }

  // Catches a limit that counts standby: a loop that waits for a session would end after 20 minutes of mostly silence.
  @Test("1200 s of conversation with a standby break in between: the limit ends it only after 1200 s of conversation")
  func standbyPausesSessionLimit() async {
    let rig = StandbyRig()
    await rig.ready()
    rig.clock.advance(600)
    #expect(rig.session.setStandby(true))
    rig.clock.advance(1800)
    #expect(rig.session.phase == .listening, "2400 s after the start, 600 s of them conversation")
    #expect(rig.session.setStandby(false))
    rig.clock.advance(VoiceAgentSession.sessionLimit - 601)
    #expect(rig.session.phase == .listening)
    rig.clock.advance(1)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.endLines.count == 1)
  }

  // Catches a standby that never ends: a forgotten conversation would hold the microphone and the paid connection.
  @Test("3600 s of standby after the last utterance end the conversation asleep, with its own sentence and end line")
  func standbyLimitEndsAsleep() async {
    let rig = StandbyRig()
    await rig.ready()
    rig.clock.advance(100)
    // Speech the server hears and never closes: no answer is ordered, the conversation listens on.
    rig.device.socket.reply(RealtimeSample.speechStarted)
    rig.clock.advance(2)
    rig.device.socket.reply(RealtimeSample.speechStopped)
    let spoke = rig.clock.now
    rig.clock.advance(60)
    // A mute reports no speech to the session; it is no utterance and does not move the deadline.
    rig.session.toggleMute()
    rig.session.toggleMute()
    #expect(rig.session.setStandby(true))
    rig.clock.advance(spoke + VoiceAgentSession.standbyLimit - 1 - rig.clock.now)
    #expect(rig.session.phase == .listening && rig.session.standby)
    rig.clock.advance(1)
    let asleep = RealtimeConversation.End.asleep(.standbyLimit)
    #expect(rig.session.phase == .ended(asleep))
    #expect(rig.session.indicator == .ended(asleep))
    #expect(!rig.session.standby)
    #expect(rig.session.asleepReason == .standbyLimit)
    #expect(rig.endLines.count == 1)
    #expect(rig.endLines.first?.hasPrefix("voice-agent: ended asleep-standby-limit") == true, "\(rig.endLines)")
    let sentence = UICopy.voiceAgentEnd(asleep)
    #expect(!sentence.isEmpty)
    #expect(sentence != UICopy.voiceAgentEnd(.closed) && sentence != UICopy.voiceAgentEnd(.sessionLimit))
  }

  // Catches a standby limit armed once on entering standby: speech that starts just before it would be cut off by
  // the old deadline in the middle of the user's words.
  @Test("speech that starts on standby just before its limit moves the asleep end to 3600 s after that speech")
  func standbySpeechStartMovesItsLimit() async {
    let rig = StandbyRig()
    await rig.ready()
    rig.clock.advance(10)
    rig.device.socket.reply(RealtimeSample.speechStarted)
    rig.device.socket.reply(RealtimeSample.speechStopped)
    let spoke = rig.clock.now
    #expect(rig.session.setStandby(true))
    rig.clock.advance(spoke + VoiceAgentSession.standbyLimit - 1 - rig.clock.now)
    // Speech the server hears and never closes while the conversation stands by.
    rig.device.socket.reply(RealtimeSample.speechStarted)
    let started = rig.clock.now
    rig.clock.advance(1)
    #expect(rig.session.isActive && rig.session.standby, "the old deadline passed while the user speaks")
    rig.clock.advance(started + VoiceAgentSession.standbyLimit - 1 - rig.clock.now)
    #expect(rig.session.isActive && rig.session.standby)
    rig.clock.advance(1)
    #expect(rig.session.phase == .ended(.asleep(.standbyLimit)))
    #expect(rig.session.asleepReason == .standbyLimit)
    #expect(rig.endLines.count == 1, "\(rig.endLines)")
  }

  // Catches a standby limit that only a speech start moves: speech that started before standby and stops on it
  // would leave the deadline at the start, not at its last moment.
  @Test("heard speech that stops on standby moves the asleep end to 3600 s after the stop")
  func standbySpeechStopMovesItsLimit() async {
    let rig = StandbyRig()
    await rig.ready()
    rig.clock.advance(10)
    rig.device.socket.reply(RealtimeSample.speechStarted)
    let started = rig.clock.now
    #expect(rig.session.setStandby(true))
    rig.clock.advance(30)
    rig.device.socket.reply(RealtimeSample.speechStopped)
    let stopped = rig.clock.now
    rig.clock.advance(started + VoiceAgentSession.standbyLimit - rig.clock.now)
    #expect(rig.session.isActive && rig.session.standby, "3600 s after the start, 3570 s after the stop")
    rig.clock.advance(stopped + VoiceAgentSession.standbyLimit - 1 - rig.clock.now)
    #expect(rig.session.isActive && rig.session.standby)
    rig.clock.advance(1)
    #expect(rig.session.phase == .ended(.asleep(.standbyLimit)))
    #expect(rig.endLines.count == 1, "\(rig.endLines)")
  }

  // Catches speech on standby counted as conversation time, or a moved standby timer that resets what the length
  // limit had counted: after standby the conversation would end early or late.
  @Test("speech on standby leaves the length limit as it was: after standby it ends after exactly the time left")
  func standbySpeechKeepsSessionLimit() async {
    let rig = StandbyRig()
    await rig.ready()
    rig.clock.advance(600)
    #expect(rig.session.setStandby(true))
    rig.clock.advance(300)
    rig.device.socket.reply(RealtimeSample.speechStarted)
    rig.clock.advance(5)
    rig.device.socket.reply(RealtimeSample.speechStopped)
    rig.clock.advance(300)
    #expect(rig.session.setStandby(false))
    rig.clock.advance(VoiceAgentSession.sessionLimit - 601)
    #expect(rig.session.isActive && !rig.session.standby)
    rig.clock.advance(1)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.endLines.count == 1, "\(rig.endLines)")
  }

  // Catches a standby timer that outlives the standby: a conversation that went on would fall asleep mid-talk.
  @Test("standby taken off before its limit: no asleep end, the length limit ends the conversation later")
  func standbyOffCancelsItsLimit() async {
    let rig = StandbyRig()
    await rig.ready()
    #expect(rig.session.setStandby(true))
    rig.clock.advance(VoiceAgentSession.standbyLimit - 10)
    #expect(rig.session.setStandby(false))
    rig.clock.advance(VoiceAgentSession.sessionLimit - 1)
    #expect(rig.session.phase == .listening)
    rig.clock.advance(1)
    #expect(rig.session.phase == .ended(.sessionLimit))
  }

  // Catches an end of the sleep list that leaves no reason (no sleep flag, no push into the report), and an end the
  // user ordered or a start that never ran that would count as sleep.
  @Test("every sleep end gives its asleep reason; other ends give none")
  func asleepReasonTable() {
    let cases: [(RealtimeConversation.End, VoiceAgentWatch.Reason?, RealtimeConversation.AsleepReason?)] = [
      (.asleep(.standbyLimit), nil, .standbyLimit),
      (.sessionLimit, nil, .sessionLimit),
      (.audioInterrupted, nil, .audioInterrupted),
      (.dropped, nil, .dropped),
      (.speechOff, nil, .speechKeyMissing),
      (.speechUnavailable, nil, .speechKeyMissing),
      (.throttled, nil, .speechKeyMissing),
      (.closed, .connectionLost, .serverLost),
      (.asleep(.renewFailed), nil, .renewFailed),
      (.asleep(.serverLost), nil, .serverLost),
      (.closed, nil, nil),
      (.closed, .background, nil),
      (.closed, .loggedOut, nil),
      (.speechFailed, nil, nil),
      (.failed, nil, nil),
      (.keyMissing, nil, nil),
      (.microphone(.denied), nil, nil),
    ]
    for (end, closedBy, expected) in cases {
      #expect(VoiceAgentSession.asleepReason(end, closedBy: closedBy) == expected, "\(end) \(String(describing: closedBy))")
    }
  }

  @Test("ends of a ready conversation: dropped socket, audio interruption, lost server, length limit give the reason")
  func asleepReasonAfterEnds() async throws {
    let dropped = StandbyRig()
    await dropped.ready()
    dropped.device.socket.drop()
    #expect(dropped.session.phase == .ended(.dropped) && dropped.session.asleepReason == .dropped)

    let interrupted = StandbyRig()
    await interrupted.ready()
    try #require(interrupted.device.audio.handlers).interrupted("probe")
    #expect(interrupted.session.asleepReason == .audioInterrupted)

    let lost = StandbyRig()
    await lost.ready()
    lost.host.reason = .connectionLost
    lost.session.observe()
    #expect(lost.session.closedBy == .connectionLost && lost.session.asleepReason == .serverLost)

    let limit = StandbyRig()
    await limit.ready()
    limit.clock.advance(VoiceAgentSession.sessionLimit)
    #expect(limit.session.phase == .ended(.sessionLimit) && limit.session.asleepReason == .sessionLimit)

    let byHand = StandbyRig()
    await byHand.ready()
    byHand.session.end()
    #expect(byHand.session.asleepReason == nil, "an end the user ordered")
  }

  // Catches a failed start counted as sleep: the push after it would open a conversation that never ran.
  @Test("a start that fails before the conversation is ready gives no asleep reason")
  func asleepReasonNotBeforeReady() async {
    let rig = StandbyRig()
    rig.backend.speechToken = .disabled(message: nil)
    rig.session.start()
    #expect(await eventually { rig.session.phase == .ended(.speechOff) })
    #expect(rig.session.asleepReason == nil)
  }
}
