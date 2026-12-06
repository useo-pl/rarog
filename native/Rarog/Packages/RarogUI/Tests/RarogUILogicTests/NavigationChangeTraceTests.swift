import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The navigation's change lines in `client.log`: which writer emptied the right column or wrote the list's visibility.
// Owner: app shell.

@Suite("navigation change trace")
struct NavigationChangeTraceTests {
  @Test("a line names the change, its cause, the size classes and the app state, with a short session id only")
  func lines() {
    func line(_ change: NavigationChange) -> String {
      DiagnosticsTrace.navigation(change, horizontal: .regular, vertical: .compact, app: "inactive")
    }
    #expect(line(.routeEmptied(from: .session("herdr-8b1746"), cause: .stackBack))
      == "navigation: route session …8b1746 → none (stack back); h=regular v=compact, app inactive")
    #expect(line(.routeEmptied(from: .project("/srv/atlas/secret"), cause: .unnamed))
      == "navigation: route project → none (unnamed); h=regular v=compact, app inactive")
    #expect(line(.listCollapsed(false, cause: .splitVisibility("all")))
      == "navigation: list shown (split visibility all); h=regular v=compact, app inactive")
    #expect(line(.listCollapsed(true, cause: .toggle))
      == "navigation: list hidden (toggle); h=regular v=compact, app inactive")
    #expect(line(.splitVisibilityIgnored("automatic"))
      == "navigation: split visibility automatic ignored, no route; h=regular v=compact, app inactive")
    #expect(line(.stackBackIgnored)
      == "navigation: stack back ignored at a regular width; h=regular v=compact, app inactive")
    #expect(line(.splitWriteIgnored("split visibility all", .compactWidth))
      == "navigation: split visibility all ignored at a compact width; h=regular v=compact, app inactive")
    #expect(line(.splitWriteIgnored("stack back", .appNotActive))
      == "navigation: stack back ignored, app not active; h=regular v=compact, app inactive")
    #expect(line(.sizeClasses) == "navigation: size classes changed; h=regular v=compact, app inactive")
  }

  @MainActor
  @Test("each writer that empties the right column names itself; a session switch writes nothing")
  func routeCauses() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var changes: [NavigationChange] = []
    navigation.changeTrace = { changes.append($0) }

    navigation.selectSession("s1")
    navigation.selectSession("s2")
    #expect(changes.isEmpty, "opening and switching sessions is not traced")

    navigation.compactReturnedToList()
    navigation.selectSession("s2")
    navigation.selectSession(nil)
    navigation.selectSession("s2")
    navigation.leaveUnknownRoute()
    navigation.selectSession("s2")
    navigation.detail = nil
    #expect(changes == [
      .routeEmptied(from: .session("s2"), cause: .stackBack),
      .routeEmptied(from: .session("s2"), cause: .listDeselect),
      .routeEmptied(from: .session("s2"), cause: .unknownRoute),
      .routeEmptied(from: .session("s2"), cause: .unnamed),
    ])
  }

  @MainActor
  @Test("a cause named for a write that changed nothing does not stick to the next write")
  func causeDoesNotLeak() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var changes: [NavigationChange] = []
    navigation.changeTrace = { changes.append($0) }
    navigation.compactReturnedToList()
    navigation.selectSession("s1")
    navigation.detail = nil
    #expect(changes == [.routeEmptied(from: .session("s1"), cause: .unnamed)])
  }

  @MainActor
  @Test("list visibility writes name their cause; a write that changes nothing is not traced")
  func listCauses() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var changes: [NavigationChange] = []
    navigation.changeTrace = { changes.append($0) }
    navigation.selectSession("s1")

    navigation.toggleList()
    navigation.setListCollapsed(true, cause: .splitVisibility("detail only"))
    navigation.setListCollapsed(false, cause: .splitVisibility("all"))
    navigation.toggleList()
    navigation.openList()
    #expect(changes == [
      .listCollapsed(true, cause: .toggle),
      .listCollapsed(false, cause: .splitVisibility("all")),
      .listCollapsed(true, cause: .toggle),
      .listCollapsed(false, cause: .link),
      .routeEmptied(from: .session("s1"), cause: .link),
    ])
  }
}
