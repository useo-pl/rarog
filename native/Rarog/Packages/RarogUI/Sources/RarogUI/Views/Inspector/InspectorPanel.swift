#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

/// Prawy panel sesji na iPadzie, a na telefonie ten sam panel w szufladzie
/// (`InspectorDrawer.swift`): W TLE (te same wiersze co popover pigułki, ta
/// sama reguła zamrożenia `BackgroundFreeze`), SKOŃCZONE OSTATNIO (notki zakończenia zadań z ogona transkryptu),
/// SCHEDULED TASKS (`SessionSummary.scheduledTasks`, `InspectorScheduledSection.swift`),
/// ARTEFAKTY (`SessionSummary.artifacts`), PULL REQUESTY (`SessionSummary.pullRequests`), THREADS of a coordinator
/// (`InspectorThreadsSection.swift`: open threads from the list, closed ones from `RarogStore.closedThreads`) i FILES
/// (`InspectorFilesSection.swift`) w JEDNYM przewijaniu z JEDNĄ kotwicą — wierszem „w tle" albo nagłówkiem sekcji.
/// Co sekundę tyka tylko sekcja W TLE (w każdym wierszu osobno, a zamrożenie liczy niewidoczny zegar panelu poza
/// stosem); wiersz skończonego zadania, artefaktu i PR liczy „ile temu" od nowa co pół minuty. The Files tree
/// comes from `RarogStore.fileTree` (listings and the change list, or the `git-status` frame in the fallback
/// source); the patch of a file is read only by the diff window (`RarogNavigation.openDiff`). Kotwica i rozwinięcia
/// faz należą do sesji (`RarogInspector`), zwinięcie całego drzewa — do urządzenia; okno diffa zamyka zmiana ekranu
/// (`RarogNavigation.detail`).
/// Właściciel: panel.
struct InspectorPanel: View {
  let store: RarogStore
  let sessionId: String
  /// Strumień sesji bez kontaktu: zmiany w katalogu to ostatni znany stan.
  let gitStale: Bool
  /// The column beside the transcript (the iPad) or the drawer over the session (a phone, `InspectorDrawer.swift`).
  var placement: InspectorPlacement = .column
  @Environment(RarogNavigation.self) private var navigation
  /// Zamrożenie zegarów sekcji W TLE. Trzyma je panel, a liczy zegar w tle panelu — POZA leniwym stosem, więc
  /// działa także wtedy, gdy nagłówek sekcji jest przewinięty poza ekran.
  @State private var freeze = BackgroundFreeze()
  /// Merged and closed PRs unfolded. Folded by default; the panel is rebuilt for each session (`DetailView`, `.id`),
  /// so another session, or the panel closing, folds them again.
  @State private var settledOpen = false
  /// Closed threads of THREADS whose items stand unfolded (`ThreadGroup.expansionKey`); rebuilt with the panel like
  /// `settledOpen`.
  @State private var threadItemsOpen: Set<String> = []
  /// Ile klawiatura ekranowa zasłania panel od dołu (panel stoi pod `.ignoresSafeArea(.keyboard)` razem z ekranem
  /// sesji, więc odmierza ją sam).
  @State private var keyboard: CGFloat = 0
  /// The moment the Scheduled Tasks rows are chosen at: moved by `ScheduledTasksClock` when the visible set changes,
  /// on a new list from the server and on return to the foreground, so an expired task leaves without a new frame
  /// and a task that arrives already expired never shows.
  @State private var scheduleNow = Date()
  @Environment(\.scenePhase) private var scenePhase
  /// QuickLook for the Files tree, anchored in this panel; the model owns each copy until the preview takes it.
  @State private var previewPresenter = FilePreviewPresenter()
  @State private var previewModel: FilePreviewModel?

  var body: some View {
    let state = store.state
    let inspector = navigation.inspector
    let session = state.sessions[sessionId]
    let tasks = session?.backgroundTasks ?? []
    let lines = BackgroundPanel.lines(
      tasks, in: session?.state, choices: state.sessionControls.models ?? [],
      expansion: inspector.expansions[sessionId] ?? WorkflowExpansion())
    let fresh = state.transcripts[sessionId]?.git
    let changes = InspectorChanges.make(meta: GitMeta(session: session, fresh: fresh), fresh: fresh, stale: gitStale)
    let finished = FinishedTasks.rows(state.transcripts[sessionId]?.messages ?? [])
    let scheduledTasks = session?.scheduledTasks ?? []
    let scheduled = ScheduledTaskRows.rows(scheduledTasks, now: scheduleNow)
    let artifacts = ArtifactRows.rows(session?.artifacts ?? [])
    let pullRequests = PullRequestRows.rows(session?.pullRequests ?? [])
    let threads = InspectorThreads.groups(
      coordinator: session, open: state.openThreads(ofCoordinator: sessionId),
      closed: store.closedThreads.threads(sessionId), listStale: state.listStale)
    placed(ScrollView {
      LazyVStack(alignment: .leading, spacing: 0) {
        // Nagłówek i wiersze tylko czytają zamrożenie panelu; wiersze tykają pod własnym zegarem od tej samej chwili.
        // Wiersz musi być bezpośrednim dzieckiem stosu z `scrollTargetLayout`, żeby był celem kotwicy, a
        // `TimelineView` wokół całej sekcji tego nie gwarantuje (`InspectorUITests`).
        BackgroundTasksHeader(frozen: freeze.frozenAt != nil, header: BackgroundHeader(tasks))
          .padding(.bottom, 10)
          .id(InspectorModel.backgroundAnchor)
        if lines.isEmpty {
          Text(UICopy.inspectorNothingInBackground)
            .appFont(.subheadline)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .accessibilityIdentifier("inspector.background.empty")
        }
        ForEach(lines) { line in
          BackgroundTicker(frozenAt: freeze.frozenAt) { now in
            BackgroundTasksRow(
              line: line, now: now, frozen: freeze.frozenAt != nil,
              toggle: { key, current in expand(inspector) { $0.toggle(key, current: current) } },
              toggleDone: { key in expand(inspector) { $0.toggleDone(key) } })
          }
        }
        if !finished.isEmpty {
          InspectorFinishedSection(rows: finished)
        }
        if !scheduled.isEmpty {
          InspectorScheduledSection(rows: scheduled)
        }
        if !artifacts.isEmpty {
          InspectorArtifactsSection(rows: artifacts)
        }
        if !pullRequests.isEmpty {
          InspectorPullRequestsSection(
            rows: pullRequests, settledOpen: settledOpen,
            toggleSettled: { settledOpen.toggle() })
        }
        if !threads.isEmpty {
          InspectorThreadsSection(
            groups: threads, closedExpanded: inspector.closedThreadsExpanded,
            toggleClosed: { inspector.setClosedThreadsExpanded(!inspector.closedThreadsExpanded) },
            itemsOpen: threadItemsOpen,
            toggleItems: { id in
              if threadItemsOpen.remove(id) == nil { threadItemsOpen.insert(id) }
            })
        }
        InspectorFilesContainer(
          store: store, sessionId: sessionId, git: fresh, changes: changes, placement: placement,
          actions: filesActions)
      }
      .scrollTargetLayout()
      .padding(.horizontal, 20)
      .padding(.top, 18)
      .padding(.bottom, 24)
    }
    .scrollPosition(id: anchor(inspector), anchor: .top)
    .environment(\.sectionPlace, .inspector)
    .environment(\.waitCheckScope, WaitCheckScope(store: store, sessionId: sessionId)))
    .background { FilePreviewAnchor(presenter: previewPresenter) }
    // Zegar zamrożenia W TLE poza leniwym stosem: żyje, dopóki stoi panel, niezależnie od przewinięcia.
    .background { freezeClock(state) }
    .background { ScheduledTasksClock(tasks: scheduledTasks) { scheduleNow = $0 } }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { scheduleNow = Date() }
    }
    .onChange(of: scheduledTasks) { _, _ in scheduleNow = Date() }
    .onChange(of: BackgroundPanel.currentKeys(tasks), initial: true) { _, keys in
      expand(inspector) { $0.noteCurrent(keys) }
    }
    .onChange(of: state.global, initial: true) { _, status in
      freeze.observe(status, now: Date())
    }
    // The tree of this session, and a coordinator's closed threads, ask the server only while the panel stands. The
    // panel is rebuilt per session, and the old one may leave after the new one came: it closes each only when it is
    // still its own.
    .onAppear {
      store.fileTree.panelOpened(sessionId)
      store.closedThreads.panelOpened(sessionId)
    }
    .onDisappear {
      if store.fileTree.openSessionId == sessionId { store.fileTree.panelClosed() }
      if store.closedThreads.openSessionId == sessionId { store.closedThreads.panelClosed() }
      // A fetch in flight has no preview to go to any more: its copy is deleted when it arrives.
      previewModel?.cancel()
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(UICopy.inspectorLabel)
    .accessibilityIdentifier("inspector.panel")
  }

  /// Column: the box (`ColumnBox`) in the width from `RarogInspector.boxWidth`, and the panel's own keyboard
  /// measurement; its place and width handle stand in `MainSplitView`. Drawer: the same box in the drawer's width,
  /// with no handle (`InspectorDrawer.swift`).
  @ViewBuilder
  private func placed(_ scroll: some View) -> some View {
    switch placement {
    case .column:
      scroll
        .safeAreaPadding(.bottom, keyboard)
        .frame(width: navigation.inspector.boxWidth)
        .frame(maxHeight: .infinity)
        .background { KeyboardProbe { keyboard = $0 } }
        .modifier(ColumnBox())
    case let .drawer(width):
      scroll
        .safeAreaPadding(.bottom, keyboard)
        .frame(width: InspectorModel.boxWidth(of: width))
        .frame(maxHeight: .infinity)
        .background { KeyboardProbe { keyboard = $0 } }
        .modifier(ColumnBox())
    }
  }

  /// Tyk co 1 s, który ocenia regułę „bez kontaktu ze źródłem" (próg „łączę…" po sekundzie) i zapisuje chwilę
  /// zamrożenia przy zmianie. Niewidoczny, panel przerysowuje się tylko przy zamrożeniu i odmrożeniu.
  private func freezeClock(_ state: AppState) -> some View {
    let sessionStale = state.sessions[sessionId]?.stale == true
    let listStale = state.listStale
    return TimelineView(.periodic(from: .now, by: 1)) { context in
      let frozen = freeze.isFrozen(sessionStale: sessionStale, listStale: listStale, now: context.date)
      Color.clear
        .onChange(of: frozen, initial: true) { _, frozen in freeze.settle(frozen: frozen, now: Date()) }
    }
    .accessibilityHidden(true)
  }

  /// The gestures of the Files rows: folding goes to the tree store, the diff window opens on one file (every opening
  /// is a fresh read of the list and of that file's patch), Copy Path writes the clipboard.
  private var filesActions: InspectorFilesActions {
    InspectorFilesActions(
      toggle: { [store, sessionId] dir, expanded in store.fileTree.setExpanded(dir, expanded, in: sessionId) },
      preview: { path in preview(path) },
      diff: { [navigation, sessionId] path in navigation.openDiff(sessionId: sessionId, path: path) },
      copy: InspectorFilesActions.copyToClipboard)
  }

  /// A tap on a file the server can send, or Preview in its menu: the file is fetched and shown in QuickLook over
  /// this panel; a refusal or a lost connection becomes a bubble and the tree stays.
  private func preview(_ path: String) {
    let model =
      previewModel
      ?? FilePreviewModel.session(
        sessionId, store: store, present: { [previewPresenter] in previewPresenter.present($0) },
        notice: { NotificationCenter.default.post(name: .rarogAppNotice, object: $0) })
    previewModel = model
    model.open(path)
  }

  /// Rozwinięcia faz TEJ sesji.
  private func expand(_ inspector: RarogInspector, _ change: (inout WorkflowExpansion) -> Void) {
    change(&inspector.expansions[sessionId, default: WorkflowExpansion()])
  }

  /// Kotwica TEJ sesji: powrót do sesji wraca na jej miejsce, inna sesja nie dostaje cudzego.
  private func anchor(_ inspector: RarogInspector) -> Binding<String?> {
    Binding(get: { inspector.anchors[sessionId] }, set: { inspector.anchors[sessionId] = $0 })
  }
}

// MARK: - Skończone ostatnio

/// Ostatnie zakończenia zadań w tle (do `FinishedTasks.limit`), ciszej niż to, co trwa (`FinishedTaskRowView`,
/// wspólny z popoverem). Wiersze płasko, bez kontenera — każdy jest celem kotwicy panelu.
private struct InspectorFinishedSection: View {
  let rows: [FinishedTaskRow]

  var body: some View {
    BackgroundSectionTitle(text: UICopy.inspectorFinishedTitle)
      .padding(.top, 18)
      .padding(.bottom, 10)
      .id(InspectorModel.finishedAnchor)
      .accessibilityIdentifier("inspector.finished.title")
    ForEach(rows) { row in
      FinishedTaskRowView(row: row, identifier: "inspector.finished.\(row.id)")
    }
  }
}

// MARK: - Artefakty

/// ARTEFAKTY: strony na claude.ai opublikowane w bieżącej rozmowie sesji, najnowsza publikacja pierwsza;
/// sekcja stoi tylko z wierszami i się nie zwija (zmierzone maksimum to cztery). Nad etykietą kreska jak nad
/// PLIKAMI. Wiersze płasko, bez kontenera — każdy jest celem kotwicy panelu.
private struct InspectorArtifactsSection: View {
  let rows: [ArtifactRow]

  var body: some View {
    Rectangle()
      .fill(Color(uiColor: Palette.border))
      .frame(height: 1)
      .padding(.top, 22)
      .accessibilityHidden(true)
    BackgroundSectionTitle(text: UICopy.inspectorArtifactsTitle)
      .padding(.top, 18)
      .padding(.bottom, 6)
      .id(InspectorModel.artifactsAnchor)
      .accessibilityIdentifier("inspector.artifacts.title")
    ForEach(rows) { row in
      ArtifactRowView(row: row)
    }
  }
}

// MARK: - Pull requesty

/// PULL REQUESTY (`docs/pull-requests.md`): PR-y właściciela powiązane z bieżącą rozmową sesji wpisem `pr-link`,
/// najnowszy pierwszy; sekcja stoi tylko z wierszami (serwer wysyła najwyżej 20).
/// Kreska nad etykietą i wiersze płasko, bez kontenera, jak ARTEFAKTY — każdy wiersz jest celem kotwicy panelu.
/// Open, draft and unknown-state PRs stay in view; merged and closed ones fold under one row at the end
/// (`PullRequestRows.split`), folded by default.
private struct InspectorPullRequestsSection: View {
  let rows: [PullRequestRow]
  let settledOpen: Bool
  let toggleSettled: () -> Void

  var body: some View {
    let split = PullRequestRows.split(rows)
    Rectangle()
      .fill(Color(uiColor: Palette.border))
      .frame(height: 1)
      .padding(.top, 22)
      .accessibilityHidden(true)
    BackgroundSectionTitle(text: UICopy.inspectorPullRequestsTitle)
      .padding(.top, 18)
      .padding(.bottom, 6)
      .id(InspectorModel.pullRequestsAnchor)
      .accessibilityIdentifier("inspector.pullRequests.title")
    ForEach(split.shown) { row in
      PullRequestRowView(row: row)
    }
    if !split.folded.isEmpty {
      PullRequestsSettledRow(count: split.folded.count, open: settledOpen, toggle: toggleSettled)
      if settledOpen {
        ForEach(split.folded) { row in
          PullRequestRowView(row: row)
        }
      }
    }
  }
}

/// "Merged and Closed (3)" at the end of the PR section: a button that unfolds the merged and closed PRs under it.
/// The chevron sits in the glyph column of the PR rows and turns like the phase and directory chevrons; the label in
/// `text2`, the count in `muted2` like the rest of the metadata. VoiceOver hears the label with the count and the
/// expanded or collapsed value.
private struct PullRequestsSettledRow: View {
  let count: Int
  let open: Bool
  let toggle: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  var body: some View {
    Button(action: toggle) {
      HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
        RowMark(capMid: capMid) {
          Image(systemName: "chevron.right")
            .appFont(.caption.weight(.semibold))
            .imageScale(.small)
            .foregroundStyle(Color(uiColor: Palette.muted2))
            .rotationEffect(.degrees(open ? 90 : 0))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: open)
        }
        Text(UICopy.pullRequestsSettled)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.text2))
        Text(UICopy.pullRequestsSettledCount(count))
          .appFont(.footnote.monospacedDigit())
          .foregroundStyle(Color(uiColor: Palette.muted2))
        Spacer(minLength: 8)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(UICopy.pullRequestsSettledSpoken(count))
    .accessibilityValue(open ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
    .accessibilityIdentifier("inspector.pullRequests.settled")
  }
}

// MARK: - Klawiatura ekranowa

/// Ile klawiatura ekranowa zasłania widok od dołu — z `keyboardLayoutGuide` UIKit (bez dolnej safe area: guide
/// bez klawiatury stoi wtedy na dolnej krawędzi widoku i daje zero).
private struct KeyboardProbe: UIViewRepresentable {
  let report: (CGFloat) -> Void

  func makeUIView(context: Context) -> ProbeView {
    let view = ProbeView()
    view.report = report
    return view
  }

  func updateUIView(_ view: ProbeView, context: Context) {
    view.report = report
  }

  final class ProbeView: UIView {
    var report: ((CGFloat) -> Void)?
    private let marker = UIView()
    private var last: CGFloat = -1

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      isAccessibilityElement = false
      keyboardLayoutGuide.usesBottomSafeArea = false
      marker.translatesAutoresizingMaskIntoConstraints = false
      addSubview(marker)
      NSLayoutConstraint.activate([
        marker.leadingAnchor.constraint(equalTo: leadingAnchor),
        marker.widthAnchor.constraint(equalToConstant: 0),
        marker.heightAnchor.constraint(equalToConstant: 0),
        marker.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
      ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:)") }

    override func layoutSubviews() {
      super.layoutSubviews()
      let overlap = max(0, bounds.height - marker.frame.minY)
      guard abs(overlap - last) > 0.5 else { return }
      last = overlap
      let report = report
      // Poza przebiegiem układu: zapis stanu SwiftUI w `layoutSubviews` odpalałby kolejny układ w tym samym.
      DispatchQueue.main.async { report?(overlap) }
    }
  }
}

/// Where the panel stands: the column beside the transcript (the iPad) or the drawer over the session (a phone).
enum InspectorPlacement: Equatable {
  /// Kolumna 320 pt z kreską od transkryptu; panel sam odmierza klawiaturę.
  case column
  /// The drawer over the session (a phone): the box in the drawer's frame `width`; the panel measures the keyboard
  /// itself.
  case drawer(width: Double)
}

#endif
