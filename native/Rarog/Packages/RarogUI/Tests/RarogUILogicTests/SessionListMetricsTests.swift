import CoreGraphics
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
      columnWidth: column, voiceButton: voiceButton, titleWidth: Self.title15)
    let buttons = CGFloat(voiceButton ? 4 : 3)
    let circle = SessionListMetrics.headerCircle(
      columnWidth: column, voiceButton: voiceButton, titleWidth: Self.title15)
    let firstButton = column - SessionListMetrics.headerBarTrailingInset
      - buttons * SessionListMetrics.headerButtonWidth(circle: circle)
    #expect(16 + width <= firstButton - 8, "\(column): before the first button with a gap")
    // The room ends 8 pt before the first button; the bar centres the header only when it fits symmetrically.
    #expect(width > 2 * (firstButton - 8 - column / 2), "\(column): wider than the symmetric room")
  }

  @Test("list header: no minimum while the column is unmeasured")
  func headerMinWidthUnmeasured() {
    #expect(SessionListMetrics.headerMinWidth(columnWidth: 0, voiceButton: false, titleWidth: Self.title15) == 0)
    #expect(SessionListMetrics.headerMinWidth(columnWidth: 0, voiceButton: true, titleWidth: Self.title15) == 0)
  }

  /// Catches the circles pushing "AGENTS (N)" under the buttons: the size follows the title's measured width at the
  /// current text size and count. Four 44 pt circles do not fit a 320 pt iPad column beside "AGENTS (15)", so there
  /// they shrink to the compact size; three circles, or four in a phone's column, keep the full size. At the largest
  /// standard text size four full-size circles in a 340 pt column (a Mac) reached over the title's end, so they
  /// shrink. Every target stays 44 pt wide or wider.
  @Test("list bar circles: full size while the title keeps its room, compact otherwise", arguments: [
    (CGFloat(320), false, title15, false), (320, true, title15, true), (300, true, title15, true),
    (402, true, title15, false), (402, false, title15, false), (340, true, title15, false),
    (320, true, title9, false), (340, true, title15Largest, true), (320, false, title15Largest, false),
  ])
  func headerCircle(column: CGFloat, voiceButton: Bool, title: CGFloat, compact: Bool) {
    let bar = SessionListMetrics.headerBar(columnWidth: column, voiceButton: voiceButton, titleWidth: title)
    #expect(bar.circle == (compact ? SessionListMetrics.headerCircleCompact : ControlMetrics.Icon.large), "\(column)")
    #expect(SessionListMetrics.headerButtonWidth(circle: bar.circle) >= ControlMetrics.target, "\(column): target")
    // Compact exactly where full-size circles at the least margin leave the title less than the slack.
    let least = SessionListMetrics.HeaderBar(
      circle: ControlMetrics.Icon.large,
      gearMargin: SessionListMetrics.headerGearCentreMin - ControlMetrics.Icon.large / 2, buttons: bar.buttons)
    let room = least.firstTarget(columnWidth: column) - SessionListMetrics.headerTitleInset - title
    #expect((room >= SessionListMetrics.headerTitleSlack) != compact, "\(column): full size exactly when it fits")
  }

  /// The overlap case: a Mac, a 340 pt column, four buttons, 15 sessions, the largest standard text size. With 44 pt
  /// circles the magnifier's target started at 141.5 pt and "AGENTS (15)" ended at 149.5 pt.
  @Test("list bar: the title ends before the magnifier's target at the largest text size in a 340 pt column")
  func titleClearOfTheMagnifier() {
    let bar = SessionListMetrics.headerBar(columnWidth: 340, voiceButton: true, titleWidth: Self.title15Largest)
    let end = SessionListMetrics.headerTitleInset + Self.title15Largest
    let first = bar.firstTarget(columnWidth: 340)
    #expect(end <= first, "title end \(end), first target \(first)")
  }

  /// (column, voice button, title width, circle, gear margin).
  static let marginRows: [(CGFloat, Bool, CGFloat, CGFloat, CGFloat)] = {
    let full = ControlMetrics.Icon.large, compact = SessionListMetrics.headerCircleCompact
    let margin = SessionListMetrics.headerGearMargin
    // Four full-size circles at margin 0 start at 320 + 3 − 200; the title ends at 16 + width + 16.
    let oneDigit: CGFloat = 320 + 3 - 200 - 16 - title9 - 16
    return [
      (320, false, title15, full, margin), (402, true, title15, full, margin),
      (320, false, title15Largest, full, 7.5), (320, true, title9, full, oneDigit),
      (320, true, title15, compact, margin), (300, true, title15, compact, 3.5),
      (340, true, title15Largest, compact, 3.5), (320, true, title15Largest, compact, 3.5),
    ]
  }()

  /// The gear circle stands `headerGearMargin` from the list box's edge while the title fits with it; where it does
  /// not, the margin gives way first, down to the least `headerGearCentreMin` allows, and the circles shrink only
  /// after. A 320 pt column with four buttons at the largest standard text size overlaps the title by ~14 pt even
  /// with compact circles at the least margin; the column does not widen and the title does not shrink for it, so
  /// the last row pins that known overlap.
  @Test("list bar: the gear's margin gives way before the circles", arguments: marginRows)
  func gearMargin(column: CGFloat, voiceButton: Bool, title: CGFloat, circle: CGFloat, margin: CGFloat) {
    let bar = SessionListMetrics.headerBar(columnWidth: column, voiceButton: voiceButton, titleWidth: title)
    #expect(bar.circle == circle, "\(column), \(title): circle")
    #expect(abs(bar.gearMargin - margin) < 0.01, "\(column), \(title): margin \(bar.gearMargin)")
    // The shift ends the gear's target half the gap past its circle, the circle `gearMargin` from the box's edge,
    // from where an iPad's column and a phone's bar end the group.
    for inset in [SessionListMetrics.headerBarTrailingInset, SessionListMetrics.headerBarTrailingInsetPhone] {
      let targetEnd = column - inset + bar.shift(barInset: inset)
      #expect(abs(column - (targetEnd - SessionListMetrics.headerCircleGap / 2) - bar.gearMargin) < 0.01, "\(inset)")
    }
  }

  @Test("list bar circles: full size at the full margin while the column is unmeasured")
  func headerCircleUnmeasured() {
    let bar = SessionListMetrics.headerBar(columnWidth: 0, voiceButton: true, titleWidth: Self.title15)
    #expect(bar.circle == ControlMetrics.Icon.large)
    #expect(bar.gearMargin == SessionListMetrics.headerGearMargin)
  }
}
