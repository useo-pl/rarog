import Foundation

/// How far the drawer's box travels as it opens or closes: from where it stands, at the trailing edge of the safe
/// area, to past the screen's trailing edge with its shadow. Plain values, so the logic tests on macOS check it.
enum InspectorDrawerMotion {
  /// The box's frame: the panel's default width, the box and the screen inset on its trailing side.
  static var frameWidth: Double { InspectorModel.defaultWidth }
  /// How far the box's shadow reaches beyond its edge (the CSS blur, twice the SwiftUI radius).
  static var shadowReach: Double { PaletteTokens.BoxRim.shadowBlur }

  /// The box's frame, the safe area beside it and its shadow: the move's slow end then runs off screen, not beside
  /// the system strip a landscape phone keeps in its trailing safe area.
  static func travel(trailingSafeArea: Double) -> Double {
    frameWidth + trailingSafeArea + shadowReach
  }
}

#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The session's right panel as a drawer over the session on a phone at a regular width and height (an unfolded
// foldable, both orientations; `InspectorPresentation.drawer`). It slides in from beyond the screen's trailing edge
// over a dimmed session, which keeps its width, and leaves past that edge (`InspectorDrawerMotion`). The list stays as
// it is. It opens from the header's panel button, Cmd+I, the status line, the background pill and a swipe from the
// right edge of the screen; a tap or a rightward swipe on the dimmed session, the button, Cmd+I, Esc and VoiceOver's
// escape gesture close it. The open state is the phone's
// `inspector.sheet` (`Model/InspectorSheet.swift`), so another screen or the list's drawer takes it down. The open
// drawer holds the keyboard (`InspectorDrawerKeyResponder`): the covered session's message field and cards get no keys,
// and the field gets its focus back when the drawer closes. The edge swipe rests while anything is presented in the
// window or the session search window stands. Owner: panel.

struct InspectorDrawer: View {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The window lays the panel out as this drawer (`inspectorPresentation(phone:) == .drawer`).
  let active: Bool
  /// The panel's changes in the directory are the last known state (`inspectorGitStale`).
  let gitStale: (String) -> Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The session search window: the edge swipe rests while it stands (it is an overlay, not a presentation).
  @Environment(SessionSearch.self) private var search: SessionSearch?
  /// The window's safe area beside the trailing edge, which the box crosses on its way off screen.
  @State private var trailingSafeArea: CGFloat = 0

  /// A rightward drag on the dimmed session or on the panel at least this long closes the drawer; a leftward one from
  /// the right edge at least this long opens it.
  static var swipe: CGFloat { 40 }

  var body: some View {
    let state = store.state
    let sessionId = active ? navigation.inspectorSheetSession(state) : nil
    ZStack(alignment: .trailing) {
      if sessionId != nil {
        Color.black.opacity(ListDrawer<EmptyView>.dim)
          .contentShape(Rectangle())
          .onTapGesture { navigation.closeInspectorSheet() }
          .gesture(DragGesture(minimumDistance: 12).onEnded { drag in
            if Self.closes(drag.translation) { navigation.closeInspectorSheet() }
          })
          // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
          // a tap or swipe beside a landscape phone's sensor housing reached the session under the dim.
          .ignoresSafeArea()
          .accessibilityHidden(true)
          .transition(.opacity)
      }
      if let sessionId {
        InspectorPanel(store: store, sessionId: sessionId, gitStale: gitStale(sessionId), placement: .drawer)
          .padding(.trailing, ControlMetrics.Box.screenInset)
          .modifier(DetailChrome())
          // The panel measures the keyboard itself (`KeyboardProbe`); SwiftUI does not shrink it a second time.
          .ignoresSafeArea(.keyboard)
          // A rightward swipe over the panel closes it too; the panel's own vertical scroll keeps working.
          .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
            if Self.closes(drag.translation) { navigation.closeInspectorSheet() }
          })
          // The app's toast at the bottom of the drawer: the session screen shows none while the panel is open.
          .modifier(ToastOverlay(
            navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: state),
            slot: .inspectorSheet))
          // The drawer takes the keyboard from the covered session; Esc closes it. The panel's own field (the
          // files search) passes an empty field's Esc on to the shortcut below.
          .background { InspectorDrawerKeys { navigation.closeInspectorSheet() } }
          .dismissOnEscape { navigation.closeInspectorSheet() }
          .accessibilityAddTraits(.isModal)
          .accessibilityAction(.escape) { navigation.closeInspectorSheet() }
          .id(sessionId)
          .transition(
            reduceMotion
              ? .opacity : .offset(x: InspectorDrawerMotion.travel(trailingSafeArea: Double(trailingSafeArea))))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingSafeArea = $0 }
    .animation(Motion.animation(for: .surface, reduceMotion: reduceMotion), value: sessionId)
    .background {
      EdgeSwipeProbe(
        enabled: active && sessionId == nil && opensFromEdge(state),
        blocked: { [weak search] window in Self.edgeBlocked(window: window, search: search) }
      ) {
        let state = store.state
        guard navigation.inspectorSheetSession(state) == nil, opensFromEdge(state) else { return }
        navigation.toggleInspectorSheet(state)
      }
    }
  }

  /// The swipe from the right edge opens the panel only over a Claude session with nothing else in front of it: no
  /// list drawer, no window or form of the app.
  private func opensFromEdge(_ state: AppState) -> Bool {
    navigation.inspectorSession(state) != nil && !navigation.drawerOpen && navigation.sheet == nil
      && navigation.popup == nil
  }

  /// What the navigation does not know stands in front of the session: a controller presented in `window` (the model
  /// pill's popover, the usage sheet, a confirmation, by the root or any child) or the session search window. The edge
  /// swipe neither begins nor opens the drawer then.
  @MainActor
  static func edgeBlocked(window: UIWindow?, search: SessionSearch?) -> Bool {
    search?.windowShown == true || SessionSearchPresentationGate.isBlocked(window)
  }

  /// A mostly horizontal drag to the right of at least ``swipe``.
  static func closes(_ translation: CGSize) -> Bool {
    translation.width >= swipe && abs(translation.width) > abs(translation.height)
  }
}

/// A swipe from the right edge of the window: a `UIScreenEdgePanGestureRecognizer` on the window, so the edge takes no
/// taps from what stands there (the header's "×", the composer's Send, the transcript's scroll), and only a leftward
/// drag of at least ``InspectorDrawer/swipe`` that started at the edge opens the drawer. `blocked` is asked when the
/// swipe would begin and again right before it opens: a popover or the search window may have come up in between. The
/// swipe does not begin while the left edge's swipe is under way (`ListDrawerEdgeSwipe`), and the reverse.
private struct EdgeSwipeProbe: UIViewRepresentable {
  let enabled: Bool
  let blocked: @MainActor (UIWindow?) -> Bool
  let open: @MainActor () -> Void

  func makeUIView(context: Context) -> EdgeSwipeProbeView {
    EdgeSwipeProbeView()
  }

  func updateUIView(_ view: EdgeSwipeProbeView, context: Context) {
    view.open = open
    view.blocked = blocked
    view.enabled = enabled
  }
}

private final class EdgeSwipeProbeView: UIView, UIGestureRecognizerDelegate {
  var open: (@MainActor () -> Void)?
  var blocked: @MainActor (UIWindow?) -> Bool = { _ in false }
  var enabled = false {
    didSet { recognizer.isEnabled = enabled }
  }
  private lazy var recognizer: UIScreenEdgePanGestureRecognizer = {
    let recognizer = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(pan(_:)))
    recognizer.edges = .right
    recognizer.delegate = self
    recognizer.isEnabled = enabled
    return recognizer
  }()
  /// The current swipe already opened the drawer.
  private var fired = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    recognizer.view?.removeGestureRecognizer(recognizer)
    newWindow?.addGestureRecognizer(recognizer)
  }

  @objc private func pan(_ recognizer: UIScreenEdgePanGestureRecognizer) {
    switch recognizer.state {
    case .began:
      fired = false
    case .changed, .ended:
      guard !fired, recognizer.translation(in: recognizer.view).x <= -InspectorDrawer.swipe else { return }
      fired = true
      guard !blocked(window) else { return }
      open?()
    default:
      break
    }
  }

  /// The delegate's question about the window's edge recognizer; `UIView` declares the same selector, and this view
  /// holds no recognizer of its own. The window is this view's (a window's own `window` is `nil`).
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard !blocked(window) else { return false }
    return !(gestureRecognizer.view?.gestureRecognizers ?? []).contains { other in
      guard other !== gestureRecognizer, let edge = other as? UIScreenEdgePanGestureRecognizer else { return false }
      return edge.edges.contains(.left) && [.began, .changed].contains(edge.state)
    }
  }

  /// The edge swipe goes along with the scroll views under the finger rather than waiting for them.
  func gestureRecognizer(
    _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool {
    true
  }
}

/// Places the drawer's key responder in the open panel (zero size, no touches).
private struct InspectorDrawerKeys: UIViewRepresentable {
  let close: @MainActor () -> Void

  func makeUIView(context: Context) -> InspectorDrawerKeyResponder {
    InspectorDrawerKeyResponder()
  }

  func updateUIView(_ view: InspectorDrawerKeyResponder, context: Context) {
    view.onEscape = close
  }
}

/// The open drawer's hold on the keyboard, in the pattern of the session search's receiver
/// (`SessionSearch/SessionSearchKeyResponder.swift`): it becomes the first responder as soon as the drawer is in a
/// window, so the message field of the covered session (its Esc that interrupts the turn, Return that sends, typing)
/// and the cards' keys are out of the responder chain. Esc closes the drawer; other keys without Cmd do nothing; keys
/// with Cmd go on to the app's shortcuts. The responder before the drawer is kept weakly and gets the keyboard back
/// when the drawer leaves the window, on the next turn of the main loop, only if it had it, nobody took the keyboard
/// meanwhile and it is still in a window: the drawer never gives the field a focus it did not have. A sheet opened
/// from the drawer (the diff) keeps this responder as its own previous one and gives the keyboard back to it.
final class InspectorDrawerKeyResponder: UIView {
  var onEscape: @MainActor () -> Void = {}
  /// The current first responder — injected in tests (the test process has no `UIApplication`).
  var currentResponder: @MainActor () -> UIResponder? = { FirstResponder.current() }
  /// Who held the keyboard before the drawer (the message field, a card's screen).
  private(set) weak var previous: UIResponder?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var canBecomeFirstResponder: Bool { window != nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard window != nil else { return }
    // Out of the layout pass that placed the view.
    DispatchQueue.main.async { [weak self] in self?.take() }
  }

  /// Takes the keyboard and remembers who had it. `false` = UIKit refused (no window).
  @discardableResult
  func take() -> Bool {
    guard window != nil else { return false }
    if isFirstResponder { return true }
    let before = currentResponder()
    guard becomeFirstResponder() else { return false }
    if before !== self { previous = before }
    return true
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    guard newWindow == nil else { return }
    let previous = self.previous
    self.previous = nil
    if isFirstResponder { _ = resignFirstResponder() }
    guard let previous else { return }
    let currentResponder = currentResponder
    DispatchQueue.main.async {
      guard currentResponder() == nil else { return }
      if let view = previous as? UIView, view.window == nil { return }
      previous.becomeFirstResponder()
    }
  }

  // MARK: - Keys

  override var keyCommands: [UIKeyCommand]? { Self.commands }

  private static let commands: [UIKeyCommand] = {
    let escape = UIKeyCommand(
      input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(InspectorDrawerKeyResponder.escapeKey))
    escape.wantsPriorityOverSystemBehavior = true
    // A held Esc that closed the drawer is not a second press for the screen under it.
    escape.repeatBehavior = .nonRepeatable
    return [escape]
  }()

  @objc func escapeKey() {
    EscapeGrace.closedByEscape()
    onEscape()
  }

  // Keys without Cmd stop here: nothing of the covered session (Return, letters, digits, Tab) takes them. Esc goes on,
  // because UIKit matches the key commands while the press goes up the chain through `super`.
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesBegan(passed, with: event) }
  }

  override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesChanged(passed, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesEnded(passed, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesCancelled(passed, with: event) }
  }

  private static func passing(_ presses: Set<UIPress>) -> Set<UIPress> {
    presses.filter { press in
      guard let key = press.key else { return false }
      return key.modifierFlags.contains(.command) || key.charactersIgnoringModifiers == UIKeyCommand.inputEscape
    }
  }
}
#endif
