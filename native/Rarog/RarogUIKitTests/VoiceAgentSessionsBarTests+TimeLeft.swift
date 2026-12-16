import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The time left of the voice conversation across sessions in its last minutes, over the real split view of the
/// class's rig: the lit circle turns to the error tone and counts the time down inside itself, in the list header,
/// the session header and the Inbox's header, and no other header control moves or goes. With
/// `RAROG_VOICE_SESSIONS_SNAPSHOT_DIR` the screenshot test writes the iPhone list header (both themes), session header
/// and Inbox header, and the iPad with both columns, each with the time.
/// Owner: voice agent.
extension VoiceAgentSessionsBarTests {
  /// The running conversation in its last minutes: its end `seconds` from now.
  static func lastMinutes(_ seconds: TimeInterval = 272) -> VoiceAgentSessionsBarContent {
    VoiceAgentSessionsBarContent(indicator: .listening, running: true, timeLeft: Date(timeIntervalSinceNow: seconds))
  }

  /// The circle in the error tone around `group`, as wide as one of `diameters`, with digits in the bars' colour
  /// inside: some pixel of its inner square is close to the background colour.
  @discardableResult
  func assertCountdownCircle(
    _ rig: Rig, around group: CGRect, diameters: [CGFloat], _ place: String,
    file: StaticString = #filePath, line: UInt = #line
  ) throws -> CGRect {
    let pixels = try rig.rendered()
    let red = Self.rgb(VoiceStatusView.color(.err), in: rig.window)
    let circle = try XCTUnwrap(
      Self.circle(in: pixels, around: group, tone: red), "\(place): the error tone around \(group)",
      file: file, line: line)
    XCTAssertTrue(
      diameters.contains { abs(circle.width - $0) <= 1.5 }, "\(place): the circle's width \(circle)",
      file: file, line: line)
    XCTAssertEqual(circle.height, circle.width, accuracy: 1.5, "\(place): a circle \(circle)", file: file, line: line)
    let background = Self.rgb(Palette.background, in: rig.window)
    let inner = circle.insetBy(dx: circle.width * 0.2, dy: circle.height * 0.3)
    let step = 1 / pixels.scale
    var ink = false
    for y in stride(from: inner.minY, to: inner.maxY, by: step) where !ink {
      for x in stride(from: inner.minX, to: inner.maxX, by: step)
      where RenderedPixels.distance(pixels.color(at: CGPoint(x: x, y: y)), background) <= 24 {
        ink = true
        break
      }
    }
    XCTAssertTrue(ink, "\(place): digits in the background colour inside \(circle)", file: file, line: line)
    return circle
  }

  /// Catches a time that stands beside the circle and takes the magnifier's place, a circle that keeps the state's
  /// tone while the time shows, digits the bar recolours (the iPad list column's bar draws filled shapes white), and
  /// a time that widens the button group or moves the screen.
  func testTheTimeLeftShowsInsideTheListCircleAndTheMagnifierStays() throws {
    for regular in [false, true] {
      let place = regular ? "iPad list column" : "iPhone"
      let rig = try Rig(style: .dark, regular: regular)
      defer { rig.close() }
      rig.store.voiceAgent.acceptConsent()
      rig.store.voiceAgent.acceptSessionsConsent()
      if regular { rig.navigation.openPushTarget(PushTarget(sessionId: "p1-a"), state: rig.store.state) }
      rig.show(Self.listening)
      let top = try XCTUnwrap(rig.barTop, "\(place): the list's navigation bar")
      let row = try XCTUnwrap(rig.firstRowTop, "\(place): the list's first row")
      let before = try XCTUnwrap(rig.barItems.last, "\(place): the button group")
      // The group's four targets touch: the magnifier, the circle, New Session, Settings.
      let search = CGRect(x: before.minX, y: before.minY, width: before.width / 4, height: before.height)
      let magnifier = try rig.pixels(search)
      rig.show(Self.lastMinutes())
      XCTAssertEqual(try XCTUnwrap(rig.barTop), top, accuracy: 0.5, "\(place): the navigation bar does not move")
      XCTAssertEqual(try XCTUnwrap(rig.firstRowTop), row, accuracy: 0.5, "\(place): the list does not move")
      let after = try XCTUnwrap(rig.barItems.last)
      XCTAssertEqual(after.minX, before.minX, accuracy: 1, "\(place): the group keeps its frame: \(before) → \(after)")
      XCTAssertEqual(after.maxX, before.maxX, accuracy: 1, "\(place): the gear keeps its place: \(before) → \(after)")
      XCTAssertEqual(try rig.pixels(search), magnifier, "\(place): the magnifier stays in its target")
      try assertCountdownCircle(
        rig, around: after, diameters: [ControlMetrics.Icon.large, SessionListMetrics.headerCircleCompact], place)
    }
  }

  /// Catches a session header whose circle keeps the state's tone and bars while the time shows, and a time that
  /// widens the icon group or moves the title.
  func testTheTimeLeftShowsInsideTheSessionHeaderCircle() throws {
    let rig = try Rig(style: .dark, terminals: true)
    defer { rig.close() }
    rig.navigation.openPushTarget(PushTarget(sessionId: "p1-a"), state: rig.store.state)
    rig.show(Self.listening)
    XCTAssertEqual(rig.navigation.detail, .session("p1-a"), "the session screen on top")
    let before = rig.sessionItemViews.map { $0.convert($0.bounds, to: nil) }
    rig.show(Self.lastMinutes())
    let after = rig.sessionItemViews.map { $0.convert($0.bounds, to: nil) }
    XCTAssertEqual(after, before, "the header's items keep their frames")
    let group = try XCTUnwrap(after.last, "the icon group")
    let circle = try assertCountdownCircle(
      rig, around: group, diameters: [VoiceAgentSessionsLitCircle.diameter], "session header")
    XCTAssertEqual(
      circle.minX, group.minX + (HeaderMetrics.iconTarget - circle.width) / 2, accuracy: 1.5,
      "the circle stays the group's first icon \(circle) in \(group)")
  }

  /// Catches a time beside the circle that widens the Inbox header's trailing item, a circle without the countdown,
  /// and a VoiceOver value that does not say the time left.
  func testTheTimeLeftShowsInsideTheInboxHeaderCircle() throws {
    InboxScreenTests.enableAccessibility()
    let rig = try Rig(style: .dark)
    defer { rig.close() }
    rig.navigation.openInbox()
    rig.show(Self.listening)
    XCTAssertTrue(rig.navigation.listHidden, "the Inbox on screen, the list's drawer closed")
    let before = rig.sessionItemViews.map { $0.convert($0.bounds, to: nil) }
    rig.show(Self.lastMinutes())
    let after = rig.sessionItemViews.map { $0.convert($0.bounds, to: nil) }
    XCTAssertEqual(after, before, "the header's items keep their frames")
    try assertCountdownCircle(
      rig, around: try XCTUnwrap(after.last), diameters: [VoiceAgentSessionsLitCircle.diameter], "Inbox header")
    let element = try XCTUnwrap(InboxScreenTests.element("header.voiceAgentSessions.end", in: rig.window))
    let value = element.value(forKey: "accessibilityValue") as? String ?? ""
    XCTAssertTrue(value.contains(UICopy.voiceAgentTimeLeft), "VoiceOver says the time left: \(value)")
    XCTAssertEqual(
      element.value(forKey: "accessibilityLabel") as? String, UICopy.voiceAgentEndButton, "the label stays")
  }

  /// Phone pictures with `RAROG_IOS_SIMULATOR="iPhone 17 Pro"`; the iPad picture on an iPad simulator.
  func testTimeLeftScreenshots() throws {
    guard let dir = ProcessInfo.processInfo.environment["RAROG_VOICE_SESSIONS_SNAPSHOT_DIR"], !dir.isEmpty else {
      throw XCTSkip("RAROG_VOICE_SESSIONS_SNAPSHOT_DIR not set")
    }
    func save(_ rig: Rig, _ name: String) throws {
      try XCTUnwrap(rig.image().pngData(), name).write(to: URL(filePath: dir).appending(path: "\(name).png"))
    }
    func consented(style: UIUserInterfaceStyle = .dark, regular: Bool = false) throws -> Rig {
      let rig = try Rig(style: style, regular: regular, terminals: true)
      rig.store.voiceAgent.acceptConsent()
      rig.store.voiceAgent.acceptSessionsConsent()
      rig.owner.levels = RealtimeLevels(input: 0.3, output: 0)
      return rig
    }
    if UIDevice.current.userInterfaceIdiom == .phone {
      for style in [UIUserInterfaceStyle.dark, .light] {
        let list = try consented(style: style)
        list.show(Self.lastMinutes())
        try save(list, "time-left-list-header-phone-\(style == .dark ? "dark" : "light")")
        list.close()
      }
      let session = try consented()
      session.navigation.openPushTarget(PushTarget(sessionId: "p1-a"), state: session.store.state)
      session.show(Self.lastMinutes())
      try save(session, "time-left-session-header-phone-dark")
      session.close()
      let inbox = try consented()
      inbox.navigation.openInbox()
      inbox.show(Self.lastMinutes())
      try save(inbox, "time-left-inbox-header-phone-dark")
      inbox.close()
    } else {
      let pad = try consented(regular: true)
      pad.navigation.openPushTarget(PushTarget(sessionId: "p1-a"), state: pad.store.state)
      pad.show(Self.lastMinutes())
      try save(pad, "time-left-ipad-both-columns-dark")
      pad.close()
    }
  }
}
