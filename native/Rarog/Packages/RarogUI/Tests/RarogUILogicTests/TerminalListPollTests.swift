@testable import RarogUI
import Testing

// When the terminal list poll runs: wherever a terminals row or a terminal stands on screen, and not over the
// phone's Inbox, which hides the list.

@Suite("terminal list poll")
struct TerminalListPollTests {
  struct Case: Sendable, CustomTestStringConvertible {
    let label: String
    let detail: RarogNavigation.Detail?
    let listOnScreen: Bool
    var searchWindowShown = false
    let polls: Bool

    var testDescription: String { label }
  }

  @Test(arguments: [
    Case(label: "phone, Inbox: the list is hidden", detail: .inbox, listOnScreen: false, polls: false),
    Case(label: "phone, the list alone", detail: nil, listOnScreen: true, polls: true),
    Case(label: "phone, a project screen", detail: .project("/p"), listOnScreen: false, polls: true),
    Case(label: "iPad, Inbox beside the list", detail: .inbox, listOnScreen: true, polls: true),
    Case(label: "iPad, Inbox with the list collapsed", detail: .inbox, listOnScreen: false, polls: false),
    Case(label: "iPad, a session screen", detail: .session("s"), listOnScreen: true, polls: true),
    Case(
      label: "phone, Inbox, search window open", detail: .inbox, listOnScreen: false, searchWindowShown: true,
      polls: true),
  ])
  func condition(_ item: Case) {
    #expect(
      TerminalListPoll.watches(
        detail: item.detail, listOnScreen: item.listOnScreen, searchWindowShown: item.searchWindowShown) == item.polls)
  }
}
