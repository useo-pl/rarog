import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Nawigacja, wiersze projektów, zakładki i menu skrótów.

/// Stan z kilkoma sesjami w dwóch projektach (`/Users/demo/Projects/<projekt>`).
@MainActor
private func twoProjects() -> AppState {
  var state = AppState(clientBuild: 1)
  let sessions = [
    Sample.session(id: "v-old", title: "willow", label: "parser dat", state: "done", createdAgo: 9000, activityAgo: 4000),
    Sample.session(id: "v-new", title: "willow", label: "zapis notatek", state: "waiting-permission",
                   createdAgo: 3000, activityAgo: 60),
    Sample.session(id: "p1", title: "rarog", label: "resync", state: "running", createdAgo: 600, activityAgo: 10),
  ]
  for session in sessions { state.sessions[session.id] = session }
  state.sessionsLoaded = true
  state.global = .online
  state.compat = .ok
  return state
}

@MainActor
@Suite("nawigacja: projekty, zakładki, Cmd+L, lista, „×”")
struct NavigationTests {
  @Test("tap w projekt: zapamiętana zakładka tego urządzenia, inaczej ostatnio aktywna; pamięć przeżywa restart")
  func openProjectRemembers() {
    let prefs = MemoryPreferences()
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: prefs)
    navigation.openProject("/Users/demo/Projects/willow", state: state)
    #expect(navigation.detail == .session("v-new"), "ostatnio aktywna")
    navigation.detail = .session("v-old")
    navigation.noteVisit(state)
    navigation.detail = .session("p1")
    navigation.noteVisit(state)

    let restarted = RarogNavigation(prefs: prefs)
    restarted.openProject("/Users/demo/Projects/willow", state: state)
    #expect(restarted.detail == .session("v-old"), "zapamiętana zakładka po ponownym uruchomieniu")
    restarted.openProject("/Users/demo/Projects/nowy", state: state)
    #expect(restarted.detail == .project("/Users/demo/Projects/nowy"), "projekt bez sesji = ekran projektu")
  }

  @Test("Cmd+L: poprzedni projekt, drugie naciśnięcie z powrotem; martwy pominięty; z listy ostatni")
  func previousProject() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(navigation.previousProjectCwd(state) == nil, "pusta historia: skrót milczy")
    navigation.detail = .session("v-new")
    navigation.noteVisit(state)
    navigation.detail = .session("p1")
    navigation.noteVisit(state)
    #expect(navigation.previousProjectCwd(state) == "/Users/demo/Projects/willow")
    #expect(navigation.openPreviousProject(state))
    #expect(navigation.detail == .session("v-new"))
    navigation.noteVisit(state)
    #expect(navigation.openPreviousProject(state))
    #expect(navigation.detail == .session("p1"), "drugie Cmd+L wraca")
    navigation.noteVisit(state)

    navigation.detail = nil
    #expect(navigation.previousProjectCwd(state) == "/Users/demo/Projects/rarog", "z listy: ostatnio odwiedzony")
    var gone = state
    gone.sessions["p1"] = nil
    #expect(navigation.previousProjectCwd(gone) == "/Users/demo/Projects/willow", "projekt bez sesji pominięty")
  }

  @Test("Cmd+1 is the session on screen, the project's other sessions get no digit; without a bar the key is silent")
  func digits() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(navigation.shortcutMenu(state).tabs.isEmpty && navigation.shortcutMenu(state).lastTab == nil)
    #expect(!navigation.openTab(.session("v-old"), state: state), "without a bar the key is silent")
    navigation.detail = .session("v-new")
    #expect(navigation.shortcutMenu(state).tabs == [.init(number: 1, label: "zapis notatek", target: .session("v-new"))])
    #expect(navigation.shortcutMenu(state).lastTab == nil, "no terminal: Cmd+9 is silent")
    navigation.detail = .session("v-old")
    #expect(navigation.shortcutMenu(state).tabs == [.init(number: 1, label: "parser dat", target: .session("v-old"))])
  }

  @Test("Cmd+1 the open session, Cmd+2…8 the terminals, 9 on the last terminal past the seventh; no keyboard, no keys")
  func tabDigits() {
    func tab(_ id: String, _ kind: ProjectTabModel.Kind, current: Bool = false) -> ProjectTabModel {
      let target: ProjectTabRef = kind == .session ? .session(id) : .terminal(id)
      return ProjectTabModel(
        id: id, kind: kind, target: target, label: id, tone: .quiet, current: current, spoken: id)
    }
    let sessions = [tab("s1", .session), tab("s2", .session, current: true), tab("s3", .session)]
    let nine = (1...9).map { tab("t\($0)", .terminal) }
    let invite = ProjectTabModel(
      id: "terminal-invite", kind: .invite(enabled: true), target: nil, label: "", tone: .quiet, current: false,
      spoken: "")

    let full = ShortcutMenu.Numbering(sessions + nine, session: .session("s2"))
    #expect(full.tabs.map(\.number) == Array(1...8))
    #expect(full.tabs.map(\.target) == [.session("s2")] + (1...7).map { .terminal("t\($0)") })
    #expect(full.last == .terminal("t9"))
    let digits = full.digits(hardwareKeyboard: true)
    #expect(digits[.terminal("t9")] == 9 && digits[.terminal("t8")] == nil && digits.count == 9, "the eighth: no key")
    #expect(digits[.session("s1")] == nil && digits[.session("s3")] == nil, "the other sessions: no digit")
    #expect(full.digits(hardwareKeyboard: false).isEmpty, "a digit without the Cmd key says nothing")

    let short = ShortcutMenu.Numbering(sessions + nine.prefix(2), session: .session("s2"))
    #expect(short.digits(hardwareKeyboard: true) == [.session("s2"): 1, .terminal("t1"): 2, .terminal("t2"): 3],
            "the last terminal keeps its own key, Cmd+9 leads to it too")
    #expect(short.last == .terminal("t2"))
    // The seventh terminal is Cmd+8; an eighth and last one is Cmd+9.
    let eight = ShortcutMenu.Numbering(Array(nine.prefix(8)), session: nil)
    #expect(eight.digits(hardwareKeyboard: true)[.terminal("t7")] == 8)
    #expect(eight.digits(hardwareKeyboard: true)[.terminal("t8")] == 9)
    #expect(eight.tabs.first?.number == 2, "no open session: the terminals still start at Cmd+2")
    #expect(ShortcutMenu.Numbering([invite], session: nil).tabs.isEmpty, "a tab without a target gets no digit")
  }

  @Test("Cmd+1…9 targets the id drawn in the menu: a closed tab and another project's tab do nothing")
  func digitsTargetDrawnId() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("v-new")
    let menu = navigation.shortcutMenu(state)
    navigation.detail = .session("v-old")
    // Between the drawing and the press the drawn session closes: no jump, no neighbour in its place.
    var later = state
    later.sessions["v-new"] = nil
    #expect(!navigation.openTab(menu.tabs[0].target, state: later), "a closed target does nothing")
    #expect(navigation.detail == .session("v-old"))
    #expect(!navigation.openTab(.session("p1"), state: later), "a tab outside the current project does nothing")
    #expect(navigation.openTab(menu.tabs[0].target, state: state))
    #expect(navigation.detail == .session("v-new"))
  }

  @Test("Cmd+B: tylko przy otwartym szczególe; stan przeżywa ponowne uruchomienie")
  func listToggle() {
    let prefs = MemoryPreferences()
    let navigation = RarogNavigation(prefs: prefs)
    navigation.toggleList()
    #expect(!navigation.listCollapsed, "na ekranie listy skrót nic nie robi")
    navigation.detail = .session("p1")
    navigation.toggleList()
    #expect(navigation.listHidden)
    navigation.detail = nil
    #expect(!navigation.listHidden, "bez szczegółu lista zawsze widoczna (nie pułapka)")
    #expect(RarogNavigation(prefs: prefs).listCollapsed)
  }

  @Test("Option+Cmd+1…4 choose a segment only while the list is on screen, takes taps and no sheet stands")
  func listFilterKeys() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    #expect(navigation.listFilterKeysWork(state), "the list alone on screen")
    #expect(navigation.shortcutMenu(state).canListFilter)
    var loading = state
    loading.sessionsLoaded = false
    #expect(!navigation.listFilterKeysWork(loading), "segments disabled before the first list")

    navigation.detail = .session("p1")
    #expect(!navigation.listFilterKeysWork(state), "the closed drawer")
    navigation.toggleList()
    #expect(navigation.listFilterKeysWork(state), "the open drawer over the session")
    navigation.toggleList()
    navigation.noteListPlacement(.column)
    #expect(navigation.listFilterKeysWork(state), "a window that is not compact shows the list beside the session")
    navigation.toggleList()
    #expect(!navigation.listFilterKeysWork(state), "the list folded with Cmd+B")
    #expect(!navigation.shortcutMenu(state).canListFilter)
    navigation.toggleList()

    navigation.openNote(cwd: "/Users/demo/Projects/rarog")
    #expect(!navigation.shortcutMenu(state).canListFilter, "silent under a sheet")
    #expect(!navigation.accepts(.listFilter(.working)))
  }

  @Test("„×”: pierwsze naciśnięcie uzbraja, drugie w 5 s potwierdza; po czasie i po zmianie ekranu od nowa")
  func closeArming() {
    var state = twoProjects()
    state.sessions["cx"] = Sample.session(id: "cx", title: "rarog", extra: #""engine":"codex""#)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let now = Sample.now
    navigation.detail = .session("p1")
    #expect(navigation.requestClose("p1", state: state, now: now) == .armed)
    #expect(navigation.isCloseArmed("p1", now: now.addingTimeInterval(4)))
    #expect(navigation.requestClose("p1", state: state, now: now.addingTimeInterval(4)) == .confirmed)
    #expect(navigation.requestClose("p1", state: state, now: now) == .armed)
    #expect(navigation.requestClose("p1", state: state, now: now.addingTimeInterval(6)) == .armed, "uzbrojenie wygasło")
    navigation.detail = .session("v-new")
    #expect(navigation.closeArm == nil, "zmiana ekranu rozbraja")
    #expect(navigation.requestClose("cx", state: state, now: now) == .unavailable, "Codex nie ma „×”")
  }

  @Test("„×”: utrata fokusu i dezaktywacja sceny w oknie 5 s gaszą uzbrojenie; następne naciśnięcie uzbraja od nowa")
  func closeDisarmedByFocusAndScene() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let now = Sample.now
    navigation.detail = .session("p1")
    #expect(navigation.requestClose("p1", state: state, now: now) == .armed)
    navigation.disarmClose()
    #expect(!navigation.isCloseArmed("p1", now: now.addingTimeInterval(1)), "rozbrojone przed upływem 5 s")
    #expect(navigation.requestClose("p1", state: state, now: now.addingTimeInterval(1)) == .armed, "nie zamyka")
    #expect(navigation.requestClose("p1", state: state, now: now.addingTimeInterval(2)) == .confirmed)
  }

  @Test("Cmd+X: zaznaczenie w polu z fokusem wycina i nie uzbraja; bez zaznaczenia zamyka zakładkę z „×”")
  func cmdXCutsSelection() {
    #expect(CloseTabKey(covered: false, composerFocused: true, selectionLength: 4, canClose: true) == .cut,
            "wycina, nie uzbraja")
    #expect(CloseTabKey(covered: false, composerFocused: true, selectionLength: 4, canClose: false) == .cut,
            "wycinanie bez „×”")
    #expect(CloseTabKey(covered: false, composerFocused: true, selectionLength: 0, canClose: true) == .close)
    #expect(CloseTabKey(covered: false, composerFocused: false, selectionLength: 4, canClose: true) == .close,
            "zaznaczenie w polu bez fokusu nie wycina")
    #expect(CloseTabKey(covered: false, composerFocused: true, selectionLength: 0, canClose: false) == .unavailable)
  }

  // Catches: a cut picked from the focused field's selection before the cover is read, which cuts the hidden draft.
  @Test("Cmd+X under a drawer neither cuts nor closes")
  func cmdXUnderADrawer() {
    #expect(CloseTabKey(covered: true, composerFocused: true, selectionLength: 4, canClose: true) == .unavailable)
    #expect(CloseTabKey(covered: true, composerFocused: false, selectionLength: 0, canClose: true) == .unavailable)
  }

  @Test("zdanie pod paskiem: czytnik słyszy je raz, przy powstaniu; gaszenie innego zdania nic nie zmienia")
  func noticeAnnouncedOnce() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var spoken: [String] = []
    navigation.announce = { spoken.append($0) }
    navigation.post("Limit paneli Raroga.")
    let first = navigation.notice
    #expect(spoken == ["Limit paneli Raroga."])
    navigation.clearNotice(UUID())
    #expect(navigation.notice == first, "obce id nie gasi")
    navigation.post("Zakładanie wyłączone.")
    #expect(spoken == ["Limit paneli Raroga.", "Zakładanie wyłączone."])
    navigation.clearNotice(navigation.notice!.id)
    #expect(navigation.notice == nil && spoken.count == 2)
  }

  @Test("shortcut menu: the open session with its number and name, the Cmd+L target by the project name")
  func shortcutMenu() {
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    var listOnly = ShortcutMenu()
    listOnly.canListFilter = true
    #expect(navigation.shortcutMenu(state) == listOnly, "the list screen: only the filter keys")
    navigation.detail = .session("p1")
    navigation.noteVisit(state)
    navigation.detail = .session("v-new")
    navigation.noteVisit(state)
    let menu = navigation.shortcutMenu(state)
    #expect(menu.tabs == [.init(number: 1, label: "zapis notatek", target: .session("v-new"))])
    #expect(menu.lastTab == nil && menu.canNewSession && menu.canToggleList)
    #expect(menu.previousProject == "rarog")
    #expect(UICopy.shortcutPreviousProject(menu.previousProject) == "Poprzedni projekt: rarog")
  }
}

@MainActor
@Suite("wiersze projektów i zakładki: liczniki, git, znaczniki, zdania czytnika")
struct ProjectRowsTests {
  @Test("wiersz: licznik w tonie najpilniejszej sesji, znacznik otwartego i celu Cmd+L, zdanie czytnika")
  func rows() {
    var state = twoProjects()
    state.sessions["p1"] = Sample.session(
      id: "p1", title: "rarog", label: "resync", state: "running",
      extra: #""branch":"feat/m1","ahead":3,"behind":0"#, activityAgo: 10)
    let rows = state.projectRows(
      openCwd: "/Users/demo/Projects/rarog", jumpCwd: "/Users/demo/Projects/willow")
    let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
    let willow = byName["willow"]!
    #expect(willow.agents == 2 && willow.tone == .waiting && willow.jumpTarget && !willow.open)
    let rarog = byName["rarog"]!
    #expect(rarog.open && !rarog.jumpTarget)
    #expect(rarog.branch == "feat/m1" && rarog.ahead == 3 && rarog.behind == nil, "zero chowa strzałkę")
    #expect(rarog.path == nil, "jednoznaczna nazwa bez ścieżki")
    #expect(rarog.spoken == "rarog, 1 agent, pracuje, gałąź feat/m1, 3 do wysłania, otwarty")
    #expect(willow.spoken.hasSuffix("cel skrótu Command L"))
  }

  @Test("wiersz projektu, w którym agent czeka na zadanie w tle: ton licznika i zdanie czytnika")
  func backgroundWaitRow() {
    var state = AppState(clientBuild: 1)
    state.sessions["m"] = Sample.session(
      id: "m", title: "rarog", state: "done",
      extra: #""backgroundTasks":[{"id":"t","kind":"monitor","description":"log"}]"#)
    let row = state.projectRows(openCwd: nil, jumpCwd: nil).first { $0.name == "rarog" }
    #expect(row?.tone == .backgroundWait)
    #expect(row?.spoken == "rarog, 1 agent, czeka na zadanie w tle")
    #expect(UICopy.toneSpoken(.backgroundWait) == "czeka na zadanie w tle")
  }

  @Test("project header without counters: terminals in the directory do not reach the row model")
  func noTerminalCount() throws {
    var state = twoProjects()
    state.capabilities = Capabilities(Sample.decode(
      VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true}"#))
    let terminals = [("00000000000000a1", 1), ("00000000000000b2", 2)].map { id, slot in
      Sample.decode(TerminalListEntry.self, #"""
        {"id":"\#(id)","cwd":"/Users/demo/Projects/rarog","live":true,"slot":\#(slot),"proc":"zsh","role":"shell"}
        """#)
    }
    _ = state.apply(.terminals(.loaded(terminals, at: Sample.now)), now: Sample.now)
    #expect(state.projectTerminals("/Users/demo/Projects/rarog").count == 2, "the terminal tabs are there")
    let rarog = try #require(state.projectRows(openCwd: nil, jumpCwd: nil).first { $0.name == "rarog" })
    #expect(rarog.spoken == "rarog, 1 agent, pracuje", "agent count and state, no terminals")
    #expect(!Mirror(reflecting: rarog).children.contains { $0.label == "terminals" }, "no terminal count field")
  }

  @Test("ta sama nazwa w dwóch katalogach: ścieżka w drugiej linii")
  func ambiguous() {
    var state = AppState(clientBuild: 1)
    state.sessions["a"] = Sample.session(id: "a", title: "rarog")
    state.sessions["b"] = Sample.decode(SessionSummary.self, #"""
      {"id":"b","cwd":"/Users/demo/Archiwum/rarog","title":"rarog","state":"done",
       "stateSince":"\#(Sample.iso(10))","createdAt":"\#(Sample.iso(10))","lastActivityAt":"\#(Sample.iso(10))"}
      """#)
    let rows = state.projectRows(openCwd: nil, jumpCwd: nil)
    #expect(Set(rows.compactMap(\.path)) == ["~/Projects/rarog", "~/Archiwum/rarog"])
  }

  @Test("zakładki: etykieta albo #id, zdanie bieżącej i siostry, ton kreski")
  func tabs() {
    var state = twoProjects()
    state.sessions["bez"] = Sample.session(id: "abcdef12", title: "willow", label: nil, createdAgo: 100)
    let tabs = state.projectTabModels(cwd: "/Users/demo/Projects/willow", current: .session("v-new"))
    #expect(tabs.map(\.label) == ["parser dat", "zapis notatek", "#abcd"])
    #expect(tabs[1].current && tabs[1].spoken == "zapis notatek, czeka na zgodę")
    #expect(tabs[0].spoken == "Przejdź do sesji: parser dat, gotowe")
    #expect(tabs[1].tone == .waiting)
  }

  @Test("zakładka sesji, która czeka na zadanie w tle: zdanie czytnika ma słowo tonu, bez zadań — nie")
  func backgroundWaitTabSpoken() {
    let monitor = #""seen":true,"backgroundTasks":[{"id":"m","kind":"monitor","description":"log serwera"}]"#
    let waiting = Sample.session(label: "parser", state: "waiting-input", extra: monitor)
    let idle = Sample.session(label: "parser", state: "waiting-input", extra: #""seen":true"#)
    #expect(waiting.statusTone == .backgroundWait && idle.statusTone == .quiet)
    #expect(UICopy.tabSpoken(waiting, current: true) == "parser, bezczynna, czeka na zadanie w tle")
    #expect(UICopy.tabSpoken(waiting, current: false) == "Przejdź do sesji: parser, bezczynna, czeka na zadanie w tle")
    #expect(UICopy.tabSpoken(idle, current: true) == "parser, bezczynna")
    #expect(UICopy.tabSpoken(idle, current: false) == "Przejdź do sesji: parser, bezczynna")
  }

  @Test("copy: blokada zakładania zdaniem serwera, odmowy, zamknięcie mówi skutek")
  func copy() {
    #expect(UICopy.launchBlocked(nil) == UICopy.launchBlockedFallback)
    #expect(UICopy.launchBlocked("Limit paneli Raroga.") == "Limit paneli Raroga.")
    #expect(UICopy.createMessage(.refused("Za szybko.")) == "Za szybko.")
    #expect(UICopy.createMessage(.created(sessionId: "x", trustPrompt: false)) == nil)
    #expect(UICopy.createMessage(.created(sessionId: "x", trustPrompt: true)) == UICopy.trustPrompt)
    #expect(UICopy.closeMessage(.refused(nil)) == UICopy.closeFailed)
    let done = Sample.session(state: "done")
    #expect(UICopy.closeLabel(done) == "Usuń z listy")
    #expect(UICopy.closeLabel(Sample.session()) == "Zamknij panel w herdr")
    #expect(UICopy.agentsSpoken(1) == "1 agent" && UICopy.agentsSpoken(3) == "agentów: 3")
  }

  @Test("session history: a visit is the list selection; the project screen records nothing; survives a restart")
  func sessionVisits() {
    let prefs = MemoryPreferences()
    let state = twoProjects()
    let navigation = RarogNavigation(prefs: prefs)
    navigation.detail = .session("v-old")
    navigation.noteSessionVisit(state)
    navigation.detail = .session("p1")
    navigation.noteSessionVisit(state)
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids == ["v-old", "p1"], "repeating the current session records nothing")

    navigation.detail = .project("/Users/demo/Projects/willow")
    navigation.noteSessionVisit(state)
    navigation.detail = nil
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids == ["v-old", "p1"], "a project screen and the list are not visits")

    navigation.detail = .session("launching")
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids == ["v-old", "p1", "launching"], "a visit needs no known project directory")
    #expect(navigation.lastVisitedSession(state) == "p1", "the newest visit the app knows, an unknown one skipped")

    let restarted = RarogNavigation(prefs: prefs)
    #expect(restarted.sessionHistory.ids == ["v-old", "p1", "launching"], "history read back from the preferences")
  }

  @Test("session history: an agent in the watched Rarog terminal is a visit, also when it appears later")
  func terminalAgentVisits() {
    let term = "0123456789abcdef"
    var state = twoProjects()
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .terminal(term)
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids.isEmpty, "a bare shell is not a session visit")

    state.sessions["cx"] = Sample.session(id: "cx", title: "willow", label: nil, state: "waiting-input",
                                          extra: #""engine":"codex","termId":"\#(term)""#, createdAgo: 100)
    #expect(navigation.listSelection(state) == "cx")
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids == ["cx"], "the agent that appeared in the watched terminal")

    navigation.detail = .session("v-new")
    navigation.noteSessionVisit(state)
    navigation.detail = .terminal(term)
    navigation.noteSessionVisit(state)
    #expect(navigation.sessionHistory.ids == ["v-new", "cx"], "the terminal route with an agent records the agent")
  }

  /// `twoProjects()` with the terminal `term` (slot 1) in willow, the project of `v-old` and `v-new`.
  private func willowWithTerminal(_ term: String) -> AppState {
    var state = twoProjects()
    state.capabilities = Capabilities(Sample.decode(
      VersionInfo.self, #"{"version":"1","protocolVersion":3,"serverStartId":"s","termEnabled":true}"#))
    let entry = Sample.decode(TerminalListEntry.self, #"""
      {"id":"\#(term)","cwd":"/Users/demo/Projects/willow","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#)
    _ = state.apply(.terminals(.loaded([entry], at: Sample.now)), now: Sample.now)
    return state
  }

  @Test("a terminal keeps the tab of the session it was entered from; a tap goes back, another session replaces it")
  func terminalKeepsSessionTab() throws {
    let term = "00000000000000a1"
    let state = willowWithTerminal(term)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("v-old")
    navigation.noteVisit(state)
    navigation.detail = .terminal(term)
    navigation.noteVisit(state)

    let pad = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(pad.tabs.map(\.id) == ["v-old", "term.\(term)"], "the session stays on the bar beside the terminal")
    #expect(pad.tabs.filter(\.current).map(\.id) == ["term.\(term)"], "the terminal is the current tab")
    #expect(pad.siblings.map(\.id) == ["v-new"], "the chip counts the other sessions only")
    let kept = try #require(pad.tabs.first)
    #expect(!kept.closes && kept.tap == .open(.session("v-old")), "no \"×\" on the kept tab, a tap opens the session")
    let phone = TabBarTerminals(navigation.stripTabs(state), compact: true)
    #expect(phone.tabs.map(\.id) == ["v-old", "term.\(term)"], "the phone keeps it too")
    #expect(navigation.tabRefs(state) == [.session("v-old"), .session("v-new"), .terminal(term)], "Cmd+1…9 order")

    guard case let .open(target) = kept.tap else { return }
    #expect(navigation.openTab(target, state: state))
    #expect(navigation.detail == .session("v-old"), "the tap goes back to the session")
    navigation.noteVisit(state)

    // Terminal, then another session (from the chip's window or the list): the session tab shows that one.
    navigation.detail = .terminal(term)
    navigation.noteVisit(state)
    #expect(navigation.openTab(.session("v-new"), state: state))
    navigation.noteVisit(state)
    let onB = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(onB.tabs.map(\.id) == ["v-new", "term.\(term)"] && onB.tabs.first?.current == true)
    #expect(onB.siblings.map(\.id) == ["v-old"])
    navigation.detail = .terminal(term)
    navigation.noteVisit(state)
    let back = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(back.tabs.map(\.id) == ["v-new", "term.\(term)"] && back.tabs.first?.current == false)

    // A terminal being opened from the session keeps the session's tab as well.
    navigation.detail = .openingTerminal(TerminalOpening(cwd: "/Users/demo/Projects/willow", slot: .next))
    let opening = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(opening.tabs.map(\.id) == ["v-new", "term.\(term)", "terminal-opening"])
    #expect(opening.tabs.filter(\.current).map(\.id) == ["terminal-opening"])
  }

  @Test("the kept session closed in the background: its tab goes, no earlier session takes its place")
  func keptSessionClosed() {
    let term = "00000000000000a1"
    var state = willowWithTerminal(term)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    for id in ["v-new", "v-old"] {
      navigation.detail = .session(id)
      navigation.noteVisit(state)
    }
    navigation.detail = .terminal(term)
    navigation.noteVisit(state)
    state.sessions["v-old"] = nil
    let bar = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(bar.tabs.map(\.id) == ["term.\(term)"], "the closed session's tab is gone")
    #expect(bar.siblings.map(\.id) == ["v-new"], "the session visited before stays behind the chip")
  }

  @Test("the app starts on a terminal: the tab of the project's last session, none without one")
  func keptSessionAfterRestart() {
    let term = "00000000000000a1"
    let state = willowWithTerminal(term)
    let prefs = MemoryPreferences()
    let before = RarogNavigation(prefs: prefs)
    before.detail = .session("v-old")
    before.noteVisit(state)
    before.detail = .session("p1")
    before.noteVisit(state)
    before.detail = .terminal(term)
    before.noteVisit(state)

    let restarted = RarogNavigation(prefs: prefs)
    restarted.detail = .terminal(term)
    let bar = TabBarTerminals(restarted.stripTabs(state), compact: false)
    #expect(bar.tabs.map(\.id) == ["v-old", "term.\(term)"], "the session of THIS project, read from the preferences")

    let fresh = RarogNavigation(prefs: MemoryPreferences())
    fresh.detail = .terminal(term)
    let none = TabBarTerminals(fresh.stripTabs(state), compact: false)
    #expect(none.tabs.map(\.id) == ["term.\(term)"] && none.siblings.map(\.id) == ["v-old", "v-new"], "no memory")
    #expect(NavigationPreferences.serverScoped.contains(NavigationPreferences.projectSessionTabs),
            "session ids of a server: a new data space clears them")
  }

  @Test("an agent in a Rarog terminal is no kept session: it has no tab of its own")
  func hostedAgentIsNotKept() {
    let term = "00000000000000a1"
    var state = willowWithTerminal(term)
    state.sessions["cx"] = Sample.session(id: "cx", title: "willow", label: nil, state: "waiting-input",
                                          extra: #""engine":"codex","termId":"\#(term)""#, createdAgo: 100)
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session("v-new")
    navigation.noteVisit(state)
    navigation.detail = .session("cx")
    navigation.noteVisit(state)
    let bar = TabBarTerminals(navigation.stripTabs(state), compact: false)
    #expect(bar.tabs.map(\.id) == ["v-new", "term.\(term)"], "the session before the agent's terminal stays")
  }
}
