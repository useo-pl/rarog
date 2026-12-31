#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Wiersz listy sesji. Właściciel: lista.

/// An agent row: the status dot (`StatusDot`); on the first line the title with the scheduled-task clock and a
/// state-only row's engine tag or a Google Vertex conversation's tag after it, and at the line's end the owner-turn
/// bar, the state word where it stands there and the clock (`SessionRowModel.lineTail`, in `lineInk`); a second line only for what needs words besides the dot
/// (`SessionRowModel.secondLine`: what a decision waits for, a state word that stays, the stage with its green dot or
/// hourglass, a coordinator's threads); the workflow bar under a working row. A one-line row stands as tall as the
/// list's minimum row, its content centred. At accessibility text sizes the line's end goes under the title as a line
/// of its own. A coordinator's row has the hub in the dot's place (`StatusDot(hub:)`) and the number of its threads or,
/// while they are folded, their state dots at the end of the second line. A thread's row is one line: its name and, at
/// the end, a state word that stays (`SessionRowModel.coordination`).
struct SessionRow: View {
  let row: SessionRowModel
  let selected: Bool
  /// Differentiate Without Color as a view test sets it, the environment value being read-only; `nil` = the
  /// environment's.
  var wordsOverride: Bool?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.textStyleFlat) private var flat
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
  /// Kropka w osi małych liter tytułu przy każdym rozmiarze pisma (stałe 4 pt kładło ją w AX5 na linii bazowej).
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// The owner-turn bar spans the clock's letters: from the descender up to the top of the capitals.
  @AppScaledMetric(relativeTo: .caption) private var ownerTurnBarHeight: CGFloat = 12
  @AppScaledMetric(relativeTo: .caption) private var ownerTurnBarDrop: CGFloat = 2
  /// The widest the state word may stand at the line's end before it wraps: the title keeps room beside it.
  @AppScaledMetric(relativeTo: .caption) private var tailWordMax: CGFloat = 110
  /// Chwila zamrożenia wiersza bez kontaktu ze źródłem: od niej zegar stoi.
  @State private var frozenAt: Date?

  private var words: Bool { wordsOverride ?? differentiateWithoutColor }

  var body: some View {
    // Wyciszenie bezczynnych nie dotyczy wiersza otwartego obok.
    let quiet = row.quiet && !selected
    let ink = Color(uiColor: quiet ? Palette.idleInk : Palette.text)
    let secondary = Color(uiColor: quiet ? Palette.idleInk : Palette.muted)
    let lineColor = Self.color(row.lineInk(quiet: quiet))
    TimelineView(.periodic(from: .now, by: 1)) { timeline in
      let now = row.clockNow(timeline.date, frozenAt: frozenAt)
      let tail = row.lineTail(now: now, words: words)
      HStack(alignment: .firstTextBaseline, spacing: Self.dotGap) {
        StatusDot(tone: row.dotTone, pulses: row.dotPulses, live: !row.frozen, hub: row.coordinator != nil)
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
          // A thread's branch connector hangs on the dot's centre (`ProjectTreeRows`).
          .anchorPreference(key: TreeDotAnchor.self, value: .center) { $0 }
        VStack(alignment: .leading, spacing: Self.lineGap) {
          firstLine(tail: tail, ink: ink, secondary: secondary, quiet: quiet, color: lineColor, wall: timeline.date)
          if let line = row.secondLine() {
            secondLine(
              line, quiet: quiet, color: lineColor, secondary: secondary,
              wraps: row.secondLineWraps(accessibilitySize: typeSize.isAccessibilitySize, words: words)
            )
            .appFont(.caption.monospaced())
          }
          // Part of the content, so the row grows by the bar and the air over it: the row's own padding stays under the
          // bar, and the bar keeps as far from the plate's bottom edge as the title from its top one.
          if let progress = row.progress {
            WorkflowBar(segments: progress).padding(.top, Self.barGap - Self.lineGap)
          }
        }
      }
      // A coordinator's row has the same padding as any agent row; it stands taller only by its lines.
      .padding(.vertical, row.isThread ? SessionListMetrics.threadRowPadding : SessionListMetrics.agentRowPadding)
      // A one-line row fills the list's minimum row with its content centred, so the cell's content (its plate, the
      // tree's connectors) spans the whole cell as on a taller row.
      .frame(minHeight: SessionListMetrics.agentRowMinContentHeight, alignment: .leading)
      // Nieświeże wygrywa z wyciszeniem: pełny atrament pod przygaszeniem.
      .opacity(row.frozen ? Self.frozenOpacity : 1)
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
  /// Between the row's first and second line.
  static let lineGap: CGFloat = 2
  /// Air between the row's text and the workflow bar under it.
  static let barGap: CGFloat = 6
  /// The least air between the title part and the line's end.
  static let tailGap: CGFloat = 8
  /// The dim of a row without contact with its source; an open thread's line in the inspector takes it too.
  static let frozenOpacity: CGFloat = 0.55

  static func color(_ ink: SessionRowModel.LineInk) -> Color {
    switch ink {
    case let .state(tone): Color(uiColor: Palette.dynamic(PaletteTokens.rowLineState(tone)))
    case .muted: Color(uiColor: Palette.muted)
    case .idle: Color(uiColor: Palette.idleInk)
    }
  }

  /// The first line: the title part, and the line's end after a flexible gap. The clock never wraps and never ends in
  /// an ellipsis: the title gives way. At accessibility sizes the line's end stands under the title and wraps.
  @ViewBuilder fileprivate func firstLine(
    tail: SessionRowModel.LineTail, ink: Color, secondary: Color, quiet: Bool, color: Color, wall: Date
  ) -> some View {
    let titlePart = titlePart(ink: ink, secondary: secondary, quiet: quiet, wall: wall)
    if typeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 2) {
        titlePart
        if !tail.isEmpty { tailLine(tail, quiet: quiet, color: color, wraps: true) }
      }
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        titlePart.layoutPriority(1)
        Spacer(minLength: Self.tailGap)
        if !tail.isEmpty { tailLine(tail, quiet: quiet, color: color, wraps: false).layoutPriority(2) }
      }
    }
  }

  /// The title, the scheduled-task clock right after it and the tag of a state-only engine or of Google
  /// Vertex. The scheduled-task clock reads the wall clock, not the row clock: a frozen row stops its status time, but a cron still expires.
  fileprivate func titlePart(ink: Color, secondary: Color, quiet: Bool, wall: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      title(secondary: secondary, quiet: quiet)
        // Gęstość kart PWA (projekt 15 px, meta 11–12 px): `subheadline` i `caption`, z Dynamic Type.
        .appFont(.subheadline)
        .foregroundStyle(ink)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
      if let scheduled = row.scheduledText(now: wall, separator: .dot) {
        ScheduledClock(tip: scheduled).fixedSize()
      }
      if let engine = row.engineLabel { tag(engine.tag, secondary: secondary) }
      if let vertex = row.vertexTag { tag(vertex, secondary: secondary) }
    }
  }

  /// A quiet outlined tag after the title: what the session is, not its state, so it takes no color.
  private func tag(_ text: String, secondary: Color) -> some View {
    Text(text)
      .appFont(.caption.monospaced())
      .foregroundStyle(secondary)
      .padding(.horizontal, 5)
      .overlay(Capsule().strokeBorder(Color(uiColor: Palette.border)))
      .fixedSize()
  }

  /// The line's end: the owner-turn bar, the state word where it stands there, the clock, in the line's ink.
  fileprivate func tailLine(
    _ tail: SessionRowModel.LineTail, quiet: Bool, color: Color, wraps: Bool
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      if tail.ownerTurn {
        // An agent's question waits for the owner: the amber of the transcript's question bar. On a quiet row it dims
        // with the row to the opaque `waitQuiet`, which still keeps 3:1 on the list's grounds. VoiceOver hears it in
        // the row's sentence.
        Capsule(style: .continuous)
          .fill(Color(uiColor: quiet ? Palette.waitQuiet : Palette.wait))
          .frame(width: 2, height: ownerTurnBarHeight)
          .alignmentGuide(.firstTextBaseline) { $0[.bottom] - ownerTurnBarDrop }
      }
      if wraps {
        // One text: at large sizes it wraps like a sentence; the clock's no-break space keeps its number and unit.
        let text = UICopy.list([tail.word, tail.clock.isEmpty ? nil : tail.clock].compactMap { $0 }, .dot)
        if !text.isEmpty { Text(text) }
      } else {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
          if let word = tail.word {
            CappedWidth(max: tailWordMax) {
              Text(tail.clock.isEmpty ? word : UICopy.list([word, ""], .dot)).lineLimit(2)
            }
          }
          if !tail.clock.isEmpty { Text(tail.clock).fixedSize() }
        }
      }
    }
    .appFont(.caption.monospaced().monospacedDigit())
    .foregroundStyle(color)
  }

  /// The second line: the lead in the line's ink, the stage in the quiet ink after its green dot of work or its
  /// hourglass, then the thread count or the folded threads' state dots. Wrapping, it is one text that wraps like a
  /// sentence. On one line only the lead and the stage end in an ellipsis: the coordinator's aggregate keeps its
  /// width, so a long stage never hides the count of failed or waiting threads.
  fileprivate func secondLine(
    _ line: SessionRowModel.SecondLine, quiet: Bool, color: Color, secondary: Color, wraps: Bool
  ) -> some View {
    let separator = Text(UICopy.list(["", ""], .dot)).foregroundStyle(secondary)
    var head: [Text] = []
    if let lead = line.lead { head.append(Text(lead).foregroundStyle(color)) }
    if let stage = line.stage { head.append(stageText(stage, secondary: secondary)) }
    var aggregate: Text?
    if let threads = line.threads {
      aggregate = Text(threads).foregroundStyle(secondary)
    } else if !line.dots.isEmpty {
      aggregate = CoordinatorDotsLine.text(line.dots, quiet: quiet, words: words)
    }
    let joined = { (parts: [Text]) in
      parts.indices.reduce(Text(verbatim: "")) { text, index in
        index == 0 ? parts[index] : Text("\(text)\(separator)\(parts[index])")
      }
    }
    let kept: Text? = if let aggregate, !wraps, !head.isEmpty { Text("\(separator)\(aggregate)") } else { nil }
    let body = kept == nil ? joined(head + [aggregate].compactMap { $0 }) : joined(head)
    return HStack(alignment: .firstTextBaseline, spacing: 0) {
      body.lineLimit(wraps ? nil : 1).truncationMode(.tail)
      if let kept { kept.lineLimit(1).fixedSize() }
    }
  }

  /// The stage: what the agent delegates or what lives in the background, in the proportional face. Subagents on
  /// standby get the hourglass in place of the word "waiting:", in its own colour also on a quiet row, like the status
  /// dot; the green dot of work stands when no bar stands under the row (`SessionRowModel.backgroundDot`).
  fileprivate func stageText(_ stage: String, secondary: Color) -> Text {
    let text = Text(stage).appFont(.caption, typeSize, flat: flat).foregroundStyle(secondary)
    let mark: Text? = if let hourglass = row.hourglass {
      Text(Image(systemName: "hourglass"))
        .appFont(.caption.weight(.semibold), typeSize, flat: flat)
        .foregroundStyle(Color(uiColor: Palette.tone(hourglass.tone)))
    } else if row.backgroundDot {
      Text(Image(systemName: "circle.fill")).font(.system(size: 6)).foregroundStyle(Color(uiColor: Palette.run))
    } else {
      nil
    }
    guard let mark else { return text }
    return Text("\(mark)\u{00A0}\(text)")
  }

  /// Lista klasyczna: projekt półgruby w pełnym atramencie, „· nazwa #n" zwykłą wagą i o stopień ciszej — projekt
  /// łowi się kątem oka; wiersz wyciszony różni się samą wagą, kolor zostaje jeden. Drzewo:
  /// projekt niesie nagłówek, wiersz to sama nazwa sesji — średnia waga, a wyciszony zwykła.
  fileprivate func title(secondary: Color, quiet: Bool) -> Text {
    guard row.showsProject else {
      // A coordinator reads apart from an ordinary session by the hub in its dot's place, so its title is the name.
      return Text(row.treeTitle).fontWeight(quiet ? .regular : .medium)
    }
    return Text("\(Text(row.project).fontWeight(.semibold))\(Text(row.titleTail).foregroundStyle(secondary))")
  }
}

/// One view at its own width, but no wider than `max` nor than offered: a longer text wraps inside the cap instead of
/// pushing the title away. It reports the view's first text baseline, so the line's baseline alignment holds.
private struct CappedWidth: Layout {
  let max: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let view = subviews.first else { return .zero }
    return view.sizeThatFits(ProposedViewSize(width: width(view, proposal), height: nil))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
  }

  func explicitAlignment(
    of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) -> CGFloat? {
    guard let view = subviews.first else { return nil }
    return bounds.minY + view.dimensions(in: ProposedViewSize(width: bounds.width, height: nil))[guide]
  }

  private func width(_ view: LayoutSubview, _ proposal: ProposedViewSize) -> CGFloat {
    Swift.min(view.sizeThatFits(.unspecified).width, max, proposal.width ?? .infinity)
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
