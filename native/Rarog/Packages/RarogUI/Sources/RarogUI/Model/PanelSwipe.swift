// What a horizontal swipe that starts anywhere on the session screen does with the side panels: the list on the
// leading side, the panel on the trailing side. One pure function maps the state at the swipe's start to one action
// and to whether the moving drawer or box follows the finger; a second one gives the first step's axis from the
// vector since touch-down. The input names where the list and the panel stand, not the device, so a narrow iPad
// window (list in a drawer, no panel) reads like a phone. Logic without UIKit, tested on macOS. Owner: app shell.

/// The swipe decision for the session screen.
public enum PanelSwipe {
  /// Where the session list stands.
  public enum ListPlace: Sendable, Equatable {
    /// A drawer over the session screen.
    case drawer
    /// A column beside the session screen.
    case column
  }

  /// Where the panel stands.
  public enum PanelPlace: Sendable, Equatable {
    /// A drawer over the session screen from the trailing edge (every phone).
    case drawer
    /// A column beside the session screen (an iPad at a regular width).
    case column
    /// No panel at this width (a narrow iPad window).
    case absent
  }

  /// The room the window's width leaves for a panel column; read only while the panel is a column.
  public enum PanelRoom: Sendable, Equatable {
    /// The panel fits beside the transcript with the list column shown.
    case withList
    /// The panel fits only once the list column is hidden.
    case withoutList
    /// The panel does not fit at all (an 11-inch iPad in portrait).
    case noRoom
  }

  /// What the session screen shows.
  public enum Route: Sendable, Equatable {
    /// A Claude session, the only screen with a panel.
    case claudeSession
    /// Any other screen: a terminal, a project without a session, a Codex state, the Inbox.
    case other
    /// Nothing open: the list fills the window.
    case empty
  }

  /// Where the touch started.
  public enum StartZone: Sendable, Equatable {
    case session
    case list
    case panel
    /// The dimming over the session beside an open drawer.
    case scrim
  }

  /// The first step's axis (`firstStep(dx:dy:)`).
  public enum Step: Sendable, Equatable {
    case right
    case left
    case vertical
  }

  /// What the swipe does.
  public enum Action: Sendable, Equatable {
    case none
    /// Opens the list drawer or shows the list column, whichever the list's place is.
    case openList
    /// Opens the panel drawer or the panel column.
    case openPanel
    /// Closes the panel column.
    case closePanel
    /// Hides the list column so the panel fits, then opens the panel.
    case hideListOpenPanel
  }

  /// The state at the swipe's start.
  public struct Input: Sendable, Equatable {
    public var list: ListPlace
    /// The list drawer is open or the list column is shown.
    public var listVisible: Bool
    public var panel: PanelPlace
    public var panelOpen: Bool
    public var panelRoom: PanelRoom
    public var route: Route
    public var start: StartZone
    /// The touch started in the strip along the window's edge where the system's edge gesture lives.
    public var startInEdgeStrip: Bool
    /// The touch started on a view that owns horizontal motion (a horizontal scroll, a selection, a row with swipe
    /// actions in that direction).
    public var startAtMotionOwner: Bool
    /// A trackpad or mouse pointer, not a finger.
    public var indirectPointer: Bool
    /// A sheet, popover, search, terminal window or presented controller stands over the session screen.
    public var somethingOnTop: Bool
    public var step: Step
    public var reduceMotion: Bool

    public init(
      list: ListPlace, listVisible: Bool,
      panel: PanelPlace, panelOpen: Bool, panelRoom: PanelRoom,
      route: Route, start: StartZone,
      startInEdgeStrip: Bool, startAtMotionOwner: Bool, indirectPointer: Bool, somethingOnTop: Bool,
      step: Step, reduceMotion: Bool
    ) {
      self.list = list
      self.listVisible = listVisible
      self.panel = panel
      self.panelOpen = panelOpen
      self.panelRoom = panelRoom
      self.route = route
      self.start = start
      self.startInEdgeStrip = startInEdgeStrip
      self.startAtMotionOwner = startAtMotionOwner
      self.indirectPointer = indirectPointer
      self.somethingOnTop = somethingOnTop
      self.step = step
      self.reduceMotion = reduceMotion
    }
  }

  /// The action and whether the moving drawer or panel box follows the finger (else the action runs once the swipe
  /// passes its threshold, with the same animation as the button).
  public struct Decision: Sendable, Equatable {
    public var action: Action
    public var followsFinger: Bool

    public init(action: Action, followsFinger: Bool) {
      self.action = action
      self.followsFinger = followsFinger
    }

    static let none = Decision(action: .none, followsFinger: false)
  }

  /// The swipe's action for the state at its start.
  public static func decide(_ input: Input) -> Decision {
    let drawerOpen = (input.list == .drawer && input.listVisible) || (input.panel == .drawer && input.panelOpen)
    // A vertical step scrolls; a pointer, something on top or an open drawer keep their own gestures; a motion owner
    // keeps the touch unless it started in the edge strip, so the list always comes out from the edge.
    guard input.step != .vertical, !input.indirectPointer, !input.somethingOnTop, !drawerOpen,
          !input.startAtMotionOwner || input.startInEdgeStrip,
          input.start == .session, input.route != .empty
    else { return .none }

    let action = input.step == .right ? rightAction(input) : leftAction(input)
    return Decision(action: action, followsFinger: action != .none && follows(action, input))
  }

  private static func rightAction(_ input: Input) -> Action {
    if input.panel == .column && input.panelOpen { return .closePanel }
    return input.listVisible ? .none : .openList
  }

  private static func leftAction(_ input: Input) -> Action {
    guard input.route == .claudeSession, !input.panelOpen else { return .none }
    switch input.panel {
    case .absent: return .none
    case .drawer: return .openPanel
    case .column:
      switch input.panelRoom {
      case .withList: return .openPanel
      case .withoutList: return input.list == .column && input.listVisible ? .hideListOpenPanel : .openPanel
      case .noRoom: return .none
      }
    }
  }

  /// Drawers and the panel's box follow the finger; a list column moves once, on release. Reduce Motion stops all
  /// following.
  private static func follows(_ action: Action, _ input: Input) -> Bool {
    guard !input.reduceMotion else { return false }
    return action == .openList ? input.list == .drawer : true
  }

  /// The first step's axis from the vector since touch-down: horizontal only below 45°, so a tie and anything steeper
  /// is vertical. No distance threshold of its own: the recognizer's hysteresis decides when to ask.
  public static func firstStep(dx: Double, dy: Double) -> Step {
    guard abs(dx) > abs(dy) else { return .vertical }
    return dx > 0 ? .right : .left
  }
}
