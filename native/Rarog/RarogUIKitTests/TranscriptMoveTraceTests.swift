@testable import RarogCore
@testable import RarogUI
import UIKit
import XCTest

/// The diagnostic trace of transcript moves the reader did not make (`SessionViewController+MoveTrace`): a real
/// `SessionViewController` in a window, lines read from the store's `client.log` queue. Owner: transcript.
@MainActor
final class TranscriptMoveTraceTests: XCTestCase {
  /// A drag moves the list without a move line (only the pin flip it caused); an offset change outside every path
  /// of the screen afterwards gives one line with the pin, path `none`, the real delta from the place the drag left,
  /// and how the unpin happened.
  func testOffsetMovedOutsideOurPathsIsTracedAndDragIsNot() throws {
    TranscriptMemory.positions.remember("s1", nil)
    defer { TranscriptMemory.positions.remember("s1", nil) }
    let fixture = try DecisionInTranscriptTests.make(size: DecisionDockTests.phone, messages: 40)
    defer { fixture.window.isHidden = true }
    let controller = fixture.controller
    let list = try XCTUnwrap(controller.collectionView as? PinnedCollectionView)
    func lines() -> [String] { fixture.store.reporter.pending.filter { $0.hasPrefix("transcript: ") } }
    controller.moveTrace.flushNow()
    XCTAssertTrue(controller.pinned, "pinned at the start")
    let entry = lines()
    // A pinned list following new content down is the designed behaviour: it writes nothing, so ordinary use does
    // not spend the hour's budget before the reader scrolls up.
    for seq in 41...43 {
      let renders = controller.readingChrome.counters.renders
      try SessionToastTests.frame(
        fixture.store,
        #"{"type":"message","sessionId":"s1","message":{"seq":\#(seq),"role":"assistant","#
          + #""at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"A new reply \#(seq), long enough "#
          + #"to wrap over two lines on a narrow screen."}]}}"#, source: .session("s1"))
      for _ in 0..<200 where controller.readingChrome.counters.renders == renders { SessionToastTests.spin(0.01) }
      Self.settle(controller)
    }
    controller.moveTrace.flushNow()
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "the pinned list followed the bottom")
    XCTAssertEqual(lines(), entry, "no line while pinned and following (entry wrote \(entry))")
    let start = lines().count

    // A drag: the pointer press holds the list like a finger (`isUserScrolling`).
    list.pointerScrolling = true
    for step in 1...6 {
      list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - CGFloat(50 * step)), animated: false)
    }
    list.pointerScrolling = false
    controller.endGestureOnList()
    controller.moveTrace.flushNow()
    XCTAssertFalse(controller.pinned, "unpinned by the drag")
    let dragLines = Array(lines().dropFirst(start))
    XCTAssertFalse(dragLines.contains { $0.hasPrefix("transcript: moved") }, "no move line for a drag: \(dragLines)")
    XCTAssertTrue(dragLines.contains { $0.hasPrefix("transcript: pin 1→0 by=drag ") }, "the flip line: \(dragLines)")

    // A move by nobody's finger and by no path of ours.
    let before = list.contentOffset.y
    let afterDrag = lines().count
    list.setContentOffset(CGPoint(x: 0, y: before - 50), animated: false)
    controller.moveTrace.flushNow()
    let moved = Array(lines().dropFirst(afterDrag))
    XCTAssertEqual(moved.count, 1, "one line: \(moved)")
    let line = try XCTUnwrap(moved.first)
    XCTAssertTrue(
      line.hasPrefix("transcript: moved y=\(Int(before.rounded()))→\(Int((before - 50).rounded())) d=-50 n=1 "), line)
    for field in ["pin=0", "path=none", "in=-", "dh=+0", "unpin=drag", "end=drag/"] {
      XCTAssertTrue(line.split(separator: " ").contains { $0.hasPrefix(field) }, "\(field) in \(line)")
    }
    XCTAssertLessThanOrEqual(line.count, 200, "within a trace line")
  }

  /// The owner's recording: an unpinned reader, a turn runs (activity "thinking"), and one render brings a short reply
  /// line and a tool row at the bottom while the activity row switches to the tool. The screen stays, with the NEW line
  /// just above the foot and with the end of the content under the foot (on screen behind the glass, above the pin
  /// distance).
  func testArrivalBelowNewLineUnderFootKeepsScreen() throws {
    try checkArrival(endUnderFoot: false)
    try checkArrival(endUnderFoot: true)
  }

  private func checkArrival(endUnderFoot: Bool) throws {
    let label = endUnderFoot ? "content end under the foot" : "NEW line above the foot"
    let preferences = MemoryPreferences()
    TranscriptMemory.preferences = preferences
    TranscriptMemory.positions = TranscriptPositionMemory()
    defer {
      TranscriptMemory.preferences = UserDefaults.standard
      TranscriptMemory.positions = TranscriptPositionMemory()
    }
    var memory = LastSeenMemory()
    memory.note("s1", at: "2026-10-06T10:00:00.000Z")
    memory.save(to: preferences)
    let store = try DecisionDockTests.makeStore(messages: 30, state: "running")
    // Three later messages: the NEW line and a time break above them, a prompt last.
    let later = (31...33).map { seq in
      let role = seq == 33 ? "user" : "assistant"
      return #"{"type":"message","sessionId":"s1","message":{"seq":\#(seq),"role":"\#(role)","#
        + #""at":"2026-10-06T10:30:00.000Z","blocks":[{"type":"text","text":"Later message \#(seq), long enough "#
        + #"to wrap over two lines on a narrow screen."}]}}"#
    }
    for json in later { try SessionToastTests.frame(store, json, source: .session("s1")) }
    let fixture = DecisionInTranscriptTests.host(store, size: DecisionDockTests.phone)
    defer { fixture.window.isHidden = true }
    let controller = fixture.controller
    let list = try XCTUnwrap(controller.collectionView as? PinnedCollectionView)
    try SessionToastTests.frame(
      store, #"{"type":"activity","sessionId":"s1","kind":"thinking"}"#, source: .session("s1"))
    Self.settle(controller)
    let line = try XCTUnwrap(controller.dataSource.indexPath(for: "new"), "NEW line: \(Self.ids(controller))")
    let lineFrame = try XCTUnwrap(list.layoutAttributesForItem(at: line)?.frame)
    // The NEW line's bottom 4 pt above the top of the foot, or the content's end 72 pt below the pin's bottom (the
    // foot's top less the breath), behind the foot.
    let target = endUnderFoot
      ? list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height - 72
      : lineFrame.maxY + list.frame.minY - (controller.footTop - 4)
    list.pointerScrolling = true
    list.setContentOffset(CGPoint(x: 0, y: target), animated: false)
    list.pointerScrolling = false
    controller.endGestureOnList()
    Self.settle(controller)
    XCTAssertFalse(controller.pinned, "\(label): unpinned above the bottom (\(controller.distanceFromBottom()) pt)")
    controller.moveTrace.flushNow()
    let start = fixture.store.reporter.pending.count
    let offset = list.contentOffset.y
    let (top, topY) = try XCTUnwrap(DecisionDockTests.topRow(controller), "\(label): top row")

    let renders = controller.readingChrome.counters.renders
    for json in [
      #"{"type":"activity","sessionId":"s1","kind":"tool","toolName":"Shell","summary":"sleep 3; echo ok"}"#,
      #"{"type":"message","sessionId":"s1","message":{"seq":34,"role":"assistant","at":"2026-10-06T10:31:00.000Z","#
        + #""blocks":[{"type":"text","text":"Writing lines."}]}}"#,
      #"{"type":"message","sessionId":"s1","message":{"seq":35,"role":"assistant","at":"2026-10-06T10:31:00.000Z","#
        + #""blocks":[{"type":"tool-call","toolName":"Shell","summary":"sleep 3; echo ok","detail":"sleep 3; echo ok","#
        + #""inputKind":"shell"}]}}"#,
    ] { try SessionToastTests.frame(store, json, source: .session("s1")) }
    for _ in 0..<200 where controller.readingChrome.counters.renders == renders { SessionToastTests.spin(0.01) }
    Self.settle(controller)
    controller.moveTrace.flushNow()
    let lines = Array(fixture.store.reporter.pending.dropFirst(start)).filter { $0.hasPrefix("transcript: ") }
    XCTAssertNotNil(
      controller.dataSource.indexPath(for: "m35.0"), "\(label): tool row shown: \(Self.ids(controller).suffix(6))")
    XCTAssertEqual(list.contentOffset.y, offset, accuracy: 0.5, "\(label): offset kept; trace: \(lines)")
    let y = try XCTUnwrap(DecisionDockTests.screenY(controller, top), "\(label): top row left the screen; \(lines)")
    XCTAssertEqual(y, topY, accuracy: 0.5, "\(label): top row stays; \(lines)")
    XCTAssertFalse(controller.pinned, label)
  }

  /// The trace's own rules on a bare scroll view: a reader's move between two unasked moves closes the window, so the
  /// line carries only the unasked delta; steps under the threshold add up to a line; a pinned list leaving the bottom
  /// is written, while one standing on the bottom before and after is not.
  func testMoveWindowRules() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 1000))
    window.isHidden = false
    defer { window.isHidden = true }
    let list = UIScrollView(frame: window.bounds)
    list.contentInsetAdjustmentBehavior = .never
    list.contentSize = CGSize(width: 400, height: 4000)
    window.addSubview(list)
    let trace = TranscriptMoveTrace()
    var lines: [String] = []
    trace.sink = { lines.append($0) }
    trace.list = list
    func move(to y: CGFloat, pinned: Bool = false, user: Bool = false) {
      list.contentOffset.y = y
      trace.observe(list, pinned: pinned, userMove: user)
    }

    move(to: 1000)
    move(to: 1010)
    move(to: 900, user: true)
    move(to: 910)
    trace.flushNow()
    XCTAssertEqual(lines.count, 2, "two windows: \(lines)")
    XCTAssertTrue(lines.first?.hasPrefix("transcript: moved y=1000→1010 d=+10 n=1 ") == true, "\(lines)")
    XCTAssertTrue(lines.last?.hasPrefix("transcript: moved y=900→910 d=+10 n=1 ") == true, "\(lines)")

    lines.removeAll()
    move(to: 500, user: true)
    for step in 1...8 { move(to: 500 + CGFloat(step) * 0.25) }
    trace.flushNow()
    XCTAssertEqual(lines.count, 1, "small steps add up: \(lines)")
    XCTAssertTrue(lines.first?.hasPrefix("transcript: moved y=500→502 d=+2 ") == true, "\(lines)")

    lines.removeAll()
    move(to: 3000, pinned: true, user: true)
    list.contentSize.height = 4100
    move(to: 3100, pinned: true)
    trace.flushNow()
    XCTAssertEqual(lines, [], "a pinned list following the bottom")
    move(to: 3000, pinned: true)
    trace.flushNow()
    XCTAssertEqual(lines.count, 1, "a pinned list leaving the bottom: \(lines)")
    XCTAssertTrue(lines.first?.contains(" pin=1 ") == true, "\(lines)")
  }

  private static func settle(_ controller: SessionViewController) {
    SessionToastTests.spin(0.15)
    for _ in 0..<3 {
      controller.view.setNeedsLayout()
      controller.view.layoutIfNeeded()
    }
  }

  private static func ids(_ controller: SessionViewController) -> [String] {
    controller.dataSource.snapshot().itemIdentifiers
  }

  /// The row's top in the screen view.
  private static func screenY(_ controller: SessionViewController, _ rowId: String) -> CGFloat? {
    guard let index = controller.dataSource.indexPath(for: rowId),
      let frame = controller.collectionView.layoutAttributesForItem(at: index)?.frame
    else { return nil }
    return controller.collectionView.convert(frame, to: controller.view).minY
  }
}
