import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The consent card's footer and frame. Allow, Deny and "always" stand in one row when they fit; otherwise "always"
/// drops whole to the next row from the left while Allow and Deny stay together. "Always" never stands right beside
/// Allow: Deny is between them, at the pair's gap. A render of the real `PermissionCardView` in the dark theme with
/// the transcript cell's margin (16 pt); positions read from pixels in the token colors. With
/// `RAROG_CARD_SNAPSHOT_DIR` (`TEST_RUNNER_RAROG_CARD_SNAPSHOT_DIR` under `xcodebuild`) it writes PNGs. Owner: cards.
@MainActor
final class PermissionCardTileTests: XCTestCase {
  /// The path as `AlwaysLabelParts` shortens it: the button shows the same text as with the full macOS temporary
  /// directory.
  static let readGrant =
    "Yes, allow reading from $TMPDIR/rarog-telefon-probe.NnFcpp from this project"
  static let short = "Yes, and don’t ask again for: cd *"
  static let margin: CGFloat = 16
  /// The gap between the buttons of a risky card (`CardFooter` spacing).
  static let riskyPairGap: CGFloat = 24
  /// The fill of the "always" button: the field card's control fill.
  static let alwaysFill = PaletteTokens.ctlField.dark

  func testAlwaysButtonJoinsThePairWhenItFits() async throws {
    let cases: [(label: String, width: CGFloat, oneRow: Bool, name: String)] = [
      (Self.short, 700, true, "karta-zawsze-w-rzedzie-ciemny"),
      (Self.readGrant, 390, false, "karta-zawsze-odczyt-ciemny"),
      (Self.short, 390, false, "karta-zawsze-krotka-ciemny"),
    ]
    for item in cases {
      let name = item.name
      let bitmap = try await Self.render(view: Self.view(Self.card(always: item.label)), name: name, width: item.width)
      let size = bitmap.size
      let allow = try XCTUnwrap(bitmap.box(of: PaletteTokens.run.dark), "\(name): Allow on the work green")
      // Deny in Allow's row, right of it; no red under the pair (the eyebrow stands above it).
      let row = CGRect(x: allow.maxX, y: allow.minY, width: size.width - allow.maxX, height: allow.height)
      let deny = try XCTUnwrap(bitmap.box(of: PaletteTokens.err.dark, in: row), "\(name): Deny in Allow's row")
      XCTAssertGreaterThanOrEqual(deny.minX - allow.maxX, Self.riskyPairGap - 1, "\(name): the risky pair's gap")
      let below = CGRect(x: 0, y: allow.maxY + 1, width: size.width, height: size.height - allow.maxY - 1)
      XCTAssertNil(bitmap.box(of: PaletteTokens.err.dark, in: below), "\(name): Deny does not drop under the pair")
      // The footer only, above the card's bottom corners: the command's anti-aliased text above and the corner arcs
      // of the edge below pass through the button's gray; under the card stands the cell's 8 pt gap.
      let inset = Self.margin + 6
      let top = allow.minY - 2
      let inside = CGRect(
        x: inset, y: top, width: size.width - 2 * inset, height: size.height - top - 8 - Radius.field)
      let always = try XCTUnwrap(
        bitmap.box(of: Self.alwaysFill, in: inside, tolerance: 1), "\(name): the always button")
      if item.oneRow {
        XCTAssertLessThan(always.minY, allow.maxY, "\(name): always in the pair's row")
        XCTAssertGreaterThanOrEqual(
          always.minX - deny.maxX, Self.riskyPairGap - 1, "\(name): always after Deny at the pair's gap")
      } else {
        XCTAssertGreaterThan(always.minY, allow.maxY + 4, "\(name): always in its own row")
        XCTAssertEqual(always.minX, allow.minX, accuracy: 2, "\(name): always from the left, like Allow")
      }
      if item.label == Self.short {
        XCTAssertLessThan(always.width, size.width * 0.75, "\(name): as wide as its text, not the whole card")
      }
    }
  }

  /// The card takes the message field's colors without its glass: the field card's solid color, opaque in both
  /// themes, and the field's `border` edge in both themes and with Increase Contrast.
  func testCardTakesTheFieldColors() async throws {
    for style in [UIUserInterfaceStyle.dark, .light] {
      let theme = style == .dark ? "dark" : "light"
      for contrast in [UIAccessibilityContrast.normal, .high] {
        let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.accessibilityContrast = contrast }
        let fill = CardSurface.fill.resolvedColor(with: traits)
        XCTAssertEqual(fill, Palette.glassCardSolid.resolvedColor(with: traits), "\(theme): the field card's color")
        var alpha: CGFloat = 0
        fill.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 1, "\(theme): opaque")
        XCTAssertEqual(
          CardSurface.edge.resolvedColor(with: traits), Palette.border.resolvedColor(with: traits),
          "\(theme), contrast \(contrast == .high): the edge")
      }
    }
    // Drawn in the dark theme: Allow and the command block stand on the card's color.
    let bitmap = try await Self.render(Self.card(always: Self.short), name: "karta-kolor-ciemny")
    XCTAssertNotNil(bitmap.box(of: PaletteTokens.run.dark), "Allow drawn on the card")
    XCTAssertNotNil(bitmap.box(of: PaletteTokens.glassCard.dark, tolerance: 1), "the card's color drawn")
  }

  /// Ryzykowna karta z poleceniem i opcją „zawsze”, bez zegara (render bez upływu czasu). Nazwa narzędzia spoza
  /// listy strażnika źródeł (`SourceGuardTests`); przy `risky` i tak nie trafia do eyebrow.
  static let toolName = "Edit"

  static func card(always: String) -> PermissionCardModel {
    PermissionCardModel(
      permId: "p1", sessionId: "s1",
      eyebrow: UICopy.permissionEyebrow(toolName: toolName, risky: true, plan: false),
      toolName: toolName, risky: true, plan: false, cwd: "~/Projects/ACME/rarog",
      command: "ls -la /private/tmp/folders/xx/xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx/T/rarog-telefon-probe.NnFcpp",
      commandSyntax: [], createdAt: nil, canAllow: true, screen: nil, cliDialog: nil, phase: .idle, error: nil,
      lockedReason: nil, alwaysLabel: always, note: nil)
  }

  /// Karta w oknie sceny apki o szerokości iPhone'a, bez safe area, w ciemnym motywie — jak
  /// `PendingMediaRowTests.render`: rysuje warstwa, a gdy wyjdzie pusta, hierarchia widoków.
  static func render(_ card: PermissionCardModel, name: String) async throws -> PendingMediaRowTests.Bitmap {
    try await render(view: view(card), name: name)
  }

  static func view(_ card: PermissionCardModel) -> PermissionCardView {
    PermissionCardView(card: card, decide: { _ in })
  }

  /// Any decision card at the iPhone width (or `width`), the same way (the live dialog card in
  /// `LiveDialogCardViewTests`).
  static func render(view: some View, name: String, width: CGFloat = 390) async throws -> PendingMediaRowTests.Bitmap {
    let host = UIHostingController(rootView: view.padding(.horizontal, margin))
    host.safeAreaRegions = []
    host.view.backgroundColor = Palette.background
    host.overrideUserInterfaceStyle = .dark
    // Apka-gospodarz testów bywa bez podłączonej sceny (zmierzone na świeżym symulatorze): wtedy okno
    // bez sceny — warstwa rysuje się i tak, jak w `PendingMediaRowTests.render`.
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
    window.frame = CGRect(x: 0, y: 0, width: width, height: 1000)
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    host.view.frame = window.bounds
    host.view.layoutIfNeeded()
    // Blok komendy dostaje wysokość w drugim przebiegu (`onGeometryChange`); do tego czasu przewijanie bierze całe
    // okno, więc wysokość karty mierzy się dopiero po nim.
    try await Task.sleep(for: .milliseconds(150))
    let fitted = host.sizeThatFits(in: CGSize(width: width, height: 1000))
    window.frame = CGRect(x: 0, y: 0, width: width, height: ceil(fitted.height))
    host.view.frame = window.bounds
    host.view.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    host.view.layoutIfNeeded()
    let renderer = UIGraphicsImageRenderer(bounds: host.view.bounds)
    var image = renderer.image { context in host.view.layer.render(in: context.cgContext) }
    if let drawn = PendingMediaRowTests.Bitmap(image), drawn.alpha(atX: 1, y: 1) == 0 {
      image = renderer.image { _ in _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
    }
    if let dir = ProcessInfo.processInfo.environment["RAROG_CARD_SNAPSHOT_DIR"], !dir.isEmpty {
      try XCTUnwrap(image.pngData()).write(to: URL(filePath: dir).appending(path: "\(name).png"))
    }
    return try XCTUnwrap(PendingMediaRowTests.Bitmap(image), "\(name): bitmapa")
  }
}

extension PendingMediaRowTests.Bitmap {
  /// Prostokąt (w punktach) obejmujący piksele w kolorze `hex` (± `tolerance` na kanał) w kadrze; `nil` = żadnego.
  func box(of hex: UInt32, in frame: CGRect? = nil, tolerance: Int = 12) -> CGRect? {
    let target = [Int((hex >> 16) & 0xFF), Int((hex >> 8) & 0xFF), Int(hex & 0xFF)]
    let scale = Double(width) / size.width
    let area = frame ?? CGRect(origin: .zero, size: size)
    let x0 = max(0, Int(area.minX * scale)), x1 = min(width, Int(area.maxX * scale))
    let y0 = max(0, Int(area.minY * scale)), y1 = min(height, Int(area.maxY * scale))
    guard x1 > x0, y1 > y0 else { return nil }
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    for y in y0..<y1 {
      for x in x0..<x1 {
        let index = (y * width + x) * 4
        guard (0..<3).allSatisfy({ abs(Int(bytes[index + $0]) - target[$0]) <= tolerance }) else { continue }
        minX = min(minX, x)
        maxX = max(maxX, x)
        minY = min(minY, y)
        maxY = max(maxY, y)
      }
    }
    guard maxX >= 0 else { return nil }
    return CGRect(
      x: Double(minX) / scale, y: Double(minY) / scale,
      width: Double(maxX - minX + 1) / scale, height: Double(maxY - minY + 1) / scale)
  }
}
