#if os(iOS)
import SwiftUI

// Chip of a choice in a row. Used by: the recent project row of the "New Session" sheet and the model and effort rows
// of the "Model and Effort" sheet (both flow into lines).

/// A choice chip on the control fill of the ground it stands on (`ControlGround`: the window of New Session, the
/// popover `surface` of Model and Effort), `text2` ink in monospace. The chosen chip stands out like the chosen
/// segment of a segmented control, a step stronger because no track surrounds it: the chip plate
/// (`ControlGround.chipPlate`) with the chip rim (`Palette.chipRim`) and `text` ink. Drawn 32 pt, touch target 44 pt.
struct RecentChip: View {
  /// Pill touch target (32 pt drawn, 44 pt for a finger) — More… stands at the same height.
  static let hitHeight: CGFloat = ControlMetrics.target

  let label: String
  let pressed: Bool
  let ground: ControlGround

  var body: some View {
    Text(label)
      .appFont(.footnote.monospaced())
      .lineLimit(1)
      .padding(.horizontal, 13)
      .padding(.vertical, 4)
      .frame(minHeight: ControlMetrics.Pill.height)
      .background(Capsule().fill(Color(uiColor: pressed ? ground.chipPlate : ground.rest)))
      .overlay { if pressed { Capsule().strokeBorder(Color(uiColor: Palette.chipRim), lineWidth: 1) } }
      .foregroundStyle(Color(uiColor: pressed ? Palette.text : Palette.text2))
      .frame(minHeight: Self.hitHeight)
      .contentShape(Capsule())
  }
}
#endif
