#if os(iOS)
import SwiftUI

// The session list's last row while the Active only mode hides idle sessions. Owner: list.

/// "N idle hidden · Show": how many idle sessions the mode hides (`ProjectTreeRow.idleHidden`) and one button back to
/// all of them. The whole row is the button, so the finger and the pointer hit it anywhere; VoiceOver hears the count
/// as the label and what the button does as the hint.
struct IdleHiddenRow: View {
  let count: Int
  let show: () -> Void

  var body: some View {
    Button(action: show) {
      Text(Self.text(count: count))
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .frame(maxWidth: .infinity, minHeight: SessionListMetrics.projectRowMinHeight, alignment: .leading)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .selectionDisabled()
    .accessibilityLabel(UICopy.listIdleHidden(count: count))
    .accessibilityHint(UICopy.listIdleHiddenHint)
    .accessibilityIdentifier("list.idleHidden")
  }

  /// The count and the action joined by the language's dot, the action in the link ink.
  static func text(count: Int) -> AttributedString {
    let show = UICopy.listIdleHiddenShow
    var text = AttributedString(UICopy.list([UICopy.listIdleHidden(count: count), show], .dot))
    if let range = text.range(of: show, options: .backwards) {
      text[range].foregroundColor = Color(uiColor: Palette.linkInk)
    }
    return text
  }
}
#endif
