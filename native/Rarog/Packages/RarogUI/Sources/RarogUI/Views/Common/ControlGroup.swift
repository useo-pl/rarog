#if os(iOS)
import SwiftUI

// A group of rows in a window (settings, new session): an optional mono header above a card in `groupFill` with the
// card radius, and a line between the rows. Owner: shared look.

struct ControlGroup<Content: View>: View {
  let title: String?
  /// Where the line between two rows starts, from the card's leading edge (past a row's leading icon).
  let separatorInset: CGFloat
  @ViewBuilder let content: Content

  init(_ title: String? = nil, separatorInset: CGFloat = 14, @ViewBuilder content: () -> Content) {
    self.title = title
    self.separatorInset = separatorInset
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      if let title {
        Text(title)
          .appFont(.caption.monospaced())
          .textCase(.uppercase)
          .tracking(0.72)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .padding(.horizontal, 14)
          .padding(.top, 10)
          .accessibilityAddTraits(.isHeader)
      }
      VStack(spacing: 0) {
        Group(subviews: content) { rows in
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            if index > 0 {
              Rectangle()
                .fill(Color(uiColor: Palette.rowSeparator))
                .frame(height: 1)
                .padding(.leading, separatorInset)
                .accessibilityHidden(true)
            }
            row
          }
        }
      }
      .padding(.vertical, 2)
      .background(
        RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Color(uiColor: Palette.groupFill)))
    }
  }
}
#endif
