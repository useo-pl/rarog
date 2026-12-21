import RarogContract
@testable import RarogCore
@testable import RarogUI
import UIKit
import XCTest

/// The message field's status pill on a real `SessionViewController` (`ComposerStatusPill`,
/// `ComposerView+StatusPill`): while the floating row shows, the status line stands in a pill at the row's leading
/// side, on the buttons' height, and the card has no band; without content there is no pill; a tap widens it over the
/// buttons; without the row the line goes back to the card's band. The recording's row in the pill:
/// `DictationRouteTests`; the conversation's row: `VoiceAgentRowTests`. Owner: message field.
@MainActor
final class ComposerStatusPillTests: XCTestCase {
  private typealias Fixture = CommandSuggestionsKeysTests.Fixture

  /// The phone screen under the dictation-first rule, as `ComposerFloatingRowTests` builds it.
  private func screen(state: String) throws -> Fixture {
    let fixture = try Fixture(state: state)
    fixture.controller.search = SessionSearch()
    fixture.controller.installSessionSearch()
    fixture.controller.traitOverrides.userInterfaceIdiom = .phone
    fixture.controller.updateTraitsIfNeeded()
    fixture.controller.hardwareKeyboard = { false }
    fixture.controller.keyboardRuleChanged()
    fixture.controller.renderNow()
    fixture.settle()
    return fixture
  }

  /// A working session with its activity line shown.
  private func working() throws -> Fixture {
    let fixture = try screen(state: "running")
    fixture.wait("the activity line") { fixture.controller.activityRow.hasContent }
    fixture.settle()
    return fixture
  }

  private func frame(_ view: UIView, _ fixture: Fixture) -> CGRect {
    view.convert(view.bounds, to: fixture.composer)
  }

  /// The visible circle of a floating row button.
  private func circle(_ button: UIView, _ fixture: Fixture) -> CGRect {
    frame(button, fixture).insetBy(dx: ComposerFloatingRow.inset, dy: ComposerFloatingRow.inset)
  }

  /// Catches a line left in the card under the rule: the working line stands in a pill on the round buttons' height,
  /// its leading edge as far from the card's edge as the last circle from the other edge, before the first circle,
  /// and the card has no band, so the text starts at its top.
  func testWorkingLineStandsInThePillAndTheCardHasNoBand() throws {
    let fixture = try working()
    defer { fixture.close() }
    let composer = fixture.composer
    let pill = composer.statusPill
    XCTAssertTrue(pill.isShowing, "a line with content shows the pill")
    XCTAssertTrue(fixture.controller.activityRow.isDescendant(of: pill), "the activity row stands in the pill")
    XCTAssertTrue(DecisionDockTests.find(composer, id: "composer.statusPill") === pill, "found by UI tests")
    XCTAssertFalse(composer.activityBandOpen, "no band")
    XCTAssertEqual(composer.activitySlot.bounds.height, 0, "the band takes no height")
    let card = frame(composer.card, fixture)
    XCTAssertLessThanOrEqual(frame(composer.textView, fixture).minY - card.minY, 4.5, "the text starts at the card's top")

    let shape = frame(pill, fixture)
    let row = composer.floatingRow
    let keyboard = circle(row.keyboard, fixture)
    let first = circle(row.search, fixture)
    XCTAssertFalse(row.search.isHidden, "Search is the first button here")
    XCTAssertEqual(shape.midY, keyboard.midY, accuracy: 0.5, "on the buttons' height")
    XCTAssertEqual(shape.height, keyboard.height, accuracy: 0.5, "as tall as a circle")
    XCTAssertEqual(shape.minX - card.minX, card.maxX - keyboard.maxX, accuracy: 0.5, "the edges mirror")
    XCTAssertLessThanOrEqual(shape.maxX, first.minX - ComposerStatusPill.buttonGap + 0.5, "before the first circle")
    XCTAssertLessThanOrEqual(shape.maxY, card.minY, "over the card")
  }

  /// Catches a pill that blocks the transcript: the shown pill takes touches over its 44 pt band, and the row's band
  /// between the pill and the first button still passes them to the transcript.
  func testShownPillTakesTouchesAndTheRestOfTheBandPasses() throws {
    let fixture = try working()
    defer { fixture.close() }
    let composer = fixture.composer
    let shape = frame(composer.statusPill, fixture)
    let first = circle(composer.floatingRow.search, fixture)
    XCTAssertFalse(composer.passesTouch(at: CGPoint(x: shape.midX, y: shape.midY), with: nil), "the pill's middle")
    XCTAssertFalse(composer.passesTouch(at: CGPoint(x: shape.midX, y: shape.minY - 5), with: nil), "over its edge")
    let gap = CGPoint(x: (shape.maxX + first.minX - ComposerFloatingRow.inset) / 2, y: shape.midY)
    XCTAssertLessThan(shape.maxX, gap.x, "a short line leaves a gap before the buttons")
    XCTAssertTrue(composer.passesTouch(at: gap, with: nil), "the gap passes to the transcript")
  }

  /// Catches an empty pill or a reserved band in an idle session: no line, no pill, and its place passes touches.
  func testIdleSessionHasNoPill() throws {
    let fixture = try screen(state: "waiting-input")
    defer { fixture.close() }
    let composer = fixture.composer
    XCTAssertFalse(fixture.controller.activityRow.hasContent)
    XCTAssertFalse(composer.statusPill.isShowing, "no line, no pill")
    XCTAssertFalse(composer.activityBandOpen)
    let card = frame(composer.card, fixture)
    let row = frame(composer.floatingRow, fixture)
    let place = CGPoint(x: card.minX + 30, y: row.midY)
    XCTAssertTrue(composer.passesTouch(at: place, with: nil), "the pill's place passes to the transcript")
  }

  /// Catches a long line pushing the pill under the buttons: it stops 6 pt before the first visible circle with the
  /// clock whole inside it, and with the command suggestions (only Keyboard left) it gets the freed room.
  func testLongLineStopsBeforeTheFirstVisibleButton() throws {
    let fixture = try working()
    defer { fixture.close() }
    let composer = fixture.composer
    let row = fixture.controller.activityRow
    let long = String(repeating: "pnpm exec vitest run server/test/manager.test.ts ", count: 3)
    try SessionToastTests.frame(
      fixture.store, #"{"type":"activity","sessionId":"s1","kind":"tool","toolName":"Shell","summary":"\#(long)"}"#,
      source: .session("s1"))
    fixture.wait("the tool line") { row.detail.text?.hasPrefix("pnpm") == true }
    fixture.settle()
    let pill = frame(composer.statusPill, fixture)
    let search = circle(composer.floatingRow.search, fixture)
    XCTAssertEqual(pill.maxX, search.minX - ComposerStatusPill.buttonGap, accuracy: 0.5, "stops before Search")
    XCTAssertFalse(row.clock.isHidden, "the clock shows")
    XCTAssertLessThanOrEqual(frame(row.clock, fixture).maxX, pill.maxX, "the clock whole inside the pill")
    XCTAssertGreaterThan(frame(row.label, fixture).width, 0, "the label keeps room; the detail gives way first")

    try fixture.type("/c")
    fixture.settle()
    XCTAssertTrue(composer.floatingRow.search.isHidden, "only Keyboard left")
    let wider = frame(composer.statusPill, fixture)
    let keyboard = circle(composer.floatingRow.keyboard, fixture)
    XCTAssertEqual(wider.maxX, keyboard.minX - ComposerStatusPill.buttonGap, accuracy: 0.5, "stops before Keyboard")
    XCTAssertGreaterThan(wider.width, pill.width, "the freed room goes to the pill")
  }

  /// Catches a blank stretch before the clock: a truncated label runs up to the gap the row keeps before the clock, in
  /// the narrow pill and in the widened one, because a detail with no room leaves together with its gap.
  func testTruncatedLabelRunsUpToTheClock() throws {
    let fixture = try working()
    defer { fixture.close() }
    let row = fixture.controller.activityRow
    try SessionToastTests.frame(
      fixture.store,
      #"""
      {"type":"activity","sessionId":"s1","kind":"tool","toolName":"Shell",
       "description":"Check whether the audio devices of the second machine respond after the update of their drivers",
       "summary":"system_profiler"}
      """#,
      source: .session("s1"))
    fixture.wait("the tool line") { row.label.text?.hasPrefix("Check") == true }
    fixture.settle()
    for state in ["narrow", "widened"] {
      if state == "widened" {
        fixture.composer.statusPill.takeTap()
        fixture.settle()
        XCTAssertTrue(fixture.composer.statusPill.expansion.isExpanded)
      }
      XCTAssertLessThan(
        row.label.bounds.width + 0.5, row.label.intrinsicContentSize.width, "\(state): the label is truncated")
      XCTAssertFalse(row.clock.isHidden)
      let gap = frame(row.clock, fixture).minX - frame(row.label, fixture).maxX
      XCTAssertEqual(
        gap, ActivityRowView.gap + ActivityRowView.clockGap, accuracy: 1, "\(state): the row's gap before the clock")
    }
  }

  /// Catches a label cut down for the workflow bar: on a 402 pt phone a workflow of six phases with a long name hides
  /// the bar in the narrow pill, so the label runs up to the clock, and the widened pill shows the bar; without a name
  /// the whole label and the bar fit side by side.
  func testNarrowPillGivesTheLabelPrecedenceOverTheWorkflowBar() throws {
    let fixture = try working()
    defer { fixture.close() }
    XCTAssertEqual(fixture.window.frame.width, 402)
    let row = fixture.controller.activityRow
    let pill = fixture.composer.statusPill
    // A turn of seconds, as on a phone, not the fixture's: the clock's width is part of the room.
    let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-7))
    try SessionToastTests.frame(
      fixture.store,
      #"""
      {"type":"sessions-snapshot","sessions":[{"id":"s1","cwd":"/Users/demo/project","title":"project",
       "state":"running","stateSince":"\#(since)","createdAt":"\#(since)","lastActivityAt":"\#(since)"}]}
      """#,
      source: .global)
    let phases = (0..<6).map { #"{"title":"Phase \#($0)","agents":2,"done":\#($0 < 2 ? 2 : 0)}"# }
      .joined(separator: ",")
    func workflow(_ name: String?) throws {
      let named = name.map { #","workflow":"\#($0)""# } ?? ""
      try SessionToastTests.frame(
        fixture.store,
        #"""
        {"type":"activity","sessionId":"s1","kind":"tool","toolName":"Spawn","agents":4,"elapsedSeconds":7,
         "delegation":"workflow"\#(named),"agentsDone":4,"phases":[\#(phases)]}
        """#,
        source: .session("s1"))
      let label = name.map(UICopy.workflowNamed) ?? UICopy.activityWorkflow
      fixture.wait("the workflow line") { row.segments.count == 6 && row.label.text == label }
      fixture.settle()
    }

    try workflow("nightly-release-candidate-checks")
    XCTAssertTrue(row.segments.isHidden, "a long name: no bar in the narrow pill")
    XCTAssertTrue(row.detail.isHidden, "nor a detail")
    let gap = frame(row.clock, fixture).minX - frame(row.label, fixture).maxX
    XCTAssertEqual(gap, ActivityRowView.gap + ActivityRowView.clockGap, accuracy: 1, "the label runs up to the clock")
    pill.takeTap()
    fixture.settle()
    XCTAssertFalse(row.segments.isHidden, "the widened pill shows the bar")
    pill.takeTap()
    fixture.settle()

    try workflow(nil)
    XCTAssertFalse(row.segments.isHidden, "no name: the bar shows")
    XCTAssertGreaterThanOrEqual(
      row.label.bounds.width, row.label.intrinsicContentSize.width - 0.5, "beside the whole label")
    XCTAssertGreaterThanOrEqual(
      row.segments.bounds.width, WorkflowBarFit.width(count: 6, segment: WorkflowBarFit.leastSegment) - 0.5,
      "4 pt segments at least")
    XCTAssertLessThanOrEqual(
      frame(row.segments, fixture).maxX, frame(row.clock, fixture).minX, "the bar before the clock")
    for button in [fixture.composer.floatingRow.search, fixture.composer.floatingRow.keyboard] {
      XCTAssertEqual(button.frame.width, ComposerFloatingRow.side, accuracy: 0.5, "the buttons keep their width")
    }
  }

  /// Catches a text of the pill under AA on its fill: the working line's label, detail and clock hold 4.5:1 on the
  /// pill in both themes (`muted2`, their ink in a card, falls under it in the light theme).
  func testLineTextsHoldContrastOnThePill() throws {
    let fixture = try working()
    defer { fixture.close() }
    let row = fixture.controller.activityRow
    try SessionToastTests.frame(
      fixture.store, #"{"type":"activity","sessionId":"s1","kind":"tool","toolName":"Shell","summary":"pnpm test"}"#,
      source: .session("s1"))
    fixture.wait("the tool line") { row.detail.text?.hasPrefix("pnpm") == true }
    XCTAssertFalse(row.clock.isHidden)
    let fill = try XCTUnwrap(fixture.composer.statusPill.backgroundColor)
    for style in [UIUserInterfaceStyle.dark, .light] {
      let traits = UITraitCollection(userInterfaceStyle: style)
      let texts: [(String, UILabel)] = [("label", row.label), ("detail", row.detail), ("clock", row.clock)]
      for (name, text) in texts {
        let ratio = JumpToBottomBarTests.contrast(
          text.textColor.resolvedColor(with: traits), fill.resolvedColor(with: traits))
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name), \(style == .dark ? "dark" : "light")")
      }
    }
  }

  /// Catches a workflow bar that squeezes the round buttons: on a 390 pt phone a workflow of twelve phases leaves every
  /// button 44 pt wide and the clock whole, also after a repaint, and the widened pill shows the bar.
  func testLongWorkflowBarLeavesTheButtonsTheirWidth() throws {
    let fixture = try working()
    defer { fixture.close() }
    fixture.window.frame = CGRect(x: 0, y: 0, width: 390, height: fixture.window.frame.height)
    fixture.settle()
    let composer = fixture.composer
    let pill = composer.statusPill
    let row = fixture.controller.activityRow
    let floating = composer.floatingRow
    let phases = (0..<12).map { #"{"title":"Phase \#($0)","agents":2,"done":\#($0 % 3)}"# }.joined(separator: ",")
    try SessionToastTests.frame(
      fixture.store,
      #"""
      {"type":"activity","sessionId":"s1","kind":"tool","toolName":"Spawn","agents":3,"elapsedSeconds":42,
       "delegation":"workflow","workflow":"atlas","agentsDone":2,"phases":[\#(phases)]}
      """#,
      source: .session("s1"))
    fixture.wait("the bar of twelve phases") { row.segments.intrinsicContentSize.width > 100 }
    fixture.settle()

    func assertFits(_ moment: String) {
      for button in [floating.search, floating.paste, floating.delete, floating.enter, floating.keyboard] {
        let name = "\(moment): \(button.accessibilityIdentifier ?? "")"
        XCTAssertFalse(button.isHidden, name)
        XCTAssertEqual(button.frame.width, ComposerFloatingRow.side, accuracy: 0.5, name)
      }
      XCTAssertFalse(row.clock.isHidden, "\(moment): the clock shows")
      XCTAssertGreaterThanOrEqual(
        row.clock.frame.width, row.clock.intrinsicContentSize.width - 0.5, "\(moment): the clock is not truncated")
      XCTAssertLessThanOrEqual(
        frame(row.clock, fixture).maxX, frame(pill, fixture).maxX, "\(moment): the clock in the pill")
    }
    assertFits("narrow")
    fixture.controller.renderNow()
    fixture.settle()
    assertFits("narrow after a repaint")

    pill.takeTap()
    fixture.settle()
    assertFits("wide")
    XCTAssertFalse(row.segments.isHidden, "the widened pill shows the bar")
    XCTAssertLessThanOrEqual(
      frame(row.segments, fixture).maxX, frame(row.clock, fixture).minX, "the bar before the clock")

    pill.takeTap()
    fixture.settle()
    assertFits("narrow again")
  }

  /// Catches a pill that cannot show its whole line: a tap widens it over the row with the buttons taking no touch
  /// under it, a second tap narrows it, and so does the end of the hold.
  func testTapWidensThePillOverTheButtonsAndItNarrowsAgain() throws {
    let fixture = try working()
    defer { fixture.close() }
    let composer = fixture.composer
    let pill = composer.statusPill
    let row = composer.floatingRow
    let narrow = frame(pill, fixture)
    let card = frame(composer.card, fixture)
    let keyboard = frame(row.keyboard, fixture)

    pill.takeTap()
    fixture.settle()
    XCTAssertTrue(pill.expansion.isExpanded)
    let wide = frame(pill, fixture)
    XCTAssertEqual(wide.minX, narrow.minX, accuracy: 0.5, "the leading edge stays")
    XCTAssertEqual(card.maxX - wide.maxX, wide.minX - card.minX, accuracy: 0.5, "to the mirror of its leading edge")
    let onKeyboard = fixture.composer.convert(CGPoint(x: keyboard.midX, y: keyboard.midY), to: row)
    XCTAssertTrue(row.hitTest(onKeyboard, with: nil)?.isDescendant(of: pill) == true, "the pill takes the touch")
    let overKeyboard = fixture.composer.convert(CGPoint(x: keyboard.midX, y: keyboard.minY + 1), to: row)
    XCTAssertTrue(
      row.hitTest(overKeyboard, with: nil)?.isDescendant(of: pill) == true, "and over Keyboard's circle, in its target")

    pill.takeTap()
    fixture.settle()
    XCTAssertFalse(pill.expansion.isExpanded, "a second tap narrows it")
    XCTAssertEqual(frame(pill, fixture), narrow, "back to its width")
    XCTAssertTrue(row.hitTest(onKeyboard, with: nil)?.isDescendant(of: row.keyboard) == true, "Keyboard takes touches")

    let start = Date()
    pill.now = { start }
    pill.takeTap()
    XCTAssertTrue(pill.expansion.isExpanded)
    let timer = try XCTUnwrap(pill.collapseTimer, "the hold's end is scheduled")
    pill.now = { start.addingTimeInterval(4) }
    timer.fire()
    fixture.settle()
    XCTAssertFalse(pill.expansion.isExpanded, "the hold's end narrows it")
    XCTAssertEqual(frame(pill, fixture), narrow)

    // A wide pill whose screen left the window while its hold ran out narrows when the screen comes back.
    pill.takeTap()
    fixture.window.rootViewController = nil
    XCTAssertNil(pill.collapseTimer, "no timer off screen")
    pill.now = { start.addingTimeInterval(20) }
    fixture.window.rootViewController = fixture.controller
    let back = try XCTUnwrap(pill.collapseTimer, "the hold's end again on screen")
    back.fire()
    XCTAssertFalse(pill.expansion.isExpanded, "narrow after the return")
  }

  /// Catches a button that takes a touch the narrowing pill still covers on screen: right after the hold's end starts
  /// the move, a touch over Delete lands on the pill and deletes nothing; when the move ends Delete takes it again.
  func testTouchOverDeleteWhileThePillNarrowsDeletesNothing() throws {
    let fixture = try working()
    defer { fixture.close() }
    let composer = fixture.composer
    let pill = composer.statusPill
    let row = composer.floatingRow
    pill.reduceMotion = { false }
    composer.textView.insertText("abc")
    let start = Date()
    pill.now = { start }
    pill.takeTap()
    fixture.wait("the wide pill on screen") {
      guard let shown = pill.layer.presentation() else { return false }
      return abs(shown.frame.width - pill.frame.width) < 0.5
    }
    let delete = row.delete
    let onDelete = row.convert(CGPoint(x: delete.bounds.midX, y: delete.bounds.midY), from: delete)
    XCTAssertTrue(pill.frame.contains(onDelete), "the wide pill covers Delete")

    pill.now = { start.addingTimeInterval(StatusPillExpansion.hold) }
    try XCTUnwrap(pill.collapseTimer).fire()
    XCTAssertFalse(pill.expansion.isExpanded, "the move to narrow has started")
    let target = row.hitTest(onDelete, with: nil)
    XCTAssertTrue(target?.isDescendant(of: pill) == true, "the pill still on screen takes the touch")
    var control = target
    while let view = control, !(view is UIControl) { control = view.superview }
    (control as? UIControl)?.sendActions(for: .touchDown)
    row.stopRepeat()
    XCTAssertEqual(composer.textView.text, "abc", "nothing deleted")

    fixture.wait("Delete takes touches after the move") {
      row.hitTest(onDelete, with: nil)?.isDescendant(of: delete) == true
    }
  }

  /// Catches a narrowing timer armed off screen: a render that reaches the wide pill while its screen is out of the
  /// window arms nothing and keeps the hold's end, and back on screen that end is armed again and narrows the pill.
  func testRenderOffScreenArmsNoTimerAndTheReturnArmsTheHoldsEnd() throws {
    let fixture = try working()
    defer { fixture.close() }
    let pill = fixture.composer.statusPill
    let start = Date()
    pill.now = { start }
    pill.takeTap()
    let end = try XCTUnwrap(pill.expansion.collapseAt)
    fixture.window.rootViewController = nil
    XCTAssertNil(pill.window)
    fixture.controller.renderNow()
    XCTAssertNil(pill.collapseTimer, "a render off screen arms no timer")
    XCTAssertEqual(pill.expansion.collapseAt, end, "the hold's end stays in the model")

    pill.now = { end.addingTimeInterval(1) }
    fixture.window.rootViewController = fixture.controller
    let back = try XCTUnwrap(pill.collapseTimer, "the return arms the hold's end")
    back.fire()
    XCTAssertFalse(pill.expansion.isExpanded, "narrow after the return")
  }

  /// Catches a line lost when a hardware keyboard comes or the field stops taking text: the row hides and the line goes
  /// back to the card's band, open for the turn; when the row comes back, so does the pill.
  func testLineMovesBetweenThePillAndTheBandWithTheRow() throws {
    let fixture = try working()
    defer { fixture.close() }
    let controller = fixture.controller
    let composer = fixture.composer
    controller.hardwareKeyboard = { true }
    controller.keyboardRuleChanged()
    fixture.settle()
    XCTAssertTrue(composer.floatingRow.isHidden)
    XCTAssertTrue(controller.activityRow.isDescendant(of: composer.activitySlot), "in the band again")
    XCTAssertTrue(composer.activityBandOpen, "the turn opens the band")
    XCTAssertFalse(composer.statusPill.isShowing)
    XCTAssertTrue(controller.activityRow.hasContent, "the line keeps its content")

    controller.hardwareKeyboard = { false }
    controller.keyboardRuleChanged()
    fixture.settle()
    XCTAssertTrue(controller.activityRow.isDescendant(of: composer.statusPill), "back in the pill")
    XCTAssertFalse(composer.activityBandOpen)
    XCTAssertTrue(composer.statusPill.isShowing)

    composer.isEditable = false
    fixture.settle()
    XCTAssertTrue(controller.activityRow.isDescendant(of: composer.activitySlot), "a field that takes no text: the band")
    XCTAssertTrue(composer.activityBandOpen)
  }
}

extension SessionViewController {
  /// The field without its floating row, so the status line stands in the card's band: the iPad idiom, which the
  /// UIKit tests run in by default, ends the dictation-first rule. On an iPhone simulator
  /// (`RAROG_IOS_SIMULATOR`) the rule would otherwise follow that simulator's hardware keyboard reading.
  func withoutFloatingRow(file: StaticString = #filePath, line: UInt = #line) {
    traitOverrides.userInterfaceIdiom = .pad
    updateTraitsIfNeeded()
    keyboardRuleChanged()
    view.layoutIfNeeded()
    XCTAssertTrue(composer.floatingRow.isHidden, "no floating row", file: file, line: line)
  }
}
