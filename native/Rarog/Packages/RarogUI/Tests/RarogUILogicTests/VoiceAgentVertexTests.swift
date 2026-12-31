import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The voice conversation at a session and Google Vertex: on a server with the capability `vertex-sessions` a start
// needs the proof that the session's conversation is not from Vertex; a conversation that runs ends only when it is
// known to be from Vertex, and while that is not known it goes on and gets nothing new of the session. A server
// without the capability changes nothing. The samples serve the mode across sessions and the Inbox too. Fakes: the
// route to Rarog `FakeVoiceAgentBackend`, `VoiceAgentFakeDevice`. All session data is synthetic. Owner: voice agent.

/// What the server says of a session (`SessionSummary.vertex`).
enum VertexFact: String, CaseIterable, Sendable {
  case vertex = "from Vertex"
  case notVertex = "not from Vertex"
  case unknown = "not known"

  /// The wire field, for `session(…, extra:)`.
  var field: String {
    switch self {
    case .vertex: #""vertex":true"#
    case .notVertex: #""vertex":false"#
    case .unknown: ""
    }
  }
}

/// The app state with these sessions on a server with the voice agent, the mode across sessions and its loop;
/// `protected`: it has the capability `vertex-sessions`.
func vertexState(_ sessions: [SessionSummary], protected: Bool = true) -> AppState {
  var state = appState(sessions)
  let capability = protected ? #","vertex-sessions""# : ""
  state.capabilities = Capabilities(
    Sample.decode(
      VersionInfo.self,
      #"{"version":"1","protocolVersion":3,"serverStartId":"s","companionEnabled":true,"companionSpeech":true,"companionSessions":true,"companionLoop":true,"inbox":true,"capabilities":["companion-sessions","companion-loop"\#(capability)]}"#
    ))
  return state
}

private func message(_ seq: Int, _ role: String, _ text: String) -> TranscriptMessage {
  Sample.decode(
    TranscriptMessage.self,
    #"{"seq":\#(seq),"role":"\#(role)","blocks":[{"type":"text","text":"\#(text)"}],"at":"2026-11-10T10:00:00.000Z"}"#)
}

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// A voice conversation at the session `s1` as the session screen wires it, over the fakes.
@MainActor
private final class SessionRig {
  let backend = FakeVoiceAgentBackend()
  let device = VoiceAgentFakeDevice()
  private(set) var session: VoiceAgentSession!
  private let host: VoiceAgentSessionHost
  private let protected: Bool

  init(_ fact: VertexFact = .notVertex, protected: Bool = true) {
    self.protected = protected
    host = VoiceAgentSessionHost(sessionId: "s1", backend: backend)
    backend.messages = [message(1, "user", "Plan the release."), message(2, "assistant", "Release planned.")]
    session = VoiceAgentSession(host: host, backend: backend, dependencies: { [device] in device.dependencies($0) })
    host.watchInput = { [backend] in
      VoiceAgentWatch.Input(
        state: backend.state, sessionId: "s1", login: 1, enabled: true, sonioxAllowed: true, selected: "s1",
        background: false)
    }
    say(fact)
  }

  /// The server says `fact` of the session, and the screen tells the conversation.
  func say(_ fact: VertexFact) {
    backend.state = vertexState([RarogUILogicTests.session("s1", label: "Alpha", extra: fact.field)], protected: protected)
    session.observe()
  }

  func ready() async {
    session.start()
    await device.ready(session)
  }

  /// A new turn of the session arrives.
  func turn(_ seq: Int, _ prompt: String) {
    backend.messages += [message(seq, "user", prompt), message(seq + 1, "assistant", "Done: \(prompt)")]
  }

  /// The user says something and the model answers with nothing; the update goes out before the answer.
  func userSpeaks(_ n: Int) {
    device.utterance("in\(n)")
    device.socket.reply(RealtimeSample.created("r\(n)"))
    device.socket.reply(RealtimeSample.done("r\(n)"))
  }

  /// The model asks the session a question in `response`; the output of the tool.
  func ask(_ n: Int, meanwhile: () -> Void = {}) async -> String {
    let before = device.outputs.count
    let asked = backend.questions.count
    device.utterance("in\(n)")
    device.socket.reply(RealtimeSample.created("r\(n)"))
    device.socket.reply(
      RealtimeSample.call("r\(n)", id: "c\(n)", name: "ask_session", arguments: #"{"question":"Which key?"}"#))
    device.socket.reply(RealtimeSample.done("r\(n)"))
    if backend.holdAsk {
      #expect(await eventually { backend.questions.count > asked && backend.askPending })
      meanwhile()
      backend.releaseAsk()
    }
    #expect(await eventually { device.outputs.count > before })
    // The model's silent answer to the result.
    device.socket.reply(RealtimeSample.created("r\(n)f"))
    device.socket.reply(RealtimeSample.done("r\(n)f"))
    return device.outputs.last ?? ""
  }

  /// `text` went to OpenAI in this conversation.
  func sent(_ text: String) -> Bool { device.socket.texts.contains { $0.contains(text) } }
}

@MainActor
@Suite("voice conversation at a session: Google Vertex")
struct VoiceAgentVertexTests {
  // Catches a button (or its key) on a session from Vertex or on one nobody has judged yet, and a server without the
  // protection that loses the button.
  @Test("the session screen's button and ⌥⌘V: with the protection only on the proof, without it as before",
    arguments: VertexFact.allCases, [true, false])
  func entry(fact: VertexFact, protected: Bool) {
    let state = vertexState([session("s1", label: "Alpha", extra: fact.field)], protected: protected)
    let entry = VoiceAgentEntry.make(state: state, sessionId: "s1", enabled: true, sonioxAllowed: true, dictating: false)
    let offered = !protected || fact == .notVertex
    #expect(entry == (offered ? .enabled : .hidden))
    #expect((VoiceAgentKey.make(entry: entry, active: false, fieldShown: true) != nil) == offered)
  }

  // Catches a start past the hidden button (the fact changed under the finger): it must fetch no key and open nothing.
  @Test("a start is refused with its reason before any key; without the protection it goes on",
    arguments: VertexFact.allCases, [true, false])
  func start(fact: VertexFact, protected: Bool) async {
    let rig = SessionRig(fact, protected: protected)
    guard protected, fact != .notVertex else {
      await rig.ready()
      return
    }
    rig.session.start()
    #expect(rig.session.closedBy == (fact == .vertex ? .vertex : .vertexUnknown))
    #expect(!rig.session.isActive && rig.backend.tokenCalls == 0 && rig.device.sockets.isEmpty)
  }

  @Test("the conversation ends with its sentence once the session is known to be from Vertex")
  func endsOnVertex() async {
    let rig = SessionRig()
    await rig.ready()
    rig.say(.vertex)
    #expect(rig.session.phase == .ended(.closed) && rig.session.closedBy == .vertex)
    #expect(rig.device.socket.closed && rig.device.audio.stops > 0)
    #expect(rig.session.indicator == .closed(.vertex))
    #expect(UICopy.voiceAgentStatus(.closed(.vertex)) == L("voiceAgent.call.closed.vertex"))
    #expect(
      L("voiceAgent.call.closed.vertex", language: .en)
        == "The conversation ended: the voice agent doesn't read Google Vertex sessions.")
  }

  // Catches a conversation that ends on a fact missing for a moment, one that sends the turns written meanwhile, and
  // one that never sends them again.
  @Test("not known for a moment: the conversation goes on without the new turns, and gets them once it is known again")
  func holdsNewTurnsWhileUnknown() async {
    let rig = SessionRig()
    await rig.ready()
    #expect(rig.sent("Plan the release."))
    rig.say(.unknown)
    rig.turn(3, "Rotate the key.")
    rig.userSpeaks(1)
    #expect(rig.session.phase == .listening)
    #expect(!rig.sent("Rotate the key."))
    rig.say(.notVertex)
    rig.userSpeaks(2)
    #expect(rig.sent("Rotate the key."))
  }

  // Catches instructions built from the transcript of a moment when the fact is missing: they are built only after the
  // keys came.
  @Test("the fact goes missing while the keys are fetched: the instructions carry the transcript of the start")
  func instructionsFromTheStart() async {
    let rig = SessionRig()
    rig.backend.holdToken = true
    rig.session.start()
    #expect(await eventually { rig.backend.tokenPending })
    rig.say(.unknown)
    rig.turn(3, "Rotate the key.")
    rig.backend.releaseToken()
    await rig.device.ready(rig.session)
    #expect(rig.sent("Plan the release.") && !rig.sent("Rotate the key."))
  }

  @Test("ask_session while it is not known: refused without a question; an answer that comes then is not passed on")
  func askWhileUnknown() async {
    let rig = SessionRig()
    await rig.ready()
    rig.say(.unknown)
    let refused = await rig.ask(1)
    #expect(isError(refused) && refused.contains("Google Vertex"), "\(refused)")
    #expect(rig.backend.questions.isEmpty)
    rig.say(.notVertex)
    rig.backend.holdAsk = true
    let dropped = await rig.ask(2) { rig.say(.unknown) }
    #expect(rig.backend.questions == ["Which key?"])
    #expect(isError(dropped) && !dropped.contains("It was fixed in turn 2."), "\(dropped)")
  }

  @Test("the server refuses the question for a Vertex session: the model hears the server's sentence")
  func askRefusedByServer() async {
    let rig = SessionRig()
    rig.backend.answer = .sessionClosed(message: "This conversation is from Google Vertex.")
    await rig.ready()
    let output = await rig.ask(1)
    #expect(isError(output) && output.contains("This conversation is from Google Vertex."), "\(output)")
  }

  @Test("the server wants a newer app: the conversation does not start, and the user reads the server's sentence")
  func appOutdated() async throws {
    let rig = SessionRig()
    rig.backend.token = .appOutdated(message: "Update the Rarog app to talk with the voice agent.")
    rig.session.start()
    #expect(await eventually { !rig.session.isActive })
    guard case let .ended(end) = rig.session.phase else {
      Issue.record("\(rig.session.phase)")
      return
    }
    #expect(UICopy.voiceAgentEnd(end) == "Update the Rarog app to talk with the voice agent.")
    #expect(rig.device.sockets.isEmpty)
  }
}
