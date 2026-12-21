#if os(iOS)
import RarogCore
import SwiftUI

// A project row of the session search window (`SessionSearchProjectRow`): a plus glyph in the column of the session
// rows' dot, "New Session · project" with the matched part of the name marked (and the project's short path when
// another project has the same name), and a Terminal button at the end. Two
// sibling buttons on one plate, so VoiceOver reaches each on its own: the row opens the New Session window preset to
// the project, the Terminal button starts a terminal there at once. Both are at least 44 pt tall, the Terminal button
// also 44 pt wide. The selection and the hover fill are the session rows' plate (`SessionSearchRowView.plate`).
// Owner: shortcuts.

struct SessionSearchProjectRowView: View {
  let item: SessionSearchProjectRow
  let selected: Bool
  /// The Terminal button acts: the gate of the list's New Terminal.
  let terminalEnabled: Bool
  let open: () -> Void
  let terminal: () -> Void
  /// The window's VoiceOver focus: on the row's own button when the row is selected.
  var spoken: AccessibilityFocusState<SessionSearchItem?>.Binding
  /// The column of the session rows' dot, so the titles line up.
  @AppScaledMetric(relativeTo: .subheadline) private var lead: CGFloat = 14

  /// The least height and width of a touch target.
  static let target: CGFloat = 44

  var body: some View {
    RarogHoverReader { hovered in
      let muted = SessionSearchRows.mutedSecondary(selected: selected, hovered: hovered)
      let secondary = Color(uiColor: muted ? Palette.muted : Palette.muted2)
      HStack(spacing: 6) {
        Button(action: open) {
          HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "plus")
              .appFont(.caption)
              .foregroundStyle(secondary)
              .frame(width: lead)
              .accessibilityHidden(true)
            SessionSearchRowView.text(item.titleRuns)
              .fontWeight(.semibold)
              .appFont(.subheadline)
              .foregroundStyle(Color(uiColor: Palette.text))
              .lineLimit(1)
              .truncationMode(.middle)
              .layoutPriority(1)
            // Two projects of one name: the short path tells them apart; its start gives way first.
            if let path = item.path {
              Text(path)
                .appFont(.caption)
                .foregroundStyle(secondary)
                .lineLimit(1)
                .truncationMode(.head)
            }
            Spacer(minLength: 0)
          }
          .frame(maxWidth: .infinity, minHeight: Self.target, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(item.spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityFocused(spoken, equals: item.id)
        .accessibilityIdentifier("search.project.\(item.cwd)")
        Button(action: terminal) {
          HStack(spacing: 5) {
            Image(systemName: "terminal").appFont(.caption).accessibilityHidden(true)
            Text(UICopy.terminalTitle).appFont(.caption).lineLimit(1)
          }
          .foregroundStyle(secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          .overlay(RoundedRectangle.ghost.strokeBorder(Color(uiColor: Palette.border)))
          .frame(minWidth: Self.target, minHeight: Self.target)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .disabled(!terminalEnabled)
        .opacity(terminalEnabled ? 1 : 0.55)
        .fixedSize()
        .accessibilityLabel(item.terminalSpoken)
        .accessibilityIdentifier("search.project.terminal.\(item.cwd)")
      }
      .padding(.horizontal, 10)
      .background { SessionSearchRowView.plate(selected: selected, hovered: hovered) }
    }
  }
}
#endif
