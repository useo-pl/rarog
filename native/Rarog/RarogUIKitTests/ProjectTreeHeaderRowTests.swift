import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The project card header as drawn: the folded line of state dots stays inside the header at the width an iPad
/// column gives it, and the header circles take the control fill of the list's ground and light up while the
/// project's pop-up terminal stands open. Owner: list and projects.
@MainActor
final class ProjectTreeHeaderRowTests: XCTestCase {
  /// Width of the header content in a 312 pt iPad column: the list's leading and trailing content margins and the
  /// header cell's trailing inset come off the column.
  static let headerWidth: CGFloat = 312 - SessionListMetrics.listLeadingMargin - SessionListMetrics.listTrailingMargin
    - SessionListMetrics.rowSideInset

  /// Six one-digit groups need more room than the header leaves beside three circles, and with Differentiate Without
  /// Color their words need far more. The line gives way, not the header: folded and unfolded (the line keeps its
  /// room at opacity 0), the header fits the column width, stays as high as with one group, and its circles stand
  /// exactly where they stand beside a single group (the trailing strip has the same pixels).
  func testFoldedDotsLineNeverWidensTheHeader() throws {
    let width = Self.headerWidth
    let six = ["error", "waiting-permission", "unread", "running", "quiet", "merged"]
    XCTAssertEqual(Self.header(six, collapsed: true).dots.count, 6, "fixture: six groups")
    for words in [false, true] {
      for collapsed in [true, false] {
        let name = "\(collapsed ? "folded" : "unfolded")\(words ? ", words" : "")"
        let wide = Self.header(six, collapsed: collapsed)
        let one = Self.header(["error"], collapsed: collapsed)
        let size = Self.size(wide, words: words, width: width)
        XCTAssertLessThanOrEqual(size.width, width + 0.5, "\(name): the header fits the column (\(size))")
        XCTAssertEqual(size.height, Self.size(one, words: words, width: width).height, accuracy: 0.5,
                       "\(name): the header keeps its height")
        let strip = CGRect(
          x: width - ControlMetrics.Icon.projectHeader * 3 - ProjectCardHeaderMetrics.buttonGap * 2 - 2, y: 0,
          width: ControlMetrics.Icon.projectHeader * 3 + ProjectCardHeaderMetrics.buttonGap * 2 + 2, height: 80)
        XCTAssertEqual(try Self.pixels(wide, words: words, width: width, rect: strip),
                       try Self.pixels(one, words: words, width: width, rect: strip),
                       "\(name): the circles keep their frames")
      }
    }
  }

  /// On the phone the list stands alone on its own ground, so the header circles take the phone list's control fill
  /// (`ControlGround.phoneList`, the same as the filter bar and Inbox above them), not the box's. The column's fill
  /// differs from the phone list's by about one level, too little to tell apart in pixels.
  func testPhoneHeaderCirclesTakeThePhoneListFill() throws {
    let h = try Self.harness(phone: true)
    defer { h.close() }
    let traits = h.window.traitCollection
    let phone = ControlGround.phoneList.rest, box = ControlGround.box.rest
    XCTAssertGreaterThan(RenderedPixels.distance(Self.rgb(phone, traits), Self.rgb(box, traits)), 2,
                         "the two fills tell apart")
    let item = try XCTUnwrap(h.index(.project(TreeAnchorFixture.cwd("p1"))))
    let counts = try Self.count(h.list, item: item, colors: [phone, box])
    XCTAssertGreaterThan(counts[0], 1000, "circles in the phone list fill: \(counts)")
    XCTAssertLessThan(counts[1], Self.stray, "no circle in the box fill: \(counts)")
  }

  /// The pop-up terminal circle of a project is on (`ctlOn`) while that project's pop-up window stands open, and off
  /// again once it closes; another project's circle stays off.
  func testTerminalCircleLightsWhileThePopupStandsOpen() throws {
    let h = try Self.harness(phone: true)
    defer { h.close() }
    let p1 = TreeAnchorFixture.cwd("p1")
    let item = try XCTUnwrap(h.index(.project(p1)))
    let other = try XCTUnwrap(h.index(.project(TreeAnchorFixture.cwd("p2"))))
    let on = ControlGround.column.selected
    func lit(_ item: Int) throws -> Int { try Self.count(h.list, item: item, colors: [on])[0] }
    XCTAssertLessThan(try lit(item), Self.stray, "closed: the circle is off")
    h.navigation.togglePopup(.popup, in: p1, state: h.store.state)
    ProjectTreeListTests.spin()
    XCTAssertEqual(h.navigation.popup, TerminalPopupRequest(cwd: p1, role: .popup), "the window stands open")
    XCTAssertGreaterThan(try lit(item), 1000, "open: the circle is on")
    XCTAssertLessThan(try lit(other), Self.stray, "another project's circle stays off")
    h.navigation.togglePopup(.popup, in: p1, state: h.store.state)
    ProjectTreeListTests.spin()
    XCTAssertLessThan(try lit(item), Self.stray, "closed again: the circle is off")
  }

  // MARK: - Helpers

  /// Pixels of a fill's colour that turn up without a circle of that fill: anti-aliased edges of other inks land on
  /// it by chance (a circle has over 2000 at 2x).
  static let stray = 200

  /// A header of project `willow` whose sessions stand one per group named in `groups`.
  static func header(_ groups: [String], collapsed: Bool) -> ProjectTreeHeaderModel {
    let sessions = groups.enumerated().map { index, group in
      let state: String, extra: String
      switch group {
      case "error": (state, extra) = ("error", #","seen":true"#)
      case "waiting-permission": (state, extra) = ("waiting-permission", "")
      case "unread": (state, extra) = ("waiting-input", "")
      case "running": (state, extra) = ("running", "")
      case "merged":
        (state, extra) = ("waiting-input", #","seen":true,"coordination":{"role":"thread","name":"Fix","#
          + #""coordinatorId":"C","merge":{"state":"merged","commits":3,"files":6,"#
          + #""since":"2026-10-06T10:00:00.000Z"}}"#)
      default: (state, extra) = ("waiting-input", #","seen":true"#)
      }
      let json = #"""
        {"id":"s\#(index)","cwd":"/Users/demo/willow","title":"willow","label":"sesja \#(index)","branch":"main",
         "state":"\#(state)","stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T09:0\#(index):00.000Z",
         "lastActivityAt":"2026-10-06T10:00:00.000Z"\#(extra)}
        """#
      // swiftlint:disable:next force_try
      return try! JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
    }
    let row = ProjectRowModel(
      cwd: "/Users/demo/willow", name: "willow", agents: sessions.count, tone: .waiting, branch: "main", ahead: nil,
      behind: nil, path: nil, open: false, jumpTarget: false)
    return ProjectTreeHeaderModel(
      row: row, collapsed: collapsed, shown: 0, aggregate: ProjectCardAggregate(sessions))
  }

  /// The header with all three circles (terminal, Recent Sessions, note).
  static func view(_ header: ProjectTreeHeaderModel, words: Bool) -> some View {
    ProjectTreeHeaderRow(
      header: header, note: NoteTabModel(cwd: header.row.cwd, readable: false, unsaved: false),
      openRecent: {}, openTerminal: {}
    ) {}
      .environment(\._accessibilityDifferentiateWithoutColor, words)
  }

  /// The size the header takes when offered `width`.
  static func size(_ header: ProjectTreeHeaderModel, words: Bool, width: CGFloat) -> CGSize {
    UIHostingController(rootView: view(header, words: words))
      .sizeThatFits(in: CGSize(width: width, height: 1000))
  }

  /// The pixels of `rect` (points) of the header drawn in a window `width` wide.
  static func pixels(_ header: ProjectTreeHeaderModel, words: Bool, width: CGFloat, rect: CGRect) throws -> Data {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 80))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: view(header, words: words).frame(width: width))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(bounds: rect, format: format).image { window.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.pngData(), "PNG")
  }

  /// The phone list (stacked, without detail) of a server with the terminal on, so every header has its terminal
  /// circle.
  static func harness(phone: Bool) throws -> TreeAnchorHarness {
    try TreeAnchorHarness(selected: nil, phone: phone) { store, _ in
      let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true}"#
      // swiftlint:disable:next force_try
      store.dispatch(.versionProbed(try! JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    }
  }

  /// How many pixels of the cell `item` have each colour of `colors` (±2 per channel): opaque fills only, so the
  /// cell's own transparent ground does not matter.
  static func count(_ list: UICollectionView, item: Int, colors: [UIColor]) throws -> [Int] {
    let cell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: item, section: 0)), "cell \(item)")
    let format = UIGraphicsImageRendererFormat(for: cell.traitCollection)
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(bounds: cell.bounds, format: format)
      .image { cell.layer.render(in: $0.cgContext) }
    let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: format.scale) }, "bitmap")
    let targets = colors.map { rgb($0, cell.traitCollection) }
    var counts = [Int](repeating: 0, count: targets.count)
    for y in 0..<pixels.height {
      for x in 0..<pixels.width {
        let pixel = pixels.pixel(x, y)
        for (index, target) in targets.enumerated() where RenderedPixels.distance(pixel, target) <= 2 {
          counts[index] += 1
        }
      }
    }
    return counts
  }

  static func rgb(_ color: UIColor, _ traits: UITraitCollection) -> UInt32 {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
    return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
  }
}
