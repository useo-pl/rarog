import CoreGraphics
import RarogCore
@testable import RarogUI
import Testing

// Pasek zakładek (bez drabiny pilności): ton zakładki →
// wygląd kwadracika, co stoi przed etykietą. Właściciel: projekty i zakładki.

@Suite("pasek zakładek: kwadracik w kolorze kropki listy sesji")
struct TabTokensTests {
  private static func tab(_ kind: ProjectTabModel.Kind, target: ProjectTabRef? = .session("s1")) -> ProjectTabModel {
    ProjectTabModel(id: "t", kind: kind, target: target, label: "t", tone: .quiet, current: false, spoken: "t")
  }

  @Test("znak stanu przed etykietą: bieżąca kryjąco, siostra w 70 %, „czeka na zadanie w tle” kryjąco także u siostry")
  func markAlpha() {
    for tone in [StatusTone.working, .unread, .waiting, .failed] {
      #expect(TabTokens.markAlpha(tone, current: true) == .opaque, "\(tone)")
      #expect(TabTokens.markAlpha(tone, current: false) == TabTokens.Alpha(dark: 0.7, light: 0.7), "\(tone)")
    }
    #expect(TabTokens.markAlpha(.backgroundWait, current: true) == .opaque)
    #expect(TabTokens.markAlpha(.backgroundWait, current: false) == .opaque)
  }

  @Test("kwadracik: cisza neutralnie jak kafelek, każdy inny stan w kolorze kropki listy")
  func squares() {
    #expect(TabTokens.square(.quiet) == TabTokens.SquareLook(color: TabTokens.neutralInk, alpha: TabTokens.keyNeutralAlpha))
    for tone in [StatusTone.working, .unread, .waiting, .failed, .backgroundWait] {
      #expect(TabTokens.square(tone) == TabTokens.SquareLook(color: PaletteTokens.tone(tone), alpha: .opaque), "\(tone)")
    }
  }

  @Test("before the label: a session has the square, a terminal only its glyph, the invitation nothing; no digit")
  func marks() {
    #expect(Self.tab(.session).mark == .square)
    #expect(Self.tab(.terminal, target: .terminal("term1")).mark == .none, "the glyph and the name")
    // A terminal whose id is not known yet (the current tab without a target) has no square either.
    #expect(Self.tab(.terminal, target: nil).mark == .none)
    for enabled in [true, false] {
      #expect(Self.tab(.invite(enabled: enabled), target: nil).mark == .none, "zaproszenie \(enabled)")
    }
  }

  private static func row(
    _ id: String, _ kind: ProjectTabModel.Kind, current: Bool = false, kept: Bool = false
  ) -> ProjectTabModel {
    var tab = ProjectTabModel(id: id, kind: kind, target: nil, label: id, tone: .quiet, current: current, spoken: id)
    tab.kept = kept
    return tab
  }

  @Test("a phone's row scrolls at any width, beside the list too; an iPad's only at a compact width")
  func scrollingRow() {
    #expect(TabBarTerminals.scrolls(compactWidth: true, phone: true))
    #expect(TabBarTerminals.scrolls(compactWidth: false, phone: true), "an unfolded foldable, a phone in landscape")
    #expect(TabBarTerminals.scrolls(compactWidth: true, phone: false), "a narrow iPad window")
    #expect(!TabBarTerminals.scrolls(compactWidth: false, phone: false), "an iPad at a regular width folds")
  }

  @Test("only the current session is a tab: its siblings go behind the chip in the bar's order; one session, no chip")
  func siblingsFold() {
    let sessions = (1...5).map { Self.row("s\($0)", .session, current: $0 == 3) }
    let five = TabBarTerminals(sessions, compact: false)
    #expect(five.tabs.map(\.id) == ["s3"], "the current session alone on the bar")
    #expect(five.siblings.map(\.id) == ["s1", "s2", "s4", "s5"], "four siblings behind the chip, oldest first")
    #expect(TabSiblingsChip(five.siblings)?.count == 4, "the chip says +4")

    let one = TabBarTerminals([Self.row("s1", .session, current: true)], compact: false)
    #expect(one.siblings.isEmpty && TabSiblingsChip(one.siblings) == nil, "one session: no chip")
    #expect(!one.separator, "no terminals: no separator")
  }

  @Test("a current terminal: the kept session stays a tab, the others behind the chip; none kept, all behind it")
  func terminalCurrent() {
    let all = [
      Self.row("s1", .session), Self.row("s2", .session),
      Self.row("term.a", .terminal, current: true), Self.row("term.b", .terminal),
    ]
    let pad = TabBarTerminals(all, compact: false)
    #expect(pad.tabs.map(\.id) == ["term.a", "term.b"], "no session kept: no session tab")
    #expect(pad.siblings.map(\.id) == ["s1", "s2"])
    #expect(pad.folded.isEmpty && pad.separator, "the separator between the chip and the terminals")

    var kept = all
    kept[1] = Self.row("s2", .session, kept: true)
    let keptPad = TabBarTerminals(kept, compact: false)
    #expect(keptPad.tabs.map(\.id) == ["s2", "term.a", "term.b"], "the kept session before the terminals")
    #expect(keptPad.siblings.map(\.id) == ["s1"] && keptPad.separator, "the chip without the kept session")
    let keptPhone = TabBarTerminals(kept, compact: true)
    #expect(keptPhone.tabs.map(\.id) == ["s2", "term.a", "term.b"] && keptPhone.folded.isEmpty)
  }

  @Test("phone: the row scrolls, so every terminal stays a tab and nothing folds into the terminals chip")
  func phoneKeepsEveryTerminal() {
    let session = Self.row("s1", .session, current: true)
    let sibling = Self.row("s2", .session)
    let first = Self.row("term.a", .terminal)
    let second = Self.row("term.b", .terminal)
    let all = [session, sibling, first, second]

    let phone = TabBarTerminals(all, compact: true)
    #expect(phone.tabs == [session, first, second], "the current session, then every terminal in the bar's order")
    #expect(phone.siblings == [sibling])
    #expect(phone.folded.isEmpty, "no terminals chip on a compact width")
    #expect(phone.separator, "the separator before the terminals")

    let pad = TabBarTerminals(all, compact: false)
    #expect(pad.tabs == [session, first, second] && pad.folded.isEmpty, "no terminal folds on a regular width")
    #expect(pad.separator)

    // A current terminal: every terminal still stands as a tab, the sessions behind the siblings chip.
    let picked = [Self.row("s1", .session), sibling, Self.row("term.a", .terminal, current: true), second]
    let onTerminal = TabBarTerminals(picked, compact: true)
    #expect(onTerminal.tabs.map(\.id) == ["term.a", "term.b"] && onTerminal.folded.isEmpty)
    #expect(onTerminal.siblings.map(\.id) == ["s1", "s2"] && onTerminal.separator)

    // No terminal yet: the invitation is a tab, no terminals' chip.
    let invite = TabBarTerminals([session, Self.row("terminal-invite", .invite(enabled: true))], compact: true)
    #expect(invite.folded.isEmpty && invite.tabs.map(\.id) == ["s1", "terminal-invite"] && invite.separator)
    // A project without a session (only "+" and the terminals): no separator before the first item.
    let alone = TabBarTerminals([first, second], compact: true)
    #expect(alone.tabs == [first, second] && alone.folded.isEmpty && !alone.separator)
    #expect(!TabBarTerminals([first], compact: false).separator)
  }

  /// Every item at its 44 pt target: the current tab with its 36 pt "×" room, the note and "+", 8 pt gaps and a 4 pt
  /// inset on each side.
  private static let targets = TabBarMinimums(
    tab: 44, currentTab: 80, siblingsChip: 44, trailing: 88, separator: 1, spacing: 8, insets: 8)

  @Test("a regular width folds the terminals when the bar is narrower than the row's minimums; never the current one")
  func narrowColumnFoldsTerminals() {
    let session = Self.row("s1", .session, current: true)
    let terminals = (1...4).map { Self.row("term.\($0)", .terminal) }
    let all = [session, Self.row("s2", .session)] + terminals
    // Inset, current tab, chip, line, four terminals, note and "+", and a gap before each item after the first and
    // before the spacer.
    let floor = Self.targets.width(of: TabBarTerminals(all, compact: false))
    #expect(floor == 461, "the row's minimum: \(floor)")

    let column = TabBarTerminals(all, compact: false, width: 440, minimums: Self.targets)
    #expect(column.tabs == [session], "a 440 pt column: the session keeps the row")
    #expect(column.folded == terminals && column.separator, "the four terminals behind their chip, in the bar's order")
    #expect(TabBarTerminals(all, compact: false, width: 460, minimums: Self.targets).folded == terminals, "1 pt short")
    let fits = TabBarTerminals(all, compact: false, width: 461, minimums: Self.targets)
    #expect(fits.folded.isEmpty && fits.tabs == [session] + terminals, "the row fits exactly: nothing folds")
    let wide = TabBarTerminals(all, compact: false, width: 1000, minimums: Self.targets)
    #expect(wide.folded.isEmpty && wide.tabs == [session] + terminals, "a wide column folds nothing")
    #expect(TabBarTerminals(all, compact: false, width: 0, minimums: Self.targets).folded.isEmpty, "not measured yet")
    let phone = TabBarTerminals(all, compact: true, width: 300, minimums: Self.targets)
    #expect(phone.folded.isEmpty && phone.tabs == [session] + terminals, "a compact width scrolls, whatever the width")

    // A current terminal keeps its tab with its "×" however narrow the bar; the others fold behind the chip.
    let onTerminal = [Self.row("s1", .session), Self.row("term.1", .terminal, current: true)] + terminals.dropFirst()
    let narrow = TabBarTerminals(onTerminal, compact: false, width: 300, minimums: Self.targets)
    #expect(narrow.tabs.map(\.id) == ["term.1"] && narrow.tabs.allSatisfy(\.current))
    #expect(narrow.folded.map(\.id) == ["term.2", "term.3", "term.4"])
    // The invitation is no terminal yet: it never folds.
    let invite = [session, Self.row("terminal-invite", .invite(enabled: true))]
    #expect(TabBarTerminals(invite, compact: false, width: 100, minimums: Self.targets).tabs.map(\.id)
      == ["s1", "terminal-invite"])
  }

  /// On a terminal the kept session's tab stands beside the current terminal while the folded row fits; when even the
  /// folded row (kept tab, chip, line, current terminal, terminals chip, note and "+") runs past the column, the kept
  /// session goes back behind the siblings chip, so nothing runs out of the bar.
  @Test("a kept session gives up its tab when even the folded row does not fit the column")
  func keptSessionGivesWayInANarrowColumn() {
    let tabs = [
      Self.row("s1", .session), Self.row("s2", .session, kept: true),
      Self.row("term.1", .terminal, current: true), Self.row("term.2", .terminal), Self.row("term.3", .terminal),
    ]
    // Inset, kept tab, current terminal, terminals chip, siblings chip, line, note and "+", and six gaps.
    let fits = TabBarTerminals(tabs, compact: false, width: 357, minimums: Self.targets)
    #expect(fits.tabs.map(\.id) == ["s2", "term.1"] && fits.siblings.map(\.id) == ["s1"], "357 pt: the kept tab stands")
    #expect(fits.folded.map(\.id) == ["term.2", "term.3"], "357 pt: the other terminals behind their chip")
    let narrow = TabBarTerminals(tabs, compact: false, width: 342, minimums: Self.targets)
    #expect(narrow.tabs.map(\.id) == ["term.1"], "342 pt: only the current terminal stays a tab")
    #expect(narrow.siblings.map(\.id) == ["s1", "s2"] && narrow.folded.map(\.id) == ["term.2", "term.3"])
    #expect(Self.targets.width(of: narrow) <= 342, "the row without the kept tab fits the column")
    let phone = TabBarTerminals(tabs, compact: true, width: 342, minimums: Self.targets)
    #expect(phone.tabs.map(\.id) == ["s2", "term.1", "term.2", "term.3"], "a compact bar scrolls: the kept tab stays")
  }

  /// The current tab's label shrinks to the parts that do not shrink: the state square and, under "Differentiate
  /// Without Color", the state mark, both growing with the text size. Below the 44 pt target they change nothing; past
  /// it the row's minimum grows by the overshoot, so a column that fitted the row folds the terminals.
  @Test("the current tab's label floor past its target raises the row's minimum, so a column that fitted now folds")
  func currentLabelFloorMovesTheFold() {
    let target = Self.targets.tab
    let close = Self.targets.currentTab - target
    let plain = TabBarMinimums.currentTab(label: target - 10, target: target, close: close)
    let marked = TabBarMinimums.currentTab(label: target + 18, target: target, close: close)
    #expect(plain == Self.targets.currentTab, "a label under its target: the target and the room of the \"×\"")
    #expect(marked == Self.targets.currentTab + 18, "a label past its target: the overshoot counts")

    func minimums(currentTab: CGFloat) -> TabBarMinimums {
      TabBarMinimums(
        tab: target, currentTab: currentTab, siblingsChip: Self.targets.siblingsChip, trailing: Self.targets.trailing,
        separator: Self.targets.separator, spacing: Self.targets.spacing, insets: Self.targets.insets)
    }
    let terminals = (1...4).map { Self.row("term.\($0)", .terminal) }
    let all = [Self.row("s1", .session, current: true), Self.row("s2", .session)] + terminals
    let floor = minimums(currentTab: plain).width(of: TabBarTerminals(all, compact: false))
    #expect(minimums(currentTab: marked).width(of: TabBarTerminals(all, compact: false)) == floor + 18)
    #expect(TabBarTerminals(all, compact: false, width: floor, minimums: minimums(currentTab: plain)).folded.isEmpty)
    let folds = TabBarTerminals(all, compact: false, width: floor, minimums: minimums(currentTab: marked))
    #expect(folds.folded == terminals, "the column that fitted the row without the mark folds with it")
    let wider = TabBarTerminals(all, compact: false, width: floor + 18, minimums: minimums(currentTab: marked))
    #expect(wider.folded.isEmpty, "the overshoot wider: nothing folds")
  }

  @Test("the chip's dots: the siblings' states, most urgent first, at most three; the bar's order breaks a tie")
  func chipDots() {
    func session(_ id: String, _ tone: StatusTone) -> ProjectTabModel {
      ProjectTabModel(id: id, kind: .session, target: .session(id), label: id, tone: tone, current: false, spoken: id)
    }
    let chip = TabSiblingsChip([
      session("a", .quiet), session("b", .working), session("c", .waiting), session("d", .quiet), session("e", .failed),
    ])
    #expect(chip?.count == 5)
    #expect(chip?.dots == [.failed, .waiting, .working], "the three most urgent")
    #expect(TabSiblingsChip([session("a", .quiet), session("b", .unread)])?.dots == [.unread, .quiet])
    #expect(TabSiblingsChip([]) == nil)
  }

  @Test("the chip: the control fill with `text2` at rest; open, the selected fill with `text` and the lit rim")
  func chipLook() {
    let rest = TabTokens.chip(open: false)
    #expect(rest.fill == PaletteTokens.ctlColumn && rest.ink == PaletteTokens.text2 && !rest.rim)
    let open = TabTokens.chip(open: true)
    #expect(open.fill == PaletteTokens.ctlOnColumn && open.ink == PaletteTokens.text && open.rim)
    // Both themes: the label on the chip keeps its contrast at rest and open.
    for (look, floor) in [(rest, 4.5), (open, 7.0)] {
      let rgb = TranscriptDim.RGB.init(hex:)
      #expect(TranscriptDim.contrast(rgb(look.ink.dark), rgb(look.fill.dark)) >= floor, "dark \(look)")
      #expect(TranscriptDim.contrast(rgb(look.ink.light), rgb(look.fill.light)) >= floor, "light \(look)")
    }
  }
}
