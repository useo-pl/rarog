#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Pasek zakładek projektu w nagłówku sesji i terminala. Właściciel: projekty
// i zakładki.

/// One row: the current session's tab (on a terminal the project's last session, kept so a tap goes back to it), the
/// chip with the project's other sessions ("●● +N", `SiblingsChip`), a line, the terminals by slot (or one
/// invitation), then the note and "+" with the menu "New Session / New Terminal" (`TabBarTerminals`). A session tab's
/// state is the color of the square before its label (`TabStateSquare`, `TabTokens`); a terminal has its glyph and
/// name. "You are here" is the plate under the current tab (a capsule with a flat rim) and its bright, bold label. The
/// Cmd+1…9 digits stand in the rows of the project's window, which the chip opens; the numbering
/// keeps the bar's order with every session (`RarogNavigation.stripTabs`).
///
/// On a compact width (the phone, a narrow window) and on a phone at any width (`TabBarTerminals.scrolls`) the whole
/// row scrolls sideways (`ProjectTabScrollRow`): every
/// terminal stands as a tab, each label whole up to `TabBarTerminals.scrollingLabelLimit` characters, and the note and
/// "+" scroll at its end. On an iPad at a regular width the row never scrolls: narrower than every item's smallest width
/// (`TabBarMinimums`) the terminals other than the current one fold into their chip, which opens their menu, and when
/// the row runs out of room the labels truncate, the current session's last; a session kept beside the current
/// terminal gives up its room like the terminals, so the current terminal keeps its label. On both, a change of the
/// current tab within the row (between terminals, between a kept session and a terminal) moves the room for the "×"
/// from the old tab to the new one (`TabCloseRoomMotion`); any other change switches at once.
struct ProjectTabBar: View {
  let tabs: [ProjectTabModel]
  /// Zdanie blokady zakładania (`nil` = wolno; lista z pamięci podręcznej też blokuje) — „Nowa sesja"
  /// zostaje klikalna, a tap mówi dlaczego (`RarogNavigation.createSession`); czytnik słyszy to zdanie
  /// w nazwie „+".
  let addBlocked: String?
  let addBusy: Bool
  /// „Nowy terminal" w menu „+" — wygaszony, gdy serwer nie zna terminala (`termEnabled: false`).
  let terminalAvailable: Bool
  /// Kreska pod paskiem — tylko gdy pasek jest ostatnim rzędem nagłówka (linii statusu pod nim nie ma) i nie stoi
  /// pod nim terminal. Między paskiem a linią statusu kreski nie ma, nad
  /// terminalem też nie.
  let divider: Bool
  /// Notatka projektu: element za terminalami, przed „+"; `nil` = serwer notatek nie ma.
  var note: NoteTabModel?
  /// Klawiatura sprzętowa (dymek notatki pokazuje „⌘J" przy „Edytuj").
  var hardwareKeyboard = false
  /// Dyktowanie dostępne (mikrofon w dymku notatki).
  var voice = false
  /// The "×" of the current session or terminal tab (`RarogNavigation.tabClose`); it stands only in the tab it belongs
  /// to.
  var close: TabCloseModel?
  var closePress: (TabCloseModel) -> Void = { _ in }
  var closeBlur: () -> Void = {}
  /// The window of the project's tabs stands: the siblings chip in its open look.
  var windowOpen = false
  let select: (ProjectTabModel) -> Void
  /// A tap on the siblings chip: the window of the project's tabs (`HeaderTabsSlot.openProjectWindow`).
  let openWindow: () -> Void
  let addSession: () -> Void
  let addTerminal: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The tab identifiers of the last layout, so a change can tell a new current tab from a changed list.
  @State private var laidOutIds: [String] = []
  /// A compact width (the phone, a narrow window) scrolls the row sideways.
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// The current tab's frame in the scrolling row (compact width only).
  @State private var currentFrame: TabBarCurrentFrame?
  /// The width offered to the bar (the session column's); 0 until the first layout.
  @State private var barWidth: CGFloat = 0
  /// The siblings chip as laid out: it never shrinks, and folding the terminals does not change it.
  @State private var siblingsChipWidth: CGFloat = 0
  /// The note and "+" as laid out: they never shrink, and their glyphs grow with the text size past the 44 pt targets.
  @State private var trailingWidth: CGFloat = 0
  /// "Differentiate Without Color": the current tab's label draws its state mark, which does not shrink.
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
  /// The current tab's label at its smallest (`ProjectTabLabelFloor`); 0 until measured.
  @State private var currentLabelFloor: CGFloat = 0

  /// The row scrolls sideways: a compact width, or a phone at any width.
  private var scrolls: Bool {
    TabBarTerminals.scrolls(compactWidth: sizeClass == .compact, phone: PopoverLayout.sheetBar)
  }

  /// The row's tabs, the sessions behind the siblings chip and the folded terminals (`TabBarTerminals`).
  private var row: TabBarTerminals {
    TabBarTerminals(tabs, compact: scrolls, width: barWidth, minimums: minimums)
  }

  /// The items' smallest widths: a tab's 44 pt target, down to which its frame gives up room (`ProjectTabBarTests`),
  /// the current tab's label at its smallest with the room of its "×", the siblings chip as laid out, and the note
  /// with "+" as laid out.
  private var minimums: TabBarMinimums {
    let target = HeaderMetrics.tabTarget
    return TabBarMinimums(
      tab: target,
      currentTab: TabBarMinimums.currentTab(label: currentLabelFloor, target: target, close: TabTokens.closeTarget),
      siblingsChip: max(target, siblingsChipWidth),
      trailing: max((note == nil ? 1 : 2) * target, trailingWidth), separator: TabBarSeparator.width,
      spacing: Self.spacing,
      insets: 2 * sideInset)
  }

  /// The bar's side inset for its size class and measured width.
  private var sideInset: CGFloat {
    HeaderMetrics.tabBarSideInset(compact: sizeClass == .compact, columnWidth: barWidth)
  }

  private var tabIds: [String] { row.tabs.map(\.id) }

  private var currentId: String? { row.tabs.first(where: \.current)?.id }

  /// The animation of a change of the current tab; `nil` (a jump) when the list changes with it and under the system
  /// "Reduce Motion". The body reads it before `laidOutIds` catches up with the new list.
  private var roomAnimation: Animation? {
    switch TabCloseRoomMotion(reduceMotion: reduceMotion, tabsBefore: laidOutIds, tabsAfter: tabIds) {
    case .jump: nil
    case let .slide(duration): .easeOut(duration: duration)
    }
  }

  var body: some View {
    let row = row
    return Group {
      if scrolls {
        ProjectTabScrollRow(
          spacing: Self.spacing, sideInset: sideInset, currentId: currentId, animation: roomAnimation,
          current: currentFrame.flatMap { $0.id == currentId ? $0 : nil }
        ) {
          items(row)
        }
      } else {
        HStack(spacing: Self.spacing) {
          items(row)
          Spacer(minLength: 0)
        }
        // Only a change of the current tab within the same row moves it: other changes switch at once.
        .animation(roomAnimation, value: currentId)
        // Beside the list the first tab's content on the header's shared inset (16 pt); at a compact width the
        // scrolling row starts with the first tab's target on the bar's margin (`HeaderMetrics.tabBarSideInset`).
        .padding(.horizontal, sideInset)
      }
    }
    // Measured on the tabs as given, never on the row on screen, so the fold does not feed back into it.
    .background {
      if let current = tabs.first(where: \.closes) {
        ProjectTabLabelFloor(tab: current, showsMark: differentiateWithoutColor) { currentLabelFloor = $0 }
      }
    }
    // The bar's width is the width offered to it: clamped on both sides, this frame reports that width also while the
    // row's minimums run past it, so the measure never follows the row it decides (`TabBarTerminals`). On a compact
    // width it is the scrolling row's visible width, never the row's own, so a long row does not change the inset.
    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
    .onAppear { laidOutIds = tabIds }
    .onChange(of: tabIds) { laidOutIds = tabIds }
    // Wysokość z treści (≥ 44 pt z celów dotyku): sztywne 44 pt ucinało etykiety w piśmie dostępności.
    .fixedSize(horizontal: false, vertical: true)
    .background(Color(uiColor: Palette.background))
    .overlay(alignment: .bottom) {
      if divider {
        Rectangle().fill(Color(uiColor: Palette.border)).frame(height: 1)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(UICopy.tabsLabel)
    .accessibilityIdentifier("tabs.bar")
  }

  /// The row's items in the bar's order: the session tabs, the siblings chip, the line, the terminals (or their chip
  /// on a regular width), then the note and "+".
  @ViewBuilder private func items(_ row: TabBarTerminals) -> some View {
    ForEach(row.tabs.filter { $0.kind == .session }) { tab in
      tabButton(tab)
        // The current session's label truncates last: the terminals give up their room first. A kept session (a
        // terminal is current) has no such right: a long name of it would squeeze the current terminal's label.
        .layoutPriority(tab.current ? 1 : 0)
    }
    if let chip = TabSiblingsChip(row.siblings) {
      SiblingsChip(chip: chip, open: windowOpen, action: openWindow)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { siblingsChipWidth = $0 }
    }
    if row.separator {
      TabBarSeparator()
    }
    ForEach(row.tabs.filter { $0.kind != .session }) { tab in
      tabButton(tab)
    }
    if !row.folded.isEmpty {
      TerminalsChip(terminals: row.folded, select: select)
        // The chip takes its room before the session's label: beside a long current tab the label truncates, not
        // the count. Only a row too narrow for both still squeezes it, so "+" stays inside the column.
        .layoutPriority(2)
    }
    // The note and "+" stand without the bar's gap: their glyphs are much narrower than their 44 pt targets, so the
    // targets themselves give the air. With the 8 pt gap "+" would stand farther from the note than the note from
    // the last tab (~39 against ~34 pt); without it both gaps between the glyphs are ~33 pt.
    HStack(spacing: 0) {
      if let note {
        NoteTabButton(model: note, hardwareKeyboard: hardwareKeyboard, voice: voice)
      }
      addMenu
    }
    .layoutPriority(2)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trailingWidth = $0 }
  }

  private func tabButton(_ tab: ProjectTabModel) -> some View {
    ProjectTabButton(
      tab: tab, select: { select(tab) },
      close: close.flatMap { $0.stands(in: tab) ? $0 : nil },
      closePress: { if let close { closePress(close) } }, closeBlur: closeBlur,
      labelLimited: scrolls)
      .id(tab.id)
      // A tab that comes or goes does it at once; only the others' places follow in the animation.
      .transition(.identity)
      // The scrolling row brings the current tab with its "×" into view (`ProjectTabScrollRow`).
      .onGeometryChange(for: CGRect?.self) { proxy in
        scrolls && tab.current ? proxy.frame(in: .named(TabBarCurrentFrame.space)) : nil
      } action: { frame in
        if let frame { currentFrame = TabBarCurrentFrame(id: tab.id, frame: frame) }
      }
  }

  /// „+" jako menu („natywnie lepiej": zamiast ukrytego przytrzymania z PWA).
  private var addMenu: some View {
    // Wskaźnik czyta widok NAD menu, nie etykieta. Z odczytem w etykiecie `Menu` płytka na iPadzie się nie zapalała,
    // a przy notatce i zakładkach, zwykłych przyciskach SwiftUI, tak. Prawdopodobna przyczyna (nie
    // zmierzona: XCUITest nie umie najechać kursorem na iPadzie): etykietę menu system stawia w przycisku UIKit.
    // A small circle of the control color in the 44 pt target; under the pointer the glyph in the full text, the fill
    // stays, like a round icon button.
    RarogHoverReader(enabled: !addBusy) { hovered in
      Menu {
        Button(UICopy.newSessionTitle, systemImage: "bubble.left", action: addSession)
          .accessibilityIdentifier("tabs.add.session")
        Button(UICopy.newTerminal, systemImage: "terminal", action: addTerminal)
          .disabled(!terminalAvailable)
          .accessibilityIdentifier("tabs.add.terminal")
      } label: {
        ZStack {
          if addBusy {
            ProgressView().controlSize(.small)
          } else {
            Image(systemName: "plus")
              .appFont(.caption.weight(.semibold))
          }
        }
        .foregroundStyle(Color(uiColor: hovered ? Palette.text : (addBlocked == nil ? Palette.muted : Palette.idleInk)))
        .frame(width: TabTokens.addDiameter, height: TabTokens.addDiameter)
        .background(Circle().fill(Color(uiColor: Palette.ctlColumn)))
        // W osi etykiet zakładek, które stoją `tabLabelDrop` niżej środka celu.
        .offset(y: HeaderMetrics.tabLabelDrop)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .disabled(addBusy)
      .accessibilityLabel(addBusy ? UICopy.newSessionBusy : (addBlocked ?? UICopy.newTabMenu))
      .accessibilityIdentifier("tabs.add")
      // Podpowiedź na menu, nie na etykiecie (ten sam powód co odczyt wskaźnika wyżej); wiersz na pozycję menu. Bez
      // gestu naciśnięcia obok menu: otwarcie menu zdejmuje kursor z przycisku, a z nim dymek.
      .shortcutTip(
        lines: [ShortcutTipLine(UICopy.newSessionTitle, .newSession), ShortcutTipLine(UICopy.newTerminal, .newTerminal)],
        pressGesture: false)
    }
  }

  private static let spacing: CGFloat = 8
}

/// The line between the project's sessions and its terminals: 1 pt of `controlInk` at `TabTokens.separatorAlpha`,
/// `TabTokens.separatorHeight` high on the label's axis. Decoration, hidden from the screen reader.
struct TabBarSeparator: View {
  static let width: CGFloat = 1

  var body: some View {
    Rectangle()
      .fill(Color(uiColor: Palette.neutral(TabTokens.separatorAlpha)))
      .frame(width: Self.width, height: TabTokens.separatorHeight)
      .offset(y: HeaderMetrics.tabLabelDrop)
      .frame(maxHeight: .infinity)
      .accessibilityHidden(true)
  }
}

/// The folded terminals behind one chip (`TabBarTerminals.folded`: the phone, a narrow column): the terminal glyph and
/// their count on a capsule of the control color, in a 44 pt target. A tap opens a popover of those terminals under
/// the chip, on the app's glass like the terminals menu of a project card, also on the phone; while it stands the chip
/// takes the open look of the siblings chip. A pick opens the terminal, as a tap on its tab does.
struct TerminalsChip: View {
  let terminals: [ProjectTabModel]
  let select: (ProjectTabModel) -> Void
  @State private var shown = false

  var body: some View {
    let look = TabTokens.chip(open: shown)
    RarogHoverReader { hovered in
      Button { shown.toggle() } label: {
        HStack(spacing: 6) {
          Image(systemName: "terminal")
            .appFont(.caption)
            .foregroundStyle(Color(uiColor: hovered || shown ? Palette.text : Palette.muted))
          Text(String(terminals.count))
            .appFont(.caption.monospaced())
            .foregroundStyle(Color(uiColor: Palette.dynamic(look.ink)))
        }
        .padding(.horizontal, TabTokens.chipPadding)
        .frame(minHeight: TabTokens.chipHeight)
        .modifier(ChipPlate(look: look, hovered: hovered))
        // W osi etykiet zakładek, które stoją `tabLabelDrop` niżej środka celu.
        .offset(y: HeaderMetrics.tabLabelDrop)
        .frame(minWidth: HeaderMetrics.tabTarget, minHeight: HeaderMetrics.tabTarget)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(UICopy.terminalsChip(terminals.count))
      .accessibilityAddTraits(shown ? .isSelected : [])
      .accessibilityIdentifier("tabs.terminals")
    }
    .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
      TerminalsChipMenu(terminals: terminals) { tab in
        shown = false
        select(tab)
      }
      .popoverSurface()
      .presentationCompactAdaptation(.popover)
    }
  }
}

/// The popover of the folded terminals: per terminal the glyph and its label in mono, in a row the height of a touch
/// target with the hover fill under the pointer.
private struct TerminalsChipMenu: View {
  let terminals: [ProjectTabModel]
  let select: (ProjectTabModel) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(terminals) { tab in
        RarogHoverReader { hovered in
          Button { select(tab) } label: {
            HStack(alignment: .firstTextBaseline, spacing: TabTokens.menuRowSpacing) {
              Image(systemName: "terminal")
                .appFont(.caption2)
                .foregroundStyle(Color(uiColor: Palette.muted))
              Text(tab.label)
                .appFont(.subheadline.monospaced().weight(.medium))
                .foregroundStyle(Color(uiColor: Palette.text))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, TabTokens.menuRowPadding)
            .frame(minHeight: HeaderMetrics.tabTarget)
            .background(hovered ? Color(uiColor: Palette.hoverFill) : .clear, in: RoundedRectangle.block)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(tab.spoken)
          .accessibilityIdentifier("tabs.terminals.\(tab.id)")
        }
      }
    }
    .padding(TabTokens.menuPadding)
    .frame(minWidth: TabTokens.menuMinWidth)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("tabs.terminals.menu")
  }
}

/// The chip after the current tab with the project's other sessions (`TabSiblingsChip`): a dot per state, most
/// urgent first, and "+N" in mono, on a capsule of the control color in a 44 pt target (`TabTokens.chip`). While the
/// window of the project's tabs stands it takes the selected fill, the `text` ink and the lit rim, like a header
/// button whose panel is open. A tap opens that window.
struct SiblingsChip: View {
  let chip: TabSiblingsChip
  let open: Bool
  let action: () -> Void

  var body: some View {
    let look = TabTokens.chip(open: open)
    RarogHoverReader { hovered in
      Button(action: action) {
        HStack(spacing: 6) {
          HStack(spacing: TabTokens.chipDotSpacing) {
            ForEach(Array(chip.dots.enumerated()), id: \.offset) { _, tone in
              Circle()
                .fill(Color(uiColor: Palette.tone(tone)))
                .frame(width: TabTokens.chipDot, height: TabTokens.chipDot)
            }
          }
          Text(chip.label)
            .appFont(.caption.monospaced())
            .foregroundStyle(Color(uiColor: hovered ? Palette.text : Palette.dynamic(look.ink)))
            .lineLimit(1)
        }
        .padding(.horizontal, TabTokens.chipPadding)
        .frame(minHeight: TabTokens.chipHeight)
        .modifier(ChipPlate(look: look, hovered: hovered))
        // W osi etykiet zakładek, które stoją `tabLabelDrop` niżej środka celu.
        .offset(y: HeaderMetrics.tabLabelDrop)
        .frame(minWidth: HeaderMetrics.tabTarget, minHeight: HeaderMetrics.tabTarget)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fixedSize()
      .accessibilityLabel(chip.spoken)
      .accessibilityHint(UICopy.searchTabHint)
      .accessibilityAddTraits(open ? .isSelected : [])
      .accessibilityIdentifier("tabs.siblings")
    }
    // The chip slides as one piece when the current tab changes: without the group its count moved on its own path,
    // ahead of the capsule, while it slid.
    .geometryGroup()
  }
}

/// A chip's capsule: its fill, under the pointer the faint hover plate over it (no rim, like a tab that is not the
/// current one), and the lit rim of the open chip (`selectedRim`).
private struct ChipPlate: ViewModifier {
  let look: TabTokens.ChipLook
  let hovered: Bool

  func body(content: Content) -> some View {
    let plated = content
      .background {
        Capsule(style: .continuous).fill(Color(uiColor: Palette.dynamic(look.fill)))
          .overlay {
            if hovered, !look.rim { Capsule(style: .continuous).fill(Color(uiColor: Palette.hoverFill)) }
          }
      }
    if look.rim { plated.selectedRim() } else { plated }
  }
}

/// Zdanie pod paskiem (powód blokady „+", odmowa serwera): karta, nigdy modal; gaśnie sama. Czytnikowi ogłasza je
/// `RarogNavigation.post` w chwili powstania, nie karta. Stoi w szczególe (`HeaderTabsSlot`), a przy liście na
/// wierzchu — u góry listy (`ListNoticeOverlay`). Over the open list drawer it stands at the top of the list, not in
/// the header under the drawer; while the session search window stands, inside that window, which would cover it.
struct NavigationNoticeCard: View {
  let notice: RarogNavigation.Notice
  let dismiss: (UUID) -> Void
  var identifier = "tabs.notice"

  var body: some View {
    Text(notice.text)
      .underTabBarCard()
      .onTapGesture { dismiss(notice.id) }
      .accessibilityIdentifier(identifier)
      .task(id: notice.id) {
        // Anulowane zadanie (karta zeszła z ekranu albo nie weszła) zdania nie gasi: gasi je karta, która dostała pełny
        // czas. Przy liście na wierzchu zdanie gasło w tej samej chwili, w której powstało (zmierzone
        // XCUITest): zadanie którejś karty SwiftUI od razu anulował, a `try?` przepuszczał wtedy `dismiss`.
        guard (try? await Task.sleep(for: .seconds(notice.lifetime))) != nil else { return }
        dismiss(notice.id)
      }
  }
}

extension View {
  /// The surface of a card under the tab bar: the notice and the arming card (`CloseArmCard`).
  func underTabBarCard() -> some View {
    appFont(.footnote)
      .foregroundStyle(Color(uiColor: Palette.text))
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(RoundedRectangle.block.fill(Color(uiColor: Palette.surface2)))
      .overlay(RoundedRectangle.block.strokeBorder(Color(uiColor: Palette.border)))
      // The card's edge on the header's inset, like the transcript bubbles under it.
      .padding(.horizontal, HeaderMetrics.contentInset)
      .padding(.top, 6)
  }
}
#endif
