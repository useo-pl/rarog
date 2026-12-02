import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The project tab bar on a compact width (a phone column), rendered in a window: one row that scrolls sideways, with
/// every terminal as a tab, readable labels, the current tab brought into view and "+" at the row's end. The test
/// process gets no accessibility elements from inside a SwiftUI scroll view, so these tests read the current tab from
/// the pixels (its plate, which spans the tab and its "×") and the row from its scroll view; that VoiceOver reaches
/// the tabs inside the row is checked by `PhoneTabsUITests` on the iPhone.
@MainActor
extension ProjectTabBarTests {
  /// Four terminals on a phone column: at the start the first tab's target is on the back button's line and the row
  /// runs past the bar, "+" out of sight. Each terminal made current in turn stands one tab further along the row, so
  /// every terminal has a tab of its own (a terminals chip would put each in the same place), and each comes into
  /// view. Scrolled to its end, the row shows "+" inside the bar.
  func testPhoneRowKeepsEveryTerminalAndScrollsToPlus() throws {
    for width: CGFloat in [402, 430] {
      let bar = try PhoneTabBar(title: nil, width: width)
      defer { bar.close() }
      let label = "\(width) pt"
      let scroll = try bar.scrollView()
      XCTAssertEqual(scroll.contentOffset.x, 0, accuracy: 0.5, "\(label): the row stands at its start")
      XCTAssertEqual(
        try bar.plate().minX, HeaderMetrics.phoneBarSideInset(columnWidth: width), accuracy: 1,
        "\(label): at the start the first tab's target in line with the back button")
      XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width, "\(label): the row runs past the bar")
      XCTAssertGreaterThan(try bar.addFrame().minX, width, "\(label): “+” out of sight at the start")

      var previous: CGFloat?
      for slot in 1...4 {
        bar.select(.terminal("00000000000000a\(slot)"))
        let plate = try bar.plate()
        let along = plate.minX + scroll.contentOffset.x
        print("tab bar phone \(width) pt on terminal \(slot): offset \(scroll.contentOffset.x), "
          + "plate \(plate.minX)…\(plate.maxX), at \(along) in the row")
        if let previous {
          XCTAssertGreaterThanOrEqual(
            along - previous, HeaderMetrics.tabTarget + 8 - 1, "\(label): terminal \(slot) has a tab of its own")
        }
        previous = along
        bar.assertInView(plate, "\(label), terminal \(slot)")
      }

      scroll.setContentOffset(CGPoint(x: scroll.contentSize.width - scroll.bounds.width, y: 0), animated: false)
      ProjectTreeListTests.spin()
      let add = try bar.addFrame()
      print("tab bar phone \(width) pt at the row's end: “+” \(add.minX)…\(add.maxX)")
      XCTAssertGreaterThanOrEqual(add.minX, 0, "\(label): “+” inside the bar at the row's end")
      XCTAssertLessThanOrEqual(add.maxX, width + 0.5, "\(label): “+” inside the bar at the row's end")
    }
  }

  /// The current session's label on a phone column: each character up to the limit widens the tab by one character
  /// (the label stands whole), and a longer label keeps the width of the limit (its head and the ellipsis,
  /// `ProjectTabBarScrollTests`), never a bare ellipsis.
  func testPhoneTabLabelStandsWholeUpToItsLimit() throws {
    let limit = TabBarTerminals.scrollingLabelLimit
    let text = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJ"
    func width(_ count: Int) throws -> CGFloat {
      let bar = try PhoneTabBar(title: String(text.prefix(count)), width: 402)
      defer { bar.close() }
      return try bar.plate().width
    }
    let below = try width(limit - 2)
    let short = try width(limit - 1)
    let whole = try width(limit)
    let long = try width(40)
    print("tab bar phone label widths: \(limit - 2): \(below), \(limit - 1): \(short), \(limit): \(whole), 40: \(long)")
    XCTAssertGreaterThan(short - below, 3, "one character more widens the tab")
    XCTAssertEqual(whole - short, short - below, accuracy: 1, "the label of \(limit) characters stands whole")
    XCTAssertEqual(long, whole, accuracy: 1, "a longer label keeps the width of \(limit) characters")
  }

  /// On a phone column, the first terminal (in view at the start) made current does not scroll the row; the last one
  /// (out of sight) scrolls it until that tab with its "×" stands clear of the faded edges; the kept session made
  /// current again scrolls back to the start.
  func testPhoneRowBringsTheCurrentTabIntoView() throws {
    for width: CGFloat in [402, 430] {
      let bar = try PhoneTabBar(title: "Architecture review", width: width)
      defer { bar.close() }
      let label = "\(width) pt"
      let scroll = try bar.scrollView()

      bar.select(.terminal("00000000000000a1"))
      XCTAssertEqual(scroll.contentOffset.x, 0, accuracy: 0.5, "\(label): a terminal in view: no scroll")

      bar.select(.terminal("00000000000000a4"))
      let plate = try bar.plate()
      print("tab bar phone \(width) pt on the last terminal: offset \(scroll.contentOffset.x), "
        + "plate \(plate.minX)…\(plate.maxX)")
      XCTAssertGreaterThan(scroll.contentOffset.x, 0, "\(label): the row scrolled")
      bar.assertInView(plate, "\(label), the last terminal")

      bar.select(.session("s1"))
      XCTAssertEqual(scroll.contentOffset.x, 0, accuracy: 0.5, "\(label): back on the first tab: the row's start")
      if width == 402 { try InboxScreenTests.snapshot(bar.window, "tab-bar-phone-402") }
    }
  }

  /// A bar that narrows with the same current tab (a window resized, a rotation) brings that tab back into view: the
  /// tab already revealed at the old width would otherwise stay past the new edge with its "×".
  func testPhoneRowNarrowedKeepsTheCurrentTabInView() throws {
    let narrow: CGFloat = 320
    let bar = try PhoneTabBar(title: "Architecture review", width: 430)
    defer { bar.close() }
    let scroll = try bar.scrollView()
    var picked: ProjectTabBarTests.AxisFrame.Run?
    for id in ["00000000000000a1", "00000000000000a2", "00000000000000a3", "00000000000000a4"] {
      bar.select(.terminal(id))
      let plate = try bar.plate()
      // A tab in view at the row's start that a narrower bar would cut at its faded edge.
      if scroll.contentOffset.x < 0.5, plate.maxX > narrow - TabTokens.edgeFade {
        picked = plate
        break
      }
    }
    _ = try XCTUnwrap(picked, "a terminal in view at 430 pt that stands past the edge of a \(narrow) pt bar")

    bar.window.frame.size.width = narrow
    bar.window.layoutIfNeeded()
    ProjectTreeListTests.spin()
    for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    bar.assertInView(try bar.plate(), "narrowed to \(narrow) pt")
  }
}

/// The tab bar of the session `s1` (`ProjectTabBarTests.store`: a sibling and four terminals) on a compact column
/// `width` wide, the session's tab kept when a terminal becomes current.
@MainActor
final class PhoneTabBar {
  let window: UIWindow
  private let store: RarogStore
  private let navigation: RarogNavigation

  init(title: String?, width: CGFloat) throws {
    InboxScreenTests.enableAccessibility()
    store = try ProjectTabBarTests.store(title: title)
    navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    navigation.noteVisit(store.state)
    window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 300))
    window.overrideUserInterfaceStyle = .dark
    // The bar at the window's top, as under the navigation bar: a phone's top safe area would push it down.
    let host = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: nil, terminal: TerminalChrome()))
      .environment(navigation)
      .environment(\.horizontalSizeClass, .compact))
    host.safeAreaRegions = []
    window.rootViewController = host
    window.makeKeyAndVisible()
    ProjectTreeListTests.spin()
    for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
  }

  /// Makes `tab` current, as a tap on its tab does, and waits past the row's scroll.
  func select(_ tab: ProjectTabRef) {
    XCTAssertTrue(navigation.openTab(tab, state: store.state), "\(tab) opens")
    ProjectTreeListTests.spin()
  }

  /// The scroll view behind the bar's row.
  func scrollView() throws -> UIScrollView {
    try Self.scrollView(in: window)
  }

  /// The current tab's plate as drawn on the label's axis, in window points: the tab and its "×".
  func plate() throws -> ProjectTabBarTests.AxisFrame.Run {
    try Self.plate(in: window)
  }

  /// The scroll view behind the row of the compact bar in `window`.
  static func scrollView(in window: UIWindow) throws -> UIScrollView {
    try XCTUnwrap(
      ProjectTreeListTests.views(UIScrollView.self, in: window).first { $0.bounds.height < 100 },
      "the bar's scrolling row")
  }

  /// The current tab's plate of the bar in `window`, as drawn on the label's axis, in window points.
  static func plate(in window: UIWindow) throws -> ProjectTabBarTests.AxisFrame.Run {
    let bar = try InboxScreenTests.frame("tabs.bar", in: window)
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "the window drawn")
    let axis = bar.minY + HeaderMetrics.tabTarget / 2 + HeaderMetrics.tabLabelDrop
    return try XCTUnwrap(ProjectTabBarTests.axisFrame(pixels, y: axis).plate, "the current tab's plate")
  }

  /// "+" in window points: the menu's UIKit button inside the row.
  func addFrame() throws -> CGRect {
    let button = try XCTUnwrap(
      ProjectTreeListTests.views(UIView.self, in: scrollView()).first {
        String(describing: type(of: $0)).hasPrefix("UIKitButtonHost")
      }, "the “+” menu's button")
    return button.convert(button.bounds, to: window)
  }

  /// The plate `plate` stands inside the bar, clear of an edge that fades (the row goes on past it).
  func assertInView(_ plate: ProjectTabBarTests.AxisFrame.Run, _ label: String) {
    guard let scroll = try? scrollView() else { return XCTFail("\(label): the bar's scrolling row") }
    let width = window.bounds.width
    let end = scroll.contentSize.width - scroll.bounds.width
    let leading = scroll.contentOffset.x > 0.5 ? TabTokens.edgeFade : 0
    let trailing = scroll.contentOffset.x < end - 0.5 ? TabTokens.edgeFade : 0
    XCTAssertGreaterThanOrEqual(plate.minX, leading - 1, "\(label): the tab clear of the leading edge")
    XCTAssertLessThanOrEqual(plate.maxX, width - trailing + 1, "\(label): the tab and its “×” clear of the trailing one")
  }

  func close() {
    window.isHidden = true
  }
}
