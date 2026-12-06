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

/// Lewy róg paska listy: „AGENCI (N)" w stylu etykiety sekcji (`Eyebrow`), in the Active only mode "ACTIVE (N)"
/// (``RarogNavigation/listHeaderTitle(_:)``). Zastępuje systemowy duży tytuł: zajmuje osobny wiersz, a jego zwijanie
/// przy przewijaniu haczy na iPhonie. Pasek ma jedną, stałą wysokość. The text only: the menu around it
/// (`ListHeaderLine`) carries the VoiceOver label and the identifier.
struct ListHeaderTitle: View {
  let text: String

  init(text: String) { self.text = text }

  init(count: Int) { self.init(text: UICopy.listTitle(count: count)) }

  var body: some View {
    Text(text)
      .eyebrow(Palette.listHeaderInk)
      .lineLimit(1)
      .fixedSize()
  }

  /// The title's width at `typeSize` on the text size path `flat`: the face, case and tracking of `body`
  /// (`Eyebrow.font`, uppercase, `Eyebrow.tracking` after every letter). The list bar sizes its circles and the
  /// gear's margin by it (`SessionListMetrics.headerBar`), in the title line and in the button group alike.
  /// The size is the plain text style's, as SwiftUI draws `.caption.monospaced()`: a monospaced face scaled by the
  /// style's metrics comes out smaller (17 pt against 18 pt at the largest standard size, iOS 27).
  static func width(text: String, typeSize: DynamicTypeSize, flat: Bool) -> CGFloat {
    let font = font(typeSize: typeSize, flat: flat)
    let shown = text.uppercased(with: CopyLocale.current)
    return NSAttributedString(string: shown, attributes: [.font: font, .kern: Eyebrow.tracking]).size().width
  }

  static func width(count: Int, typeSize: DynamicTypeSize, flat: Bool) -> CGFloat {
    width(text: UICopy.listTitle(count: count), typeSize: typeSize, flat: flat)
  }

  /// The width of the menu's chevron after the title (`Chevron`): the symbol at the title's font, small scale.
  static func chevronWidth(typeSize: DynamicTypeSize, flat: Bool) -> CGFloat {
    let configuration = UIImage.SymbolConfiguration(font: font(typeSize: typeSize, flat: flat), scale: .small)
    return UIImage(systemName: Chevron.symbol, withConfiguration: configuration)?.size.width ?? 0
  }

  private static func font(typeSize: DynamicTypeSize, flat: Bool) -> UIFont {
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    let style = TextStyleScaling.font(
      Eyebrow.font.uiStyle, category: TextSizeCategory(typeSize), traits: traits, flat: flat)
    return UIFont.monospacedSystemFont(ofSize: style.pointSize, weight: UIFont.Weight(Eyebrow.font.weight ?? .regular))
  }

  /// The chevron after the title that says a tap opens the menu: the title's face and ink, small scale.
  struct Chevron: View {
    static let symbol = "chevron.down"

    var body: some View {
      Image(systemName: Self.symbol)
        .appFont(Eyebrow.font)
        .imageScale(.small)
        .foregroundStyle(Color(uiColor: Palette.listHeaderInk))
        .fixedSize()
    }
  }
}

/// The list bar's one `.principal` item: "AGENTS (N)" at the leading edge, in every state of the voice conversation
/// across sessions. The title opens a menu that chooses between all sessions and the Active only mode; a chevron
/// after it says so where it fits (`SessionListMetrics.headerChevronFits`), so the bar keeps the circles and margins
/// the title alone gives. It reads that conversation in its own body only for the room before New Session, where the
/// waveform glyph or the lit circle stands (`VoiceAgentSessionsListButton`), so a change of the state redraws this
/// line and not the list.
struct ListHeaderLine: View {
  /// What the title says and VoiceOver hears (``RarogNavigation/listHeaderTitle(_:)``).
  let title: ListHeaderTitleText
  /// The menu's choice and counts.
  let mode: ListModeMenu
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
    let titleWidth = ListHeaderTitle.width(text: title.sizing, typeSize: typeSize, flat: flat)
    let chevron = SessionListMetrics.headerChevronFits(
      columnWidth: columnWidth, voiceButton: voiceButton, sizingWidth: titleWidth,
      titleWidth: ListHeaderTitle.width(text: title.shown, typeSize: typeSize, flat: flat),
      chevronWidth: ListHeaderTitle.chevronWidth(typeSize: typeSize, flat: flat), boxInset: boxInset)
    // A wide phone's bar starts its item 20 pt from the edge; the title stands at `headerTitleInset` like the iPad's.
    let shift = (UIDevice.current.userInterfaceIdiom == .phone
      ? SessionListMetrics.headerTitleShiftPhone(columnWidth: columnWidth) : 0) - boxInset
    LeadingInBarSlot {
      HStack(spacing: 0) {
        ListModeMenuButton(title: title, mode: mode, chevron: chevron)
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

/// The header menu's choice: the Active only mode on or off, the counts beside both options and the way to switch.
struct ListModeMenu {
  let hidesIdle: Bool
  /// Every session (the All Sessions option).
  let total: Int
  /// The sessions the mode keeps (`AppState.listActiveCount`).
  let active: Int
  let choose: (Bool) -> Void
}

/// The list bar's title as a system menu: "All Sessions · N" and "Active Only · N" with its second line, the
/// current choice checked. One VoiceOver element, a header, labelled as the title is spoken.
private struct ListModeMenuButton: View {
  let title: ListHeaderTitleText
  let mode: ListModeMenu
  let chevron: Bool

  var body: some View {
    Menu {
      // Two toggles as one choice: the menu checks the current one, and a toggle's second text is the option's
      // subtitle (an inline picker drops it). Turning the current option off changes nothing.
      Toggle(isOn: Binding(get: { !mode.hidesIdle }, set: { on in if on { mode.choose(false) } })) {
        Text(UICopy.listModeAll(count: mode.total))
      }
      Toggle(isOn: Binding(get: { mode.hidesIdle }, set: { on in if on { mode.choose(true) } })) {
        Text(UICopy.listModeActive(count: mode.active))
        Text(UICopy.listModeActiveSubtitle)
      }
    } label: {
      HStack(spacing: SessionListMetrics.headerChevronGap) {
        ListHeaderTitle(text: title.shown)
        if chevron { ListHeaderTitle.Chevron() }
      }
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .accessibilityLabel(title.spoken)
    .accessibilityAddTraits(.isHeader)
    // Identyfikator dla testów i audytu: sufit pisma w pasku nawigacji daje system.
    .accessibilityIdentifier("list.title")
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
