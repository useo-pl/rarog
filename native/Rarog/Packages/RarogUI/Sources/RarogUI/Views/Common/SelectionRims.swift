#if os(iOS)
import SwiftUI
import UIKit

// The selection rims of the shared controls: the lit rim of a switch that is on, and the flat rim of where you are.
// Owner: shared look.

extension InsettableShape {
  /// The rim of a selected switch along this shape: 1 pt with a lighter top edge; stronger under Increase Contrast
  /// (`Palette.selectionRim`).
  func selectionRimStroke() -> some View {
    strokeBorder(
      LinearGradient(
        colors: [Color(uiColor: Palette.selectedRimTop), Color(uiColor: Palette.selectedRim)],
        startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35)),
      lineWidth: 1)
  }
}

extension View {
  /// The rim of a selected switch (segment plate, selected pill, a button in its "open" state): a capsule rim with a
  /// lighter top edge; stronger under Increase Contrast (`Palette.selectionRim`).
  func selectedRim() -> some View {
    overlay(Capsule().selectionRimStroke())
  }

  /// The flat rim of where you are (selected row, current tab, current row of the "+2" window), drawn along `shape`
  /// with no light from above.
  func selectedRowRim<S: InsettableShape>(_ shape: S) -> some View {
    overlay(shape.strokeBorder(Color(uiColor: Palette.selectedRowRim), lineWidth: 1))
  }
}
#endif
