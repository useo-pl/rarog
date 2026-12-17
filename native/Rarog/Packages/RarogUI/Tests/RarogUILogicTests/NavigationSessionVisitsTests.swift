import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Which openings of a session go to the server as visits (`RarogNavigation.takeServerVisit`): a new screen or another
// session in the list selection counts, a list that comes back with the same agent, a drawer and a second pick of the
// screen already open do not. Owner: shortcuts.

private let zsh = "00000000000000a1"

/// Project willow (sessions a, b, c, terminals zsh and lazygit) with the agent `fix` standing in zsh.
@MainActor
private func stateWithAgent() -> AppState {
  let agent = Sample.session(
    id: "fix", title: "willow", label: "Fix login redirect loop", extra: #""termId":"\#(zsh)""#, createdAgo: 50)
  return searchProject(extra: [agent])
}

@MainActor
@Suite("session visits: what counts as opening a session")
struct NavigationSessionVisitsTests {
  @Test("after a cold start the first tap counts, once; no selection sends nothing")
  func coldStartTap() {
    let state = searchProject()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    #expect(nav.takeServerVisit(state) == nil, "the app starts on no screen")
    nav.selectSession("a")
    #expect(nav.takeServerVisit(state) == "a")
    #expect(nav.takeServerVisit(state) == nil, "the same opening is sent once")
    nav.selectSession("b")
    #expect(nav.takeServerVisit(state) == "b")
  }

  @Test("a push or a Live Activity tile opening a session counts, also as the first screen after a cold start")
  func pushOpensASession() {
    let state = searchProject()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.openPushTarget(PushTarget(sessionId: "b"), state: state)
    #expect(nav.takeServerVisit(state) == "b")
    nav.openPushTarget(PushTarget(sessionId: "b"), state: state)
    #expect(nav.takeServerVisit(state) == nil, "a push for the screen already open opens nothing")
  }

  @Test("the agent of the watched terminal leaving the list and coming back after a resync is no new visit")
  func resyncKeepsTheVisit() {
    var state = stateWithAgent()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.open(.terminal(zsh), state: state)
    #expect(nav.takeServerVisit(state) == "fix")
    let agent = state.sessions["fix"]
    state.sessions["fix"] = nil
    #expect(nav.takeServerVisit(state) == nil)
    state.sessions["fix"] = agent
    #expect(nav.takeServerVisit(state) == nil, "the same terminal screen, the same agent")

    nav.selectSession("a")
    #expect(nav.takeServerVisit(state) == "a")
    nav.open(.terminal(zsh), state: state)
    #expect(nav.takeServerVisit(state) == "fix", "back on the terminal from another screen is a new visit")
  }

  @Test("an agent opened as a session moves onto its terminal's route: one visit, and a later resync adds none")
  func hostedRouteKeepsTheVisit() {
    for takeFirst in [true, false] {
      var state = stateWithAgent()
      let nav = RarogNavigation(prefs: MemoryPreferences())
      nav.openPushTarget(PushTarget(sessionId: "fix"), state: state)
      var sent: [String] = []
      if takeFirst, let id = nav.takeServerVisit(state) { sent.append(id) }
      nav.settleHostedRoute(state)
      #expect(nav.detail == .terminal(zsh))
      if let id = nav.takeServerVisit(state) { sent.append(id) }
      let agent = state.sessions["fix"]
      state.sessions["fix"] = nil
      if let id = nav.takeServerVisit(state) { sent.append(id) }
      state.sessions["fix"] = agent
      if let id = nav.takeServerVisit(state) { sent.append(id) }
      #expect(sent == ["fix"], "visit taken \(takeFirst ? "before" : "after") the route moved")
    }
  }

  @Test("an agent picked again while its terminal is on screen is no visit, also after a resync; from another screen it is")
  func hostedAgentPickedAgain() {
    var state = stateWithAgent()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.selectSession("fix")
    nav.settleHostedRoute(state)
    #expect(nav.takeServerVisit(state) == "fix")
    #expect(nav.takeTerminalVisit() == zsh)

    // The list selection stays "fix", so nobody asks for a visit until the resync.
    nav.selectSession("fix")
    nav.settleHostedRoute(state)
    #expect(nav.takeTerminalVisit() == nil, "the terminal was on screen all the time")
    let agent = state.sessions["fix"]
    state.sessions["fix"] = nil
    #expect(nav.takeServerVisit(state) == nil)
    state.sessions["fix"] = agent
    #expect(nav.takeServerVisit(state) == nil)

    nav.openList()
    nav.selectSession("fix")
    nav.settleHostedRoute(state)
    #expect(nav.takeServerVisit(state) == "fix", "back from the list is a new visit")
    #expect(nav.takeTerminalVisit() == zsh)
  }

  @Test("closing the drawer or picking the open screen in it is no visit; another screen, or the same one again, is")
  func drawerIsNoVisit() {
    let state = searchProject()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    nav.noteListPlacement(.drawer)
    nav.selectSession("a")
    #expect(nav.takeServerVisit(state) == "a")
    nav.setDrawerOpen(true, cause: .toggle)
    nav.selectSession("a")
    nav.setDrawerOpen(false, cause: .toggle)
    #expect(nav.takeServerVisit(state) == nil)

    nav.openList()
    #expect(nav.takeServerVisit(state) == nil)
    nav.selectSession("a")
    #expect(nav.takeServerVisit(state) == "a", "back from the list into the same session opens it again")
  }

  @Test("a terminal counts on each opening, also straight after another terminal; leaving and an agent's exit do not")
  func terminalVisits() {
    let lazygit = "00000000000000b2"
    var state = stateWithAgent()
    let nav = RarogNavigation(prefs: MemoryPreferences())
    #expect(nav.takeTerminalVisit() == nil, "the app starts on no screen")
    nav.open(.terminal(zsh), state: state)
    #expect(nav.takeTerminalVisit() == zsh)
    #expect(nav.takeTerminalVisit() == nil, "the same opening is sent once")
    state.sessions["fix"] = nil
    #expect(nav.takeTerminalVisit() == nil)
    nav.open(.terminal(lazygit), state: state)
    #expect(nav.takeTerminalVisit() == lazygit)
    nav.selectSession("a")
    #expect(nav.takeTerminalVisit() == nil)
    nav.open(.terminal(lazygit), state: state)
    #expect(nav.takeTerminalVisit() == lazygit, "back on it from another screen")
  }
}
