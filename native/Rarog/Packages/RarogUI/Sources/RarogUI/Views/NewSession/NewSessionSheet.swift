#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

/// The "New Session" sheet: Project (name, path, context
/// line and Change; recent project chips flowing into lines with More… last; the browser on the project's parent with
/// an explicit Choose) → Start (mode switch, model and effort menus, the sentence about the chosen mode — for auto a warning from
/// the first frame; below them the ultracode switch, when on with the cost sentence, and for a project without a
/// coordinator the Coordinator switch, when on with its sentence; on a server that starts sessions through Google
/// Vertex the Vertex switch with its sentence, which takes the model, ultracode, Coordinator and Conversations off the
/// window while on; folded to the summary while the browser is open) → Conversations of the chosen directory ("Open"
/// above "Resumable") → a one-line footer: the summary and Launch; while the browser is open the footer holds the hint, Cancel and "Choose <name>"
/// instead (``NewSessionChooseBar``), so the choice is on screen however long the list. No prompt field: the first
/// message is written in the session. After Launch the app enters the session in "starting" at once, and model and
/// effort go to the device memory (mode and ultracode do not — auto remembered globally is a risk, and ultracode
/// costs on every turn; nothing of a Vertex start does). Resume and Fork do not take the Start settings: the
/// conversation comes back on its own (server). Cmd+Enter launches from any field, Enter in the browser field goes to the typed path. Owner: session control.
///
/// The sections live in extensions: `NewSessionSheet+Project`, `+Start` and `+Conversations`; this file holds the
/// state, the footer and the launch actions.
struct NewSessionSheet: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let presenter: NewSessionPresenter
  let request: NewSessionPresenter.Request

  @State var browser: DirectoryBrowser
  @State var path = ""
  /// Recent project pills: the order holds while the window is open (``RecentChips``).
  @State var chips: [String] = []
  @State var settings = StartSettings()
  /// The settings of a start through Google Vertex; `nil` = the switch is off, as at every opening. `settings` waits
  /// untouched underneath.
  @State var vertex: VertexStart?
  @State var choices: [ModelChoice] = []
  /// Effort wybrany ręką w tej prezentacji (`.some(nil)` = „auto"); przeżywa przełączanie modeli.
  @State var chosenEffort: EffortLevel??
  /// Zapamiętany wybór urządzenia z chwili otwarcia okna — drugie wejście ``StartModel/resolveEffort``.
  @State var savedDefaults: NewSessionDefaults?
  /// Model wybrany ręką w tej prezentacji — spóźniona lista modeli go nie nadpisuje.
  @State var chosenModel: String?
  @State var resumes = ResumeSection()
  @State private var launching = false
  /// „Wznów" albo „Rozwidl" w drodze. Osobno od `resumes`: sekcja wymienia się przy każdej zmianie katalogu,
  /// a blokada formularza ma trzymać do odpowiedzi.
  @State var resuming = false
  @State var cwdError: String?
  @State private var formError: String?
  @FocusState var pathFocused: Bool
  /// The New Directory name field: focused when it opens.
  @FocusState var dirNameFocused: Bool
  @Environment(\.dynamicTypeSize) var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Content scrolls under the footer: the footer shows its edge (``FormFooterEdge``).
  @State private var footerEdge = false
  /// Rozmiar arkusza: wysokość to sufit zdań stopki, szerokość decyduje o układzie linii Startu
  /// i stopki. Klasa szerokości nie wystarcza: arkusz `.form` na iPadzie raportuje `compact`.
  @State var sheetSize = CGSize(width: 0, height: 800)

  /// Żądanie startu albo wznowienia jest w drodze: formularz nie daje się zamknąć, a jego treść jest wygaszona,
  /// bo każda akcja w niej (zmiana katalogu, „Otwórz sesję", drugie żądanie) zostawiłaby wynik bez adresata.
  var requesting: Bool { launching || resuming }

  /// What Launch starts and the summaries say, for directory `cwd`.
  func launchStart(cwd: String) -> NewSessionLaunch {
    vertex.map(NewSessionLaunch.vertex)
      ?? .ordinary(NewSessionCoordinator.launching(settings, state: store.state, cwd: cwd))
  }

  /// The mode in view: of the Vertex start while its switch is on.
  var mode: StartMode { vertex?.mode ?? settings.mode }

  /// Zdania stopki (błąd startu, blokada zakładania) zabierają najwyżej tyle wysokości arkusza; ponad sufitem
  /// przewijają się. W największym piśmie stopka bez sufitu zakrywała cały formularz.
  static let footerTextShare: CGFloat = 0.3

  init(store: RarogStore, navigation: RarogNavigation, presenter: NewSessionPresenter, request: NewSessionPresenter.Request) {
    self.store = store
    self.navigation = navigation
    self.presenter = presenter
    self.request = request
    _browser = State(initialValue: DirectoryBrowser(
      load: { [store] dir in await store.listDirectory(dir) },
      create: { [store] parent, name in await store.createDirectory(parent: parent, name: name) }))
  }

  /// Katalog z wejścia ma pierwszeństwo przed ostatnio odwiedzonym projektem tego urządzenia.
  static func startCwd(_ request: NewSessionPresenter.Request, navigation: RarogNavigation) -> String? {
    request.cwd ?? navigation.history.cwds.last
  }

  var body: some View {
    // Wspólny szkielet formularza: pasek z zamknięciem z lewej, Esc i Cmd+W, blokada w trakcie żądania.
    FormSheet(
      title: UICopy.newSessionTitle,
      close: SheetClose(label: UICopy.cancel, identifier: "newSession.cancel") { presenter.close(request) },
      discards: true, locked: requesting
    ) {
      ScrollView {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
          projectSection
          startSection
          if vertex == nil, browser.browsing || resumes.cwd != nil { resumeSection }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
        // Opening and closing the browser folds Start and swaps the project blocks; the switch notes unfold. The move
        // and its Reduce Motion rule come from `Motion`.
        .animation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion), value: browser.browsing)
        .animation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion), value: settings.ultracode)
        .animation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion), value: settings.coordinator)
        .animation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion), value: vertex == nil)
      }
      .scrollBounceBehavior(.basedOnSize)
      // The footer draws its own edge only over content beneath it; the system's bottom edge effect would draw one
      // at rest too.
      .scrollEdgeEffectHidden(true, for: .bottom)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        FormFooterEdge.shows(
          contentHeight: geometry.contentSize.height, offsetY: geometry.contentOffset.y,
          containerHeight: geometry.containerSize.height, bottomInset: geometry.contentInsets.bottom)
      } action: { _, edge in
        footerEdge = edge
      }
      .background(Color(uiColor: Palette.windowFill).ignoresSafeArea())
      // Achromatic: menus without the system blue, buttons stand out by contrast, not by an accent colour
      // (`docs/design.md` "Core principle").
      .tint(Color(uiColor: Palette.text))
      .toggleStyle(.appSwitch)
      .disabled(requesting)
      .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }
    .onGeometryChange(for: CGSize.self) { $0.size } action: { sheetSize = $0 }
    // Kontener, nie etykieta na dzieciach: sam identyfikator na szkielecie trafiał w jeden z jego elementów.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("newSession.sheet")
    .task { await start() }
    .onChange(of: browser.input) { _, input in
      if input != path { path = input }
    }
    // Conversations follow the chosen directory, not the browser listing: they reload only after Choose.
    .onChange(of: browser.chosen) { _, chosen in
      cwdError = nil
      Task { await loadResumes(chosen) }
    }
    .onChange(of: store.state.catalog.recent) { _, recent in updateChips(recent) }
    .onChange(of: store.state.global == .online) { _, online in
      // Listing padł (offline, 401) — ponawiamy dokładnie raz, gdy połączenie WRACA.
      if online, browser.failed { browser.retry() }
    }
    .onChange(of: mode) { _, mode in
      // Zdanie o trybie zmienia się na ekranie — czytnik dostaje je od razu, bo dla auto jest ostrzeżeniem.
      Announcer.shared.say(UICopy.startModeHint(mode))
    }
    .onChange(of: vertexBlock) { _, reason in
      if let reason { Announcer.shared.say(reason) }
    }
  }

  // MARK: - Section layout

  /// Between two sections of the window (Project, Start, Conversations).
  static let sectionSpacing: CGFloat = 10
  /// Between the blocks of one section: its header, a group, the chips, the segments.
  static let blockSpacing: CGFloat = 10
  /// Leading and trailing room of a row inside a group.
  static let rowInset: CGFloat = 14
  /// Leading room of a note under a group, in line with the group's rows.
  static let noteInset: CGFloat = 14

  /// A section header of the window: the monospaced uppercase caption of the window groups. It stands on its own,
  /// because chips, segments and menus stand between a header and its group.
  func sectionHeader(_ title: String) -> some View {
    Text(title)
      .appFont(.caption.monospaced())
      .textCase(.uppercase)
      .tracking(0.72)
      .foregroundStyle(Color(uiColor: Palette.muted))
      .padding(.horizontal, 4)
      .padding(.top, 8)
      .accessibilityAddTraits(.isHeader)
  }

  // MARK: - Stopka i „Uruchom"

  /// iPad: jedna linia — podsumowanie z lewej, „Uruchom” w linii z prawej. Telefon i pismo dostępności:
  /// podsumowanie nad przyciskiem na całą szerokość. O układzie decyduje szerokość arkusza (patrz `sheetSize`).
  private var inlineFooter: Bool {
    sheetSize.width >= Self.oneLineStartWidth && !typeSize.isAccessibilitySize
  }

  /// The auto mode sentence also stands in the footer when the Start section may be below the fold: at
  /// accessibility sizes. The warning must be there from the first frame next to the button that launches.
  /// While the browser is open there is no Launch, and the mode word in the folded Start is amber.
  private var footerWarning: Bool {
    mode == .auto && typeSize.isAccessibilitySize
  }

  /// The footer is pinned under the form: Launch, or while the browser is open the choice.
  private var footer: some View {
    Group {
      if browser.browsing { chooseFooter } else { launchFooter }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .formFooterBar(edge: footerEdge)
  }

  /// The Vertex switch is on and the server does not start sessions there now: Launch waits for either to change.
  private var vertexBlock: String? { NewSessionVertex.blockReason(state: store.state, on: vertex != nil) }

  private var launchFooter: some View {
    let blocked = store.state.launchBlocked ? UICopy.launchBlocked(store.state.launchBlockedDetail) : vertexBlock
    return VStack(alignment: .leading, spacing: 8) {
      if formError != nil || blocked != nil {
        // Idealna wysokość przewijania = wysokość zdań: bez sufitu stopka wygląda jak bez przewijania.
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            if let formError {
              Text(formError)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.err))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("newSession.formError")
            }
            if let blocked {
              Text(blocked)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.muted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("newSession.launchBlocked")
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: sheetSize.height * Self.footerTextShare)
        .fixedSize(horizontal: false, vertical: true)
      }
      if footerWarning {
        Text(UICopy.startModeHint(.auto))
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.wait))
          .accessibilityIdentifier("newSession.footerWarning")
      }
      if inlineFooter {
        HStack(spacing: 12) {
          launchSummary.frame(maxWidth: .infinity, alignment: .leading)
          launchButton(blocked: blocked != nil, size: .inline)
        }
      } else {
        launchSummary
        launchButton(blocked: blocked != nil, size: .fullWidth)
      }
    }
  }

  /// "willow · Auto · Opus · xhigh" — the project name in `text`, the auto mode word in amber, the rest muted.
  @ViewBuilder
  private var launchSummary: some View {
    let cwd = browser.canLaunch ? browser.chosen ?? "" : ""
    let form = launchStart(cwd: cwd)
    let summary = form.launchSummary(cwd: cwd)
    if !summary.isEmpty {
      let prefix = form.prefix(cwd: cwd)
      let project = PathField.basename(cwd)
      let mode = UICopy.startModeShort(form.mode)
      let rest = summary.dropFirst("\(prefix) · \(mode)".count)
      (Text(project).foregroundStyle(Color(uiColor: Palette.text))
        + Text("\(prefix.dropFirst(project.count)) · ")
        + Text(mode).foregroundStyle(Color(uiColor: form.mode == .auto ? Palette.wait : Palette.muted))
        + Text(String(rest)))
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .lineLimit(2)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("newSession.launchSummary")
    }
  }

  private func launchButton(blocked: Bool, size: PrimaryButtonStyle.Size) -> some View {
    Button {
      Task { await launch() }
    } label: {
      if launching {
        ProgressView().tint(Color(uiColor: Palette.muted2))
      } else {
        Text(UICopy.launch)
      }
    }
    // Atrament, nie bursztyn — jak „Sparuj” i `.btn--primary` w PWA: akcentem jest tylko „Wyślij”,
    // a bursztyn w tym formularzu znaczy tryb auto (słowo w podsumowaniu i zdanie pod przełącznikiem).
    .buttonStyle(PrimaryButtonStyle(size: size))
    .frame(minWidth: size == .inline ? 120 : nil)
    .disabled(requesting || blocked || !browser.canLaunch)
    .keyboardShortcut(AppShortcut.launchSession.keyboardShortcut)
    .shortcutTip(UICopy.launch, .launchSession)
    .accessibilityIdentifier("newSession.launch")
  }

  // MARK: - Akcje

  private func start() async {
    let cwd = Self.startCwd(request, navigation: navigation)
    browser.start(cwd)
    if browser.browsing {
      pathFocused = PathField.focusesOnBrowse(hardwareKeyboard: TerminalKeyboard.isConnected())
    } else if let cwd {
      Task { await loadResumes(ProjectPath.normalized(cwd)) }
    }
    updateChips(store.state.catalog.recent)
    let saved = navigation.newSessionDefaults
    savedDefaults = saved
    choices = store.state.sessionControls.models ?? []
    applyModels(saved: saved)
    async let models: Void = loadModels(saved: saved)
    async let recent: Void = store.refreshRecentProjects()
    _ = await (models, recent)
  }

  /// Pills without the project the window opened in; a refreshed list adds new ones at the end.
  private func updateChips(_ recent: [RecentProject]) {
    chips = RecentChips.update(
      shown: chips, server: recent.map(\.cwd), excluding: Self.startCwd(request, navigation: navigation))
  }

  private func loadModels(saved: NewSessionDefaults) async {
    guard let loaded = await store.loadModels(), presenter.isCurrent(request) else { return }
    choices = loaded
    applyModels(saved: saved)
  }

  private func applyModels(saved: NewSessionDefaults) {
    let model = StartModel.resolveModel(options, saved: saved, chosen: chosenModel)
    settings.model = model
    settings.modelLabel = options.first { $0.value == model }?.label ?? model
    syncEffort()
  }

  private func launch() async {
    guard !requesting else { return }
    guard vertexBlock == nil else { return }
    guard browser.canLaunch, let cwd = browser.chosen else {
      cwdError = UICopy.enterProject
      if !browser.browsing { openBrowser() }
      return
    }
    launching = true
    cwdError = nil
    formError = nil
    let chosen = launchStart(cwd: cwd)
    let outcome = await chosen.send(cwd: cwd, to: store)
    launching = false
    chosen.remember(after: outcome, in: navigation)
    finish(outcome, failure: UICopy.launchFailed)
  }

  /// Wynik startu dla TEJ prezentacji: sukces zamyka arkusz i wchodzi w sesję „startuje", błąd
  /// zostaje w formularzu (katalog przy polu, reszta nad „Uruchom", także odmowa ultracode).
  func finish(_ outcome: LaunchOutcome, failure: String) {
    guard presenter.isCurrent(request) else { return }
    switch outcome {
    case let .created(id, _):
      presenter.close(request)
      navigation.openLaunched(id)
    case let .cwdRefused(message):
      // A refused directory opens the browser on its parent, and the sentence stands under it.
      openBrowser()
      cwdError = message ?? failure
      Announcer.shared.say(cwdError ?? "", priority: .urgent)
    case .ultracodeRefused, .vertexUnavailable, .blocked, .refused, .offline, .timedOut, .failed, .loggedOut:
      // Odmowa bramki ultracode nie mówi o katalogu: stoi nad „Uruchom” jak reszta odmów, bez
      // rozwijania przeglądarki i bez fokusu na ścieżce.
      formError = UICopy.launchMessage(outcome, fallback: failure)
      if let formError { Announcer.shared.say(formError, priority: .urgent) }
    }
  }
}
#endif
