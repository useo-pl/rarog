#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Pigułki modelu i trybu w rzędzie kontrolek pod polem wiadomości: [spinacz] [model] [tryb] …
// [Wyślij] (`docs/design.md` „Composer"). Tryb widać tam,
// gdzie człowiek dyktuje — `auto` wykonuje polecenia bez pytania. Wynik akcji (odmowa, powód) mówi
// zdanie pod paskiem zakładek (`RarogNavigation.post`) — karta, nigdy modal. Nowy model i tryb
// przynosi strumień listy, nie odpowiedź na tap. Rząd wstawia `SessionViewController+Controls`.
// Właściciel: nagłówek.

struct ComposerPills: View {
  let store: RarogStore
  let sessionId: String
  /// Dymek modelu z komendy apki `/model` albo `/effort` (`+AppCommands`).
  let modelSheetRequests: ModelSheetRequests
  /// The gap between the model and the mode pill. The model pill's visible forms carry it, so a model pill that
  /// stepped aside leaves none.
  static let gap: CGFloat = 6

  var body: some View {
    // Codex: Rarog widzi sam stan — modelu i trybu nie ma czym ruszyć.
    if let session = store.state.sessions[sessionId], ModelPillModel.shows(session) {
      let modeShown = session.herdrMode != nil
      HStack(spacing: 0) {
        if !ModelPillModel.hiddenForUITests(environment: ProcessInfo.processInfo.environment) {
          ModelPill(store: store, session: session, requests: modelSheetRequests, modeShown: modeShown)
        }
        // The mode never gives way: in a tight row the model pill steps down its ladder (`PillLadder`).
        ModePill(store: store, session: session).fixedSize(horizontal: true, vertical: false).layoutPriority(1)
      }
      .task {
        // Etykiety modeli z listy serwera (aliasy); pigułka działa i bez niej — z identyfikatora.
        if store.state.sessionControls.models == nil { await store.loadModels() }
      }
    }
  }
}

// MARK: - Model i effort

/// Prośba o dymek modelu spoza pigułki: komenda apki `/model` albo `/effort` wysłana z pola wiadomości
/// (`SessionViewController+AppCommands`). Jeden obiekt na ekran sesji: ekran prosi (``open()``), a pigułka otwiera
/// dymek tą samą drogą co stuknięcie, więc to ten sam dymek z tymi samymi blokadami.
@MainActor
@Observable
final class ModelSheetRequests {
  /// Numer prośby; każda zmiana to jedno otwarcie.
  private(set) var count = 0

  func open() {
    count += 1
  }
}

/// The pill shows the first form of its ladder (``ModelPillModel/ladder(modeShown:)``) that fits the row: full, the
/// model without its effort, the family, or nothing beside the mode pill. The spoken label stays full.
/// Pigułka modelu otwiera arkusz „Model i effort". W turze i przed świeżym stanem sesji nie gaśnie:
/// wygląda na wyciszoną, a tap otwiera arkusz z jednym zdaniem dlaczego (jak `aria-disabled` w PWA);
/// to samo zdanie czytnik słyszy w podpowiedzi. Ten sam arkusz otwiera komenda apki
/// (``ModelSheetRequests``).
struct ModelPill: View {
  let store: RarogStore
  let session: SessionSummary
  let requests: ModelSheetRequests
  /// The mode pill stands after this one: the gap before it, and the ladder may end with this pill stepping aside.
  let modeShown: Bool
  /// Numer prezentacji arkusza: odpowiedź „Zatwierdź" dotyczy tylko arkusza, z którego wyszła.
  @State private var sheet = SheetPresentation()
  /// Klasa szerokości PREZENTUJĄCEGO: w wąskiej dymek modelu jest arkuszem, więc wysokość daje detent.
  @Environment(\.horizontalSizeClass) private var sizeClass

  var body: some View {
    let state = store.state
    let now = Date()
    // In flight: the target set in the quiet tone with a spinner, until the list shows it or the deadline passes. A
    // tap opens the sheet with the in-flight sentence instead of Apply.
    let pill = ModelPillModel.make(
      session, choices: state.sessionControls.models ?? [], target: state.modelChangeTarget(session.id, now: now))
    let reason = state.modelChangeReason(for: session.id, now: now)
    Button {
      sheet.open()
    } label: {
      let quiet = pill.unknown || reason != nil
      PillLadder(forms: pill.ladder(modeShown: modeShown)) { text in
        HStack(spacing: 4) {
          if pill.switching { ProgressView().controlSize(.mini) }
          // Open, the pill stands lit on the selected control fill, like the circles beside it with their panel open.
          PillLabel(text: text, tone: quiet ? .muted : .neutral, variant: .ctl(.field), open: sheet.current != nil)
        }
        .padding(.trailing, modeShown ? ComposerPills.gap : 0)
      }
      .dynamicTypeSize(...PillLabel.barCeiling)
    }
    .buttonStyle(.plain)
    .accessibilityShowsLargeContentViewer { Text(pill.text) }
    .accessibilityLabel(pill.spoken)
    .accessibilityHint(reason ?? "")
    .accessibilityIdentifier("composer.model")
    // Komenda apki: stojący dymek zostaje (nowy numer prezentacji zamknąłby go i otworzył od nowa).
    .onChange(of: requests.count) {
      if sheet.current == nil { sheet.open() }
    }
    // Bez narzuconej krawędzi strzałki: pigułka stoi przy dolnej krawędzi, system wybiera miejsce.
    .popover(item: Binding(get: { sheet.current }, set: { if $0 == nil { sheet.dismiss() } })) { ticket in
      ModelSheet(
        store: store, sessionId: session.id,
        isCurrent: { sheet.isCurrent(ticket) },
        dismiss: { sheet.close(ticket) },
        compact: sizeClass != .regular)
        .popoverSheetChrome(title: UICopy.modelSheetTitle, fitsContent: true)
        .popoverSurface()
        .presentationCompactAdaptation(.sheet)
    }
  }
}

/// The first of `forms` that fits the width the row offers; `nil` = nothing (the model pill steps aside for the mode
/// pill). Each form keeps its full text (`fixedSize`), so a pill is never cut or drawn empty: the row's slot
/// (`ComposerPillsSlot`) never offers less than the last form.
struct PillLadder<Form: View>: View {
  let forms: [String?]
  @ViewBuilder let form: (String) -> Form

  var body: some View {
    ViewThatFits(in: .horizontal) {
      ForEach(Array(forms.enumerated()), id: \.offset) { _, text in
        if let text {
          form(text).fixedSize(horizontal: true, vertical: false)
        } else {
          Color.clear.frame(width: 0, height: 0)
        }
      }
    }
  }
}

// MARK: - Tryb

/// Tap przełącza `plan` ↔ `auto`; pigułka zostaje klikalna także wtedy, gdy przełączenie
/// poczeka (w locie, sesja przed świeżym stanem), żeby powiedzieć dlaczego. W `plan` delikatny
/// błękit. Wybór trybu nie jest bramką bezpieczeństwa.
struct ModePill: View {
  let store: RarogStore
  let session: SessionSummary
  @Environment(RarogNavigation.self) private var navigation

  var body: some View {
    let busy = store.state.modeToggleInFlight(session.id, now: Date())
    if let pill = ModePillModel.make(session, busy: busy, stale: store.state.sessionStale(session.id)) {
      Button {
        tap(pill)
      } label: {
        HStack(spacing: 4) {
          if busy { ProgressView().controlSize(.mini) }
          PillLabel(text: pill.text, tone: tone(pill.tone), variant: .ctl(.field))
        }
        .dynamicTypeSize(...PillLabel.barCeiling)
      }
      .buttonStyle(.plain)
      .accessibilityShowsLargeContentViewer { Text(pill.text) }
      .accessibilityLabel(pill.spoken)
      .accessibilityHint(pill.blockedReason ?? "")
      .accessibilityIdentifier("composer.mode")
    }
  }

  private func tone(_ tone: ModePillModel.Tone) -> PillLabel.Tone {
    switch tone {
    case .neutral: .neutral
    case .wait: .wait
    case .err: .err
    case .plan: .plan
    case .muted: .muted
    }
  }

  private func tap(_ pill: ModePillModel) {
    guard let mode = session.herdrMode else { return }
    if let reason = pill.blockedReason {
      navigation.post(reason)
      return
    }
    guard pill.target != nil else {
      navigation.post(UICopy.modeNoTarget(mode))
      return
    }
    guard !pill.busy else {
      navigation.post(UICopy.modeBusy)
      return
    }
    let id = session.id
    Task {
      let outcome = await store.toggleMode(id)
      if let message = UICopy.controlMessage(outcome, fallback: UICopy.modeFailed) { navigation.post(message) }
    }
  }
}
#endif
