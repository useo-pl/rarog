import RarogCore

/// Znak stanu wiersza zadania „w tle” jako dane (testy na macOS): kropka pracy w `run` albo klepsydra subagenta
/// w postoju w przydymionej zieleni (`runSmoked`). Bez kontaktu ze źródłem oba znaki gasną do `done` (zielony znak
/// przy stojącym zegarze kłamałby).
struct BackgroundTaskMark: Equatable {
  /// The mark's shape: a work dot, or a wait drawn as an hourglass (panel) or a hatched node (the bubble's steps
  /// axis).
  enum Shape: Equatable {
    case dot
    case hourglass
    case hatched
  }

  let shape: Shape
  /// Ton znaku: `.working` (`run`), `.backgroundWait` (`runSmoked`) albo `.quiet` (`done`).
  let tone: StatusTone

  /// `onAxis`: the row stands on the steps axis of the bubble, where a wait is a hatched node.
  static func make(working: Bool, frozen: Bool, onAxis: Bool = false) -> BackgroundTaskMark {
    BackgroundTaskMark(
      shape: working ? .dot : onAxis ? .hatched : .hourglass,
      tone: frozen ? .quiet : working ? .working : .backgroundWait)
  }
}

#if os(iOS)
import RarogContract
import SwiftUI
import UIKit

// Treść sekcji „w tle" bez przewijania i kotwicy: nagłówek i wiersze dostają dane
// i akcje z zewnątrz, a chwilę zegarów — od zegara właściciela (tyka co 1 s, bez kontaktu ze źródłem staje,
// `BackgroundFreeze`).
// Składają ją popover pigułki (`BackgroundTasksPanel`) i prawy panel na iPadzie (`InspectorPanel`);
// każdy dokłada własne przewijanie z kotwicą. Identyfikatory XCUITest mówią, gdzie sekcja stoi
// (`SectionPlace`).
//
// Wiersz („bez elips" i „odróżnij to, co pracuje"): kolumna znaku stanu, PEŁNY opis łamany
// w kolejnych liniach i czas po prawej przy pierwszej linii; pod opisem linia meta `rodzaj · komenda · kto i czym`.
// Stan niesie znak i słowo, kolor praca, postój i błąd: kropka `run` — pracuje, klepsydra `runSmoked` — subagent
// w postoju (bursztyn zostaje dla tego, co czeka na człowieka), bez kontaktu ze źródłem oba znaki gasną do
// `done` (zielony znak przy stojącym zegarze kłamałby; `BackgroundTaskMark`). Zadanie bez startu licznika nie dostaje (liczenie od
// „teraz" pokazałoby świeże „0 s" dla czegoś, co mieli od godziny); po godzinie pod licznikiem stoi „od 20:33".
//
// Subagent w postoju ma pod opisem słowa „czeka na własne zadanie", a jego licznik liczy od początku postoju.
// Pod wierszem subagenta stoją jego własne komendy w tle (`ownTasks`): cała komenda mono, łamana, i czas od jej
// startu — na GAŁĘZI (`Branch`): wcięte do osi opisu, z kreską w osi kolumny znaku. Przy agencie w postoju
// poprzedza je linia „czeka na:", przy agencie, który pracuje, stoją bez tych słów. Wiersz z komendą ma w menu
// kontekstowym (i w akcjach czytnika) „Kopiuj komendę" — komendę surową, z nowymi liniami.
//
// Pod wierszem zadania `workflow` z rozkładem stoi jego przebieg, na tej samej gałęzi: linia
// `1/3 faz · 16 skończyło · 1 pracuje`, PIONOWA lista faz (`✓`/`●`/`○`, tytuł, skończeni/ruszyli), a pod
// rozwiniętą fazą najpierw jej żywi agenci, potem wiersz „✓ N skończyło" rozwijany ręcznie. Kolor idzie za stanem:
// zieleń tylko dla tego, co pracuje teraz, ✓ skończonych w `done`. Bieżąca faza jest rozwinięta sama, inne
// rozwija stuknięcie; odświeżenie co 5 s niczego nie zwija i nie przestawia faz (`WorkflowExpansion` trzyma
// właściciel). Właściciel: nagłówek.

/// Gdzie stoi sekcja: popover nagłówka albo prawy panel — przestrzeń identyfikatorów XCUITest. Popover ma
/// identyfikatory sprzed panelu (`header.background.*`, `header.git.*`, przebieg `workflow.*`), panel — te same
/// z przedrostkiem `inspector.`.
enum SectionPlace: Sendable {
  case header
  case inspector

  /// `header.background.task.<id>` albo `inspector.background.task.<id>`.
  func id(_ suffix: String) -> String {
    switch self {
    case .header: "header.\(suffix)"
    case .inspector: "inspector.\(suffix)"
    }
  }

  /// Rozmiar etykiet sekcji: w prawym panelu 14 pt (`Eyebrow.panelSize`), w popoverze zwykłe 12 pt.
  var eyebrowSize: CGFloat? {
    switch self {
    case .header: nil
    case .inspector: Eyebrow.panelSize
    }
  }

  /// The line of a section label in the right panel at the default text size: 14 pt type on an 18 pt line.
  static let panelEyebrowLine: CGFloat = 18

  /// Przebieg workflow: `workflow.<zadanie>…` w popoverze, `inspector.workflow.<zadanie>…` w panelu.
  func workflow(_ suffix: String) -> String {
    switch self {
    case .header: "workflow.\(suffix)"
    case .inspector: "inspector.workflow.\(suffix)"
    }
  }
}

extension EnvironmentValues {
  /// Miejsce sekcji (`SectionPlace`): panel ustawia `.inspector`, popover zostaje przy domyślnym.
  @Entry var sectionPlace: SectionPlace = .header
}

/// Zegar sekcji „w tle" popovera: tyka co 1 s, a bez kontaktu ze źródłem staje od początku przerwy — treść dostaje
/// chwilę zegarów i znacznik „ostatni znany stan". Regułę i chwilę zamrożenia trzyma `BackgroundFreeze`,
/// wspólny z prawym panelem, który stawia własny zegar poza leniwym stosem (`InspectorPanel`).
struct BackgroundClock<Content: View>: View {
  let store: RarogStore
  let sessionId: String
  @ViewBuilder let content: (_ now: Date, _ frozen: Bool) -> Content

  @State private var freeze = BackgroundFreeze()

  var body: some View {
    let state = store.state
    let sessionStale = state.sessions[sessionId]?.stale == true
    let listStale = state.listStale
    TimelineView(.periodic(from: .now, by: 1)) { context in
      let frozen = freeze.isFrozen(sessionStale: sessionStale, listStale: listStale, now: context.date)
      content(freeze.clock(frozen: frozen, now: context.date), frozen)
        .onChange(of: frozen, initial: true) { _, frozen in
          freeze.settle(frozen: frozen, now: Date())
        }
    }
    .onChange(of: state.global, initial: true) { _, status in
      freeze.observe(status, now: Date())
    }
  }
}

/// Etykieta „W TLE · N" i — gdy ktoś stoi w postoju — po prawej podział „2 pracują · 1 czeka" (`BackgroundHeader`);
/// w piśmie dostępności podział schodzi pod etykietę. Bez kontaktu ze źródłem pod nimi „ostatni znany stan".
/// Ten sam nagłówek w panelu i w popoverze.
struct BackgroundTasksHeader: View {
  let frozen: Bool
  let header: BackgroundHeader
  @Environment(\.sectionPlace) private var place
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if typeSize.isAccessibilitySize {
        title
        split
      } else {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          title
          Spacer(minLength: 8)
          split
        }
      }
      if frozen {
        Label(UICopy.workflowStale, systemImage: "clock")
          .appFont(.caption)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(UICopy.workflowStaleSpoken)
          .accessibilityAddTraits(.isStaticText)
          .accessibilityIdentifier(place.id("background.stale"))
      }
    }
  }

  private var title: some View {
    // Etykieta w `muted` (`Eyebrow`, wspólny styl etykiet sekcji panelu); w prawym panelu większa.
    Text(UICopy.inspectorBackgroundTitle(header.count).uppercased())
      .eyebrow(size: place.eyebrowSize)
      .modifier(PanelEyebrowLine())
      .accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder
  private var split: some View {
    if let split = header.split {
      Text(split)
        .appFont(.caption)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier(place.id("background.split"))
    }
  }
}

/// The 18 pt line of a section label in the right panel, growing with the text; the bubble keeps the type's own line.
struct PanelEyebrowLine: ViewModifier {
  @Environment(\.sectionPlace) private var place
  @AppScaledMetric(relativeTo: .caption) private var line = SectionPlace.panelEyebrowLine

  func body(content: Content) -> some View {
    if place == .inspector {
      content.frame(minHeight: line)
    } else {
      content
    }
  }
}

/// Wiersze sekcji płaską listą (`BackgroundPanel.lines`), BEZ własnego kontenera: rodzic stawia je
/// w swoim stosie i to jego `scrollTargetLayout` czyni z nich cele kotwicy (tożsamość = `BackgroundPanelLine.id`).
struct BackgroundTasksRows: View {
  let lines: [BackgroundPanelLine]
  /// Chwila zegarów — tyka i staje u właściciela zegara (zamrożona sekcja liczy od utraty kontaktu).
  let now: Date
  /// Brak kontaktu ze źródłem: znaki pracy gasną (`BackgroundFreeze`).
  let frozen: Bool
  let toggle: (WorkflowExpansion.Key, Bool) -> Void
  let toggleDone: (WorkflowExpansion.Key) -> Void

  var body: some View {
    ForEach(lines) { line in
      BackgroundTasksRow(
        line: line, now: now, frozen: frozen, toggle: toggle, toggleDone: toggleDone,
        continues: line.id != lines.last?.id)
    }
  }
}

/// Chwila zegarów jednego wiersza: tyka co 1 s, a w zamrożonej sekcji stoi na `frozenAt` (`BackgroundFreeze`
/// właściciela sekcji). Zegar per wiersz trzyma wiersz jako cel kotwicy w stosie panelu.
struct BackgroundTicker<Content: View>: View {
  let frozenAt: Date?
  @ViewBuilder let content: (_ now: Date) -> Content

  var body: some View {
    if let frozenAt {
      content(frozenAt)
    } else {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        content(context.date)
      }
    }
  }
}
#endif
