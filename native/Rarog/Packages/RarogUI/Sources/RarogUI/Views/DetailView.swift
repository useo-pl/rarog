#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

/// Prawa kolumna: ekran sesji, ekran terminala (trasa terminala i wpis agenta z `termId` — Codex albo Claude
/// uruchomiony w terminalu Raroga), ekran samego stanu bez terminala, ekran projektu bez sesji albo
/// zdanie, gdy nic nie wybrano. Nagłówek składają sloty (`Views/Header/`) — terminal ma ten sam nagłówek i pasek
/// zakładek co sesja, a nad terminalem z agentem stoi linia statusu jego sesji.
/// The iPad panel beside a Claude session is not part of this column: it stands next to the split view
/// (`MainSplitView`), which narrows the whole column by the panel's width.
struct DetailView: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let drafts: ComposerDrafts
  /// Pamięć strumienia globalnego (ta sama co lista) — baner „Serwer nie odpowiada" przy schowanej liście.
  let memory: ConnectionMemory
  /// Pamięć strumienia transkryptu: baner nie mruga przy każdej próbie ponownego połączenia. The root keeps it, next
  /// to the global memory, because the list column reads it too.
  let transcriptLink: TranscriptConnectionMemory
  /// „⋯" i „×" ekranu terminala w grupie ikon paska nawigacji.
  @State private var terminalChrome = TerminalChrome()
  /// The message field's keyboard on demand, for the strip of a folded phone.
  @State private var keyboardChrome = ComposerKeyboardChrome()

  /// The list's column stands beside this column (not collapsed with Cmd+B, not a stack, not a drawer over it): it
  /// carries the app's banners then, and this column only the session's.
  private var listVisible: Bool {
    navigation.listBeside
  }

  var body: some View {
    let state = store.state
    Group {
      if let route = navigation.terminalRoute(state) {
        TerminalRouteView(store: store, navigation: navigation, route: route, chrome: terminalChrome)
          // Agent stojący w tym terminalu: wejście na ekran jest odbiorem jego wyniku.
          .modifier(ResultViewedReporter(store: store, sessionId: navigation.listSelection(state)))
      } else {
        content(state)
      }
    }
    // Dymek o innej sesji i komunikaty apki: na ekranie sesji nad promptem (osadzony w ekranie), na innych
    // ekranach u dołu kolumny.
    .modifier(ToastOverlay(
      navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: state)))
    // Banery prawej kolumny pod nagłówkiem: transkrypt otwartej sesji, a przy niewidocznej liście
    // także globalne (`Model/BannerSlots`).
    .safeAreaInset(edge: .top, spacing: 0) {
      let column = BannerColumn.detail(sessionId: navigation.selectedSessionId, listVisible: listVisible)
      BannerStack(
        slots: state.bannerSlots(in: column, global: memory, transcript: transcriptLink.connection(for: state.viewedSessionId)),
        pushPrompt: state.pushPromptVisible(in: column, global: memory, now: Date()) ? store : nil)
    }
    // Tło we wszystkich regionach, także klawiatury: przy pigułce paska skrótów pod prawym panelem zostawał czarny
    // pas okna, bo tło samego kontenera tam nie sięga (iPad; tak samo robi kolumna listy).
    .background { Color(uiColor: Palette.background).ignoresSafeArea() }
    // Nagłówek ze slotami per obszar (`Views/Header/`). Na trasie terminala sesją nagłówka jest agent, który
    // w nim stoi — linia statusu wygląda tak samo po wejściu z wiersza listy i z zakładki terminala.
    .modifier(SessionHeader(store: store, selection: navigation.listSelection(state), terminal: terminalChrome))
    // Telefon: ten sam panel jako arkusz, otwierany z linii statusu i pigułki „w tle”.
    .inspectorSheet(store: store, navigation: navigation) { [transcriptLink] id in
      inspectorGitStale(store.state, id, transcriptLink: transcriptLink)
    }
    // The session screen publishes its field's keyboard here; the header's strip reads it (`HeaderStripItems`).
    .environment(keyboardChrome)
  }

  @ViewBuilder
  private func content(_ state: AppState) -> some View {
    switch navigation.detail {
    case let .session(id):
      if let session = state.sessions[id] {
        if let engine = session.stateOnlyEngine {
          StateOnlyView(session: session, engine: engine)
            // The result is received on the state-only screen.
            .modifier(ResultViewedReporter(store: store, sessionId: id))
        } else {
          // Ta sama instancja kontrolera przy otwieraniu i zamykaniu panelu: tożsamość z sesji, nie z panelu —
          // przypięcie, kotwica, fokus, szkic i dyktowanie przeżywają.
          SessionScreen(store: store, sessionId: id, drafts: drafts)
            .id(id)
            // Klawiaturę obsługuje `keyboardLayoutGuide` w UIKit — SwiftUI ma nie ściskać ekranu drugi raz.
            .ignoresSafeArea(.keyboard)
          // Zamiana ekranu sesji nigdy się nie animuje: przejście krycia dwóch ekranów idzie na wątku zajętym
          // budową nowego kontrolera i rwie, niezależnie od tego, czyja animacja je niesie.
          .transaction { $0.animation = nil }
        }
      } else if navigation.isLaunching(id, now: Date()) {
        // Sesja założona przed chwilą z tego urządzenia: 202 bywa szybsze niż ramka listy.
        LaunchingSessionView()
      } else if state.transcriptPhase(for: id) == .unknownSession {
        UnknownSessionView { navigation.leaveUnknownRoute() }
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    case let .project(cwd):
      ProjectEmptyView(cwd: cwd, store: store, navigation: navigation)
    case .terminal, .openingTerminal:
      // Trasa bez celu (id spoza kształtu `TERM_ID_RE`, katalog odrzucony) — nigdy ślepy zaułek.
      UnknownSessionView(text: UICopy.terminalMissing) { navigation.leaveUnknownRoute() }
    case .inbox:
      InboxScreen(store: store, drafts: drafts)
    case nil:
      Placeholder(text: UICopy.detailPlaceholder, store: store)
    }
  }
}

/// The terminal screen on the route: the `TerminalScreen` bridge with the screen identity from the navigation, so
/// moving "New Terminal" onto its id makes no new controller (and no new shell), while another terminal does. "×"
/// closes through the navigation (`RarogNavigation.closeTerminal`) and goes back to the project's session last active,
/// History opens a sheet. "⋯" and "×" stand in the icon group of the
/// navigation bar (`chrome`, `HeaderSessionSlot`).
struct TerminalRouteView: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let route: TerminalRoute
  let chrome: TerminalChrome
  /// Tożsamość TEGO widoku: odtworzony widok dostaje nową i nie prosi drugi raz o nową powłokę.
  @State private var instance = UUID()

  var body: some View {
    if let opening = route.opening, !navigation.claimsOpening(opening, view: instance) {
      NewTerminalUnconfirmedView {
        navigation.openTerminal(.next, in: opening.cwd, state: store.state)
      }
    } else {
      screen
    }
  }

  private var screen: some View {
    let key = route.key
    return TerminalScreen(
      store: store, target: route.target, chrome: chrome,
      onClose: { navigation.terminalClosed(screen: key, state: store.state) },
      onHistory: { navigation.showTerminalHistory($0) },
      onTerminalIdentified: { navigation.terminalIdentified($0, screen: key, state: store.state) },
      close: { await navigation.closeTerminal($0, store: store) })
      .id(key)
      // Klawiaturę obsługuje `keyboardLayoutGuide` w UIKit — SwiftUI ma nie ściskać ekranu drugi raz.
      .ignoresSafeArea(.keyboard)
      .accessibilityIdentifier("detail.terminal")
  }
}

/// Prawa kolumna bez wyboru, jak `.empty` w PWA: u góry etykieta „SESJA", zdanie
/// i „Nowa sesja" — wyjście zamiast ślepej ściany. Przy zakazie zakładania przycisk jest przygaszony,
/// ale klikalny: formularz mówi powód (jak przycisk w pasku listy).
struct Placeholder: View {
  let text: String
  let store: RarogStore
  @Environment(NewSessionPresenter.self) private var presenter: NewSessionPresenter?

  var body: some View {
    let blocked = store.state.launchBlocked ? UICopy.launchBlocked(store.state.launchBlockedDetail) : nil
    VStack(spacing: 12) {
      Text(UICopy.detailEyebrow)
        .eyebrow()
        .accessibilityAddTraits(.isHeader)
      Text(text)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .multilineTextAlignment(.center)
        .accessibilityIdentifier("detail.placeholder")
      Button(UICopy.newSessionTitle) {
        presenter?.openNewSession()
      }
      // Pigułka akcji głównej jak `.btn--primary` w PWA: achromatycznie, atrament tekstu.
      .buttonStyle(FilledButtonStyle(
        fill: Color(uiColor: Palette.text), text: Color(uiColor: Palette.background), hover: .inkFill))
      .opacity(blocked == nil ? 1 : 0.6)
      .accessibilityHint(blocked ?? "")
      .accessibilityIdentifier("detail.newSession")
      .padding(.top, 4)
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }
}

/// „startuje" — sesja założona z tego urządzenia, której lista jeszcze nie pokazała.
struct LaunchingSessionView: View {
  var body: some View {
    VStack(spacing: 12) {
      ProgressView()
      Text(UICopy.sessionStarting)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("detail.launching")
  }
}

/// Widok „Nowego terminala" odtworzony, zanim przyszła odpowiedź serwera: nowy terminal mógł powstać, więc
/// drugiego nie zakładamy sami — zdanie i świadome „Spróbuj od nowa" (jak `newTerminalUnconfirmed` w rdzeniu).
struct NewTerminalUnconfirmedView: View {
  let retry: () -> Void

  var body: some View {
    VStack(spacing: 16) {
      Text(UICopy.terminalNewUnconfirmed)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.text))
        .multilineTextAlignment(.center)
      Button(UICopy.terminalRetry, action: retry)
        .buttonStyle(NeutralButtonStyle())
        .accessibilityIdentifier("terminal.unconfirmed.retry")
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// „Nie znam takiej sesji." (albo „Tego terminala już nie ma.") z wyjściem — nigdy ślepy zaułek.
struct UnknownSessionView: View {
  var text = UICopy.unknownSession
  let back: () -> Void

  var body: some View {
    VStack(spacing: 16) {
      Text(text)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.text))
      Button(UICopy.backToList, action: back)
        .buttonStyle(NeutralButtonStyle())
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// A state-only row (Codex, Antigravity CLI): Rarog sees only the state — no transcript, no field, no permissions.
struct StateOnlyView: View {
  let session: SessionSummary
  let engine: Engine

  var body: some View {
    let status = RowStatus(session)
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        Circle().fill(Color(uiColor: Palette.tone(status.tone))).frame(width: 10, height: 10).accessibilityHidden(true)
        Text(status.text)
          .appFont(.headline.monospaced())
          .foregroundStyle(Color(uiColor: Palette.text))
      }
      Text(UICopy.stateOnlyLine(engine))
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
      Spacer()
    }
    .padding(24)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}
#endif
