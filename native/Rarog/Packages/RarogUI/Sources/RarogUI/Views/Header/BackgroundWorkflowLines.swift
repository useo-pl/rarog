#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Workflow run lines under a `workflow` task in the background-tasks section (`BackgroundTasksSection.swift`).

// MARK: - Przebieg workflow

/// Jedna linia sekcji przebiegu. Czytnik dostaje podsumowanie jednym zdaniem (osobny element), fazy jako
/// przyciski z wartością „rozwinięte/zwinięte", agentów rozwiniętych faz po jednym.
struct WorkflowLineView: View {
  let line: WorkflowLine
  let now: Date
  let frozen: Bool
  let toggle: (WorkflowExpansion.Key, Bool) -> Void
  let toggleDone: (WorkflowExpansion.Key) -> Void
  @Environment(\.sectionPlace) private var place

  var body: some View {
    switch line {
    case let .summary(task, summary):
      Text(summary.text)
        .appFont(.caption.monospacedDigit())
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 2)
        .accessibilityLabel(summary.spoken)
        .accessibilityIdentifier(place.workflow("\(task).summary"))
    case let .plan(task, text):
      // Przebieg bez tagów: sam plan, bez glifów i licznika — stanu faz nie znamy.
      Text(text)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .accessibilityIdentifier(place.workflow("\(task).plan"))
    case let .agentsLabel(task):
      agentsLabel
        .padding(.top, 6)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(place.workflow("\(task).agents"))
    case let .phase(item, expanded):
      WorkflowPhaseRowView(item: item, expanded: expanded, frozen: frozen) { toggle(item.key, item.isCurrent) }
    case let .agent(task, agent):
      WorkflowAgentRowView(task: task, agent: agent, now: now, frozen: frozen)
    case let .doneGroup(group, expanded):
      WorkflowDoneGroupRowView(group: group, expanded: expanded) { toggleDone(group.key) }
    }
  }

  /// The label over the agents of a run without phases; the panel writes its labels without capitals.
  @ViewBuilder
  private var agentsLabel: some View {
    switch place {
    case .header:
      Text(UICopy.workflowAgentsLabel.uppercased()).eyebrow()
    case .inspector:
      Text(UICopy.workflowAgentsLabel)
        .appFont(.caption.weight(.semibold))
        .foregroundStyle(Color(uiColor: Palette.muted2))
    }
  }
}

/// Siatka przebiegu: faza, agent i „✓ N skończyło”
/// mają tę samą wysokość linii, a glif każdej z nich stoi w kolumnie tej samej szerokości. Poziom wcina o kolumnę
/// i odstęp, więc glif żywego agenta i wiersza „✓ N skończyło” stoi w osi tytułu fazy, a glif skończonego agenta —
/// w osi napisu „N skończyło” (✓, ● i ○ mają różną szerokość, więc stałe wcięcie nie trafiłoby w żadną oś).
private enum WorkflowGrid {
  /// Kolumna glifu (pt przy domyślnym piśmie).
  static let glyph: CGFloat = 12
  /// Odstęp glifu od tekstu; krok wcięcia poziomu = kolumna + odstęp.
  static let gap: CGFloat = 6
  /// Wysokość linii (pt przy domyślnym piśmie); tekst łamany w kilka linii ją podnosi.
  static let row: CGFloat = 24
}

/// Glif linii przebiegu w kolumnie siatki, półgruby i mały, w piśmie swojej linii.
private struct WorkflowGlyph: View {
  let symbol: String
  let font: AppFont
  let ink: UIColor
  @AppScaledMetric(relativeTo: .footnote) private var width = WorkflowGrid.glyph

  var body: some View {
    Image(systemName: symbol)
      .appFont(font.weight(.semibold))
      .imageScale(.small)
      .foregroundStyle(Color(uiColor: ink))
      .frame(width: width)
      .accessibilityHidden(true)
  }
}

/// Linia przebiegu na siatce: wcięcie poziomu (0 — faza, 1 — żywy agent i „✓ N skończyło”, 2 — skończony agent)
/// i wysokość linii, oba skalowane z pismem. Cała linia jest celem stuknięcia.
private struct WorkflowRowFrame: ViewModifier {
  let level: Int
  @AppScaledMetric(relativeTo: .footnote) private var glyph = WorkflowGrid.glyph
  @AppScaledMetric(relativeTo: .footnote) private var height = WorkflowGrid.row

  func body(content: Content) -> some View {
    content
      .padding(.leading, CGFloat(level) * (glyph + WorkflowGrid.gap))
      // Oddech dla linii łamanej w kilka (faza z dopiskiem, długa nazwa agenta); jednej linii nie podnosi.
      .padding(.vertical, 2)
      .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
      .contentShape(Rectangle())
  }
}

/// Kolor znaku stanu w przebiegu: zieleń tylko dla tego, co pracuje teraz (bez kontaktu ze źródłem gaśnie),
/// ✓ skończonych w `done`, ○ tego, co nie ruszyło, w `muted`. Znak niesie znaczenie, kolor je powtarza.
private func workflowInk(_ state: WorkflowPhaseState, frozen: Bool) -> UIColor {
  switch state {
  case .running: frozen ? Palette.done : Palette.run
  case .done: Palette.done
  case .pending: Palette.muted
  }
}

/// Wiersz fazy: glif stanu, tytuł, `skończeni/ruszyli` i chevron. Bieżąca faza pogrubiona; spoza planu
/// i „bez fazy" z dopiskiem pod tytułem. Faza, która nie ruszyła, nie ma czego rozwinąć — nie jest przyciskiem.
private struct WorkflowPhaseRowView: View {
  let item: WorkflowPhaseItem
  let expanded: Bool
  let frozen: Bool
  let toggle: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.sectionPlace) private var place

  private var identifier: String { place.workflow("\(item.key.task).phase.\(item.title)") }

  var body: some View {
    if item.expandable {
      Button(action: toggle) { label }
        .buttonStyle(.plain)
        .accessibilityLabel(item.spoken)
        .accessibilityValue(expanded ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
        .accessibilityIdentifier(identifier)
    } else {
      label
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(identifier)
    }
  }

  private var label: some View {
    HStack(alignment: .firstTextBaseline, spacing: WorkflowGrid.gap) {
      WorkflowGlyph(symbol: item.symbol, font: .footnote, ink: workflowInk(item.state, frozen: frozen))
      VStack(alignment: .leading, spacing: 0) {
        Text(item.title)
          .appFont(.footnote.weight(item.state == .running && !item.secondary ? .semibold : .regular))
          .foregroundStyle(Color(uiColor: item.state == .running && !item.secondary ? Palette.text : Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
        if let note = item.note {
          Text(note)
            .appFont(.caption)
            .foregroundStyle(Color(uiColor: Palette.muted))
        }
        // W piśmie dostępności licznik schodzi pod tytuł: obok niego tytuł łamał się w środku słowa.
        if typeSize.isAccessibilitySize { count }
      }
      Spacer(minLength: 8)
      if !typeSize.isAccessibilitySize { count }
      if item.expandable {
        Image(systemName: "chevron.right")
          .appFont(.caption.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.muted))
          .rotationEffect(.degrees(expanded ? 90 : 0))
          .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
      }
    }
    .modifier(WorkflowRowFrame(level: 0))
  }

  @ViewBuilder
  private var count: some View {
    if let count = item.count {
      Text(count)
        .appFont(.caption.monospacedDigit())
        .foregroundStyle(Color(uiColor: Palette.muted))
    }
  }
}

/// Agent pod rozwiniętą fazą: `●` żywy z czasem od startu (zieleń; bez kontaktu ze źródłem gaśnie), `✓` skończony
/// w `done`, bez czasu (czasu końca serwer nie daje). Nazwa mono, jak etykiety tagów `[faza · etykieta]`.
private struct WorkflowAgentRowView: View {
  let task: String
  let agent: WorkflowAgentItem
  let now: Date
  let frozen: Bool
  @Environment(\.sectionPlace) private var place

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: WorkflowGrid.gap) {
      WorkflowGlyph(
        symbol: agent.symbol, font: .caption, ink: workflowInk(agent.done ? .done : .running, frozen: frozen))
      Text(agent.name)
        .appFont(.caption.monospaced())
        .foregroundStyle(Color(uiColor: agent.done ? Palette.muted : Palette.text))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      if let since = agent.since {
        Text(RelativeTime.short(since: since, now: now))
          .appFont(.caption.monospacedDigit())
          .foregroundStyle(Color(uiColor: Palette.muted))
      }
    }
    // Żywy glifem w osi tytułu fazy, skończony — w osi napisu swojego wiersza „✓ N skończyło".
    .modifier(WorkflowRowFrame(level: agent.done ? 2 : 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(UICopy.workflowAgentSpoken(agent, now: now))
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier(place.workflow("\(task).agent.\(agent.id)"))
  }
}

/// „✓ 44 skończyło" pod żywymi agentami fazy: przycisk, który ręcznie rozwija listę skończonych (domyślnie
/// zwinięta). Glif w `done`, napis w `muted` (`done` nie trzyma progu tekstu na `surface`). Celem jest cała linia
/// siatki (`WorkflowGrid`); czytnik słyszy, czyja to lista, i wartość „rozwinięte/zwinięte".
private struct WorkflowDoneGroupRowView: View {
  let group: WorkflowDoneGroup
  let expanded: Bool
  let toggle: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.sectionPlace) private var place

  var body: some View {
    Button(action: toggle) {
      HStack(alignment: .firstTextBaseline, spacing: WorkflowGrid.gap) {
        WorkflowGlyph(symbol: "checkmark", font: .caption, ink: Palette.done)
        Text(UICopy.agentsDone(group.count))
          .appFont(.caption)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        Image(systemName: "chevron.right")
          .appFont(.caption.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.muted))
          .rotationEffect(.degrees(expanded ? 90 : 0))
          .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
      }
      .modifier(WorkflowRowFrame(level: 1))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(group.spoken)
    .accessibilityValue(expanded ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
    .accessibilityIdentifier(place.workflow("\(group.key.task).done.\(group.title)"))
  }
}
#endif
