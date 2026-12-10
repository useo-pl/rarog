import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Project cards drawn by the rows (`TreeCardSlice`): the card stays whole while a project folds and unfolds around
/// its kept selected row. Frames come from the presentation layer tree, so they show the list mid-animation. With
/// `RAROG_LIST_SNAPSHOT_DIR` (`TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR` for `xcodebuild`) the frames are written as
/// `card-<phase>-<n>.png` and `card-header-away-<phase>-<n>.png`, the measurements as `card-runs-kept-row.txt` and
/// `card-runs-header-away.txt`.
@MainActor
final class ProjectCardSliceTests: XCTestCase {
  private func makeWindow(selected: String) throws -> (UIWindow, RarogStore, RarogNavigation) {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session(selected)
    store.selectListRow(selected)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: NavigationSplitView {
      SessionListView(store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: true)
    } detail: {
      Text("detail")
    })
    window.makeKeyAndVisible()
    ProjectTreeListTests.spin()
    return (window, store, navigation)
  }

  private struct Pixels {
    let bytes: [UInt8]
    let width: Int
    let height: Int
    let scale: CGFloat

    init(_ image: UIImage) {
      let cg = image.cgImage!
      width = cg.width
      height = cg.height
      scale = CGFloat(cg.width) / image.size.width
      var buffer = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
      buffer.withUnsafeMutableBytes { raw in
        let context = CGContext(
          data: raw.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
      }
      bytes = buffer
    }

    func rgb(_ x: Int, _ y: Int) -> [Int] {
      let offset = (y * width + x) * 4
      return [Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2])]
    }
  }

  private static func rgb(_ hex: UInt32) -> [Int] {
    [Int((hex >> 16) & 0xFF), Int((hex >> 8) & 0xFF), Int(hex & 0xFF)]
  }

  private static func distance(_ a: [Int], _ b: [Int]) -> Int {
    zip(a, b).map { abs($0 - $1) }.max() ?? 0
  }

  /// One pixel column, run-length encoded: `c` card (either card fill the view draws over the ground), `b` the
  /// ground (the box beside a session), `d` darker than the card but not the ground (a fading slice over it), `o`
  /// anything else (text, rim).
  private static func column(
    _ pixels: Pixels, x: CGFloat, from top: CGFloat, to bottom: CGFloat, ground: PaletteTokens.Pair = PaletteTokens.box
  ) -> [(Character, Int)] {
    let cards = [false, true].map { rgb(PaletteTokens.treeCard(active: $0, on: ground).dark) }
    let box = rgb(ground.dark)
    let px = Int((x * pixels.scale).rounded(.down))
    var runs: [(Character, Int)] = []
    let first = max(0, Int(top * pixels.scale)), last = min(pixels.height, Int(bottom * pixels.scale))
    guard first < last else { return [] }
    for y in first..<last {
      let colour = pixels.rgb(px, y)
      let kind: Character = cards.contains { distance(colour, $0) <= 2 } ? "c"
        : distance(colour, box) <= 2 ? "b" : colour[1] < cards[0][1] ? "d" : "o"
      if let lastRun = runs.last, lastRun.0 == kind {
        runs[runs.count - 1].1 += 1
      } else {
        runs.append((kind, 1))
      }
    }
    return runs
  }

  private static func describe(_ runs: [(Character, Int)]) -> String {
    runs.map { "\($0.0)\($0.1)" }.joined(separator: " ")
  }

  /// How many pixels of the pixel row at `y` lie between `x` and the first card fill, walking `toward` (1 or -1): the
  /// part of the row a corner has taken.
  private static func cornerInset(
    _ pixels: Pixels, y: CGFloat, from x: CGFloat, toward: Int, ground: PaletteTokens.Pair = PaletteTokens.listPhone
  ) -> Int {
    let cards = [false, true].map { rgb(PaletteTokens.treeCard(active: $0, on: ground).dark) }
    let row = min(pixels.height - 1, max(0, Int((y * pixels.scale).rounded(.down))))
    var px = Int((x * pixels.scale).rounded(.down)), count = 0
    while px >= 0, px < pixels.width {
      let colour = pixels.rgb(px, row)
      if cards.contains(where: { distance(colour, $0) <= 2 }) { return count }
      px += toward
      count += 1
    }
    return count
  }

  private static func write(_ image: UIImage, _ name: String) {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"] else { return }
    try? image.pngData()?.write(to: URL(filePath: dir, directoryHint: .isDirectory).appending(path: "\(name).png"))
  }

  /// A colour's sRGB components with alpha, for comparing colours from different colour spaces.
  private static func srgb(_ color: CGColor) -> [CGFloat] {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    return color.converted(to: space, intent: .defaultIntent, options: nil)?.components ?? []
  }

  private static func render(_ window: UIWindow) -> UIImage {
    UIGraphicsImageRenderer(bounds: window.bounds).image { context in
      (window.layer.presentation() ?? window.layer).render(in: context.cgContext)
    }
  }

  /// A cell's frame on screen in this frame: its presentation frame against the list's presentation bounds, because
  /// the list can scroll with the update (`convert` alone reads the list's model bounds).
  private static func shown(_ cell: UIView, in list: UIView) -> CGRect {
    let frame = cell.layer.presentation()?.frame ?? cell.frame
    let scroll = (list.layer.presentation()?.bounds ?? list.bounds).origin
    return list.convert(
      frame.offsetBy(dx: list.bounds.minX - scroll.x, dy: list.bounds.minY - scroll.y), to: list.window)
  }

  /// The column's span in a frame (window points) and a note for the report.
  private typealias Span = () -> (top: CGFloat, bottom: CGFloat, note: String)

  /// One rendered frame of a fold or an unfold and the column's span in it (window points).
  private struct Frame {
    let elapsed: TimeInterval
    let image: UIImage
    let top: CGFloat
    let bottom: CGFloat
    let note: String
  }

  /// Folds (`collapse`) or unfolds project `cwd` under the app's fold animation and renders the presentation tree
  /// every 0.25 s of wall time. Core Animation runs at a tenth of its speed: a frame takes ~0.15 s to render, so at
  /// full speed every frame after the first would land after the 0.36 s fold. `span` reads the column's span and a note
  /// for the report at each frame; times are animation time (wall time × speed).
  private static func animate(
    _ window: UIWindow, store: RarogStore, navigation: RarogNavigation, cwd: String, collapse: Bool, span: Span
  ) -> [Frame] {
    let speed: Float = 0.1
    window.layer.speed = speed
    let start = Date()
    withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: false)) {
      navigation.setProjectsCollapsed([cwd], collapsed: collapse)
      store.projectsToggled([cwd])
    }
    var frames: [Frame] = []
    for delay in stride(from: 0.05, through: 4.6, by: 0.25) {
      RunLoop.main.run(until: start.addingTimeInterval(delay))
      let (top, bottom, note) = span()
      frames.append(Frame(
        elapsed: Date().timeIntervalSince(start) * Double(speed), image: render(window), top: top, bottom: bottom,
        note: note))
    }
    window.layer.speed = 1
    ProjectTreeListTests.spin()
    return frames
  }

  /// The column at `x` through every frame: the `CARD|` report lines, the band pixels in all frames and how many
  /// frames show the card in their span. Frames go to `<name>-<phase>-<n>.png`, the report to `card-runs-<report>.txt`.
  private static func measure(
    _ phases: [(phase: String, frames: [Frame])], x: CGFloat, name: String, report reportName: String
  ) -> (report: [String], bands: Int, framesWithCard: Int) {
    var report: [String] = []
    var bandTotal = 0
    var framesWithCard = 0
    for (phase, frames) in phases {
      for (index, frame) in frames.enumerated() {
        write(frame.image, "\(name)-\(phase)-\(index)")
        let runs = column(Pixels(frame.image), x: x, from: frame.top, to: frame.bottom)
        let bands = runs.filter { $0.0 == "b" || $0.0 == "d" }.map(\.1).reduce(0, +)
        bandTotal += bands
        if runs.contains(where: { $0.0 == "c" }) { framesWithCard += 1 }
        let time = String(format: "%.3f", frame.elapsed)
        report.append(
          "CARD|\(name)|\(phase)|frame \(index)|t=\(time)|band px=\(bands)|\(frame.note)|\(describe(runs).prefix(80))")
      }
    }
    report.append("CARD|\(name)|band px total=\(bandTotal)|frames with card=\(framesWithCard)")
    print(report.joined(separator: "\n"))
    if let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"] {
      try? report.joined(separator: "\n").write(
        to: URL(filePath: dir, directoryHint: .isDirectory).appending(path: "card-runs-\(reportName).txt"),
        atomically: true, encoding: .utf8)
    }
    return (report, bandTotal, framesWithCard)
  }

  /// Folding and unfolding the first project under the app's fold animation with its second session selected, so the
  /// folded card keeps that row and the rows between it and the header fade in place while it slides. In every frame a
  /// pixel column 3 pt into the card (clear of the row plate, which starts 5 pt in) shows no list background and
  /// nothing darker than the card between the header's top corner and the kept row's bottom corner, at any length: the
  /// card is whole.
  func testCardStaysWholeWhileFoldingAroundKeptRow() throws {
    let (window, store, navigation) = try makeWindow(selected: "p1-b")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let header = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 0, section: 0)), "first header")
    let kept = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 2, section: 0)), "p1-b cell")
    XCTAssertEqual(ProjectTreeListTests.views(TreeCardSliceView.self, in: kept).first?.slice.role, .middle)
    let x = header.convert(header.bounds, to: window).minX + TreeCardMetrics.leading + 3
    // At rest the column runs through the card.
    let rest = Self.column(
      Pixels(Self.render(window)), x: x, from: Self.shown(header, in: list).minY, to: Self.shown(kept, in: list).maxY)
    XCTAssertTrue(rest.contains { $0.0 == "c" && $0.1 >= 20 }, "card at rest: \(Self.describe(rest))")
    // From under the header's top corner to above the kept row's bottom corner. A header folded up under the header
    // block (navigation band and filter row) is covered by the block's own surface, so the column starts no higher
    // than the list's visible top.
    let span: Span = {
      let visibleTop = list.convert(list.bounds, to: window).minY + list.adjustedContentInset.top
      return (max(Self.shown(header, in: list).minY + Radius.card, visibleTop),
              Self.shown(kept, in: list).maxY - Radius.card, "")
    }
    let phases: [(phase: String, frames: [Frame])] = [("fold", true), ("unfold", false)].map { phase, collapse in
      (phase, Self.animate(
        window, store: store, navigation: navigation, cwd: "/Users/demo/p1", collapse: collapse, span: span))
    }
    let result = Self.measure(phases, x: x, name: "card", report: "kept-row")
    XCTAssertEqual(result.framesWithCard, phases.map(\.frames.count).reduce(0, +), "the card is in every frame")
    XCTAssertEqual(result.bands, 0, result.report.joined(separator: "\n"))
  }

  /// The project's last session selected and the list scrolled so the header has left the collection (no cell for
  /// it) while the rows of the card stay on screen, then the fold. The kept row starts its move while the header has
  /// no cell; the header's cell comes back only with the update, sliding in from above as the rows between fade. The
  /// card reaches above the list's top, so the column runs from the list's top under its bars to above the kept row's
  /// bottom corner: no list background and nothing darker than the card in any frame.
  func testCardStaysWholeWithHeaderScrolledAway() throws {
    let (window, store, navigation) = try makeWindow(selected: "p1-d")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let cwd = "/Users/demo/p1"
    let firstHeader = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 0, section: 0)), "first header")
    let cardID = try XCTUnwrap(ProjectTreeListTests.views(TreeCardSliceView.self, in: firstHeader).first?.slice.cardID)
    list.setContentOffset(CGPoint(x: list.contentOffset.x, y: firstHeader.frame.maxY + 2), animated: false)
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    let kept = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 4, section: 0)), "p1-d cell")
    // The header is gone by the slice's own reading: no shown cell in the list with this card's top.
    func headerInList() -> Bool {
      list.subviews.contains { view in
        guard let cell = view as? UICollectionViewCell, !cell.isHidden,
              let slice = TreeCardSliceView.sliceView(in: cell)?.slice
        else { return false }
        return slice.cardID == cardID && slice.role.roundsTop
      }
    }
    // The list's top under its bars stays at one place on screen however the list scrolls.
    func visibleTop() -> CGFloat {
      list.convert(CGPoint(x: 0, y: list.bounds.minY + list.adjustedContentInset.top), to: window).y
    }
    XCTAssertEqual(ProjectTreeListTests.views(TreeCardSliceView.self, in: kept).first?.slice.role, .bottom)
    XCTAssertFalse(headerInList(), "the header's cell has left the collection")
    XCTAssertLessThan(visibleTop(), Self.shown(kept, in: list).minY, "the kept row stands below the list's bars")
    let x = kept.convert(kept.bounds, to: window).minX + TreeCardMetrics.leading + 3
    let rest = Self.column(
      Pixels(Self.render(window)), x: x, from: visibleTop(), to: Self.shown(kept, in: list).maxY - Radius.card)
    XCTAssertTrue(rest.contains { $0.0 == "c" && $0.1 >= 20 }, "card at rest: \(Self.describe(rest))")
    XCTAssertFalse(rest.contains { $0.0 == "b" || $0.0 == "d" }, "no band at rest: \(Self.describe(rest))")
    let span: Span = {
      (visibleTop(), Self.shown(kept, in: list).maxY - Radius.card, headerInList() ? "header" : "no header")
    }
    let fold = Self.animate(window, store: store, navigation: navigation, cwd: cwd, collapse: true, span: span)
    let result = Self.measure([("fold", fold)], x: x, name: "card-header-away", report: "header-away")
    XCTAssertEqual(result.framesWithCard, fold.count, "the card is in every frame")
    XCTAssertEqual(result.bands, 0, result.report.joined(separator: "\n"))
  }

  /// A row of a card whose header has no cell in the list for the whole move (a list of plain cells over the box,
  /// the header far above) slides up its card, as a kept thread does when its coordinator folds. The card above the
  /// row reaches past the list's top, so the column from the list's top to above the row's bottom corner shows no box
  /// and nothing darker than the card in any frame; the underlay goes once the row rests.
  func testCardStaysWholeAboveMovingRowWithoutHeaderCell() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let list = UIView(frame: root.bounds)
    list.backgroundColor = Palette.box
    root.addSubview(list)
    let row = UICollectionViewCell(frame: CGRect(x: 0, y: 300, width: 320, height: 50))
    let slice = TreeCardSliceView(frame: row.contentView.bounds)
    slice.slice = TreeCardSlice(role: .bottom, cardID: "p", active: true, besideDetail: true)
    row.contentView.addSubview(slice)
    list.addSubview(row)
    list.layoutIfNeeded()
    let x = row.convert(row.bounds, to: window).minX + TreeCardMetrics.leading + 3
    let speed: Float = 0.1
    window.layer.speed = speed
    let start = Date()
    UIView.animate(withDuration: TreeCardMetrics.foldDuration) { row.frame.origin.y = 60 }
    var frames: [Frame] = []
    for delay in stride(from: 0.05, through: 4.6, by: 0.25) {
      RunLoop.main.run(until: start.addingTimeInterval(delay))
      // Only the move is read: at rest no cell of the card stands above the row in this list.
      let shown = Self.shown(row, in: list)
      let moving = abs(shown.minY - row.frame.minY) >= 0.5
      let bottom = shown.maxY - Radius.card
      frames.append(Frame(
        elapsed: Date().timeIntervalSince(start) * Double(speed), image: Self.render(window), top: moving ? 0 : bottom,
        bottom: bottom, note: moving ? "moving" : "rest"))
    }
    window.layer.speed = 1
    let result = Self.measure([("slide", frames)], x: x, name: "card-no-header", report: "no-header")
    let moves = frames.filter { $0.note == "moving" }.count
    XCTAssertGreaterThanOrEqual(moves, 3, "frames during the move")
    XCTAssertEqual(result.framesWithCard, moves, "the card is in every frame of the move")
    XCTAssertEqual(result.bands, 0, result.report.joined(separator: "\n"))
    ProjectTreeListTests.spin()
    XCTAssertNil(slice.underlay, "the underlay goes once the row rests")
  }

  /// While the list scrolls it places cells without animation: a reused cell goes to its new row, often still showing
  /// the previous row's slice, and a filled row resizes. No row moves inside its card then, so no underlay may appear:
  /// one placed from the slice's header (or from the list's top when that header has no cell) down to the placed row
  /// paints the card over every gap between them, and the list blinks into one slab for a few frames. A row of a card
  /// whose header has no cell, and a row whose header stands at the list's top, each jump down past another card
  /// without animation; a run loop observer after Core Animation's commit and a read after every placement find no
  /// slice copy in the list.
  func testPlacedCellRaisesNoUnderlay() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let list = UIView(frame: root.bounds)
    list.backgroundColor = Palette.box
    root.addSubview(list)
    func cell(_ role: TreeCardRole, card: String, y: CGFloat) -> UICollectionViewCell {
      let cell = UICollectionViewCell(frame: CGRect(x: 0, y: y, width: 320, height: 52))
      let slice = TreeCardSliceView(frame: cell.contentView.bounds)
      slice.slice = TreeCardSlice(
        role: role, cardID: card, bottomReach: role.roundsBottom ? SessionListMetrics.cardBottomPadding : 0,
        active: true, besideDetail: true)
      cell.contentView.addSubview(slice)
      list.addSubview(cell)
      return cell
    }
    _ = cell(.top, card: "shown", y: 20)
    let withHeader = cell(.middle, card: "shown", y: 72)
    let withoutHeader = cell(.middle, card: "away", y: 124)
    _ = cell(.top, card: "other", y: 200)
    _ = cell(.bottom, card: "other", y: 252)
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    var copies: [String] = []
    var moment = ""
    func read() {
      let found = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }
      if !found.isEmpty { copies.append("\(moment): \(found.map { $0.frame.debugDescription })") }
    }
    let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
    let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { _, _ in
      MainActor.assumeIsolated { read() }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
    for (name, row) in [("with header", withHeader), ("without header", withoutHeader)] {
      for y: CGFloat in [400, 460] {
        moment = "\(name) placed at \(y)"
        row.frame.origin.y = y
        read()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      }
    }
    XCTAssertEqual(copies, [], "no underlay for cells placed without animation")
  }

  /// A swipe's spring animates the cell's position sideways only. A row the list places along the list while that
  /// spring runs (the list scrolls as the swiped row settles) does not move in its card, so no underlay may appear;
  /// one that does reaches from the list's top over the gaps between cards.
  func testRowPlacedDuringSidewaysSpringRaisesNoUnderlay() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let list = UIView(frame: root.bounds)
    root.addSubview(list)
    var copies: [String] = []
    for keyPath in ["position", "position.x"] {
      let cell = UICollectionViewCell(frame: CGRect(x: 0, y: 124, width: 320, height: 52))
      let slice = TreeCardSliceView(frame: cell.contentView.bounds)
      slice.slice = TreeCardSlice(role: .middle, cardID: "away", active: true, besideDetail: true)
      cell.contentView.addSubview(slice)
      list.addSubview(cell)
      list.layoutIfNeeded()
      ProjectTreeListTests.spin()
      let spring = CASpringAnimation(keyPath: keyPath)
      if keyPath == "position" {
        spring.fromValue = NSValue(cgPoint: CGPoint(x: 80, y: 0))
        spring.toValue = NSValue(cgPoint: .zero)
      } else {
        spring.fromValue = 80
        spring.toValue = 0
      }
      spring.isAdditive = true
      spring.duration = 0.5
      cell.layer.add(spring, forKey: keyPath)
      func read(_ moment: String) {
        let found = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }
        if !found.isEmpty { copies.append("\(keyPath) \(moment): \(found.map { $0.frame.debugDescription })") }
      }
      UIView.performWithoutAnimation { cell.frame.origin.y = 400 }
      read("placed")
      RunLoop.main.run(until: Date().addingTimeInterval(0.02))
      read("next frame")
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
      cell.removeFromSuperview()
      list.subviews.filter { $0 is TreeCardSliceView }.forEach { $0.removeFromSuperview() }
    }
    XCTAssertEqual(copies, [], "no underlay for a row placed while it springs sideways")
  }

  /// A row that comes into view with a fold starts where the list's layout estimated it, and that estimate can put it
  /// inside its header: the two move by different amounts while the whole card slides, and the overlap shrinks to the
  /// touch at rest. No gap opens, so no underlay may appear; one that does trails the card by a frame. A header and its
  /// first row slide up together under the fold's animation, the row starting 14 pt inside the header; at every sample
  /// no slice copy stands in the list.
  func testRowEnteringInsideItsHeaderRaisesNoUnderlay() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let list = UIView(frame: root.bounds)
    list.backgroundColor = Palette.box
    root.addSubview(list)
    func cell(_ role: TreeCardRole, y: CGFloat, height: CGFloat) -> UICollectionViewCell {
      let cell = UICollectionViewCell(frame: CGRect(x: 0, y: y, width: 320, height: height))
      let slice = TreeCardSliceView(frame: cell.contentView.bounds)
      slice.slice = TreeCardSlice(role: role, cardID: "p", topInset: 22, active: true, besideDetail: true)
      cell.contentView.addSubview(slice)
      list.addSubview(cell)
      return cell
    }
    let header = cell(.top, y: 400, height: 66)
    let row = cell(.middle, y: 452, height: 44)
    list.layoutIfNeeded()
    ProjectTreeListTests.spin()
    let speed: Float = 0.1
    window.layer.speed = speed
    defer { window.layer.speed = 1 }
    let start = Date()
    UIView.animate(withDuration: TreeCardMetrics.foldDuration) {
      header.frame.origin.y = 216
      row.frame.origin.y = 282
    }
    var copies: [String] = []
    var moving = 0
    for delay in stride(from: 0, through: 3, by: 0.1) {
      RunLoop.main.run(until: start.addingTimeInterval(delay))
      if abs((row.layer.presentation()?.frame ?? row.frame).minY - row.frame.minY) >= 0.5 { moving += 1 }
      let found = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }
      if !found.isEmpty { copies.append("\(delay) s: \(found.map(\.frame.debugDescription))") }
    }
    XCTAssertGreaterThanOrEqual(moving, 3, "samples during the move")
    XCTAssertEqual(copies, [], "no underlay for a row sliding out from under its header")
  }

  /// One display frame of a move: the row's frame as drawn, and the underlay's bottom placed in that frame (drawn in
  /// the next one), both in the list's coordinates.
  private struct Tick {
    let time: CFTimeInterval
    let row: CGRect
    var underlayBottom: CGFloat?
  }

  /// Reads the row's presentation at every display frame and, after every display link of that frame has run, where
  /// the underlay of `slice` stands (`Tick`).
  @MainActor
  private final class TickRecorder: NSObject {
    let row: UIView
    let slice: TreeCardSliceView
    var ticks: [Tick] = []
    private var link: CADisplayLink?

    init(row: UIView, slice: TreeCardSliceView) {
      self.row = row
      self.slice = slice
    }

    func start() {
      let link = CADisplayLink(target: self, selector: #selector(tick))
      link.add(to: .main, forMode: .common)
      self.link = link
    }

    func stop() {
      link?.invalidate()
      link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
      let index = ticks.count
      ticks.append(Tick(time: link.timestamp, row: row.layer.presentation()?.frame ?? row.frame))
      DispatchQueue.main.async { [self] in
        MainActor.assumeIsolated { ticks[index].underlayBottom = slice.underlay?.frame.maxY }
      }
    }
  }

  /// The underlay placed in one frame stands on screen in the next, where the row has moved on: while the row moves
  /// down, the underlay's bottom must reach the row's top as the next frame draws it, or the list shows through above
  /// the row for that frame. Pairs whose frames are more than 25 ms apart (a dropped frame) are left out. Returns the
  /// report lines, how many pairs were checked and the uncovered ones.
  private static func coverage(_ ticks: [Tick], name: String) -> (report: [String], pairs: Int, gaps: [String]) {
    var report: [String] = []
    var gaps: [String] = []
    var pairs = 0
    for (index, now) in ticks.enumerated() {
      let next = index + 1 < ticks.count ? ticks[index + 1] : nil
      let line = String(
        format: "UNDERLAY|%@|%d|t=%.4f|row %.1f…%.1f|underlay bottom %@", name, index, now.time, now.row.minY,
        now.row.maxY, now.underlayBottom.map { String(format: "%.1f", $0) } ?? "-")
      report.append(line)
      guard let next, let bottom = now.underlayBottom, next.row.minY > now.row.minY + 0.5,
            next.time - now.time <= 0.025
      else { continue }
      pairs += 1
      if bottom < next.row.minY - 0.5 {
        gaps.append(String(format: "frame %d: underlay bottom %.1f, row top next frame %.1f (%.1f pt open)", index,
                           bottom, next.row.minY, next.row.minY - bottom))
      }
    }
    print(report.joined(separator: "\n"))
    return (report, pairs, gaps)
  }

  /// Unfolding the first project with its last session selected: the folded card kept that row under its header, so
  /// on unfold the row slides three rows down at full speed while the rows above it fade in. In every display frame
  /// of the downward move the underlay placed in the frame before reaches the row's top: no strip of the list above
  /// the kept row.
  func testUnderlayCoversKeptRowMovingDownAtFullSpeed() throws {
    let (window, store, navigation) = try makeWindow(selected: "p1-d")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let cwd = "/Users/demo/p1"
    navigation.setProjectsCollapsed([cwd], collapsed: true)
    store.projectsToggled([cwd])
    ProjectTreeListTests.spin()
    let kept = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 1, section: 0)), "p1-d cell, folded")
    let slice = try XCTUnwrap(ProjectTreeListTests.views(TreeCardSliceView.self, in: kept).first)
    XCTAssertEqual(slice.slice.role, .bottom)
    let folded = kept.frame
    let recorder = TickRecorder(row: kept, slice: slice)
    recorder.start()
    withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: false)) {
      navigation.setProjectsCollapsed([cwd], collapsed: false)
      store.projectsToggled([cwd])
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    recorder.stop()
    print("UNDERLAY|list|row height \(folded.height)|moved \(kept.frame.minY - folded.minY)")
    XCTAssertGreaterThan(kept.frame.minY - folded.minY, folded.height * 2, "the kept row moved down")
    let result = Self.coverage(recorder.ticks, name: "list")
    XCTAssertGreaterThanOrEqual(result.pairs, 5, "frames of the downward move")
    XCTAssertEqual(result.gaps, [], result.report.joined(separator: "\n"))
  }

  /// The same at a length past the fixture's card: a card's last row 52 pt high slides 208 pt down under its header
  /// on the fold's curve (as it does when a card of five sessions unfolds around its last one). In every display frame
  /// of the move the underlay placed in the frame before reaches the row's top.
  func testUnderlayCoversLongMoveDownAtFullSpeed() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let list = UIView(frame: root.bounds)
    list.backgroundColor = Palette.box
    root.addSubview(list)
    func cell(_ role: TreeCardRole, y: CGFloat) -> (UICollectionViewCell, TreeCardSliceView) {
      let cell = UICollectionViewCell(frame: CGRect(x: 0, y: y, width: 320, height: 52))
      let slice = TreeCardSliceView(frame: cell.contentView.bounds)
      slice.slice = TreeCardSlice(
        role: role, cardID: "p", bottomReach: role.roundsBottom ? SessionListMetrics.cardBottomPadding : 0,
        active: true, besideDetail: true)
      cell.contentView.addSubview(slice)
      list.addSubview(cell)
      return (cell, slice)
    }
    _ = cell(.top, y: 40)
    let (row, slice) = cell(.bottom, y: 92)
    list.layoutIfNeeded()
    let recorder = TickRecorder(row: row, slice: slice)
    recorder.start()
    let curve = TreeCardMetrics.foldCurve
    var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
    curve.getControlPoint(at: 1, values: &c1)
    curve.getControlPoint(at: 2, values: &c2)
    let animator = UIViewPropertyAnimator(
      duration: TreeCardMetrics.foldDuration, controlPoint1: CGPoint(x: CGFloat(c1[0]), y: CGFloat(c1[1])),
      controlPoint2: CGPoint(x: CGFloat(c2[0]), y: CGFloat(c2[1]))) { row.frame.origin.y = 300 }
    animator.startAnimation()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    recorder.stop()
    let result = Self.coverage(recorder.ticks, name: "long")
    XCTAssertGreaterThanOrEqual(result.pairs, 5, "frames of the downward move")
    XCTAssertEqual(result.gaps, [], result.report.joined(separator: "\n"))
    ProjectTreeListTests.spin()
    XCTAssertNil(slice.underlay, "the underlay goes once the row rests")
  }

  /// A card that folds moves every card below it, header and rows together: no row of those cards moves inside its
  /// card, so none of them raises an underlay. An underlay there is placed from the frame before (the display link reads
  /// the presentation of the frame on screen and the list draws the next one), so it trails its card by the frame's
  /// move and fills the gap above or below the card: in the first frames of a fold the gaps between all the cards
  /// below close and the cards blink into one slab. At full speed, in the first frames of folds and unfolds of the
  /// first project, no slice copy stands in the collection view and the gap under every header from the third card
  /// on (the second card's header slides over the folding card's fading rows) stays the box.
  func testFoldMovesCardsBelowWithoutUnderlay() throws {
    let (window, store, navigation) = try makeWindow(selected: "p7-a")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let cwd = "/Users/demo/p1"
    let excluded: Set<String> = [cwd, "/Users/demo/p2"]
    var underlays: [String] = []
    var gaps: [String] = []
    var gapsChecked = 0
    for (cycle, delay) in [0.016, 0.03, 0.045, 0.06, 0.08, 0.1, 0.13].enumerated() {
      for collapse in [true, false] {
        let start = Date()
        withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: false)) {
          navigation.setProjectsCollapsed([cwd], collapsed: collapse)
          store.projectsToggled([cwd])
        }
        RunLoop.main.run(until: start.addingTimeInterval(delay))
        let phase = "\(collapse ? "fold" : "unfold") \(cycle) at \(delay) s"
        let copies = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }
        if !copies.isEmpty { underlays.append("\(phase): \(copies.count)") }
        let pixels = Pixels(Self.render(window))
        let visible = list.convert(list.bounds, to: window).inset(by: list.adjustedContentInset)
        for case let cell as UICollectionViewCell in list.subviews where !cell.isHidden {
          guard let slice = TreeCardSliceView.sliceView(in: cell)?.slice, slice.role.roundsTop,
                !excluded.contains(slice.cardID), slice.topInset > SessionListMetrics.cardBottomPadding + 2
          else { continue }
          let frame = Self.shown(cell, in: list)
          let top = frame.minY + SessionListMetrics.cardBottomPadding + 1, bottom = frame.minY + slice.topInset - 1
          guard top >= visible.minY, bottom <= visible.maxY else { continue }
          let runs = Self.column(pixels, x: frame.minX + TreeCardMetrics.leading + 20, from: top, to: bottom)
          gapsChecked += 1
          if runs.contains(where: { $0.0 != "b" }) { gaps.append("\(phase) \(slice.cardID): \(Self.describe(runs))") }
        }
        ProjectTreeListTests.spin()
      }
    }
    XCTAssertGreaterThanOrEqual(gapsChecked, 10, "gaps on screen during the folds")
    XCTAssertEqual(underlays, [], "no underlay in cards that only move")
    XCTAssertEqual(gaps, [], "gaps between the cards below stay the box")
  }

  /// Folding a card leaves the gap under it clean: the rows it takes away must not cross the gap between its folded
  /// bottom (its header plus the card's bottom padding) and the top of the card below while that card slides up. A
  /// row fading in place there draws its text and its slice of the card over the gap, so the gap blinks shut under the
  /// folding card; so does an underlay raised by a card below that only moves, read in the move's first frame while
  /// the list still sets its cells' places. The first project folds by the header's gesture
  /// (`ProjectTreeRows.toggle`) at full speed with no
  /// row of it kept (the selection is in another card); one fold per sample, rendered once at each delay. In every
  /// sample, pixel columns across the whole card width show only the box between the folded bottom and the next card.
  /// The frames go to `fold-gap-<ms>.png`, the samples' times and gaps to `fold-gap.txt`.
  func testFoldLeavesGapUnderCardClean() throws {
    let (window, store, navigation) = try makeWindow(selected: "p7-a")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let cwd = "/Users/demo/p1"
    func header(_ cardID: String) -> UICollectionViewCell? {
      list.subviews.compactMap { $0 as? UICollectionViewCell }.first { cell in
        guard !cell.isHidden, let slice = TreeCardSliceView.sliceView(in: cell)?.slice else { return false }
        return slice.cardID == cardID && slice.role.roundsTop
      }
    }
    var dirty: [String] = []
    var report: [String] = []
    var checked = 0
    var midMove = 0
    for delay in [0.016, 0.03, 0.045, 0.06, 0.08, 0.09, 0.1, 0.13, 0.18, 0.27, 0.36] {
      let start = Date()
      ProjectTreeRows.toggle(
        [cwd], collapse: true, gesture: .project, navigation: navigation, store: store, anchor: TreeListAnchor(),
        reduceMotion: false)
      RunLoop.main.run(until: start.addingTimeInterval(delay))
      let elapsed = Date().timeIntervalSince(start)
      let image = Self.render(window)
      let pixels = Pixels(image)
      let folding = try XCTUnwrap(header(cwd), "first header")
      let next = try XCTUnwrap(header("/Users/demo/p2"), "second header")
      let nextInset = TreeCardSliceView.sliceView(in: next)?.slice.topInset ?? 0
      let card = Self.shown(folding, in: list)
      let visible = list.convert(list.bounds, to: window).inset(by: list.adjustedContentInset)
      let top = max(card.maxY + SessionListMetrics.cardBottomPadding + 1, visible.minY)
      let bottom = min(Self.shown(next, in: list).minY + nextInset - 1, visible.maxY)
      if abs(next.frame.minY - (next.layer.presentation()?.frame ?? next.frame).minY) >= 1 { midMove += 1 }
      Self.write(image, "fold-gap-\(Int((delay * 1000).rounded()))")
      let underlays = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }.count
      let phase = String(
        format: "fold at %.3f s (asked %.3f s), gap %.1f…%.1f, underlays %d", elapsed, delay, top, bottom, underlays)
      let dirtyBefore = dirty.count
      defer { report.append("FOLDGAP|\(phase)|dirty columns \(dirty.count - dirtyBefore)") }
      if bottom > top {
        let minX = card.minX + TreeCardMetrics.leading + 3, maxX = card.maxX - TreeCardMetrics.trailing - 3
        for x in stride(from: minX, through: maxX, by: 6) {
          checked += 1
          let runs = Self.column(pixels, x: x, from: top, to: bottom)
          if runs.contains(where: { $0.0 != "b" }) {
            dirty.append("\(phase) x=\(Int(x)): \(Self.describe(runs))")
          }
        }
      }
      ProjectTreeListTests.spin()
      navigation.setProjectsCollapsed([cwd], collapsed: false)
      store.projectsToggled([cwd])
      ProjectTreeListTests.spin()
    }
    print(report.joined(separator: "\n"))
    if let dir = ProcessInfo.processInfo.environment["RAROG_LIST_SNAPSHOT_DIR"] {
      try? report.joined(separator: "\n").write(
        to: URL(filePath: dir, directoryHint: .isDirectory).appending(path: "fold-gap.txt"), atomically: true,
        encoding: .utf8)
    }
    XCTAssertGreaterThanOrEqual(midMove, 3, "samples while the card below slides up")
    XCTAssertGreaterThan(checked, 100, "columns through the gap")
    XCTAssertEqual(dirty.prefix(40).joined(separator: "\n"), "", "\(dirty.count) dirty columns in the gap")
  }

  /// Scrolling moves no row inside its card: the list reuses cells, setting a reused cell's position outside any
  /// animation while its content still shows the previous row. No underlay may appear then; one that does starts at
  /// the old row's header or at the list's top and paints the card over the gaps between cards, so the whole column
  /// blinks in the card colour while the list scrolls. Every step of a scroll through the whole list leaves no slice
  /// copy in the collection view, and the gap under every header on screen stays the box.
  func testScrollRaisesNoUnderlay() throws {
    let (window, _, _) = try makeWindow(selected: "p7-a")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: false)
    ProjectTreeListTests.spin()
    var underlays: [String] = []
    var gaps: [String] = []
    var gapsChecked = 0
    let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
    for (step, down) in (Array(repeating: true, count: 60) + Array(repeating: false, count: 60)).enumerated() {
      let y = min(end, max(-list.adjustedContentInset.top, list.contentOffset.y + (down ? 37 : -37)))
      list.setContentOffset(CGPoint(x: list.contentOffset.x, y: y), animated: false)
      list.layoutIfNeeded()
      let copies = list.subviews.filter { $0 is TreeCardSliceView && !$0.isHidden }
      if !copies.isEmpty { underlays.append("step \(step): \(copies.map { $0.frame.debugDescription })") }
      CATransaction.flush()
      let pixels = Pixels(Self.render(window))
      let visible = list.convert(list.bounds, to: window).inset(by: list.adjustedContentInset)
      for case let cell as UICollectionViewCell in list.subviews where !cell.isHidden {
        guard let slice = TreeCardSliceView.sliceView(in: cell)?.slice, slice.role.roundsTop,
              slice.topInset > SessionListMetrics.cardBottomPadding + 2
        else { continue }
        let frame = cell.convert(cell.bounds, to: window)
        // The gap's part below the card above (which reaches its bottom padding into it) and above this card.
        let top = frame.minY + SessionListMetrics.cardBottomPadding + 1, bottom = frame.minY + slice.topInset - 1
        guard top >= visible.minY, bottom <= visible.maxY else { continue }
        let runs = Self.column(pixels, x: frame.minX + TreeCardMetrics.leading + 20, from: top, to: bottom)
        gapsChecked += 1
        if runs.contains(where: { $0.0 != "b" }) { gaps.append("step \(step) \(slice.cardID): \(Self.describe(runs))") }
      }
    }
    XCTAssertGreaterThan(gapsChecked, 20, "gaps on screen while scrolling")
    XCTAssertEqual(underlays, [], "no underlay while the list scrolls")
    XCTAssertEqual(gaps, [], "gaps stay the box while the list scrolls")
  }

  /// The list swipes a row inside its own spring animation, so the card's stand-in enters the list inside that
  /// animation. Its card must show the card's fill from the swipe's first frame: a copy whose colours animate in
  /// (from clear, or from the colour it resolved outside the window) shows the box or a wrong colour in the strip the
  /// row uncovers for a fifth of a second, and the row blinks at the start of every swipe. The selected row moves
  /// toward its trailing edge (the leading actions); at every sample a pixel 3 pt into the card, at the row's resting
  /// place, has the card's fill.
  func testSwipeStandInShowsCardFillFromFirstFrame() throws {
    let (window, _, _) = try makeWindow(selected: "p1-b")
    defer { window.isHidden = true }
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    let cell = try XCTUnwrap(list.cellForItem(at: IndexPath(item: 2, section: 0)), "p1-b cell")
    let guide = try XCTUnwrap(ProjectTreeListTests.views(TreeGuideLineView.self, in: cell).first, "swipe watch")
    let slice = try XCTUnwrap(ProjectTreeListTests.views(TreeCardSliceView.self, in: cell).first, "card slice")
    let fill = Self.rgb(PaletteTokens.treeCard(active: slice.slice.active, on: PaletteTokens.box).dark)
    let rest = cell.convert(cell.bounds, to: window)
    let point = CGPoint(x: rest.minX + TreeCardMetrics.leading + 3, y: rest.midY)
    func read() -> [Int] {
      let pixels = Pixels(Self.render(window))
      return pixels.rgb(Int(point.x * pixels.scale), Int(point.y * pixels.scale))
    }
    XCTAssertLessThanOrEqual(Self.distance(read(), fill), 2, "card fill at rest")
    guide.readSwiped = { _ in true }
    defer { guide.readSwiped = { _ in false } }
    let start = Date()
    UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0) {
      cell.layer.position.x += 80
    }
    let standIn = try XCTUnwrap(guide.cardStandIn, "card stand-in once the cell moves")
    let animated = [standIn, standIn.box, standIn.box.subviews.first].compactMap { $0 }
      .flatMap { $0.layer.animationKeys() ?? [] }
    XCTAssertEqual(animated, [], "nothing in the stand-in animates in")
    var off: [String] = []
    for delay in [0.005, 0.02, 0.05, 0.08, 0.12, 0.18, 0.3] {
      RunLoop.main.run(until: start.addingTimeInterval(delay))
      let found = read()
      if Self.distance(found, fill) > 2 { off.append("\(delay) s: \(found)") }
    }
    XCTAssertEqual(off, [], "card fill \(fill) at the row's resting place in every frame of the swipe")
  }

  /// The phone's stacked list stands on its own ground and clips its cells: each to its bounds, the list's first cell
  /// to the list's own, wider top corners. A card's last row reaches the card's rounded bottom below its cell, into
  /// the gap above the next card, and the first card's top corners lie in the list's first cell; nothing may cover or
  /// cut either, or the bottom corners start to round and end in a flat cut, and the first card's top corners take
  /// the list's wider curve, off-centre on the leading side. On the phone list, with the first card active (its rim
  /// drawn), a pixel column through the middle of every card on screen shows the card fill from the last row's cell
  /// bottom down to the card's bottom edge and from a header's top edge down into the card, a pixel row 1 pt under
  /// the last row's cell shows the fill across the card between its corners' curves, and a pixel row 6 pt under a
  /// header's top edge reaches the fill as soon on the trailing side as on the leading side, within the card's own
  /// corner. The same holds after the list scrolls down and back, with its cells reused, after a finger has been down
  /// on the rows (the list updates a highlighted cell and sets its clip again), and after a project folds and unfolds
  /// (the list gives the cells their places again, and the clip with them). The frames go to
  /// `phone-cards-<phase>.png`.
  func testPhoneCardEdgesAreWhole() throws {
    let store = try ProjectTreeListTests.store()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIHostingController(rootView: NavigationStack {
      SessionListView(store: store, navigation: navigation, memory: ConnectionMemory(), besideDetail: false)
    })
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    navigation.detail = .session("p1-a")
    navigation.noteSessionVisit(store.state)
    navigation.detail = nil
    ProjectTreeListTests.spin()
    let list = try XCTUnwrap(
      ProjectTreeListTests.views(UICollectionView.self, in: window).first { $0.numberOfSections > 0 })
    var cut: [String] = []
    var bottoms = 0, tops = 0
    func check(_ phase: String) {
      let image = Self.render(window)
      Self.write(image, "phone-cards-\(phase)")
      let pixels = Pixels(image)
      let visible = list.convert(list.bounds, to: window).inset(by: list.adjustedContentInset)
      let pixel = 1 / pixels.scale
      func runs(x: CGFloat, from top: CGFloat, to bottom: CGFloat) -> [(Character, Int)] {
        Self.column(pixels, x: x, from: top, to: bottom, ground: PaletteTokens.listPhone)
      }
      for case let cell as UICollectionViewCell in list.subviews where !cell.isHidden {
        guard let slice = TreeCardSliceView.sliceView(in: cell)?.slice, !slice.cardID.isEmpty else { continue }
        let frame = cell.convert(cell.bounds, to: window)
        let minX = frame.minX + TreeCardMetrics.leading, maxX = frame.maxX - TreeCardMetrics.trailing
        let name = "\(phase) \(slice.cardID)\(slice.active ? " (active)" : "")"
        if slice.role.roundsBottom, slice.bottomReach > 2 {
          let top = frame.maxY - 2, bottom = frame.maxY + slice.bottomReach - pixel
          guard top >= visible.minY, bottom <= visible.maxY else { continue }
          bottoms += 1
          let middle = runs(x: (minX + maxX) / 2, from: top, to: bottom)
          if middle.contains(where: { $0.0 != "c" }) { cut.append("bottom of \(name): \(Self.describe(middle))") }
          for x in stride(from: minX + Radius.card * 1.5, through: maxX - Radius.card * 1.5, by: 8) {
            let row = runs(x: x, from: frame.maxY + 1, to: frame.maxY + 1 + pixel)
            if row.contains(where: { $0.0 != "c" }) { cut.append("bottom row of \(name) at x=\(Int(x))") }
          }
        }
        if slice.role.roundsTop {
          let top = frame.minY + slice.topInset + 2 * pixel, bottom = top + 6
          guard top >= visible.minY, bottom <= visible.maxY else { continue }
          tops += 1
          let middle = runs(x: (minX + maxX) / 2, from: top, to: bottom)
          if middle.contains(where: { $0.0 != "c" }) { cut.append("top of \(name): \(Self.describe(middle))") }
          // The card's own corner has taken under 4 pt of this row on either side; the list's corner on its first
          // cell takes over 9 pt of it at the cell's trailing edge and less on the leading side, where the card
          // starts inside the cell.
          let y = frame.minY + slice.topInset + 6
          let leading = Self.cornerInset(pixels, y: y, from: minX, toward: 1)
          let trailing = Self.cornerInset(pixels, y: y, from: maxX - pixel, toward: -1)
          if abs(leading - trailing) > 1 || CGFloat(max(leading, trailing)) > 6 * pixels.scale {
            cut.append(
              "top corners of \(name): fill \(leading) px from the leading edge, \(trailing) px from the trailing")
          }
        }
      }
    }
    check("start")
    for y in [600, 1200, 0] as [CGFloat] {
      list.setContentOffset(CGPoint(x: list.contentOffset.x, y: y - list.adjustedContentInset.top), animated: false)
      list.layoutIfNeeded()
      ProjectTreeListTests.spin()
    }
    check("scrolled")
    // A finger down and up on every row: the list highlights the cell and updates it for the state.
    for case let cell as UICollectionViewCell in list.subviews where !cell.isHidden {
      cell.isHighlighted = true
      cell.isHighlighted = false
    }
    ProjectTreeListTests.spin()
    check("touched")
    for collapse in [true, false] {
      withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: false)) {
        navigation.setProjectsCollapsed(["/Users/demo/p1"], collapsed: collapse)
        store.projectsToggled(["/Users/demo/p1"])
      }
      ProjectTreeListTests.spin()
      ProjectTreeListTests.spin()
    }
    check("refolded")
    XCTAssertGreaterThanOrEqual(bottoms, 8, "card bottoms on screen")
    XCTAssertGreaterThanOrEqual(tops, 12, "card tops on screen")
    XCTAssertEqual(cut.prefix(20).joined(separator: "\n"), "", "card edges whole on the phone list")
  }

  /// The swipe stand-in and the underlay are copies of a slice inserted into the list: they take the list's theme,
  /// also when it changes while they stand (swipe actions open, the system switches to light).
  func testStandInFollowsThemeChange() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = UIViewController()
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    let root = try XCTUnwrap(window.rootViewController?.view)
    let slice = TreeCardSliceView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
    slice.slice = TreeCardSlice(role: .single, cardID: "p", active: true, besideDetail: true)
    root.addSubview(slice)
    let copy = slice.standInCopy()
    copy.frame = CGRect(x: 0, y: 100, width: 300, height: 60)
    root.addSubview(copy)
    func read() throws -> (fill: [Int], rim: [CGFloat]) {
      root.layoutIfNeeded()
      let card = try XCTUnwrap(copy.box.subviews.first)
      let image = UIGraphicsImageRenderer(bounds: copy.bounds).image { copy.layer.render(in: $0.cgContext) }
      let pixels = Pixels(image)
      let fill = pixels.rgb(pixels.width / 2, pixels.height / 2)
      return (fill, Self.srgb(try XCTUnwrap(card.layer.borderColor)))
    }
    func rim(_ style: UIUserInterfaceStyle) -> [CGFloat] {
      Self.srgb(Palette.activeCardRim.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).cgColor)
    }
    func close(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
      a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 0.01 }
    }
    let card = PaletteTokens.treeCard(active: true, on: PaletteTokens.box)
    let dark = try read()
    XCTAssertLessThanOrEqual(Self.distance(dark.fill, Self.rgb(card.dark)), 2, "dark fill \(dark.fill)")
    XCTAssertTrue(close(dark.rim, rim(.dark)), "dark rim \(dark.rim)")
    window.overrideUserInterfaceStyle = .light
    ProjectTreeListTests.spin()
    XCTAssertEqual(copy.traitCollection.userInterfaceStyle, .light)
    let light = try read()
    XCTAssertLessThanOrEqual(Self.distance(light.fill, Self.rgb(card.light)), 2, "light fill \(light.fill)")
    XCTAssertTrue(close(light.rim, rim(.light)), "light rim \(light.rim)")
  }
}
