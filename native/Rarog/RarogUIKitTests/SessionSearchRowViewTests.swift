import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// A row of the session search window: the state word and the time stand in the second line, after the project and
/// the branch, so a long state word ("working in the background") does not truncate the name in the first line. The
/// ring of a fresh unread result overflows the mark's column, so it moves neither the row's edges nor the name.
@MainActor
final class SessionSearchRowViewTests: XCTestCase {
  /// The same long name in a short and in a long state, at the same width, in both windows: the first line draws the
  /// same pixels past the state dot, so the state word takes none of the name's room.
  func testLongStateLeavesTheTitleItsWidth() throws {
    for style in [SessionSearchRowView.Style.search, .project] {
      let short = try Self.firstLine(state: "running", style: style)
      let long = try Self.firstLine(state: "waiting-permission", style: style)
      XCTAssertEqual(short.count, long.count, "\(style): the same strip")
      let differing = zip(short, long).filter { $0 != $1 }.count
      XCTAssertEqual(differing, 0, "\(style): the first line is the same whatever the state word")
    }
  }

  /// A fresh unread result rings the dot of a session and the glyph of a Rarog terminal with the agent inside: the
  /// mark's column changes, the row keeps its height and the first line past the mark keeps its pixels.
  func testFreshResultRingKeepsTheRowAndTheTitle() throws {
    for tab in [ProjectTabRef.session("s1"), .terminal("t1")] {
      let still = try Self.rendered(state: "waiting-input", style: .search, tab: tab, fresh: false)
      let ringed = try Self.rendered(state: "waiting-input", style: .search, tab: tab, fresh: true)
      XCTAssertEqual(ringed.height, still.height, "\(tab): the row's height")
      XCTAssertEqual(Self.firstLine(ringed), Self.firstLine(still), "\(tab): the name stays in place")
      XCTAssertNotEqual(Self.markColumn(ringed), Self.markColumn(still), "\(tab): the ring is drawn")
    }
  }

  // MARK: - Helpers

  /// The row's width, a phone's project window.
  private static let width: CGFloat = 320
  /// Past the state dot, whose color follows the state.
  private static let stripStart: CGFloat = 30

  /// The pixels of the row's first line past the state dot, for a session with a long name in `state`.
  private static func firstLine(state: String, style: SessionSearchRowView.Style) throws -> [UInt32] {
    firstLine(try rendered(state: state, style: style))
  }

  /// The row drawn for a session with a long name in `state`, on its own tab or on a Rarog terminal's; `fresh`: a
  /// fresh unread result nobody has taken yet.
  private static func rendered(
    state: String, style: SessionSearchRowView.Style, tab: ProjectTabRef = .session("s1"), fresh: Bool = false
  ) throws -> RenderedPixels {
    let (store, _) = try HeaderChromeTests.store(session: "")
    try InboxScreenTests.Rig.frame(store, #"""
      {"type":"session-changed","session":{"id":"s1","cwd":"/Users/demo/rarog","title":"rarog","state":"\#(state)",
       "label":"Architecture review of the session search window","stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T10:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}}
      """#)
    let session = try XCTUnwrap(store.state.sessions["s1"], "the session")
    let item = SessionSearchRow(
      tab: tab, key: "s1", name: UICopy.tabLabel(session), project: "rarog", branch: "main",
      content: .session(SessionRowModel(session, ordinal: nil, showsProject: false, freshResult: fresh)),
      isCurrent: false, highlights: [:])
    let row = SessionSearchRowView(item: item, selected: false, style: style)
    return try XCTUnwrap(HeaderChromeTests.render(row, width: width), "the row drawn")
  }

  /// The pixels of the row's first line past the state dot.
  private static func firstLine(_ pixels: RenderedPixels) -> [UInt32] {
    // The first line: the row's 7 pt top inset and one subheadline line.
    let top = Int(7 * pixels.scale)
    let bottom = Int(25 * pixels.scale)
    var strip: [UInt32] = []
    for y in top..<bottom {
      for x in Int(stripStart * pixels.scale)..<pixels.width { strip.append(pixels.pixel(x, y)) }
    }
    return strip
  }

  /// Every pixel of the row before the first line's strip: the mark's column with the air around it.
  private static func markColumn(_ pixels: RenderedPixels) -> [UInt32] {
    var column: [UInt32] = []
    for y in 0..<pixels.height {
      for x in 0..<Int(stripStart * pixels.scale) { column.append(pixels.pixel(x, y)) }
    }
    return column
  }
}
