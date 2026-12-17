import Foundation
import RarogCore

// The window's state as the swipe on the session screen reads it (`PanelSwipe`): where the list stands and whether it
// shows, the panel's drawer on a phone, its column at an iPad's regular width or no panel in a narrow iPad window, the
// room the window's width leaves for that column, and the route as the panel sees it; and what a lift past the
// threshold does with the column. Logic without UIKit, tested on macOS. Owner: app shell.

extension PanelSwipe {
  /// What the window tells of a touch: where it started and what stood there, its first step and the motion setting.
  public struct Touch: Sendable, Equatable {
    public var start: StartZone
    public var startInEdgeStrip: Bool
    public var startAtMotionOwner: Bool
    public var indirectPointer: Bool
    public var somethingOnTop: Bool
    public var step: Step
    public var reduceMotion: Bool

    public init(
      start: StartZone, startInEdgeStrip: Bool, startAtMotionOwner: Bool, indirectPointer: Bool,
      somethingOnTop: Bool, step: Step, reduceMotion: Bool
    ) {
      self.start = start
      self.startInEdgeStrip = startInEdgeStrip
      self.startAtMotionOwner = startAtMotionOwner
      self.indirectPointer = indirectPointer
      self.somethingOnTop = somethingOnTop
      self.step = step
      self.reduceMotion = reduceMotion
    }
  }

  /// The strip along each side of the window where the system's edge gesture lives.
  public static var edgeStrip: Double { 20 }

  /// A start `x` pt from the leading side of a window `width` pt wide lies in the strip along one of its sides.
  public static func inEdgeStrip(x: Double, width: Double) -> Bool {
    x < edgeStrip || x > width - edgeStrip
  }

  /// The room a window `window` pt wide leaves for a panel that does not stand yet (`InspectorModel.fits`), beside a
  /// list column `list` pt wide or only once that column is hidden. From the window's width, not from the detail
  /// column's last measurement, which knows only the room of the layout on screen.
  public static func room(window: Double, list: Double) -> PanelRoom {
    if InspectorModel.fits(columnWidth: window - list, eligible: true, standing: false) { return .withList }
    if InspectorModel.fits(columnWidth: window, eligible: true, standing: false) { return .withoutList }
    return .noRoom
  }
}

extension RarogNavigation {
  /// The swipe's input: the list a drawer or a column; the panel a drawer on a phone, a column on an iPad at a regular
  /// width (open while it stands beside the transcript) and absent in a narrow iPad window; `room` the window's room
  /// for that column (``PanelSwipe/room(window:list:)``); and the route a Claude session (the screen with a panel),
  /// another screen (a terminal, a project, a Codex state, the Inbox) or none.
  public func panelSwipeInput(
    _ state: AppState, touch: PanelSwipe.Touch, phone: Bool, room: PanelSwipe.PanelRoom
  ) -> PanelSwipe.Input {
    let drawer = listPlacement == .drawer
    let route: PanelSwipe.Route =
      inspectorSession(state) != nil ? .claudeSession : detail != nil ? .other : .empty
    let panel: PanelSwipe.PanelPlace = phone ? .drawer : inspector.eligible ? .column : .absent
    // The drawer on its way open from a lift counts as open, as the list's opening does in `listDrawerCoversScreen`.
    let panelOpen = switch panel {
    case .drawer: inspectorSheetSession(state) != nil || inspectorDrawerOpens
    case .column: inspectorVisible(state)
    case .absent: false
    }
    return PanelSwipe.Input(
      list: drawer ? .drawer : .column, listVisible: drawer ? listDrawerCoversScreen : listBeside,
      panel: panel, panelOpen: panelOpen, panelRoom: room,
      route: route, start: touch.start,
      startInEdgeStrip: touch.startInEdgeStrip, startAtMotionOwner: touch.startAtMotionOwner,
      indirectPointer: touch.indirectPointer, somethingOnTop: touch.somethingOnTop,
      step: touch.step, reduceMotion: touch.reduceMotion)
  }
}

extension RarogNavigation {
  /// A lift past the threshold of a swipe that moves the iPad's panel column: `openPanel` stands it beside the list,
  /// `hideListOpenPanel` hides the list (stored, as the toggle stores it) and stands it in the window's whole width
  /// `window`, and `closePanel` closes it and leaves the list as it is. The swap hands the panel the column the hidden
  /// list leaves, so it stands in this same update rather than after the next measurement of the detail column; a
  /// swap whose panel would not fit even then writes nothing. `false` = nothing done (another action, no Claude
  /// session, no room).
  @discardableResult
  public func commitPanelSwipe(_ action: PanelSwipe.Action, state: AppState, window: Double) -> Bool {
    guard inspectorSession(state) != nil, inspector.eligible, !inspector.phone else { return false }
    switch action {
    case .closePanel:
      guard inspectorVisible(state) else { return false }
      inspector.setOpen(false)
    case .openPanel:
      guard inspector.canOpen else { return false }
      inspector.setOpen(true)
    case .hideListOpenPanel:
      guard InspectorModel.fits(columnWidth: window, eligible: true, standing: false) else { return false }
      setListCollapsed(true, cause: .swipe)
      inspector.noteLayout(columnWidth: window, eligible: true, phone: false)
      inspector.setOpen(true)
    case .none, .openList:
      return false
    }
    return true
  }
}
