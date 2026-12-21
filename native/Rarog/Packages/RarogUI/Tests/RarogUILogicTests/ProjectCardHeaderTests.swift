import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The project card's header: the line of state dots a folded card draws from its aggregate, the count after the name,
// the header's reader value, and the inks of the dots and the header circles. Owner: list and projects.

private let willow = "/Users/demo/Projects/willow"
private let seen = #""seen":true"#

/// A thread of coordinator `C` that its coordinator merged.
private let mergedThread = #""seen":true,"coordination":{"role":"thread","name":"Fix login","coordinatorId":"C","merge":{"state":"merged","commits":3,"files":6,"since":"\#(Sample.iso(600))"}}"#

/// willow: one failed, two waiting, one read and idle, one merged thread.
private func sessions() -> [SessionSummary] {
  [
    Sample.session(id: "a", state: "waiting-permission", createdAgo: 900),
    Sample.session(id: "b", state: "error", extra: seen, createdAgo: 800),
    Sample.session(id: "c", state: "waiting-input", extra: seen, createdAgo: 700),
    Sample.session(id: "d", state: "waiting-permission", createdAgo: 600),
    Sample.session(id: "e", state: "waiting-input", extra: mergedThread, createdAgo: 500),
  ]
}

private func header(
  collapsed: Bool, shown: Int = 0, pinned: Bool = false, agents: Int = 5, branch: String? = "main"
) -> ProjectTreeHeaderModel {
  let row = ProjectRowModel(
    cwd: willow, name: "willow", agents: agents, tone: .waiting, branch: branch, ahead: nil, behind: nil, path: nil,
    open: false, jumpTarget: false)
  return ProjectTreeHeaderModel(
    row: row, collapsed: collapsed, shown: shown, pinned: pinned, aggregate: ProjectCardAggregate(sessions()))
}

@Suite("project card header: the folded line of dots, the count, the reader value")
struct ProjectCardHeaderTests {
  @Test("folded line from the aggregate: most urgent first, failed and waiting hot, merged a hollow ring, words")
  func dotsFromAggregate() {
    let dots = header(collapsed: true).dots
    #expect(dots.map(\.group) == [.failed, .waiting, .quiet, .merged])
    #expect(dots.map(\.count) == [1, 2, 1, 1])
    #expect(dots.map(\.hot) == [true, true, false, false])
    #expect(dots.map(\.hollow) == [false, false, false, true], "merged threads: the empty circle")
    #expect(dots.map(\.text) == [
      "1\u{00A0}nieudany", "2\u{00A0}czekają", "1\u{00A0}bezczynny", "1\u{00A0}scalony",
    ])
    // The line is the aggregate's: the fold changes whether it shows, not what it says.
    #expect(header(collapsed: false).dots == dots)
    #expect(ProjectCardAggregate([]).dots.isEmpty)
  }

  @Test("the count after the name has no bracket, and stands only with agents")
  func countWithoutBracket() {
    #expect(header(collapsed: false, agents: 10).row.agentsBadge == "10")
    #expect(header(collapsed: false, agents: 1).row.agentsBadge == "1")
    #expect(header(collapsed: false, agents: 0).row.agentsBadge == nil)
  }

  /// Catches a card without a branch drawing an empty second line (the name then sits above the chevron's middle),
  /// or a placeholder standing beside a real branch.
  @Test("a card without a branch says “no repository” in the branch's place, a card with one does not")
  func placeholderWithoutBranch() {
    for collapsed in [false, true] {
      #expect(header(collapsed: collapsed, branch: nil).branchPlaceholder == UICopy.cardNoRepository)
      #expect(header(collapsed: collapsed, agents: 0, branch: nil).branchPlaceholder == UICopy.cardNoRepository)
      #expect(header(collapsed: collapsed).branchPlaceholder == nil)
    }
    #expect(!UICopy.cardNoRepository.isEmpty)
  }

  /// Catches "no repository" under a project whose sessions all run in its linked worktrees: they know their branch,
  /// only the main checkout's own branch is unknown.
  @Test("a project with sessions only in its worktrees says the branch is unknown, not that there is no repository")
  func placeholderForWorktreesOnly() throws {
    var state = Sample.state(
      session: Sample.session(id: "wt", title: "atlas", extra: #""branch":"fix""#, worktree: "fix"))
    let row = try #require(state.projectRows(openCwd: nil, jumpCwd: nil).first)
    #expect(row.branch == nil && row.branchElsewhere)
    let header = ProjectTreeHeaderModel(row: row, collapsed: false, shown: 1)
    #expect(header.branchPlaceholder == UICopy.cardBranchUnknown)
    state.sessions["wt"] = Sample.session(id: "wt", title: "atlas", worktree: "fix")
    #expect(state.projectRows(openCwd: nil, jumpCwd: nil).first?.branchElsewhere == false, "no branch anywhere")
    #expect(UICopy.cardBranchUnknown != UICopy.cardNoRepository)
  }

  @Test("reader value: a folded card names its groups after the fold state; an unfolded one stays “rozwinięty”")
  func spokenValue() {
    #expect(header(collapsed: true).spokenValue
            == "zwinięty, widać 0 z 5, 1\u{00A0}nieudany, 2\u{00A0}czekają, 1\u{00A0}bezczynny, 1\u{00A0}scalony")
    #expect(header(collapsed: true, shown: 1, pinned: true).spokenValue.hasPrefix("przypięty, zwinięty, widać 1 z 5, "))
    #expect(header(collapsed: false).spokenValue == "rozwinięty")
    #expect(header(collapsed: false, pinned: true).spokenValue == "przypięty, rozwinięty")
  }

  /// Every dot of the line on every ground the header stands on: the box beside a session, the iPhone list, the row
  /// plates on them, and the selection's plate in a project card, which a collapsed card's header takes while one of
  /// its terminals is on screen. A wrong ink choice (a state colour as text, `muted2` for a count) fails here.
  @Test("dots ≥ 3:1 (idle ≥ 2.5:1), counts ≥ 4.5:1, merged ring ≥ 3:1 on every header ground, both themes")
  func dotInks() {
    let cardPlates: [(String, PaletteTokens.Pair)] = [PaletteTokens.box, PaletteTokens.listPhone].flatMap { column in
      [false, true].map { active in
        ("card plate (active \(active))", PaletteTokens.treeCardPlate(active: active, on: column))
      }
    }
    let grounds: [(String, PaletteTokens.Pair)] = [
      ("box", PaletteTokens.box), ("phone list", PaletteTokens.listPhone),
      ("selected in the box", PaletteTokens.rowSelected(on: PaletteTokens.box)),
      ("selected on the phone", PaletteTokens.rowSelected(on: PaletteTokens.listPhone)),
    ] + cardPlates
    let all = ProjectCardDotGroup.allCases.map { ProjectCardDot(group: $0, count: 1) }
    for (name, ground) in grounds {
      for dot in all {
        let mark = contrast(dot.dotInk, on: ground)
        let floor = dot.group == .quiet ? 2.5 : 3
        #expect(mark.dark >= floor && mark.light >= floor, "\(dot.group) dot on the \(name): \(mark)")
        let count = contrast(dot.countInk, on: ground)
        #expect(count.dark >= 4.5 && count.light >= 4.5, "\(dot.group) count on the \(name): \(count)")
      }
    }
  }

  /// The header circles stand in the control fill of the list's ground; the note with content keeps its amber glyph
  /// there, and the open pop-up terminal's circle takes the selected fill with `text`.
  @Test("header circles: note glyphs ≥ 3:1 on the circle, `text` ≥ 4.5:1 on the open circle, both grounds")
  func circleInks() {
    let fills: [(String, rest: PaletteTokens.Pair, selected: PaletteTokens.Pair)] = [
      ("box", PaletteTokens.ctl(on: PaletteTokens.box), PaletteTokens.ctlOn(on: PaletteTokens.box)),
      ("column", PaletteTokens.ctlColumn, PaletteTokens.ctlOnColumn),
    ]
    for (name, rest, selected) in fills {
      let note = contrast(PaletteTokens.noteInk, on: rest)
      #expect(note.dark >= 3 && note.light >= 3, "amber note glyph on the \(name) circle: \(note)")
      let empty = contrast(PaletteTokens.muted2, on: rest)
      #expect(empty.dark >= 3 && empty.light >= 3, "grey glyph of an empty note on the \(name) circle: \(empty)")
      let open = contrast(PaletteTokens.text, on: selected)
      #expect(open.dark >= 4.5 && open.light >= 4.5, "glyph of the open circle on the \(name): \(open)")
    }
  }

  private func contrast(_ ink: PaletteTokens.Pair, on ground: PaletteTokens.Pair) -> (dark: Double, light: Double) {
    (
      TranscriptDim.contrast(TranscriptDim.RGB(hex: ink.dark), TranscriptDim.RGB(hex: ground.dark)),
      TranscriptDim.contrast(TranscriptDim.RGB(hex: ink.light), TranscriptDim.RGB(hex: ground.light))
    )
  }
}
