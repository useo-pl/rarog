#if DEBUG && os(iOS)
import SwiftUI
import UIKit

// The popover glass probe: ONLY the Debug build with `RAROG_UI_TEST_GLASS_PROBE` set (`PopoverGlassUITests`). No test
// render shows the blur, so the probe puts the app's real glass on screen over a backdrop it controls: horizontal
// stripes at the pitch of transcript lines, two greys apart. Over the stripes stand a real popover with the app's
// glass (`swiftui`: a SwiftUI `.popover` with `popoverSurface()`; `uikit`: a hosting controller presented as a UIKit
// popover with `clearPopoverGround()` and `popoverHostGlass()`), and the floating card of the session search
// (`floatingGlassCard`). The test reads the screen and measures how much of the stripes shows through each. The
// probe stands in its own window over the app and carries no text. Owner: header.

public enum PopoverGlassProbe {
  static let environmentKey = "RAROG_UI_TEST_GLASS_PROBE"

  /// The stripes: `stripe` pt each, alternately `dark` and `light`.
  static let stripe: CGFloat = 13
  static let dark = Color(white: 20 / 255)
  static let light = Color(white: 100 / 255)

  @MainActor private static var window: UIWindow?
  @MainActor private static var observer: NSObjectProtocol?

  /// Called once at launch: without the variable nothing happens.
  @MainActor public static func installIfAsked(environment: [String: String] = ProcessInfo.processInfo.environment) {
    guard let value = environment[environmentKey], let mode = Mode(rawValue: value), observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: UIScene.didActivateNotification, object: nil, queue: .main
    ) { note in
      let scene = note.object as? UIWindowScene
      MainActor.assumeIsolated { attach(scene, mode: mode) }
    }
  }

  @MainActor private static func attach(_ scene: UIWindowScene?, mode: Mode) {
    guard let scene, window == nil else { return }
    let probe = UIWindow(windowScene: scene)
    probe.windowLevel = .alert + 1
    probe.overrideUserInterfaceStyle = .dark
    probe.rootViewController = ProbeController(mode: mode)
    probe.makeKeyAndVisible()
    window = probe
  }

  enum Mode: String {
    case swiftui, uikit
  }

  /// The empty area a popover of the probe shows: its own size, nothing drawn on it.
  static let popoverSize = CGSize(width: 360, height: 300)
}

private final class ProbeController: UIViewController {
  let mode: PopoverGlassProbe.Mode
  private var presented = false

  init(mode: PopoverGlassProbe.Mode) {
    self.mode = mode
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func viewDidLoad() {
    super.viewDidLoad()
    let screen = UIHostingController(rootView: ProbeScreen(popover: mode == .swiftui))
    addChild(screen)
    screen.view.frame = view.bounds
    screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(screen.view)
    screen.didMove(toParent: self)
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard mode == .uikit, !presented else { return }
    presented = true
    let host = UIHostingController(rootView: ProbePopoverContent().popoverHostGlass())
    host.modalPresentationStyle = .popover
    host.clearPopoverGround()
    host.preferredContentSize = PopoverGlassProbe.popoverSize
    host.popoverPresentationController?.sourceView = view
    host.popoverPresentationController?.sourceRect = CGRect(x: 80, y: 120, width: 1, height: 1)
    host.popoverPresentationController?.permittedArrowDirections = [.up]
    present(host, animated: false)
  }
}

/// The stripes over the whole window, the floating card at the bottom and, in the SwiftUI mode, the anchor of the
/// popover at the top.
private struct ProbeScreen: View {
  let popover: Bool
  @State private var shown = false

  var body: some View {
    ZStack(alignment: .topLeading) {
      Canvas { context, size in
        let stripe = PopoverGlassProbe.stripe
        var top: CGFloat = 0
        var index = 0
        while top < size.height {
          let color = index % 2 == 0 ? PopoverGlassProbe.dark : PopoverGlassProbe.light
          context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: stripe)), with: .color(color))
          top += stripe
          index += 1
        }
      }
      .ignoresSafeArea()
      Color.clear
        .frame(width: 1, height: 1)
        .popover(isPresented: $shown, arrowEdge: .top) {
          ProbePopoverContent().popoverSurface()
        }
        .padding(.leading, 80)
        .padding(.top, 120)
      VStack {
        Spacer()
        HStack(alignment: .bottom) {
          ProbeMark()
            .frame(width: PopoverGlassProbe.popoverSize.width, height: 240)
            .floatingGlassCard(RoundedRectangle(cornerRadius: Radius.popover, style: .continuous), deep: true)
            .accessibilityIdentifier("glassProbe.card")
          Spacer()
          ProbeMark()
            .frame(width: 200, height: 240)
            .accessibilityIdentifier("glassProbe.reference")
        }
        .padding(40)
      }
    }
    .onAppear { if popover { shown = true } }
  }
}

/// What a probe popover holds: nothing visible, only its size and the identifier the test finds it by.
private struct ProbePopoverContent: View {
  var body: some View {
    ProbeMark()
      .frame(width: PopoverGlassProbe.popoverSize.width, height: PopoverGlassProbe.popoverSize.height)
      .accessibilityIdentifier("glassProbe.popover")
  }
}

/// An invisible area the test finds by its identifier: an element for XCUITest, nothing on screen.
private struct ProbeMark: View {
  var body: some View {
    Color.clear
      .contentShape(Rectangle())
      .accessibilityElement()
      .accessibilityAddTraits(.isImage)
  }
}
#endif
