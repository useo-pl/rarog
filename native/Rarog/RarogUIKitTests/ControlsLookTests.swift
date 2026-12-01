@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Round icon buttons (`RoundIconButtonStyle`) and the `.ctl` pill (`PillLabel`): fill and ink per state in both
/// themes, and the drawn shape in the dark theme. The fills are opaque over their ground, so Reduce Transparency has
/// nothing to change here, and neither control reacts to Increase Contrast.
/// Owner: shared look.
@MainActor
final class ControlsLookTests: XCTestCase {
  private static let themes: [UIUserInterfaceStyle] = [.dark, .light]
  private static let grounds: [ControlGround] = [.box, .field, .window]

  private static func resolved(_ color: UIColor, _ style: UIUserInterfaceStyle) -> UIColor {
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
  }

  private static func contrast(_ a: UIColor, _ b: UIColor, _ style: UIUserInterfaceStyle) -> Double {
    JumpToBottomBarTests.contrast(resolved(a, style), resolved(b, style))
  }

  private static func glyph() -> some View { Label("Panel", systemImage: "sidebar.right") }

  // MARK: Round icon button

  /// A selected (open) circle stands on `ctlOn` with `text` ink, whatever the pointer or finger does; `text` keeps
  /// 7:1 there, which `muted2` would not.
  func testSelectedCircleStandsOnCtlOnWithTextInk() throws {
    for ground in Self.grounds {
      for style in Self.themes {
        for (hovered, pressed) in [(false, false), (true, false), (false, true)] {
          let look = RoundIconLook.resolve(ground: ground, selected: true, hovered: hovered, pressed: pressed)
          let name = "\(ground) \(style.rawValue) hovered=\(hovered) pressed=\(pressed)"
          XCTAssertEqual(Self.resolved(look.fill, style), Self.resolved(ground.selected, style), "\(name): fill")
          XCTAssertEqual(Self.resolved(look.ink, style), Self.resolved(Palette.text, style), "\(name): ink")
          XCTAssertGreaterThanOrEqual(Self.contrast(look.ink, look.fill, style), 7, name)
        }
      }
    }
    // The real style draws it: inside the circle, clear of the glyph, the selected fill; its corner is the ground.
    let pixels = try XCTUnwrap(HeaderChromeTests.render(
      Button {} label: { Self.glyph() }.buttonStyle(RoundIconButtonStyle(ground: .box, selected: true))))
    let inside = CGPoint(x: pixels.widthPoints / 2, y: (pixels.heightPoints - ControlMetrics.Icon.large) / 2 + 3)
    XCTAssertLessThanOrEqual(
      RenderedPixels.distance(pixels.color(at: inside), HeaderChromeTests.hex(Palette.ctlOnBox)), 2, "ctlOn drawn")
    XCTAssertLessThanOrEqual(RenderedPixels.distance(pixels.color(at: CGPoint(x: 0.5, y: 0.5)), pixels.background), 2)
  }

  /// At rest the circle stands on `ctl` with `muted` ink, and the glyph reads on it as a graphic (3:1).
  func testRestCircleStandsOnCtlWithMutedInk() throws {
    for ground in Self.grounds {
      for style in Self.themes {
        let look = RoundIconLook.resolve(ground: ground, selected: false, hovered: false, pressed: false)
        let name = "\(ground) \(style.rawValue)"
        XCTAssertEqual(Self.resolved(look.fill, style), Self.resolved(ground.rest, style), "\(name): fill")
        XCTAssertEqual(Self.resolved(look.ink, style), Self.resolved(Palette.muted, style), "\(name): ink")
        XCTAssertGreaterThanOrEqual(Self.contrast(look.ink, look.fill, style), 3, name)
      }
    }
    let pixels = try XCTUnwrap(HeaderChromeTests.render(
      Button {} label: { Self.glyph() }.buttonStyle(RoundIconButtonStyle(ground: .box))))
    let inside = CGPoint(x: pixels.widthPoints / 2, y: (pixels.heightPoints - ControlMetrics.Icon.large) / 2 + 3)
    let drawn = pixels.color(at: inside)
    XCTAssertLessThanOrEqual(RenderedPixels.distance(drawn, HeaderChromeTests.hex(Palette.ctlBox)), 2, "ctl drawn")
    XCTAssertGreaterThan(RenderedPixels.distance(drawn, pixels.background), 4, "the circle shows on the column")
  }

  /// The pointer and the finger light the glyph to `text` but keep the rest fill: hover never looks like a selection.
  func testHoverLightsInkButKeepsRestFill() throws {
    for ground in Self.grounds {
      for style in Self.themes {
        for (hovered, pressed) in [(true, false), (false, true)] {
          let look = RoundIconLook.resolve(ground: ground, selected: false, hovered: hovered, pressed: pressed)
          let selected = RoundIconLook.resolve(ground: ground, selected: true, hovered: false, pressed: false)
          let name = "\(ground) \(style.rawValue) hovered=\(hovered) pressed=\(pressed)"
          XCTAssertEqual(Self.resolved(look.ink, style), Self.resolved(Palette.text, style), "\(name): ink")
          XCTAssertEqual(Self.resolved(look.fill, style), Self.resolved(ground.rest, style), "\(name): fill")
          XCTAssertNotEqual(Self.resolved(look.fill, style), Self.resolved(selected.fill, style), "\(name): not selected")
        }
      }
    }
    func face(hovered: Bool) throws -> RenderedPixels {
      try XCTUnwrap(HeaderChromeTests.render(RoundIconFace(
        label: Self.glyph(), size: .large,
        look: .resolve(ground: .box, selected: false, hovered: hovered, pressed: false))))
    }
    let rest = try face(hovered: false)
    let hovered = try face(hovered: true)
    XCTAssertGreaterThan(
      hovered.brightestGray, rest.brightestGray + 20, "the glyph lights (\(rest.brightestGray) → \(hovered.brightestGray))")
  }

  /// Every size draws its circle at its diameter inside a target of at least 44 pt.
  func testEverySizeDrawsItsCircleInsideTheTarget() throws {
    let fill = HeaderChromeTests.hex(Palette.ctlBox)
    for size in RoundIconButtonStyle.Size.allCases {
      let pixels = try XCTUnwrap(HeaderChromeTests.render(RoundIconFace(
        label: Self.glyph(), size: size,
        look: .resolve(ground: .box, selected: false, hovered: false, pressed: false))))
      XCTAssertGreaterThanOrEqual(pixels.widthPoints, ControlMetrics.target, "\(size): target width")
      XCTAssertGreaterThanOrEqual(pixels.heightPoints, ControlMetrics.target, "\(size): target height")
      let row = pixels.height / 2
      let filled = (0..<pixels.width).filter { RenderedPixels.distance(pixels.pixel($0, row), fill) <= 3 }
      let first = try XCTUnwrap(filled.first, "\(size): circle")
      let last = try XCTUnwrap(filled.last, "\(size): circle")
      let span = CGFloat(last - first + 1) / pixels.scale
      XCTAssertEqual(span, size.diameter, accuracy: 1, "\(size): circle diameter")
    }
  }

  // MARK: Pill

  /// The closed `.ctl` pill has no line in any tone or pointer state: at the left edge of the capsule, just past the
  /// antialiased pixel, the color is already the fill. The open pill carries the selection rim, and the same probe
  /// finds the line of the default pill.
  func testCtlPillHasNoLineUnlessOpen() throws {
    func edgeStep(_ pixels: RenderedPixels) throws -> Int {
      let row = pixels.height / 2
      let edge = try XCTUnwrap(
        (0..<pixels.width).first { RenderedPixels.distance(pixels.pixel($0, row), pixels.background) > 2 }, "capsule")
      return RenderedPixels.distance(pixels.pixel(edge + 2, row), pixels.pixel(edge + 9, row))
    }
    let tones: [PillLabel.Tone] = [.neutral, .muted, .wait, .err, .plan, .run]
    for tone in tones {
      for hovered in [false, true] {
        for open in [false, true] {
          let pill = PillLabel(text: "auto", tone: tone, variant: .ctl(.field), open: open)
          let pixels = try XCTUnwrap(HeaderChromeTests.render(pill.face(hovered: hovered)))
          if open {
            XCTAssertGreaterThan(try edgeStep(pixels), 3, "\(tone) hovered=\(hovered): the open pill's rim")
          } else {
            XCTAssertLessThanOrEqual(try edgeStep(pixels), 3, "\(tone) hovered=\(hovered): no line")
          }
        }
      }
    }
    let standard = try XCTUnwrap(HeaderChromeTests.render(PillLabel(text: "auto").face(hovered: false)))
    XCTAssertGreaterThan(try edgeStep(standard), 6, "the default pill keeps its line")
  }

  /// Untoned `.ctl` pill: `ctl` with `text2` ink, lit to `text` under the pointer; open: `ctlOn` with `text`.
  /// A state tone keeps its tinted fill and ink.
  func testCtlPillFillAndInkPerState() {
    for ground in Self.grounds {
      for style in Self.themes {
        func check(_ look: PillLabel.CtlLook, fill: UIColor, ink: UIColor, _ name: String) {
          XCTAssertEqual(look.fillOpacity, 1, "\(name): opaque")
          XCTAssertEqual(Self.resolved(look.fill, style), Self.resolved(fill, style), "\(name): fill")
          XCTAssertEqual(Self.resolved(look.ink, style), Self.resolved(ink, style), "\(name): ink")
          XCTAssertGreaterThanOrEqual(Self.contrast(look.ink, look.fill, style), 4.5, "\(name): ink reads")
        }
        let name = "\(ground) \(style.rawValue)"
        check(
          PillLabel.ctlLook(tone: .neutral, ground: ground, open: false, hovered: false),
          fill: ground.rest, ink: Palette.text2, "\(name) rest")
        check(
          PillLabel.ctlLook(tone: .neutral, ground: ground, open: false, hovered: true),
          fill: ground.rest, ink: Palette.text, "\(name) hovered")
        check(
          PillLabel.ctlLook(tone: .neutral, ground: ground, open: true, hovered: false),
          fill: ground.selected, ink: Palette.text, "\(name) open")
        let quiet = PillLabel.ctlLook(tone: .muted, ground: ground, open: false, hovered: false)
        XCTAssertEqual(Self.resolved(quiet.fill, style), Self.resolved(ground.rest, style), "\(name): quiet fill")
        XCTAssertEqual(Self.resolved(quiet.ink, style), Self.resolved(Palette.muted, style), "\(name): quiet ink dims")
        XCTAssertGreaterThanOrEqual(Self.contrast(quiet.ink, quiet.fill, style), 4.5, "\(name): quiet ink reads")
        XCTAssertNotEqual(
          Self.resolved(quiet.ink, style), Self.resolved(Palette.text2, style), "\(name): quiet differs from rest")
        let wait = PillLabel.ctlLook(tone: .wait, ground: ground, open: false, hovered: false)
        XCTAssertLessThan(wait.fillOpacity, 1, "\(name): tone fill is a tint")
        XCTAssertEqual(Self.resolved(wait.ink, style), Self.resolved(Palette.wait, style), "\(name): tone ink")
      }
    }
  }

  // MARK: Review sheet

  /// One image of every circle size and state and of the pills, dark, for the comparison with the mockup: an
  /// attachment, and a PNG in `RAROG_SCREENSHOT_DIR` when it is set.
  func testReviewSheetDrawsEveryState() throws {
    let looks: [(Bool, Bool)] = [(false, false), (false, true), (true, false)]
    let sheet = VStack(alignment: .leading, spacing: 12) {
      ForEach(Array(RoundIconButtonStyle.Size.allCases.enumerated()), id: \.offset) { _, size in
        HStack(spacing: 12) {
          ForEach(Array(looks.enumerated()), id: \.offset) { _, state in
            RoundIconFace(
              label: Self.glyph(), size: size,
              look: .resolve(ground: .box, selected: state.0, hovered: state.1, pressed: false))
          }
        }
      }
      HStack(spacing: 8) {
        PillLabel(text: "Opus · high").face(hovered: false)
        PillLabel(text: "Opus · high", variant: .ctl(.box)).face(hovered: false)
        PillLabel(text: "auto", variant: .ctl(.box)).face(hovered: true)
        PillLabel(text: "plan", variant: .ctl(.box), open: true).face(hovered: false)
        PillLabel(text: "waiting", tone: .wait, variant: .ctl(.box)).face(hovered: false)
      }
    }
    .padding(16)
    let pixels = try XCTUnwrap(HeaderChromeTests.render(sheet))
    XCTAssertGreaterThan(pixels.heightPoints, 4 * ControlMetrics.target, "every size drawn")
    let attachment = XCTAttachment(image: UIImage(cgImage: pixels.image))
    attachment.name = "controls-look"
    attachment.lifetime = .keepAlways
    add(attachment)
    if let dir = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"], !dir.isEmpty {
      let url = URL(fileURLWithPath: dir).appending(path: "controls-look.png")
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try XCTUnwrap(UIImage(cgImage: pixels.image).pngData(), "PNG").write(to: url)
    }
  }
}
