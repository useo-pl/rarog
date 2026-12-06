import CoreGraphics
@testable import RarogUI
import Testing

// The window layout line in `client.log` (`LayoutTrace`): the numbers a report from a device needs to tell why the
// session header lost an item, and the gate that writes a line only when the numbers change. Owner: app shell.

@Suite("layout trace")
struct LayoutTraceTests {
  private let unfolded = LayoutTrace(
    idiom: .phone, horizontal: .regular, vertical: .regular, window: CGSize(width: 734.4, height: 901.6),
    split: 733.6, list: .beside(320), bar: 414, statusBar: CGRect(x: 0, y: 0, width: 734, height: 54),
    safeArea: LayoutTrace.Insets(top: 54, leading: 0, bottom: 34, trailing: 0))

  @Test("one line with the sizes in whole points, the split view's width, size classes and idiom")
  func line() {
    #expect(unfolded.line
      == "layout: phone h=regular v=regular window=734x902 split=734 list=320 bar=414 status=0,0,734x54 safe=54,0,34,0")
  }

  @Test("a hidden list, a stacked list and an unknown bar")
  func listStates() {
    var stack = unfolded
    stack.horizontal = .compact
    stack.list = .stack
    stack.bar = nil
    #expect(stack.line.contains(" h=compact "))
    #expect(stack.line.contains(" list=stack bar=? "))
    var hidden = unfolded
    hidden.list = .hidden
    #expect(hidden.line.contains(" list=hidden "))
    var drawer = unfolded
    drawer.list = .drawer(320.4)
    #expect(drawer.line.contains(" list=drawer320 "))
    var full = unfolded
    full.list = .full
    #expect(full.line.contains(" list=full "))
  }

  @Test("the longest line stays within 200 characters")
  func length() {
    let wide = LayoutTrace(
      idiom: .unknown, horizontal: .unknown, vertical: .unknown, window: CGSize(width: 99_999, height: 99_999),
      split: 99_999, list: .beside(99_999), bar: 99_999,
      statusBar: CGRect(x: -99_999, y: -99_999, width: 99_999, height: 99_999),
      safeArea: LayoutTrace.Insets(top: 99_999, leading: 99_999, bottom: 99_999, trailing: 99_999))
    #expect(wide.line.count <= 200, "\(wide.line.count)")
  }

  @Test("the gate passes a line once and again only after it changes")
  func gate() {
    var gate = LayoutTraceGate()
    #expect(gate.admit("a") == "a")
    #expect(gate.admit("a") == nil, "the same layout again: no line")
    #expect(gate.admit("b") == "b")
    #expect(gate.admit("a") == "a", "back to an earlier layout is a change")
  }
}
