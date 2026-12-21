import CoreGraphics
import Foundation
import RarogCore

// A session or terminal screen opened elsewhere than the list (a tab, a shortcut, the session search, a notification,
// the voice agent): the rule that decides whether the list owes it a scroll and when it animates. Pure, tested on
// macOS (`ListRevealScrollTests`); the scroll on the live collection: `Views/List/TreeRevealScroll.swift`. Owner:
// list.

/// Beside the detail the list marks the screen's row with the selection plate (`ListRowHighlight`), but a screen
/// opened without touching the list can leave that row out of sight: in the column after a tab or a shortcut, in the
/// closed drawer that opens later. The list then brings that row into view, once per route change. A row the human
/// picked in the list needs none: it stands where the finger was.
public enum ListRevealScroll {
  /// A reveal waiting for the list's next layout.
  public struct Pending: Sendable, Equatable {
    /// The list stood on screen at the route change (the column beside the screen, not a closed drawer or a hidden
    /// column): only then may the scroll animate.
    public let listShown: Bool
  }

  /// What stands on the route, as the list knows it.
  public enum Target: Sendable, Equatable {
    /// A session's row: the session screen, or the agent standing in the terminal on screen; `project` is its project
    /// key, whose header stands for a row the list does not show.
    case session(String, project: String?)
    /// A session this device just started (`RarogNavigation.isLaunching`) that the core does not know yet: the 202
    /// answer opened its screen before the sessions frame brought its row.
    case launching(String)
    /// A terminal of project `project` (its normalized directory); `nil` id while a new terminal still opens.
    case terminal(String?, project: String?)
  }

  /// The row that stands for the target in the list's rows.
  public enum Pick: Sendable, Equatable {
    /// The rows may still change for this route: wait for the next layout.
    case wait
    /// No row stands for it: nothing to scroll to.
    case none
    /// The row by item index.
    case row(Int)
  }

  /// The reveal a route change from `old` to `new` leaves, or `nil`: only a new session or terminal screen that the
  /// list itself did not pick (``RouteCause/listPick``).
  public static func pending(
    from old: RarogNavigation.Detail?, to new: RarogNavigation.Detail?, cause: RouteCause?, listShown: Bool
  ) -> Pending? {
    guard let new, new != old, cause != .listPick else { return nil }
    switch new {
    case .session, .terminal, .openingTerminal: return Pending(listShown: listShown)
    case .project, .inbox: return nil
    }
  }

  /// The row of the list that stands for `target`.
  ///
  /// A session: its own row. The tree keeps the selected session standing in a collapsed card, under a filter segment
  /// and in the Active only mode (`AppState.projectTree`), but only once the core mirrors the list selection
  /// (`mirrored`, one view update after the route), so until then a missing row waits. A session still missing after
  /// that (one the list does not know yet) falls back to its project's header; nothing expands and no filter changes.
  ///
  /// A session this device just started: its row, waiting for it while the launch lasts; once the grace of the launch
  /// ends the target is a plain session again (``RarogNavigation/listRevealTarget(_:now:)``).
  ///
  /// A terminal: its own row where its card's terminals stand unfolded, else its card's terminals row, else (a
  /// collapsed card, a filter segment) its card's header. The terminal list does not wait: a terminal it does not know
  /// yet (a fresh New Terminal) takes the row of its project.
  public static func row(for target: Target, in rows: [ProjectTreeID], mirrored: Bool) -> Pick {
    func pick(_ ids: [ProjectTreeID?]) -> Pick {
      for case let id? in ids {
        if let index = rows.firstIndex(of: id) { return .row(index) }
      }
      return .none
    }
    switch target {
    case let .session(id, project):
      if let index = rows.firstIndex(of: .session(id)) { return .row(index) }
      guard mirrored else { return .wait }
      return pick([project.map(ProjectTreeID.project)])
    case let .launching(id):
      return rows.firstIndex(of: .session(id)).map(Pick.row) ?? .wait
    case let .terminal(id, project):
      return pick([id.map(ProjectTreeID.terminal), project.map(ProjectTreeID.terminals),
                   project.map(ProjectTreeID.project)])
    }
  }

  /// The bands the jump pills cover at the edges of the visible part. The pills float over the list without changing
  /// its insets, so a row under a drawn pill is not whole on screen. A side counts only while its pill is drawn: it
  /// has a result and the pills fit (``ListJumpPill/fits(_:pillHeights:visibleHeight:)``); its band is the height the
  /// pill count works with (``ListJumpPill/PillHeights``).
  public struct PillBands: Sendable, Equatable {
    public var top: CGFloat
    public var bottom: CGFloat

    public init(top: CGFloat = 0, bottom: CGFloat = 0) {
      self.top = top
      self.bottom = bottom
    }

    public init(_ pills: ListJumpPill.Result, fits: Bool, heights: ListJumpPill.PillHeights) {
      self.init(
        top: fits && pills.above != nil ? heights.above : 0, bottom: fits && pills.below != nil ? heights.below : 0)
    }
  }

  /// The offset that brings the row into view, or `nil` when it already stands whole in the visible part (under the
  /// bar and a top jump pill, above the footer card and a bottom jump pill): such a row never moves the list.
  /// Otherwise the row is centered between them (``centered(_:in:pills:)``).
  public static func offset(
    _ span: ListReturnScroll.Span, in viewport: ListReturnScroll.Viewport, pills: PillBands = .init()
  ) -> CGFloat? {
    let whole = TreeListAnchorMath.wholeOnScreen(
      minY: span.minY, maxY: span.maxY, offset: viewport.offset, boundsHeight: viewport.boundsHeight,
      insetTop: viewport.insetTop + pills.top, insetBottom: viewport.insetBottom + pills.bottom)
    return whole ? nil : centered(span, in: viewport, pills: pills)
  }

  /// The offset that centers the row in the part the pills leave uncovered, as on a return
  /// (``ListReturnScroll/centered(_:in:)``), held within the content by the list's own insets: a pill's band is no
  /// room to scroll into.
  public static func centered(
    _ span: ListReturnScroll.Span, in viewport: ListReturnScroll.Viewport, pills: PillBands
  ) -> CGFloat {
    var uncovered = viewport
    uncovered.insetTop += pills.top
    uncovered.insetBottom += pills.bottom
    return TreeListAnchorMath.clamp(
      ListReturnScroll.centered(span, in: uncovered), contentHeight: viewport.contentHeight,
      boundsHeight: viewport.boundsHeight, insetTop: viewport.insetTop, insetBottom: viewport.insetBottom)
  }

  /// The scroll animates where the human watches the list: it stood on screen at the change and still does, and
  /// Reduce Motion is off. Anywhere else the offset is set at once, out of sight.
  public static func animates(_ pending: Pending?, listOnScreen: Bool, reduceMotion: Bool) -> Bool {
    pending?.listShown == true && listOnScreen && !reduceMotion
  }
}

public extension RarogNavigation {
  /// The row the list marks for the screen on the route (``ListRevealScroll/Target``); `nil` for a project screen,
  /// the Inbox and no screen. A session this device started less than ``launchGrace`` ago that the core does not know
  /// yet is `launching`, so its reveal waits for the sessions frame; the next route change drops that reveal anyway.
  func listRevealTarget(_ state: AppState, now: Date = Date()) -> ListRevealScroll.Target? {
    if let id = listSelection(state) {
      if state.sessions[id] == nil, isLaunching(id, now: now) { return .launching(id) }
      return .session(id, project: state.projectKey(ofSession: id))
    }
    switch detail {
    case let .terminal(id): return .terminal(id, project: terminalCwd(id, state: state).map(ProjectPath.normalized))
    case let .openingTerminal(opening): return .terminal(nil, project: ProjectPath.normalized(opening.cwd))
    case .session, .project, .inbox, nil: return nil
    }
  }

  /// The reveal the list still owes the screen on the route; `nil` with no screen and after it was spent.
  var pendingListReveal: ListRevealScroll.Pending? {
    detail == nil ? nil : listReveal
  }

  /// The list took the reveal (scrolled, or found nothing to scroll): no later layout scrolls for it again.
  func spendListReveal() {
    listReveal = nil
  }

  /// Runs the route write of a row the human picked in the list: that write leaves no reveal. The mark lasts for this
  /// call only, so a write that does not happen (a refused new terminal, the same screen kept) leaves nothing that
  /// would swallow the reveal of the next route change.
  func pickedInList(_ write: () -> Void) {
    routeCause = .listPick
    defer { if routeCause == .listPick { routeCause = nil } }
    write()
  }
}
