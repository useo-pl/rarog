#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

/// Tytuł nagłówka: nazwa projektu, pod nią ścieżka. Której sesji ekran dotyczy, mówi
/// pasek zakładek. Sesja jeszcze nieznana liście mówi „Sesja", a założona z tego urządzenia —
/// „startuje"; słowa stanu w nagłówku nie ma. Właściciel: projekty i zakładki.
///
/// Na iPadzie (lista obok szczegółu) tytuł stoi w lewym górnym rogu, wyrównany do lewej, tuż za
/// przyciskiem zwijania listy (`HeaderListToggle`) — systemowy uchwyt z paska listy zdejmuje `SessionListView`.
/// Widoczny tytuł systemu zdejmuje wtedy `.toolbar(removing: .title)` (wyśrodkowany stałby daleko od przycisku), ale
/// `navigationTitle` zostaje: z niego iPadOS bierze nazwę okna w przełączniku aplikacji. W stosie (iPhone, wąskie
/// okno) tytuł stoi tak samo przy lewej krawędzi, za systemowym „wstecz", bez przycisku listy. Systemowy tytuł
/// stosu sam wybiera środek albo lewą stronę według miejsca obok ikon: sesja z trzema ikonami stałaby z lewej,
/// terminal z jedną — na środku. Sufit szerokości tytułu na
/// telefonie liczy się z marginesów paska telefonu (`HeaderMetrics.phoneTitleMaxWidth`): za szeroki tytuł
/// wypycha ikony do „⋯" przepełnienia.
struct HeaderTitleSlot: ViewModifier {
  let store: RarogStore
  let selection: String?
  /// The terminal's armed "×" in the corner ("Sure?") is wider: the title gives it room.
  let terminal: TerminalChrome
  @Environment(RarogNavigation.self) private var navigation
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// Szerokość kolumny szczegółu (bez listy obok) — sufit tytułu.
  @State private var columnWidth: CGFloat = 0
  /// How far the list toggle's badge capsule stands past the circle (`HeaderListToggle`), measured.
  @State private var badgeOverhang: CGFloat = 0

  func body(content: Content) -> some View {
    let title = Self.title(
      store.state, detail: navigation.detail, launching: launching,
      terminalCwd: navigation.currentProjectCwd(store.state))
    let leading = navigation.detail != nil
    let toggle = sizeClass != .compact
    // Only the terminal's armed "×" in the corner (a terminal without a tab bar) asks in text; the tab's "×" keeps its
    // width.
    let closeArmed =
      terminal.isAttached && terminal.close == .armed && navigation.terminalCloseInCorner(store.state)
    // Przed tytułem przycisk listy na iPadzie (w grupie z tytułem, co 2 pt), w stosie systemowe „wstecz" (osobny
    // element paska, odstęp systemu).
    let maxWidth =
      toggle
      ? HeaderMetrics.titleMaxWidth(
        columnWidth: columnWidth, toggle: true, closeArmed: closeArmed, badgeOverhang: badgeOverhang)
      : HeaderMetrics.phoneTitleMaxWidth(columnWidth: columnWidth, closeArmed: closeArmed)
    content
      .navigationTitle(title.title)
      .navigationSubtitle(title.subtitle)
      .navigationBarTitleDisplayMode(.inline)
      // `nil` zostawia tytuł systemu: modyfikator stoi zawsze, więc zmiana rozmiaru okna nie przebudowuje ekranu.
      .toolbar(removing: leading ? .title : nil)
      // Ramka treści szczegółu stoi już w strefie bezpiecznej: na iPadzie 514 pt obok listy, 834 pt po zwinięciu.
      // Odejmowanie `safeAreaInsets` liczyło listę drugi raz (194 pt) i tytuł dostawał zero szerokości.
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
      .toolbar {
        if leading {
          // The list toggle is an item of its own with the highest visibility priority: a bar too narrow for the
          // title and the icons (an unfolded foldable, whose status bar shares the row) moves them to the overflow
          // "⋯" first, which does not show custom views, and the toggle stays the way back to the list. The title
          // keeps its 10 pt from the circle: the bar puts its own item spacing between the two items, and the title
          // stands that much closer (`HeaderMetrics.titleLeadingPull`).
          if toggle {
            ToolbarItem(placement: .topBarLeading) {
              HeaderListToggle(
                navigation: navigation, counts: Self.badgeCounts(store.state),
                overhang: { badgeOverhang = $0 })
            }
              .keepsVisible()
              .sharedBackgroundVisibility(.hidden)
          }
          ToolbarItem(placement: .topBarLeading) {
            HeaderLeadingTitle(
              title: title.title, subtitle: title.subtitle, count: Self.count(store.state, detail: navigation.detail),
              tag: Self.tag(store.state, detail: navigation.detail), maxWidth: maxWidth)
              .padding(.leading, toggle ? -HeaderMetrics.titleLeadingPull : 0)
          }
          // The circle and the title without the bar's glass capsule (like the icons of the right corner).
          .sharedBackgroundVisibility(.hidden)
        }
      }
  }

  private var launching: Bool {
    guard let id = navigation.selectedSessionId else { return false }
    return navigation.isLaunching(id, now: Date())
  }

  /// Tytuł i podtytuł z ekranu w prawej kolumnie (`""` = bez napisu). Terminal ma ten sam nagłówek co sesja:
  /// projekt i ścieżka; bez znanego katalogu (terminal z powiadomienia przed listą) — „Terminal".
  static func title(
    _ state: AppState, detail: RarogNavigation.Detail?, launching: Bool, terminalCwd: String? = nil
  ) -> (title: String, subtitle: String) {
    switch detail {
    case let .session(id):
      guard let session = state.sessions[id] else {
        return (UICopy.unknownSessionTitle, launching ? UICopy.sessionStarting : "")
      }
      return (session.title, PathText.shortPath(session.cwd))
    case let .project(cwd):
      return (ProjectPath.name(cwd), PathText.shortPath(cwd))
    case .terminal, .openingTerminal:
      guard let cwd = terminalCwd else { return (UICopy.terminalTitle, "") }
      return (ProjectPath.name(cwd), PathText.shortPath(cwd))
    case .inbox:
      return (UICopy.inboxTitle, "")
    case nil:
      return ("", "")
    }
  }

  /// The role tag after the path of a coordinator's or a thread's session (`CoordinationHeaderTag`); `nil` = none,
  /// also on every screen other than a session.
  static func tag(_ state: AppState, detail: RarogNavigation.Detail?) -> String? {
    guard case let .session(id) = detail else { return nil }
    return CoordinationHeaderTag.text(state, sessionId: id)
  }

  /// The list toggle's badge counts: the list filter's Unread, Needs You and Working segments.
  static func badgeCounts(_ state: AppState) -> ListToggleBadge.Counts {
    ListToggleBadge.Counts(
      finished: state.listFilterCount(.unread), waiting: state.listFilterCount(.needsYou),
      working: state.listFilterCount(.working))
  }

  /// The number next to the title: every card standing on the Inbox screen (not the button's count of cards that
  /// wait or carry an unread result). `0` = no number, also on every other screen.
  static func count(_ state: AppState, detail: RarogNavigation.Detail?) -> Int {
    detail == .inbox ? state.inboxItems.count : 0
  }
}

extension ToolbarContent {
  /// The highest visibility priority where the system offers it (iOS 27): when the bar runs short, the system moves
  /// every other item to its overflow first.
  @ToolbarContentBuilder
  func keepsVisible() -> some ToolbarContent {
    if #available(iOS 27.0, *) {
      visibilityPriority(.high)
    } else {
      self
    }
  }
}

/// Przycisk zwijania listy w lewym górnym rogu nagłówka sesji: ten sam stan co Cmd+B,
/// widoczny przy liście rozwiniętej i zwiniętej. A filled circle like the icons of the right corner, target 44 pt.
/// Over a closed drawer the circle carries the badge capsule of up to three counts (`ListToggleBadge`), read by
/// VoiceOver after the label. The capsule hangs past the circle's trailing edge; the toggle takes that overhang as
/// trailing room, so the title beside it moves aside, and reports it (`overhang`) for the title's ceiling.
struct HeaderListToggle: View {
  let navigation: RarogNavigation
  /// The list's filter counts (`AppState.listFilterCount`).
  var counts = ListToggleBadge.Counts()
  /// The capsule's overhang past the circle, measured; 0 = no capsule.
  var overhang: (CGFloat) -> Void = { _ in }
  @State private var capsuleWidth: CGFloat = 0

  var body: some View {
    let label = navigation.listHidden ? UICopy.shortcutShowList : UICopy.shortcutHideList
    let parts = ListToggleBadge.parts(
      counts, placement: navigation.listPlacement, listHidden: navigation.listHidden)
    let circle = HeaderMetrics.iconTarget
    let width = parts.isEmpty ? 0 : capsuleWidth
    Button {
      navigation.toggleList()
    } label: {
      Label(label, systemImage: "sidebar.left")
    }
    .buttonStyle(RoundIconButtonStyle(ground: .column))
    .overlay(alignment: .topLeading) {
      if !parts.isEmpty {
        ListToggleBadgeCapsule(parts: parts)
          .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { capsuleWidth = $0 }
          .offset(x: ListToggleBadge.leading(width: capsuleWidth, circle: circle), y: -7)
      }
    }
    .shortcutTip(label, .toggleList)
    .accessibilityLabel(label)
    .accessibilityValue(UICopy.listToggleBadgeSpoken(parts))
    .accessibilityIdentifier("header.listToggle")
    .padding(.trailing, ListToggleBadge.overhang(width: width, circle: circle))
    .onChange(of: ListToggleBadge.overhang(width: width, circle: circle), initial: true) { _, value in
      overhang(value)
    }
  }
}

/// The grey capsule on the list toggle: each count after a dot in its state's colour (`Palette.tone`), digits in
/// `text2` on the column's control fill, a ring of the column's ground between it and the circle under it. It takes no
/// touches and VoiceOver reads the toggle's value instead. It grows with the text up to the header's ceiling
/// (`xxLarge`), as the title beside it.
struct ListToggleBadgeCapsule: View {
  let parts: [ListToggleBadge.Part]

  var body: some View {
    HStack(spacing: 6) {
      ForEach(parts, id: \.kind) { part in
        HStack(spacing: 3) {
          Circle()
            .fill(Color(uiColor: Palette.tone(Self.tone(part.kind))))
            .frame(width: 6, height: 6)
          Text(verbatim: part.text)
        }
      }
    }
    .appFont(.caption.weight(.bold).monospacedDigit())
    .foregroundStyle(Color(uiColor: Palette.text2))
    .lineLimit(1)
    .fixedSize()
    .padding(.horizontal, 6)
    .frame(minHeight: 18)
    .background(Capsule().fill(Color(uiColor: Palette.ctlColumn)))
    .background(Capsule().strokeBorder(Color(uiColor: Palette.background), lineWidth: 1.5).padding(-1.5))
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  /// The dot's tone: blue for an unread result, amber for a session that needs the owner, green for work.
  static func tone(_ kind: ListToggleBadge.Kind) -> StatusTone {
    switch kind {
    case .finished: .unread
    case .waiting: .waiting
    case .working: .working
    }
  }
}

/// Nazwa projektu i ścieżka wyrównane do lewej, w piśmie tytułu paska (`headline`, ścieżka `footnote` w `muted`).
/// Jedna linia każda: długa nazwa ucina się na końcu, długa ścieżka w środku, w suficie `maxWidth`.
/// The Inbox puts its number of cards after the title (`count`, quiet monospaced digits; `0` = none). A coordinator's
/// or a thread's session puts its role in a tag after the path (`tag`), in the status pills' control fill: the path
/// truncates in the middle, the tag never. The phone keeps it at the leading edge too, right after the system back
/// button.
struct HeaderLeadingTitle: View {
  let title: String
  let subtitle: String
  var count = 0
  var tag: String?
  let maxWidth: CGFloat?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(title)
          .appFont(.headline)
          .foregroundStyle(Color(uiColor: Palette.text))
          .truncationMode(.tail)
        if count > 0 {
          Text(count, format: .number)
            .appFont(.footnote.monospaced())
            .foregroundStyle(Color(uiColor: Palette.muted2))
            .accessibilityLabel(UICopy.inboxCardsSpoken(count))
            .layoutPriority(1)
        }
      }
      if !subtitle.isEmpty {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(subtitle)
            .appFont(.footnote)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .truncationMode(.middle)
          if let tag {
            // Like the status line's pills: caption mono on the control fill of the column, no line.
            Text(tag)
              .appFont(.caption.monospaced())
              .foregroundStyle(Color(uiColor: Palette.text2))
              .padding(.horizontal, 6)
              .background(Capsule().fill(Color(uiColor: Palette.ctlColumn)))
              .fixedSize()
              .layoutPriority(1)
              .accessibilityIdentifier("header.roleTag")
          }
        }
      }
    }
    .lineLimit(1)
    // Pasek nawigacji ma stałą wysokość: pismo rośnie do sufitu jak systemowy tytuł, dalej podgląd dużej treści.
    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    // Pasek narzędzi proponuje elementowi z boku jego minimum: sama elastyczna ramka dostawała zero szerokości
    // i tytuł znikał obok przycisku (zmierzone na iOS 27). Szerokość to ideał tekstu przycięty do sufitu, więc
    // dłuższy tekst ucina się w tej szerokości.
    .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
    .fixedSize(horizontal: true, vertical: false)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    .accessibilityShowsLargeContentViewer()
    .accessibilityIdentifier("header.title")
  }
}
#endif
