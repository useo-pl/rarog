#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Rows of the background-tasks section (`BackgroundTasksSection.swift`): the task row, its branch with own
// commands, the shared row grid and the finished-task row.

/// Jedna linia sekcji: wiersz zadania, własna komenda subagenta (z linią „czeka na:" nad nimi przy agencie
/// w postoju) albo linia przebiegu workflow. Prawy panel stawia każdą pod własnym zegarem
/// (`BackgroundTicker`): wiersz ma być bezpośrednim dzieckiem stosu z `scrollTargetLayout` (cel kotwicy), a
/// `TimelineView` wokół całej sekcji tego nie gwarantuje.
struct BackgroundTasksRow: View {
  let line: BackgroundPanelLine
  let now: Date
  let frozen: Bool
  let toggle: (WorkflowExpansion.Key, Bool) -> Void
  let toggleDone: (WorkflowExpansion.Key) -> Void
  /// Another line follows this one: the bubble's steps axis runs on from the task's node.
  var continues = true

  var body: some View {
    switch line {
    case let .task(task):
      VStack(alignment: .leading, spacing: 0) {
        BackgroundTaskRowView(row: task, now: now, frozen: frozen)
        if let check = task.check { WaitCheckButton(check: check, task: task.id) }
      }
      .modifier(StepAxis(continues: continues))
    case .ownLabel:
      // Dla czytnika niema: każda komenda pod nią mówi pełne zdanie („czeka na: pnpm test, od 21 minut").
      Text(UICopy.ownTasksAwaited)
        .appFont(.caption)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .padding(.top, 2)
        .modifier(Branch())
        .accessibilityHidden(true)
    case let .ownTask(own):
      OwnTaskRowView(row: own, now: now)
        .modifier(Branch())
    case let .workflow(workflow):
      WorkflowLineView(line: workflow, now: now, frozen: frozen, toggle: toggle, toggleDone: toggleDone)
        .modifier(Branch())
    }
  }
}

// MARK: - Siatka wiersza

/// Szerokość kolumny znaku i położenie znaku względem pierwszej linii tekstu — wspólne dla wierszy „w tle",
/// gałęzi i wierszy skończonych, skalowane z pismem.
struct RowGrid {
  /// Kolumna znaku stanu (pt przy domyślnym piśmie).
  static let column: CGFloat = 14
  /// Odstęp kolumny znaku od tekstu; oś opisu = kolumna + odstęp.
  static let gap: CGFloat = 8
}

/// Znak stanu w kolumnie wiersza: wyśrodkowany na połowie wersalika pierwszej linii (`firstTextBaseline` minus
/// połowa wersalika), więc stoi przy pierwszej linii opisu także wtedy, gdy opis łamie się w kilka. Wspólny
/// z wierszem artefaktu w prawym panelu (`ArtifactRowView`) — ta sama gramatyka, nie kopia.
struct RowMark<Mark: View>: View {
  /// Połowa wersalika pisma pierwszej linii (subheadline ≈ 5,3 pt, footnote ≈ 4,6 pt), skalowana z pismem.
  let capMid: CGFloat
  @ViewBuilder let mark: () -> Mark
  @AppScaledMetric(relativeTo: .subheadline) private var column = RowGrid.column

  var body: some View {
    mark()
      .frame(width: column)
      .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capMid }
      .accessibilityHidden(true)
  }
}

/// Gałąź pod wierszem zadania: dzieci (własne komendy subagenta, przebieg workflow) wcięte do osi opisu, z pionową
/// kreską w osi kolumny znaku. Kreska jest tłem CAŁEJ linii razem z jej odstępem, więc rodzeństwo składa się
/// w ciągłą gałąź (linie muszą zostać rodzeństwem wiersza — cele kotwicy panelu).
struct Branch: ViewModifier {
  @AppScaledMetric(relativeTo: .subheadline) private var column = RowGrid.column
  @Environment(\.sectionPlace) private var place

  func body(content: Content) -> some View {
    // In the bubble the branch line is the steps axis itself (`StepAxis`), so the children hang on it.
    let axis = place == .header
    let width: CGFloat = axis ? StepAxis.width : 1
    content
      .padding(.leading, column + RowGrid.gap)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(alignment: .leading) {
        Rectangle()
          .fill(axis ? StepAxis.ink : Color(uiColor: Palette.border))
          .frame(width: width)
          .offset(x: (column - width) / 2)
          .accessibilityHidden(true)
      }
  }
}

/// The bubble's steps axis: a line in the mark column from under a task's node down to the next task's node,
/// drawn as the background of each line (the lines stay siblings, the panel's scroll anchors). The last task has
/// no line under it. The right-hand panel keeps its rows without the axis.
struct StepAxis: ViewModifier {
  static let width: CGFloat = 1.5
  static var ink: Color { Color(uiColor: Palette.muted2).opacity(0.4) }

  let continues: Bool
  @Environment(\.sectionPlace) private var place
  @AppScaledMetric(relativeTo: .subheadline) private var column = RowGrid.column
  /// Where the line starts: under the node of the first line (row padding, the node's centre at the first
  /// baseline, half the tallest node and a small gap), scaled with the type.
  @AppScaledMetric(relativeTo: .subheadline) private var top: CGFloat = 25
  /// The row's bottom padding: the line runs on into the next row, up to that row's node.
  @AppScaledMetric(relativeTo: .subheadline) private var overrun: CGFloat = 8

  func body(content: Content) -> some View {
    if place == .header && continues {
      content.background(alignment: .topLeading) {
        Rectangle()
          .fill(Self.ink)
          .frame(width: Self.width)
          .padding(.top, top)
          .padding(.bottom, -overrun)
          .frame(width: column)
          .accessibilityHidden(true)
      }
    } else {
      content
    }
  }
}

/// A waiting task's node on the steps axis: a circle hatched with diagonal stripes in the mark's ink, with a rim
/// in the same ink.
struct HatchedNode: View {
  let ink: Color
  let size: CGFloat

  var body: some View {
    Canvas { context, canvas in
      context.clip(to: Path(ellipseIn: CGRect(origin: .zero, size: canvas)))
      var stripes = Path()
      let step: CGFloat = 4.5 * 2.squareRoot()
      var x = -canvas.height
      while x < canvas.width {
        stripes.move(to: CGPoint(x: x, y: canvas.height))
        stripes.addLine(to: CGPoint(x: x + canvas.height, y: 0))
        x += step
      }
      context.stroke(stripes, with: .color(ink), lineWidth: 2)
    }
    .overlay(Circle().strokeBorder(ink, lineWidth: 1.5))
    .frame(width: size, height: size)
  }
}

/// „Kopiuj komendę" w menu kontekstowym i w akcjach czytnika — komenda surowa z kontraktu (heredoc z nowymi
/// liniami). Wiersz bez komendy zostaje bez menu.
private struct CopyCommand: ViewModifier {
  let raw: String?

  func body(content: Content) -> some View {
    if let raw {
      content
        .contextMenu {
          Button(UICopy.copyCommand, systemImage: "doc.on.doc") { UIPasteboard.general.string = raw }
        }
        .accessibilityAction(named: UICopy.copyCommand) { UIPasteboard.general.string = raw }
    } else {
      content
    }
  }
}

// MARK: - Wiersz zadania

private struct BackgroundTaskRowView: View {
  let row: BackgroundTaskRow
  let now: Date
  let frozen: Bool
  @Environment(\.sectionPlace) private var place
  @AppScaledMetric(relativeTo: .subheadline) private var capMid: CGFloat = 5.3
  @AppScaledMetric(relativeTo: .subheadline) private var dot: CGFloat = 6
  /// The bubble's steps axis: a larger work node and a hatched wait node.
  @AppScaledMetric(relativeTo: .subheadline) private var axisDot: CGFloat = 8
  @AppScaledMetric(relativeTo: .subheadline) private var hatched: CGFloat = 14

  var body: some View {
    // Opis pierwszy, przy znaku stanu; pod nim linia „stan · czas", potem meta (jak „pracuje · 6 min"
    // na liście sesji). Czas pod opisem, nie obok: opis ma całą szerokość wiersza.
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      RowMark(capMid: capMid) { mark }
      VStack(alignment: .leading, spacing: 3) {
        Text(row.text.isEmpty ? "—" : row.text)
          .appFont(.subheadline)
          .foregroundStyle(Color(uiColor: Palette.text))
          .fixedSize(horizontal: false, vertical: true)
        // Stan i czas stoją PRZED linią meta: to one mówią, czy agent pracuje i od kiedy.
        if let warning = row.warning {
          BackgroundWaitWarningLine(warning: warning, now: now, since: row.since(now: now), frozen: frozen)
        } else {
          StateLine(parts: status)
        }
        meta
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    // Cecha tekstu: element złożony bez cechy audyt brał za kontrolkę („za mały cel dotyku").
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken(now: now))
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier(place.id("background.task.\(row.id)"))
    .modifier(CopyCommand(raw: row.rawCommand))
  }

  /// Kropka pracy (`run`) albo klepsydra postoju (`runSmoked`); bez kontaktu ze źródłem obie w `done`.
  @ViewBuilder
  private var mark: some View {
    let onAxis = place == .header
    let mark = BackgroundTaskMark.make(working: row.working, frozen: frozen, onAxis: onAxis)
    // A long wait on an own command turns the hourglass to the warning's colour, unless the source is out of contact.
    let ink = Color(uiColor: Palette.tone(frozen || row.warning == nil ? mark.tone : BackgroundWaitWarning.tone))
    switch mark.shape {
    case .hourglass:
      Image(systemName: "hourglass")
        .appFont(.caption.weight(.semibold))
        .imageScale(.small)
        .foregroundStyle(ink)
    case .hatched:
      HatchedNode(ink: ink, size: hatched)
    case .dot:
      Circle()
        .fill(ink)
        .frame(width: onAxis ? axisDot : dot, height: onAxis ? axisDot : dot)
    }
  }

  /// `rodzaj · narzędzia komendy · kto i czym`: rodzaj cichszym atramentem, reszta w `muted`; łamie się jak opis.
  private var meta: some View {
    let kind = Text(row.kind).foregroundStyle(Color(uiColor: place.metaInk))
    let line: Text = row.detail.isEmpty ? kind : Text("\(kind) · \(row.detail)")
    return line
      .appFont(.caption.monospaced())
      .foregroundStyle(Color(uiColor: place.clockInk))
      .fixedSize(horizontal: false, vertical: true)
  }

  /// „czeka na własne zadanie · 18 min", „5 min", po godzinie „2 h 05 · od 20:33": stan i licznik w `muted`
  /// (praca od startu zadania, postój od swojego początku — `BackgroundTaskRow.clockSince`), „od …" ciszej.
  private var status: [StateLine.Part] {
    row.status(now: now).map { StateLine.Part(text: $0, ink: place.clockInk) }
      + (row.since(now: now).map { [StateLine.Part(text: $0, ink: place.metaInk)] } ?? [])
  }
}

/// Linia „stan · czas" pod opisem wiersza („5 min", „czeka na własne zadanie · 18 min", „kod 1 · 2 h temu ·
/// 12:31"): człony sklejone „ · ", każdy w swoim atramencie, pismo zwykłe z cyframi w stałej szerokości. Bez
/// członów linii nie ma. Wspólna dla wierszy „w tle", skończonych i artefaktów.
struct StateLine: View {
  struct Part {
    let text: String
    let ink: UIColor
  }

  let parts: [Part]
  @Environment(\.sectionPlace) private var place

  var body: some View {
    if let first = parts.first {
      parts.dropFirst()
        .reduce(Text(first.text).foregroundStyle(Color(uiColor: first.ink))) { line, part in
          Text("\(line) · \(Text(part.text).foregroundStyle(Color(uiColor: part.ink)))")
        }
        .appFont(.caption.monospacedDigit())
        .foregroundStyle(Color(uiColor: place.metaInk))
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// Własna komenda subagenta w jednej linii: narzędzia komendy mono (`OwnTaskRow.tools`; pełną ma „Kopiuj
/// komendę") i za nimi czas od jej startu. Bez treści komendy stoi samo słowo „komenda", bez startu nie ma licznika.
private struct OwnTaskRowView: View {
  let row: OwnTaskRow
  let now: Date
  @Environment(\.sectionPlace) private var place
  @Environment(\.dynamicTypeSize) private var typeSize
  @AppScaledMetric(relativeTo: .caption) private var capMid: CGFloat = 4.3
  @AppScaledMetric(relativeTo: .caption) private var ring: CGFloat = 6

  var body: some View {
    // In the bubble the command hangs on its own small hollow node, a step under its agent.
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      if place == .header {
        RowMark(capMid: capMid) {
          Circle()
            .strokeBorder(Color(uiColor: Palette.muted2), lineWidth: 1.5)
            .frame(width: ring, height: ring)
        }
      }
      line
        .appFont(.caption.monospacedDigit())
        .foregroundStyle(Color(uiColor: Palette.muted2))
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 3)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken(now: now))
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier(place.id("background.task.\(row.task).own.\(row.ownId)"))
    .modifier(CopyCommand(raw: row.rawCommand))
  }

  private var line: Text {
    let command = Text(row.text)
      .appFont(row.command == nil ? .caption : .caption.monospaced(), typeSize)
      .foregroundStyle(Color(uiColor: Palette.muted))
    guard let startedAt = row.startedAt else { return command }
    return Text("\(command) · \(RelativeTime.short(since: startedAt, now: now))")
  }
}

// MARK: - Skończone ostatnio (panel i popover)

/// A section label. The bubble: the shared label style (`Eyebrow`, capitals). The right panel: the words as written, in
/// the proportional system face, 16 pt semibold on a 21 pt line at the default text size, growing and shrinking with
/// `caption`, in `muted`.
struct BackgroundSectionTitle: View {
  let text: String
  @Environment(\.sectionPlace) private var place
  @AppScaledMetric(relativeTo: .caption) private var size: CGFloat = 16
  @AppScaledMetric(relativeTo: .caption) private var line: CGFloat = Self.panelLine

  /// The label's line at the default text size.
  static let panelLine: CGFloat = 21

  private var panelFont: Font { .system(size: size, weight: .semibold) }

  var body: some View {
    label.accessibilityAddTraits(.isHeader)
  }

  @ViewBuilder
  private var label: some View {
    switch place {
    case .header:
      Text(text.uppercased()).eyebrow()
    case .inspector:
      Text(text)
        .font(panelFont)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .frame(minHeight: line)
    }
  }
}

extension View {
  /// Opens a section of the right panel after the first: a faint line across the content over the section's label.
  /// `inset` is the height a label row carries over the label's own line on each side (the FILES row with its
  /// controls), so every label stands at one distance from its line.
  /// The label's accessibility identifier goes on the label, before this modifier: after it, it names the whole band.
  func panelSectionStart(inset: CGFloat = 0) -> some View {
    frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, SectionPlace.panelLabelGap - inset)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(Color(uiColor: Palette.rowSeparator))
          .frame(height: 1)
          .accessibilityHidden(true)
      }
      .padding(.top, SectionPlace.panelSectionGap)
  }
}

/// Zakończenie zadania w tle — wspólne dla panelu (do 6) i popovera (do 3). Historia stoi ciszej niż to, co
/// trwa: znak wyniku (✓ ■ ? w `done`, ✗ w `err`), nazwa `footnote` w `text2` (niepowodzenie w `text`), pod nią
/// jedna linia „stan · czas": dopisek wyniku (kod wyjścia czerwienią), ile temu i godzina, od doby dzień —
/// „kod 1 · 2 h temu · 12:31" (rodzaju wiersz nie podpisuje). Nazwa pełna (serwer tnie ją do
/// 80 znaków).
struct FinishedTaskRowView: View {
  let row: FinishedTaskRow
  /// `inspector.finished.<id>` w panelu, `header.finished.<id>` w popoverze.
  let identifier: String
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6
  @Environment(\.sectionPlace) private var place
  @Environment(\.dynamicTypeSize) private var typeSize

  /// Co ile wiersz liczy „ile temu" od nowa: skala to minuty, więc pół minuty wystarcza.
  static let refresh: TimeInterval = 30

  /// The bubble puts a finished task on one line with its time; the panel and an accessibility text size keep the
  /// time under the name.
  private var oneLine: Bool { place == .header && !typeSize.isAccessibilitySize }

  private var title: some View {
    Text(row.title)
      .appFont(.footnote)
      .foregroundStyle(Color(uiColor: row.failed ? Palette.text : place.nameInk))
      .fixedSize(horizontal: false, vertical: true)
  }

  var body: some View {
    // Zegar per wiersz, jak `BackgroundTicker`: wiersz zostaje bezpośrednim dzieckiem stosu z kotwicą panelu.
    TimelineView(.periodic(from: .now, by: Self.refresh)) { context in
      content(now: context.date)
    }
  }

  private func content(now: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      RowMark(capMid: capMid) {
        Image(systemName: symbol)
          .appFont(.caption.weight(.semibold))
          .imageScale(.small)
          .foregroundStyle(Color(uiColor: row.failed ? Palette.err : place == .inspector ? place.metaInk : Palette.done))
      }
      if oneLine {
        // The bubble: the name and, on the same line at the right, the result and the time.
        title
        Spacer(minLength: 8)
        StateLine(parts: status(now: now))
          .fixedSize()
      } else {
        VStack(alignment: .leading, spacing: 2) {
          title
          StateLine(parts: status(now: now))
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, oneLine ? 4 : 6)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken(now: now))
    .accessibilityAddTraits(.isStaticText)
    .accessibilityIdentifier(identifier)
  }

  /// „kod 1 · 2 h temu · 12:31": dopisek wyniku przy niepowodzeniu czerwienią, reszta cichym atramentem — linia
  /// stoi ciszej niż nazwa. Sukces nie ma dopisku, czas, który nie jest czasem, nie daje członów.
  private func status(now: Date) -> [StateLine.Part] {
    var parts: [StateLine.Part] = []
    if let note = row.note { parts.append(.init(text: note, ink: row.failed ? Palette.err : place.metaInk)) }
    for text in [row.ago(now: now), row.stamp(now: now)] {
      if let text { parts.append(.init(text: text, ink: place.metaInk)) }
    }
    return parts
  }

  /// Znak wyniku: ✓ skończone, ✗ niepowodzenie, ■ zatrzymane, ? wynik nieznany (brak NIE znaczy sukcesu).
  /// Postój subagenta (`waiting`) do tej sekcji nie trafia (`FinishedTasks.rows`); klepsydra domyka `switch`.
  private var symbol: String {
    switch row.outcome {
    case .done?: "checkmark"
    case .failed?: "xmark"
    case .halted?: "stop.fill"
    case .waiting?: "hourglass"
    case nil: "questionmark"
    }
  }
}
#endif
