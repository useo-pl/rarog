@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

extension MainSplitViewTests {
  /// A cold start at a compact width with no screen open: the first frame the window draws already shows the list
  /// over the whole window. The root view draws the drawer by the navigation's placement, which starts on the column
  /// and learns the window's drawer in the first update (`onChange(initial:)`); learned any later, the first frame
  /// would show the collapsed split view's empty screen without the list.
  func testColdStartAtCompactWidthDrawsTheListInTheFirstFrame() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let store = RarogStore(
      transport: UIKitTransport(), rules: MutationRules(),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), clientBuild: 1)
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try Rig.frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#)
    try Rig.frame(store, #"""
      {"type":"sessions-snapshot","sessions":[{"id":"a","cwd":"/Users/demo/atlas","title":"atlas",
       "label":"session a","state":"idle","seen":true,"stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T09:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}]}
      """#)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.traitOverrides.horizontalSizeClass = .compact
    window.traitOverrides.verticalSizeClass = .regular
    window.rootViewController = UIHostingController(rootView: MainSplitView(
      store: store, navigation: navigation, memory: ConnectionMemory(),
      transcriptLink: TranscriptConnectionMemory(), drafts: ComposerDrafts(), appIsActive: { true }, phone: true
    ).environment(navigation).environment(ToastCenter()))
    defer { window.isHidden = true }

    // Each committed frame: the tree list's frame in the window, `nil` while none stands.
    let probe = CommitProbe { Self.treeList(in: window) }
    window.makeKeyAndVisible()
    for _ in 0..<6 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    probe.stop()

    let first = try XCTUnwrap(probe.samples.first, "a frame was committed")
    let list = try XCTUnwrap(first, "the first frame draws the list")
    XCTAssertEqual(list.minX, 0, accuracy: 0.5, "the list stands from the window's leading edge")
    XCTAssertEqual(list.width, window.bounds.width, accuracy: 0.5, "the list fills the window's width")
    XCTAssertEqual(navigation.listPlacement, .drawer, "the navigation learns the drawer")
  }

  /// The tree list's frame in window coordinates, or `nil` while no list collection stands in the window.
  private static func treeList(in window: UIWindow) -> CGRect? {
    var views: [UIView] = [window]
    while let view = views.popLast() {
      if let list = view as? UICollectionView, list.numberOfSections > 0, list.numberOfItems(inSection: 0) > 0,
         !list.isHidden, list.window != nil {
        return list.convert(list.bounds, to: nil)
      }
      views.append(contentsOf: view.subviews)
    }
    return nil
  }
}
