#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// A tab of the project tab bar: the selection button, its label and mark, the plate and the press look. Owner:
// projects and tabs.

/// A tab: the state mark (a small square; a terminal has its glyph instead) and the label (mono); the
/// current one on the plate, with a bright, bold label. The current session or terminal tab adds the "×"
/// (`TabCloseButton`) after its selection button, in a room that every tab has and only the current one opens
/// (`TabCloseRoom`). The plate is one capsule under the label and the "×", outside the button's no-animation look,
/// drawn on every tab and shown on the current one, so it grows with the room while it opens; the selection button
/// keeps the tab's identifier, sentence and traits, so the "×" is an element of its own.
struct ProjectTabButton: View {
  let tab: ProjectTabModel
  let select: () -> Void
  /// The tab's "×" (`ProjectTabModel.closes`); `nil` on siblings and the invite.
  var close: TabCloseModel?
  var closePress: () -> Void = {}
  var closeBlur: () -> Void = {}
  /// The scrolling row of a compact width: the label stands whole up to its limit
  /// (`TabBarTerminals.scrollingLabel`), the row's only truncation.
  var labelLimited = false
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

  var body: some View {
    HStack(spacing: 0) {
      Button(action: select) {
        ProjectTabLabel(tab: tab, showsMark: differentiateWithoutColor, labelLimited: labelLimited)
      }
      .buttonStyle(TabPressStyle())
      .accessibilityLabel(tab.spoken)
      // The current tab opens the session search over every project (`HeaderTabsSlot.select`).
      .accessibilityHint(tab.tap == .search ? UICopy.searchTabHintRecent : "")
      .accessibilityAddTraits(tab.current ? .isSelected : [])
      .accessibilityIdentifier(tab.accessibilityId)
      TabCloseRoom(open: tab.closes) {
        if tab.closes, let close {
          TabCloseButton(model: close, press: closePress, blur: closeBlur)
            // In at once on the new current tab and out at once on the old one: the room's width moves, not the "×".
            .transition(.identity)
        }
      }
    }
    // The "×" takes the tab's height, which the label sets (44 pt, more in large text).
    .fixedSize(horizontal: false, vertical: true)
    .background {
      // The current tab's plate under the label and the "×". Every tab draws it, hidden on all but the current one,
      // so on a change of the current tab the plate already has a frame there: it lights up at once at the tab's
      // width before the change (where the pointer's hover plate stood) and grows with the room in the bar's
      // animation, in step with the items after it. Only its opacity stays out of the animation, so a new current tab
      // does not light up slowly. A plate inserted at the change has no frame to start from, so it would stand at its
      // final width from the first frame, under the next item.
      TabCurrentPlate()
        .animation(nil) { $0.opacity(tab.current ? 1 : 0) }
    }
  }
}

extension ProjectTabModel {
  /// Glif przed etykietą zakładki terminala i zaproszenia — zakładki sesji go nie mają.
  var glyph: String? {
    switch kind {
    case .session: nil
    case .terminal, .invite: "terminal"
    }
  }
}

/// Treść zakładki w celu dotyku 44 pt: kwadracik (terminal ma sam glif), przy
/// „Rozróżniaj bez koloru" także znak stanu, glif terminala i etykieta; bieżąca stoi na płytce.
struct ProjectTabLabel: View {
  let tab: ProjectTabModel
  /// Znak stanu przed etykietą stoi tylko przy systemowym „Rozróżniaj bez koloru":
  /// na co dzień stan niesie kolor kafelka albo kwadracika, a czytnik słyszy go w zdaniu zakładki
  /// (`tab.spoken`).
  let showsMark: Bool
  var labelLimited = false
  /// Wskaźnik nad zakładką (`TabPressStyle` przez `RarogHoverReader`).
  @Environment(\.rarogHovered) private var hovered

  var body: some View {
    ProjectTabLabelContent(tab: tab, showsMark: showsMark, hovered: hovered, labelLimited: labelLimited)
      // The frame gives up room down to the 44 pt target whatever its content, which past that runs out of the frame;
      // so the bar keeps room for the current tab's content (`ProjectTabLabelFloor`).
      .frame(minWidth: HeaderMetrics.tabTarget, minHeight: HeaderMetrics.tabTarget)
      .background {
        // The current tab's plate stands outside the label (`ProjectTabButton`), under its "×" too. A sibling under
        // the pointer gets the hover plate, without a rim, so it never reads as the current tab.
        if !tab.current && hovered {
          TabHoverPlate()
        }
      }
      .contentShape(Rectangle())
  }
}

/// The marks and the label of a tab with their insets, without the target's frame (`ProjectTabLabel`).
struct ProjectTabLabelContent: View {
  let tab: ProjectTabModel
  let showsMark: Bool
  var hovered = false
  /// The label cut to `TabBarTerminals.scrollingLabelLimit` characters (the compact bar's scrolling row).
  var labelLimited = false

  var body: some View {
    HStack(spacing: 4) {
      // Kwadracik stoi 6 pt przed etykietą: odstęp rzędu i 2 pt.
      switch tab.mark {
      case .square:
        TabStateSquare(tone: tab.tone)
          .padding(.trailing, 2)
      case .none:
        EmptyView()
      }
      if showsMark, let mark = StateGlyph.mark(tab.tone) {
        let color = PaletteTokens.tone(tab.tone)
        let alpha = TabTokens.markAlpha(tab.tone, current: tab.current)
        Image(systemName: mark)
          .appFont(.caption2.weight(.bold))
          .foregroundStyle(Color(uiColor: Palette.dynamic(
            dark: color.dark, light: color.light, darkAlpha: CGFloat(alpha.dark), lightAlpha: CGFloat(alpha.light))))
          .accessibilityHidden(true)
      }
      if let glyph = tab.glyph {
        Image(systemName: glyph)
          .appFont(glyphFont)
          .foregroundStyle(Color(uiColor: glyphInk))
          .accessibilityHidden(true)
      }
      if tab.showsLabel {
        Text(labelLimited ? TabBarTerminals.scrollingLabel(tab.label) : tab.label)
          .appFont(.caption.monospaced().weight(tab.current ? .semibold : .regular))
          .foregroundStyle(Color(uiColor: ink))
          .lineLimit(1)
      }
    }
    // Treść niżej w celu 44 pt, bliżej linii gita pod paskiem (`HeaderMetrics`).
    .offset(y: HeaderMetrics.tabLabelDrop)
    .padding(.leading, HeaderMetrics.tabLabelInset)
    // Before the "×" of the current tab the label gives up its trailing inset, so the selection button ends where the
    // "×" begins and shares no target with it; the "×" keeps its circle clear of the text.
    .padding(.trailing, tab.closes ? 0 : HeaderMetrics.tabLabelInset)
  }

  /// Glif obok etykiety jest drobny; samodzielny glif zaproszenia ma pismo etykiety.
  private var glyphFont: AppFont {
    tab.showsLabel ? .caption2.weight(tab.current ? .semibold : .regular) : .caption
  }

  /// Wygaszone zaproszenie nie ma osobnego atramentu, więc kontrast zostaje AA; od czynnego odróżnia je zdanie
  /// czytnika i odpowiedź na tap. Siostra pod wskaźnikiem bierze pełny tekst, jak `.sibling:hover` w PWA.
  private var ink: UIColor {
    tab.current || hovered ? Palette.text : Palette.muted2
  }

  /// The terminal glyph beside a label stays a step under the text: `muted` on the current tab and under the pointer,
  /// `muted2` on a sibling. The invitation's glyph is its whole content, so it takes the label's ink.
  private var glyphInk: UIColor {
    guard tab.showsLabel else { return ink }
    return tab.current || hovered ? Palette.muted : Palette.muted2
  }
}

/// The current tab's label at its smallest, out of sight: its content under a zero-width proposal, the text truncated
/// away, so what stays is what never shrinks: the insets, the state square and, under "Differentiate Without Color",
/// the state mark, at the text size. The bar keeps that much room for the current tab (`TabBarMinimums.currentTab`).
struct ProjectTabLabelFloor: View {
  let tab: ProjectTabModel
  let showsMark: Bool
  let measured: (CGFloat) -> Void

  var body: some View {
    ProjectTabLabelContent(tab: tab, showsMark: showsMark)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured($0) }
      .frame(width: 0, height: 0)
      .hidden()
      .accessibilityHidden(true)
      .allowsHitTesting(false)
  }
}

/// The current tab's plate: a capsule in the plate color with the flat rim of where you are (`selectedRowRim`),
/// `TabTokens.plateTopInset` under the top of the target and `plateBottomInset` over its bottom, its middle on the
/// label's axis.
struct TabCurrentPlate: View {
  var body: some View {
    Capsule(style: .continuous)
      .fill(Color(uiColor: Palette.tabPlate))
      .selectedRowRim(Capsule(style: .continuous))
      .padding(.top, TabTokens.plateTopInset)
      .padding(.bottom, TabTokens.plateBottomInset)
  }
}

/// The plate under the pointer on a sibling tab and on the note: `hoverFill` (`controlInk` at 4 %) without a rim, at
/// the current plate's place, so hover never reads as a selection.
struct TabHoverPlate: View {
  var body: some View {
    Capsule(style: .continuous)
      .fill(Color(uiColor: Palette.hoverFill))
      .padding(.top, TabTokens.plateTopInset)
      .padding(.bottom, TabTokens.plateBottomInset)
  }
}

/// Kwadracik stanu przed etykietą zakładki sesji: `TabTokens.square` — cisza neutralnie, każdy inny stan w kolorze
/// kropki z listy sesji.
/// Stoi zawsze, także w ciszy, żeby szerokość zakładki nie skakała przy zmianie stanu. Cichy jest półprzezroczysty,
/// więc na płytce bieżącej zostaje widoczny. A new state changes its color over `Motion.Move.stateColor`, after the
/// list's dot has started to change (a cross-fade under Reduce Motion). Czytnik go nie słyszy.
struct TabStateSquare: View {
  let tone: StatusTone
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let look = TabTokens.square(tone)
    RoundedRectangle(cornerRadius: TabTokens.squareRadius, style: .continuous)
      .fill(Color(uiColor: Palette.dynamic(
        dark: look.color.dark, light: look.color.light, darkAlpha: CGFloat(look.alpha.dark),
        lightAlpha: CGFloat(look.alpha.light))))
      .frame(width: TabTokens.squareSide, height: TabTokens.squareSide)
      // Inside the tab's no-animation look (`TabPressLook`): this animation is the square's own and wins there.
      .animation(Motion.animation(for: .stateColor, reduceMotion: reduceMotion), value: tone)
      .accessibilityHidden(true)
  }
}

/// Palec: delikatnie przygaszona zakładka, bez dodatkowego tła i bez skali. Prostokąt `surface2` pod
/// wciśniętą zakładką błyskałby przy każdym tapnięciu: zapalałby się na
/// ułamek sekundy, a wybór i tak przestawia płytkę i pismo. Wskaźnik: etykieta siostry w pełnym tekście na płytce
/// pod wskaźnikiem (`ProjectTabLabel` czyta `rarogHovered`); palec wskaźnika nie ma, więc tapnięcie jej nie zapala.
struct TabPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    RarogHoverReader { _ in
      TabPressLook(label: configuration.label, pressed: configuration.isPressed)
    }
  }
}

/// Wygląd zakładki pod palcem, wydzielony ze stylu, żeby test mógł go wyrenderować w obu stanach.
struct TabPressLook<Label: View>: View {
  let label: Label
  let pressed: Bool

  var body: some View {
    // Przygasza i wraca skokiem: przy płynnym powrocie krycia (0,2 s) nowo wybrana zakładka
    // „zapalałaby się” powoli razem z płytką.
    // Transakcja bez animacji obejmuje całą zakładkę: wybór (pismo, kolor, płytka) też bez animacji,
    // nawet gdy przełączenie przyjdzie w animowanej transakcji z zewnątrz.
    // The geometry group stands outside that transaction: the bar's animation still moves the tab as a whole (the
    // siblings slide when the current tab changes), while nothing inside it animates.
    label
      .opacity(pressed ? 0.7 : 1)
      .transaction { $0.animation = nil }
      .geometryGroup()
  }
}
#endif
