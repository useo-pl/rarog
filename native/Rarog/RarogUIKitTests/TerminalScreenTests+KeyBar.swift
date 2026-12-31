@testable import RarogUI
import UIKit
import XCTest

// The terminal key bar's width rule, its Enter key and its keys under a drawer: at a phone's width the keys keep their
// 44 pt targets and the row scrolls; at a wide width they share the bar and nothing scrolls; under a drawer only Copy
// acts. A file of its own beside `TerminalScreenTests.swift`, which stays under the file size threshold; the harness
// is shared. Owner: terminal.

/// Up to 3 s for the condition, like the main file's private `waitUntil`.
@MainActor
private func eventually(_ condition: () -> Bool) async {
  for _ in 0..<300 {
    if condition() { return }
    try? await Task.sleep(for: .milliseconds(10))
  }
}

extension TerminalScreenTests {
  /// The screen laid out at `width` points, bar shown (no hardware keyboard).
  private func keyBar(at width: CGFloat) throws -> TerminalKeyBar {
    let h = try harness(hardware: false)
    h.window.frame = CGRect(x: 0, y: 0, width: width, height: 700)
    h.window.layoutIfNeeded()
    h.screen.view.layoutIfNeeded()
    let bar = h.screen.keyBar
    XCTAssertFalse(bar.isHidden)
    XCTAssertEqual(bar.bounds.width, width, accuracy: 0.5, "the bar spans the screen")
    return bar
  }

  /// The scroll view between the bar and its keys, found from a key up, whatever the bar calls it.
  private func scroller(of bar: TerminalKeyBar) throws -> UIScrollView {
    let button = try XCTUnwrap(bar.button(.esc))
    let ancestors = sequence(first: button.superview, next: { $0?.superview }).compactMap { $0 }
    return try XCTUnwrap(
      ancestors.prefix { $0 !== bar }.compactMap { $0 as? UIScrollView }.first, "the keys sit in a scroll view")
  }

  /// Every key of the bar: the buttons and the pad.
  private func keys(of bar: TerminalKeyBar) throws -> [(TerminalBarKey, UIView)] {
    try TerminalBarKey.allCases.map { key in (key, key == .pad ? bar.pad : try XCTUnwrap(bar.button(key), "\(key)")) }
  }

  /// The narrowest iPhone: ten keys of 44 pt do not fit, so the row is wider than the bar and scrolls to its end,
  /// with no indicator; the bar keeps its height.
  func testKeyBarScrollsAtPhoneWidthWithFullSizeKeys() throws {
    let bar = try keyBar(at: 375)
    let scroll = try scroller(of: bar)
    for (key, view) in try keys(of: bar) {
      XCTAssertGreaterThanOrEqual(view.bounds.width, TerminalKeyBarMetrics.target - 0.5, "\(key)")
      XCTAssertGreaterThanOrEqual(view.bounds.height, TerminalKeyBarMetrics.target - 0.5, "\(key)")
    }
    XCTAssertGreaterThanOrEqual(bar.bounds.height, TerminalKeyBarMetrics.target)
    XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width + 1, "the row is wider than the bar")
    XCTAssertTrue(scroll.isScrollEnabled)
    XCTAssertFalse(scroll.showsHorizontalScrollIndicator)
    XCTAssertEqual(scroll.contentSize.height, scroll.bounds.height, accuracy: 0.5, "no vertical scrolling")

    let history = try XCTUnwrap(bar.button(.history))
    XCTAssertGreaterThan(history.convert(history.bounds, to: bar).maxX, bar.bounds.width, "History starts off screen")
    scroll.setContentOffset(CGPoint(x: scroll.contentSize.width - scroll.bounds.width, y: 0), animated: false)
    bar.layoutIfNeeded()
    XCTAssertLessThanOrEqual(history.convert(history.bounds, to: bar).maxX, bar.bounds.width + 0.5, "scrolled in")
  }

  /// A wide screen: the keys share the bar's width and nothing scrolls or bounces.
  func testKeyBarFillsWideWidthWithoutScrolling() throws {
    let bar = try keyBar(at: 768)
    let scroll = try scroller(of: bar)
    XCTAssertLessThanOrEqual(scroll.contentSize.width, scroll.bounds.width + 0.5)
    XCTAssertFalse(scroll.isScrollEnabled)
    XCTAssertFalse(scroll.alwaysBounceHorizontal)
    let widths = try keys(of: bar).map { $0.1.bounds.width }
    let first = try XCTUnwrap(widths.first)
    XCTAssertGreaterThan(first, TerminalKeyBarMetrics.target, "the keys grow to fill the bar")
    for width in widths { XCTAssertEqual(width, first, accuracy: 0.5, "equal shares") }
    let history = try XCTUnwrap(bar.button(.history))
    XCTAssertLessThanOrEqual(history.convert(history.bounds, to: bar).maxX, bar.bounds.width + 0.5)
  }

  /// A row scrolled to its end on a phone width, then widened (rotation, a wider window): it fits again and shows
  /// every key from Esc on; no key stays cut off where no drag could bring it back.
  func testKeyBarScrolledThenWidenedShowsEveryKey() throws {
    let bar = try keyBar(at: 375)
    let scroll = try scroller(of: bar)
    scroll.setContentOffset(CGPoint(x: scroll.contentSize.width - scroll.bounds.width, y: 0), animated: false)
    let window = try XCTUnwrap(bar.window)
    window.frame = CGRect(x: 0, y: 0, width: 768, height: 700)
    window.layoutIfNeeded()
    bar.layoutIfNeeded()
    XCTAssertFalse(scroll.isScrollEnabled)
    XCTAssertEqual(scroll.contentOffset.x, 0, accuracy: 0.5)
    for (key, view) in try keys(of: bar) {
      let frame = view.convert(view.bounds, to: bar)
      XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "\(key)")
      XCTAssertLessThanOrEqual(frame.maxX, bar.bounds.width + 0.5, "\(key)")
    }
  }

  /// A drag that starts on the arrow pad drives the arrows and never scrolls the bar; on the other keys it may.
  func testKeyBarScrollNeverStartsOnPad() throws {
    let bar = try keyBar(at: 375)
    let pad = bar.pad.convert(CGPoint(x: bar.pad.bounds.midX, y: bar.pad.bounds.midY), to: bar)
    XCTAssertFalse(bar.scrollMayBegin(at: pad))
    for key in [TerminalBarKey.esc, .copy, .enter] {
      let button = try XCTUnwrap(bar.button(key))
      let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: bar)
      XCTAssertTrue(bar.scrollMayBegin(at: point), "\(key)")
    }
  }

  /// Enter sends a carriage return; an armed Cmd turns it into Meta+Enter.
  func testEnterKeySendsCarriageReturn() async throws {
    let h = try harness()
    let socket = try await connect(h)
    let enter = try XCTUnwrap(h.screen.keyBar.button(.enter))
    XCTAssertEqual(enter.accessibilityLabel, UICopy.terminalKeyEnter)
    enter.sendActions(for: .primaryActionTriggered)
    await eventually { self.inputs(socket).count == 1 }
    XCTAssertEqual(inputs(socket), ["\r"])
    h.screen.keyBar.button(.cmd)?.sendActions(for: .primaryActionTriggered)
    enter.sendActions(for: .primaryActionTriggered)
    await eventually { self.inputs(socket).count == 2 }
    XCTAssertEqual(inputs(socket).last, "\u{1B}\r")
  }

  /// Keyboard stands right of the arrow pad and ahead of Select Output. It brings the on-screen keyboard up, then names
  /// hiding and hides it; nothing goes to the program, and the header's copy of the button follows.
  func testKeyboardKeyRightOfPadHidesAndShowsKeyboard() async throws {
    let h = try harness()
    let socket = try await connect(h)
    h.surface.takesKeys = true
    let chrome = TerminalChrome()
    h.screen.chrome = chrome
    h.screen.view.layoutIfNeeded()
    let bar = h.screen.keyBar
    let key = try XCTUnwrap(bar.button(.keyboard))
    func minX(_ view: UIView) -> CGFloat { view.convert(view.bounds, to: bar).minX }
    XCTAssertFalse(key.isHidden)
    XCTAssertEqual(
      minX(key), bar.pad.convert(bar.pad.bounds, to: bar).maxX + TerminalKeyBarMetrics.spacing, accuracy: 0.5)
    XCTAssertLessThan(minX(key), minX(try XCTUnwrap(bar.button(.history))))
    XCTAssertEqual(key.accessibilityLabel, UICopy.showKeyboard)

    key.sendActions(for: .primaryActionTriggered)
    XCTAssertTrue(h.surface.isFirstResponder)
    XCTAssertEqual(key.accessibilityLabel, UICopy.hideKeyboard)
    XCTAssertEqual(chrome.keyboard, .shown)

    key.sendActions(for: .primaryActionTriggered)
    XCTAssertFalse(h.surface.isFirstResponder)
    XCTAssertEqual(key.accessibilityLabel, UICopy.showKeyboard)
    XCTAssertEqual(chrome.keyboard, .hidden)
    // The emulator's reply goes out last, so everything queued before it is on the wire once it is.
    h.surface.onInput?(Self.reply)
    await eventually { self.inputs(socket).contains(Self.reply) }
    XCTAssertEqual(inputs(socket), [Self.reply], "the key sends nothing")
  }

  /// The keyboard can go without the button (the iPad keyboard's own dismiss key): the key follows.
  func testKeyboardKeyFollowsKeyboardDismissedElsewhere() throws {
    let h = try harness()
    h.surface.takesKeys = true
    h.screen.toggleKeyboard()
    let key = try XCTUnwrap(h.screen.keyBar.button(.keyboard))
    XCTAssertEqual(key.accessibilityLabel, UICopy.hideKeyboard)
    h.surface.resignFirstResponder()
    NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
    XCTAssertEqual(key.accessibilityLabel, UICopy.showKeyboard)
  }

  /// A window with a vertical bar carries the button there: the key leaves the row, the header's item toggles the
  /// keyboard, and folding back returns the key. With a hardware keyboard there is no button at all.
  func testKeyboardButtonMovesToVerticalBar() throws {
    let h = try harness()
    h.surface.takesKeys = true
    let chrome = TerminalChrome()
    h.screen.chrome = chrome
    var vertical = true
    h.screen.hasVerticalBar = { vertical }
    h.screen.view.setNeedsLayout()
    h.screen.view.layoutIfNeeded()
    let key = try XCTUnwrap(h.screen.keyBar.button(.keyboard))
    XCTAssertTrue(key.isHidden)
    XCTAssertEqual(key.bounds.width, 0, accuracy: 0.5, "the hidden key leaves no gap")
    XCTAssertEqual(chrome.keyboard, .hidden)
    chrome.toggleKeyboard()
    XCTAssertTrue(h.surface.isFirstResponder)
    XCTAssertEqual(chrome.keyboard, .shown)

    vertical = false
    h.screen.view.setNeedsLayout()
    h.screen.view.layoutIfNeeded()
    XCTAssertFalse(key.isHidden)
    XCTAssertGreaterThanOrEqual(key.bounds.width, TerminalKeyBarMetrics.target - 0.5)

    h.screen.hardwareKeyboard = { true }
    h.screen.updateKeyBar()
    XCTAssertEqual(chrome.keyboard, .absent)
  }

  /// A cursor position report, the emulator's reply to the program: it goes out under a drawer too, so the frames
  /// queued before it are on the wire once it is.
  private static let reply = "\u{1B}[5;1R"

  /// The key bar of a terminal under a drawer (`focusHeld`; the bar sits in the screen's own view, under the drawer, and
  /// a drawer can leave it in sight): the pad's arrow and Enter, Esc and Tab put nothing on the wire, Ctrl and Cmd arm
  /// nothing, Paste pastes nothing and History opens nothing; Copy still copies. Once the drawer is gone the same keys
  /// go out.
  func testKeyBarUnderADrawerSendsNothingButCopies() async throws {
    let h = try harness()
    let socket = try await connect(h)
    var covered = true
    h.screen.focusHeld = { covered }
    var opened: [String] = []
    h.screen.onHistory = { opened.append($0) }
    h.clipboard.text = "make clean"
    h.surface.screenText = "$ ls"
    let bar = h.screen.keyBar
    _ = bar.onArrow?(.up)
    for key in [TerminalBarKey.enter, .esc, .tab, .ctrl, .cmd, .paste, .history, .copy] {
      try XCTUnwrap(bar.button(key), "\(key)").sendActions(for: .primaryActionTriggered)
    }
    XCTAssertFalse(h.screen.modifiers.isArmed, "Ctrl and Cmd armed nothing")
    h.surface.onInput?(Self.reply)
    await eventually { !self.inputs(socket).isEmpty }
    XCTAssertEqual(inputs(socket), [Self.reply], "only the emulator's reply reached the program")
    XCTAssertFalse(socket.sent.contains { if case .paste = $0 { true } else { false } }, "nothing pasted")
    XCTAssertEqual(opened, [], "no history")
    XCTAssertEqual(h.clipboard.written, ["$ ls"], "Copy copies")

    covered = false
    _ = bar.onArrow?(.up)
    for key in [TerminalBarKey.enter, .esc, .tab] {
      try XCTUnwrap(bar.button(key), "\(key)").sendActions(for: .primaryActionTriggered)
    }
    await eventually { self.inputs(socket).count == 5 }
    XCTAssertEqual(inputs(socket), [Self.reply, "\u{1B}[A", "\r", "\u{1B}", "\t"], "the keys go once the drawer is gone")
  }

  /// A pad series that runs when a drawer comes over the screen stops at its next beat: no arrow goes out under the
  /// drawer, and none when the drawer goes while the finger still holds the pad.
  func testPadSeriesStopsUnderADrawer() async throws {
    let h = try harness()
    let socket = try await connect(h)
    var covered = false
    h.screen.focusHeld = { covered }
    let pad = h.screen.keyBar.pad
    defer { pad.pressEnded() }
    pad.pressBegan(at: .zero)
    // A full reach: the series beats at its fastest, every 35 ms after the first pause.
    pad.pressMoved(to: CGPoint(x: 0, y: -TerminalPad.full))
    await eventually { self.inputs(socket).count >= 3 }
    XCTAssertEqual(Set(inputs(socket)), ["\u{1B}[A"], "the series runs: \(inputs(socket))")
    XCTAssertGreaterThanOrEqual(inputs(socket).count, 3, "the first arrow and two beats")

    covered = true
    h.surface.onInput?(Self.reply)
    await eventually { self.inputs(socket).contains(Self.reply) }
    try await Task.sleep(for: .milliseconds(250))
    XCTAssertEqual(inputs(socket).last, Self.reply, "no arrow under the drawer")
    covered = false
    try await Task.sleep(for: .milliseconds(250))
    XCTAssertEqual(inputs(socket).last, Self.reply, "no arrow when the drawer goes, the finger still on the pad")
  }
}
