import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Google Vertex in the "New Session" sheet and the button of the warning card. Owner: Google Vertex.

private enum F {
  static let atlas = "/Users/demo/Projects/atlas"

  static func state(_ capabilities: [String]?, session extra: String = "", state session: String = "waiting-input") -> AppState {
    var state = Sample.state(session: Sample.session(id: "s1", state: session, extra: extra))
    guard let capabilities else { return state }
    let names = capabilities.map { "\"\($0)\"" }.joined(separator: ",")
    state.capabilities = Capabilities(Sample.decode(
      VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","capabilities":[\#(names)]}"#))
    return state
  }

  static let ready = ["vertex-sessions", "vertex"]
  static let left = #""vertex":true,"vertexProcess":false"#

  /// Opus at xhigh with ultracode, plan mode.
  static func ordinary() -> StartSettings {
    let choices = [ModelChoice(value: "opus[1m]", label: "Opus", effortLevels: [.high, .xhigh], ultracode: true)]
    var settings = StartSettings(mode: .plan, model: "opus[1m]", modelLabel: "Opus", effort: .high)
    settings.setUltracode(true, choices: choices)
    return settings
  }

  static func json(_ body: some Encodable) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(body))) as? NSDictionary
  }
}

@Suite("New Session: the Vertex switch")
struct NewSessionVertexTests {
  @Test(
    "the switch stands only on a server that starts sessions through Vertex",
    arguments: [(nil, false), ([], false), (["vertex-sessions"], false), (F.ready, true)] as [([String]?, Bool)])
  func offered(capabilities: [String]?, stands: Bool) {
    let state = F.state(capabilities)
    #expect(NewSessionVertex.offered(state: state, on: false) == stands)
    #expect(NewSessionVertex.blockReason(state: state, on: false) == nil, "an ordinary Launch is never blocked by Vertex")
  }

  @Test("the capability goes with the switch on: the switch stays on, and Launch says why it waits")
  func capabilityLost() {
    #expect(NewSessionVertex.blockReason(state: F.state(F.ready), on: true) == nil)
    for capabilities in [nil, [], ["vertex-sessions"]] as [[String]?] {
      let state = F.state(capabilities)
      #expect(NewSessionVertex.offered(state: state, on: true))
      #expect(NewSessionVertex.blockReason(state: state, on: true)?.contains("na Macu komendą rarog vertex status") == true)
    }
    #expect(UICopy.vertexUnavailable(.vps).contains("na VPS-ie komendą rarog vertex status"))
  }

  @Test("body: directory, mode and effort, whatever the ordinary settings hold underneath")
  func body() {
    let start = VertexStart(turnedOnFrom: F.ordinary(), saved: nil, chosen: .some(.high))
    #expect(F.json(start.body(cwd: F.atlas + "/"))
      == ["cwd": F.atlas, "permissionMode": "plan", "effort": "high"] as NSDictionary)
    #expect(F.json(VertexStart(mode: .auto, effort: nil).body(cwd: F.atlas))
      == ["cwd": F.atlas, "permissionMode": "auto"] as NSDictionary, "auto effort: no field")
  }

  @Test("turned on, the effort is the one the window proposes, not the one ultracode or the model forces")
  func effortOnTurnOn() {
    let account = StartSettings(mode: .auto)
    #expect(VertexStart(turnedOnFrom: account, saved: nil, chosen: nil).effort == .xhigh)
    #expect(VertexStart(turnedOnFrom: account, saved: NewSessionDefaults(effort: .low), chosen: nil).effort == .low)
    #expect(VertexStart(turnedOnFrom: F.ordinary(), saved: nil, chosen: .some(nil)).effort == nil, "auto by hand")
    #expect(VertexStart.effortLevels == [.low, .medium, .high, .xhigh, .max])
  }

  @Test("the footer names Vertex and no model")
  func summary() {
    let vertex = NewSessionLaunch.vertex(VertexStart(mode: .manual, effort: .high))
    #expect(vertex.launchSummary(cwd: F.atlas) == "atlas · Vertex · Pytaj · high")
    #expect(vertex.launchSummary(cwd: "") == "")
    #expect(NewSessionLaunch.ordinary(F.ordinary()).launchSummary(cwd: F.atlas)
      == F.ordinary().launchSummary(cwd: F.atlas))
  }

  @Test("only an ordinary start is remembered; after a Vertex one “+” and the next window take what they took before")
  @MainActor
  func memory() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let created = LaunchOutcome.created(sessionId: "new", trustPrompt: false)
    let vertex = NewSessionLaunch.vertex(VertexStart(mode: .plan, effort: .low))
    vertex.remember(after: created, in: navigation)
    #expect(navigation.newSessionDefaults == NewSessionDefaults(), "nothing saved on a fresh device")

    let ordinary = NewSessionLaunch.ordinary(F.ordinary())
    ordinary.remember(after: .refused("Nie."), in: navigation)
    #expect(navigation.newSessionDefaults == NewSessionDefaults())
    ordinary.remember(after: created, in: navigation)
    let saved = navigation.newSessionDefaults
    #expect(saved.model == "opus[1m]" && saved.effort == .high)
    vertex.remember(after: created, in: navigation)
    #expect(navigation.newSessionDefaults == saved)
  }
}

@Suite("Google Vertex: the button of the warning card")
struct VertexCardModelTests {
  @Test("the card stands only for a conversation whose process left Vertex; a live one and a finished one get the button")
  func stands() throws {
    for session in ["waiting-input", "running", "resumable"] {
      let card = try #require(VertexCardModel.make(state: F.state(F.ready, session: F.left, state: session), sessionId: "s1"))
      #expect(card.enabled && card.note == nil, "\(session)")
      #expect(card.label == "Wznów przez Vertex", "\(session)")
    }
    for extra in ["", #""vertex":true"#, #""vertex":true,"vertexProcess":true"#] {
      #expect(VertexCardModel.make(state: F.state(F.ready, session: extra), sessionId: "s1") == nil, "\(extra)")
    }
  }

  @Test("without the capability the button is disabled and the card names the command on the server's machine")
  func unavailable() throws {
    let card = try #require(VertexCardModel.make(state: F.state(["vertex-sessions"], session: F.left), sessionId: "s1"))
    #expect(!card.enabled)
    #expect(card.note == "Vertex trzeba sprawdzić na Macu komendą rarog vertex status.")
    #expect(UICopy.vertexCardUnavailable(.vps) == "Vertex trzeba sprawdzić na VPS-ie komendą rarog vertex status.")
  }

  @Test("a late refusal belongs to its own card: not to a session back on Vertex, nor to one in another state")
  func lateRefusal() throws {
    let state = F.state(F.ready, session: F.left)
    let card = try #require(VertexCardModel.make(state: state, sessionId: "s1"))
    #expect(card.stands(in: state, sessionId: "s1"))
    let back = F.state(F.ready, session: #""vertex":true,"vertexProcess":true"#)
    #expect(!card.stands(in: back, sessionId: "s1"))
    #expect(!card.stands(in: F.state(F.ready, session: F.left, state: "running"), sessionId: "s1"))
  }

  @Test("while the request is out the button waits and says so")
  func busy() throws {
    let card = try #require(
      VertexCardModel.make(state: F.state(F.ready, session: F.left), sessionId: "s1", sending: true))
    #expect(!card.enabled && card.label == "Wznawiam sesję…")
  }
}
