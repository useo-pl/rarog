@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The capsule segments (`CapsuleSegmented`) and the window group (`ControlGroup`) in a hosted window: the plate
/// follows a choice made through accessibility (VoiceOver's double tap, Space under Full Keyboard Access), stops
/// moving under Reduce Motion, also when the setting changes while the control is on screen, and both controls wear
/// their tokens in both themes. With `RAROG_LIST_SNAPSHOT_DIR` (`TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR` for
/// `xcodebuild`) the look test writes `segmented-dark.png` and `segmented-light.png`.
/// Owner: shared look.
@MainActor
final class SegmentedLookTests: XCTestCase {
  enum Mode: Hashable, CaseIterable { case ask, plan, edits, auto }

  /// Titles of unequal length, so equal columns are not an accident of the titles.
  static func title(_ mode: Mode) -> String {
    switch mode {
    case .ask: "Ask"
    case .plan: "Plan"
    case .edits: "Accept edits"
    case .auto: "Auto"
    }
  }

  static let label = "Permission mode"
  static let identifier = "test.mode"
  static let width: CGFloat = 340

  @Observable final class Model {
    var mode: Mode = .ask
    var reduceMotion = false
    /// The control's frame in the window, reported by the view.
    var controlFrame: CGRect = .zero
    var groupFrame: CGRect = .zero
  }

  struct Harness: View {
    let model: Model

    var body: some View {
      @Bindable var model = model
      VStack(alignment: .leading, spacing: 24) {
        CapsuleSegmented(
          SegmentedLookTests.label, selection: $model.mode, options: Mode.allCases, ground: .window,
          reduceMotion: model.reduceMotion, title: SegmentedLookTests.title
        )
        // The width the titles ask for: no title is cut, and the columns stay equal.
        .fixedSize()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.controlFrame = $0 }
        .accessibilityIdentifier(SegmentedLookTests.identifier)
        ControlGroup("Startup") {
          ForEach(0..<3, id: \.self) { _ in Color.clear.frame(height: ControlMetrics.WindowRow.plain) }
        }
        .frame(width: SegmentedLookTests.width)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.groupFrame = $0 }
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color(uiColor: Palette.windowFill))
    }
  }

  struct Rig {
    let window: UIWindow
    let model: Model

    var geometry: CapsuleSegments.Geometry { CapsuleSegments.Geometry(size: .regular) }

    /// The segment columns in window coordinates.
    var slots: [CGRect] {
      let frame = model.controlFrame
      return geometry.slots(count: Mode.allCases.count, in: frame.size).map { $0.offsetBy(dx: frame.minX, dy: frame.minY) }
    }

    /// A point inside column `index` near its top, clear of the title.
    func probe(_ index: Int) -> CGPoint { CGPoint(x: slots[index].midX, y: slots[index].minY + 4) }
  }

  func makeRig(style: UIUserInterfaceStyle = .dark) -> Rig {
    let model = Model()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 620, height: 420))
    window.overrideUserInterfaceStyle = style
    window.rootViewController = UIHostingController(rootView: Harness(model: model))
    window.makeKeyAndVisible()
    InboxScreenTests.spin()
    return Rig(window: window, model: model)
  }

  // MARK: - Accessibility

  /// Catches a representation that VoiceOver or the keyboard cannot use: the control carries the caller's identifier
  /// and the label given to the component, it has one button per segment in order, each button's centre lies in its
  /// drawn segment (a tap there reaches the right one), only the chosen one is selected, and activating a segment
  /// (VoiceOver's double tap, Space under Full Keyboard Access) changes the choice and moves the plate under it.
  func testChoosingThroughAccessibilityMovesPlate() throws {
    InboxScreenTests.enableAccessibility()
    let rig = makeRig()
    defer { rig.window.isHidden = true }
    let control = try XCTUnwrap(InboxScreenTests.element(Self.identifier, in: rig.window), Self.dump(rig.window))
    XCTAssertEqual(control.accessibilityLabel, Self.label, "the label comes from the component's parameter")

    func segments() -> [NSObject] {
      let titles = Set(Mode.allCases.map(Self.title))
      return InboxScreenTests.elements(in: rig.window)
        .filter { $0.accessibilityTraits.contains(.button) && titles.contains($0.accessibilityLabel ?? "") }
        .sorted { $0.accessibilityFrame.minX < $1.accessibilityFrame.minX }
    }
    let buttons = segments()
    XCTAssertEqual(buttons.map(\.accessibilityLabel), Mode.allCases.map(Self.title), Self.dump(rig.window))
    for (button, slot) in zip(buttons, rig.slots) {
      let frame = button.accessibilityFrame
      XCTAssertTrue(
        slot.contains(CGPoint(x: frame.midX, y: frame.midY)), "\(button.accessibilityLabel ?? ""): \(frame) in \(slot)")
    }
    XCTAssertEqual(buttons.filter { $0.accessibilityTraits.contains(.selected) }.map(\.accessibilityLabel), ["Ask"])

    let plan = try XCTUnwrap(buttons.first { $0.accessibilityLabel == "Plan" })
    XCTAssertTrue(plan.accessibilityActivate(), "Plan activates")
    InboxScreenTests.spin()
    XCTAssertEqual(rig.model.mode, .plan, "the choice follows the activation")
    XCTAssertEqual(segments().filter { $0.accessibilityTraits.contains(.selected) }.map(\.accessibilityLabel), ["Plan"])
    let pixels = try Self.render(rig.window)
    let plate = Self.hex(ControlGround.window.segmentPlate, .dark)
    let track = Self.hex(ControlGround.window.rest, .dark)
    for index in Mode.allCases.indices {
      let expected = index == 1 ? plate : track
      XCTAssertLessThanOrEqual(
        RenderedPixels.distance(pixels.color(at: rig.probe(index)), expected), 3, "segment \(index) after choosing Plan")
    }
  }

  // MARK: - Motion

  /// Catches a plate that slides under Reduce Motion, and one that keeps the setting it saw first: without Reduce
  /// Motion the plate is still on its way a moment after the choice; with Reduce Motion switched on while the
  /// control is on screen, it stands under the new choice at once.
  func testReduceMotionStopsThePlateAlsoWhenSwitchedOnScreen() throws {
    let rig = makeRig()
    defer { rig.window.isHidden = true }
    let plate = Self.hex(ControlGround.window.segmentPlate, .dark)
    func plateAt(_ index: Int) throws -> Bool {
      let pixels = try Self.render(rig.window)
      return RenderedPixels.distance(pixels.color(at: rig.probe(index)), plate) <= 3
    }

    rig.model.mode = .auto
    Self.tick(rig.window)
    XCTAssertFalse(try plateAt(3), "without Reduce Motion the plate slides: not under Auto yet")
    Self.wait(0.8)
    XCTAssertTrue(try plateAt(3), "the slide ends under Auto")

    rig.model.reduceMotion = true
    InboxScreenTests.spin()
    rig.model.mode = .ask
    Self.tick(rig.window)
    XCTAssertTrue(try plateAt(0), "with Reduce Motion the plate stands under Ask at once")
    XCTAssertFalse(try plateAt(3), "and has left Auto")
  }

  // MARK: - Look

  /// Catches a control or a group drawn in colours that do not follow the theme (the white fills of a dark-only
  /// drawing vanish on the light window): in both themes the track stands off the window, the plate off the track,
  /// the chosen title has `text` ink and the others `muted`, and the group card stands off the window with a line
  /// between its rows.
  func testSegmentsAndGroupWearTheirTokensInBothThemes() throws {
    for style in [UIUserInterfaceStyle.dark, .light] {
      let rig = makeRig(style: style)
      defer { rig.window.isHidden = true }
      rig.model.reduceMotion = true
      rig.model.mode = .edits
      InboxScreenTests.spin()
      let pixels = try Self.render(rig.window)
      try InboxScreenTests.snapshot(rig.window, "segmented-\(style == .dark ? "dark" : "light")")
      let name = style == .dark ? "dark" : "light"
      let window = Self.hex(Palette.windowFill, style)
      let track = Self.hex(ControlGround.window.rest, style)
      let plate = Self.hex(ControlGround.window.segmentPlate, style)

      XCTAssertLessThanOrEqual(RenderedPixels.distance(pixels.color(at: rig.probe(0)), track), 3, "\(name): track")
      XCTAssertLessThanOrEqual(RenderedPixels.distance(pixels.color(at: rig.probe(2)), plate), 3, "\(name): plate")
      XCTAssertGreaterThan(RenderedPixels.distance(track, window), 8, "\(name): the track stands off the window")
      XCTAssertGreaterThan(RenderedPixels.distance(plate, track), 4, "\(name): the plate stands off the track")

      let text = Self.hex(Palette.text, style)
      let muted = Self.hex(Palette.muted, style)
      for (index, slot) in rig.slots.enumerated() {
        let ink = Self.nearest(to: text, in: pixels, slot.insetBy(dx: 4, dy: 6))
        let quiet = Self.nearest(to: muted, in: pixels, slot.insetBy(dx: 4, dy: 6))
        if index == 2 {
          XCTAssertLessThanOrEqual(ink, 16, "\(name): the chosen title has text ink")
        } else {
          XCTAssertGreaterThan(ink, 16, "\(name): segment \(index) title is not text ink")
          XCTAssertLessThanOrEqual(quiet, 16, "\(name): segment \(index) title is muted")
        }
      }

      let group = rig.model.groupFrame
      XCTAssertGreaterThan(group.height, 3 * ControlMetrics.WindowRow.plain, "\(name): the group laid out")
      let card = group.maxY - 4
      let fill = Self.hex(Palette.groupFill, style)
      XCTAssertLessThanOrEqual(
        RenderedPixels.distance(pixels.color(at: CGPoint(x: group.midX, y: card)), fill), 3, "\(name): group fill")
      XCTAssertGreaterThan(RenderedPixels.distance(fill, window), 4, "\(name): the group stands off the window")
      // The first line between rows: the card's top padding plus one row, below the header.
      let cardTop = group.maxY - 2 * 2 - 3 * ControlMetrics.WindowRow.plain - 2
      let line = CGPoint(x: group.midX, y: cardTop + 2 + ControlMetrics.WindowRow.plain + 0.5)
      XCTAssertGreaterThan(
        RenderedPixels.distance(pixels.color(at: line), fill), 2, "\(name): a line between the first two rows")
    }
  }

  // MARK: - Helpers

  static func render(_ window: UIWindow) throws -> RenderedPixels {
    window.layoutIfNeeded()
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "bitmap")
  }

  /// One short turn of the run loop: SwiftUI applies the change, an animation has barely started.
  static func tick(_ window: UIWindow) {
    RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    window.rootViewController?.view.layoutIfNeeded()
  }

  static func wait(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  static func hex(_ color: UIColor, _ style: UIUserInterfaceStyle) -> UInt32 {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: nil)
    return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
  }

  /// The smallest channel distance from `color` to any pixel in `rect` (points).
  static func nearest(to color: UInt32, in pixels: RenderedPixels, _ rect: CGRect) -> Int {
    var best = Int.max
    let scale = pixels.scale
    for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
      for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
        best = min(best, RenderedPixels.distance(pixels.pixel(x, y), color))
      }
    }
    return best
  }

  /// Every accessibility element under the window, for a failure message.
  static func dump(_ window: UIWindow) -> String {
    InboxScreenTests.elements(in: window).compactMap { element in
      guard element.isAccessibilityElement || element.accessibilityTraits != .none else { return nil }
      let identifier = element.responds(to: #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier))
        ? element.value(forKey: "accessibilityIdentifier") as? String ?? "" : ""
      return "\(type(of: element)) id=\(identifier) label=\(element.accessibilityLabel ?? "-") "
        + "traits=\(element.accessibilityTraits.rawValue) frame=\(element.accessibilityFrame)"
    }.joined(separator: "\n")
  }
}
