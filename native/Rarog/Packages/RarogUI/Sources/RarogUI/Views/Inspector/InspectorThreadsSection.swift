#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// THREADS of a coordinator's inspector (`InspectorThreads`): each thread's line and under it its artifacts and pull
// requests in the rows of the session's own sections. Owner: panel.

/// THREADS: the coordinator's open threads, then the closed ones of its project, newest close first; the section stands
/// only when a thread has an artifact or a pull request. A hairline over the label as over ARTIFACTS; the thread lines
/// and the rows under them stand flat, without a container, so each is a target of the panel anchor.
struct InspectorThreadsSection: View {
  let groups: [ThreadGroup]

  var body: some View {
    Rectangle()
      .fill(Color(uiColor: Palette.border))
      .frame(height: 1)
      .padding(.top, 22)
      .accessibilityHidden(true)
    BackgroundSectionTitle(text: UICopy.inspectorThreadsTitle)
      .padding(.top, 18)
      .padding(.bottom, 4)
      .id(InspectorModel.threadsAnchor)
      .accessibilityIdentifier("inspector.threads.title")
    ForEach(groups) { group in
      ThreadLineView(group: group)
      ForEach(group.artifacts) { row in
        ArtifactRowView(row: row)
      }
      ForEach(group.pullRequests) { row in
        PullRequestRowView(row: row)
      }
    }
  }
}

/// The line of one thread: a branch glyph in the mark column, the name in `footnote` semibold `text2`, under it a
/// `muted2` line "merged · 2 h ago" ("· no history" when the server knows nothing more). A thread with nothing under
/// it is one quiet line: name, state and time in `muted2` side by side. Not a button; VoiceOver hears one sentence.
private struct ThreadLineView: View {
  let group: ThreadGroup
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  var body: some View {
    // A clock per row, as `FinishedTaskRowView`: the row stays a direct child of the stack with the panel anchor.
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      content(now: context.date)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.spoken(now: context.date))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("inspector.thread.\(group.id)")
    }
  }

  private func content(now: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      RowMark(capMid: capMid) {
        Image(systemName: "arrow.triangle.branch")
          .appFont(.caption.weight(.medium))
          .imageScale(.medium)
          .foregroundStyle(Color(uiColor: Palette.muted2))
      }
      if group.isQuiet {
        StateLine(parts: ([group.name] + group.status(now: now)).map { StateLine.Part(text: $0, ink: Palette.muted2) })
      } else {
        VStack(alignment: .leading, spacing: 2) {
          Text(group.name)
            .appFont(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: Palette.text2))
            .fixedSize(horizontal: false, vertical: true)
          StateLine(parts: group.status(now: now).map { StateLine.Part(text: $0, ink: Palette.muted2) })
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 10)
    .padding(.bottom, 4)
  }
}
#endif
