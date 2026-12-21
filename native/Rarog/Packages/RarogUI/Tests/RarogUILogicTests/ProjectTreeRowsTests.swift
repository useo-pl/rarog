import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Drzewo projektów na liście: wiersze (nagłówek i agent bez członu projektu) i tokeny nagłówka na tle kolumny.
// Właściciel: lista.

private let willow = "/Users/demo/Projects/willow"

/// willow: czekająca na zgodę i dwie ciche (jedna bez etykiety); Rarog pracuje.
@MainActor
private func state() -> AppState {
  var state = AppState(clientBuild: 1)
  let sessions = [
    Sample.session(id: "v-ask", title: "willow", label: "zapis", state: "waiting-permission", createdAgo: 9000),
    Sample.session(id: "v-done", title: "willow", label: "parser dat", state: "done", createdAgo: 6000),
    Sample.session(id: "abcdef12", title: "willow", label: nil, state: "waiting-input", extra: #""seen":true"#,
                   createdAgo: 3000),
    Sample.session(id: "p1", title: "rarog", label: "resync", state: "running", extra: #""branch":"main","ahead":2"#,
                   createdAgo: 600),
  ]
  for session in sessions { state.sessions[session.id] = session }
  state.sessionsLoaded = true
  return state
}

@MainActor
@Suite("drzewo projektów: wiersze listy")
struct ProjectTreeRowsTests {
  @Test("nagłówki jak karta PROJEKTY, agenci bez członu projektu; bez etykiety — `#abcd` jak zakładka")
  func rows() throws {
    let rows = state().projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: willow, jumpCwd: nil)
    #expect(rows.map(\.id) == [
      .project("/Users/demo/Projects/rarog"), .session("p1"),
      .project(willow), .session("v-ask"), .session("v-done"), .session("abcdef12"),
    ])
    guard case let .header(rarog) = rows[0], case let .header(notes) = rows[2] else {
      Issue.record("oczekiwane nagłówki")
      return
    }
    #expect(rarog.row.branch == "main" && rarog.row.ahead == 2 && rarog.row.tone == .working)
    #expect(notes.row.open && notes.row.agents == 3 && notes.row.tone == .waiting, "licznik w kolorze najpilniejszego")
    let titles = rows.compactMap { row -> String? in
      if case let .session(session) = row { return session.showsProject ? nil : session.treeTitle }
      return nil
    }
    #expect(titles == ["resync", "zapis", "parser dat", "#abcd"])
  }

  @Test("collapsed project: rows hidden, header carries the aggregate, „zwinięty, widać N z M”, chevron says its effect")
  func collapsedHeader() throws {
    var memory = CollapsedProjects()
    memory.set([willow], collapsed: true)
    let rows = state().projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil)
    #expect(!rows.contains { [.session("v-ask"), .session("v-done"), .session("abcdef12")].contains($0.id) })
    guard case let .header(notes)? = rows.first(where: { $0.id == .project(willow) }) else {
      Issue.record("nagłówek willow")
      return
    }
    #expect(notes.aggregate.groups == [
      ProjectCardDotCount(group: .waiting, count: 1), ProjectCardDotCount(group: .quiet, count: 2),
    ])
    #expect(notes.spokenValue == "zwinięty, widać 0 z 3, 1\u{00A0}czeka, 2\u{00A0}bezczynne", "the groups after the fold")
    #expect(notes.toggleLabel == "Rozwiń projekt willow")
    let open = state().projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    guard case let .header(expanded)? = open.first(where: { $0.id == .project(willow) }) else { return }
    #expect(expanded.spokenValue == "rozwinięty" && expanded.toggleLabel == "Zwiń projekt willow")
  }

  @Test("a pinned project's header: on top, pinned, and the reader hears it along with the collapse state")
  func pinnedHeader() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.setProjectPinned(willow, pinned: true)
    navigation.setProjectsCollapsed([willow], collapsed: true)
    let rows = navigation.treeRows(state(), openCwd: nil, jumpCwd: nil)
    #expect(rows.first?.id == .project(willow), "the pinned project stands first")
    let pinned = try #require(rows.header(willow))
    #expect(pinned.pinned)
    #expect(pinned.spokenValue.contains(UICopy.treePinnedValue))
    #expect(pinned.spokenValue.contains(UICopy.treeCollapsedValue(shown: 0, total: 3)), "still says the collapse")
    let other = try #require(rows.header("/Users/demo/Projects/rarog"))
    #expect(!other.pinned && !other.spokenValue.contains(UICopy.treePinnedValue))
  }

  @Test("projekt z samej historii CLI bez nagłówka na liście, a w pigułkach okna nowej sesji jest")
  func recentProjectOnlyInNewSession() throws {
    var state = state()
    let recent = Sample.decode(RecentProjectList.self, #"{"projects":[{"cwd":"/Users/demo/Projects/nowy","mtime":"\#(Sample.iso(30))"}]}"#)
    state.apply(.catalog(.recentProjectsLoaded(recent.projects, at: Sample.now)), now: Sample.now)
    var memory = CollapsedProjects()
    memory.set(["/Users/demo/Projects/nowy"], collapsed: true)
    let rows = state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil)
    #expect(rows.header("/Users/demo/Projects/nowy") == nil)
    #expect(rows.allSatisfy { row in
      if case let .header(header) = row { return header.row.agents > 0 }
      return true
    }, "każdy nagłówek ma agentów")
    let chips = RecentChips.update(shown: [], server: state.catalog.recent.map(\.cwd), excluding: nil)
    #expect(chips == ["/Users/demo/Projects/nowy"])
  }

  /// Stuknięcie w nagłówek nie przechodzi do sesji projektu, tylko go zwija albo rozwija.
  @Test("stuknięcie w nagłówek: projekt z agentami zwija i rozwija; projekt z samej historii CLI nagłówka nie ma")
  func headerTap() throws {
    var memory = CollapsedProjects()
    memory.set([willow], collapsed: true)
    var state = state()
    let recent = Sample.decode(RecentProjectList.self, #"{"projects":[{"cwd":"/Users/demo/Projects/nowy","mtime":"\#(Sample.iso(30))"}]}"#)
    state.apply(.catalog(.recentProjectsLoaded(recent.projects, at: Sample.now)), now: Sample.now)
    let rows = state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil)
    #expect(try #require(rows.header(willow)).tap == .toggle(collapse: false), "zwinięty — rozwija")
    #expect(try #require(rows.header("/Users/demo/Projects/rarog")).tap == .toggle(collapse: true), "rozwinięty — zwija")
    #expect(rows.header("/Users/demo/Projects/nowy") == nil, "K10: bez sesji nie ma nagłówka")
    #expect(rows.header("/Users/demo/Projects/brak") == nil)
  }

  @Test("pulsing dot: a fresh unread result only; not marked unread by hand, not received, not frozen")
  func freshResultRows() throws {
    var state = AppState(clientBuild: 1)
    let sessions = [
      Sample.session(id: "fresh", title: "willow", label: "a", state: "waiting-input", createdAgo: 9000),
      Sample.session(id: "marked", title: "willow", label: "b", state: "waiting-input",
                     extra: #""markedUnseen":true"#, createdAgo: 8000),
      Sample.session(id: "held", title: "willow", label: "c", state: "waiting-input", createdAgo: 7000),
      Sample.session(id: "read", title: "willow", label: "d", state: "waiting-input", extra: #""seen":true"#,
                     createdAgo: 6000),
      Sample.session(id: "stale", title: "willow", label: "e", state: "waiting-input", extra: #""stale":true"#,
                     createdAgo: 5000),
    ]
    for session in sessions { state.sessions[session.id] = session }
    state.sessionsLoaded = true
    _ = state.apply(.turnControl(.unreadMarked(sessionId: "held")), now: Sample.now)
    let rows = state.projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    let fresh = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (String, Bool)? in
      guard case let .session(model) = row else { return nil }
      return (model.id, model.freshResult)
    })
    #expect(fresh == ["fresh": true, "marked": false, "held": false, "read": false, "stale": false])
    #expect(state.sessionRows.first { $0.id == "fresh" }?.freshResult == true)
    // The session search shows the same fresh result as the list.
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.selectSession("fresh")
    let entry = navigation.searchEntries(state).first { $0.tab == .session("fresh") }
    let search = entry.flatMap { SessionSearchRows.row($0, current: true, state: state) }
    #expect(search?.session?.freshResult == true)
  }

  /// "10" after the name is text: ≥ 4.5:1 on the column, on the sidebar, on the pointer plate, on `surface2` and in
  /// the filter glass's shadow, and quieter than the name. Its text without a bracket: `ProjectCardHeaderTests`.
  @Test("agent count: ≥ 4.5:1 on every header background, dimmer than the name")
  func agentsBadge() {
    func ratio(_ ink: UInt32, _ background: UInt32) -> Double {
      TranscriptDim.contrast(TranscriptDim.RGB(hex: ink), TranscriptDim.RGB(hex: background))
    }
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for ground in [PaletteTokens.background, PaletteTokens.sidebar] {
        let column = ink(ground)
        let lit = PaletteTokens.over(ink(PaletteTokens.surface2), alpha: HoverTokens.agentRowAlpha, on: column)
        for background in [column, lit, ink(PaletteTokens.surface2)] {
          let count = ratio(ink(PaletteTokens.treeHeaderCount), background)
          #expect(count >= 4.5, "dark \(dark): bracket on #\(String(background, radix: 16)) \(count)")
          #expect(count < ratio(ink(PaletteTokens.treeHeaderName), background), "dark \(dark): dimmer than the name")
        }
      }
    }
    // The first header stands in the fringe of the floating filter glass's shadow: on the iPad the light sidebar
    // (#EDEDF2) dims to #E7E7EC at the top of the first header's count. Over the dark column the shadow only deepens
    // the ground, so the dark count gains contrast there.
    let shaded = ratio(PaletteTokens.treeHeaderCount.light, 0xE7E7EC)
    #expect(shaded >= 4.5, "light: bracket in the filter glass's shadow \(shaded)")
  }

  /// Project header source: no robot, digits or terminal count; the agent count after the name, the header circles
  /// the only controls.
  @Test("header: no robot, terminal glyph or counters; the agent count is the model's badge")
  func headerSource() throws {
    let list = try SessionListSourceTests.code("Views/List/ProjectTreeList.swift")
    let code = try SessionListSourceTests.code("Views/List/ProjectTreeHeaderRow.swift")
    for gone in ["robot", "apple.terminal", "TreeHeaderCount", "row.terminals", "StateGlyph", "row.tone"] {
      #expect(!code.contains(gone) && !list.contains(gone), "\(gone)")
    }
    // The count: the model's badge, dimmed, never squeezed out, silent for the screen reader.
    let label = try #require(code.range(of: "private struct ProjectTreeHeaderLabel").map { String(code[$0.lowerBound...]) })
    #expect(label.contains("if let badge = row.agentsBadge {") && label.contains("PaletteTokens.treeHeaderCount"))
    let squeezed = label.replacingOccurrences(of: " ", with: "")
    #expect(squeezed.contains(".layoutPriority(1)\n.accessibilityHidden(true)"))
    #expect(!label.contains("row.agents "), "the view draws the badge only, not its own count")
  }

  /// The header always has three circles, "+", terminal, "⋯", whatever the server offers: "+" is the context menu's
  /// quick start, the terminal circle stands also with the terminal off, and "⋯" opens a system menu with Recent
  /// Sessions before the Project Note, which puts no mark on the circle.
  @Test("header: \"+\", terminal and \"⋯\" always; the menu holds Recent Sessions, then the note with its state")
  func headerCirclesSource() throws {
    let list = try SessionListSourceTests.code("Views/List/ProjectTreeList.swift")
    let code = try SessionListSourceTests.code("Views/List/ProjectTreeHeaderRow.swift")
    let menu = try SessionListSourceTests.code("Views/List/TreeMoreMenu.swift")
    let plus = try SessionListSourceTests.code("Views/List/TreeNewSessionButton.swift")
    // Order of the circles, and no circle that depends on the server or the note.
    #expect(code.contains("case newSession, terminal, more"))
    #expect(code.contains("ForEach(TreeHeaderButton.allCases"), "a placeholder for every circle")
    #expect(!code.contains("if let openTerminal") && !code.contains("if let note {"), "no optional circle")
    // "+" starts in the header's project like the context menu's New Session; the terminal tap is unconditional.
    #expect(list.contains("navigation.createSession(in: header.row.cwd, store: store)"))
    #expect(list.contains("creating: navigation.creating") && plus.contains(".disabled(creating)"))
    #expect(list.contains("openTerminal: { navigation.togglePopup(.popup, in: header.row.cwd"))
    #expect(plus.contains(#".accessibilityIdentifier("tree.new.\(name)")"#))
    // "⋯": a header circle; Recent Sessions (of the header's project) before the note, whose subtitle is the model's.
    #expect(menu.contains(".menuStyle(.button)") && menu.contains(".buttonStyle(TreeHeaderCircleStyle("))
    #expect(menu.contains(#".accessibilityIdentifier("tree.more.\(name)")"#))
    #expect(list.contains("presenter.openRecent(cwd: header.row.cwd)"))
    let recent = try #require(menu.range(of: "UICopy.recentSessionsTitle"))
    let note = try #require(menu.range(of: "UICopy.noteProject"))
    #expect(recent.lowerBound < note.lowerBound)
    #expect(menu.contains("Text(note.spokenValue)"))
    #expect(!menu.contains("NoteGlyph") && !menu.contains(".unsaved"), "no note mark on the circle")
    // The session header has no Recent Sessions.
    let slot = try SessionListSourceTests.code("Views/SessionControl/HeaderSessionSlot.swift")
    #expect(!slot.contains("header.recent") && !slot.contains("openRecent"))
  }

  /// The header buttons (glyphs of any width; the header draws three 30 pt circles) stand at equal gaps, and their targets keep the touch
  /// height and the minimum width without overlapping: a wrong gap formula would let a target slide under its
  /// neighbour or cut its own glyph at some text size.
  @Test("header buttons: equal gaps, touching targets that cover their glyphs, last target inside the cell")
  func headerButtonGeometry() {
    #expect(SessionListMetrics.treeButtonHeight >= 44)
    #expect(SessionListMetrics.treeButtonReach <= SessionListMetrics.rowSideInset)
    let widths = Array(stride(from: CGFloat(8), through: 40, by: 4))
    var cases: [[CGFloat]] = widths.map { [$0] }
    for first in widths { for second in widths { cases.append([first, second]) } }
    for first in widths { for second in widths { for third in widths { cases.append([first, second, third]) } } }
    for glyphs in cases {
      let geometry = TreeHeaderButtonGeometry(glyphWidths: glyphs)
      let label = "glyphs \(glyphs)"
      #expect(geometry.gap >= ProjectCardHeaderMetrics.buttonGap, "\(label)")
      #expect(geometry.glyphTrailing.last == 0, "\(label)")
      #expect(geometry.targets.last?.maxX == SessionListMetrics.treeButtonReach, "\(label)")
      #expect(geometry.width == -(geometry.targets.first?.minX ?? 0), "\(label)")
      for index in glyphs.indices {
        let target = geometry.targets[index]
        let glyph = (min: geometry.glyphTrailing[index] - glyphs[index], max: geometry.glyphTrailing[index])
        #expect(target.width >= SessionListMetrics.treeButtonWidth - 0.001, "\(label)")
        #expect(target.minX <= glyph.min + 0.001 && glyph.max <= target.maxX + 0.001, "glyph inside, \(label)")
        if index > 0 {
          let air = glyph.min - geometry.glyphTrailing[index - 1]
          #expect(abs(air - geometry.gap) < 0.001, "equal gaps, \(label)")
          #expect(abs(geometry.targets[index - 1].maxX - target.minX) < 0.001, "targets touch, \(label)")
        }
      }
    }
    // A gap above the minimum only where the minimum width needs it: one less point would overlap two targets.
    for glyphs in cases where glyphs.count > 1 {
      let geometry = TreeHeaderButtonGeometry(glyphWidths: glyphs)
      guard geometry.gap > ProjectCardHeaderMetrics.buttonGap + 0.001 else { continue }
      let tighter = TreeHeaderButtonGeometry(
        glyphWidths: glyphs, minWidth: SessionListMetrics.treeButtonWidth, minGap: geometry.gap - 1)
      #expect(tighter.gap > geometry.gap - 1 + 0.001, "glyphs \(glyphs)")
    }
  }
}

/// Lista nie skacze, tylko rośnie w dół: ręczne zwinięcie albo rozwinięcie jednego projektu nie uruchamia kotwicy
/// przewinięcia, „Zwiń wszystkie” i „Rozwiń wszystkie” dalej ją uruchamiają.
@MainActor
@Suite("drzewo projektów: kotwica a ręczne zwinięcie projektu")
struct TreeAnchorSkipTests {
  private let rarog = "/Users/demo/Projects/rarog"

  @Test("jeden projekt — kotwica milczy; „wszystkie” — zaznaczony wiersz stoi")
  func gestures() {
    #expect(!TreeToggleGesture.project.holdsSelection)
    #expect(TreeToggleGesture.allProjects.holdsSelection)
  }

  @Test("zapowiedź pomija tylko zmianę na zapowiedziane wiersze i znika przy każdej zmianie")
  func skipIsOneShot() {
    let expanded: [ProjectTreeID] = [.project(rarog), .session("p1"), .project(willow), .session("v-ask")]
    let collapsed: [ProjectTreeID] = [.project(rarog), .project(willow), .session("v-ask")]
    var skip = TreeAnchorSkip()
    // `holds(after:)` zużywa zapowiedź, więc każdy wynik idzie najpierw do stałej (`#expect` nie woła mutacji).
    let unannounced = skip.holds(after: collapsed)
    #expect(unannounced, "bez zapowiedzi kotwica trzyma (zmiana bez gestu)")

    skip.expect(collapsed)
    let announced = skip.holds(after: collapsed)
    #expect(!announced, "zapowiedziana zmiana — kotwica milczy")
    #expect(skip.expected == nil, "zapowiedź zużyta")
    let next = skip.holds(after: expanded)
    #expect(next, "następna, niezwiązana zmiana — kotwica trzyma")

    skip.expect(collapsed)
    let other = skip.holds(after: [.project(willow), .session("v-ask")])
    #expect(other, "w tej samej chwili inna zmiana — trzyma")
    let afterMiss = skip.holds(after: collapsed)
    #expect(afterMiss, "nietrafiona zapowiedź też znika")

    skip.expect(collapsed)
    skip.expect(nil)
    let cleared = skip.holds(after: collapsed)
    #expect(cleared, "gest „wszystkie” kasuje zapowiedź")
  }

  /// Zwinięcie, po którym wszyscy agenci projektu zostają (trzymani), nie zmienia tożsamości wierszy — lista nie
  /// zgłosi zmiany, a zapowiedź równa obecnym wierszom zostaje do następnej zmiany. Ta jest zawsze inna, więc kotwica
  /// trzyma (zwykła flaga „pomiń następną” zjadłaby kotwicę przy niezwiązanej zmianie).
  @Test("zwinięcie bez zmiany wierszy nie zjada kotwicy przy następnej, niezwiązanej zmianie")
  func noOpToggleKeepsAnchor() {
    let rows: [ProjectTreeID] = [.project(rarog), .session("p1"), .project(willow), .session("v-ask")]
    var skip = TreeAnchorSkip()
    skip.expect(rows)
    let holds = skip.holds(after: [.project(rarog), .session("p1"), .project(willow)])
    #expect(holds, "niezwiązana zmiana — trzyma")
  }

  /// `ProjectTreeRows.toggle` liczy zapowiedź bez `openCwd` i `jumpCwd`, a lista — z nimi
  /// (`SessionListView.layoutList`): te dwa pola zmieniają tylko etykietę czytnika, nie tożsamości wierszy.
  @Test("tożsamości wierszy nie zależą od projektu otwartego obok ani od celu Cmd+L")
  func idsIgnoreOpenAndJump() {
    var memory = CollapsedProjects()
    memory.set([willow], collapsed: true)
    for collapsed in [CollapsedProjects(), memory] {
      let bare = state().projectTreeRows(collapsed: collapsed, openCwd: nil, jumpCwd: nil)
      let marked = state().projectTreeRows(
        collapsed: collapsed, openCwd: willow, jumpCwd: rarog)
      #expect(bare.map(\.id) == marked.map(\.id))
    }
  }
}

/// Row roles on the tree: the row's slice of its project's card, the gap above a header and the card's bottom padding.
/// The function looks at the order of headers and agents, so rows can be built from the same values.
@MainActor
@Suite("project tree: card slices and equal gaps between cards")
struct ProjectTreeLayoutTests {
  private typealias Layout = ProjectTreeRowLayout
  /// Above a header under another card, whatever that card ends with: the gap between the cards and the card above's
  /// bottom padding, which reaches into it.
  private let full = SessionListMetrics.projectGap + SessionListMetrics.cardBottomPadding
  /// A header without a branch line ends its card like any other: the same gap after it.
  private let plainGap = SessionListMetrics.projectGap + SessionListMetrics.cardBottomPadding

  /// Rows from the real tree: Rarog (branch `main`, 1 agent) above willow (no branch, 3 agents).
  private func parts() throws -> (meta: ProjectTreeRow, plain: ProjectTreeRow, agent: ProjectTreeRow) {
    let rows = state().projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    let headers = rows.compactMap { row -> ProjectTreeHeaderModel? in
      if case let .header(header) = row { return header }
      return nil
    }
    let agents = rows.filter { !$0.isHeader }
    let withMeta = headers.filter(\.row.hasMeta)
    let withoutMeta = headers.filter { !$0.row.hasMeta }
    let meta = try #require(withMeta.first)
    let plain = try #require(withoutMeta.first)
    let agent = try #require(agents.first)
    return (.header(meta), .header(plain), agent)
  }

  @Test("bottom padding: the card's last row and a folded card's header, no other row and no row outside a card")
  func bottomPadding() {
    let pad = SessionListMetrics.cardBottomPadding
    #expect(Layout(card: .bottom).bottomPadding == pad)
    #expect(Layout(card: .single).bottomPadding == pad)
    #expect(Layout(card: .top).bottomPadding == 0)
    #expect(Layout(card: .middle).bottomPadding == 0)
    #expect(Layout().bottomPadding == 0)
  }

  @Test("real tree: a project with 1 agent above a project with 3, each one card from its header to its last row")
  func realTree() {
    let rows = state().projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    #expect(rows.map(\.id) == [
      .project("/Users/demo/Projects/rarog"), .session("p1"),
      .project(willow), .session("v-ask"), .session("v-done"), .session("abcdef12"),
    ])
    #expect(Layout.layout(rows) == [
      Layout(card: .top),
      Layout(card: .bottom),
      Layout(card: .top, gapAbove: full),
      Layout(card: .middle),
      Layout(card: .middle),
      Layout(card: .bottom),
    ])
  }

  /// "for the active project (the one whose agent I'm in)": its card is the active one.
  @Test("active project: its header and agents are marked, the other project not; no project on screen — none")
  func activeProject() {
    let rows = state().projectTreeRows(
      collapsed: CollapsedProjects(), openCwd: nil, jumpCwd: nil)
    #expect(Layout.layout(rows, activeCwd: willow).map(\.active) == [false, false, true, true, true, true])
    #expect(Layout.layout(rows, activeCwd: "/Users/demo/Projects/rarog").map(\.active)
      == [true, true, false, false, false, false])
    #expect(Layout.layout(rows).allSatisfy { !$0.active })
  }

  /// A collapsed project that keeps its selected row on screen is still one card: the header on top, the kept row at
  /// its bottom.
  @Test("collapsed project with a kept row: header on top, the row at the card's bottom; breath unchanged")
  func collapsedWithVisibleAgent() {
    var memory = CollapsedProjects()
    memory.set([willow], collapsed: true)
    var state = state()
    state.apply(.list(.selected("v-ask")), now: Sample.now)
    let rows = state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil)
    #expect(rows.map(\.id) == [
      .project("/Users/demo/Projects/rarog"), .session("p1"), .project(willow), .session("v-ask"),
    ])
    #expect(Layout.layout(rows) == [
      Layout(card: .top),
      Layout(card: .bottom),
      Layout(card: .top, gapAbove: full),
      Layout(card: .bottom),
    ])
  }

  /// A collapsed card can keep two rows: a selected thread keeps its coordinator above it as context.
  @Test("collapsed card with two kept rows (coordinator and thread): top, middle, bottom; next card on its own")
  func collapsedWithSeveralAgents() throws {
    let (meta, _, agent) = try parts()
    guard case let .header(open) = meta else { return }
    let closed = ProjectTreeRow.header(ProjectTreeHeaderModel(row: open.row, collapsed: true, shown: 2))
    #expect(Layout.layout([closed, agent, agent, meta, agent]) == [
      Layout(card: .top),
      Layout(card: .middle),
      Layout(card: .bottom),
      Layout(card: .top, gapAbove: full),
      Layout(card: .bottom),
    ])
  }

  @Test("collapsed card without kept rows is a single slice; expanded again it is a top with rows under it")
  func collapseThenExpand() {
    var memory = CollapsedProjects()
    memory.set([willow], collapsed: true)
    let state = state()
    let collapsed = Layout.layout(
      state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil))
    memory.set([willow], collapsed: false)
    let expanded = Layout.layout(
      state.projectTreeRows(collapsed: memory, openCwd: nil, jumpCwd: nil))
    #expect(collapsed.map(\.card) == [.top, .bottom, .single])
    #expect(expanded.map(\.card) == [.top, .bottom, .top, .middle, .middle, .bottom])
    #expect(collapsed[2].gapAbove == expanded[2].gapAbove)
  }

  @Test("headers without agents: single cards, the same gap whatever the card above ends with — two headers, list end")
  func headersWithoutAgents() throws {
    let (meta, plain, agent) = try parts()
    #expect(Layout.layout([plain, plain, agent]) == [
      Layout(card: .single),
      Layout(card: .top, gapAbove: plainGap),
      Layout(card: .bottom),
    ])
    #expect(Layout.layout([meta, agent, agent, agent, plain, plain]) == [
      Layout(card: .top),
      Layout(card: .middle),
      Layout(card: .middle),
      Layout(card: .bottom),
      Layout(card: .single, gapAbove: full),
      Layout(card: .single, gapAbove: plainGap),
    ])
    #expect(Layout.layout([meta, meta, plain]) == [
      Layout(card: .single),
      Layout(card: .single, gapAbove: full),
      Layout(card: .single, gapAbove: full),
    ], "a header with a branch and no rows on screen (collapsed project) ends like an agent")
    #expect(Layout.layout([plain]) == [Layout(card: .single)], "the only row: no breath above it")
    #expect(Layout.layout([]).isEmpty)
  }

  /// The filter's sentence belongs to no card, and the card under it starts with its header.
  @Test("the empty filter's sentence has no card slice and no gap; the card under it starts a card")
  func emptyFilterHasNoCard() throws {
    let (meta, _, agent) = try parts()
    #expect(Layout.layout([.emptyFilter(.needsYou), meta, agent]) == [
      Layout(card: nil),
      // No card above reaches into the gap.
      Layout(card: .top, gapAbove: SessionListMetrics.projectGap),
      Layout(card: .bottom),
    ])
  }

  /// The scroll anchor holds the selected row only while the rows above it keep their height: collapsing turns an
  /// agent above a header into a header with a branch, and the breath must stay the same.
  @Test("collapsing does not change the breath of the headers that stay (projects with a branch)")
  func collapseKeepsGaps() throws {
    let (meta, _, agent) = try parts()
    let expanded = Layout.layout([meta, agent, agent, meta, agent, meta])
    let collapsed = Layout.layout([meta, meta, agent, meta])
    #expect(expanded[3].gapAbove == collapsed[1].gapAbove && expanded[5].gapAbove == collapsed[3].gapAbove)
  }
}

@Suite("project tree: header and row tokens on the project cards")
struct ProjectTreeTokensTests {
  private typealias RGB = TranscriptDim.RGB

  private func ratio(_ ink: UInt32, _ background: UInt32) -> Double {
    TranscriptDim.contrast(RGB(hex: ink), RGB(hex: background))
  }

  private struct Grounds {
    let card: UInt32
    let hover: UInt32
    let headerHover: UInt32
    let plate: UInt32
  }

  /// What a header or a row stands on: the card and the active card over the box (iPad) and over the column (stack),
  /// with the pointer's plate and the selection's plate on each, in one theme.
  private func grounds(dark: Bool) -> [Grounds] {
    func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
    return [PaletteTokens.box, PaletteTokens.listPhone].flatMap { column in
      [false, true].map { active in
        Grounds(
          card: ink(PaletteTokens.treeCard(active: active, on: column)),
          hover: ink(PaletteTokens.treeCardHover(active: active, on: column)),
          headerHover: ink(PaletteTokens.treeCardHeaderHover(active: active, on: column)),
          plate: ink(PaletteTokens.treeCardPlate(active: active, on: column)))
      }
    }
  }

  @Test("header: name ≥ 7:1, meta ≥ 4.5:1, arrows AA, chevron ≥ 3:1 on the card and its pointer plate; rows AA")
  func contrast() {
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for ground in grounds(dark: dark) {
        for background in [ground.card, ground.headerHover] {
          #expect(ratio(ink(PaletteTokens.treeHeaderName), background) >= 7, "dark \(dark): name")
          #expect(ratio(ink(PaletteTokens.treeHeaderMeta), background) >= 4.5, "dark \(dark): meta")
          for arrow in [PaletteTokens.ahead, PaletteTokens.behind] {
            #expect(ratio(ink(arrow), background) >= 4.5, "dark \(dark): \(arrow)")
          }
          #expect(ratio(ink(PaletteTokens.treeChevron), background) >= 3, "dark \(dark): chevron")
        }
        // A row: its title in `text`, its secondary line in `muted` (not `muted2`), at rest, under the pointer and
        // selected.
        for background in [ground.card, ground.hover, ground.plate] {
          #expect(ratio(ink(PaletteTokens.text), background) >= 7, "dark \(dark): row title")
          #expect(ratio(ink(PaletteTokens.muted), background) >= 4.5, "dark \(dark): row secondary line")
        }
      }
    }
  }

  /// A collapsed card's header takes the selection's plate while one of its terminals is on screen. Folded, it shows
  /// the name, the count, the pin and the chevron; the line of state dots stands in the branch's place
  /// (`ProjectCardHeaderTests.dotInks`).
  @Test("header on the selection's plate: name ≥ 7:1, count ≥ 4.5:1 and dimmer than the name, chevron ≥ 3:1")
  func contrastOnPlate() {
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for ground in grounds(dark: dark) {
        let name = ratio(ink(PaletteTokens.treeHeaderName), ground.plate)
        let count = ratio(ink(PaletteTokens.treeHeaderCountOnPlate), ground.plate)
        #expect(name >= 7, "dark \(dark): name \(name)")
        #expect(count >= 4.5 && count < name, "dark \(dark): count \(count), name \(name)")
        #expect(ratio(ink(PaletteTokens.treeChevron), ground.plate) >= 3, "dark \(dark): chevron")
      }
    }
  }

  /// A row's status dot is a state graphic: every tone keeps 3:1 on the card, under the pointer and on the selection's
  /// plate, over both columns, active and not. The one named exception is the quiet dot in the dark theme on the two
  /// plates: it is the quiet row's ink, held to the idle ink's band (above 2.5:1, `PaletteContrastTests`), not to 3:1.
  @Test("status dots ≥ 3:1 on the card and both plates; exception: the dark quiet dot on the plates stays above 2.5:1")
  func statusDots() {
    let tones: [StatusTone] = [.working, .waiting, .failed, .unread, .quiet, .backgroundWait]
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for (index, ground) in grounds(dark: dark).enumerated() {
        for tone in tones {
          let dot = ink(PaletteTokens.tone(tone))
          let card = ratio(dot, ground.card)
          #expect(card >= 3, "dark \(dark) ground \(index): \(tone) on the card \(card)")
          for (name, plate) in [("pointer", ground.hover), ("selection", ground.plate)] {
            let value = ratio(dot, plate)
            if dark && tone == .quiet {
              #expect(value > 2.5, "dark ground \(index): quiet dot on the \(name) plate \(value), idle band")
            } else {
              #expect(value >= 3, "dark \(dark) ground \(index): \(tone) on the \(name) plate \(value)")
            }
          }
        }
      }
    }
  }

  /// The card reads as a card on its column, the pointer's plate never reads as the selection.
  @Test("card stands off its column; the pointer's plate is lighter than the card and weaker than the selection")
  func cardAndPlates() {
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for (column, ground) in zip([PaletteTokens.box, PaletteTokens.box, PaletteTokens.listPhone,
                                   PaletteTokens.listPhone], grounds(dark: dark)) {
        #expect(ratio(ground.card, ink(column)) >= 1.05, "dark \(dark): card on \(column)")
        let hover = ratio(ground.hover, ground.card)
        let plate = ratio(ground.plate, ground.card)
        #expect(hover > 1.01, "dark \(dark): pointer plate visible \(hover)")
        #expect(hover < plate, "dark \(dark): pointer \(hover) weaker than selection \(plate)")
      }
    }
  }

  /// The threads' dotted connectors take the guide's colour: decoration like `border`, so no 3:1 graphic threshold.
  /// The band guards both sides: brighter it would cut the list like a table rule, dimmer it would vanish.
  @Test("guide ink: 1.15–1.40:1 on the column in both themes, ≥ 1.10:1 on the `surface2` plate")
  func guideContrast() {
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      // The stacked list stands on `background`, beside the session on `sidebar` (iPad).
      for ground in [PaletteTokens.background, PaletteTokens.sidebar] {
        let column = ratio(ink(PaletteTokens.treeGuide), ink(ground))
        #expect(column >= 1.15 && column <= 1.40, "dark \(dark): column \(ground) \(column)")
      }
      let plate = ratio(ink(PaletteTokens.treeGuide), ink(PaletteTokens.surface2))
      #expect(plate >= 1.10, "dark \(dark): plate \(plate)")
    }
  }

  /// The active project's connectors stand out from the others and stay decoration.
  @Test("active guide brighter than the guide, below 3:1")
  func activeGuideContrast() {
    for dark in [true, false] {
      func ink(_ pair: PaletteTokens.Pair) -> UInt32 { dark ? pair.dark : pair.light }
      for ground in [PaletteTokens.background, PaletteTokens.sidebar] {
        let active = ratio(ink(PaletteTokens.treeGuideActive), ink(ground))
        #expect(active > ratio(ink(PaletteTokens.treeGuide), ink(ground)) + 0.5, "dark \(dark): \(active)")
        #expect(active < 3, "dark \(dark): a line, not a rule: \(active)")
      }
    }
  }
}
