import CoreGraphics
import RarogContract
@testable import RarogUI
import Testing

// Odstępy kolumny listy. Właściciel: kontener listy.

@Suite("kolumna listy: nagłówek projektu i nagłówek listy")
struct SessionListMetricsTests {
  /// Nagłówek projektu w drzewie ma miarę wiersza projektu: cel dotyku co najmniej 44 pt.
  @Test("nagłówek projektu: cel dotyku co najmniej 44 pt, wiersz z gałęzią rośnie ponad podłogę")
  func projectRowHeight() {
    #expect(SessionListMetrics.projectRowMinHeight >= 44)
    // Wiersz z gałęzią (dwie linie: ~20 + 2 + ~16 pt) rośnie z odstępem ponad podłogę, bez gałęzi trzyma ją podłoga.
    let withMeta: CGFloat = 20 + 2 + 16
    #expect(withMeta + SessionListMetrics.projectRowPadding + SessionListMetrics.projectRowBottomPadding
            > SessionListMetrics.projectRowMinHeight)
  }

  /// "AGENTS (15)" at the default text size, measured on an iPad (SF Mono medium 12 pt, tracking 0.96). The font is
  /// monospaced, so a one-digit count is ten elevenths of it.
  static let title15: CGFloat = 92.5
  static let title9: CGFloat = title15 * 10 / 11
  /// "AGENTS (15)" at the largest standard text size (18 pt), measured on a Mac.
  static let title15Largest: CGFloat = 133.5

  /// Pasek listy bez systemowego uchwytu: nagłówek ma minimum większe niż miejsce symetryczne wokół środka
  /// paska (inaczej pasek go centrował, „AGENCI” od 69 pt zamiast 16), ale mieści się przed pierwszym przyciskiem.
  /// A minimum that reaches under the first button makes the bar push "AGENCI" past the column's left edge.
  /// The buttons are circles whose targets touch, each target its circle and half the gap on either side: the
  /// magnifier, the waveform of the voice conversation across sessions (only where that mode is offered), New Session
  /// and Settings. The bar lays the header out against the group before its shift, which ends
  /// `headerBarTrailingInset` before the column's edge. The live position is guarded by `SplitChromeUITests`.
  @Test("list header at the leading edge: minimum from the column width, never under a button", arguments: [
    (CGFloat(320), false), (320, true), (402, false), (402, true), (460, false),
  ])
  func headerMinWidth(column: CGFloat, voiceButton: Bool) {
    let width = SessionListMetrics.headerMinWidth(
      columnWidth: column, voiceButton: voiceButton, titleWidth: Self.title15, boxInset: 0)
    let buttons = CGFloat(voiceButton ? 4 : 3)
    let circle = SessionListMetrics.headerCircle(
      columnWidth: column, voiceButton: voiceButton, titleWidth: Self.title15, boxInset: 0)
    let firstButton = column - SessionListMetrics.headerBarTrailingInset
      - buttons * SessionListMetrics.headerButtonWidth(circle: circle)
    #expect(16 + width <= firstButton - 8, "\(column): before the first button with a gap")
    // The room ends 8 pt before the first button; the bar centres the header only when it fits symmetrically.
    #expect(width > 2 * (firstButton - 8 - column / 2), "\(column): wider than the symmetric room")
  }

  /// Catches the title line reserving room for a circle size other than the one the buttons draw: beside a session
  /// three buttons at the largest standard text size in a 320 pt column are compact, so the line's minimum grows by
  /// the 4 pt each compact circle gives back.
  @Test("list header: the minimum reserves the circles the box inset chooses")
  func headerMinWidthInTheBox() {
    let stack = SessionListMetrics.headerMinWidth(
      columnWidth: 320, voiceButton: false, titleWidth: Self.title15Largest, boxInset: 0)
    let box = SessionListMetrics.headerMinWidth(
      columnWidth: 320, voiceButton: false, titleWidth: Self.title15Largest, boxInset: Self.inBox)
    let shrink = ControlMetrics.Icon.large - SessionListMetrics.headerCircleCompact
    #expect(abs(box - stack - 3 * shrink) < 0.01, "stack \(stack), box \(box)")
  }

  @Test("list header: no minimum while the column is unmeasured")
  func headerMinWidthUnmeasured() {
    for voiceButton in [false, true] {
      let width = SessionListMetrics.headerMinWidth(
        columnWidth: 0, voiceButton: voiceButton, titleWidth: Self.title15, boxInset: 0)
      #expect(width == 0, "\(voiceButton)")
    }
  }

  /// Catches the circles pushing "AGENTS (N)" under the buttons: the size follows the title's measured width at the
  /// current text size and count. Four 44 pt circles do not fit a 320 pt iPad column beside "AGENTS (15)", so there
  /// they shrink to the compact size; three circles, or four in a phone's column, keep the full size. At the largest
  /// standard text size four full-size circles in a 340 pt column (a Mac) reached over the title's end, so they
  /// shrink. Beside a session the title stands one screen inset further in (`boxInset`), and the room counts from
  /// there, and full-size circles keep the full gear margin there: four beside "AGENTS (15)" shrink in a 340 pt
  /// column too, and three at the largest standard text size and four beside a one-digit count in a 320 pt one.
  /// Every target stays 44 pt wide or wider.
  @Test("list bar circles: full size while the title keeps its room, compact otherwise", arguments: [
    (CGFloat(320), false, title15, CGFloat(0), false), (320, true, title15, 0, true), (300, true, title15, 0, true),
    (402, true, title15, 0, false), (402, false, title15, 0, false), (340, true, title15, 0, false),
    (320, true, title9, 0, false), (340, true, title15Largest, 0, true), (320, false, title15Largest, 0, false),
    (320, false, title15, inBox, false), (340, true, title15, inBox, true), (320, true, title9, inBox, true),
    (320, false, title15Largest, inBox, true), (340, true, title15Largest, inBox, true),
  ])
  func headerCircle(column: CGFloat, voiceButton: Bool, title: CGFloat, boxInset: CGFloat, compact: Bool) {
    let bar = SessionListMetrics.headerBar(
      columnWidth: column, voiceButton: voiceButton, titleWidth: title, boxInset: boxInset)
    #expect(bar.circle == (compact ? SessionListMetrics.headerCircleCompact : ControlMetrics.Icon.large), "\(column)")
    #expect(SessionListMetrics.headerButtonWidth(circle: bar.circle) >= ControlMetrics.target, "\(column): target")
    // Compact exactly where full-size circles at their least margin leave the title less than the slack: the full
    // margin beside a session, the least the gear's centre allows in the stack.
    let leastMargin = boxInset > 0
      ? SessionListMetrics.headerGearMargin
      : SessionListMetrics.headerGearCentreMin - ControlMetrics.Icon.large / 2
    let least = SessionListMetrics.HeaderBar(
      circle: ControlMetrics.Icon.large, gearMargin: leastMargin, buttons: bar.buttons)
    let room = least.firstTarget(columnWidth: column) - boxInset - SessionListMetrics.headerTitleInset - title
    #expect((room >= SessionListMetrics.headerTitleSlack) != compact, "\(column): full size exactly when it fits")
  }

  /// Four buttons and "AGENTS (15)" at the largest standard text size, compact circles at the least margin: where
  /// "AGENTS (15)" ends against where the magnifier's target starts (a positive overlap: the title runs under it).
  /// A 340 pt column (a Mac) in the stack keeps the title clear; beside a session the title stands one screen inset
  /// further in and overlaps by 2 pt, and a 320 pt column overlaps by 14 pt in the stack and 22 pt beside a session.
  /// These overlaps are accepted: they occur only at the largest standard text size in the narrowest columns, and
  /// the circles keep their least size, gap and margin while the column keeps its width.
  @Test("list bar: the known overlaps of the title and the magnifier at the largest standard text size", arguments: [
    (CGFloat(340), CGFloat(0), CGFloat(-6)), (340, inBox, 2), (320, 0, 14), (320, inBox, 22),
  ])
  func titleAgainstTheMagnifier(column: CGFloat, boxInset: CGFloat, overlap: CGFloat) {
    let bar = SessionListMetrics.headerBar(
      columnWidth: column, voiceButton: true, titleWidth: Self.title15Largest, boxInset: boxInset)
    #expect(bar.circle == SessionListMetrics.headerCircleCompact)
    #expect(bar.gearMargin == SessionListMetrics.headerGearCentreMin - SessionListMetrics.headerCircleCompact / 2)
    let end = boxInset + SessionListMetrics.headerTitleInset + Self.title15Largest
    let first = bar.firstTarget(columnWidth: column)
    #expect(abs(end - first - overlap) < 0.01, "title end \(end), first target \(first)")
  }

  /// The list box's inset from the column's edge beside a session.
  static let inBox = ControlMetrics.Box.screenInset

  /// (column, voice button, title width, box inset, circle, gear margin).
  static let marginRows: [(CGFloat, Bool, CGFloat, CGFloat, CGFloat, CGFloat)] = {
    let full = ControlMetrics.Icon.large, compact = SessionListMetrics.headerCircleCompact
    let margin = SessionListMetrics.headerGearMargin
    // Four full-size circles at margin 0 start at 320 + 3 − 200; the title ends at 16 + width + 16.
    let oneDigit: CGFloat = 320 + 3 - 200 - 16 - title9 - 16
    return [
      (320, false, title15, 0, full, margin), (402, true, title15, 0, full, margin),
      (320, false, title15Largest, 0, full, 7.5), (320, true, title9, 0, full, oneDigit),
      (320, true, title15, 0, compact, margin), (300, true, title15, 0, compact, 3.5),
      (340, true, title15Largest, 0, compact, 3.5), (320, true, title15Largest, 0, compact, 3.5),
      // Beside a session the title ends one screen inset further in, and full-size circles keep the full margin.
      (320, false, title15, inBox, full, margin), (340, true, title15, inBox, compact, margin),
      (320, false, title15Largest, inBox, compact, 11.5), (320, true, title9, inBox, compact, margin),
      (320, true, title15, inBox, compact, 6.5),
      (340, true, title15Largest, inBox, compact, 3.5), (320, true, title15Largest, inBox, compact, 3.5),
    ]
  }()

  /// The gear circle stands `headerGearMargin` from the list box's edge while the title fits with it; where it does
  /// not, in the stack the margin gives way first, down to the least `headerGearCentreMin` allows, and the circles
  /// shrink only after. Beside a session the circles shrink first and only compact ones give the margin way, so the
  /// gear stays in line with the Inbox circle wherever compact circles fit at the full margin. The title's end counts
  /// from where the title stands: one screen inset further in beside a session. Four
  /// buttons at the largest standard text size in a 320 or 340 pt column end at compact circles at the least margin,
  /// the known overlaps that `titleAgainstTheMagnifier` pins.
  @Test("list bar: the gear's margin gives way before the circles", arguments: marginRows)
  func gearMargin(
    column: CGFloat, voiceButton: Bool, title: CGFloat, boxInset: CGFloat, circle: CGFloat, margin: CGFloat
  ) {
    let bar = SessionListMetrics.headerBar(
      columnWidth: column, voiceButton: voiceButton, titleWidth: title, boxInset: boxInset)
    #expect(bar.circle == circle, "\(column), \(title), \(boxInset): circle")
    #expect(abs(bar.gearMargin - margin) < 0.01, "\(column), \(title), \(boxInset): margin \(bar.gearMargin)")
    // The shift ends the gear's target half the gap past its circle, the circle `gearMargin` from the box's edge,
    // from where an iPad's column and a phone's bar end the group.
    let insets = [SessionListMetrics.headerBarTrailingInset] + [402, 420].map {
      SessionListMetrics.headerBarTrailingInsetPhone(columnWidth: $0)
    }
    for inset in insets {
      let targetEnd = column - inset + bar.shift(barInset: inset)
      #expect(abs(column - (targetEnd - SessionListMetrics.headerCircleGap / 2) - bar.gearMargin) < 0.01, "\(inset)")
    }
  }

  /// On a wide phone the bar's side margin is 20 pt, not 16: a fixed inset left "AGENTS (N)" 4 pt right of the filter
  /// row's track and the gear 4 pt further from the edge than the Inbox circle under it (iPhone Air, 420 pt).
  @Test("phone list bar: the title at its inset and the gear in line with the Inbox circle, narrow and wide phones")
  func phoneBarEdges() {
    for width: CGFloat in [402, 420, 440] {
      let barMargin = HeaderMetrics.phoneBarSideInset(columnWidth: width)
      #expect(barMargin - SessionListMetrics.headerTitleShiftPhone(columnWidth: width) == SessionListMetrics.headerTitleInset)
      let bar = SessionListMetrics.headerBar(
        columnWidth: width, voiceButton: true, titleWidth: Self.title15, boxInset: 0)
      let inset = SessionListMetrics.headerBarTrailingInsetPhone(columnWidth: width)
      // The bar ends its item `barMargin` before the edge; the shift moves the gear's target end, half a gap past
      // the circle, to the circle's margin.
      let circleEnd = width - barMargin + bar.shift(barInset: inset) - SessionListMetrics.headerCircleGap / 2
      #expect(abs(width - circleEnd - bar.gearMargin) < 0.01, "\(width)")
    }
  }

  @Test("list bar circles: full size at the full margin while the column is unmeasured")
  func headerCircleUnmeasured() {
    let bar = SessionListMetrics.headerBar(columnWidth: 0, voiceButton: true, titleWidth: Self.title15, boxInset: 0)
    #expect(bar.circle == ControlMetrics.Icon.large)
    #expect(bar.gearMargin == SessionListMetrics.headerGearMargin)
  }

  // MARK: Active only mode

  /// The chevron after the title at the default and the largest standard text size, measured on an iPad with iOS 27
  /// (`ListHeaderTitle.chevronWidth`, guarded against the drawn chevron by `SessionListLayoutTests`).
  static let chevron: CGFloat = 10.5
  static let chevronLargest: CGFloat = 16.5

  /// The width of a title in the monospaced eyebrow face: the measured "AGENTS (15)" per character.
  static func width(_ title: String, largest: Bool) -> CGFloat {
    (largest ? title15Largest : title15) / 11 * CGFloat(title.count)
  }

  /// Every column, button count, text size, box inset, language and digit count: the bar sizes its circles by the
  /// wider of "AGENTS (N)" and the mode's title, so the mode's title overlaps the magnifier no more than "AGENTS (N)"
  /// does today plus what it is wider, and where the chevron stands, the title, the gap and the chevron keep the full
  /// slack before the first target.
  @Test("Active only header: overlaps grow at most by the wider title, the chevron only where it keeps the slack", arguments: [
    CGFloat(320), 340, 402,
  ])
  func activeHeaderOverlaps(column: CGFloat) {
    for voiceButton in [false, true] {
      for largest in [false, true] {
        for boxInset in [CGFloat(0), Self.inBox] {
          for language in [CopyLanguage.en, .pl] {
            for (active, total) in [(1, 9), (5, 13), (12, 15), (99, 120), (100, 999)] {
              let agents = Self.width(UICopy.listTitle(count: total, language: language), largest: largest)
              let mode = Self.width(UICopy.listActiveTitle(count: active, language: language), largest: largest)
              let sizing = max(agents, mode)
              let today = SessionListMetrics.headerBar(
                columnWidth: column, voiceButton: voiceButton, titleWidth: agents, boxInset: boxInset
              ).firstTarget(columnWidth: column)
              let first = SessionListMetrics.headerBar(
                columnWidth: column, voiceButton: voiceButton, titleWidth: sizing, boxInset: boxInset
              ).firstTarget(columnWidth: column)
              func end(_ title: CGFloat) -> CGFloat { boxInset + SessionListMetrics.headerTitleInset + title }
              let row = "\(column) voice \(voiceButton) largest \(largest) box \(boxInset) \(language) \(active)/\(total)"
              #expect(
                end(mode) - first <= max(end(agents) - today, 0) + max(mode - agents, 0) + 0.01, "\(row)")
              let chevron = largest ? Self.chevronLargest : Self.chevron
              for (title, sized, target) in [(agents, agents, today), (mode, sizing, first)] {
                let fits = SessionListMetrics.headerChevronFits(
                  columnWidth: column, voiceButton: voiceButton, sizingWidth: sized, titleWidth: title,
                  chevronWidth: chevron, boxInset: boxInset)
                let room = target - (end(title) + SessionListMetrics.headerChevronGap + chevron)
                #expect(fits == (room >= SessionListMetrics.headerTitleSlack), "\(row): chevron exactly where it fits")
              }
            }
          }
        }
      }
    }
  }

  /// Where the chevron stands beside "AGENTS (15)" and, in the mode, "ACTIVE (5)" on the same bar: a phone's bar
  /// keeps room for it at every standard text size; a 320 pt iPad column beside three circles at the default size,
  /// not beside four, nor at the largest size. The mode's shorter title gains it in a 340 pt column beside four.
  @Test("list header chevron: where it stands", arguments: [
    (CGFloat(402), true, false, CGFloat(0), false, true), (402, true, true, 0, false, true),
    (402, false, true, 0, false, true), (320, false, false, 0, false, true), (320, false, false, inBox, false, true),
    (320, true, false, 0, false, false), (320, true, false, inBox, false, false), (320, false, true, 0, false, false),
    (340, true, true, inBox, false, false), (340, true, false, 0, false, false), (340, true, false, 0, true, true),
  ])
  func chevronFits(column: CGFloat, voiceButton: Bool, largest: Bool, boxInset: CGFloat, mode: Bool, fits: Bool) {
    let agents = largest ? Self.title15Largest : Self.title15
    #expect(SessionListMetrics.headerChevronFits(
      columnWidth: column, voiceButton: voiceButton, sizingWidth: agents, titleWidth: mode ? agents * 10 / 11 : agents,
      chevronWidth: largest ? Self.chevronLargest : Self.chevron, boxInset: boxInset) == fits)
  }

  @Test("list header chevron: none while the column is unmeasured")
  func chevronUnmeasured() {
    #expect(!SessionListMetrics.headerChevronFits(
      columnWidth: 0, voiceButton: false, sizingWidth: Self.title15, titleWidth: Self.title15,
      chevronWidth: Self.chevron, boxInset: 0))
  }
}
