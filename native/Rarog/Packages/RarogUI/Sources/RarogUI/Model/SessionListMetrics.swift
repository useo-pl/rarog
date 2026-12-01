import CoreGraphics

/// Odstępy kolumny listy sesji. Czyste liczby, testowane na macOS (`SessionListMetricsTests`); widok
/// w `Views/List/SessionListView`. Właściciel: kontener listy.
enum SessionListMetrics {
  /// Wcięcie wiersza agenta u góry i u dołu. Cel dotyku i tak ≥ 44 pt.
  static let rowVerticalInset: CGFloat = 5.5
  /// Wcięcie wiersza z boku: z prawej treść wiersza kończy się tyle przed końcem komórki; w drzewie z lewej liczy się
  /// od niego wcięcie agenta (`ProjectTreeRows.agentIndent`).
  static let rowSideInset: CGFloat = 8
  /// Margines listy od lewej krawędzi kolumny: tu zaczyna się komórka i jej treść (cel strzałki, nazwa). 4 pt:
  /// treść stoi blisko lewej krawędzi podświetlenia, a samo podświetlenie ma własną krawędź (`plateEdge`).
  static let listLeadingMargin: CGFloat = 4
  /// Plama wiersza (wskaźnik, fokus; nagłówek projektu, szkielet, pusta lista) od lewej krawędzi kolumny — jak przed
  /// zmniejszeniem marginesu listy. Plama agenta w drzewie stoi dalej, za prowadnicą
  /// (`ProjectTreeRows.agentPlateInset`).
  static let plateEdge: CGFloat = 8
  /// To samo od krawędzi komórki: `plateEdge − listLeadingMargin` = 4 pt.
  static let rowPlateInset: CGFloat = plateEdge - listLeadingMargin
  /// Margines listy od prawej krawędzi kolumny (koniec plamy, liczniki) — bez zmian.
  static let listTrailingMargin: CGFloat = 8

  /// Nagłówek projektu w drzewie: najniższa wysokość (cel dotyku) i odstęp tekstu od góry — 44 pt.
  static let projectRowMinHeight: CGFloat = 44
  static let projectRowPadding: CGFloat = 6
  /// The agent row's content padding inside its top and bottom insets (`SessionRow`).
  static let agentRowPadding: CGFloat = 1.5
  /// From an agent's text to the edge of its cell: the inset and the row padding (5.5 + 1.5 pt), the row's 7 pt top
  /// and bottom padding.
  static let agentEdge: CGFloat = rowVerticalInset + agentRowPadding

  // The tree's gaps set projects apart. The rule: the gap from the baseline of the last line of the block above to
  // the top of the lowercase letters of the first line below is equal in the pairs (a) header → first agent and
  // agent ↔ agent and (b) last agent → next header and header without agents → next header (~32.5 pt before a header
  // with a branch: 22.5 pt without the breath + 10 pt). A row's height depends only on the row itself and on whether
  // the row above is a header without a branch line, so collapsing a project does not change the height of the rows
  // that stay and the scroll anchor holds the selected row (`ProjectTreeListTests`). The constants do not grow with
  // the text size.

  /// Pod tekstem nagłówka tyle co pod tekstem agenta. Linia gałęzi nagłówka i linia stanu
  /// agenta to ten sam krój (`caption` mono), więc (a) nagłówek → pierwszy agent = agent ↔ agent, a zwinięty nagłówek z gałęzią kończy się jak agent (b).
  static let projectRowBottomPadding: CGFloat = agentEdge
  /// Oddech między projektami: nad nagłówkiem, który nie stoi pierwszy na liście, po agencie i po nagłówku z gałęzią.
  /// Nigdy między agentami. Plama i fokus nagłówka zaczynają się pod nim.
  static let projectGap: CGFloat = 10
  /// (b) How much lower a header without a branch line (a project without git) ends than an agent or a header with a
  /// branch. The 44 pt chevron target holds the name (an 18 pt line of 15 pt text) in its middle, so (44 − 18) / 2 =
  /// 13 pt stay under the line, against `agentEdge` = 7 pt under an agent's state line: 6 pt plus ~0.5 pt for the
  /// different descenders of 15 and 12 pt text. The breath after such a header is that much smaller (10 − 6.5 =
  /// 3.5 pt).
  static let emptyHeaderBottomExtra: CGFloat = 6.5

  // Buttons at the end of a project header's first line: the pop-up terminal, the Recent Sessions clock and the note
  // glyph, placed by `TreeHeaderButtonGeometry`.

  /// Height of a project header button's target: the full 44 pt touch height.
  static let treeButtonHeight: CGFloat = 44
  /// Narrowest target of a project header button. Narrower than 44 pt so the three glyphs stand close together; the
  /// height stays 44 pt.
  static let treeButtonWidth: CGFloat = 36
  /// Smallest air between two header glyphs; the gap grows only where `treeButtonWidth` needs more room.
  static let treeButtonGap: CGFloat = 16
  /// How far the last button's target reaches past its glyph: the cell's trailing inset, outside of which a tap does
  /// not reach the button.
  static let treeButtonReach: CGFloat = rowSideInset

  /// The circles that always stand in the list bar after "AGENTS (N)", without the bar's glass capsule: the search
  /// magnifier, New Session and Settings (`NewSessionListButton`). The waveform of the voice conversation across
  /// sessions is one more where that mode is offered.
  static let headerButtons = 3
  /// Room in the list bar right of "AGENTS (N)" besides the button targets: the gap before the first button and the
  /// bar's margin, with spare so the header never reaches under a button.
  static let headerTrailingMargin: CGFloat = 38
  /// The visible gap between two circles of the list bar. The targets touch: each reaches half the gap past its
  /// circle on either side, so a tap between two circles still lands on one of them.
  static let headerCircleGap: CGFloat = 6
  /// The circles' size where the full-size ones would leave the title too little room (four circles in a 320 pt
  /// iPad column at the default text size); the target stays 44 pt wide with the gap.
  static let headerCircleCompact: CGFloat = 40
  /// Where "AGENTS (N)" starts: the bar's leading inset from the column's edge.
  static let headerTitleInset: CGFloat = 16
  /// Where the bar ends its trailing item before the group's shift: this far before the column's edge. Measured on an
  /// iPad with iOS 27 (a 320 pt column: the targets ended at 310 pt).
  static let headerBarTrailingInset: CGFloat = 10
  /// The same on a phone, where the bar spans the screen and keeps a wider margin. Measured on an iPhone 17 Pro with
  /// iOS 27 (402 pt wide: unshifted, the targets ended at 386 pt).
  static let headerBarTrailingInsetPhone: CGFloat = 16
  /// The gear circle's distance from the edge of the list box (the column's edge where no box stands) while the
  /// title fits with it.
  static let headerGearMargin: CGFloat = 12
  /// The gear circle's centre stands at least this far from that edge: a full-size circle 1.5 pt from it, a compact
  /// one 3.5 pt. Where the title needs the room, the gear moves towards this first; the circles shrink only after.
  static let headerGearCentreMin: CGFloat = 23.5
  /// The least air the title keeps before the first button's target, so the title never runs up to a circle. More
  /// than the 13 pt that four full-size circles leave "AGENTS (15)" at the default text size in a 320 pt column, so
  /// there they shrink; as much as the title's own inset from the column's edge.
  static let headerTitleSlack: CGFloat = 16

  /// The list bar's circles and the gear's margin for a column, the title's measured width and the buttons.
  struct HeaderBar: Equatable {
    /// The circles' diameter: full size (`ControlMetrics.Icon.large`) or `headerCircleCompact`.
    let circle: CGFloat
    /// The gear circle's distance from the edge of the list box.
    let gearMargin: CGFloat
    /// The number of buttons: the three that always stand and the voice conversation's.
    let buttons: Int

    /// The group's shift towards the trailing edge, targets included (`NewSessionListButton`): from where the bar
    /// ends its trailing item, `barInset` before the column's edge (`headerBarTrailingInset` or
    /// `headerBarTrailingInsetPhone`), to where the gear's target ends, half the gap past its circle.
    func shift(barInset: CGFloat) -> CGFloat { barInset + headerCircleGap / 2 - gearMargin }

    /// Where the first button's target starts, from the column's leading edge.
    func firstTarget(columnWidth: CGFloat) -> CGFloat {
      columnWidth - gearMargin + headerCircleGap / 2 - CGFloat(buttons) * headerButtonWidth(circle: circle)
    }
  }

  /// The circles and the gear's margin that keep the title `headerTitleSlack` before the first target. The margin
  /// gives way first, from `headerGearMargin` down to the least `headerGearCentreMin` allows; then the circles shrink
  /// to the compact size, which takes the largest margin that fits again. Where even that does not fit, compact
  /// circles at the least margin: the title runs up to the buttons (four buttons in a 320 pt column at the largest
  /// standard text size overlap it by ~14 pt). Column unmeasured (0): full size at the full margin.
  static func headerBar(columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat) -> HeaderBar {
    let buttons = headerButtons + (voiceButton ? 1 : 0)
    let full = ControlMetrics.Icon.large
    guard columnWidth > 0 else { return HeaderBar(circle: full, gearMargin: headerGearMargin, buttons: buttons) }
    let titleEnd = headerTitleInset + titleWidth + headerTitleSlack
    for circle in [full, headerCircleCompact] {
      let least = headerGearCentreMin - circle / 2
      // The largest margin whose first target still starts at the title's end with the slack.
      let fitting = HeaderBar(circle: circle, gearMargin: 0, buttons: buttons).firstTarget(columnWidth: columnWidth)
        - titleEnd
      if fitting >= least {
        return HeaderBar(circle: circle, gearMargin: min(headerGearMargin, fitting), buttons: buttons)
      }
    }
    return HeaderBar(
      circle: headerCircleCompact, gearMargin: headerGearCentreMin - headerCircleCompact / 2, buttons: buttons)
  }

  /// The diameter of the list bar's circles (`headerBar(columnWidth:voiceButton:titleWidth:)`).
  static func headerCircle(columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat) -> CGFloat {
    headerBar(columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth).circle
  }

  /// The width of one list bar button's target: its circle and the gap to the next circle.
  static func headerButtonWidth(circle: CGFloat) -> CGFloat { circle + headerCircleGap }

  /// Najmniejsza szerokość nagłówka listy (`.principal`). Bez systemowego uchwytu w pasku jedyny przycisk
  /// stoi po prawej, a pasek centruje element, który mieści się symetrycznie: nagłówek odjeżdżałby od lewej krawędzi.
  /// Minimum większe niż miejsce symetryczne trzyma go przy lewej. Kolumna niezmierzona (0) — bez minimum.
  /// The minimum leaves room for every button target in the bar with its spacing: a minimum wider than the room
  /// before the buttons makes the bar push the header past the column's left edge ("GENTS (15)" on iPad).
  /// `voiceButton`: the waveform glyph of the voice conversation across sessions, or the lit circle while it runs,
  /// stands before New Session as one more target.
  /// `titleWidth`: the title's measured width, which sets the circles' size.
  static func headerMinWidth(columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat) -> CGFloat {
    let buttons = CGFloat(headerButtons + (voiceButton ? 1 : 0))
    let circle = headerCircle(columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth)
    let reserve = headerTrailingMargin + buttons * headerButtonWidth(circle: circle)
    return max(0, columnWidth - reserve)
  }
}
