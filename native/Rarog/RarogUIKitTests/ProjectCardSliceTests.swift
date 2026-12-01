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

  /// One pixel column, run-length encoded: `c` card (either card fill the view draws over the box), `b` the box,
  /// `d` darker than the card but not the box (a fading slice over the box), `o` anything else (text, rim).
  private static func column(
    _ pixels: Pixels, x: CGFloat, from top: CGFloat, to bottom: CGFloat
  ) -> [(Character, Int)] {
    let cards = [false, true].map { rgb(PaletteTokens.treeCard(active: $0, on: PaletteTokens.box).dark) }
    let box = rgb(PaletteTokens.box.dark)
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
