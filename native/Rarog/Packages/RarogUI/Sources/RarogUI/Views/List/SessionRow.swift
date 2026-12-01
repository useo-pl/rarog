#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Wiersz listy sesji. Właściciel: lista.

/// An agent row: the status dot (`StatusDot`), the title with the scheduled-task clock after it, the second line in
/// the state's colour (the state word and the clock, or what a decision waits for; `SessionRowModel.detailLine`,
/// `lineInk`), the quiet stage line with its green dot, and the workflow bar under a working row. A coordinator's
/// row carries its role glyph after the name, the number of its threads or, while they are folded, their state dots
/// at the end of the second line; it stands taller. A thread's row is its name and its state word
/// (`SessionRowModel.coordination`).
struct SessionRow: View {
  let row: SessionRowModel
  let selected: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
  /// Kropka w osi małych liter tytułu przy każdym rozmiarze pisma (stałe 4 pt kładło ją w AX5 na linii bazowej).
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// The owner-turn bar spans the status line's letters: from the descender up to the top of the capitals.
  @AppScaledMetric(relativeTo: .caption) private var ownerTurnBarHeight: CGFloat = 12
  @AppScaledMetric(relativeTo: .caption) private var ownerTurnBarDrop: CGFloat = 2
  /// Chwila zamrożenia wiersza bez kontaktu ze źródłem: od niej zegar stoi.
  @State private var frozenAt: Date?

  var body: some View {
    // Wyciszenie bezczynnych nie dotyczy wiersza otwartego obok.
    let quiet = row.quiet && !selected
    let ink = Color(uiColor: quiet ? Palette.idleInk : Palette.text)
    let secondary = Color(uiColor: quiet ? Palette.idleInk : Palette.muted)
    TimelineView(.periodic(from: .now, by: 1)) { timeline in
      let now = row.clockNow(timeline.date, frozenAt: frozenAt)
      HStack(alignment: .firstTextBaseline, spacing: Self.dotGap) {
        StatusDot(tone: row.dotTone, pulses: row.dotPulses, live: !row.frozen)
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
          // A thread's branch connector hangs on the dot's centre (`ProjectTreeRows`).
          .anchorPreference(key: TreeDotAnchor.self, value: .center) { $0 }
        VStack(alignment: .leading, spacing: 2) {
          // The scheduled-task clock follows the title, so it stands at the same place in every row and the trailing
          // edge stays free for the coordinator's chevron. The wall clock, not the row clock: a frozen row stops its
          // status time, but a cron still expires.
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            title(secondary: secondary, quiet: quiet)
              // Gęstość kart PWA (projekt 15 px, meta 11–12 px): `subheadline` i `caption`, z Dynamic Type.
              .appFont(.subheadline)
              .foregroundStyle(ink)
              .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if let scheduled = row.scheduledText(now: timeline.date, separator: .dot) {
              ScheduledClock(tip: scheduled)
            }
          }
          // Jeden tekst, nie trzy obok siebie: przy dużym piśmie zawija się jak zdanie, zamiast
          // łamać każde słowo w osobnej, wąskiej kolumnie.
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            if row.ownerTurn {
              // An agent's question waits for the owner: the amber of the transcript's question bar. On a quiet row
              // it dims with the row to the opaque `waitQuiet`, which still keeps 3:1 on the list's grounds.
              // VoiceOver hears it in the row's sentence.
              Capsule(style: .continuous)
                .fill(Color(uiColor: quiet ? Palette.waitQuiet : Palette.wait))
                .frame(width: 2, height: ownerTurnBarHeight)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - ownerTurnBarDrop }
            }
            detail(now: now, quiet: quiet)
              .monospacedDigit()
            if let engine = row.engineLabel {
              Text(engine.tag)
                .foregroundStyle(secondary)
                .padding(.horizontal, 5)
                .overlay(Capsule().strokeBorder(Color(uiColor: Palette.border)))
            }
          }
          .appFont(.caption.monospaced())
          .foregroundStyle(Self.color(row.lineInk(quiet: quiet)))
          .lineLimit(
            row.secondLineWraps(accessibilitySize: typeSize.isAccessibilitySize, words: differentiateWithoutColor)
              ? nil : 1)
          .truncationMode(.tail)
          // A thread's row is its name and its state word: no stage line.
          if !row.isThread, let stage = row.stage {
            StageLine(text: stage, dot: row.backgroundDot, hourglass: row.hourglass, quiet: quiet)
          }
        }
      }
      .padding(
        .vertical,
        SessionListMetrics.agentRowPadding + (row.coordinator == nil ? 0 : CoordinatorRowMetrics.coordinatorExtraPadding))
      // Pasek w dolnym marginesie wiersza: pojawienie się nie zmienia wysokości karty. Zsunięty o 3 pt
      // w dolne wcięcie wiersza (5,5 pt): bez tego leżał w 2 pt paddingu i dotykał tekstu
      // nad sobą; od linii dzieli go 3 pt, jak `margin-top` w PWA. It starts under the text, past the dot and its gap.
      .overlay(alignment: .bottom) {
        if let progress = row.progress {
          WorkflowBar(segments: progress).padding(.leading, StatusDot.size + Self.dotGap).offset(y: 3)
        }
      }
      // Nieświeże wygrywa z wyciszeniem: pełny atrament pod przygaszeniem.
      .opacity(row.frozen ? 0.55 : 1)
      // Bez gasnącej plamy przy zmianie rangi: na iPhonie czyta się jak zaznaczenie, które samo znika.
      // Zmianę rangi niosą kropka i miejsce na liście.
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(row.spoken(now: now, scheduleNow: timeline.date, marksOwnerTurn: true))
      .accessibilityAddTraits(.isButton)
    }
    .onChange(of: row.frozen, initial: true) { _, frozen in
      // Zegar staje w chwili utraty kontaktu i rusza sam przy pierwszym świeżym stanie.
      frozenAt = frozen ? Date() : nil
    }
  }
}

extension SessionRow {
  /// Air between the status dot and the row's text.
  static let dotGap: CGFloat = 10

  static func color(_ ink: SessionRowModel.LineInk) -> Color {
    switch ink {
    case let .state(tone): Color(uiColor: Palette.dynamic(PaletteTokens.rowLineState(tone)))
    case .muted: Color(uiColor: Palette.muted)
    case .idle: Color(uiColor: Palette.idleInk)
    }
  }

  /// The second line: the waiting detail or the status line, and a folded coordinator's state dots after it.
  fileprivate func detail(now: Date, quiet: Bool) -> Text {
    let text = row.detailLine(now: now)
    guard let groups = row.coordinator?.groups, !groups.isEmpty else { return Text(text) }
    let dots = CoordinatorDotsLine.text(groups, quiet: quiet, words: differentiateWithoutColor)
    return Text("\(Text(UICopy.list([text, ""], .dot)))\(dots)")
  }

  /// Lista klasyczna: projekt półgruby w pełnym atramencie, „· nazwa #n" zwykłą wagą i o stopień ciszej — projekt
  /// łowi się kątem oka; wiersz wyciszony różni się samą wagą, kolor zostaje jeden. Drzewo:
  /// projekt niesie nagłówek, wiersz to sama nazwa sesji — średnia waga, a wyciszony zwykła.
  fileprivate func title(secondary: Color, quiet: Bool) -> Text {
    guard row.showsProject else {
      let name = Text(row.treeTitle).fontWeight(quiet ? .regular : .medium)
      guard row.coordinator != nil else { return name }
      // The coordinator's quiet role glyph after its name, so a coordinator without threads still reads apart from an
      // ordinary session; inside the text, so it wraps with the name.
      let glyph = Text(Image(systemName: "point.3.connected.trianglepath.dotted"))
        .foregroundStyle(Color(uiColor: quiet ? Palette.idleInk : Palette.muted2))
      return Text("\(name) \(glyph)")
    }
    return Text("\(Text(row.project).fontWeight(.semibold))\(Text(row.titleTail).foregroundStyle(secondary))")
  }
}

/// The stage line, the row's third: what the agent delegates or what lives in the background, with the green dot of
/// work when no bar stands under the row (`SessionRowModel.backgroundDot`). Without content there is no line (the
/// model gives `nil`). Subagents on standby get the hourglass instead of the word "waiting:", in its own colour also on
/// a quiet row, like the status dot.
private struct StageLine: View {
  let text: String
  let dot: Bool
  let hourglass: SessionRowModel.Hourglass?
  let quiet: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      if let hourglass {
        StageHourglass(hourglass: hourglass)
      } else if dot {
        Circle()
          .fill(Color(uiColor: Palette.run))
          .frame(width: 6, height: 6)
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
      }
      Text(text)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        .truncationMode(.tail)
    }
    .appFont(.caption)
    .foregroundStyle(Color(uiColor: quiet ? Palette.idleInk : Palette.muted))
  }
}

/// The hourglass of subagents on standby before a stage line: the Background section's symbol and weight, in the
/// model's colour (smoked green, the warning colour from a long wait). The row's sentence says it, so it is hidden.
struct StageHourglass: View {
  let hourglass: SessionRowModel.Hourglass

  var body: some View {
    Image(systemName: "hourglass")
      .appFont(.caption.weight(.semibold))
      .imageScale(.small)
      .foregroundStyle(Color(uiColor: Palette.tone(hourglass.tone)))
      .accessibilityHidden(true)
  }
}

/// Pasek postępu workflow: 2 pt, segment na fazę planu, przerwa 3 pt zamiast etykiet. Postęp
/// rośnie skokami bez animacji szerokości — skok jest prawdą (dolne oszacowanie).
private struct WorkflowBar: View {
  let segments: [ProgressSegment]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(Color(uiColor: segment.active ? Palette.run.withAlphaComponent(0.3) : Palette.border))
            Capsule()
              .fill(Color(uiColor: Palette.run))
              .frame(width: proxy.size.width * min(1, max(0, segment.fill)))
          }
        }
      }
    }
    .frame(height: 2)
    .transaction { $0.animation = nil }
    .accessibilityHidden(true)
  }
}

/// The scheduled-task clock right after a session row's title: the session has armed crons. In `noteInk`, the muted amber
/// of a project note with content, not `wait` (the amber that calls the human): a cron is information that stands
/// out from the row's grey. The pointer shows the count and the next run; VoiceOver hears the same in the row
/// sentence (`SessionRowModel.spoken`), so the glyph itself is hidden.
struct ScheduledClock: View {
  let tip: String

  var body: some View {
    Image(systemName: "clock")
      .appFont(.caption)
      .foregroundStyle(Color(uiColor: Palette.noteInk))
      .pointerTip(tip)
      .accessibilityHidden(true)
  }
}
#endif
