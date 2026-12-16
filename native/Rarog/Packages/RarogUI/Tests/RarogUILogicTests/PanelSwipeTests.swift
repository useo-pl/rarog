import Foundation
@testable import RarogUI
import Testing

// The swipe decision on the session screen: which side panel a horizontal swipe opens, shows, hides or closes, and
// whether the drawer follows the finger; and the axis of the first step from the vector since touch-down.

private typealias Input = PanelSwipe.Input
private typealias Decision = PanelSwipe.Decision

/// One row of the decision table: a readable state, the input and the expected decision.
struct PanelSwipeCase: CustomTestStringConvertible, Sendable {
  let name: String
  let input: PanelSwipe.Input
  let expected: PanelSwipe.Decision

  var testDescription: String { name }
}

private extension PanelSwipe.Input {
  /// A phone with the list as a closed drawer and the panel as a closed drawer, a Claude session on screen, the touch
  /// starting on the session and nothing in the way: a right swipe here opens the list.
  static let phone = PanelSwipe.Input(
    list: .drawer, listVisible: false,
    panel: .drawer, panelOpen: false, panelRoom: .withList,
    route: .claudeSession, start: .session,
    startInEdgeStrip: false, startAtMotionOwner: false, indirectPointer: false, somethingOnTop: false,
    step: .right, reduceMotion: false
  )

  /// A large phone in landscape (or an unfolded foldable): the list a visible column, the panel a closed drawer.
  static let phoneColumn = with(phone) {
    $0.list = .column
    $0.listVisible = true
  }

  /// An iPad: the list a visible column, the panel a closed column with room beside the list.
  static let pad = with(phone) {
    $0.list = .column
    $0.listVisible = true
    $0.panel = .column
  }

  /// A narrow iPad window: the list a closed drawer and no panel at all.
  static let narrowPad = with(phone) { $0.panel = .absent }

  static func with(_ base: PanelSwipe.Input, _ change: (inout PanelSwipe.Input) -> Void) -> PanelSwipe.Input {
    var input = base
    change(&input)
    return input
  }
}

private func row(
  _ name: String, _ base: Input, _ action: PanelSwipe.Action, follows: Bool,
  _ change: (inout Input) -> Void = { _ in }
) -> PanelSwipeCase {
  PanelSwipeCase(name: name, input: .with(base, change), expected: Decision(action: action, followsFinger: follows))
}

private let cases: [PanelSwipeCase] = [
  // Phone, list in a drawer, start on the session, nothing open.
  row("phone drawer: Claude session, right opens the list", .phone, .openList, follows: true),
  row("phone drawer: Claude session, left opens the panel", .phone, .openPanel, follows: true) { $0.step = .left },
  row("phone drawer: other route (terminal), right opens the list", .phone, .openList, follows: true) {
    $0.route = .other
  },
  row("phone drawer: other route, left does nothing", .phone, .none, follows: false) {
    $0.route = .other
    $0.step = .left
  },
  row("phone drawer: no route, right does nothing", .phone, .none, follows: false) { $0.route = .empty },
  row("phone drawer: no route, left does nothing", .phone, .none, follows: false) {
    $0.route = .empty
    $0.step = .left
  },

  // Narrow iPad window: as the phone, but no panel.
  row("narrow iPad: Claude session, right opens the list", .narrowPad, .openList, follows: true),
  row("narrow iPad: terminal, right opens the list", .narrowPad, .openList, follows: true) { $0.route = .other },
  row("narrow iPad: Claude session, left does nothing (no panel)", .narrowPad, .none, follows: false) {
    $0.step = .left
  },

  // Phone with the list in a column, start on the session.
  row("phone column: hidden list, right shows it", .phoneColumn, .openList, follows: false) {
    $0.listVisible = false
  },
  row("phone column: visible list, right does nothing", .phoneColumn, .none, follows: false),
  row("phone column: Claude session, left opens the panel drawer", .phoneColumn, .openPanel, follows: true) {
    $0.step = .left
  },
  row("phone column: start in the list column does nothing", .phoneColumn, .none, follows: false) {
    $0.start = .list
    $0.step = .left
  },
  row("phone column: other route, left does nothing", .phoneColumn, .none, follows: false) {
    $0.route = .other
    $0.step = .left
  },

  // iPad, list and panel as columns, start on the session.
  row("iPad: open panel, right closes it", .pad, .closePanel, follows: true) {
    $0.listVisible = false
    $0.panelOpen = true
  },
  row("iPad: open panel beside a visible list, right closes the panel first", .pad, .closePanel, follows: true) {
    $0.panelOpen = true
  },
  row("iPad: hidden list and closed panel, right shows the list", .pad, .openList, follows: false) {
    $0.listVisible = false
  },
  row("iPad: visible list and closed panel, right does nothing", .pad, .none, follows: false),
  row("iPad: Claude session with room beside the list, left opens the panel", .pad, .openPanel, follows: true) {
    $0.step = .left
  },
  row(
    "iPad: visible list, room only without it, left hides the list and opens the panel",
    .pad, .hideListOpenPanel, follows: true
  ) {
    $0.panelRoom = .withoutList
    $0.step = .left
  },
  row("iPad: hidden list, room only without it, left opens the panel", .pad, .openPanel, follows: true) {
    $0.listVisible = false
    $0.panelRoom = .withoutList
    $0.step = .left
  },
  row("iPad: open panel, left does nothing", .pad, .none, follows: false) {
    $0.panelOpen = true
    $0.step = .left
  },
  row("iPad: other route, left does nothing", .pad, .none, follows: false) {
    $0.route = .other
    $0.step = .left
  },
  row("iPad: start in the list column does nothing", .pad, .none, follows: false) {
    $0.start = .list
    $0.step = .left
  },
  row("iPad: start in the panel column does nothing", .pad, .none, follows: false) {
    $0.panelOpen = true
    $0.start = .panel
  },
  row("iPad: no room for the panel at all, left does nothing", .pad, .none, follows: false) {
    $0.panelRoom = .noRoom
    $0.step = .left
  },
  row("iPad: no route, right does nothing", .pad, .none, follows: false) {
    $0.route = .empty
    $0.listVisible = false
  },

  // Guards before every table, each on a state that would otherwise open the list.
  row("vertical first step scrolls instead", .phone, .none, follows: false) { $0.step = .vertical },
  row("start at a motion owner does nothing", .phone, .none, follows: false) { $0.startAtMotionOwner = true },
  row("start at a motion owner inside the edge strip still opens the list", .phone, .openList, follows: true) {
    $0.startAtMotionOwner = true
    $0.startInEdgeStrip = true
  },
  row("indirect pointer does nothing", .phone, .none, follows: false) { $0.indirectPointer = true },
  row("something on top does nothing", .phone, .none, follows: false) { $0.somethingOnTop = true },
  // Each on the direction that the other drawer would otherwise open.
  row("open list drawer, left does nothing", .phone, .none, follows: false) {
    $0.listVisible = true
    $0.step = .left
  },
  row("open panel drawer, right does nothing", .phone, .none, follows: false) { $0.panelOpen = true },
  row("Reduce Motion: the list opens without following the finger", .phone, .openList, follows: false) {
    $0.reduceMotion = true
  },
  row("Reduce Motion: the iPad panel opens without following the finger", .pad, .openPanel, follows: false) {
    $0.reduceMotion = true
    $0.step = .left
  },
]

/// One first step: the vector from the touch-down point and the axis it gives.
struct PanelSwipeAxisCase: CustomTestStringConvertible, Sendable {
  let name: String
  let dx: Double
  let dy: Double
  let expected: PanelSwipe.Step

  var testDescription: String { name }
}

private let axisCases: [PanelSwipeAxisCase] = [
  PanelSwipeAxisCase(name: "0° right is right", dx: 12, dy: 0, expected: .right),
  PanelSwipeAxisCase(name: "0° left is left", dx: -12, dy: 0, expected: .left),
  // tan 30° = 0.5774
  PanelSwipeAxisCase(name: "30° down-right is right", dx: 17.32, dy: 10, expected: .right),
  PanelSwipeAxisCase(name: "30° up-left is left", dx: -17.32, dy: -10, expected: .left),
  PanelSwipeAxisCase(name: "exactly 45° is vertical", dx: 10, dy: 10, expected: .vertical),
  PanelSwipeAxisCase(name: "exactly 45° up-left is vertical", dx: -10, dy: -10, expected: .vertical),
  PanelSwipeAxisCase(name: "60° is vertical", dx: 10, dy: 17.32, expected: .vertical),
]

@Suite("swipe on the session screen: PanelSwipe")
struct PanelSwipeTests {
  @Test("a swipe's start state gives one action and whether the drawer follows the finger", arguments: cases)
  func decision(_ swipe: PanelSwipeCase) {
    #expect(PanelSwipe.decide(swipe.input) == swipe.expected)
  }

  @Test("the first step is horizontal only below 45°", arguments: axisCases)
  func firstStep(_ step: PanelSwipeAxisCase) {
    #expect(PanelSwipe.firstStep(dx: step.dx, dy: step.dy) == step.expected)
  }
}
