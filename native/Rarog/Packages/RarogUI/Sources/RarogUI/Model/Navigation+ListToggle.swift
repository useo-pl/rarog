import Foundation
import RarogCore

// Hiding and showing the list beside the open screen (the header's toggle, Cmd+B, the menu command). Where the list
// stands and the drawer's state live in `Navigation+ListPlacement.swift`. Owner: app shell.

extension RarogNavigation {
  /// Na ekranie listy (bez szczegółu) skrót nic nie robi: zwinięta lista obok zaproszenia
  /// „Wybierz sesję z listy obok." byłaby pułapką.
  public var canToggleList: Bool { detail != nil }

  /// No list beside or over the open screen: the column collapsed (Cmd+B) or the drawer closed. With no screen open
  /// the list always stands.
  public var listHidden: Bool {
    guard detail != nil else { return false }
    return listPlacement == .drawer ? !drawerOpen : listCollapsed
  }

  public func setListCollapsed(_ collapsed: Bool, cause: ListCause = .unnamed) {
    guard collapsed != listCollapsed else { return }
    listCollapsed = collapsed
    prefs.set(collapsed, forKey: NavigationPreferences.listCollapsed)
    changeTrace?(.listCollapsed(collapsed, cause: cause))
  }

  /// The header's toggle, Cmd+B and the menu command: the column hides or shows (stored), the drawer opens or closes.
  /// A drawer on its way open from a lift counts as open (``listDrawerCoversScreen``), so the toggle ends that opening.
  public func toggleList() {
    guard canToggleList else { return }
    if listPlacement == .drawer {
      setDrawerOpen(!listDrawerCoversScreen, cause: .toggle)
    } else {
      setListCollapsed(!listCollapsed, cause: .toggle)
    }
  }
}
