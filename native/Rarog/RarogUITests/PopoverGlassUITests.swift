import XCTest

/// The popover glass lets the content behind show through: over the probe's stripes (transcript line pitch, two
/// greys 80 levels apart, `PopoverGlassProbe`) a real SwiftUI popover, a real UIKit popover and the session search's
/// floating card each keep at least `minSwing` levels of the stripes' swing in brightness. An opaque ground, or a blur
/// so strong that the lines melt into one grey, keeps almost none. The SwiftUI case measures again after the app comes
/// back from the background, where a tuned blur could fall back to the system's full strength.
///
/// With `RAROG_SCREENSHOT_DIR` each case also leaves its screenshot and a line with the measured shares there.
final class PopoverGlassUITests: XCTestCase {
  /// The swing in brightness (grey levels) that must survive under the glass, of the stripes' 80. The glass keeps
  /// about 4 (the blur turns the lines into soft bands, the tint at 0.72 keeps 0.28 of what is left); an opaque
  /// ground, the system material at full strength or a second blur over the first keep under 1.
  private static let minSwing = 2.0
  /// The swing that a glass without its blur keeps: the tint alone keeps 0.28 of the stripes' 80, about 22 levels.
  /// A blur that fell back to no effect passes `minSwing`, so the glass must also stay well under that.
  private static let maxSwing = 10.0

  override func setUpWithError() throws {
    // The probe lays a 360 pt card beside a 200 pt reference field, and on the phone a popover adapts to a sheet that
    // covers the fields: the measurement exists only on the iPad.
    guard UIDevice.current.userInterfaceIdiom == .pad else {
      throw XCTSkip("phone: the probe needs the iPad's width, and popovers are sheets there")
    }
    continueAfterFailure = true
    XCUIDevice.shared.orientation = .portrait
  }

  @MainActor
  func testSwiftUIPopoverAndFloatingCardShowTheStripes() throws {
    let app = launch("swiftui")
    let popover = element(app, "glassProbe.popover")
    XCTAssertTrue(popover.waitForAppearance(timeout: 15), "the probe's SwiftUI popover")
    settle()
    measure(app, ["glassProbe.popover", "glassProbe.card"], name: "glass-probe-swiftui")
    XCUIDevice.shared.press(.home)
    settle()
    app.activate()
    XCTAssertTrue(popover.waitForAppearance(timeout: 10), "the popover after the app came back")
    settle()
    measure(app, ["glassProbe.popover", "glassProbe.card"], name: "glass-probe-swiftui-back")
  }

  @MainActor
  func testUIKitPopoverShowsTheStripes() throws {
    let app = launch("uikit")
    XCTAssertTrue(element(app, "glassProbe.popover").waitForAppearance(timeout: 15), "the probe's UIKit popover")
    settle()
    measure(app, ["glassProbe.popover"], name: "glass-probe-uikit")
  }

  // MARK: - Measurement

  @MainActor
  private func measure(_ app: XCUIApplication, _ ids: [String], name: String) {
    let screenshot = app.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
    guard let pixels = Greys(screenshot, pointsWidth: app.frame.width) else {
      XCTFail("the screenshot has no bitmap")
      return
    }
    let reference = pixels.swing(in: element(app, "glassProbe.reference").frame.insetBy(dx: 12, dy: 12))
    XCTAssertGreaterThan(reference, 60, "the stripes on screen without glass: \(reference)")
    var line = "\(name): stripes \(String(format: "%.1f", reference))"
    for id in ids {
      // Inside the glass, clear of its rim, corners and shadow.
      let swing = pixels.swing(in: element(app, id).frame.insetBy(dx: 28, dy: 28))
      let share = reference > 0 ? swing / reference : 0
      line += ", \(id) \(String(format: "%.1f", swing)) (\(String(format: "%.2f", share)))"
      XCTAssertGreaterThanOrEqual(
        swing, Self.minSwing, "\(id): \(String(format: "%.1f", swing)) of \(String(format: "%.1f", reference)) levels")
      XCTAssertLessThanOrEqual(
        swing, Self.maxSwing,
        "\(id) without its blur: \(String(format: "%.1f", swing)) of \(String(format: "%.1f", reference)) levels")
    }
    print("popover glass: \(line)")
    let note = XCTAttachment(string: line)
    note.name = "\(name) shares"
    note.lifetime = .keepAlways
    add(note)
    save(screenshot, line, name: name)
  }

  private func save(_ screenshot: XCUIScreenshot, _ line: String, name: String) {
    guard let path = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"] else { return }
    let directory = URL(filePath: path, directoryHint: .isDirectory)
    try? screenshot.pngRepresentation.write(to: directory.appending(path: "\(name).png"))
    try? Data((line + "\n").utf8).write(to: directory.appending(path: "\(name).txt"))
  }

  // MARK: - Helpers

  @MainActor
  private func launch(_ mode: String) -> XCUIApplication {
    let app = DemoServer.makeApp(language: .en)
    app.launchEnvironment["RAROG_UI_TEST_GLASS_PROBE"] = mode
    app.launch()
    addTeardownBlock { app.terminate() }
    return app
  }

  @MainActor
  private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
    app.descendants(matching: .any)[id].firstMatch
  }

  /// A moment for the presentation and the blur to settle.
  private func settle(_ seconds: TimeInterval = 1.5) {
    Thread.sleep(forTimeInterval: seconds)
  }
}

/// The screenshot in grey levels (0–255, sRGB), to read the swing of row brightness in a frame.
private struct Greys {
  private let width: Int
  private let height: Int
  private let scale: CGFloat
  private let levels: [UInt8]

  init?(_ screenshot: XCUIScreenshot, pointsWidth: CGFloat) {
    guard let image = screenshot.image.cgImage, pointsWidth > 0 else { return nil }
    var levels = [UInt8](repeating: 0, count: image.width * image.height)
    let drawn = levels.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    guard drawn else { return nil }
    width = image.width
    height = image.height
    scale = CGFloat(image.width) / pointsWidth
    self.levels = levels
  }

  /// The brightest row minus the darkest row of `frame` (points), each row averaged across the frame's width: the
  /// stripes run across, so the rows carry their swing.
  func swing(in frame: CGRect) -> Double {
    let x0 = max(0, Int((frame.minX * scale).rounded(.up)))
    let x1 = min(width, Int((frame.maxX * scale).rounded(.down)))
    let y0 = max(0, Int((frame.minY * scale).rounded(.up)))
    let y1 = min(height, Int((frame.maxY * scale).rounded(.down)))
    guard x1 > x0, y1 > y0 else { return 0 }
    var rows: [Double] = []
    for y in y0..<y1 {
      var sum = 0
      for x in x0..<x1 { sum += Int(levels[y * width + x]) }
      rows.append(Double(sum) / Double(x1 - x0))
    }
    return (rows.max() ?? 0) - (rows.min() ?? 0)
  }
}
