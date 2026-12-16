@testable import RarogUI
import Testing

// Whether the window's swipe starts at an owner of horizontal motion, from what the views under the touch claim and
// the first step's direction.

/// One row: a readable start, the claims of the views under it, the step and the expected answer.
struct PanelSwipeOwnerCase: CustomTestStringConvertible, Sendable {
  let name: String
  let claims: [PanelSwipe.MotionClaim]
  let step: PanelSwipe.Step
  let owner: Bool

  var testDescription: String { name }
}

private let cases: [PanelSwipeOwnerCase] = [
  .init(name: "plain transcript text: no claim", claims: [], step: .right, owner: false),
  .init(
    name: "a table 835 pt wide in 370 pt scrolls across", claims: [.scroll(contentWidth: 835, width: 370)],
    step: .right, owner: true),
  .init(
    name: "a leftward start on the wide table too", claims: [.scroll(contentWidth: 835, width: 370)], step: .left,
    owner: true),
  .init(
    name: "a table that fits its column does not scroll", claims: [.scroll(contentWidth: 370, width: 370)],
    step: .right, owner: false),
  .init(
    name: "a half-point rounding over the width is no scroll", claims: [.scroll(contentWidth: 370.5, width: 370)],
    step: .right, owner: false),
  .init(
    name: "two points over the width scroll", claims: [.scroll(contentWidth: 372, width: 370)], step: .right,
    owner: true),
  .init(
    name: "a vertical list inside a wide strip: the strip owns",
    claims: [.scroll(contentWidth: 402, width: 402), .scroll(contentWidth: 1077, width: 370)], step: .right,
    owner: true),
  .init(name: "the key bar's marker, rightward", claims: [.owner], step: .right, owner: true),
  .init(name: "the key bar's marker, leftward", claims: [.owner], step: .left, owner: true),
  .init(
    name: "an Inbox row with a leftward action, leftward", claims: [.rowActions(right: false, left: true)],
    step: .left, owner: true),
  .init(
    name: "an Inbox row with a leftward action, rightward: not the row's",
    claims: [.rowActions(right: false, left: true)], step: .right, owner: false),
  .init(
    name: "a row with actions on both sides, rightward", claims: [.rowActions(right: true, left: true)],
    step: .right, owner: true),
  .init(
    name: "a row without actions", claims: [.rowActions(right: false, left: false)], step: .left, owner: false),
  .init(name: "a vertical step reaches no owner", claims: [.owner], step: .vertical, owner: false),
  .init(
    name: "a vertical step on a row with actions", claims: [.rowActions(right: true, left: true)],
    step: .vertical, owner: false),
]

@Test("start at a motion owner", arguments: cases)
func startsAtMotionOwner(_ row: PanelSwipeOwnerCase) {
  #expect(PanelSwipe.startsAtMotionOwner(row.claims, step: row.step) == row.owner)
}
