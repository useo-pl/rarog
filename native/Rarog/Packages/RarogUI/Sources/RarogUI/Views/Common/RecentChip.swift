#if os(iOS)
import SwiftUI

// Chip of a choice in a row. Used by: the recent project row of the "New Session" sheet and the model and effort rows
// of the "Model and Effort" sheet (both flow into lines).

/// A choice chip on the control fill of its ground (`ControlGround`), `text2` ink in monospace. The chosen chip stands
/// out like the chosen segment of a segmented control: the segment plate (`ControlGround.segmentPlate`, a clear step
/// above the resting chips) with the selected rim and `text` ink. Drawn 32 pt, touch target 44 pt.
struct RecentChip: View {
  /// Pill touch target (32 pt drawn, 44 pt for a finger) — More… stands at the same height.
  static let hitHeight: CGFloat = ControlMetrics.target

  let label: String
  let pressed: Bool
  var ground: ControlGround = .window

  var body: some View {
    Text(label)
      .appFont(.footnote.monospaced())
      .lineLimit(1)
      .padding(.horizontal, 13)
      .padding(.vertical, 4)
      .frame(minHeight: ControlMetrics.Pill.height)
      .background(Capsule().fill(Color(uiColor: pressed ? ground.segmentPlate : ground.rest)))
      .overlay { if pressed { Capsule().selectionRimStroke() } }
      .foregroundStyle(Color(uiColor: pressed ? Palette.text : Palette.text2))
      .frame(minHeight: Self.hitHeight)
      .contentShape(Capsule())
  }
}
#endif
