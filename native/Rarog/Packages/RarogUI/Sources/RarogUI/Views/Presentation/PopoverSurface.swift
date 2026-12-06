// The ground of every popover of the app and of the session search window: the app's own glass
// (`PopoverGlassFill`), a tint over a weaker blur (`PopoverBlurView`), so the content under the popover shows through
// as soft blurred bands, shapes and colours. The system materials and Liquid Glass are not used: at full strength
// they blur the text behind into one flat grey, and over a dark transcript their brightness is nobody's to control.
// The tint keeps every ink at 4.5:1 over the brightest (dark theme) and darkest (light theme) blurred backdrop
// (`PopoverGlassTests`); Reduce Transparency draws the same colour solid. On the phone a popover adapts to a sheet
// and the same modifier gives the sheet the same glass.
//
// One layer: the glass stands under the popover's content and the presentation background is clear. Under a SwiftUI
// popover the system keeps its own blur and Liquid Glass on the popover platform (with its arrow) even when the
// platform's color and effect are cleared, so the `PopoverChrome` bridge clears them and hides that platform; the
// popover floats as a rounded card without an arrow. A hosting controller presented as a UIKit popover clears its view
// and platform before it is presented (`clearPopoverGround()`) and its root draws the glass (`popoverHostGlass()`).
// A floating card that is not a presentation (the session search window) takes the same glass with
// `floatingGlassCard`. Guards: `PopoverSurfaceSourceTests` (every `.popover(` has `.popoverSurface()` in its
// content, every UIKit popover clears its ground, the session search window stands on the glass); on screen
// `PopoverGlassUITests` (the stripes behind a SwiftUI popover, a UIKit popover and the floating card still show).
// Owner: header.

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

  /// A floating card that is not a presentation (the session search window): the app's glass in `shape`, the
  /// `border` line and a shadow outside the card, `deep` under the tab bar. The glass is translucent, so a shadow
  /// under it would darken what shows through: the shadow is masked to the outside of the shape.
  func floatingGlassCard<S: InsettableShape>(_ shape: S, deep: Bool) -> some View {
    background { PopoverGlassFill() }
      .clipShape(shape)
      .overlay(shape.strokeBorder(Color(uiColor: Palette.border)))
      .background {
        shape.fill(.black)
          .shadow(color: .black.opacity(deep ? 0.6 : 0.35), radius: 24, y: deep ? 18 : 8)
          .mask {
            Rectangle().padding(-80)
              .overlay { shape.fill(.black).blendMode(.destinationOut) }
              .compositingGroup()
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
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
      .background { PopoverGlassFill().ignoresSafeArea() }
      .presentationBackground(.clear)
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
      if material.blur { PopoverBlur(fraction: PaletteTokens.popoverGlassBlur) }
      Color(
        uiColor: Palette.dynamic(
          dark: material.color.dark, light: material.color.light,
          darkAlpha: material.alpha.dark, lightAlpha: material.alpha.light))
    }
  }
}

/// An invisible controller in the popover's content: before the popover shows (and once more after, in case the
/// system resets the platform during the presentation) it takes the `popoverPresentationController` of the nearest
/// ancestor, clears its color and, from iOS 26.1, its background effect (`UIColorEffect`), and hides the platform
/// beside the content, whose system blur and Liquid Glass stay on screen otherwise. Only a popover that stays a
/// popover (the regular width, or one kept a popover in the compact width); a popover adapted to a sheet shows the
/// content's glass on a clear sheet.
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
      hideSystemGround(popover)
    }

    /// Under a SwiftUI popover the system keeps its own full blur and Liquid Glass, whatever the platform's color and
    /// effect say: a UIKit popover clears them before it is presented, a SwiftUI one cannot. The app's lighter blur
    /// would then blur that flat grey, and nothing behind the popover would show. So everything in the popover view
    /// beside the content's branch is hidden, up to the popover view itself; the dimming view beside the popover view,
    /// which closes the popover on a tap outside, stays.
    private func hideSystemGround(_ popover: UIPopoverPresentationController) {
      guard let container = popover.containerView, var branch = popover.presentedViewController.viewIfLoaded
      else { return }
      while let parent = branch.superview, parent !== container {
        for sibling in parent.subviews where sibling !== branch { sibling.isHidden = true }
        branch = parent
      }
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
