import Foundation

// The split view's own writes (`MainSplitView`'s `columns` and `compactColumn` bindings) and when they count. The
// list's stored visibility changes through the owner's actions (the toggle, Cmd+B, the menu, a link) or through the
// split view's visibility write while the app is active and at a regular width. The system flips the size classes for
// the snapshot it takes while the app is in the background, and a fold passes through a compact width while the app is
// active; each collapse writes the list as shown, which stored as the owner's choice would bring a hidden list back. A
// stable compact height (a phone in landscape) is a regular width, so the owner's edge gesture there still counts.
// Where the list is a drawer the split view stands at the screen alone and none of its visibility writes count. The
// collapsed split view keeps the screen on top, so its write to the list column never takes the route. Owner: app
// shell.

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

  /// The collapsed split view wrote its top column; `toList` for its list column. The split view has no Back, so the
  /// write takes nothing, whatever the list's placement; one that would take a route off is traced.
  public func splitWroteCompactColumn(toList: Bool) {
    guard toList, detail != nil else { return }
    changeTrace?(.splitWriteIgnored("compact column list", .routeStays))
  }
}
