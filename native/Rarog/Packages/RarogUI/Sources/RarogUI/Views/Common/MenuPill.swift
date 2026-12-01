#if os(iOS)
import SwiftUI

// Label of a system `Menu` that picks one value. Used by: the Start section of the "New Session" sheet (model and
// effort).

/// The short value and the menu sign in an outlined capsule, drawn 32 pt (`ControlMetrics.Pill`), touch target 44 pt.
/// No fill: the line marks it as a menu beside the filled controls of the window. The label and the value for
/// VoiceOver come from the `Menu` that carries it.
struct MenuPill: View {
  let text: String

  var body: some View {
    HStack(spacing: 6) {
      Text(text).lineLimit(1)
      Image(systemName: "chevron.up.chevron.down")
        .appFont(.caption.weight(.semibold))
        .foregroundStyle(Color(uiColor: Palette.muted))
    }
    .appFont(.footnote.monospaced())
    .foregroundStyle(Color(uiColor: Palette.text2))
    .padding(.leading, 12)
    .padding(.trailing, 10)
    .frame(minHeight: ControlMetrics.Pill.height)
    .overlay(Capsule().strokeBorder(Color(uiColor: Palette.ctlLine), lineWidth: 1))
    .frame(minHeight: ControlMetrics.target)
    .contentShape(Rectangle())
  }
}
#endif
