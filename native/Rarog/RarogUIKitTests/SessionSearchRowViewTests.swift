import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// A row of the session search window: the state word and the time stand in the second line, after the project and
/// the branch, so a long state word ("working in the background") does not truncate the name in the first line.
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

  // MARK: - Helpers

  /// The row's width, a phone's project window.
  private static let width: CGFloat = 320
  /// Past the state dot, whose color follows the state.
  private static let stripStart: CGFloat = 30

  /// The pixels of the row's first line past the state dot, for a session with a long name in `state`.
  private static func firstLine(state: String, style: SessionSearchRowView.Style) throws -> [UInt32] {
    let (store, _) = try HeaderChromeTests.store(session: "")
    try InboxScreenTests.Rig.frame(store, #"""
      {"type":"session-changed","session":{"id":"s1","cwd":"/Users/demo/rarog","title":"rarog","state":"\#(state)",
       "label":"Architecture review of the session search window","stateSince":"2026-10-06T10:00:00.000Z",
       "createdAt":"2026-10-06T10:00:00.000Z","lastActivityAt":"2026-10-06T10:00:00.000Z"}}
      """#)
    let session = try XCTUnwrap(store.state.sessions["s1"], "the session")
    let item = SessionSearchRow(
      tab: .session("s1"), key: "s1", name: UICopy.tabLabel(session), project: "rarog", branch: "main",
      content: .session(SessionRowModel(session, ordinal: nil, showsProject: false)), isCurrent: false,
      highlights: [:])
    let row = SessionSearchRowView(item: item, selected: false, style: style)
    let pixels = try XCTUnwrap(HeaderChromeTests.render(row, width: width), "the row drawn")
    // The first line: the row's 7 pt top inset and one subheadline line.
    let top = Int(7 * pixels.scale)
    let bottom = Int(25 * pixels.scale)
    var strip: [UInt32] = []
    for y in top..<bottom {
      for x in Int(stripStart * pixels.scale)..<pixels.width { strip.append(pixels.pixel(x, y)) }
    }
    return strip
  }
}
