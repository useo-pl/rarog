// Pełne tło popoverów apki. Systemowe szkło iOS 26/27 (Liquid Glass) rozmywa to, co leży pod
// popoverem: nad ciemnym transkryptem i listą agentów wychodziła szara plama z rozmytymi literami, drugorzędny
// atrament (`muted2`: liczby `+a −b`, etykiety) tracił kontrast, a ciemne kapsuły (`surface2`, wygaszone
// „Zatwierdź") znikały na jaśniejszym szkle (zrzuty iPada 13" w `GlassScreenshotUITests`). Popover z treścią
// do czytania stoi więc na pełnym `Palette.surface`, jak karta: `muted2` trzyma na nim AA w obu motywach
// (`PaletteContrastTests`). Na telefonie popover jest arkuszem i ten sam modyfikator daje mu to samo tło.
//
// The glass bubble: a popover content that floats for a moment over what is under it (the background-tasks bubble,
// the terminals menu of a project card) asks for the app's own glass with `.popoverGlass()`: a dark tint over a system blur (`PopoverGlassFill`), dark
// enough that every ink keeps 4.5:1 (`PopoverGlassTests`), a full color with Reduce Transparency. The content
// tells the modifier through a preference, so the presenting code keeps one `.popoverSurface()` for every popover.
//
// Rogi i strzałka: `presentationBackground` maluje tylko obszar treści — zaokrąglony
// prostokąt z czterema jednakowymi rogami. Platforma szkła pod spodem ma strzałkę i ciaśniejszy róg obok niej,
// więc na iPadzie przy strzałce wystawało jaśniejsze szkło (zrzut: ciało #171717, strzałka i „ucho” w kolorze
// szkła). Mostek `PopoverChrome` koloruje samą platformę popovera tym samym `surface`: strzałka i rogi mają kolor
// treści z definicji. Telefon i wąskie okno (popover zaadaptowany do arkusza) zostają przy samym tle prezentacji.
// A glass bubble clears the platform instead (no system glass under the app's glass, no second tint layer), so
// it floats as a rounded card without a visible arrow.
// Strażnik: `PopoverSurfaceSourceTests` (każdy `.popover(` w kodzie ma `.popoverSurface()`, a modyfikator — mostek).
// Właściciel: nagłówek.

#if os(iOS)
import SwiftUI
import UIKit

extension View {
  /// Tło prezentacji (popover iPada i arkusz, w który zmienia się na telefonie): pełne `Palette.surface` zamiast
  /// systemowego szkła, a na iPadzie ten sam kolor na strzałce i rogach popovera; szkło apki, gdy treść o nie
  /// prosi (`popoverGlass()`). Stawia się w domknięciu `.popover { … }`, na treści popovera.
  func popoverSurface() -> some View {
    modifier(PopoverSurfaceModifier())
  }

  /// Asks the enclosing `popoverSurface()` for the app's glass instead of the full `surface`.
  func popoverGlass() -> some View {
    preference(key: PopoverGlassKey.self, value: true)
  }
}

extension EnvironmentValues {
  /// The popover stands on the glass (`popoverGlass()`): its pinned footer and the phone's bar take the same fill.
  @Entry var popoverGlass: Bool = false
}

/// The content of a popover asks for the glass.
private struct PopoverGlassKey: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

private struct PopoverSurfaceModifier: ViewModifier {
  @State private var glass = false

  func body(content: Content) -> some View {
    content
      .environment(\.popoverGlass, glass)
      .onPreferenceChange(PopoverGlassKey.self) { [$glass] wants in
        if $glass.wrappedValue != wants { $glass.wrappedValue = wants }
      }
      .presentationBackground {
        if glass { PopoverGlassFill() } else { Color(uiColor: Palette.surface) }
      }
      .background(PopoverChrome(glass: glass))
  }
}

/// The app's glass: the `popoverGlass` tint over a system blur; with Reduce Transparency the same color, opaque
/// (`PopoverGlassMaterial`).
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

/// Niewidoczny kontroler w treści popovera: przed pokazaniem (i raz jeszcze po nim, gdyby system przestawił
/// platformę w trakcie prezentacji) bierze `popoverPresentationController` najbliższego przodka i daje mu kolor
/// `surface`; od iOS 26.1 także efekt tła (`UIColorEffect`), który zastępuje szkło platformy. Only a popover that stays
/// a popover (the regular width, or kept one in the compact width); one adapted to a sheet has the background of
/// `presentationBackground`. A glass bubble gets a clear platform: only the content's glass shows.
private struct PopoverChrome: UIViewControllerRepresentable {
  let glass: Bool

  func makeUIViewController(context: Context) -> Controller { Controller() }

  func updateUIViewController(_ controller: Controller, context: Context) {
    guard controller.glass != glass else { return }
    controller.glass = glass
    controller.paint()
  }

  final class Controller: UIViewController {
    var glass = false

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
      // Szerokość PREZENTUJĄCEGO: treść popovera na iPadzie bywa sama w wąskiej klasie, a o tym, czy popover
      // zostaje popoverem (`presentationCompactAdaptation(.sheet)`), decyduje okno pod nim.
      guard let popover = popoverPresentationController, staysPopover(popover) else { return }
      if glass {
        popover.backgroundColor = .clear
        if #available(iOS 26.1, *) { popover.backgroundEffect = UIColorEffect(color: .clear) }
        return
      }
      if popover.backgroundColor != Palette.surface { popover.backgroundColor = Palette.surface }
      if #available(iOS 26.1, *) { popover.backgroundEffect = UIColorEffect(color: Palette.surface) }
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
