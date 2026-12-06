@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The column box (`ColumnBox`) in a hosted window with a trailing safe area, the trailing strip of a folded foldable:
/// off (the list in the phone's stack) a background that reaches through the safe area is not cut at the strip's edge;
/// on (beside a session) the content stays clipped to the box.
/// Owner: list.
@MainActor
final class ColumnBoxTests: XCTestCase {
  /// The folded foldable's window and the strip with the status bar on its trailing side.
  static let window = CGSize(width: 466, height: 678)
  static let strip: CGFloat = 84

  struct Harness: View {
    let enabled: Bool

    var body: some View {
      ZStack {
        Color(red: 0, green: 0, blue: 1).ignoresSafeArea()
        // A style background reaches through the safe area on every edge, like the list's fill.
        Color.clear
          .background(Color(red: 1, green: 0, blue: 0))
          .modifier(ColumnBox(enabled: enabled))
      }
    }
  }

  /// Catches a box that is off yet still masks its content to the safe area: the list's fill, header and footer
  /// stopped at the strip's edge and the strip showed the window ground beside them.
  func testOffLeavesTheSideSafeAreaToTheContent() throws {
    let pixels = try Self.render(enabled: false)
    let inStrip = CGPoint(x: Self.window.width - Self.strip / 2, y: Self.window.height / 2)
    XCTAssertEqual(Self.rgb(pixels.color(at: inStrip)), Self.red, "the content's background in the strip")
  }

  /// Keeps the box's clip beside a session: the content's background does not run past the box into the safe area.
  func testOnClipsTheContentToTheBox() throws {
    let pixels = try Self.render(enabled: true)
    let inStrip = CGPoint(x: Self.window.width - Self.strip / 2, y: Self.window.height / 2)
    XCTAssertEqual(Self.rgb(pixels.color(at: inStrip)), Self.blue, "the window ground in the strip")
  }

  static let red: [Int] = [255, 0, 0]
  static let blue: [Int] = [0, 0, 255]

  /// The pixel's red, green and blue, each rounded to 0 or 255.
  static func rgb(_ pixel: UInt32) -> [Int] {
    [Int(pixel >> 16 & 0xFF), Int(pixel >> 8 & 0xFF), Int(pixel & 0xFF)].map { $0 > 127 ? 255 : 0 }
  }

  static func render(enabled: Bool) throws -> RenderedPixels {
    let window = UIWindow(frame: CGRect(origin: .zero, size: Self.window))
    window.overrideUserInterfaceStyle = .dark
    let controller = UIHostingController(rootView: Harness(enabled: enabled))
    controller.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: Self.strip)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    InboxScreenTests.spin()
    window.layoutIfNeeded()
    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { window.layer.render(in: $0.cgContext) }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "bitmap")
  }
}
