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

  /// Pasek listy bez systemowego uchwytu: nagłówek ma minimum większe niż miejsce symetryczne wokół środka
  /// paska (inaczej pasek go centrował, „AGENCI” od 69 pt zamiast 16), ale mieści się przed pierwszym przyciskiem.
  /// A minimum that reaches under the first button makes the bar push "AGENCI" past the column's left edge.
  /// The buttons are 44 pt targets 2 pt apart: the magnifier, the waveform of the voice conversation across sessions
  /// (only where that mode is offered), New Session and Settings, which ends 1.5 pt before the column's edge
  /// (measured on an iPad Pro 11", 320 pt column). The live position is guarded by `SplitChromeUITests`.
  @Test("list header at the leading edge: minimum from the column width, never under a button", arguments: [
    (CGFloat(320), false), (320, true), (402, false), (402, true), (460, false),
  ])
  func headerMinWidth(column: CGFloat, voiceButton: Bool) {
    let width = SessionListMetrics.headerMinWidth(columnWidth: column, voiceButton: voiceButton)
    let buttons = CGFloat(voiceButton ? 4 : 3)
    let firstButton = column - 1.5 - buttons * HeaderMetrics.iconTarget - (buttons - 1) * HeaderMetrics.iconSpacing
    #expect(16 + width <= firstButton - 8, "\(column): before the first button with a gap")
    // The room ends 8 pt before the first button; the bar centres the header only when it fits symmetrically.
    #expect(width > 2 * (firstButton - 8 - column / 2), "\(column): wider than the symmetric room")
  }

  @Test("list header: no minimum while the column is unmeasured")
  func headerMinWidthUnmeasured() {
    #expect(SessionListMetrics.headerMinWidth(columnWidth: 0) == 0)
    #expect(SessionListMetrics.headerMinWidth(columnWidth: 0, voiceButton: true) == 0)
  }
}
