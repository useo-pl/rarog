#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Nagłówek listy „AGENCI (N)" w wierszu paska. Właściciel: lista. Łączenie z serwerem mówi
// tylko karta w pasie banerów.
// Kontener listy (`SessionListView`) wpina tytuł w JEDEN element `.principal` paska, który zastępuje
// widoczny tytuł systemu; `.navigationTitle` zostaje dla przełącznika
// okien. Dwa osobne elementy (`.topBarLeading` i `.topBarTrailing`) dzielą pasek na połowy (zmierzone),
// a `.toolbar(removing: .title)` zdejmuje też element `.principal`. Nazwa tailnetu Maca
// stoi w sekcji „Mac" panelu stopki, obok obciążenia Maca.

/// Lewy róg paska listy: „AGENCI (N)" w stylu etykiety sekcji (`Eyebrow`). Zastępuje systemowy duży
/// tytuł: zajmuje osobny wiersz, a jego zwijanie przy przewijaniu haczy na iPhonie.
/// Pasek ma jedną, stałą wysokość.
struct ListHeaderTitle: View {
  let count: Int

  var body: some View {
    Text(UICopy.listTitle(count: count))
      .eyebrow(Palette.listHeaderInk)
      .lineLimit(1)
      .fixedSize()
      // Kapitaliki są tylko dla oka: czytnik słyszy „Agenci (9)" jako nagłówek sekcji.
      .accessibilityLabel(UICopy.listTitle(count: count))
      .accessibilityAddTraits(.isHeader)
      // Identyfikator dla testów i audytu: sufit pisma w pasku nawigacji daje system.
      .accessibilityIdentifier("list.title")
  }

  /// The title's width at `typeSize` on the text size path `flat`: the face, case and tracking of `body`
  /// (`Eyebrow.font`, uppercase, `Eyebrow.tracking` after every letter). The list bar sizes its circles and the
  /// gear's margin by it (`SessionListMetrics.headerBar`), in the title line and in the button group alike.
  /// The size is the plain text style's, as SwiftUI draws `.caption.monospaced()`: a monospaced face scaled by the
  /// style's metrics comes out smaller (17 pt against 18 pt at the largest standard size, iOS 27).
  static func width(count: Int, typeSize: DynamicTypeSize, flat: Bool) -> CGFloat {
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    let style = TextStyleScaling.font(
      Eyebrow.font.uiStyle, category: TextSizeCategory(typeSize), traits: traits, flat: flat)
    let size = style.pointSize
    let font = UIFont.monospacedSystemFont(ofSize: size, weight: UIFont.Weight(Eyebrow.font.weight ?? .regular))
    let text = UICopy.listTitle(count: count).uppercased(with: CopyLocale.current)
    return NSAttributedString(string: text, attributes: [.font: font, .kern: Eyebrow.tracking]).size().width
  }
}

/// The list bar's one `.principal` item: "AGENTS (N)" at the leading edge, in every state of the voice conversation
/// across sessions. It reads that conversation in its own body only for the room before New Session, where the
/// waveform glyph or the lit circle stands (`VoiceAgentSessionsListButton`), so a change of the state redraws this
/// line and not the list.
struct ListHeaderLine: View {
  let count: Int
  /// The list column's width (`ListColumnGeometry`).
  let columnWidth: CGFloat
  /// How far the list box stands in from the column's leading edge (`ControlMetrics.Box.screenInset` beside a
  /// session, 0 in the stack): the navigation bar keeps the column's width, so the title moves by it to stand
  /// `SessionListMetrics.headerTitleInset` inside the box.
  var boxInset: CGFloat = 0
  @Environment(\.voiceAgentSessionsFeed) private var feed
  @Environment(VoiceAgentSessionsConversation.self) private var owner: VoiceAgentSessionsConversation?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.textStyleFlat) private var flat

  var body: some View {
    let voiceButton = VoiceAgentSessionsListHeader.make(
      content: feed?.content, action: owner.map(VoiceAgentSessionsListAction.of)
    ).trailing != .none
    let titleWidth = ListHeaderTitle.width(count: count, typeSize: typeSize, flat: flat)
    // A wide phone's bar starts its item 20 pt from the edge; the title stands at `headerTitleInset` like the iPad's.
    let shift = (UIDevice.current.userInterfaceIdiom == .phone
      ? SessionListMetrics.headerTitleShiftPhone(columnWidth: columnWidth) : 0) - boxInset
    LeadingInBarSlot {
      HStack(spacing: 0) {
        ListHeaderTitle(count: count)
        Spacer(minLength: 0)
      }
      // Bez systemowego uchwytu pasek centrował ten element, kiedy mieścił się symetrycznie, i „AGENCI”
      // odjeżdżało od lewej krawędzi (16 → 69 pt). Minimum szersze niż miejsce symetryczne trzyma go przy lewej.
      // The minimum leaves room for the target of the waveform glyph or the lit circle while either stands.
      .frame(
        minWidth: SessionListMetrics.headerMinWidth(
          columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth, boxInset: boxInset),
        idealWidth: 2_000,
        maxWidth: .infinity)
    }
    .offset(x: -shift)
  }
}

/// Keeps the header line at the leading edge of the slot the navigation bar gives it, also when that slot is narrower
/// than the line's minimum. Some iPad launches keep a 78 pt slot although 134 pt stand free before the buttons, and
/// the bar's host centres content wider than itself, so "AGENTS" started 28 pt left of the slot, past the column's
/// edge. Asked for its smallest width (a zero
/// proposal) or its ideal one (none), the line answers as before, so the bar still sees the minimum; given a width,
/// it takes it and lets the line run on past the slot's trailing end, into the room before the buttons.
private struct LeadingInBarSlot: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let size = subviews.first?.sizeThatFits(proposal) ?? .zero
    guard let width = proposal.width, width > 0, width.isFinite else { return size }
    return CGSize(width: width, height: size.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let line = subviews.first else { return }
    let size = line.sizeThatFits(ProposedViewSize(width: bounds.width, height: bounds.height))
    line.place(
      at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading,
      proposal: ProposedViewSize(width: max(bounds.width, size.width), height: bounds.height))
  }
}

#endif
