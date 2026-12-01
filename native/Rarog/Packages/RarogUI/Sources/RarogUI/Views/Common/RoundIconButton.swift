#if os(iOS)
import SwiftUI
import UIKit

// Round icon buttons: a glyph in a filled circle of the control color, for the headers and the field.
// `HeaderIconButtonStyle` keeps the bare glyph for the places that stay without a circle.
// Owner: shared look.

/// The colors of a round icon button in one state. The style draws them; the rule stands here once.
struct RoundIconLook: Equatable {
  let fill: UIColor
  let ink: UIColor
  /// Selected: the fill carries the selection rim (`selectedRim`).
  var selected = false

  /// Selected: `ctlOn` with `text` ink (`muted2` does not reach 4.5:1 on `ctlOn`). At rest: `ctl` with `muted` ink.
  /// The pointer and the finger light the ink to `text` but keep the fill, so hover never reads as a selection.
  /// A disabled button keeps its fill with the quietest ink.
  static func resolve(
    ground: ControlGround, selected: Bool, hovered: Bool, pressed: Bool, enabled: Bool = true
  ) -> RoundIconLook {
    let fill = selected ? ground.selected : ground.rest
    guard enabled else { return RoundIconLook(fill: fill, ink: Palette.muted2, selected: selected) }
    return RoundIconLook(
      fill: fill, ink: selected || hovered || pressed ? Palette.text : Palette.muted, selected: selected)
  }
}

/// A glyph in a filled circle (`ctl`, selected `ctlOn`). The circle is drawn at its size; the touch target stays 44 pt
/// around it (`ControlMetrics.target`).
struct RoundIconButtonStyle: ButtonStyle {
  enum Size: CaseIterable, Sendable {
    /// The circle is the whole target.
    case large
    /// A smaller circle inside the target.
    case small
    /// The circle in the project header.
    case projectHeader
    /// The buttons of the message field, which keep their own tuned size.
    case field
    /// The list bar's circles where full-size ones leave the title too little room (`SessionListMetrics`).
    case listBarCompact

    var diameter: CGFloat {
      switch self {
      case .large: ControlMetrics.Icon.large
      case .small: ControlMetrics.Icon.small
      case .projectHeader: ControlMetrics.Icon.projectHeader
      case .field: ControlMetrics.Icon.field
      case .listBarCompact: SessionListMetrics.headerCircleCompact
      }
    }
  }

  var size: Size = .large
  var ground: ControlGround = .box
  /// The switch is on (its panel, menu or window is open).
  var selected = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    RarogHoverReader(enabled: enabled) { hovered in
      RoundIconFace(
        label: configuration.label, size: size,
        look: .resolve(
          ground: ground, selected: selected, hovered: hovered, pressed: configuration.isPressed, enabled: enabled))
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityShowsLargeContentViewer()
  }
}

/// The drawn button in one state, without the pointer and the press it reacts to.
struct RoundIconFace<Label: View>: View {
  let label: Label
  let size: RoundIconButtonStyle.Size
  let look: RoundIconLook

  var body: some View {
    label
      .headerGlyph()
      .foregroundStyle(Color(uiColor: look.ink))
      .frame(width: size.diameter, height: size.diameter)
      // A colour clipped to a circle, not a filled shape: the list column's bar on iPad draws a filled shape in one
      // flat tone whatever its colour (iOS 27), and the circles there came out black.
      .background(Color(uiColor: look.fill).clipShape(Circle()))
      .overlay { if look.selected { Circle().selectionRimStroke() } }
      .frame(minWidth: ControlMetrics.target, minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
  }
}
#endif
