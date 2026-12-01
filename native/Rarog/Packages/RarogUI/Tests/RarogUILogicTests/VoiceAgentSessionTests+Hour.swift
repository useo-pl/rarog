import Foundation
@testable import RarogUI
import Testing

// The hour of a voice conversation (`VoiceAgentSession+Hour.swift`): one deadline from the start whatever happens in
// between, the end cue played out before the audio closes, the app's sentence that the end is near at the first free
// thread boundary, and the deadline the app's microphone carries with the phase. Fakes: `FakeVoiceAgentBackend`,
// `VoiceAgentFakeDevice`. All data is synthetic. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// A host with a prompt the test says waits, a report it orders at an arrival at the boundary, and the core's prompt
/// tools (`show_prompt` into a field, `send_prompt` from it).
@MainActor
private final class HourHost: VoiceAgentHost {
  weak var port: (any VoiceAgentConversationPort)?
  weak var session: VoiceAgentSession?
  var waits = false
  /// A report in the host's queue: the next arrival at the boundary orders it.
  var queued: String?
  /// The reports the port took, and the arrivals at the boundary the host heard.
  private(set) var ordered: [String] = []
  private(set) var boundaries = 0
  private(set) var answers: [RealtimeConversation.AnswerEvent] = []
  /// Prompts the field sent.
  private(set) var sends = 0

  var promptWaits: Bool { waits }

  func content() -> RealtimeConversation.Content {
    let refusals = RealtimePromptRefusals(
      noPrompt: "no prompt", promptGone: "prompt gone", unreachable: "unreachable", notConfirmed: "not confirmed",
      soundAfterWord: "sound")
    let show = RealtimeToolSpec(
      name: "show_prompt", schema: ["type": "function", "name": "show_prompt"], tally: nil,
      action: { _ in .showPrompt { _ in .shown("shown") } })
    let send = RealtimeToolSpec(
      name: "send_prompt", schema: ["type": "function", "name": "send_prompt"], tally: nil,
      action: { [unowned self] _ in
        .sendPrompt(refusals: refusals) { _ in
          self.sends += 1
          // The field gives the prompt up as the send takes it, as the session screen does.
          self.session?.promptLeftField()
          return "sent"
        }
      })
    return RealtimeConversation.Content(
      budget: 1000, instructions: { _ in "Probe." }, update: { nil }, tools: [show, send])
  }

  func startRefusal() -> VoiceAgentWatch.Reason? { nil }
  func endReason() -> VoiceAgentWatch.Reason? { nil }
  func attach(port: any VoiceAgentConversationPort) { self.port = port }
  func answer(_ event: RealtimeConversation.AnswerEvent) { answers.append(event) }

  func atBoundary() {
    boundaries += 1
    guard let report = queued, port?.orderByApp(report, id: nil) == true else { return }
    queued = nil
    ordered.append(report)
  }
}

/// The device's audio engine with the cues and stops recorded in order and a cue length the test sets.
@MainActor
private final class HourAudio: RealtimeAudio {
  let inner: RealtimeFakeAudio
  var cueLength: TimeInterval = 0
  private(set) var events: [String] = []

  init(_ inner: RealtimeFakeAudio) { self.inner = inner }

  func start(_ handlers: RealtimeAudioHandlers) async throws(VoiceMicError) { try await inner.start(handlers) }
  func play(_ pcm: Data) { inner.play(pcm) }
  var playedSamples: Int { inner.playedSamples }
  func clearPlayback() -> Int { inner.clearPlayback() }
  func pausePlayback() { inner.pausePlayback() }
  func resumePlayback() { inner.resumePlayback() }
  func stop() {
    events.append("stop")
    inner.stop()
  }
  func cue(_ cue: RealtimeCue) { events.append("cue \(cue)") }
  func cueSeconds(_ cue: RealtimeCue) -> TimeInterval { cueLength }
}

@MainActor
private struct HourRig {
  let backend = FakeVoiceAgentBackend()
  let device = VoiceAgentFakeDevice()
  let host = HourHost()
  let audio: HourAudio
  let session: VoiceAgentSession

  init() {
    let device = device
    let audio = HourAudio(device.audio)
    self.audio = audio
    session = VoiceAgentSession(
      host: host, backend: backend,
      dependencies: { keys in
        var built = device.dependencies(keys)
        built.audio = audio
        return built
      })
    host.session = session
  }

  func ready() async {
    session.start()
    await device.ready(session)
  }

  var clock: ManualScheduler { device.scheduler }
  var endLines: [String] { backend.traces.filter { $0.hasPrefix("voice-agent: ended") } }

  /// The clock moves to `seconds` after the start of the conversation (the clock reads 0 at the start).
  func at(_ seconds: TimeInterval) { clock.advance(seconds - clock.now) }

  /// The texts Soniox was asked to speak, one per stream, in order.
  var spoken: [String] {
    var order: [String] = []
    var texts: [String: String] = [:]
    for socket in device.speechSockets {
      for frame in socket.texts.compactMap({ (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] })
      {
        guard let stream = frame["stream_id"] as? String else { continue }
        if texts[stream] == nil {
          order.append(stream)
          texts[stream] = ""
        }
        if let text = frame["text"] as? String { texts[stream, default: ""] += text }
      }
    }
    return order.compactMap { texts[$0] }.filter { !$0.isEmpty }
  }

  var announcements: Int { spoken.filter { $0 == UICopy.voiceAgentEndingSoon }.count }

  /// The app's sentence now speaking plays out whole: Soniox returns its audio and ends it, the queue drains.
  func playOutSentence() throws {
    let stream = try #require(SpeechSample.streams(device.speechSocket).last)
    device.speechSocket.reply(SpeechSample.audio(stream, Data(count: 4800)))
    device.speechSocket.reply(SpeechSample.terminated(stream))
    device.audio.playedSamples = device.audio.queuedSamples
    try #require(device.audio.handlers).drained()
  }
}

extension VoiceAgentSessionTests {
  // MARK: The deadline

  // Catches a limit that pauses on standby or moves with speech on it: OpenAI ends its session after 60 minutes
  // whatever the app did, so the app's end must come first.
  @Test("3570 s after the start the conversation ends session-limit with its asleep reason, also on standby with speech")
  func hourEndsOnStandby() async {
    let rig = HourRig()
    await rig.ready()
    rig.at(600)
    #expect(rig.session.setStandby(true))
    rig.at(3000)
    rig.device.socket.reply(RealtimeSample.speechStarted)
    rig.at(3005)
    rig.device.socket.reply(RealtimeSample.speechStopped)
    rig.session.toggleMute()
    rig.at(VoiceAgentSession.sessionLimit - 1)
    #expect(rig.session.isActive && rig.session.standby)
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.session.asleepReason == .sessionLimit)
    #expect(rig.endLines.count == 1)
    #expect(rig.endLines.first?.hasPrefix("voice-agent: ended session-limit after 3570.0 s") == true, "\(rig.endLines)")
  }

  // Catches a limit of conversation time short of the hour: the conversation would end after 20 minutes of talk.
  @Test("1200 s of conversation do not end it")
  func hourOutlastsTwentyMinutes() async {
    let rig = HourRig()
    await rig.ready()
    rig.at(1201)
    #expect(rig.session.phase == .listening)
  }

  // Catches an end that stops the audio at once: a cue ordered at the end would never sound.
  @Test("the end cue plays, and the audio stops only once the cue played out whole")
  func hourEndCueBeforeStop() async {
    let rig = HourRig()
    rig.audio.cueLength = 0.6
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.audio.events.suffix(1) == ["cue \(VoiceAgentSession.endCue)"])
    #expect(rig.session.isActive && !rig.session.atThreadBoundary, "the cue plays; nothing else may start")
    #expect(!rig.session.orderByApp("Report.", id: nil) && !rig.session.sayByApp("Session atlas is done."))
    rig.at(VoiceAgentSession.sessionLimit + 0.5)
    #expect(!rig.audio.events.contains("stop"))
    rig.at(VoiceAgentSession.sessionLimit + 0.6)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.audio.events.suffix(2) == ["cue \(VoiceAgentSession.endCue)", "stop"])
    #expect(rig.endLines.count == 1)
  }

  // Catches a host cue that cuts the end cue: the audio would then stop before the cue played out.
  @Test("while the end cue plays the host's cue and standby are refused")
  func hourEndCueStandsAlone() async {
    let rig = HourRig()
    rig.audio.cueLength = 0.6
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(!rig.session.cue(.event) && !rig.session.setStandby(true))
    #expect(rig.audio.events.filter { $0.hasPrefix("cue") } == ["cue \(VoiceAgentSession.endCue)"])
    #expect(!rig.session.standby)
  }

  // Catches a deferred end that outlives its conversation and stops the audio of the dictation that took over.
  @Test("a dictation takes the microphone while the end cue plays: the deferred end stops nothing more")
  func hourEndCueThenDictation() async {
    let rig = HourRig()
    let center = DictationCenter()
    center.claim(rig.session)
    rig.audio.cueLength = 0.6
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit)
    let dictation = DictationProbe()
    center.claim(dictation)
    #expect(!rig.session.isActive && center.use?.kind == .dictation)
    let stops = rig.audio.events.filter { $0 == "stop" }.count
    rig.at(VoiceAgentSession.sessionLimit + 1)
    #expect(rig.audio.events.filter { $0 == "stop" }.count == stops && rig.endLines.count == 1)
    #expect(center.use?.kind == .dictation)
  }

  @Test("an end by hand plays no end cue")
  func hourNoCueByHand() async {
    let rig = HourRig()
    rig.audio.cueLength = 0.6
    await rig.ready()
    rig.session.end()
    #expect(rig.audio.events == ["stop"])
  }

  // Catches a deadline that a repeated start renews while the conversation runs.
  @Test("a second start() while the conversation runs does not move its deadline")
  func hourSecondStart() async throws {
    let rig = HourRig()
    await rig.ready()
    let endsAt = try #require(rig.session.endsAt)
    rig.at(600)
    rig.session.start()
    #expect(rig.session.endsAt == endsAt)
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.session.phase == .ended(.sessionLimit))
  }

  // Catches a deadline shown for a conversation that never ran: the tile would count down for nothing.
  @Test("a refused start, a start that is not ready yet and one that fails have no endsAt")
  func hourNoEndsAtWithoutReadiness() async {
    let refused = HourRig()
    refused.backend.speechToken = .disabled(message: nil)
    refused.session.start()
    #expect(refused.session.endsAt == nil)
    #expect(await eventually { refused.session.phase == .ended(.speechOff) })
    #expect(refused.session.endsAt == nil)

    let connecting = HourRig()
    connecting.session.start()
    #expect(await eventually { !connecting.device.sockets.isEmpty })
    #expect(connecting.session.isActive && connecting.session.endsAt == nil)
  }

  // Catches the timers of an ended conversation that end or speak in the next one.
  @Test("a new conversation after an end has its own deadline; the old timers touch nothing")
  func hourNewConversation() async throws {
    let rig = HourRig()
    await rig.ready()
    let before = Date()
    rig.at(3000)
    rig.session.end()
    #expect(rig.session.endsAt == nil)
    rig.session.start()
    await rig.device.ready(rig.session, socketsBefore: 1)
    let endsAt = try #require(rig.session.endsAt)
    #expect(endsAt >= before.addingTimeInterval(VoiceAgentSession.sessionLimit))
    rig.at(VoiceAgentSession.sessionLimit + 1)
    #expect(rig.session.phase == .listening, "the first conversation's deadline passed")
    #expect(rig.announcements == 0, "the first conversation's sentence passed too")
    rig.at(3000 + VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning)
    #expect(rig.announcements == 1)
    try rig.playOutSentence()
    rig.at(3000 + VoiceAgentSession.sessionLimit)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.endLines.map { $0.split(separator: " ").prefix(3).joined(separator: " ") }
      == ["voice-agent: ended closed", "voice-agent: ended session-limit"])
  }

  // MARK: The sentence that the end is near

  // Catches an end without warning: the owner would lose the conversation mid-thought.
  @Test("300 s before the end at the thread boundary: one app sentence, no model response, once")
  func hourAnnouncesAtBoundary() async throws {
    let rig = HourRig()
    await rig.ready()
    let responses = rig.device.socket.sent("response.create").count
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 1)
    #expect(rig.announcements == 0)
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning)
    #expect(rig.spoken == [UICopy.voiceAgentEndingSoon])
    #expect(rig.device.socket.sent("response.create").count == responses)
    try rig.playOutSentence()
    #expect(rig.session.atThreadBoundary)
    #expect(rig.host.answers.isEmpty, "the sentence is no answer")
    rig.at(VoiceAgentSession.sessionLimit - 1)
    #expect(rig.announcements == 1)
  }

  // Catches a sentence that cuts into an answer, or one lost because the threshold came off the boundary.
  @Test("off the boundary at the threshold: the sentence at the next free boundary")
  func hourAnnouncesAfterAnswer() async throws {
    let rig = HourRig()
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 10)
    rig.device.utterance("in1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.say("r1", item: "m1", pcm: Data(count: 48_000))
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning + 30)
    #expect(rig.announcements == 0, "the answer plays")
    rig.device.socket.reply(RealtimeSample.done("r1"))
    try rig.device.playOut("m1")
    #expect(rig.announcements == 1)
  }

  // Catches a sentence that goes with seconds left, or that never goes once the boundary was busy for long.
  @Test("a boundary first free with less than 15 s left: no sentence, the end comes")
  func hourDropsLateAnnouncement() async throws {
    let rig = HourRig()
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 10)
    rig.device.utterance("in1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.say("r1", item: "m1", pcm: Data(count: 48_000))
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarningCutoff + 1)
    rig.device.socket.reply(RealtimeSample.done("r1"))
    try rig.device.playOut("m1")
    #expect(rig.session.atThreadBoundary)
    #expect(rig.announcements == 0)
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.session.phase == .ended(.sessionLimit))
  }

  // Catches a sentence spoken over a prompt the user is asked about: it would sound like the question.
  @Test("a host prompt waits at the threshold: no sentence until it stops waiting, then at once")
  func hourWaitsForHostPrompt() async {
    let rig = HourRig()
    await rig.ready()
    rig.host.waits = true
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning + 5)
    #expect(rig.session.atThreadBoundary)
    #expect(rig.announcements == 0)
    rig.host.waits = false
    rig.session.reportUse()
    #expect(rig.announcements == 1)
  }

  // Catches a sentence that changes the consent of a prompt in the field or lets a send through.
  @Test("a prompt in the field at the threshold: the yes sends it as always, the sentence comes after, nothing more sent")
  func hourKeepsPromptConsent() async throws {
    let rig = HourRig()
    await rig.ready()
    let device = rig.device
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 5)
    device.utterance("in1", startMs: 100)
    device.socket.reply(RealtimeSample.created("r1"))
    device.socket.reply(RealtimeSample.call("r1", id: "c1", name: "show_prompt"))
    device.socket.reply(RealtimeSample.done("r1"))
    #expect(await eventually { device.outputs.count == 1 })
    device.socket.reply(RealtimeSample.created("r1f"))
    device.socket.reply(RealtimeSample.done("r1f"))
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning + 5)
    #expect(rig.session.atThreadBoundary)
    #expect(rig.announcements == 0, "the prompt in the field waits for the user's word")
    // The yes, begun after the show's mark.
    rig.clock.advance(0.2)
    try device.input(milliseconds: 200)
    device.utterance("in2", startMs: 300)
    device.socket.reply(RealtimeSample.created("r2"))
    device.socket.reply(RealtimeSample.call("r2", id: "c2", name: "send_prompt"))
    device.socket.reply(RealtimeSample.done("r2"))
    #expect(await eventually { rig.host.sends == 1 && device.outputs.count == 2 })
    #expect(rig.announcements == 0, "the tool's response is still to come")
    device.socket.reply(RealtimeSample.created("r2f"))
    device.socket.reply(RealtimeSample.done("r2f"))
    #expect(rig.announcements == 1, "the next free boundary")
    try rig.playOutSentence()
    device.utterance("in3", startMs: 900)
    device.socket.reply(RealtimeSample.created("r3"))
    device.socket.reply(RealtimeSample.call("r3", id: "c3", name: "send_prompt"))
    device.socket.reply(RealtimeSample.done("r3"))
    #expect(await eventually { device.outputs.count == 3 })
    #expect(device.outputs.last?.contains("prompt gone") == true, "\(device.outputs)")
    #expect(rig.host.sends == 1)
  }

  // Catches a report that talks over the end's warning, or a warning that comes after a queued report.
  @Test("the sentence and a queued report at the same boundary: the sentence first, the report at the next arrival")
  func hourAnnouncesBeforeReport() async throws {
    let rig = HourRig()
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 10)
    rig.device.utterance("in1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.say("r1", item: "m1", pcm: Data(count: 48_000))
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning + 10)
    rig.host.queued = "Report on atlas."
    rig.device.socket.reply(RealtimeSample.done("r1"))
    let arrivals = rig.host.boundaries
    try rig.device.playOut("m1")
    #expect(rig.announcements == 1)
    #expect(rig.host.boundaries == arrivals + 1, "the host hears of the arrival")
    #expect(rig.host.ordered.isEmpty, "the report waits")
    try rig.playOutSentence()
    #expect(rig.host.ordered == ["Report on atlas."])
  }

  // Catches a sentence that ends standby: the loop would leave the quiet it chose.
  @Test("the sentence on standby: standby stays through it and after it")
  func hourAnnouncesOnStandby() async throws {
    let rig = HourRig()
    await rig.ready()
    #expect(rig.session.setStandby(true))
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning)
    #expect(rig.announcements == 1)
    #expect(rig.session.standby)
    try rig.playOutSentence()
    #expect(rig.session.standby && rig.session.indicator == .standby)
  }

  // Catches a sentence that waits through the mute and then talks over the end, or an end that waits for it.
  @Test("muted from the threshold to the end: no sentence, the end comes")
  func hourMutedToTheEnd() async {
    let rig = HourRig()
    await rig.ready()
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 1)
    rig.session.toggleMute()
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.announcements == 0)
    #expect(rig.session.phase == .ended(.sessionLimit))
  }

  // Catches more than one end when the deadline meets a report, the user's speech and a waiting prompt.
  @Test("the end while a report plays, the user speaks and a prompt waits: one end, the host's prompt left to it")
  func hourEndsBusy() async {
    let rig = HourRig()
    await rig.ready()
    // The prompt waits from before the threshold, so the app's sentence never takes the boundary.
    rig.host.waits = true
    rig.at(VoiceAgentSession.sessionLimit - 30)
    #expect(rig.session.orderByApp("Report on atlas.", id: "rarogsys1", reportOn: "atlas"))
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.socket.reply(RealtimeSample.speechStarted)
    rig.at(VoiceAgentSession.sessionLimit)
    #expect(rig.session.phase == .ended(.sessionLimit))
    #expect(rig.endLines.count == 1)
    #expect(rig.audio.events.filter { $0 == "stop" }.count == 1)
    #expect(rig.host.waits, "what the prompt does at the end is the host's rule")
  }

  // MARK: The deadline on the app's microphone

  // Catches a deadline the Live Activity cannot count down to, one that a phase change moves, and one that stays on
  // a dictation that took the microphone.
  @Test("the microphone carries endsAt with the phase; a phase change keeps it; dictation taking over drops it")
  func hourOnMicrophone() async throws {
    let rig = HourRig()
    let center = DictationCenter()
    center.claim(rig.session)
    let before = Date()
    await rig.ready()
    let endsAt = try #require(rig.session.endsAt)
    #expect(endsAt >= before.addingTimeInterval(VoiceAgentSession.sessionLimit))
    #expect(endsAt <= Date().addingTimeInterval(VoiceAgentSession.sessionLimit))
    #expect(center.use?.endsAt == endsAt && center.use?.phase == .listening)
    rig.device.utterance("in1")
    rig.device.socket.reply(RealtimeSample.created("r1"))
    rig.device.say("r1", item: "m1", pcm: Data(count: 48_000))
    #expect(await eventually { center.use?.phase == .answering })
    #expect(center.use?.endsAt == endsAt)
    let dictation = DictationProbe()
    center.claim(dictation)
    #expect(center.use?.kind == .dictation && center.use?.endsAt == nil)
    #expect(!rig.session.isActive, "the conversation hands the microphone over and ends")
  }

  // Catches a threshold the views never hear of while the conversation stays in one phase.
  @Test("at 300 s before the end the microphone's observers hear once, with the phase unchanged")
  func hourThresholdNotifies() async {
    let rig = HourRig()
    let center = DictationCenter()
    center.claim(rig.session)
    rig.host.waits = true
    await rig.ready()
    var heard: [MicrophonePhase?] = []
    center.observe { heard.append(center.use?.phase) }
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning - 1)
    #expect(heard.isEmpty)
    rig.at(VoiceAgentSession.sessionLimit - VoiceAgentSession.endWarning + 1)
    #expect(heard == [.prompt])
    #expect(rig.session.indicator == .listening)
  }
}

/// A dictation that holds the microphone and records.
@MainActor
private final class DictationProbe: DictationHost {
  func handOff() {}
  var microphoneUse: MicrophoneUse? {
    MicrophoneUse(
      kind: .dictation, audio: true, openAI: false, soniox: false, phase: .dictating,
      subject: .session(project: "atlas", name: "demo"))
  }
}
