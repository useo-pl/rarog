import CoreGraphics
@testable import RarogUI
import Testing

// Odstępy nagłówka sesji. Zrzuty mierzy
// `FramesScreenshotUITests`. Właściciel: nagłówek.

@Suite("nagłówek sesji: odstępy")
struct HeaderMetricsTests {
  @Test("cel dotyku ikony nagłówka co najmniej 44 pt")
  func iconTarget() {
    #expect(HeaderMetrics.iconTarget >= 44, "cel dotyku zostaje")
  }

  // Catches: filled circles 2 pt apart, which read as one pill instead of separate buttons.
  @Test("the corner's filled circles stand at least 8 pt apart")
  func circlesStandApart() {
    let gap = HeaderMetrics.iconSpacing + (HeaderMetrics.iconTarget - ControlMetrics.Icon.large)
    #expect(gap >= 8, "visible gap between two circles: \(gap)")
  }

  @Test("płytka bieżącej zakładki: środek w osi etykiety")
  func tabPlateGeometry() {
    // Środek płytki leży `tabLabelDrop` niżej środka celu, tam gdzie środek etykiety.
    let plateMid = (TabTokens.plateTopInset + (HeaderMetrics.iconTarget - TabTokens.plateBottomInset)) / 2
    #expect(plateMid == HeaderMetrics.iconTarget / 2 + HeaderMetrics.tabLabelDrop)
  }
}

@Suite("nagłówek sesji: przycisk zwijania listy i tytuł w lewym rogu")
struct HeaderLeadingMetricsTests {
  @Test("komplet ikon prawego rogu, pod który liczy się sufit tytułu: trzy")
  func trailingIconsMax() {
    #expect(HeaderMetrics.trailingIconsMax == 3)
  }

  @Test("sufit tytułu: kolumna bez przycisku, kompletu ikon i marginesów — długi tytuł nie wchodzi pod ikony")
  func titleMaxWidth() throws {
    // iPad Pro 11" w pionie: szczegół obok listy 320 pt (834 − 320) i po zwinięciu listy cały ekran.
    let beside = try #require(HeaderMetrics.titleMaxWidth(columnWidth: 514, toggle: true))
    // 514 − 2·16 − (44 + 10) − (3·44 + 2·8) − 16
    #expect(beside == 264)
    let collapsed = try #require(HeaderMetrics.titleMaxWidth(columnWidth: 834, toggle: true))
    #expect(collapsed == 584)
    // The title, the toggle and the icons fit the column with the margins.
    #expect(2 * HeaderMetrics.barSideInset + HeaderMetrics.iconTarget + HeaderMetrics.titleSpacing + beside
      + HeaderMetrics.titleTrailingGap + HeaderMetrics.trailingIconsWidth == 514)
  }

  @Test("uzbrojone „×” („Na pewno?”) szersze niż cel: tytuł oddaje 64 pt na czas uzbrojenia")
  func titleMaxWidthArmed() {
    let armed = HeaderMetrics.titleMaxWidth(columnWidth: 514, toggle: true, closeArmed: true)
    #expect(armed == 200, "\(String(describing: armed))")
    // Zapas liczy najszerszy język katalogu: polskie „Na pewno?”; angielskie “Sure?” i “Close?” są węższe.
    #expect(HeaderMetrics.armedCloseExtra >= 56, "„Na pewno?” w xxxLarge ma ~100 pt przy celu 44 pt")
  }

  // Catches: a title that moves aside by the badge capsule's overhang but keeps its full ceiling, so it runs under the
  // icons of the right corner.
  @Test("the list toggle's badge capsule: the title's ceiling loses its overhang")
  func titleMaxWidthBadge() throws {
    let plain = try #require(HeaderMetrics.titleMaxWidth(columnWidth: 669, toggle: true))
    let badged = try #require(HeaderMetrics.titleMaxWidth(columnWidth: 669, toggle: true, badgeOverhang: 90))
    #expect(plain - badged == 90)
    #expect(HeaderMetrics.titleMaxWidth(columnWidth: 669, toggle: false, badgeOverhang: 90) ==
      HeaderMetrics.titleMaxWidth(columnWidth: 669, toggle: false), "no toggle, no capsule")
  }

  @Test("kolumna niezmierzona: bez sufitu; za wąska: zero, nigdy ujemnie")
  func titleMaxWidthEdges() {
    #expect(HeaderMetrics.titleMaxWidth(columnWidth: 0, toggle: true) == nil)
    #expect(HeaderMetrics.titleMaxWidth(columnWidth: 120, toggle: true) == 0)
    #expect(HeaderMetrics.titleMaxWidth(columnWidth: 514, toggle: false) == 318, "without the toggle the title gets its room")
  }
}

@Suite("nagłówek sesji: sufit tytułu na telefonie")
struct HeaderPhoneTitleTests {
  @Test("thresholds measured on iOS 27: the widest title at which three icons still stood in the bar")
  func measuredThresholds() {
    // The thresholds were measured with the icons 2 pt apart; the group of three is wider by its two larger gaps,
    // and the title gives up exactly that.
    let three = HeaderMetrics.trailingIconsMax
    let wider = CGFloat(three - 1) * (HeaderMetrics.iconSpacing - 2)
    // iPhone Air: 420 pt, margin 20; a 176 pt title let the icons stand, 177 pt sent them to the overflow "⋯".
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 420, icons: three) == 176 - wider)
    // iPhone 17: 402 pt, margin 16; 166 pt stood, 167 pt sent them to "⋯".
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 402, icons: three) == 166 - wider)
    // iPhone 18 Pro Max: 440 pt, margin 20; 196 pt stood, 197 pt sent them to "⋯".
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 440, icons: three) == 196 - wider)
    // The iPad formula gives more here, too wide for the phone bar.
    #expect(HeaderMetrics.titleMaxWidth(columnWidth: 420, toggle: true) == 170)
  }

  // Catches: the toggle's badge capsule on a phone, where the toggle stands in Back's place, eating the title's room
  // past its ceiling and sending the three icons to the bar's overflow "⋯".
  @Test("the list toggle's badge capsule: the phone title's ceiling loses its overhang")
  func badge() throws {
    for width: CGFloat in [402, 420, 440] {
      let plain = try #require(HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: 2))
      let badged = try #require(HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: 2, badgeOverhang: 60))
      #expect(plain - badged == 60, "\(width)")
    }
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 200, icons: 3, badgeOverhang: 60) == 0, "never below zero")
  }

  // Catches: a phone title that keeps room for three icons where two stand (a session without a voice conversation),
  // so a short project name truncates beside the badge with room to spare.
  @Test("the phone title counts the icons that stand: one icon fewer gives it one icon and its gap")
  func iconsThatStand() throws {
    for width: CGFloat in [375, 402, 420, 440] {
      let two = try #require(HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: 2))
      let three = try #require(HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: 3))
      #expect(two - three == HeaderMetrics.iconTarget + HeaderMetrics.iconSpacing, "\(width)")
    }
  }

  // Catches: a title ceiling that leaves the bar's row short of the column (room kept for an icon that does not
  // stand) or past it, where the ceiling stops at zero and the bar sends the icons that stand to its overflow "⋯",
  // which does not show them (an armed "×" that cannot be confirmed).
  @Test("the toggle with the capsule that fits, the title at its ceiling and the icons that stand fill the phone bar")
  func rowFillsTheBar() throws {
    for width: CGFloat in [375, 402, 420] {
      for icons in [2, 3] {
        for armed in [false, true] {
          let label = "\(width) pt, \(icons) icons, armed \(armed)"
          let room = HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: icons, closeArmed: armed)
          let shown = ListToggleBadge.fitting(
            Self.widest, room: room, circle: HeaderMetrics.iconTarget, partWidth: Self.partWidth)
          let overhang = ListToggleBadge.overhang(
            width: ListToggleBadge.width(shown, partWidth: Self.partWidth), circle: HeaderMetrics.iconTarget)
          let title = try #require(HeaderMetrics.phoneTitleMaxWidth(
            columnWidth: width, icons: icons, closeArmed: armed, badgeOverhang: overhang))
          let row = 2 * HeaderMetrics.phoneBarSideInset(columnWidth: width) + HeaderMetrics.iconTarget + overhang
            + HeaderMetrics.barItemSpacing + title + HeaderMetrics.barItemSpacing
            + HeaderMetrics.iconsWidth(count: icons) + (armed ? HeaderMetrics.armedCloseExtra : 0)
          #expect(row == width, "\(label): the row is \(row) pt with \(shown.map(\.kind))")
        }
      }
    }
  }

  // Catches: the folded foldable's title ceiling taking the ordinary phone bar's margins (16 pt on both sides of a
  // 382 pt column), while its bar starts the toggle 20 pt from the edge and ends the title's row at the column's edge
  // beside the strip: the title stopped 12 pt short of the bar's gap before the lit circle.
  @Test("the folded foldable: the toggle from 20 pt, the title at its ceiling and the row's icon end at the column")
  func foldedRowFillsTheBar() throws {
    // Measured on the folded iPhone Duo simulator (iOS 27.2, window 466 pt, the strip on the trailing edge): the
    // session column is 382 pt, the list toggle stands at x 20, the lit circle (and the terminal's corner "×") at
    // x 338-382.
    let column: CGFloat = 382
    for overhang: CGFloat in [0, 58] {
      let title = try #require(HeaderMetrics.phoneTitleMaxWidth(
        columnWidth: column, icons: 1, badgeOverhang: overhang, verticalBar: true))
      let end = 20 + HeaderMetrics.iconTarget + overhang + HeaderMetrics.barItemSpacing + title
        + HeaderMetrics.barItemSpacing + HeaderMetrics.iconsWidth(count: 1)
      #expect(end == column, "overhang \(overhang): the row ends at \(end) pt")
    }
    for icons in [0, 1] {
      #expect(
        HeaderMetrics.headerTitleMaxWidth(
          compact: true, columnWidth: column, toggle: true, icons: icons, verticalBar: true)
          == HeaderMetrics.phoneTitleMaxWidth(columnWidth: column, icons: icons, verticalBar: true),
        "the session header's ceiling, and the badge's room taken from it, keep the folded bar's margins")
    }
  }

  // Catches: a folded foldable's title that ends the row (no lit circle, no corner "×") taking the room up to the
  // column's edge: the bar then sent the title and the toggle to its overflow "⋯".
  @Test("the folded foldable: a title that ends the row stops where the bar still showed it")
  func foldedTitleEndsTheRow() throws {
    // Measured on the folded iPhone Duo simulator (iOS 27.2, 382 pt column): with the badge 58 pt past the toggle a
    // title alone in the row stood ending at x 363 (a 232 pt ceiling) and went to "⋯" with the toggle at 234 pt.
    let column: CGFloat = 382
    let overhang: CGFloat = 58
    let title = try #require(HeaderMetrics.phoneTitleMaxWidth(
      columnWidth: column, icons: 0, badgeOverhang: overhang, verticalBar: true))
    let end = 20 + HeaderMetrics.iconTarget + overhang + HeaderMetrics.titleSpacing + title
    #expect(end <= 363, "the title ends at \(end) pt")
  }

  // Catches: a capsule that keeps its counts while the bar's row runs short, so the icons, the armed "×" among them,
  // go to the bar's overflow "⋯".
  @Test("the capsule gives way before the icons: working first, then finished, waiting last", arguments: [
    // A terminal without a tab bar during a voice conversation, its "×" armed.
    (402, 3, true, Counts(finished: 120, waiting: 300, working: 999), [Kind.finished, .waiting]),
    (375, 3, true, Counts(finished: 2, waiting: 1, working: 3), [.finished, .waiting]),
    (375, 3, true, Counts(finished: 120, waiting: 300, working: 999), [.waiting]),
    (375, 3, true, Counts(finished: 0, waiting: 300, working: 999), [.waiting]),
    // A session with its two icons keeps every count.
    (402, 2, false, Counts(finished: 120, waiting: 300, working: 999), [.finished, .waiting, .working]),
    (375, 3, false, Counts(finished: 2, waiting: 1, working: 3), [.finished, .waiting, .working]),
  ] as [(CGFloat, Int, Bool, Counts, [Kind])])
  func capsuleGivesWay(width: CGFloat, icons: Int, armed: Bool, counts: Counts, shown: [Kind]) {
    let parts = ListToggleBadge.parts(counts, placement: .drawer, listHidden: true)
    let room = HeaderMetrics.phoneTitleMaxWidth(columnWidth: width, icons: icons, closeArmed: armed)
    let fitted = ListToggleBadge.fitting(parts, room: room, circle: HeaderMetrics.iconTarget, partWidth: Self.partWidth)
    #expect(fitted.map(\.kind) == shown)
  }

  @Test("no room leaves the plain circle; a column not measured yet keeps every count")
  func capsuleEdges() {
    let circle = HeaderMetrics.iconTarget
    #expect(ListToggleBadge.fitting(Self.widest, room: 10, circle: circle, partWidth: Self.partWidth).isEmpty)
    #expect(ListToggleBadge.fitting(Self.widest, room: nil, circle: circle, partWidth: Self.partWidth) == Self.widest)
    #expect(ListToggleBadge.width([], partWidth: Self.partWidth) == 0)
  }

  typealias Counts = ListToggleBadge.Counts
  typealias Kind = ListToggleBadge.Kind

  /// Three "99+" counts, the widest capsule.
  private static let widest = ListToggleBadge.parts(
    .init(finished: 120, waiting: 300, working: 999), placement: .drawer, listHidden: true)

  /// A count with its dot at the header's text ceiling (xxLarge), as `HeaderListToggleTests` measures the capsule on
  /// the iOS 27.2 simulator: three "99+" counts hang 127.5 pt past the circle, three one-digit counts 64.5 pt.
  private static func partWidth(_ part: ListToggleBadge.Part) -> CGFloat {
    part.text.count == 3 ? 40.5 : 19.5
  }

  // Catches: the iPad title jumping as an icon comes and goes; beside the column it keeps room for the full set.
  @Test("the iPad title's ceiling does not follow the icons that stand")
  func iPadKeepsTheFullSet() {
    for width: CGFloat in [514, 669, 834] {
      let full = HeaderMetrics.titleMaxWidth(columnWidth: width, toggle: true, badgeOverhang: 30)
      for icons in 0...HeaderMetrics.trailingIconsMax {
        let ceiling = HeaderMetrics.headerTitleMaxWidth(
          compact: false, columnWidth: width, toggle: true, icons: icons, badgeOverhang: 30)
        #expect(ceiling == full, "\(width), \(icons)")
      }
    }
    #expect(HeaderMetrics.headerTitleMaxWidth(compact: true, columnWidth: 402, toggle: true, icons: 2) ==
      HeaderMetrics.phoneTitleMaxWidth(columnWidth: 402, icons: 2), "a compact width takes the phone bar's ceiling")
    #expect(HeaderMetrics.headerTitleMaxWidth(
      compact: true, columnWidth: 402, toggle: false, icons: 2, badgeOverhang: 30) ==
      HeaderMetrics.phoneTitleMaxWidth(columnWidth: 402, icons: 2), "no toggle, no capsule")
  }

  @Test("margines paska: 16 pt do iPhone'a 17 (402 pt), 20 pt od iPhone'a Air (420 pt)")
  func sideInset() {
    #expect(HeaderMetrics.phoneBarSideInset(columnWidth: 375) == 16)
    #expect(HeaderMetrics.phoneBarSideInset(columnWidth: 402) == 16)
    #expect(HeaderMetrics.phoneBarSideInset(columnWidth: 420) == 20)
    #expect(HeaderMetrics.phoneBarSideInset(columnWidth: 440) == 20)
  }

  @Test("uzbrojone „×”, kolumna niezmierzona i za wąska")
  func edges() {
    let plain = HeaderMetrics.phoneTitleMaxWidth(columnWidth: 420, icons: 2)
    let armed = HeaderMetrics.phoneTitleMaxWidth(columnWidth: 420, icons: 2, closeArmed: true)
    #expect(plain.map { $0 - HeaderMetrics.armedCloseExtra } == armed, "the armed “×” takes its text's room")
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 0, icons: 2) == nil)
    #expect(HeaderMetrics.phoneTitleMaxWidth(columnWidth: 200, icons: 3) == 0)
    #expect(HeaderMetrics.iconsWidth(count: 0) == 0, "no icon takes no room")
  }
}

@Suite("nagłówek sesji: ikony prawego rogu")
struct HeaderTrailingIconsTests {
  /// Every input combination the header meets: project (popup terminal), right panel, terminal screen, and whether the
  /// terminal has a tab bar. The right panel toggle never stands on a terminal route (`inspectorSession`); the Recent
  /// Sessions clock stands in the project header of the list; the session "×" stands in the current tab.
  private static let inputs: [(popup: Bool, inspector: Bool, terminal: Bool, corner: Bool)] = {
    let flags = [false, true]
    return flags.flatMap { popup in
      [(false, false), (true, false), (false, true)].flatMap { inspector, terminal in
        flags.map { corner in (popup, inspector, terminal, corner) }
      }
    }
  }()

  @Test("at most three icons: with four the system hid the group in the bar's overflow “⋯”, which did nothing")
  func fitsBar() {
    for input in Self.inputs {
      for voice in [false, true] {
        let icons = HeaderTrailingIcons(
          voiceSessions: voice, popup: input.popup, inspector: input.inspector, terminal: input.terminal,
          closeInCorner: input.corner)
        #expect(icons.count <= HeaderMetrics.trailingIconsMax, "\(input), voice \(voice): \(icons.count) icons")
        #expect(icons.voiceSessions == voice, "\(input): the lit circle stands while the conversation runs")
        #expect(icons.inspector == input.inspector && icons.terminalMenu == input.terminal, "\(input), voice \(voice)")
        // Only the circle as a fourth icon makes “Pop-Up Terminal” give way; Cmd+F still opens the window.
        let fourth = voice && [input.popup, input.inspector, input.terminal, input.terminal && input.corner]
          .filter { $0 }.count == HeaderMetrics.trailingIconsMax
        #expect(icons.popup == (input.popup && !fourth), "\(input), voice \(voice): “Pop-Up Terminal”")
      }
    }
  }

  // Catches: the circle that would be a fourth icon on a terminal screen without a tab bar (Pop-Up Terminal, “⋯”,
  // “×”), so the system hid the whole group, End and the terminal's “×” with it, in the bar's overflow.
  @Test("a terminal without a tab bar: Pop-Up Terminal gives way to the lit circle while the conversation runs")
  func voiceSessionsOnTerminalWithoutBar() {
    let icons = HeaderTrailingIcons(
      voiceSessions: true, popup: true, inspector: false, terminal: true, closeInCorner: true)
    #expect(icons.voiceSessions && !icons.popup && icons.terminalMenu && icons.terminalClose)
    let session = HeaderTrailingIcons(
      voiceSessions: true, popup: true, inspector: true, terminal: false, closeInCorner: false)
    #expect(session.voiceSessions && session.popup && session.inspector, "the session screen keeps all three")
  }

  // Catches: a folded foldable's title giving up room for the icons that stand in the vertical strip, not beside it.
  @Test("with a vertical bar the title's row keeps only the lit circle and the terminal's corner “×”")
  func titleRowWithVerticalBar() {
    for voice in [false, true] {
      let session = HeaderTrailingIcons(
        voiceSessions: voice, popup: true, inspector: true, terminal: false, closeInCorner: false)
      #expect(session.inTitleRow(verticalBar: true) == (voice ? 1 : 0), "session, voice \(voice)")
      #expect(session.inTitleRow(verticalBar: false) == session.count, "session, voice \(voice): no strip")
      let terminal = HeaderTrailingIcons(
        voiceSessions: voice, popup: false, inspector: false, terminal: true, closeInCorner: true)
      #expect(terminal.inTitleRow(verticalBar: true) == (voice ? 2 : 1), "terminal without a tab bar, voice \(voice)")
      let withBar = HeaderTrailingIcons(
        voiceSessions: voice, popup: true, inspector: false, terminal: true, closeInCorner: false)
      #expect(withBar.inTitleRow(verticalBar: true) == (voice ? 1 : 0), "terminal with a tab bar, voice \(voice)")
    }
  }

  @Test("terminal screen: “⋯” in the corner; its “×” there only without a tab bar, else in the current tab")
  func terminalCloseOnlyWithoutBar() {
    let withBar = HeaderTrailingIcons(
      voiceSessions: false, popup: true, inspector: false, terminal: true, closeInCorner: false)
    #expect(withBar.terminalMenu && !withBar.terminalClose && withBar.count == 2)
    let withoutBar = HeaderTrailingIcons(
      voiceSessions: false, popup: false, inspector: false, terminal: true, closeInCorner: true)
    #expect(withoutBar.terminalMenu && withoutBar.terminalClose && withoutBar.count == 2)
    let session = HeaderTrailingIcons(
      voiceSessions: false, popup: true, inspector: true, terminal: false, closeInCorner: false)
    #expect(!session.terminalMenu && !session.terminalClose && session.count == 2, "session screen: no “×” in the corner")
  }
}
