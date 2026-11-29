#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Wiersz listy sesji. Właściciel: lista.

/// Wiersz sesji: kropka stanu, „projekt · nazwa #n", słowo stanu i czas, linia „na co czeka"
/// albo cicha linia etapu, pasek workflow pod pracującą kartą. A coordinator's row carries its role glyph after the
/// name, the number of its threads and, while they are folded, the line of state dots; it stands taller. A thread's
/// row is its name and its state word (`SessionRowModel.coordination`).
struct SessionRow: View {
  let row: SessionRowModel
  let selected: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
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
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        StatusDot(tone: row.dotTone, pulses: row.dotPulses)
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
          // A thread's branch connector hangs on the dot's centre (`ProjectTreeRows`).
          .anchorPreference(key: TreeDotAnchor.self, value: .center) { $0 }
        VStack(alignment: .leading, spacing: 2) {
          title(secondary: secondary, quiet: quiet)
            // Gęstość kart PWA (projekt 15 px, meta 11–12 px): `subheadline` i `caption`, z Dynamic Type.
            .appFont(.subheadline)
            .foregroundStyle(ink)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
          // Jeden tekst, nie trzy obok siebie: przy dużym piśmie zawija się jak zdanie, zamiast
          // łamać każde słowo w osobnej, wąskiej kolumnie.
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            if row.ownerTurn {
              // An agent's question waits for the owner: the amber of the transcript's question bar. On a quiet row
              // it dims with the row to the opaque `waitQuiet`, which still keeps 3:1 on the list's grounds.
              // VoiceOver hears it in the row's sentence.
              RoundedRectangle(cornerRadius: 1)
                .fill(Color(uiColor: quiet ? Palette.waitQuiet : Palette.wait))
                .frame(width: 2, height: ownerTurnBarHeight)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - ownerTurnBarDrop }
            }
            Text(row.statusLine(now: now))
              .monospacedDigit()
            if let engine = row.engineLabel {
              Text(engine.tag)
                .padding(.horizontal, 5)
                .overlay(Capsule().strokeBorder(Color(uiColor: Palette.border)))
            }
          }
          .appFont(.caption.monospaced())
          .foregroundStyle(secondary)
          .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
          if let groups = row.coordinator?.groups, !groups.isEmpty {
            CoordinatorDotsLine(groups: groups, quiet: quiet)
          }
          if row.isThread {
            // A thread's row is its name and its state word: no waiting line and no stage line.
            EmptyView()
          } else if let waiting = row.waiting {
            // Wysokość zarezerwowana: pusta linia zamiast migającego napisu.
            // Proporcjonalnie jak `.session-card__activity` w PWA: więcej komendy mieści się w linii.
            Text(waiting.isEmpty ? " " : waiting)
              .appFont(.caption)
              .foregroundStyle(secondary)
              .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
              .truncationMode(.tail)
          } else if let stage = row.stage {
            StageLine(text: stage, dot: row.backgroundDot, hourglass: row.hourglass, quiet: quiet)
          }
        }
        // The wall clock, not the row clock: a frozen row stops its status time, but a cron still expires.
        if let scheduled = row.scheduledText(now: timeline.date, separator: .dot) {
          Spacer(minLength: 0)
          ScheduledClock(tip: scheduled)
        }
      }
      .padding(
        .vertical,
        SessionListMetrics.agentRowPadding + (row.coordinator == nil ? 0 : CoordinatorRowMetrics.coordinatorExtraPadding))
      // Pasek w dolnym marginesie wiersza: pojawienie się nie zmienia wysokości karty. Zsunięty o 3 pt
      // w dolne wcięcie wiersza (5,5 pt): bez tego leżał w 2 pt paddingu i dotykał tekstu
      // nad sobą; od linii dzieli go 3 pt, jak `margin-top` w PWA.
      .overlay(alignment: .bottom) {
        if let progress = row.progress { WorkflowBar(segments: progress).padding(.leading, 17).offset(y: 3) }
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

/// The status dot. A fresh unread result glows: the dot keeps its full color and a soft halo of the same color
/// breathes under it, 1.8 s a cycle; Reduce Motion keeps the plain dot. The halo is a background, so the row keeps its
/// size, and it is stronger in light mode, where a pale glow on a pale row would not show.
struct StatusDot: View {
  let tone: StatusTone
  let pulses: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let color = Color(uiColor: Palette.tone(tone))
    let dot = Circle().fill(color).frame(width: 9, height: 9)
    if pulses && !reduceMotion {
      let peak = scheme == .dark ? 0.6 : 0.75
      dot.background {
        Circle()
          .fill(color)
          .frame(width: 9, height: 9)
          .phaseAnimator([false, true]) { halo, lit in
            halo.scaleEffect(lit ? 1.7 : 1).blur(radius: lit ? 3 : 1).opacity(lit ? peak : 0)
          } animation: { _ in
            .easeInOut(duration: 0.9)
          }
          .allowsHitTesting(false)
      }
    } else {
      dot
    }
  }
}

/// Cicha linia etapu: co agent robi albo co żyje w tle; zielona kropka „w tle", gdy pod kartą
/// nie ma paska. Bez treści linii nie ma wcale (model daje `nil`, jak `:empty` w PWA). Subagents on standby get the
/// hourglass instead of the word "waiting:", in its own colour also on a quiet row, like the status dot.
private struct StageLine: View {
  let text: String
  let dot: Bool
  let hourglass: SessionRowModel.Hourglass?
  let quiet: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 5) {
      if let hourglass {
        StageHourglass(hourglass: hourglass)
      } else if dot {
        Circle()
          .fill(Color(uiColor: Palette.run))
          .frame(width: 5, height: 5)
          .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
      }
      Text(text)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        .truncationMode(.tail)
    }
    .appFont(.caption)
    .foregroundStyle(Color(uiColor: quiet ? Palette.idleInk : Palette.muted2))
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

/// The scheduled-task clock at the end of a session row: the session has armed crons. In `noteInk`, the muted amber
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
