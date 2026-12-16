import CoreGraphics

/// Wcięcia i odstępy rzędów nagłówka sesji (pasek zakładek, linia statusu, ikony w prawym górnym rogu).
/// Czyste liczby, testowane na macOS (`HeaderMetricsTests`); widoki w `Views/Header`. Właściciel: nagłówek.
///
/// Treść rzędów stoi tam, gdzie tekst transkryptu, 16 pt od krawędzi kolumny, po obu stronach.
enum HeaderMetrics {
  /// Pierwszy tekst zakładek, pierścień kontekstu i prawa krawędź pigułek.
  static let contentInset: CGFloat = 16
  /// Treść zakładki (kwadracik albo glif, etykieta) od brzegu jej celu dotyku; płytka bieżącej zakładki sięga
  /// brzegu celu, więc wystaje poza treść o tyle z każdej strony.
  static let tabLabelInset: CGFloat = 12
  /// Pasek zakładek: cel dotyku pierwszej zakładki zaczyna się `tabLabelInset` przed treścią.
  static let tabBarInset: CGFloat = contentInset - tabLabelInset
  /// The smallest tab: its label's target, 44 pt wide and high, also for a one-character label.
  static let tabTarget: CGFloat = 44
  /// Pasek zakładek bliżej linii gita o 4 pt. Linia statusu traci górny margines (2 → 0),
  /// a treść zakładki schodzi o 2 pt w celu 44 pt (``tabLabelDrop``), który dalej ma 44 pt.
  static let statusTopPadding: CGFloat = 0
  static let statusBottomPadding: CGFloat = 2
  /// O tyle treść zakładki (i „+" w jej osi) stoi niżej niż środek celu: 4 pt od dołu celu. Płytka bieżącej
  /// zakładki ma środek w tej samej osi (`TabTokens.plateTopInset`).
  static let tabLabelDrop: CGFloat = 2
  /// Cel dotyku ikony nagłówka („Terminal w oknie", „×").
  static let iconTarget: CGFloat = 44
  /// The gap between the icons of the top right corner. Each icon is a filled circle as large as its target, so this
  /// is the visible gap between the circles. One group keeps it; separate toolbar items would stand 12 pt apart
  /// (the system spacing).
  static let iconSpacing: CGFloat = 8
  /// The most icons of the top right corner on a phone (``HeaderTrailingIcons``); the title's ceiling beside the column
  /// (the iPad) always keeps room for this many.
  static let trailingIconsMax = 3

  // MARK: - Lewy górny róg

  /// The list toggle stands in the top left corner of the session header, the project name and path right after it,
  /// aligned to the leading edge. The toggle is a filled circle, so the title keeps a little more room from it than
  /// the circles keep from each other.
  static let titleSpacing: CGFloat = 10
  /// The toggle and the title are separate bar items (the toggle keeps its place when the bar runs short), so the bar
  /// puts its own item spacing between them; the title stands this much closer to keep ``titleSpacing``.
  static let titleLeadingPull: CGFloat = barItemSpacing - titleSpacing
  /// Margines paska nawigacji od krawędzi kolumny, z każdej strony, i najmniejszy luz między tytułem a ikonami
  /// (iPad; telefon: ``phoneTitleMaxWidth(columnWidth:icons:closeArmed:badgeOverhang:verticalBar:)``).
  static let barSideInset: CGFloat = contentInset
  static let titleTrailingGap: CGFloat = contentInset

  /// The terminal's armed "×" in the corner (a terminal without a tab bar, ``HeaderTrailingIcons/terminalClose``)
  /// asks its question (`terminal.closeConfirm`) in text wider than the 44 pt target
  /// (`subheadline` semibold): for those 5 s the title gives up this much room so it does not run under the text. The
  /// margin follows the widest language of the catalog: the Polish "Na pewno?" up to xxxLarge is ~100 pt, the English
  /// "Sure?" and "Close?" are narrower.
  static let armedCloseExtra: CGFloat = 64

  /// The widest title (project name and path) beside the list toggle where the list is a column (the iPad): the column
  /// less the toggle, the full set of icons of the top right corner (always three, so the title does not jump when one
  /// goes), the armed "×"'s text and the bar's margins. A long title truncates rather than run under the icons. A
  /// column not measured yet (0) has no ceiling. `badgeOverhang`: how far the toggle's badge capsule stands past the circle
  /// (`ListToggleBadge.overhang`); the title moves aside by that much, so its ceiling loses it too.
  static func titleMaxWidth(
    columnWidth: CGFloat, toggle: Bool, closeArmed: Bool = false, badgeOverhang: CGFloat = 0
  ) -> CGFloat? {
    guard columnWidth > 0 else { return nil }
    let leading = toggle ? iconTarget + max(0, badgeOverhang) + titleSpacing : 0
    let armed = closeArmed ? armedCloseExtra : 0
    return max(0, columnWidth - 2 * barSideInset - leading - trailingIconsWidth - armed - titleTrailingGap)
  }

  /// The full set of icons of the top right corner, which the iPad title's ceiling keeps room for.
  static let trailingIconsWidth = iconsWidth(count: trailingIconsMax)

  /// The width of `count` icons of the top right corner standing ``iconSpacing`` apart; none take no room.
  static func iconsWidth(count: Int) -> CGFloat {
    let count = max(0, count)
    return CGFloat(count) * iconTarget + CGFloat(max(0, count - 1)) * iconSpacing
  }

  // MARK: - Title on a phone (after the list toggle)

  /// Odstęp, który pasek nawigacji trzyma między swoimi elementami: za „wstecz" przed tytułem i między tytułem
  /// a grupą ikon. Zmierzone na iOS 27 (iPhone Air i 17): tytuł szerszy o 1 pt od miejsca z tym odstępem
  /// wypycha całą grupę ikon do „⋯" przepełnienia paska, które jej nie pokazuje.
  static let barItemSpacing: CGFloat = 12
  /// Margines paska nawigacji telefonu od krawędzi ekranu: 20 pt na szerokim modelu, 16 pt na węższym. Zmierzone
  /// na iOS 27: iPhone Air (420 pt) i 18 Pro Max (440 pt) — 20, iPhone 17 (402 pt) — 16, więc próg leży
  /// między 402 a 420 pt.
  static let phoneWideBarMinWidth: CGFloat = 414
  static func phoneBarSideInset(columnWidth: CGFloat) -> CGFloat { columnWidth >= phoneWideBarMinWidth ? 20 : 16 }

  /// The phone bar's margins on both sides of its row of toggle, title and `icons`. An ordinary phone keeps
  /// ``phoneBarSideInset(columnWidth:)`` on each side. Under a vertical bar (a folded foldable's strip on the trailing
  /// edge) the bar spans the window: it keeps the wide phone's margin before the toggle, and a row that ends with an
  /// icon ends at the column's edge, beside the strip. A row that ends with the title takes the ordinary margins.
  /// Measured on the folded iPhone Duo simulator (iOS 27.2, window 466 pt, column 382 pt): the list toggle stands at
  /// x 20, the row's lit circle or terminal "×" at x 338-382; beside a badge 58 pt past the toggle a title alone in the
  /// row stood with a 232 pt ceiling (ending at x 363) and went with the toggle to the bar's overflow "⋯" with 234 pt,
  /// while the ordinary margins give it 224 pt. The list's filter row there measures its slot (`ListFilterBarLine`)
  /// and finds the same 20 pt.
  static func phoneBarMargins(columnWidth: CGFloat, verticalBar: Bool, icons: Int) -> CGFloat {
    guard verticalBar, icons > 0 else { return 2 * phoneBarSideInset(columnWidth: columnWidth) }
    return verticalBarLeadingInset
  }
  static let verticalBarLeadingInset: CGFloat = 20

  /// The tab bar's side inset: at a compact width the first tab's target starts on the bar's margin, in line with the
  /// bar's leading item (``phoneBarSideInset(columnWidth:)``); beside the list ``tabBarInset``, the
  /// first tab's content on the shared inset. A column not measured yet (0) takes ``tabBarInset``.
  static func tabBarSideInset(compact: Bool, columnWidth: CGFloat) -> CGFloat {
    compact && columnWidth > 0 ? phoneBarSideInset(columnWidth: columnWidth) : tabBarInset
  }

  /// The widest title on a phone: the column less the bar's margins on both sides, the list toggle (a 44 pt target
  /// where the system Back stood), the `icons` that stand in the top right corner and two of the bar's item gaps (the
  /// iPad formula, with a 16 pt margin and gaps of 2 and 16 pt, sent the icons to "⋯" with a long project name or
  /// path). The row of toggle, title and those icons fills the bar, so the icons stay out of its overflow "⋯" while the
  /// ceiling is above zero; the badge capsule's counts give way before it would reach zero (`ListToggleBadge.fitting`
  /// with the ceiling at `badgeOverhang` 0 as its room). The
  /// count comes from the corner's own value (`HeaderTrailingIcons.standing`): a session shows two, so the title has
  /// room for one icon more, and narrows by it while the lit circle of a voice conversation stands as the third.
  /// `badgeOverhang`: how far the toggle's badge capsule stands past the circle (`ListToggleBadge.overhang`); the title
  /// moves aside by that much. `verticalBar`: the window has a vertical bar, whose horizontal bar keeps other margins
  /// (``phoneBarMargins(columnWidth:verticalBar:icons:)``); `icons` then counts only those left in the title's row
  /// (``HeaderTrailingIcons/inTitleRow(verticalBar:)``).
  static func phoneTitleMaxWidth(
    columnWidth: CGFloat, icons: Int, closeArmed: Bool = false, badgeOverhang: CGFloat = 0, verticalBar: Bool = false
  ) -> CGFloat? {
    guard columnWidth > 0 else { return nil }
    let margins = phoneBarMargins(columnWidth: columnWidth, verticalBar: verticalBar, icons: icons)
    let armed = closeArmed ? armedCloseExtra : 0
    let leading = iconTarget + max(0, badgeOverhang)
    return max(0, columnWidth - margins - leading - 2 * barItemSpacing - iconsWidth(count: icons) - armed)
  }

  /// The session header's title ceiling: at a compact width the phone bar's with the `icons` that stand
  /// (``phoneTitleMaxWidth(columnWidth:icons:closeArmed:badgeOverhang:verticalBar:)``), beside the column the full
  /// set's (``titleMaxWidth(columnWidth:toggle:closeArmed:badgeOverhang:)``), so the iPad title does not move as an
  /// icon comes and goes. Without the toggle there is no badge capsule. The title and the badge's room
  /// (`ListToggleBadge.fitting`) both take it, so they keep the same bar margins.
  static func headerTitleMaxWidth(
    compact: Bool, columnWidth: CGFloat, toggle: Bool, icons: Int, closeArmed: Bool = false,
    badgeOverhang: CGFloat = 0, verticalBar: Bool = false
  ) -> CGFloat? {
    compact
      ? phoneTitleMaxWidth(
        columnWidth: columnWidth, icons: icons, closeArmed: closeArmed, badgeOverhang: toggle ? badgeOverhang : 0,
        verticalBar: verticalBar)
      : titleMaxWidth(columnWidth: columnWidth, toggle: toggle, closeArmed: closeArmed, badgeOverhang: badgeOverhang)
  }
}

/// Which icons stand in the top right corner of the header (`HeaderSessionSlot` draws them in this order). On the
/// phone at most ``HeaderMetrics/trailingIconsMax``: with four the system hides the whole group in the bar's overflow
/// "⋯", which does not show the group, so a tap does nothing. The rule keeps it at three: the right panel toggle never
/// stands on a terminal route (`RarogNavigation.inspectorSession`), and the terminal's "×" stands here only without a
/// tab bar (``RarogNavigation/terminalCloseInCorner(_:)``); the session's and, with a bar, the terminal's "×" stand in
/// the current tab. Recent Sessions do not stand here either: they are an item of the "⋯" menu in the project header
/// of the list. The lit circle of a running voice conversation across sessions stands first where the session header
/// shows it (`VoiceAgentSessionsPlacement`); where it would be a fourth icon (a terminal without a tab bar: "Pop-Up
/// Terminal", "⋯", "×"), "Pop-Up Terminal" gives way while the conversation runs, and Cmd+F still opens the window.
/// The rule holds on the iPad too, whose title ceiling keeps room for three icons whatever stands; the phone's counts
/// the icons that stand (``count``).
struct HeaderTrailingIcons: Equatable {
  /// The lit circle that shows and ends the voice conversation across sessions (`VoiceAgentSessionsHeaderCircle`).
  let voiceSessions: Bool
  /// "Pop-Up Terminal" (the same as Cmd+F).
  let popup: Bool
  let inspector: Bool
  /// The terminal's "⋯".
  let terminalMenu: Bool
  /// The terminal's "×", also with an agent inside the terminal: only on a terminal screen without a tab bar.
  let terminalClose: Bool

  init(voiceSessions: Bool, popup: Bool, inspector: Bool, terminal: Bool, closeInCorner: Bool) {
    self.voiceSessions = voiceSessions
    self.inspector = inspector
    terminalMenu = terminal
    terminalClose = terminal && closeInCorner
    let others = [voiceSessions, inspector, terminalMenu, terminalClose].filter { $0 }.count
    self.popup = popup && others < HeaderMetrics.trailingIconsMax
  }

  /// Icons in the bar.
  var count: Int {
    [voiceSessions, popup, inspector, terminalMenu, terminalClose].filter { $0 }.count
  }

  /// The icons that stand in the title's row, which the phone title's ceiling counts. Without a vertical bar all of
  /// them. With one (a folded foldable's strip, `HeaderStripItems`) the standard items move to the strip, and only the
  /// custom views, which stand only in a horizontal bar, stay beside the title: the lit circle and the terminal's
  /// corner "×".
  func inTitleRow(verticalBar: Bool) -> Int {
    verticalBar ? [voiceSessions, terminalClose].filter { $0 }.count : count
  }
}
