import Foundation

/// How far the drawer's box travels as it opens or closes: from where it stands, at the trailing edge of the safe
/// area, to past the screen's trailing edge with its shadow. Plain values, so the logic tests on macOS check it.
enum InspectorDrawerMotion {
  /// How far the box's shadow reaches beyond its edge (the CSS blur, twice the SwiftUI radius).
  static var shadowReach: Double { PaletteTokens.BoxRim.shadowBlur }

  /// The box's frame in a window `window` pt wide (the box and the screen inset on its trailing side): the panel's
  /// default width, cut as the list's drawer is, so a strip of the dimmed session stays beside it on a narrow phone
  /// (`ListDrawerMetrics`).
  static func frameWidth(window: Double) -> Double {
    Double(ListDrawerMetrics.width(window: CGFloat(window), ideal: CGFloat(InspectorModel.defaultWidth)))
  }

  /// The box's frame `width`, the safe area beside it and its shadow: the move's slow end then runs off screen, not
  /// beside the system strip a landscape phone keeps in its trailing safe area.
  static func travel(width: Double, trailingSafeArea: Double) -> Double {
    width + trailingSafeArea + shadowReach
  }

  /// The box's offset from its place while a finger swipes `inward`, leftward: it starts `travel` out, off
  /// screen, and comes in with the finger, never past its place and never back past the start.
  static func pulled(inward: CGFloat, travel: CGFloat) -> CGFloat {
    travel - ListDrawerPull.reveal(translation: inward, width: travel)
  }

  /// How much of its full depth the dim has with the box `offset` out of `travel`: none off screen, all in place.
  static func shade(offset: CGFloat, travel: CGFloat) -> Double {
    guard travel > 0 else { return 1 }
    return Double(1 - min(max(0, offset), travel) / travel)
  }
}

/// A drag on the open drawer (on the panel or the dimmed session) that pushes the box out under the finger. Its first
/// step settles its direction: a mostly vertical drag is the panel's scroll and never moves the box; a horizontal one
/// moves it by the finger's travel across from that step, so the box does not jump by the drag's starting distance.
/// Lifted at least ``ListDrawerPull/opens`` out, the drawer closes; shorter, the box goes back to its place.
struct InspectorDrawerPush: Equatable {
  /// Where the finger stood across when the drag took its direction; `nil` = a vertical drag.
  let start: CGFloat?

  init(first translation: CGSize) {
    start = abs(translation.width) > abs(translation.height) ? translation.width : nil
  }

  /// The box's offset from its place for the drag's `translation`; `nil` = the drag does not move the box.
  func offset(_ translation: CGSize, travel: CGFloat) -> CGFloat? {
    guard let start else { return nil }
    return ListDrawerPull.reveal(translation: translation.width - start, width: travel)
  }

  /// Whether the drawer closes when the finger lifts after `translation`. Under `reduceMotion` the box stays in place,
  /// so nothing jumps and the finger's whole travel across counts toward the threshold, as on the window's swipe.
  func closes(_ translation: CGSize, reduceMotion: Bool = false) -> Bool {
    guard let start else { return false }
    return ListDrawerPull.opensOnRelease(translation: translation.width - (reduceMotion ? 0 : start))
  }
}

/// Keeps a drag on the open drawer from ending as a tap on the panel's row under the finger. A row is a button, and the
/// drag on the panel goes along with it (the panel's vertical scroll must keep working), so the lift would tap the row:
/// a short drag stays inside the row, a long one carries the row along with the box. Once the drag takes the
/// horizontal direction the rows' taps wait, and for ``linger`` after the lift, whichever of the two the system
/// delivers first. A plain tap never takes a direction, so it passes.
@MainActor
final class InspectorDrawerTapGate {
  static let linger: TimeInterval = 0.3
  private var dragging = false
  private var heldUntil = Date.distantPast

  /// A drag on the drawer took the horizontal direction.
  func hold() { dragging = true }

  /// The drag under way ended at `now` (lifted or cancelled); nothing happens without one.
  func release(at now: Date = Date()) {
    guard dragging else { return }
    dragging = false
    heldUntil = now.addingTimeInterval(Self.linger)
  }

  /// Whether a row's tap at `now` goes through.
  func passes(at now: Date = Date()) -> Bool {
    !dragging && now >= heldUntil
  }
}

#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The session's right panel as a drawer over the session on every phone, at any width and in both orientations
// (`InspectorPresentation.drawer`), cut on a narrow phone as the list's drawer is. It slides in from beyond the
// screen's trailing edge over a dimmed session, which keeps its width, and leaves past that edge
// (`InspectorDrawerMotion`). The list stays as it is. It opens from the header's panel button, Cmd+I, the status line,
// the background pill and a leftward swipe on a Claude session (the window's swipe, `PanelSwipeHost`); a tap or a
// rightward drag on the dimmed session or the panel, the button, Cmd+I, Esc and VoiceOver's escape gesture close it.
// The leftward swipe and the rightward drag move the box under the finger,
// the dim following (`InspectorDrawerPush`), and on the lift it settles open or closed from where it stands. The open
// state is the phone's `inspector.sheet` (`Model/InspectorSheet.swift`), so another screen or the list's drawer takes
// it down. The open drawer holds the keyboard (`InspectorDrawerKeyResponder`): the covered session's message field and
// cards get no keys, and the field gets its focus back when the drawer closes. The swipe rests while anything is
// presented in the window or the session search window stands. Owner: panel.

struct InspectorDrawer: View {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The window lays the panel out as this drawer (`inspectorPresentation(phone:) == .drawer`).
  let active: Bool
  /// The drawer's frame for the window (`InspectorDrawerMotion.frameWidth(window:)`).
  let width: CGFloat
  /// The window's swipe, which this drawer follows.
  let followers: PanelSwipeFollowers
  /// The panel's changes in the directory are the last known state (`inspectorGitStale`).
  let gitStale: (String) -> Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The window's safe area beside the trailing edge, which the box crosses on its way off screen.
  @State private var trailingSafeArea: CGFloat = 0
  /// The box held off its place by a finger, or settling off screen after one; `nil` = it stands where the open state
  /// puts it.
  @State private var hold: Hold?
  /// Counts the settles off screen, so a settle that finishes late does not let go of a newer hold.
  @State private var settles = 0
  /// The direction of the drag on the open drawer under way.
  @State private var push: InspectorDrawerPush?
  /// A drag on the open drawer is under way; it goes back to `false` also when the system cancels the drag.
  @GestureState private var pushing = false
  /// The panel's rows wait while a drag on the drawer runs across them.
  @State private var tapGate = InspectorDrawerTapGate()
  /// The window's link opening, which the panel's link rows reach through ``tapGate``.
  @Environment(\.openURL) private var openURL

  /// The box off its place: `sessionId` keeps it on screen while the drawer is closed (pulled by a swipe, or
  /// sliding out after a drag closed it), `offset` is how far out it stands, `finger` whether a finger holds it.
  private struct Hold: Equatable {
    let sessionId: String
    var offset: CGFloat
    var finger: Bool
  }

  var body: some View {
    let state = store.state
    let sessionId = active ? navigation.inspectorSheetSession(state) : nil
    let travel = self.travel
    // Over the open drawer only a finger holds the box: one opened again during a settle off screen stands in place.
    let held = sessionId == nil || hold?.finger == true ? hold : nil
    let shown = sessionId ?? held?.sessionId
    let offset = held?.offset ?? 0
    ZStack(alignment: .trailing) {
      // Always in the tree: clear while no box stands, taking touches only while the drawer is open. A view that leaves
      // with a transition keeps its last hit testing and tap until the transition ends, some 0.45 s after the close,
      // so a tap on the uncovered session in that time would close the closed drawer again.
      Color.black
        .opacity(
          shown == nil ? 0 : ListDrawer<EmptyView>.dim * InspectorDrawerMotion.shade(offset: offset, travel: travel))
        .contentShape(Rectangle())
        .onTapGesture { navigation.closeInspectorSheet() }
        // Before the tap: a tap takes a touch that moved some 30 pt, so a short drag the box followed would close
        // the drawer on the lift instead of letting the box go back.
        .highPriorityGesture(pushGesture(minimumDistance: 12, travel: travel))
        // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
        // a tap or swipe beside a landscape phone's sensor housing reached the session under the dim.
        .ignoresSafeArea()
        .allowsHitTesting(sessionId != nil)
        .accessibilityHidden(true)
      if let shown {
        InspectorPanel(
          store: store, sessionId: shown, gitStale: gitStale(shown), placement: .drawer(width: Double(width)))
          .padding(.trailing, ControlMetrics.Box.screenInset)
          .modifier(DetailChrome())
          // The panel measures the keyboard itself (`KeyboardProbe`); SwiftUI does not shrink it a second time.
          .ignoresSafeArea(.keyboard)
          // The rows' taps (a file's diff or preview, a folder, a link) wait while a drag runs across them.
          .environment(\.inspectorDrawerTapGate, tapGate)
          .environment(\.openURL, OpenURLAction { [tapGate, openURL] url in
            if tapGate.passes() { openURL(url) }
            return .handled
          })
          // A rightward drag over the panel pushes it out too; the panel's own vertical scroll keeps working.
          .simultaneousGesture(pushGesture(minimumDistance: 20, travel: travel))
          // The app's toast at the bottom of the drawer: the session screen shows none while the panel is open.
          .modifier(ToastOverlay(
            navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: state),
            slot: .inspectorSheet))
          // The open drawer takes the keyboard from the covered session (a box only pulled by a swipe does not);
          // Esc closes it. The panel's own field (the files search) passes an empty field's Esc on to the shortcut
          // below.
          .background {
            if sessionId != nil { InspectorDrawerKeys { navigation.closeInspectorSheet() } }
          }
          .dismissOnEscape { navigation.closeInspectorSheet() }
          .allowsHitTesting(sessionId != nil)
          .accessibilityHidden(sessionId == nil)
          .accessibilityAddTraits(sessionId != nil ? .isModal : [])
          .accessibilityAction(.escape) { navigation.closeInspectorSheet() }
          .offset(x: offset)
          .id(shown)
          .transition(reduceMotion ? .opacity : .offset(x: travel))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { trailingSafeArea = $0 }
    .animation(Motion.animation(for: .surface, reduceMotion: reduceMotion), value: sessionId)
    .onChange(of: pushing) { _, now in
      if !now { pushCancelled() }
    }
    // Closed from elsewhere while a finger held the box (Cmd+I, Cmd+B, another session): the box goes on off screen
    // rather than stand half out over a dim that nothing takes down. A drag's own close has let go of the box already.
    .onChange(of: sessionId) { old, now in
      if let old, now == nil, hold?.finger == true { settleOut(old, travel: travel) }
    }
    .background {
      if active {
        PanelSwipeFollow(
          followers: followers, side: .panel, moved: { inward in swipeMoved(inward, travel: travel) },
          ended: { inward in swipeEnded(inward, travel: travel) })
      }
    }
  }

  /// The swipe opens the panel only over a Claude session with nothing else in front of it: no list drawer, no window
  /// or form of the app.
  private func opensFromSwipe(_ state: AppState) -> Bool {
    navigation.inspectorSession(state) != nil && !navigation.drawerOpen && navigation.sheet == nil
      && navigation.popup == nil
  }

  /// What the navigation does not know stands in front of the session: a controller presented in `window` (the model
  /// pill's popover, the usage sheet, a confirmation, by the root or any child) or the session search window. The
  /// window's swipe neither begins nor goes on then, and the open drawer does not take the keyboard back.
  @MainActor
  static func edgeBlocked(window: UIWindow?, search: SessionSearch?) -> Bool {
    search?.windowShown == true || SessionSearchPresentationGate.isBlocked(window)
  }

  private var surface: Animation? { Motion.animation(for: .surface, reduceMotion: reduceMotion) }

  /// How far the box travels off its place to be off screen.
  private var travel: CGFloat {
    CGFloat(InspectorDrawerMotion.travel(width: Double(width), trailingSafeArea: Double(trailingSafeArea)))
  }

  /// The open drawer's session, as the body reads it.
  private var openSession: String? {
    active ? navigation.inspectorSheetSession(store.state) : nil
  }

  // MARK: - The leftward swipe on the session

  /// The finger moved `inward` from where it went down: the box follows it in. Under Reduce Motion nothing moves and
  /// nothing opens until the lift, so a cancel or a finger brought back short of the threshold leaves it closed.
  private func swipeMoved(_ inward: CGFloat, travel: CGFloat) {
    let state = store.state
    guard !reduceMotion, openSession == nil, opensFromSwipe(state), let id = navigation.inspectorSession(state)
    else { return }
    hold = Hold(sessionId: id, offset: InspectorDrawerMotion.pulled(inward: inward, travel: travel), finger: true)
  }

  /// The finger lifted after `inward` (`nil` = the swipe was cancelled): past the threshold the drawer opens and the
  /// box settles in place from where it stands; shorter, it goes back off screen. Under Reduce Motion no box follows:
  /// only a lift past the threshold opens the drawer.
  private func swipeEnded(_ inward: CGFloat?, travel: CGFloat) {
    let state = store.state
    if reduceMotion {
      guard let inward, ListDrawerPull.opensOnRelease(translation: inward), openSession == nil, opensFromSwipe(state)
      else { return }
      return navigation.toggleInspectorSheet(state)
    }
    guard let pulled = hold, pulled.finger else { return }
    let opens = inward.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    if opens, openSession == nil, opensFromSwipe(state), navigation.inspectorSession(state) == pulled.sessionId {
      withAnimation(surface) {
        navigation.toggleInspectorSheet(state)
        hold = nil
      }
    } else {
      settleOut(pulled.sessionId, travel: travel)
    }
  }

  // MARK: - The drag on the open drawer

  private func pushGesture(minimumDistance: CGFloat, travel: CGFloat) -> some Gesture {
    // The window's space: the box moves under the finger, so its own space would shift with every step.
    DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
      .updating($pushing) { _, pushing, _ in pushing = true }
      .onChanged { drag in pushMoved(drag.translation, travel: travel) }
      .onEnded { drag in pushEnded(drag.translation, travel: travel) }
  }

  /// The drag on the open drawer moved: a horizontal one holds the rows' taps and moves the box under the finger (not
  /// under Reduce Motion).
  private func pushMoved(_ translation: CGSize, travel: CGFloat) {
    guard let id = openSession else { return }
    let push = self.push ?? InspectorDrawerPush(first: translation)
    self.push = push
    if push.start != nil { tapGate.hold() }
    guard !reduceMotion, let offset = push.offset(translation, travel: travel) else { return }
    hold = Hold(sessionId: id, offset: offset, finger: true)
  }

  /// The finger lifted: far enough out, the drawer closes and the box goes on off screen from where it stands;
  /// shorter, it goes back in place.
  private func pushEnded(_ translation: CGSize, travel: CGFloat) {
    let push = self.push
    self.push = nil
    tapGate.release()
    guard let push else { return }
    guard let id = openSession else { return letGoAfterClose() }
    if push.closes(translation, reduceMotion: reduceMotion) {
      if reduceMotion { return navigation.closeInspectorSheet() }
      settleOut(id, travel: travel) { navigation.closeInspectorSheet() }
    } else if hold?.finger == true {
      withAnimation(surface) { hold = nil }
    }
  }

  /// The system cancelled the drag on the open drawer (no lift): the box goes back in place. It also runs after every
  /// lift, when the drag is over already.
  private func pushCancelled() {
    let push = self.push
    self.push = nil
    tapGate.release()
    guard push != nil else { return }
    guard openSession != nil else { return letGoAfterClose() }
    guard hold?.finger == true else { return }
    withAnimation(surface) { hold = nil }
  }

  /// The drawer closed from elsewhere during the drag: a box the finger still holds goes on off screen.
  private func letGoAfterClose() {
    guard let held = hold, held.finger else { return }
    settleOut(held.sessionId, travel: travel)
  }

  /// Slides the box of `id` off screen from where it stands, with `change` in the same animation, then lets it go.
  private func settleOut(_ id: String, travel: CGFloat, with change: () -> Void = {}) {
    settles += 1
    let settle = settles
    withAnimation(surface) {
      change()
      hold = Hold(sessionId: id, offset: travel, finger: false)
    } completion: {
      if settles == settle, hold?.finger == false { hold = nil }
    }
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

extension Notification.Name {
  /// An open drawer's key responder left its window (`object`) and gave the keyboard back to whoever had it before
  /// the drawer, if anyone.
  static let rarogDrawerKeysReleased = Notification.Name("pl.useo.rarog.drawerKeysReleased")
}

/// Places the drawer's key responder in the open panel, and in the open list drawer (`ListDrawer`) (zero size, no
/// touches).
struct InspectorDrawerKeys: UIViewRepresentable {
  let close: @MainActor () -> Void
  @Environment(\.firstResponderLookup) private var lookup
  /// The session search window, an overlay over the drawer: the drawer leaves the keyboard to it while it stands.
  @Environment(SessionSearch.self) private var search: SessionSearch?

  func makeUIView(context: Context) -> InspectorDrawerKeyResponder {
    let view = InspectorDrawerKeyResponder()
    view.search = search
    return view
  }

  func updateUIView(_ view: InspectorDrawerKeyResponder, context: Context) {
    view.onEscape = close
    view.search = search
    if let lookup { view.currentResponder = lookup }
  }
}

/// The open drawer's hold on the keyboard (the right panel's drawer and the list's), in the pattern of the session
/// search's receiver (`SessionSearch/SessionSearchKeyResponder.swift`): it becomes the first responder as soon as the
/// drawer is in a window, so the message field of the covered session (its Esc that interrupts the turn, Return that
/// sends, typing), the cards' keys and a covered terminal are out of the responder chain. Esc closes the drawer; Tab,
/// the arrows and Space go on to the keyboard focus over the drawer's rows; other keys without Cmd (Return among them)
/// do nothing; keys with Cmd go on to the app's shortcuts. The responder before the drawer is kept
/// weakly and gets the keyboard back when the drawer leaves the window, on the next turn of the main loop, only if it
/// had it, nobody took the keyboard meanwhile and it is still in a window: the drawer never gives the field a focus it
/// did not have. A sheet opened from the drawer (the diff) keeps this responder as its own previous one and gives the
/// keyboard back to it. While the drawer is open and nobody holds the keyboard, the drawer takes it back: after a
/// field ended its editing (a rename in the list ended with Return) and when the scene becomes active again
/// (the search window closes with the scene and gives the keys to nobody). Not under a presentation in the window, not
/// while the search window stands and not while the scene is inactive. Taking them back keeps the responder from
/// before the drawer. One drawer opened over the other (Cmd+B and Cmd+I) closes it in the same change and takes over
/// the responder the closing one kept, whoever holds the keyboard inside the closing drawer. After the give-back it
/// posts `rarogDrawerKeysReleased` for its window: the screen it uncovered takes the keys for a card that came under it
/// (`SessionViewController+KeysInterrupt`).
final class InspectorDrawerKeyResponder: UIView {
  var onEscape: @MainActor () -> Void = {}
  /// The current first responder — injected in tests (the test process has no `UIApplication`).
  var currentResponder: @MainActor () -> UIResponder? = { FirstResponder.current() }
  /// The session search window: while it stands, the keyboard is its (its field and its receiver pass it between
  /// them), and the drawer does not take it back.
  weak var search: SessionSearch?
  /// Who held the keyboard before the drawer (the message field, a card's screen).
  private(set) weak var previous: UIResponder?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(editingEnded(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
    center.addObserver(
      self, selector: #selector(editingEnded(_:)), name: UITextView.textDidEndEditingNotification, object: nil)
    center.addObserver(self, selector: #selector(sceneActivated(_:)), name: UIScene.didActivateNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var canBecomeFirstResponder: Bool { window != nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard window != nil else { return }
    // Out of the layout pass that placed the view.
    DispatchQueue.main.async { [weak self] in self?.take(entering: true) }
  }

  /// Takes the keyboard and remembers who had it. `entering`: the drawer has just come into the window; a search window
  /// closed by the command that opened it hands over the responder it held the keyboard for
  /// (`SessionSearch.takeHandedOverFocus`), which stands for whoever had the keyboard before the drawer. `false` =
  /// UIKit refused (no window).
  @discardableResult
  func take(entering: Bool = false) -> Bool {
    let handed = entering ? search?.takeHandedOverFocus() as? UIResponder : nil
    guard window != nil else { return false }
    if isFirstResponder { return true }
    let before = currentResponder() ?? handed
    guard let window, becomeFirstResponder() else { return false }
    if let other = Self.drawers(in: window).first(where: { $0 !== self }) {
      // The other drawer, closing in the same change (one drawer at a time), hands over the responder it kept, whoever
      // holds the keyboard inside it (its responder or its own field): both leave the window with it.
      previous = other.previous ?? previous
    } else if let before, before !== self {
      // Taken back from nobody, the responder from before the drawer stays.
      previous = before
    }
    return true
  }

  /// A field ended its editing; one in another window (another scene) is not this drawer's.
  @objc nonisolated private func editingEnded(_ note: Notification) {
    let field = note.object as? UIView
    MainActor.assumeIsolated {
      if let other = field?.window, other !== self.window { return }
      self.reclaim()
    }
  }

  /// A scene became active; another scene than the drawer's changes nothing here.
  @objc nonisolated private func sceneActivated(_ note: Notification) {
    let scene = note.object as? UIScene
    MainActor.assumeIsolated {
      if let scene, let own = self.window?.windowScene, scene !== own { return }
      self.reclaim()
    }
  }

  /// A window over the drawer (the terminal window) went, and the holder it would give the keyboard back to takes none
  /// (a rename field that ended when the window took its keys): the open drawers in `window` take the keyboard back,
  /// on the conditions of ``reclaim()``.
  static func reclaim(in window: UIWindow) {
    drawers(in: window).forEach { $0.reclaim() }
  }

  /// The drawers' key responders standing in `window`.
  private static func drawers(in window: UIWindow) -> [InspectorDrawerKeyResponder] {
    var views: [UIView] = [window], found: [InspectorDrawerKeyResponder] = []
    while let view = views.popLast() {
      if let drawer = view as? InspectorDrawerKeyResponder { found.append(drawer) } else { views += view.subviews }
    }
    return found
  }

  /// Takes the keyboard back on the next turn of the main loop, read only then: the field that ended may still be
  /// leaving the list, and whoever takes the keyboard next (another field, the search window) keeps it. Not while a
  /// controller is presented in the window or the search window stands (`InspectorDrawer.edgeBlocked`): the search
  /// field that let go of the caret hands the focus to the window's own receiver on that same turn.
  private func reclaim() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.window, !self.isFirstResponder, self.currentResponder() == nil,
        !InspectorDrawer.edgeBlocked(window: window, search: self.search),
        (window.windowScene?.activationState ?? .foregroundActive) == .foregroundActive
      else { return }
      self.take()
    }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    guard newWindow == nil else { return }
    let previous = self.previous
    self.previous = nil
    let window = self.window
    if isFirstResponder { _ = resignFirstResponder() }
    let currentResponder = currentResponder
    DispatchQueue.main.async {
      if let previous, let next = window.flatMap(Self.drawers(in:))?.first {
        // The other drawer opened as this one left, before it took the keyboard: it keeps the responder from before.
        if next.previous == nil { next.previous = previous }
      } else if let previous, currentResponder() == nil, FirstResponder.standsInWindow(previous) {
        // A view or a controller (a card's screen) that left the window meanwhile gets nothing.
        previous.becomeFirstResponder()
      }
      // After the give-back, so the screen the drawer uncovered settles its keys with the drawer gone: a card that came
      // under the drawer takes them (`SessionViewController.claimKeyboardForCards`).
      NotificationCenter.default.post(name: .rarogDrawerKeysReleased, object: window)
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

  // Keys without Cmd stop here: nothing of the covered session (Return, letters, digits) takes them. Esc goes on,
  // because UIKit matches the key commands while the press goes up the chain through `super`, and so do the focus
  // keys, which the drawer's own chain leaves to the keyboard focus over its rows.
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
        || focusKeys.contains(key.keyCode)
    }
  }

  /// Tab and the arrows move the keyboard focus, Space activates the focused row. Return is not one: a blind Return
  /// could send under the drawer.
  private static let focusKeys: Set<UIKeyboardHIDUsage> = [
    .keyboardTab, .keyboardUpArrow, .keyboardDownArrow, .keyboardLeftArrow, .keyboardRightArrow, .keyboardSpacebar,
  ]
}
#endif
