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
      ? HeaderMetrics.titleMaxWidth(columnWidth: columnWidth, toggle: true, closeArmed: closeArmed)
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
          ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: HeaderMetrics.titleSpacing) {
              if toggle { HeaderListToggle(navigation: navigation) }
              HeaderLeadingTitle(
                title: title.title, subtitle: title.subtitle, count: Self.count(store.state, detail: navigation.detail),
                tag: Self.tag(store.state, detail: navigation.detail), maxWidth: maxWidth, centered: !toggle)
            }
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

  /// The number next to the title: every card standing on the Inbox screen (not the button's count of cards that
  /// wait or carry an unread result). `0` = no number, also on every other screen.
  static func count(_ state: AppState, detail: RarogNavigation.Detail?) -> Int {
    detail == .inbox ? state.inboxItems.count : 0
  }
}

/// Przycisk zwijania listy w lewym górnym rogu nagłówka sesji: ten sam stan co Cmd+B,
/// widoczny przy liście rozwiniętej i zwiniętej. A filled circle like the icons of the right corner, target 44 pt.
struct HeaderListToggle: View {
  let navigation: RarogNavigation

  var body: some View {
    let label = navigation.listHidden ? UICopy.shortcutShowList : UICopy.shortcutHideList
    Button {
      navigation.toggleList()
    } label: {
      Label(label, systemImage: "sidebar.left")
    }
    .buttonStyle(RoundIconButtonStyle(ground: .column))
    .shortcutTip(label, .toggleList)
    .accessibilityLabel(label)
    .accessibilityIdentifier("header.listToggle")
  }
}

/// Nazwa projektu i ścieżka wyrównane do lewej, w piśmie tytułu paska (`headline`, ścieżka `footnote` w `muted`).
/// Jedna linia każda: długa nazwa ucina się na końcu, długa ścieżka w środku, w suficie `maxWidth`.
/// The Inbox puts its number of cards after the title (`count`, quiet monospaced digits; `0` = none). A coordinator's
/// or a thread's session puts its role in a tag after the path (`tag`), in the status pills' control fill: the path
/// truncates in the middle, the tag never. On the phone (`centered`) the title fills its ceiling and stands centred
/// between the system back button and the icons.
struct HeaderLeadingTitle: View {
  let title: String
  let subtitle: String
  var count = 0
  var tag: String?
  let maxWidth: CGFloat?
  var centered = false

  var body: some View {
    VStack(alignment: centered ? .center : .leading, spacing: 0) {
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
    // Centred: the whole ceiling, so the text stands in the middle of the room between the back button and the icons.
    .frame(width: centered ? maxWidth : nil)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
    .accessibilityShowsLargeContentViewer()
    .accessibilityIdentifier("header.title")
  }
}
#endif
