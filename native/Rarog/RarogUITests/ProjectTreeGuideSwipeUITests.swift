import UIKit
import XCTest

/// The project card stays in place while an agent row is swiped (swipe actions: right = read toggle, left = close).
/// UIKit moves the whole list cell, so a card slice drawn in the row content would travel with the row. Checked on
/// real screenshots: a pixel column 6 pt into the card, clear of the row's dot and plate, keeps the card colour across
/// the row height at rest, with the read toggle open (the row moved right, the column uncovered) and after the row
/// settles from either side. The leading pill stands next to the row's plate with the same gap as the trailing pill
/// (`TreeSwipeActionsShift`).
///
/// Screenshots of the row at rest and of the open actions go to `RAROG_SCREENSHOT_DIR` when it is set
/// (`karta-<name>.png`).
final class ProjectTreeGuideSwipeUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testCardStaysWhileRowIsSwiped() async throws {
    let port = try DemoServer.requirePort()
    let control = DemoControl(port: port)
    // An idle session joins the `rarog` project next to two demo agents: it has both swipe actions.
    let id = try await control.create("idle", label: "Prowadnica")
    let app = DemoServer.launch(port: port)
    DemoServer.pair(app)
    XCTAssertTrue(DemoServer.listShown(app), "session list")
    DemoServer.hideKeyboard(app)
    XCTAssertTrue(DemoServer.row(app, id).waitForAppearance(timeout: 15), "idle session on the list")
    let row = DemoServer.reveal(app, id)
    XCTAssertTrue(row.exists, "idle session revealed")
    DemoServer.waitUntilStill(row)
    let frame = row.frame
    let rest = CardProbe(app.screenshot(), row: frame)
    let card = try XCTUnwrap(rest.findCard(), "card column in the row at rest: \(frame)")
    print("card: column \(card.column) px, colour \(card.colour), column background \(card.background), row \(frame)")
    try check(app, card, row: frame, name: "spoczynek")

    let origin = app.coordinate(withNormalizedOffset: .zero)
    func drag(from x: CGFloat, by dx: CGFloat) {
      origin.withOffset(CGVector(dx: x, dy: frame.midY)).press(
        forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: x + dx, dy: frame.midY)),
        withVelocity: 150, thenHoldForDuration: 0.5)
    }

    // Left: the close action opens on the right, the row moves ~80 pt left (its content then covers the card's
    // leading column, so the card is checked once the row is back).
    let close = app.buttons["Zamknij panel w herdr"].firstMatch
    drag(from: frame.midX, by: -80)
    XCTAssertTrue(close.waitForAppearance(timeout: 5), "close action open")
    sleep(1)
    // The system keeps its own gap between the trailing pill and the row's cell (the card ends at the cell's edge).
    let trailingGap = close.frame.minX - row.frame.maxX
    print("swipe: trailing pill \(close.frame), cell \(row.frame), gap \(trailingGap) pt")
    // Icon-only pill: the row moves ~80 pt, not ~196 pt with the label inside the pill (a short title left the screen).
    XCTAssertLessThanOrEqual(frame.minX - row.frame.minX, Self.maxSwipeShift, "row shift with the close action open")
    origin.withOffset(CGVector(dx: frame.minX + frame.width * 0.3, dy: frame.midY)).tap()
    DemoServer.waitUntilStill(row)
    try check(app, card, row: frame, name: "po-lewo")

    // Right: the read toggle opens on the left. Its pill stands next to the plate with the same gap as the trailing
    // pill; the card stays at the row's resting place in the strip the row uncovers.
    drag(from: frame.midX - 40, by: 80)
    sleep(1)
    try check(app, card, row: frame, name: "prawo")
    let read = app.buttons.matching(NSPredicate(format: "label IN %@", ["Przeczytane", "Nieprzeczytane"])).firstMatch
    XCTAssertTrue(read.exists, "read toggle open")
    let plate = row.frame.minX + Self.agentPlateInset
    let leadingGap = plate - read.frame.maxX
    print("swipe: leading pill \(read.frame), cell \(row.frame), plate from \(plate), gap \(leadingGap) pt")
    XCTAssertEqual(leadingGap, trailingGap, accuracy: 1.5, "leading pill next to the plate like the trailing one")
    XCTAssertGreaterThan(read.frame.minX, frame.minX + CardProbe.columnInset, "leading pill clear of the card column")
    XCTAssertLessThanOrEqual(row.frame.minX - frame.minX, Self.maxSwipeShift, "row shift with the read toggle open")

    // Closing animates the row back: every captured frame keeps the card in its column (the row's content moves
    // right of it).
    origin.withOffset(CGVector(dx: frame.maxX - 12, dy: frame.midY)).tap()
    var frames = 0
    let deadline = Date().addingTimeInterval(1.2)
    while Date() < deadline {
      XCTAssertNil(CardProbe(app.screenshot(), row: frame).mismatch(card), "frame \(frames) while the actions close")
      frames += 1
    }
    print("card: \(frames) frames checked while the read toggle closed")
    DemoServer.waitUntilStill(row)
    XCTAssertEqual(row.frame.minX, frame.minX, accuracy: 0.5, "row back at rest")

    // The list reuses its actions view: the trailing pill keeps its place after a leading swipe.
    drag(from: frame.midX, by: -80)
    XCTAssertTrue(close.waitForAppearance(timeout: 5), "close action open again")
    sleep(1)
    XCTAssertEqual(close.frame.minX - row.frame.maxX, trailingGap, accuracy: 1.5, "trailing pill after a leading swipe")
  }

  /// The agent's plate starts this far into its cell: `ProjectTreeRows.agentPlateInset` (the card 4 pt in, the plate
  /// 5 pt inside the card).
  private static let agentPlateInset: CGFloat = 9
  /// The furthest an open swipe action may move the row: an icon-only pill (60 pt) and the system's gaps.
  private static let maxSwipeShift: CGFloat = 100

  @MainActor
  private func check(_ app: XCUIApplication, _ card: CardProbe.Card, row: CGRect, name: String) throws {
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = "karta-\(name)"
    attachment.lifetime = .keepAlways
    add(attachment)
    if let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] {
      try screenshot.pngRepresentation.write(
        to: URL(filePath: path, directoryHint: .isDirectory).appending(path: "karta-\(name).png"))
    }
    XCTAssertNil(CardProbe(screenshot, row: row).mismatch(card), "card in place (\(name))")
  }
}

/// Pixels of an app screenshot around one list row: the card's column and its colour.
struct CardProbe {
  struct Card {
    let column: Int
    let colour: [Int]
    let background: [Int]
  }

  /// The probed column from the cell's leading edge: 6 pt into the card (which starts 4 pt in), before the plate.
  static let columnInset: CGFloat = 10

  private let bytes: [UInt8]
  private let width: Int
  private let height: Int
  private let scale: CGFloat
  private let row: CGRect

  init(_ screenshot: XCUIScreenshot, row: CGRect) {
    let image = screenshot.image
    let cg = image.cgImage!
    width = cg.width
    height = cg.height
    scale = CGFloat(cg.width) / image.size.width
    var buffer = [UInt8](repeating: 0, count: width * height * 4)
    buffer.withUnsafeMutableBytes { raw in
      let context = CGContext(
        data: raw.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    }
    bytes = buffer
    self.row = row
  }

  /// Sample heights down the row.
  private var samples: [Int] {
    [0.15, 0.35, 0.55, 0.75].map { Int(((row.minY + row.height * $0) * scale).rounded(.down)) }
  }

  private func pixel(_ x: Int, _ y: Int) -> [Int] {
    let offset = (y * width + x) * 4
    return [Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2])]
  }

  private static func distance(_ a: [Int], _ b: [Int]) -> Int {
    zip(a, b).map { abs($0 - $1) }.max() ?? 0
  }

  /// The card's column: one colour at every sample height, apart from the list's column 1 pt into the cell (before
  /// the card).
  func findCard() -> Card? {
    let x = Int(((row.minX + Self.columnInset) * scale).rounded(.down))
    let background = Int(((row.minX + 1) * scale).rounded(.down))
    let colours = samples.map { pixel(x, $0) }
    let backs = samples.map { pixel(background, $0) }
    let apart = zip(colours, backs).allSatisfy { Self.distance($0, $1) >= 4 }
    let same = colours.allSatisfy { Self.distance($0, colours[0]) <= 2 }
    return apart && same ? Card(column: x, colour: colours[0], background: backs[0]) : nil
  }

  /// `nil` when the card's column keeps the card colour at every sample height; otherwise what was there.
  func mismatch(_ card: Card) -> String? {
    let found = samples.map { pixel(card.column, $0) }
    let ok = found.allSatisfy { Self.distance($0, card.colour) <= 3 }
    return ok ? nil : "column \(card.column) px: \(found), card \(card.colour)"
  }
}
