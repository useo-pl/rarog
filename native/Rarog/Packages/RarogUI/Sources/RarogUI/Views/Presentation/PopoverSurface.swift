// The ground of every popover of the app: the app's own glass (`PopoverGlassFill`), a tint over a system blur, so
// the content under the popover shows through as blurred shapes and colours. The system glass (Liquid Glass) is not
// used: over a dark transcript it turned into a grey smear whose brightness nobody controls, and secondary ink
// (`muted2`) lost its contrast there. The app's tint is chosen so that every ink keeps 4.5:1 over the brightest
// (dark theme) and darkest (light theme) blurred backdrop (`PopoverGlassTests`); Reduce Transparency draws the same
// colour solid. On the phone a popover adapts to a sheet and the same modifier gives the sheet the same glass.
//
// Corners and arrow: `presentationBackground` paints only the content area, a rounded rectangle with four equal
// corners. The popover platform under it has an arrow and a tighter corner beside it, drawn in the system glass. The
// `PopoverChrome` bridge clears that platform, so only the content's glass shows (one layer, not two) and the popover
// floats as a rounded card without a visible arrow. A popover adapted to a sheet keeps the presentation background.
// A hosting controller presented as a UIKit popover has no SwiftUI presentation: it clears its view and platform
// (`clearPopoverGround()`) and its root draws the glass (`popoverHostGlass()`).
// Guard: `PopoverSurfaceSourceTests` (every `.popover(` has `.popoverSurface()` in its content, every UIKit popover
// clears its ground). Owner: header.

#if os(iOS)
import SwiftUI
import UIKit

extension View {
  /// The presentation background of a SwiftUI popover (an iPad popover, or the sheet it turns into on the phone):
  /// the app's glass, and on the iPad a cleared popover platform. Applied inside `.popover { … }`, on its content.
  func popoverSurface() -> some View {
    modifier(PopoverSurfaceModifier())
  }

  /// The root of a hosting controller presented as a UIKit popover (its view and platform cleared with
  /// `clearPopoverGround()`): the app's glass under the whole content, and the bridge that clears the platform's
  /// background effect.
  func popoverHostGlass() -> some View {
    background { PopoverGlassFill().ignoresSafeArea() }
      .background(PopoverChrome())
  }
}

extension UIViewController {
  /// A hosting controller presented as a UIKit popover stands on the app's glass: its view and the popover platform
  /// are clear, and its SwiftUI root draws the glass (`popoverHostGlass()`). Call after setting the presentation
  /// style.
  func clearPopoverGround() {
    view.backgroundColor = .clear
    popoverPresentationController?.backgroundColor = .clear
    if #available(iOS 26.1, *) { popoverPresentationController?.backgroundEffect = UIColorEffect(color: .clear) }
  }
}

private struct PopoverSurfaceModifier: ViewModifier {
  func body(content: Content) -> some View {
    content
      .presentationBackground { PopoverGlassFill() }
      .background(PopoverChrome())
  }
}

/// The app's glass: the `popoverGlass` tint over a system blur; with Reduce Transparency the same color, opaque
/// (`PopoverGlassMaterial`). The pinned footers of a popover and the phone's bar stand on the same fill.
struct PopoverGlassFill: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    let material = PopoverGlassMaterial(reduceTransparency: reduceTransparency)
    ZStack {
      if material.blur { Rectangle().fill(.ultraThinMaterial) }
      Color(
        uiColor: Palette.dynamic(
          dark: material.color.dark, light: material.color.light,
          darkAlpha: material.alpha.dark, lightAlpha: material.alpha.light))
    }
  }
}

/// An invisible controller in the popover's content: before the popover shows (and once more after, in case the
/// system resets the platform during the presentation) it takes the `popoverPresentationController` of the nearest
/// ancestor and clears its color and, from iOS 26.1, its background effect (`UIColorEffect`), which replaces the
/// platform's system glass. Only a popover that stays a popover (the regular width, or one kept a popover in the
/// compact width); one adapted to a sheet has the background of `presentationBackground`.
private struct PopoverChrome: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> Controller { Controller() }

  func updateUIViewController(_ controller: Controller, context: Context) {}

  final class Controller: UIViewController {
    override func loadView() {
      let view = UIView()
      view.isUserInteractionEnabled = false
      view.isAccessibilityElement = false
      view.backgroundColor = .clear
      self.view = view
    }

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      paint()
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      paint()
    }

    func paint() {
      // The PRESENTING side's width: the popover's content on the iPad is sometimes compact on its own, while the
      // window under it decides whether the popover stays one (`presentationCompactAdaptation(.sheet)`).
      guard let popover = popoverPresentationController, staysPopover(popover) else { return }
      popover.backgroundColor = .clear
      if #available(iOS 26.1, *) { popover.backgroundEffect = UIColorEffect(color: .clear) }
    }

    /// A popover in the regular width, or one kept a popover in the compact width
    /// (`presentationCompactAdaptation(.popover)`: its delegate answers `.none` for the compact traits).
    private func staysPopover(_ popover: UIPopoverPresentationController) -> Bool {
      let traits = popover.presentingViewController.traitCollection
      if traits.horizontalSizeClass == .regular { return true }
      let style = popover.delegate?.adaptivePresentationStyle?(for: popover, traitCollection: traits)
      return style == UIModalPresentationStyle.none
    }
  }
}
#endif
