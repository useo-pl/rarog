import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The current tab moving between the session kept beside a terminal and that terminal, drawn from the window on every
/// display frame and read along the label's axis. The bug this catches: the new current tab's plate appeared at its
/// final width in the first frame, under the siblings chip (or past "+"), while the items after it slid only later.
/// A snapshot of the end state cannot see it.
@MainActor
extension ProjectTabBarTests {
  /// A tap on the kept session, then on the terminal: the plate lights up at the rect the tab had before the tap (where
  /// the pointer's hover plate stood), grows to the tab's final width without ever shrinking, while the item at its
  /// growing edge keeps its distance in every frame, so nothing is drawn over the plate and the "×" never stands
  /// outside it.
  func testCurrentPlateGrowsFromTheTabWithoutCoveringTheNextItem() throws {
    try requireFoldingRow()
    // An iPad column and a phone column, whose row scrolls.
    for motion in try [false, true].flatMap({ try switchFrames(reduceMotion: false, compact: $0) }) {
      let label = motion.name
      let frames = try XCTUnwrap(motion.changed, "\(label): the bar changed after the tap")
      let first = try XCTUnwrap(frames.first?.plate, "\(label): a plate in the first frame after the tap")
      let last = try XCTUnwrap(frames.last?.plate, "\(label): a plate in the last frame")
      // The tab's own frame comes from the accessibility tree, which the test process does not get inside the
      // phone's scrolling row: there the frames alone speak.
      if let before = motion.before, let after = motion.after {
        XCTAssertEqual(first.minX, before.minX, accuracy: 1, "\(label): the plate starts at the tab's rect")
        XCTAssertEqual(first.maxX, before.maxX, accuracy: 1, "\(label): the plate starts at the tab's width")
        XCTAssertEqual(last.minX, after.minX, accuracy: 1, "\(label): the plate ends on the tab")
        XCTAssertEqual(
          last.maxX, after.maxX + TabTokens.closeTarget, accuracy: 1, "\(label): the plate ends past its \"×\"")
      }
      XCTAssertTrue(
        frames.contains { ($0.plate?.width ?? 0) > first.width + 2 && ($0.plate?.width ?? 0) < last.width - 2 },
        "\(label): the plate grows over frames, not in one step")
      let gap = try XCTUnwrap(frames.first?.edgeGap, "\(label): the item at the plate's growing edge")
      var width = first.width
      for (index, frame) in frames.enumerated() {
        let at = "\(label), frame \(index) after the tap"
        XCTAssertEqual(frame.plates, 1, "\(at): one plate")
        XCTAssertFalse(frame.plateCovered, "\(at): nothing drawn over the plate")
        XCTAssertTrue(frame.nextIsControl, "\(at): the item after the plate follows it, no \"×\" between them")
        XCTAssertEqual(frame.edgeGap ?? -1, gap, accuracy: 1, "\(at): the item at the growing edge keeps its distance")
        let plate = try XCTUnwrap(frame.plate, at)
        XCTAssertGreaterThanOrEqual(plate.width, width - 0.5, "\(at): the plate never shrinks")
        width = plate.width
      }
    }
  }

  /// Under the system Reduce Motion the bar takes its new layout at once: the first frame after the tap already has
  /// the plate at its final rect.
  func testReduceMotionSwitchesThePlateAtOnce() throws {
    try requireFoldingRow()
    for motion in try [false, true].flatMap({ try switchFrames(reduceMotion: true, compact: $0) }) {
      let frames = try XCTUnwrap(motion.changed, "\(motion.name): the bar changed after the tap")
      let first = try XCTUnwrap(frames.first?.plate, "\(motion.name): a plate in the first frame after the tap")
      let last = try XCTUnwrap(frames.last?.plate, "\(motion.name): a plate in the last frame")
      XCTAssertEqual(first.minX, last.minX, accuracy: 1, "\(motion.name): the plate at once at its place")
      XCTAssertEqual(first.maxX, last.maxX, accuracy: 1, "\(motion.name): the plate at once at its width")
      if let after = motion.after {
        XCTAssertEqual(first.minX, after.minX, accuracy: 1, "\(motion.name): the plate at once on the tab")
        XCTAssertEqual(
          first.maxX, after.maxX + TabTokens.closeTarget, accuracy: 1, "\(motion.name): at once at its width")
      }
    }
  }

  // MARK: - Frames

  /// One switch of the current tab: the tapped tab's frame before and after (`nil` inside the phone's scrolling row),
  /// and the frames drawn around the tap.
  struct TabSwitch {
    let name: String
    let before: CGRect?
    let after: CGRect?
    let frames: [AxisFrame]
    /// Which edge of the plate grows: the trailing one when the tab stays put and opens its room after its label.
    let growsTrailing: Bool

    /// The frames from the first that differs from the one before the tap.
    var changed: [AxisFrame]? {
      guard let start = frames.first, let index = frames.firstIndex(where: { !$0.samePlate(as: start) }) else {
        return nil
      }
      return frames[index...].map { $0.reading(trailing: growsTrailing) }
    }
  }

  /// The runs of drawn columns along the label's axis in one frame, in points.
  struct AxisFrame {
    struct Run {
      let minX: CGFloat
      let maxX: CGFloat
      /// Columns in the plate's fill and in the control fill of the chips and "+".
      let plateFill: Int
      let controlFill: Int
      var width: CGFloat { maxX - minX }
    }

    let runs: [Run]
    /// The side of the plate whose neighbour `edgeGap` and `nextIsControl` read.
    var trailing = true

    /// Columns of a fill that make a run a plate or a control: the label's antialiased ink lands on a few columns of
    /// either color by itself.
    private static let filled = 8
    private var plateIndex: Int? { runs.firstIndex { $0.plateFill >= Self.filled } }
    var plate: Run? { plateIndex.map { runs[$0] } }
    var plates: Int { runs.filter { $0.plateFill >= Self.filled }.count }
    /// A chip or "+" drawn over the plate shows its fill inside the plate's run.
    var plateCovered: Bool { (plate?.controlFill ?? 0) >= Self.filled }
    /// The next run after the plate is a control (the siblings chip, "+"), not a stray "×" between them.
    var nextIsControl: Bool {
      guard let index = plateIndex, index + 1 < runs.count else { return false }
      return runs[index + 1].controlFill >= Self.filled
    }

    /// The distance between the plate's growing edge and its neighbour there.
    var edgeGap: CGFloat? {
      guard let index = plateIndex else { return nil }
      if trailing { return index + 1 < runs.count ? runs[index + 1].minX - runs[index].maxX : nil }
      return index > 0 ? runs[index].minX - runs[index - 1].maxX : nil
    }

    func samePlate(as other: AxisFrame) -> Bool {
      guard let a = plate, let b = other.plate else { return plate == nil && other.plate == nil }
      return abs(a.minX - b.minX) < 0.5 && abs(a.maxX - b.maxX) < 0.5
    }

    func reading(trailing: Bool) -> AxisFrame {
      AxisFrame(runs: runs, trailing: trailing)
    }

    var summary: String {
      runs.map { String(format: "%.1f…%.1f[p%d c%d]", $0.minX, $0.maxX, $0.plateFill, $0.controlFill) }
        .joined(separator: " ")
    }
  }

  /// The bar on the terminal `a1` entered from the session `s1`, in an iPad session column beside the list or, with
  /// `compact`, in a phone column (the scrolling row, where the tap is the navigation call a tap makes): a tap on the
  /// kept session, then one on the terminal, each drawn from the window on every display frame. With
  /// `RAROG_TABS_FRAMES_DIR` the frames are written there as PNG with their runs in `runs.txt`.
  private func switchFrames(reduceMotion: Bool, compact: Bool) throws -> [TabSwitch] {
    InboxScreenTests.enableAccessibility()
    let store = try Self.motionStore()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("s1")
    navigation.noteVisit(store.state)
    navigation.detail = .terminal("00000000000000a1")
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: compact ? 402 : 820, height: 64))
    window.overrideUserInterfaceStyle = .dark
    // The bar at the window's top, as under the navigation bar: a phone's top safe area would push it down.
    let host = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: nil, terminal: TerminalChrome()))
      .environment(navigation)
      .environment(\._accessibilityReduceMotion, reduceMotion)
      .environment(\.horizontalSizeClass, compact ? .compact : .regular))
    host.safeAreaRegions = []
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()

    let dir = ProcessInfo.processInfo.environment["RAROG_TABS_FRAMES_DIR"].flatMap { $0.isEmpty ? nil : $0 }
    let prefix = (compact ? "phone-" : "") + (reduceMotion ? "reduce-" : "")
    var log: [String] = []
    var out: [TabSwitch] = []
    let steps: [(String, String, ProjectTabRef, Bool)] = [
      ("\(prefix)to-session", "tab.s1", .session("s1"), true),
      ("\(prefix)to-terminal", "tab.term.00000000000000a1", .terminal("00000000000000a1"), false),
    ]
    for (name, target, ref, trailing) in steps {
      let before = compact ? nil : try InboxScreenTests.frame(target, in: window)
      let bar = try InboxScreenTests.frame("tabs.bar", in: window)
      let grabber = FrameGrabber(window: window)
      grabber.start()
      // The series reads the change against frames drawn before the tap: at least three of them.
      for _ in 0..<100 where grabber.images.count < 3 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
      }
      XCTAssertGreaterThanOrEqual(grabber.images.count, 3, "\(name): frames drawn before the tap")
      if compact {
        XCTAssertTrue(navigation.openTab(ref, state: store.state), "\(name): the tab opens")
      } else {
        try InboxScreenTests.activate(target, in: window)
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.45))
      grabber.stop()
      let after = compact ? nil : try InboxScreenTests.frame(target, in: window)
      let axis = bar.minY + HeaderMetrics.tabTarget / 2 + HeaderMetrics.tabLabelDrop
      var frames: [AxisFrame] = []
      for (index, image) in grabber.images.enumerated() {
        let pixels = try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: image.scale) }, "\(name) drawn")
        let frame = Self.axisFrame(pixels, y: axis)
        frames.append(frame)
        if let dir {
          try image.pngData()?.write(to: URL(filePath: dir).appending(path: String(format: "%@-%03d.png", name, index)))
          log.append("\(name) \(index): \(frame.summary)")
        }
      }
      log.append("\(name): tab before \(String(describing: before)), after \(String(describing: after))")
      out.append(TabSwitch(name: name, before: before, after: after, frames: frames, growsTrailing: trailing))
    }
    if let dir {
      try log.joined(separator: "\n").write(toFile: dir + "/\(prefix)runs.txt", atomically: true, encoding: .utf8)
    }
    return out
  }

  /// The runs of columns that differ from the bar's background on the row `y` (points), with the columns of the plate's
  /// fill and of the control fill in each (dark theme).
  static func axisFrame(_ pixels: RenderedPixels, y: CGFloat) -> AxisFrame {
    func near(_ a: UInt32, _ b: UInt32, _ tolerance: Int) -> Bool {
      [16, 8, 0].allSatisfy { shift in
        abs(Int(a >> UInt32(shift) & 0xFF) - Int(b >> UInt32(shift) & 0xFF)) <= tolerance
      }
    }
    let background = PaletteTokens.background.dark
    let plate = TabTokens.plate.dark
    let control = PaletteTokens.ctlColumn.dark
    let row = min(pixels.height - 1, Int(y * pixels.scale))
    var runs: [AxisFrame.Run] = []
    var start: Int?
    var plateFill = 0
    var controlFill = 0
    for x in 0...pixels.width {
      let rgb = x < pixels.width ? pixels.pixel(x, row) : background
      let drawn = !near(rgb, background, 4)
      if drawn {
        if start == nil { start = x }
        if near(rgb, plate, 2) { plateFill += 1 }
        if near(rgb, control, 2) { controlFill += 1 }
      } else if let first = start {
        runs.append(AxisFrame.Run(
          minX: CGFloat(first) / pixels.scale, maxX: CGFloat(x) / pixels.scale, plateFill: plateFill,
          controlFill: controlFill))
        start = nil
        plateFill = 0
        controlFill = 0
      }
    }
    return AxisFrame(runs: runs)
  }

  /// The session `s1` of `/Users/demo/rarog`, its sibling `s2` and one live shell, on a server with the terminal on.
  private static func motionStore() throws -> RarogStore {
    let (store, _) = try HeaderChromeTests.store(session: "")
    let version = #"{"version":"1.0.0","protocolVersion":3,"serverStartId":"test","termEnabled":true,"#
      + #""notesEnabled":false}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    try InboxScreenTests.Rig.frame(store, #"""
      {"type":"session-changed","session":{"id":"s2","cwd":"/Users/demo/rarog","title":"rarog","state":"idle",
       "stateSince":"2026-10-06T09:00:00.000Z","createdAt":"2026-10-06T09:00:00.000Z",
       "lastActivityAt":"2026-10-06T09:00:00.000Z"}}
      """#)
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"00000000000000a1","cwd":"/Users/demo/rarog","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    store.dispatch(.terminals(.loaded([entry], at: Date())))
    return store
  }
}

/// Draws a window from its layer tree on every display frame. SwiftUI moves its layers frame by frame, so the
/// presentation tree holds what the screen shows at that frame.
@MainActor
final class FrameGrabber: NSObject {
  let window: UIWindow
  private(set) var images: [UIImage] = []
  private var link: CADisplayLink?

  init(window: UIWindow) {
    self.window = window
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

  @objc private func tick() {
    let window = window
    images.append(UIGraphicsImageRenderer(bounds: window.bounds).image { context in
      (window.layer.presentation() ?? window.layer).render(in: context.cgContext)
    })
  }
}
