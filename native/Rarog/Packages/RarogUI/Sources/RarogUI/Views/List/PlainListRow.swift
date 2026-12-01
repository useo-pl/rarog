#if os(iOS)
import SwiftUI
import UIKit

// The list row without the system background or separator: the selection plate, the pointer plate and the
// keyboard focus ring. Owner: list.

/// Wiersz agenta bez tła i bez kreski pod spodem. W stosie (iPhone, wąskie okno) styl `.sidebar` rysował zaokrągloną
/// kartę za wierszami
/// i kreski między nimi.
///
/// The selection plate is drawn here, like `.session-card--current` in the PWA: an achromatic rectangle with a 12 pt
/// radius like the app's standalone blocks. Beside the detail it marks the session open there (`surface2`); in the
/// stack it marks the last opened session and the agent row under a finger (see `ListRowHighlight`). The system capsule was sometimes blue on a device (a focused list), and a gray status
/// line disappeared on it. The row's own background replaces the system selection background.
///
/// Fokus klawiatury: systemowe halo komórki zdejmuje `ListCellFocusBridge` (rysowało niebieską
/// obwódkę wokół klikniętego agenta). Fokus na zaznaczonym wierszu wskazuje tło `surface2`, a na innym wierszu
/// — pierścień w atramencie tekstu, 2 pt jak `--focus-ring` w PWA, na tym samym prostokącie 12 pt co tło.
///
/// Wskaźnik: wiersz pod kursorem dostaje plamę zaznaczenia w połowie krycia
/// (`HoverTokens.agentRowAlpha`). Stan przychodzi od komórki
/// (`ListCellFocusBridge`), nie z treści wiersza: plama obejmuje wcięcia. Zaznaczenie wygrywa, pierścień fokusu
/// i `selectionFollowsFocus = false` bez zmian. A finger lights the full plate only on an agent row of the stacked
/// list, while the UIKit cell is highlighted.
///
/// Plama zaczyna się 8 pt od lewej krawędzi kolumny (`leadingInset`), choć komórka i treść już od 4 pt.
/// Drzewo dokłada w tle komórki oddech nad nagłówkiem (`topInset` — plama i pierścień
/// zaczynają się pod nim) i plamę agenta za prowadnicą (`leadingInset`). Samej prowadnicy w tle nie ma: tło
/// istniejących komórek lista odświeża z opóźnieniem, więc kreskę rysuje treść wiersza (`ProjectTreeGuide`).
struct PlainListRow: ViewModifier {
  let highlighted: Bool
  /// Oddech nad wierszem: część komórki, której plama nie obejmuje (nagłówek projektu, nie pierwszy na liście).
  var topInset: CGFloat = 0
  /// Lewy pas komórki bez plamy: zwykle `rowPlateInset` (plama 8 pt od kolumny, przy marginesie listy 4 pt), w wierszu
  /// agenta w drzewie więcej — prowadnica stoi w tym pasie, nie pod plamą.
  var leadingInset: CGFloat = SessionListMetrics.rowPlateInset
  /// Kotwica drzewa (`TreeListAnchor`): most komórki zgłasza jej kolekcję. Tylko wiersze drzewa; szkielet i pusta
  /// lista — `nil`.
  var anchor: TreeListAnchor?
  /// Plate colour outside a project card (the tree rows draw their plate in the card, `TreeCardMetrics.plate`).
  var plate: UIColor = Palette.surface2
  /// The row shows the plate while its cell is highlighted under a finger (stacked list, agent rows). The state comes
  /// from the UIKit cell (`ListCellFocusBridge`), so it waits for the collection's touch delay and goes out when the
  /// list starts to scroll.
  var pressFeedback = false
  /// The row's slice of its project's card (tree list). With it the card and the plate are drawn in the row content,
  /// which changes in the same transaction as the rows, not in the cell background, which the list redraws late.
  var card: TreeCardSlice?
  /// The cell insets of the row (`listRowInsets`), undone by the card's layers so they cover the whole cell.
  var cellInsets = EdgeInsets()
  /// The pointer lights the row (a row that cannot act now has no pointer plate).
  var pointerPlate = true
  /// The selection takes the control's on fill of this ground with the lit rim instead of the card's row plate (a
  /// card's unfolded terminals row); the geometry stays the card row's.
  var controlSelection: ControlGround?
  @State private var focused = false
  @State private var hovered = false
  @State private var pressed = false

  /// Grubość pierścienia fokusu (PWA: `--focus-ring: 2px solid var(--text)`).
  static let focusRingWidth: CGFloat = 2

  func body(content: Content) -> some View {
    if let card {
      inCard(content, card: card)
    } else {
      inBackground(content)
    }
  }

  /// The card slice and the row's plate behind the row's content, over the whole cell; the cell background stays
  /// clear. The plate stands 5 pt inside the card (`TreeCardMetrics.rowInset`) on every edge the slice rounds,
  /// concentric with its corner (`TreeCardMetrics.plateInsets`), and under `topInset`.
  private func inCard(_ content: Content, card: TreeCardSlice) -> some View {
    content
      .background { cardLayers(card) }
      .background(
        ListCellFocusBridge(
          onFocusChange: { focused = $0 }, onHoverChange: { hovered = $0 },
          onPressChange: pressFeedback ? { pressed = $0 } : nil, anchor: anchor)
          .accessibilityHidden(true))
      .listRowSeparator(.hidden)
      .listRowBackground(Color.clear)
  }

  /// The card slice and the plate over the whole cell.
  private func cardLayers(_ card: TreeCardSlice) -> some View {
    let insets = TreeCardMetrics.plateInsets(card)
    return ZStack(alignment: .topLeading) {
      card
      cardPlate(card)
        // A header's `topInset` is the gap its slice starts under; another row's is its own part above the plate.
        .padding(.top, max(insets.top, topInset + ListRowBackground.verticalInset))
        .padding(.bottom, insets.bottom)
        .padding(.leading, max(leadingInset, insets.leading))
        .padding(.trailing, insets.trailing)
    }
    .padding(EdgeInsets(
      top: -cellInsets.top, leading: -cellInsets.leading, bottom: -cellInsets.bottom,
      trailing: -cellInsets.trailing))
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  /// The selection (and a finger in the stack) gives the plate with its flat rim; the pointer a quieter plate without
  /// a rim (a header's quieter still); the keyboard focus a ring in the text ink.
  private func cardPlate(_ card: TreeCardSlice) -> some View {
    let shape = RoundedRectangle(cornerRadius: Radius.cardRow, style: .continuous)
    let selected = highlighted || (pressFeedback && pressed)
    return Group {
      if selected, let controlSelection {
        shape.fill(Color(uiColor: controlSelection.selected)).overlay(shape.selectionRimStroke())
      } else if selected {
        TreeCardRowPlate(
          fill: Color(uiColor: TreeCardMetrics.plate(active: card.active, besideDetail: card.besideDetail)), rim: true)
      } else if hovered, pointerPlate {
        TreeCardRowPlate(
          fill: Color(uiColor: TreeCardMetrics.hover(
            active: card.active, besideDetail: card.besideDetail, header: card.role.roundsTop)),
          rim: false)
      } else {
        Color.clear
      }
    }
    .overlay {
      if ListRowHighlight.showsFocusRing(focused: focused, highlighted: highlighted) {
        shape.strokeBorder(Color(uiColor: Palette.text), lineWidth: Self.focusRingWidth)
      }
    }
  }

  private func inBackground(_ content: Content) -> some View {
    content
      .background(
        ListCellFocusBridge(
          onFocusChange: { focused = $0 }, onHoverChange: { hovered = $0 },
          onPressChange: pressFeedback ? { pressed = $0 } : nil, anchor: anchor)
          .accessibilityHidden(true))
      .listRowSeparator(.hidden)
      .listRowBackground(
        ListRowBackground(
          highlighted: highlighted,
          hovered: hovered,
          focusRing: ListRowHighlight.showsFocusRing(focused: focused, highlighted: highlighted),
          topInset: topInset, leadingInset: leadingInset,
          plate: plate, pressed: pressFeedback && pressed)
      )
  }
}

/// Tło wiersza listy: plama zaznaczenia `surface2` (pod wskaźnikiem w połowie krycia) i pierścień fokusu
/// klawiatury, achromatycznie. Plama zostawia po 1 pt u góry i u dołu wiersza, więc plamy sąsiednich wierszy
/// (zaznaczony i ten pod wskaźnikiem) dzielą 2 pt przerwy zamiast się stykać.
struct ListRowBackground: View {
  let highlighted: Bool
  var hovered = false
  let focusRing: Bool
  /// Oddech nad plamą (nagłówek projektu w drzewie): plama i pierścień zaczynają się pod nim.
  var topInset: CGFloat = 0
  /// Pas z lewej bez plamy i pierścienia (wiersz agenta w drzewie: plama zaczyna się za prowadnicą).
  var leadingInset: CGFloat = 0
  /// Plate colour (`PlainListRow.plate`).
  var plate: UIColor = Palette.surface2
  /// A finger is down on the row (stacked list): the full plate, a background change only, never geometry.
  var pressed = false

  /// Pół przerwy między plamami sąsiednich wierszy.
  static let verticalInset: CGFloat = 1

  var body: some View {
    plateShape
      .padding(.top, Self.verticalInset + topInset)
      .padding(.bottom, Self.verticalInset)
      .padding(.leading, leadingInset)
      .accessibilityHidden(true)
  }

  private var plateShape: some View {
    RoundedRectangle.block
      .fill(fill)
      .overlay {
        if focusRing {
          RoundedRectangle.block.strokeBorder(Color(uiColor: Palette.text), lineWidth: PlainListRow.focusRingWidth)
        }
      }
  }

  /// The selection and the finger give the full plate; the pointer gives half of `surface2` in either column
  /// (`HoverTokens.agentRow`).
  private var fill: Color {
    if highlighted || pressed { return Color(uiColor: plate) }
    return hovered ? Color(uiColor: Palette.surface2).opacity(HoverTokens.agentRowAlpha) : .clear
  }
}
#endif
