#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// A row of the session search window (`SessionSearchRow`): in the first line the list's status dot (a terminal: its
// glyph) with the breathing ring of a fresh unread result, the name with the parts the query matched marked, the
// scheduled-task clock and the "you're here" pill; under it "project · branch" (a
// terminal: "project · slot") and, after them, the state word and the time, so a long state word ("working in the
// background") never takes the name's room; a session that waits gets a third line with
// what it waits for, in its state color. The matched parts come as runs (`SessionSearchRow.titleRuns`,
// `detailRuns`), so the view only colors them. Both windows stand on the popover glass, so a row in either has the
// selection as the "where you are" plate (`rowSelected` with the flat `selectedRowRim`, block radius) and the hover
// fill under the pointer, on which the key and the secondary text go `muted`; the state words take the inks that keep
// 4.5:1 on the glass and both plates (`PaletteTokens.projectWindowState`). In the project's window under the tab bar
// (`Style.project`) the row also takes the look of the list's rows: the title in `text` at medium weight, the Cmd key
// of the tab at the end of the first line, and the "you're here" pill only while the selection stands on another
// row, since the plate marks the current row at the opening. Owner: shortcuts.

struct SessionSearchRowView: View {
  /// The window the row stands in.
  enum Style {
    /// The search window, centred.
    case search
    /// The project's window under the tab bar.
    case project
  }

  let item: SessionSearchRow
  let selected: Bool
  /// The pointer over the row: the hover fill. The selection wins.
  var hovered = false
  var style = Style.search
  /// The Cmd digit of the row's tab (the bar on screen, with a hardware keyboard); `nil` = no key.
  var key: Int?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// The column of the dot or the glyph, so the names line up.
  @AppScaledMetric(relativeTo: .subheadline) private var lead: CGFloat = 14

  /// Where `muted2` does not hold 4.5:1 the secondary text goes `muted` (`SessionSearchRows.mutedSecondary`).
  private var secondary: Color {
    let muted = SessionSearchRows.mutedSecondary(selected: selected, hovered: hovered)
    return Color(uiColor: muted ? Palette.muted : Palette.muted2)
  }

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { timeline in
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        mark.frame(width: lead)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Self.text(item.titleRuns)
              .fontWeight(titleWeight)
              .appFont(.subheadline)
              .foregroundStyle(Color(uiColor: item.session?.quiet == true ? Palette.muted : Palette.text))
              .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
              .truncationMode(.tail)
            if let scheduled = item.session?.scheduledText(now: timeline.date, separator: .dot) {
              ScheduledClock(tip: scheduled).fixedSize()
            }
            if item.isCurrent, style == .search || !selected { here }
            Spacer(minLength: 8)
            if let key {
              Text(SessionSearchRows.keyLabel(key))
                .appFont(.caption.monospaced())
                .foregroundStyle(secondary)
                .lineLimit(1)
                .fixedSize()
            }
          }
          HStack(alignment: .firstTextBaseline, spacing: 0) {
            Self.text(item.detailRuns)
              .foregroundStyle(secondary)
              .lineLimit(1)
              .truncationMode(.middle)
            if let row = item.session {
              Text(UICopy.searchDot).foregroundStyle(secondary).fixedSize()
              meta(row, now: timeline.date)
            }
          }
          .appFont(.caption.monospaced())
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
      .background { rowPlate }
      .contentShape(Rectangle())
      .opacity(item.session?.frozen == true ? 0.55 : 1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(item.spoken(now: timeline.date))
      .accessibilityValue(key.map(SessionSearchRows.keyLabel) ?? "")
      .accessibilityAddTraits(.isButton)
    }
  }

  /// A session: the list's status dot, with its moves and the ring of a fresh unread result. A bare terminal: the
  /// terminal glyph in the secondary ink — a terminal has no state color, like its tab. A Rarog terminal with an agent
  /// inside: the terminal glyph in the agent's state color, so the row says both where the agent runs and how it is
  /// doing, and the agent's ring around the glyph. The ring is a background overflowing the mark's column, so the row
  /// keeps its height and the title its place; Reduce Motion keeps no ring, as on the list.
  @ViewBuilder private var mark: some View {
    if case .terminal = item.tab {
      Image(systemName: "terminal")
        .appFont(.caption)
        .foregroundStyle(item.session.map(tone) ?? Color(uiColor: Palette.muted2))
        .background {
          if let row = item.session, let ring = FreshResultRing(pulses: row.dotPulses, reduceMotion: reduceMotion) {
            FreshResultRingView(ring: ring, color: Color(uiColor: Palette.tone(row.dotTone)), dot: lead)
          }
        }
        .accessibilityHidden(true)
    } else if let row = item.session {
      StatusDot(tone: row.dotTone, pulses: row.dotPulses, live: !row.frozen)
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

  /// The state color of a word: the inks that keep 4.5:1 on the glass and its plates, a quiet session in `muted`,
  /// because `done` is too weak as text (`PaletteTokens.projectWindowState`, `PaletteContrastTests`).
  private func tone(_ row: SessionRowModel) -> Color {
    Color(uiColor: Palette.dynamic(PaletteTokens.projectWindowState(row.status.tone)))
  }

  /// Semibold in the search window; in the project's window medium like the list's rows, regular for a quiet session.
  private var titleWeight: Font.Weight {
    guard style == .project else { return .semibold }
    return item.session?.quiet == true ? .regular : .medium
  }

  private var rowPlate: some View { Self.plate(selected: selected, hovered: hovered) }

  /// The "where you are" plate with its flat rim in the block radius, the hover fill under the pointer; the project
  /// rows (`SessionSearchProjectRowView`) stand on the same plate.
  @ViewBuilder static func plate(selected: Bool, hovered: Bool) -> some View {
    if selected {
      RoundedRectangle.block.fill(Color(uiColor: Palette.rowSelected))
        .overlay(RoundedRectangle.block.strokeBorder(Color(uiColor: Palette.selectedRowRim)))
    } else if hovered {
      RoundedRectangle.block.fill(Color(uiColor: Palette.hoverFill))
    }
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
