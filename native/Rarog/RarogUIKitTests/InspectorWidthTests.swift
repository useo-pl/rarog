import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The iPad right panel narrows the session screen by its width (320 pt by default: the 312 pt box and its screen
/// inset; live while the box's edge is dragged, and along the motion curve while the panel opens and closes) without
/// a new controller: the width change goes through `holdPositionOnLayout`, like Cmd+B. A real
/// `SessionViewController` in a 13" landscape window (column 1056 pt → 736 pt with the panel and back, in drag-sized
/// and animation-sized steps): a pinned transcript stays at the bottom, an unpinned one on its reading row; the same
/// with the on-screen keyboard up, when the simulator shows it. Owner: panel.
@MainActor
final class InspectorWidthTests: XCTestCase {
  private static let wide: CGFloat = 1056
  private static let narrow: CGFloat = wide - 320

  func testPinnedTranscriptStaysAtBottomWhenPanelOpensAndCloses() throws {
    let (controller, window) = try Self.host()
    defer { window.isHidden = true }
    XCTAssertTrue(controller.pinned)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "na dnie przed panelem")
    for width in [Self.narrow, Self.wide, Self.narrow] {
      Self.resize(window, width: width)
      XCTAssertEqual(controller.view.bounds.width, width, accuracy: 0.5)
      XCTAssertTrue(controller.pinned, "zmiana szerokości nie odpina (\(width) pt)")
      XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "na dnie przy \(width) pt")
    }
  }

  func testUnpinnedTranscriptKeepsReadingRowWhenPanelOpensAndCloses() throws {
    let (controller, window) = try Self.host()
    defer { window.isHidden = true }
    let reading = try Self.unpin(controller)
    for width in [Self.narrow, Self.wide] {
      Self.resize(window, width: width)
      XCTAssertFalse(controller.pinned, "zmiana szerokości nie przypina (\(width) pt)")
      XCTAssertEqual(Self.topRow(controller), reading, "czytany wiersz zostaje u góry przy \(width) pt")
    }
  }

  /// Dragging the panel's divider: 20 width changes of 8 pt, each laid out before the next without waiting for the
  /// run loop, as the live drag delivers them. A pinned transcript stays at the bottom, an unpinned one on its
  /// reading row.
  func testSmallWidthStepsKeepPinnedAndReadingRow() throws {
    let (controller, window) = try Self.host()
    defer { window.isHidden = true }
    for step in 1...20 {
      Self.step(window, width: Self.wide - CGFloat(8 * step))
      XCTAssertTrue(controller.pinned, "a drag step does not unpin (step \(step))")
    }
    Self.resize(window, width: window.frame.width)
    XCTAssertEqual(controller.view.bounds.width, Self.wide - 160, accuracy: 0.5)
    XCTAssertTrue(controller.pinned)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "at the bottom after the drag")

    let reading = try Self.unpin(controller)
    for step in 1...20 {
      Self.step(window, width: Self.wide - 160 + CGFloat(8 * step))
      XCTAssertFalse(controller.pinned, "a drag step does not pin (step \(step))")
    }
    Self.resize(window, width: window.frame.width)
    XCTAssertFalse(controller.pinned)
    XCTAssertEqual(Self.topRow(controller), reading, "the reading row stays at the top after the drag")
  }

  /// The panel opening and closing: the session column's width follows the motion curve frame by frame (0.42 s at
  /// 60 Hz, the first steps the largest, tens of points each), each step laid out before the next without waiting
  /// for the run loop. A pinned transcript stays at the bottom, an unpinned one on its reading row.
  func testAnimatedOpenAndCloseKeepPinnedAndReadingRow() throws {
    let (controller, window) = try Self.host()
    defer { window.isHidden = true }
    for width in Self.motion(from: Self.wide, to: Self.narrow) {
      Self.step(window, width: width)
      XCTAssertTrue(controller.pinned, "an opening frame does not unpin (\(width) pt)")
    }
    Self.resize(window, width: window.frame.width)
    XCTAssertEqual(controller.view.bounds.width, Self.narrow, accuracy: 0.5)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "at the bottom after the panel opened")

    let reading = try Self.unpin(controller)
    for width in Self.motion(from: Self.narrow, to: Self.wide) {
      Self.step(window, width: width)
      XCTAssertFalse(controller.pinned, "a closing frame does not pin (\(width) pt)")
    }
    Self.resize(window, width: window.frame.width)
    XCTAssertEqual(controller.view.bounds.width, Self.wide, accuracy: 0.5)
    XCTAssertEqual(Self.topRow(controller), reading, "the reading row stays at the top after the panel closed")
  }

  /// The placement change that opens and closes the panel carries the motion: `PanelMotion.move` writes the placement
  /// inside the `surface` animation's transaction, and a width change of the standing panel lands without one.
  /// Catches a write that lands after `withAnimation` returns (an `inout` state written back after the call), which
  /// makes the panel jump in one frame; the column's layout alone shows only the final width.
  func testPanelPlacementChangeCarriesTheAnimation() throws {
    var updates: [PanelMotionColumn.Update] = []
    let closed = PanelPlacement()
    let open = PanelPlacement(sessionId: "s1", reserve: Self.wide - Self.narrow)
    let wider = PanelPlacement(sessionId: "s1", reserve: 400)
    let host = UIHostingController(rootView: PanelMotionColumn(target: closed) { updates.append($0) })
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.wide, height: 400))
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    SessionToastTests.spin(0.2)

    for (target, animated) in [(open, true), (wider, false), (closed, true)] {
      updates.removeAll()
      host.rootView = PanelMotionColumn(target: target) { updates.append($0) }
      SessionToastTests.spin(0.6)
      let update = try XCTUnwrap(updates.last { $0.part == .placement }, "the column took the placement \(target)")
      XCTAssertEqual(update.reserve, target.reserve, "the column's reserve after the change")
      XCTAssertEqual(update.animated, animated, "the change to \(target) is animated: \(animated)")
      let reserve = try XCTUnwrap(updates.last { $0.part == .reserve }, "the reserve changed for \(target)")
      XCTAssertEqual(reserve.animated, animated, "the reserve's change to \(target) is animated: \(animated)")
    }
  }

  /// Under Reduce Motion opening and closing do not move the column: the reserve lands without an animation and only
  /// the box's presence carries the short cross-fade. Each part reports on its own, because two writes in one turn
  /// merged into one transaction would make the column slide after all.
  func testPanelPlacementUnderReduceMotionFadesOnlyTheBox() throws {
    var updates: [PanelMotionColumn.Update] = []
    let closed = PanelPlacement()
    let open = PanelPlacement(sessionId: "s1", reserve: Self.wide - Self.narrow)
    let host = UIHostingController(
      rootView: PanelMotionColumn(target: closed, reduceMotion: true) { updates.append($0) })
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.wide, height: 400))
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    SessionToastTests.spin(0.2)

    for target in [open, closed] {
      updates.removeAll()
      host.rootView = PanelMotionColumn(target: target, reduceMotion: true) { updates.append($0) }
      SessionToastTests.spin(0.6)
      let reserve = try XCTUnwrap(updates.last { $0.part == .reserve }, "the reserve changed for \(target)")
      XCTAssertEqual(reserve.reserve, target.reserve, "the column's reserve after the change")
      XCTAssertFalse(reserve.animated, "the reserve for \(target) jumps")
      let box = try XCTUnwrap(updates.last { $0.part == .box }, "the box changed for \(target)")
      XCTAssertTrue(box.animated, "the box for \(target) cross-fades")
    }
  }

  /// Klawiatura ekranowa wysunięta (pole z fokusem): zmiana szerokości przy niej nie rusza przypięcia ani miejsca
  /// czytania. Symulator z klawiaturą sprzętową klawiatury ekranowej nie pokazuje — wtedy test mówi to wprost.
  func testWidthChangeWithOnScreenKeyboard() throws {
    let (controller, window) = try Self.host()
    defer {
      controller.composer.textView.resignFirstResponder()
      window.isHidden = true
    }
    controller.composer.textView.becomeFirstResponder()
    for _ in 0..<40 where controller.view.keyboardLayoutGuide.layoutFrame.height < 100 { SessionToastTests.spin(0.05) }
    guard controller.view.keyboardLayoutGuide.layoutFrame.height >= 100 else {
      throw XCTSkip("symulator nie pokazał klawiatury ekranowej (klawiatura sprzętowa) — przypadek niesprawdzony")
    }
    SessionToastTests.spin(0.5)
    Self.layout(window)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "przypięty na dnie nad klawiaturą")
    Self.resize(window, width: Self.narrow)
    XCTAssertTrue(controller.pinned)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "panel przy klawiaturze: dalej na dnie")
    let reading = try Self.unpin(controller)
    Self.resize(window, width: Self.wide)
    XCTAssertFalse(controller.pinned)
    XCTAssertEqual(Self.topRow(controller), reading, "czytany wiersz przy klawiaturze zostaje")
  }

  // MARK: - Pomocnicze

  private static func host() throws -> (SessionViewController, UIWindow) {
    let store = try SessionToastTests.makeStore(messages: 60)
    TranscriptMemory.positions.remember("s1", nil)
    let controller = SessionViewController(store: store, sessionId: "s1", drafts: ComposerDrafts())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: wide, height: 1032))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = controller
    window.isHidden = false
    layout(window)
    SessionToastTests.spin(0.2)
    layout(window)
    let list = try XCTUnwrap(controller.collectionView)
    XCTAssertGreaterThan(list.contentSize.height, list.bounds.height * 2, "treść dłuższa niż ekran")
    return (controller, window)
  }

  private static func layout(_ window: UIWindow) {
    for _ in 0..<3 {
      window.setNeedsLayout()
      window.layoutIfNeeded()
    }
  }

  /// Panel otwiera się albo zamyka: kolumna sesji zmienia szerokość, kontroler zostaje ten sam.
  private static func resize(_ window: UIWindow, width: CGFloat) {
    window.frame = CGRect(x: 0, y: 0, width: width, height: window.frame.height)
    layout(window)
    SessionToastTests.spin(0.1)
    layout(window)
  }

  /// The widths of one panel move, a frame each: 25 frames of a quick start that settles softly (ease-out cubic).
  private static func motion(from start: CGFloat, to end: CGFloat) -> [CGFloat] {
    (1...25).map { frame in
      let progress = 1 - pow(1 - CGFloat(frame) / 25, 3)
      return (start + (end - start) * progress).rounded()
    }
  }

  /// One step of a live drag: the new width and a layout pass, without turning the run loop.
  private static func step(_ window: UIWindow, width: CGFloat) {
    window.frame = CGRect(x: 0, y: 0, width: width, height: window.frame.height)
    window.layoutIfNeeded()
  }

  /// Gest odjechał od dna i skończył się w środku treści — jak `scrollViewDidEndDragging`: odpięcie i zapis miejsca.
  private static func unpin(_ controller: SessionViewController) throws -> String {
    let list = try XCTUnwrap(controller.collectionView)
    list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height / 2), animated: false)
    list.layoutIfNeeded()
    controller.pinned = false
    controller.rememberPosition()
    return try XCTUnwrap(topRow(controller), "wiersz u góry po odjechaniu")
  }

  /// Pierwszy wiersz, którego góra stoi w widocznej części (pod wstawką listy).
  private static func topRow(_ controller: SessionViewController) -> String? {
    guard let list = controller.collectionView else { return nil }
    let top = list.contentOffset.y + list.adjustedContentInset.top
    return list.indexPathsForVisibleItems
      .compactMap { index -> (String, CGFloat)? in
        guard let id = controller.dataSource.itemIdentifier(for: index),
          let frame = list.layoutAttributesForItem(at: index)?.frame, frame.maxY > top + 1
        else { return nil }
        return (id, frame.minY)
      }
      .min { $0.1 < $1.1 }?.0
  }
}

/// A column padded by the panel's reserve as `MainSplitView` pads the split view, moved by `PanelMotion` when the
/// target placement changes; it reports each change of its placement with whether the change carried an animation.
/// It reports the whole placement, its reserve and its box (the panel's session), each on its own.
private struct PanelMotionColumn: View {
  enum Part {
    case placement, reserve, box
  }

  struct Update {
    let part: Part
    let reserve: CGFloat
    let animated: Bool
  }

  let target: PanelPlacement
  let reduceMotion: Bool
  let report: (Update) -> Void
  @State private var panel = PanelPlacement()

  init(target: PanelPlacement, reduceMotion: Bool = false, report: @escaping (Update) -> Void) {
    self.target = target
    self.reduceMotion = reduceMotion
    self.report = report
  }

  var body: some View {
    Color.clear
      .padding(.trailing, panel.reserve)
      .transaction(value: panel) { [reserve = panel.reserve] transaction in
        report(Update(part: .placement, reserve: reserve, animated: transaction.animation != nil))
      }
      // Each part on a view of its own that draws only that part, as the split view's padding and the box do.
      .background {
        Color.clear
          .frame(width: panel.reserve)
          .transaction(value: panel.reserve) { [reserve = panel.reserve] transaction in
            report(Update(part: .reserve, reserve: reserve, animated: transaction.animation != nil))
          }
      }
      .overlay {
        Color.clear
          .frame(width: panel.sessionId == nil ? 0 : 10)
          .transaction(value: panel.sessionId) { [reserve = panel.reserve] transaction in
            report(Update(part: .box, reserve: reserve, animated: transaction.animation != nil))
          }
      }
      .onChange(of: target) { old, new in
        PanelMotion.move($panel, from: old, to: new, reduceMotion: reduceMotion)
      }
  }
}
