#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// A row of the session search window (`SessionSearchRow`): in the first line the state dot (a terminal: its glyph),
// the name with the parts the query matched marked, the "you're here" pill, and on the right the state word and the
// time; under it "project · branch" (a terminal: "project · slot"); a session that waits gets a third line with
// what it waits for, in its state color. The matched parts come as runs (`SessionSearchRow.titleRuns`,
// `detailRuns`), so the view only colors them. Owner: shortcuts.

struct SessionSearchRowView: View {
  let item: SessionSearchRow
  let selected: Bool
  /// The pointer over the row: the selection plate at half opacity (`HoverTokens.agentRowAlpha`), like a tab and an
  /// agent row under the cursor. The selection wins. `muted2` holds 4.5:1 on that plate, so the text stays.
  var hovered = false
  @Environment(\.dynamicTypeSize) private var typeSize
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// The column of the dot or the glyph, so the names line up.
  @AppScaledMetric(relativeTo: .subheadline) private var lead: CGFloat = 14

  /// On the selection `muted2` does not hold 4.5:1, so the secondary text goes `muted` (`PaletteContrastTests`).
  private var secondary: Color { Color(uiColor: selected ? Palette.muted : Palette.muted2) }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { timeline in
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        mark.frame(width: lead)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Self.text(item.titleRuns)
              .fontWeight(.semibold)
              .appFont(.subheadline)
              .foregroundStyle(Color(uiColor: item.session?.quiet == true ? Palette.muted : Palette.text))
              .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
              .truncationMode(.tail)
            if item.isCurrent { here }
            Spacer(minLength: 8)
            if let row = item.session { meta(row, now: timeline.date) }
          }
          Self.text(item.detailRuns)
            .appFont(.caption.monospaced())
            .foregroundStyle(secondary)
            .lineLimit(1)
            .truncationMode(.middle)
          if let row = item.session, let waiting = row.waiting, !waiting.isEmpty {
            Text(waiting)
              .appFont(.caption)
              .foregroundStyle(tone(row))
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(plate, in: .inner)
      .contentShape(Rectangle())
      .opacity(item.session?.frozen == true ? 0.55 : 1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(item.spoken(now: timeline.date))
      .accessibilityAddTraits(.isButton)
    }
  }

  /// A session: the dot in its state color. A bare terminal: the terminal glyph in the secondary ink — a terminal has
  /// no state color, like its tab. A Rarog terminal with an agent inside: the terminal glyph in the agent's state
  /// color, so the row says both where the agent runs and how it is doing.
  @ViewBuilder private var mark: some View {
    if case .terminal = item.tab {
      Image(systemName: "terminal")
        .appFont(.caption)
        .foregroundStyle(item.session.map(tone) ?? Color(uiColor: Palette.muted2))
        .accessibilityHidden(true)
    } else if let row = item.session {
      Circle()
        .fill(Color(uiColor: Palette.tone(row.status.tone)))
        .frame(width: 9, height: 9)
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
    }
  }

  private var here: some View {
    Text(UICopy.searchHere)
      .appFont(.caption)
      .foregroundStyle(secondary)
      .padding(.horizontal, 5)
      .overlay(RoundedRectangle.ghost.strokeBorder(Color(uiColor: Palette.border)))
      .lineLimit(1)
      .fixedSize()
  }

  /// The state word in its color and the time, in mono; the engine tag (`codex`, `agy`) after the word for a state-only
  /// row. A frozen row shows no time (the number would not be live).
  private func meta(_ row: SessionRowModel, now: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      Text(row.status.text).foregroundStyle(tone(row))
      if let engine = row.engineLabel { Text(UICopy.searchDot + engine.tag).foregroundStyle(secondary) }
      if !row.frozen, let since = row.clockSince {
        Text(UICopy.searchDot + RelativeTime.short(since: since, now: now))
          .monospacedDigit()
          .foregroundStyle(secondary)
      }
    }
    .appFont(.caption.monospaced())
    .lineLimit(1)
    .fixedSize()
  }

  /// The state color of a word; a quiet session in `muted`, because `done` is too weak as text
  /// (`PaletteContrastTests`).
  private func tone(_ row: SessionRowModel) -> Color {
    Color(uiColor: row.status.tone == .quiet ? Palette.muted : Palette.tone(row.status.tone))
  }

  private var plate: Color {
    if selected { return Color(uiColor: Palette.searchSelection) }
    return hovered ? Color(uiColor: Palette.searchSelection).opacity(HoverTokens.agentRowAlpha) : .clear
  }

  /// The runs as one text: a matched part in the text ink, bold, on the match mark.
  static func text(_ runs: [SessionSearchRun]) -> Text {
    var out = AttributedString()
    for run in runs {
      var piece = AttributedString(run.text)
      if run.matched {
        piece.backgroundColor = Color(uiColor: Palette.searchMatch)
        piece.foregroundColor = Color(uiColor: Palette.text)
        piece.inlinePresentationIntent = .stronglyEmphasized
      }
      out += piece
    }
    return Text(out)
  }
}
#endif
