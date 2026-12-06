import Foundation
import RarogCore
@testable import RarogUI
import Testing

// When the split view's own writes change the list's stored visibility and the route (`Navigation+SplitWrites.swift`):
// only while the app is active, a visibility write only at a regular width, Back in the stack only at a compact one.
// Owner: app shell.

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

  @Test("Back in the stack clears the route only while the app is active and at a compact width")
  func stackBack() {
    let (navigation, _, recorder) = rig(hidden: false)
    navigation.stackWroteColumn(toList: true, at: SplitWriteMoment(appActive: false, compactWidth: true))
    #expect(navigation.detail == .session("s1"), "the background snapshot's collapse is not Back")
    navigation.stackWroteColumn(toList: true, at: Self.owner)
    #expect(navigation.detail == .session("s1"), "a regular width is not the stack")
    navigation.stackWroteColumn(toList: false, at: Self.stackOwner)
    #expect(navigation.detail == .session("s1"), "the session column on top is no Back")
    navigation.stackWroteColumn(toList: true, at: Self.stackOwner)
    #expect(navigation.detail == nil)
    #expect(recorder.changes == [
      .splitWriteIgnored("stack back", .appNotActive),
      .stackBackIgnored,
      .routeEmptied(from: .session("s1"), cause: .stackBack),
    ])
  }
}
