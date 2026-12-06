import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The real split view on a 13" iPad in landscape, the list beside a session with a long transcript: opening and
/// closing the right panel lays the transcript out at the new width once, and the move itself is the panel's box
/// sliding. A transcript laid out again at every animation frame re-wraps its text frame by frame and drops frames
/// (the session column's width animated with the panel). Each move also reports the longest gap between display
/// frames, the frame-time probe of the move. Owner: panel.
extension MainSplitViewTests {
  func testPanelMoveLaysTheTranscriptOutOnce() throws {
    let rig = try Rig(width: 1366, height: 1024, phone: false)
    defer { rig.close() }
    try Self.longTranscript(rig.store)
    rig.navigation.selectSession("a")
    rig.spin()
    let session = try XCTUnwrap(Self.panelSessionController(rig.window.rootViewController), "the session screen")
    let transcript = try XCTUnwrap(session.collectionView, "the transcript")
    let wide = transcript.bounds.width
    // A first open and close builds the panel once, so the measured moves are the ones a person repeats.
    XCTAssertEqual(rig.navigation.toggleInspector(rig.store.state), .opened, "the panel has room at 1046 pt")
    rig.spin()
    XCTAssertEqual(rig.navigation.toggleInspector(rig.store.state), .closed)
    rig.spin()

    for cycle in 1...2 {
      XCTAssertEqual(rig.navigation.toggleInspector(rig.store.state), .opened, "cycle \(cycle)")
      let opening = FrameSampler.record(transcript, seconds: 0.9)
      XCTAssertEqual(rig.navigation.toggleInspector(rig.store.state), .closed, "cycle \(cycle)")
      let closing = FrameSampler.record(transcript, seconds: 0.9)
      print("panel frame probe, cycle \(cycle): opening \(opening.probe), closing \(closing.probe)")
      XCTAssertEqual(opening.widths.last ?? 0, wide - 320, accuracy: 1, "opened: the transcript narrower")
      XCTAssertLessThanOrEqual(opening.widthChanges, 2, "opening: transcript widths \(opening.widths)")
      XCTAssertEqual(closing.widths.last ?? 0, wide, accuracy: 1, "closed: the transcript at its full width")
      XCTAssertLessThanOrEqual(closing.widthChanges, 2, "closing: transcript widths \(closing.widths)")
    }
  }

  /// Through both moves the panel's box slides and stands over the session column: opening it slides over the freed
  /// ground, closing it slides away from over the column that has already widened under it.
  /// A leaving box without its own order went under the session column and vanished at the start of the close.
  func testPanelBoxSlidesOverTheSessionBothWays() throws {
    let rig = try Rig(width: 1366, height: 1024, phone: false)
    defer { rig.close() }
    try Self.longTranscript(rig.store)
    rig.navigation.selectSession("a")
    rig.spin()
    let session = try XCTUnwrap(Self.panelSessionController(rig.window.rootViewController), "the session screen")
    let transcript = try XCTUnwrap(session.collectionView, "the transcript")
    // The first open builds the panel and starts its move a few frames late; the measured moves come after it.
    rig.navigation.toggleInspector(rig.store.state)
    rig.spin()
    rig.navigation.toggleInspector(rig.store.state)
    rig.spin()

    for (move, expected) in [("opening", InspectorToggle.opened), ("closing", .closed)] {
      XCTAssertEqual(rig.navigation.toggleInspector(rig.store.state), expected, move)
      // The box's leading edge every 20 ms through the move, and whether it stood over the session column then.
      var steps: [(x: CGFloat, over: Bool)] = []
      for _ in 0..<30 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        guard let box = Self.panelScroll(in: rig.window) else { continue }
        steps.append((box.convert(box.bounds, to: rig.window).minX, Self.drawn(box, over: transcript)))
      }
      let width = rig.window.bounds.width
      XCTAssertTrue(
        steps.contains { $0.x > width - 320 + 1 && $0.x < width - 1 }, "\(move): the box slides: \(steps.map(\.x))")
      XCTAssertTrue(steps.allSatisfy(\.over), "\(move): the box stands over the session column: \(steps)")
      rig.spin()
    }
    XCTAssertNil(Self.panelScroll(in: rig.window), "the closed panel leaves the window")
  }

  /// The panel's scroll view: full height, at the window's trailing third (the list's views stand at the leading
  /// edge, the transcript's in the middle column).
  private static func panelScroll(in window: UIWindow) -> UIScrollView? {
    var views: [UIView] = [window]
    while let view = views.popLast() {
      if let scroll = view as? UIScrollView {
        let frame = scroll.convert(scroll.bounds, to: window)
        if frame.height > window.bounds.height * 0.9, frame.minX > window.bounds.width * 2 / 3 { return scroll }
      }
      views.append(contentsOf: view.subviews)
    }
    return nil
  }

  /// `view` draws after `other`: under their nearest common ancestor its branch comes later in the subviews.
  private static func drawn(_ view: UIView, over other: UIView) -> Bool {
    func chain(_ view: UIView) -> [UIView] { sequence(first: view, next: \.superview).map { $0 } }
    let mines = chain(view), others = chain(other)
    for (index, ancestor) in mines.enumerated().dropFirst() {
      guard let otherIndex = others.firstIndex(where: { $0 === ancestor }), otherIndex > 0 else { continue }
      let mine = mines[index - 1], theirs = others[otherIndex - 1]
      guard let a = ancestor.subviews.firstIndex(of: mine), let b = ancestor.subviews.firstIndex(of: theirs) else {
        return false
      }
      return a > b
    }
    return false
  }

  /// Sixty assistant replies of two wrapped paragraphs each in session `a`.
  private static func longTranscript(_ store: RarogStore) throws {
    store.dispatch(.streamOpened(.session(id: "a"), resumedWithCursor: false))
    let body = (1...60).map { seq in
      let text = "Reply \(seq).\\n\\nA second paragraph of the reply, long enough to wrap over several lines in the "
        + "session column and to wrap again at another width when the column narrows or widens."
      return #"{"seq":\#(seq),"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"\#(text)"}]}"#
    }.joined(separator: ",")
    let event = try EventDecoder.decode(Data(#"""
      {"type":"transcript-snapshot","sessionId":"a","messages":[\#(body)],"pendingPermissions":[],"pendingQuestions":[]}
      """#.utf8)).get().event
    store.dispatch(.frame(event, source: .session("a"), cursor: nil))
  }

  private static func panelSessionController(_ controller: UIViewController?) -> SessionViewController? {
    guard let controller else { return nil }
    if let session = controller as? SessionViewController { return session }
    return controller.children.lazy.compactMap { panelSessionController($0) }.first
  }
}

/// A display link over the run loop for a given time: the width of a view at every display frame and the frames'
/// timestamps.
@MainActor
private final class FrameSampler: NSObject {
  struct Result {
    let widths: [CGFloat]
    let timestamps: [CFTimeInterval]

    /// How many times the width changed from one frame to the next.
    var widthChanges: Int { zip(widths, widths.dropFirst()).filter { abs($0 - $1) > 0.5 }.count }

    /// The gaps between display frames in the move's first 0.45 s (the motion's duration): the longest, and how many
    /// are longer than 20 ms (a frame dropped at 60 Hz).
    var probe: String {
      guard let start = timestamps.first else { return "no frames" }
      let move = timestamps.filter { $0 - start <= 0.45 }
      let gaps = zip(move, move.dropFirst()).map { ($1 - $0) * 1000 }
      let longest = Int(gaps.max() ?? 0)
      return "\(move.count) frames, longest gap \(longest) ms, \(gaps.filter { $0 > 20 }.count) gaps over 20 ms"
    }
  }

  private let view: UIView
  private var widths: [CGFloat] = []
  private var timestamps: [CFTimeInterval] = []

  private init(view: UIView) {
    self.view = view
  }

  static func record(_ view: UIView, seconds: TimeInterval) -> Result {
    let sampler = FrameSampler(view: view)
    sampler.widths.append(view.bounds.width)
    let link = CADisplayLink(target: sampler, selector: #selector(tick(_:)))
    link.add(to: .main, forMode: .common)
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    link.invalidate()
    sampler.widths.append(view.bounds.width)
    return Result(widths: sampler.widths, timestamps: sampler.timestamps)
  }

  @objc private func tick(_ link: CADisplayLink) {
    widths.append(view.bounds.width)
    timestamps.append(link.timestamp)
  }
}
