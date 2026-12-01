#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// THREADS of a coordinator's inspector (`InspectorThreads`): the open threads with their state and items, then one row
// that folds the closed ones, each of which shows its items on demand. Owner: panel.

/// THREADS: a hairline and the label with the counts on its right ("2 open · 5 closed"); the open threads, each
/// with its artifacts and pull requests under it on a guide line; then a hairline and the "Closed" row that folds the
/// closed threads (folded by default, `RarogInspector.closedThreadsExpanded`). The section stands only when a thread
/// has an artifact or a pull request. Every line stands flat, without a container, so each is a target of the panel
/// anchor.
struct InspectorThreadsSection: View {
  let groups: [ThreadGroup]
  /// The closed threads unfolded under their row (a device preference, `RarogInspector`).
  let closedExpanded: Bool
  let toggleClosed: () -> Void
  /// Closed threads whose items stand unfolded under them (`ThreadGroup.expansionKey`, which a merged thread keeps
  /// when its session leaves the list); view state of the panel, not kept.
  let itemsOpen: Set<String>
  let toggleItems: (String) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let split = InspectorThreads.split(groups)
    Rectangle()
      .fill(Color(uiColor: Palette.border))
      .frame(height: 1)
      .padding(.top, 22)
      .accessibilityHidden(true)
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      BackgroundSectionTitle(text: UICopy.inspectorThreadsTitle)
        .accessibilityIdentifier("inspector.threads.title")
      Spacer(minLength: 8)
      Text(InspectorThreads.header(groups))
        .appFont(.caption.monospacedDigit())
        .foregroundStyle(Color(uiColor: Palette.muted2))
        .lineLimit(1)
        .accessibilityIdentifier("inspector.threads.counts")
    }
    .padding(.top, 18)
    .padding(.bottom, 4)
    .id(InspectorModel.threadsAnchor)
    ForEach(split.open) { group in
      OpenThreadLineView(group: group)
      items(of: group)
    }
    if !split.closed.isEmpty {
      Rectangle()
        .fill(Color(uiColor: Palette.border))
        .frame(height: 1)
        .padding(.top, split.open.isEmpty ? 4 : 10)
        .accessibilityHidden(true)
      ClosedThreadsRow(closed: split.closed, expanded: closedExpanded) {
        withAnimation(Motion.animation(for: .contentFade, reduceMotion: reduceMotion)) { toggleClosed() }
      }
      if closedExpanded {
        ForEach(split.closed) { group in
          ClosedThreadLineView(group: group, itemsOpen: itemsOpen.contains(group.expansionKey)) {
            withAnimation(Motion.animation(for: .contentFade, reduceMotion: reduceMotion)) {
              toggleItems(group.expansionKey)
            }
          }
          .transition(.opacity)
          if itemsOpen.contains(group.expansionKey) {
            items(of: group)
          }
        }
      }
    }
  }

  /// A thread's artifacts and pull requests, inset past the guide line that runs down the mark column under the
  /// thread's mark (`Branch`); each row stays a direct child of the panel's stack.
  @ViewBuilder
  private func items(of group: ThreadGroup) -> some View {
    ForEach(group.artifacts) { row in
      ArtifactRowView(row: row)
        .modifier(Branch())
        .transition(.opacity)
    }
    ForEach(group.pullRequests) { row in
      PullRequestRowView(row: row)
        .modifier(Branch())
        .transition(.opacity)
    }
  }
}

/// An open thread: a state dot in the mark column with the colour of the thread's row on the session list, the name
/// in `footnote` semibold `text`, under it the list's word and clock in `muted2` ("ready to merge · 3m"). Without
/// contact with its source it freezes as that row does: dimmed, the clock standing at the moment contact went, and
/// the reader hears why. Not a button; VoiceOver hears one sentence.
private struct OpenThreadLineView: View {
  let group: ThreadGroup
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6
  /// The moment the line froze (`ThreadGroup.Live.frozen`): its clock stands there, as `SessionRow`'s does.
  @State private var frozenAt: Date?

  var body: some View {
    let frozen = group.live?.frozen == true
    // A clock per row, as `FinishedTaskRowView`: the row stays a direct child of the stack with the panel anchor.
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      let now = group.live?.clockNow(context.date, frozenAt: frozenAt) ?? context.date
      HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
        RowMark(capMid: capMid) {
          Capsule()
            .fill(Color(uiColor: group.live.map { Palette.tone($0.status.tone) } ?? Palette.done))
            .frame(width: 8, height: 8)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(group.name)
            .appFont(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: Palette.text))
            .fixedSize(horizontal: false, vertical: true)
          StateLine(parts: group.status(now: now).map { StateLine.Part(text: $0, ink: Palette.muted2) })
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 10)
      .padding(.bottom, 4)
      .opacity(frozen ? SessionRow.frozenOpacity : 1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(group.spoken(now: now))
      .accessibilityAddTraits(.isStaticText)
      .accessibilityIdentifier("inspector.thread.\(group.id)")
    }
    .onChange(of: frozen, initial: true) { _, frozen in frozenAt = frozen ? Date() : nil }
  }
}

/// "Closed · 5 · last 12h ago": a button that folds the closed threads. A checkmark in the mark column, "Closed" in
/// `text2`, the rest in `muted2`, a chevron at the trailing end that turns down when unfolded. At least 44 pt tall;
/// VoiceOver hears the count and the last close, with the expanded or collapsed value.
private struct ClosedThreadsRow: View {
  let closed: [ThreadGroup]
  let expanded: Bool
  let toggle: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  var body: some View {
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      // The same join as `StateLine`: the label in its own ink, the count and the last close after it.
      let label = Text(UICopy.threadsClosed).foregroundStyle(Color(uiColor: Palette.text2))
      let rest = Text(UICopy.list(InspectorThreads.closedSummary(closed, now: context.date), .dot))
      Button(action: toggle) {
        HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
          RowMark(capMid: capMid) {
            Image(systemName: "checkmark")
              .appFont(.caption.weight(.semibold))
              .imageScale(.small)
              .foregroundStyle(Color(uiColor: Palette.muted2))
          }
          Text("\(label) · \(rest)")
            .appFont(.footnote.monospacedDigit())
            .foregroundStyle(Color(uiColor: Palette.muted2))
            .lineLimit(1)
          Spacer(minLength: 8)
          Image(systemName: "chevron.right")
            .appFont(.caption.weight(.semibold))
            .imageScale(.small)
            .foregroundStyle(Color(uiColor: Palette.muted2))
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: expanded)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(InspectorThreads.closedSpoken(closed, now: context.date))
      .accessibilityValue(expanded ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
      .accessibilityIdentifier("inspector.threads.closed")
    }
  }
}

/// A closed thread: an empty mark column, the name in `footnote` `text2`, under it the state line in `muted2`
/// ("merged · 12h ago", "· no history"). A thread with items has a small outlined count button at the trailing end
/// ("2 artifacts · 1 PR") that shows them under it.
private struct ClosedThreadLineView: View {
  let group: ThreadGroup
  let itemsOpen: Bool
  let toggleItems: () -> Void
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  var body: some View {
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      HStack(alignment: .center, spacing: 8) {
        HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
          RowMark(capMid: capMid) { Color.clear.frame(width: 8, height: 8) }
          VStack(alignment: .leading, spacing: 2) {
            Text(group.name)
              .appFont(.footnote)
              .foregroundStyle(Color(uiColor: Palette.text2))
              .fixedSize(horizontal: false, vertical: true)
            StateLine(parts: group.status(now: context.date).map { StateLine.Part(text: $0, ink: Palette.muted2) })
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.spoken(now: context.date))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("inspector.thread.\(group.id)")
        if !group.isQuiet {
          Button(action: toggleItems) {
            Text(group.itemsLabel)
              .appFont(.caption.monospacedDigit())
              .foregroundStyle(Color(uiColor: Palette.muted2))
              .lineLimit(1)
              .padding(.horizontal, 8)
              .padding(.vertical, 2)
              .overlay { Capsule().strokeBorder(Color(uiColor: Palette.border), lineWidth: 1) }
              .frame(minWidth: 44, minHeight: 44)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .fixedSize()
          .accessibilityLabel(group.itemsSpoken)
          .accessibilityValue(itemsOpen ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
          .accessibilityIdentifier("inspector.thread.\(group.id).items")
        }
      }
      .padding(.vertical, 2)
    }
  }
}
#endif
