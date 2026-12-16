import Foundation
import RarogCore
@testable import RarogUI
import Testing

// When the split view's own writes change the list's stored visibility (`Navigation+SplitWrites.swift`): only while
// the app is active and at a regular width; the collapsed split view's write to its list column never takes the
// route. Owner: app shell.

@MainActor
@Suite("split view writes")
struct NavigationSplitWritesTests {
  private static let owner = SplitWriteMoment(appActive: true, compactWidth: false)
  private static let stackOwner = SplitWriteMoment(appActive: true, compactWidth: true)

  private func rig(hidden: Bool) -> (RarogNavigation, MemoryPreferences, Recorder) {
    let prefs = MemoryPreferences()
    prefs.set(hidden, forKey: NavigationPreferences.listCollapsed)
    let navigation = RarogNavigation(prefs: prefs)
    navigation.selectSession("s1")
    let recorder = Recorder()
    navigation.changeTrace = { recorder.changes.append($0) }
    return (navigation, prefs, recorder)
  }

  @MainActor
  final class Recorder {
    var changes: [NavigationChange] = []
  }

  @Test("at a regular width while the app is active the split view's write is the owner's choice, both ways")
  func ownerWrite() {
    let (navigation, prefs, recorder) = rig(hidden: false)
    navigation.splitWroteVisibility(hidesList: true, name: "detail only", at: Self.owner)
    #expect(navigation.listCollapsed)
    #expect(prefs.bool(forKey: NavigationPreferences.listCollapsed))
    navigation.splitWroteVisibility(hidesList: false, name: "all", at: Self.owner)
    #expect(!navigation.listCollapsed)
    #expect(recorder.changes == [
      .listCollapsed(true, cause: .splitVisibility("detail only")),
      .listCollapsed(false, cause: .splitVisibility("all")),
    ])
  }

  @Test(
    "a write while the app is not active or at a compact width keeps a hidden list, and says why",
    arguments: [
      (SplitWriteMoment(appActive: false, compactWidth: true), SplitWriteIgnore.appNotActive),
      (SplitWriteMoment(appActive: false, compactWidth: false), .appNotActive),
      (SplitWriteMoment(appActive: true, compactWidth: true), .compactWidth),
    ])
  func notTheOwner(moment: SplitWriteMoment, reason: SplitWriteIgnore) {
    let (navigation, prefs, recorder) = rig(hidden: true)
    navigation.splitWroteVisibility(hidesList: false, name: "all", at: moment)
    #expect(navigation.listCollapsed)
    #expect(prefs.bool(forKey: NavigationPreferences.listCollapsed))
    #expect(navigation.detail == .session("s1"))
    #expect(recorder.changes == [.splitWriteIgnored("split visibility all", reason)])
  }

  @Test("an ignored write that agrees with the list on screen is not traced")
  func agreeingWriteIsSilent() {
    let (navigation, _, recorder) = rig(hidden: true)
    navigation.splitWroteVisibility(hidesList: true, name: "detail only", at: Self.stackOwner)
    #expect(recorder.changes.isEmpty)
  }

  @Test("with no route the write is not stored; any write other than all is news")
  func noRoute() {
    let (navigation, _, recorder) = rig(hidden: false)
    navigation.selectSession(nil)
    recorder.changes = []
    navigation.splitWroteVisibility(hidesList: false, name: "all", at: Self.owner)
    navigation.splitWroteVisibility(hidesList: true, name: "detail only", at: Self.owner)
    navigation.splitWroteVisibility(hidesList: false, name: "automatic", at: Self.owner)
    #expect(!navigation.listCollapsed)
    #expect(recorder.changes == [.splitVisibilityIgnored("detail only"), .splitVisibilityIgnored("automatic")])
  }

  // Catches: a write of the collapsed split view to its list column (a pop the app did not ask for) taking the session
  // off screen: the list is the drawer over the screen, so the empty list column would stand alone, also in the update
  // before the navigation learns that the window gives the list a drawer.
  @Test("the collapsed split view's write to its list column keeps the route", arguments: [false, true])
  func compactColumnWriteKeepsRoute(drawer: Bool) {
    let (navigation, _, recorder) = rig(hidden: false)
    if drawer { navigation.noteListPlacement(.drawer) }
    navigation.splitWroteCompactColumn(toList: false)
    navigation.splitWroteCompactColumn(toList: true)
    #expect(navigation.detail == .session("s1"))
    #expect(recorder.changes == [.splitWriteIgnored("compact column list", .routeStays)])
  }
}
