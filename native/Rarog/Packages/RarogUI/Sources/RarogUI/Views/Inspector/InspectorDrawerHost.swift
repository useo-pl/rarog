#if os(iOS)
import SwiftUI
import UIKit

// The panel drawer's host pieces beside its view (`InspectorDrawer`): its helper objects, the box's place for touches
// in the host, the host's view handed to the drawer's slide, and the environment values of the drawer and its keys.
// Owner: panel.

/// The panel drawer's helper objects, made once per identity of the drawer, as the list drawer's (`ListDrawerParts`).
/// Nothing here is published.
@MainActor
final class InspectorDrawerParts: ObservableObject {
  /// The slide to rest after a lift, outside the main thread (`DrawerSlide`); it knows the host's view.
  let motion = DrawerSlide()
  /// How far into its own path a gesture started that took the box from a slide (`InspectorDrawerMotion.taken`).
  var taken: CGFloat = 0
  /// How far the dim on screen stood from the gesture's own opacity when the gesture took the box from a slide; the
  /// gesture adds it to its dim until the lift.
  var dimTaken: Double = 0
  /// A gesture is taking the box from a slide: the flip a lift still waits for runs with no animation.
  var fingerTakes = false
}

/// The box's place in the drawer's host, which also holds the box's shadow on its `leading` side and the screen inset on
/// its `trailing` side.
struct InspectorDrawerBoxShape: Shape {
  let leading: CGFloat
  let trailing: CGFloat

  func path(in rect: CGRect) -> Path {
    // A height above and below `rect`: the stack's view reaches into the window's top and bottom safe areas.
    Path(CGRect(
      x: rect.minX + leading, y: rect.minY - rect.height, width: max(0, rect.width - leading - trailing),
      height: rect.height * 3))
  }
}

/// Hands the drawer host's view, the navigation controller's, to the drawer's slide, and takes the stack out of the
/// accessibility tree while `outOfTree` (`DrawerStackAccessibilityView`, as the list drawer's stack does).
struct InspectorDrawerHost: UIViewRepresentable {
  let outOfTree: Bool
  let motion: DrawerSlide

  func makeUIView(context: Context) -> DrawerStackAccessibilityView {
    DrawerStackAccessibilityView()
  }

  func updateUIView(_ view: DrawerStackAccessibilityView, context: Context) {
    view.motion = motion
    view.outOfTree = outOfTree
    view.apply()
  }
}

extension EnvironmentValues {
  /// The open drawer's gate on the panel's row taps; `nil` outside the drawer (the iPad's column, the phone's sheet).
  @Entry var inspectorDrawerTapGate: InspectorDrawerTapGate? = nil
  /// Who holds the keyboard now, for the drawers' key responder and the search window's (`SessionSearchKeyAnchor`);
  /// `nil` = the app's own lookup (`FirstResponder`). Tests that host them give their own: the test process has no
  /// `UIApplication` to ask.
  @Entry var firstResponderLookup: (@MainActor @Sendable () -> UIResponder?)? = nil
}
#endif
