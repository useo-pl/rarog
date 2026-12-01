@testable import RarogUI
import Testing

// When the terminal list poll runs: wherever a terminals row or a terminal stands on screen, and not over the
// phone's Inbox, which hides the list.

@Suite("terminal list poll")
struct TerminalListPollTests {
  struct Case: Sendable, CustomTestStringConvertible {
    let label: String
    let detail: RarogNavigation.Detail?
    let regularWidth: Bool
    var listHidden = false
    var searchWindowShown = false
    let polls: Bool

    var testDescription: String { label }
  }

  @Test(arguments: [
    Case(label: "phone, Inbox: the list is hidden", detail: .inbox, regularWidth: false, polls: false),
    Case(label: "phone, the list alone", detail: nil, regularWidth: false, polls: true),
    Case(label: "phone, a project screen", detail: .project("/p"), regularWidth: false, polls: true),
    Case(label: "iPad, Inbox beside the list", detail: .inbox, regularWidth: true, polls: true),
    Case(
      label: "iPad, Inbox with the list collapsed", detail: .inbox, regularWidth: true, listHidden: true,
      polls: false),
    Case(label: "iPad, a session screen", detail: .session("s"), regularWidth: true, polls: true),
    Case(
      label: "phone, Inbox, search window open", detail: .inbox, regularWidth: false, searchWindowShown: true,
      polls: true),
    Case(
      label: "iPad, Inbox with the list collapsed, search window open", detail: .inbox, regularWidth: true,
      listHidden: true, searchWindowShown: true, polls: true),
  ])
  func condition(_ item: Case) {
    #expect(
      TerminalListPoll.watches(
        detail: item.detail, regularWidth: item.regularWidth, listHidden: item.listHidden,
        searchWindowShown: item.searchWindowShown) == item.polls)
  }
}
