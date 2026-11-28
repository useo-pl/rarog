import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The coordinator in the "New Session" sheet: the switch, the line of a project with a coordinator, and what Launch
// sends. Owner: coordination.

private enum F {
  static let atlas = "/Users/demo/Projects/atlas"

  /// Project atlas with one ordinary session, a coordinator in `coordinatorState` (none with `nil`), on a server with
  /// or without the capability `coordination`.
  static func state(coordinatorState: String? = nil, capability: Bool = true) -> AppState {
    var state = Sample.state(session: Sample.session(id: "s1", title: "atlas", label: "docs", state: "waiting-input"))
    if let coordinatorState {
      state.sessions["C"] = Sample.session(
        id: "C", title: "atlas", label: "Coordinator", state: coordinatorState,
        extra: #""coordination":{"role":"coordinator","threads":0}"#)
    }
    let capabilities = capability ? #","capabilities":["coordination"]"# : ""
    let version = Sample.decode(
      VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s"\#(capabilities)}"#)
    state.capabilities = Capabilities(version)
    return state
  }

  static func on() -> StartSettings {
    var settings = StartSettings(mode: .manual, model: "opus[1m]", modelLabel: "Opus", effort: nil)
    settings.coordinator = true
    return settings
  }
}

@Suite("New Session: the coordinator switch and the line of a project with a coordinator")
struct NewSessionCoordinatorTests {
  @Test("the switch stands for a project without a live coordinator on a server with the capability")
  func offered() {
    #expect(NewSessionCoordinator.offered(state: F.state(), cwd: F.atlas))
    #expect(!NewSessionCoordinator.offered(state: F.state(capability: false), cwd: F.atlas), "an older server")
    #expect(!NewSessionCoordinator.offered(state: F.state(coordinatorState: "waiting-input"), cwd: F.atlas))
    #expect(NewSessionCoordinator.offered(state: F.state(coordinatorState: "done"), cwd: F.atlas),
            "a finished coordinator no longer coordinates")
  }

  @Test("a project with a coordinator gets the line naming the project instead of the switch")
  func existingLine() {
    #expect(NewSessionCoordinator.existingLine(state: F.state(coordinatorState: "running"), cwd: F.atlas + "/")
      == UICopy.coordinationNewSessionExisting("atlas"))
    #expect(NewSessionCoordinator.existingLine(state: F.state(), cwd: F.atlas) == nil)
  }

  @Test("on: the footer says Coordinator after the directory and the body asks for a coordinator; off: neither")
  func summaryAndBody() {
    let on = NewSessionCoordinator.launching(F.on(), state: F.state(), cwd: F.atlas)
    #expect(on.launchSummary(cwd: F.atlas) == "atlas · Koordynator · Pytaj · Opus")
    #expect(on.body(cwd: F.atlas).coordinator == true)
    #expect(StartSettings().body(cwd: F.atlas).coordinator == nil, "off by default: no field")
    #expect(on.body(cwd: F.atlas, resumeFrom: "abc").coordinator == nil, "a resume keeps its own role")
  }

  @Test("a switch left on where it no longer stands sends no coordinator")
  func hiddenSwitchSendsNothing() {
    for (state, cwd) in [
      (F.state(coordinatorState: "waiting-input"), Optional(F.atlas)), (F.state(capability: false), F.atlas),
      (F.state(), nil),
    ] {
      let launching = NewSessionCoordinator.launching(F.on(), state: state, cwd: cwd)
      #expect(!launching.coordinator)
      #expect(launching.body(cwd: F.atlas).coordinator == nil)
    }
  }
}
