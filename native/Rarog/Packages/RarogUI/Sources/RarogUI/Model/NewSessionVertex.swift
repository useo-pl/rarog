import Foundation
import RarogContract
import RarogCore

// Google Vertex in the "New Session" sheet: the switch, the settings of a start through Vertex kept apart from the
// ordinary ones, and what Launch sends and remembers. Logic without UIKit; the sheet (`Views/NewSession`) draws it.
// Owner: Google Vertex.

/// The settings of a start through Google Vertex: the mode and the effort. They exist only while the switch is on and
/// apart from ``StartSettings``, so turning it off brings the ordinary choices back as they were. No model: the Vertex
/// settings file on the server names it.
public struct VertexStart: Sendable, Equatable {
  public var mode: StartMode
  public var effort: EffortLevel?

  /// Every level the server takes: which of them the model of the settings file knows, the app cannot tell.
  public static let effortLevels: [EffortLevel] = EffortLevel.allCases.filter { $0 != .unsupported }

  public init(mode: StartMode, effort: EffortLevel?) {
    self.mode = mode
    self.effort = effort
  }

  /// The switch turned on: the mode of the window and the effort the window would propose (`saved` and `chosen` as in
  /// ``StartModel/resolveEffort(_:saved:chosen:)``), whatever the ordinary model allows.
  public init(turnedOnFrom ordinary: StartSettings, saved: NewSessionDefaults?, chosen: EffortLevel??) {
    self.init(
      mode: ordinary.mode, effort: StartModel.resolveEffort(Self.effortLevels, saved: saved, chosen: chosen))
  }

  /// Body of `POST /api/sessions/vertex`: the mode always, the effort unless "auto".
  public func body(cwd: String) -> CreateVertexSessionBody {
    CreateVertexSessionBody(cwd: PathField.launchCwd(cwd), permissionMode: mode.permissionMode, effort: effort)
  }

  /// "Auto · xhigh"; ``NewSessionLaunch/prefix(cwd:)`` says "Vertex".
  var summary: String {
    UICopy.list([UICopy.startModeShort(mode)] + (effort.map { [$0.rawValue] } ?? []), .dot)
  }
}

/// The Vertex switch of the window.
public enum NewSessionVertex {
  /// The switch stands on a server that starts sessions through Vertex. One turned on stays when the server stops doing
  /// it: only a person turns it off.
  public static func offered(state: AppState, on: Bool) -> Bool { on || state.vertexStartAvailable }

  /// Why Launch is disabled with the switch on, or `nil`.
  public static func blockReason(state: AppState, on: Bool) -> String? {
    on && !state.vertexStartAvailable ? UICopy.vertexUnavailable(state.serverMachine) : nil
  }
}

/// What Launch starts: an ordinary session or one through Google Vertex. The two never mix: a Vertex start goes to its
/// own route and leaves the memory of the window alone.
public enum NewSessionLaunch: Sendable, Equatable {
  case ordinary(StartSettings)
  case vertex(VertexStart)

  public var mode: StartMode {
    switch self {
    case let .ordinary(settings): settings.mode
    case let .vertex(start): start.mode
    }
  }

  /// The settings beside the directory: "Auto · Opus · xhigh", through Vertex "Auto · xhigh".
  public var summary: String {
    switch self {
    case let .ordinary(settings): settings.summary
    case let .vertex(start): start.summary
    }
  }

  /// The words before the mode in the footer: the directory with "Coordinator" or "Vertex".
  public func prefix(cwd: String) -> String {
    switch self {
    case let .ordinary(settings): settings.launchPrefix(cwd: cwd)
    case .vertex: UICopy.list([PathField.basename(cwd), UICopy.vertexLabel], .dot)
    }
  }

  /// The footer line next to Launch; empty without a directory.
  public func launchSummary(cwd: String) -> String {
    PathField.basename(cwd).isEmpty ? "" : UICopy.list([prefix(cwd: cwd), summary], .dot)
  }

  @MainActor
  public func send(cwd: String, to store: RarogStore) async -> LaunchOutcome {
    switch self {
    case let .ordinary(settings): await store.launchSession(settings.body(cwd: cwd))
    case let .vertex(start): await store.launchVertexSession(start.body(cwd: cwd))
    }
  }

  /// After a session was created: the model and effort of an ordinary start become the device's defaults, which "+"
  /// and the next window take. Nothing of a Vertex start does.
  @MainActor
  public func remember(after outcome: LaunchOutcome, in navigation: RarogNavigation) {
    guard case .created = outcome, case let .ordinary(settings) = self else { return }
    navigation.rememberNewSessionDefaults(settings.defaults)
  }
}
