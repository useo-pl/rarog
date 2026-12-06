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

  /// The header keeps its three circles whatever the server offers: with the terminal off the terminal circle still
  /// stands (its tap says why), so a header has as many pixels of the circle fill as with the terminal on.
  func testHeaderKeepsThreeCirclesWithTheTerminalOff() throws {
    func fill(terminal: Bool) throws -> Int {
      let h = try terminal ? Self.harness(phone: true) : TreeAnchorHarness(selected: nil, phone: true)
      defer { h.close() }
      XCTAssertEqual(h.store.state.terminalFeature == .on, terminal, "fixture: terminal \(terminal ? "on" : "off")")
      let item = try XCTUnwrap(h.index(.project(TreeAnchorFixture.cwd("p1"))))
      return try Self.count(h.list, item: item, colors: [ControlGround.phoneList.rest])[0]
    }
    let on = try fill(terminal: true), off = try fill(terminal: false)
    XCTAssertGreaterThan(on, 2000, "three circles with the terminal on: \(on)")
    XCTAssertEqual(Double(off), Double(on), accuracy: Double(Self.stray), "the same circles with the terminal off")
  }

  /// The pop-up terminal circle has no on state: while the project's pop-up window stands open the circle keeps the
  /// look of "+" and "⋯", without the selected fill.
  func testTerminalCircleStaysUnlitWhileThePopupStandsOpen() throws {
    let h = try Self.harness(phone: true)
    defer { h.close() }
    let p1 = TreeAnchorFixture.cwd("p1")
    let item = try XCTUnwrap(h.index(.project(p1)))
    let on = ControlGround.column.selected
    func lit(_ item: Int) throws -> Int { try Self.count(h.list, item: item, colors: [on])[0] }
    h.navigation.togglePopup(.popup, in: p1, state: h.store.state)
    ProjectTreeListTests.spin()
    XCTAssertEqual(h.navigation.popup, TerminalPopupRequest(cwd: p1, role: .popup), "the window stands open")
    XCTAssertLessThan(try lit(item), Self.stray, "open: the circle stays off")
  }

  /// A card without a branch (a project outside a repository) keeps the two lines of any card: a placeholder stands
  /// where the branch would, so the header is as high as a card with a branch, the name stands at the same place and
  /// the chevron, centred on the header, stays on the middle of the two lines. Unfolded with agents (the dots line
  /// holds its room at opacity 0) and without agents (no chevron, no dots) alike.
  func testHeaderWithoutBranchKeepsItsSecondLine() throws {
    let width = Self.headerWidth
    for groups in [["running"], []] {
      let name = groups.isEmpty ? "without agents" : "unfolded with agents"
      let bare = Self.header(groups, collapsed: false, branch: nil)
      let branched = Self.header(groups, collapsed: false)
      XCTAssertEqual(Self.size(bare, words: false, width: width).height,
                     Self.size(branched, words: false, width: width).height, accuracy: 0.5,
                     "\(name): the header keeps its height")
      let bareInk = try XCTUnwrap(try Self.textInk(bare, width: width), "\(name): ink")
      let branchedInk = try XCTUnwrap(try Self.textInk(branched, width: width), "\(name): ink with a branch")
      XCTAssertEqual(bareInk.minY, branchedInk.minY, accuracy: 0.5,
                     "\(name): the name stands where it stands above a branch (\(bareInk) vs \(branchedInk))")
      XCTAssertGreaterThanOrEqual(bareInk.maxY, branchedInk.maxY - 0.5,
                                  "\(name): a second line stands under the name (\(bareInk) vs \(branchedInk))")
    }
  }

  /// The branch line and the folded card's dots stand in one place. While the card folds or unfolds one of them goes
  /// before the other comes: in no frame of the change do the branch's letters and the red dot both show, which a
  /// cross-fade of the two would draw on top of each other halfway through.
  func testBranchLineAndDotsNeverShowTogetherWhileFolding() throws {
    let width = Self.headerWidth
    let unfolded = Self.header(["error"], collapsed: false, branch: "feature/a-long-branch-name-for-the-strip")
    let folded = Self.header(["error"], collapsed: true, branch: "feature/a-long-branch-name-for-the-strip")
    let height = Self.size(unfolded, words: false, width: width).height
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
    window.overrideUserInterfaceStyle = .dark
    let host = UIHostingController(rootView: Self.view(unfolded, words: false).frame(width: width))
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    let x0 = ProjectTreeHeaderRow.chevronTarget
    // The dot's strip at the start of the second line, and a strip past the dots line where only the branch stands.
    let dotStrip = CGRect(x: x0, y: height / 2, width: 12, height: height / 2)
    let branchStrip = CGRect(x: x0 + 50, y: height / 2, width: 100, height: height / 2)
    var both: [String] = []
    var seen = (branch: 0, dots: 0)
    for (cycle, to) in Array(repeating: [folded, unfolded], count: 3).joined().enumerated() {
      let start = Date()
      host.rootView = Self.view(to, words: false).frame(width: width)
      for delay in stride(from: 0.01, through: 0.33, by: 0.01) {
        RunLoop.main.run(until: start.addingTimeInterval(delay))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { context in
          (window.layer.presentation() ?? window.layer).render(in: context.cgContext)
        }
        let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "bitmap")
        let red = Self.pixelCount(pixels, in: dotStrip) { r, g, b in r - max(g, b) > 50 }
        let letters = Self.pixelCount(pixels, in: branchStrip) { r, g, b in max(r, g, b) > 45 }
        if red > 4 { seen.dots += 1 }
        if letters > 4 { seen.branch += 1 }
        if red > 4 && letters > 4 {
          both.append("\(to.collapsed ? "fold" : "unfold") \(cycle) at \(delay) s: dot \(red), letters \(letters)")
        }
      }
      ProjectTreeListTests.spin()
    }
    XCTAssertGreaterThan(seen.dots, 2, "the dot shows in some frames")
    XCTAssertGreaterThan(seen.branch, 2, "the branch shows in some frames")
    XCTAssertEqual(both, [], "the branch line and the dots never show together")
  }

  // MARK: - Helpers

  /// How many pixels of `rect` (points) pass `test` on their red, green and blue channels.
  static func pixelCount(_ pixels: RenderedPixels, in rect: CGRect, _ test: (Int, Int, Int) -> Bool) -> Int {
    var count = 0
    let s = pixels.scale
    for y in Int(rect.minY * s)..<min(pixels.height, Int(rect.maxY * s)) {
      for x in Int(rect.minX * s)..<min(pixels.width, Int(rect.maxX * s)) {
        let p = pixels.pixel(x, y)
        if test(Int(p >> 16 & 0xFF), Int(p >> 8 & 0xFF), Int(p & 0xFF)) { count += 1 }
      }
    }
    return count
  }

  /// Pixels of a fill's colour that turn up without a circle of that fill: anti-aliased edges of other inks land on
  /// it by chance (a circle has over 2000 at 2x).
  static let stray = 200

  /// A header of project `willow` whose sessions stand one per group named in `groups`.
  static func header(_ groups: [String], collapsed: Bool, branch: String? = "main") -> ProjectTreeHeaderModel {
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
      cwd: "/Users/demo/willow", name: "willow", agents: sessions.count, tone: .waiting, branch: branch, ahead: nil,
      behind: nil, path: nil, open: false, jumpTarget: false)
    return ProjectTreeHeaderModel(
      row: row, collapsed: collapsed, shown: 0, aggregate: ProjectCardAggregate(sessions))
  }

  /// The header with its three circles ("+", terminal, "⋯" with Recent Sessions and the note).
  static func view(_ header: ProjectTreeHeaderModel, words: Bool) -> some View {
    ProjectTreeHeaderRow(
      header: header, note: NoteTabModel(cwd: header.row.cwd, readable: false, unsaved: false), openRecent: {}
    ) {}
      .environment(\._accessibilityDifferentiateWithoutColor, words)
  }

  /// The size the header takes when offered `width`.
  static func size(_ header: ProjectTreeHeaderModel, words: Bool, width: CGFloat) -> CGSize {
    UIHostingController(rootView: view(header, words: words))
      .sizeThatFits(in: CGSize(width: width, height: 1000))
  }

  /// The ink frame (points) of the header's text column: from the chevron's target to 60 pt past it, where the name
  /// and the start of the second line stand and no circle does.
  static func textInk(_ header: ProjectTreeHeaderModel, width: CGFloat) throws -> CGRect? {
    let height = size(header, words: false, width: width).height
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: view(header, words: false).frame(width: width))
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    let rect = CGRect(x: ProjectTreeHeaderRow.chevronTarget, y: 0, width: 60, height: height)
    let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
    format.preferredRange = .standard
    let image = UIGraphicsImageRenderer(bounds: rect, format: format).image { window.layer.render(in: $0.cgContext) }
    let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: format.scale) }, "bitmap")
    return pixels.ink(rows: 0..<pixels.height, threshold: 40)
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
  static func harness(
    phone: Bool, trailingInset: CGFloat = 0, verticalBar: VerticalBarSide? = nil
  ) throws -> TreeAnchorHarness {
    try TreeAnchorHarness(selected: nil, phone: phone, trailingInset: trailingInset, verticalBar: verticalBar) {
      store, _ in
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
