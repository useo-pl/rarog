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
  /// The list's minimum row height (`defaultMinListRowHeight` of the list, the touch target).
  static let listMinRowHeight: CGFloat = 44
  /// The agent row's content padding inside its top and bottom insets (`SessionRow`): a two-line row (title and second
  /// line at the default text size) is 52 pt, as in the mockup, whose lines are taller than the system's.
  static let agentRowPadding: CGFloat = 3.25
  /// The least height of an agent row's content: a one-line row fills the list's minimum row inside its insets, its
  /// content centred, so the cell's content spans the whole cell as on a taller row.
  static let agentRowMinContentHeight: CGFloat = listMinRowHeight - 2 * rowVerticalInset
  /// A thread row's padding: its name and state word stand closer, a two-line thread row is ~48 pt.
  static let threadRowPadding: CGFloat = 1.5
  /// From an agent's text to the edge of its cell: the inset and the row padding (5.5 + 3.25 pt).
  static let agentEdge: CGFloat = rowVerticalInset + agentRowPadding

  // Every project is a card on the list (`TreeCardSlice`): the cards stand `projectGap` apart whatever their last row
  // is, and a card ends `cardBottomPadding` under its last row, a folded card under its header too. The constants do
  // not grow with the text size.

  /// Under the header's text as much as under an agent's text: the branch line and an agent's state line are the same
  /// face (`caption` mono).
  static let projectRowBottomPadding: CGFloat = agentEdge
  /// The gap between two project cards: above a header that does not stand first on the list. Never between agents.
  /// The header's plate and focus start under it.
  static let projectGap: CGFloat = 8
  /// Air between a card's last row (or a folded card's header) and the card's bottom edge, so the last row's plate
  /// stays inside the card.
  static let cardBottomPadding: CGFloat = 4

  // Buttons at the end of a project header's first line: New Session, the pop-up terminal and the "⋯" menu, placed by
  // `TreeHeaderButtonGeometry`.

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
  /// The same on a phone, where the bar spans the screen and keeps its side margin
  /// (`HeaderMetrics.phoneBarSideInset(columnWidth:)`): measured on an iPhone 17 Pro with iOS 27 (402 pt wide:
  /// unshifted, the targets ended at 386 pt); a wide phone (iPhone Air, 420 pt) keeps 20 pt, and a fixed 16 left its
  /// gear 4 pt further from the edge than the Inbox circle under it.
  static func headerBarTrailingInsetPhone(columnWidth: CGFloat) -> CGFloat {
    HeaderMetrics.phoneBarSideInset(columnWidth: columnWidth)
  }
  /// How far the phone bar's leading margin puts "AGENTS (N)" past `headerTitleInset`; the title line moves back by
  /// it (`ListHeaderLine`), so the title stands where the filter row's track starts on every phone.
  static func headerTitleShiftPhone(columnWidth: CGFloat) -> CGFloat {
    max(0, HeaderMetrics.phoneBarSideInset(columnWidth: columnWidth) - headerTitleInset)
  }
  /// The gear circle's distance from the edge of the list box (the column's edge where no box stands) while the
  /// title fits with it. The filter row under the bar keeps the same distance (`ListFilterBar.glassEdge`), so the
  /// gear ends where the Inbox circle under it ends.
  static let headerGearMargin: CGFloat = 12
  /// The gear circle's centre stands at least this far from that edge: a full-size circle 1.5 pt from it, a compact
  /// one 3.5 pt. Where the title needs the room in the list alone, the gear moves towards this first and the circles
  /// shrink only after; beside a session the circles shrink first (`headerBar`).
  static let headerGearCentreMin: CGFloat = 23.5
  /// The least air the title keeps before the first button's target, so the title never runs up to a circle. More
  /// than the 13 pt that four full-size circles leave "AGENTS (15)" at the default text size in a 320 pt column in
  /// the list alone (5 pt beside a session), so there they shrink; as much as the title's own inset from the list box's
  /// edge.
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

  /// The circles and the gear's margin that keep the title `headerTitleSlack` before the first target. The title's
  /// end counts from where the title stands: `headerTitleInset` past the list box's leading edge, which stands
  /// `boxInset` in from the column's edge (`ControlMetrics.Box.screenInset` beside a session, 0 alone). The title
  /// line (`headerMinWidth`) and the button group pass the same inset, so both size the same circles. In the list
  /// alone the margin gives way first, from `headerGearMargin` down to the least `headerGearCentreMin` allows; then
  /// the circles shrink to the compact size, which takes the largest margin that fits again. Beside a session the
  /// full-size circles never take a margin below `headerGearMargin`, so the gear stays in line with the Inbox circle
  /// under it in the box: the circles shrink first, and only compact ones give the margin way. Where even that does
  /// not fit, compact circles at the least margin: the title runs under the first target. With four buttons at the
  /// largest standard text size that happens in a 320 pt column (by 14 pt alone, 22 pt beside a session) and
  /// in a 340 pt column beside a session (by 2 pt); the circles keep their least size and the column its width.
  /// Column unmeasured (0): full size at the full margin.
  static func headerBar(
    columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat, boxInset: CGFloat
  ) -> HeaderBar {
    let buttons = headerButtons + (voiceButton ? 1 : 0)
    let full = ControlMetrics.Icon.large
    guard columnWidth > 0 else { return HeaderBar(circle: full, gearMargin: headerGearMargin, buttons: buttons) }
    let titleEnd = boxInset + headerTitleInset + titleWidth + headerTitleSlack
    for circle in [full, headerCircleCompact] {
      let least = circle == full && boxInset > 0 ? headerGearMargin : headerGearCentreMin - circle / 2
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

  /// The diameter of the list bar's circles (`headerBar(columnWidth:voiceButton:titleWidth:boxInset:)`).
  static func headerCircle(
    columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat, boxInset: CGFloat
  ) -> CGFloat {
    headerBar(columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth, boxInset: boxInset).circle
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
  /// `boxInset`: the list box's inset from the column's edge, by which the title moves; the same as the button
  /// group's (`headerBar`), so the minimum reserves the circles the buttons draw.
  static func headerMinWidth(
    columnWidth: CGFloat, voiceButton: Bool, titleWidth: CGFloat, boxInset: CGFloat
  ) -> CGFloat {
    let buttons = CGFloat(headerButtons + (voiceButton ? 1 : 0))
    let circle = headerCircle(
      columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth, boxInset: boxInset)
    let reserve = headerTrailingMargin + buttons * headerButtonWidth(circle: circle)
    return max(0, columnWidth - reserve)
  }

  /// The gap between the title and the chevron that says it opens a menu (`ListHeaderLine`).
  static let headerChevronGap: CGFloat = 4

  /// Whether the menu's chevron stands after the title: the title shown (`titleWidth`), the gap and the chevron still
  /// keep `headerTitleSlack` before the first button's target. The bar sizes its circles and margin by the sizing
  /// title alone (`sizingWidth`, `ListHeaderTitleText.sizing`; `headerBar`), so the chevron never moves a button and
  /// never runs under one; where it does not fit, the title stands without it. Column unmeasured (0): no chevron.
  static func headerChevronFits(
    columnWidth: CGFloat, voiceButton: Bool, sizingWidth: CGFloat, titleWidth: CGFloat, chevronWidth: CGFloat,
    boxInset: CGFloat
  ) -> Bool {
    guard columnWidth > 0 else { return false }
    let bar = headerBar(
      columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: sizingWidth, boxInset: boxInset)
    let end = boxInset + headerTitleInset + titleWidth + headerChevronGap + chevronWidth + headerTitleSlack
    return end <= bar.firstTarget(columnWidth: columnWidth)
  }
}
