import Foundation

// The split view's own writes (`MainSplitView`'s `columns` and `compactColumn` bindings) and when they count. The
// list's stored visibility and the open route change through the owner's actions (the toggle, Cmd+B, the menu, a
// link) or through the split view's write while the app is active: a visibility write only at a regular width, the
// stack's Back only at a compact one. The system flips the size classes for the snapshot it takes while the app is in
// the background, and a fold passes through a compact width while the app is active; each collapse to the stack
// writes the list as shown, which stored as the owner's choice would bring a hidden list back. A stable compact height
// (a phone in landscape) is a regular width, so the owner's edge gesture there still counts. Where the list is a
// drawer the split view stands at the screen alone and none of its visibility writes count. Owner: app shell.

/// The moment a split view's write arrives: the app's state and the window's width class, read at that moment.
public struct SplitWriteMoment: Sendable, Equatable {
  public var appActive: Bool
  public var compactWidth: Bool

  public init(appActive: Bool, compactWidth: Bool) {
    self.appActive = appActive
    self.compactWidth = compactWidth
  }
}

extension RarogNavigation {
  /// The split view wrote its column visibility (the edge gesture, a collapse or an expansion); `hidesList` for
  /// `.detailOnly`, `name` for the trace. Stored as the owner's choice only with a route on screen, while the app is
  /// active and at a regular width.
  public func splitWroteVisibility(hidesList: Bool, name: String, at moment: SplitWriteMoment) {
    // The drawer holds the split view at the screen alone and draws the list itself: the split view's own write
    // changes neither the drawer nor the column's stored choice.
    if listPlacement == .drawer, !moment.compactWidth {
      if !hidesList { changeTrace?(.splitWriteIgnored("split visibility \(name)", .drawer)) }
      return
    }
    if canToggleList, moment.appActive, !moment.compactWidth {
      setListCollapsed(hidesList, cause: .splitVisibility(name))
      return
    }
    if !canToggleList {
      // With no route the list stands, so only a write other than "all" is news.
      if name != "all" { changeTrace?(.splitVisibilityIgnored(name)) }
    } else if hidesList != listHidden {
      // Only a write that disagrees with the list on screen is news.
      let reason: SplitWriteIgnore = moment.appActive ? .compactWidth : .appNotActive
      changeTrace?(.splitWriteIgnored("split visibility \(name)", reason))
    }
  }

  /// The collapsed stack wrote its top column; `toList` for the list. Back to the list takes the route off the right
  /// column only while the app is active and at a compact width.
  public func stackWroteColumn(toList: Bool, at moment: SplitWriteMoment) {
    guard toList, compactShowsDetail else { return }
    if !moment.appActive {
      changeTrace?(.splitWriteIgnored("stack back", .appNotActive))
    } else if !moment.compactWidth {
      changeTrace?(.stackBackIgnored)
    } else {
      compactReturnedToList()
    }
  }
}
