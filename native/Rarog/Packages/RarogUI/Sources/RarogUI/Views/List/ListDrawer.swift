#if os(iOS)
import SwiftUI

// The session list as a drawer over the split view (`ListPlacement.drawer`, an unfolded foldable in portrait). Owner:
// app shell.

/// The list where it is a drawer, drawn over the split view, which then stands at the screen alone:
/// - no screen open: the list fills the window alone;
/// - a screen open, the drawer closed: the list waits off the leading edge, hidden and out of reach, so it keeps its
///   scroll position and the rows it built. It stays opaque there, so a close slides the whole box out instead of
///   fading it on the way. It is out of the accessibility tree (`DrawerStackAccessibility`): VoiceOver does not reach
///   its rows and a query of the screen does not walk them;
/// - the drawer open: the list in its box at `width` from the leading edge, over a dimmed session. A tap or a leftward
///   drag on the session or on the drawer outside its rows takes the drawer out under the finger and closes it on a
///   lift past ``ListDrawerPull/opens`` (`ListDrawerPush`), as do Esc and VoiceOver's escape gesture; the list is
///   modal for VoiceOver. A drag that starts on the rows stays theirs (their swipe actions, the scroll), and so does
///   one that starts on a view that scrolls sideways that way (the filter row at the largest text sizes). The open
///   drawer holds the keyboard: the covered session's message field and cards and a covered terminal get no keys, the
///   drawer's own fields (a rename, the search window) type as usual, Tab, the arrows and Space reach the keyboard
///   focus over the rows (Return never does), and whoever held the keys before gets them back when the drawer closes.
/// The list keeps one identity through all three, so the drawer slides instead of building a new list.
///
/// A rightward swipe on the screen (the window's swipe, `PanelSwipeHost`) pulls the closed drawer out under the finger,
/// the dim deepening with it; lifted after ``ListDrawerPull/opens`` it opens, shorter it springs back. Under Reduce
/// Motion the drawer does not follow the finger: nothing opens while the finger moves, and the lift past that length
/// opens it; a cancelled swipe or a lift short of it leaves it closed. The swipe rests while
/// the right panel's drawer, a sheet, a popup, a presented controller or the session search window stands over the
/// session.
struct ListDrawer<Content: View>: View {
  let navigation: RarogNavigation
  /// The open drawer's width (`ListDrawerMetrics`).
  let width: CGFloat
  /// The window's swipe, which this drawer follows.
  let followers: PanelSwipeFollowers
  @ViewBuilder let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// How far the closed drawer stands out under a finger swiping rightward; `nil` = no swipe.
  @State private var pull: CGFloat?
  /// How far the open drawer stands out of its place under a finger dragging it leftward; `nil` = in place.
  @State private var push: CGFloat?
  /// The direction of the drag on the open drawer under way, and whether it started on the rows.
  @State private var drag: ListDrawerPush?
  /// A drag on the open drawer is under way; it goes back to `false` also when the system cancels the drag.
  @GestureState private var dragging = false
  /// The drawer's controls (the header block's filter segments and Inbox button, the bar's magnifier, voice button,
  /// New Session and Settings, the jump pills) wait while a drag on the drawer runs across them.
  @State private var tapGate = InspectorDrawerTapGate()
  /// The drawer's window, where a drag's start is looked up among the list's rows.
  @State private var rows = ListDrawerRows()
  /// The farthest the open drawer stood out under the last drag; a UI test reads it (Debug only).
  @State private var farthest: CGFloat = 0

  /// The dim over the session beside the open drawer.
  static var dim: Double { 0.25 }
  var body: some View {
    let full = navigation.detail == nil
    let open = navigation.listDrawerCoversScreen
    let shown = full || open
    let pulled = open || full ? nil : pull
    let pushed = open && !reduceMotion ? push : nil
    ZStack(alignment: .topLeading) {
      // Always in the tree: clear while the drawer is closed and not pulled, taking touches only while it is open. A
      // view that leaves with a transition keeps its last hit testing and tap until the transition ends, some 0.45 s
      // after the close, so a tap on the uncovered screen in that time would close the closed drawer again.
      Color.black
        .opacity(
          open
            ? Self.dim * InspectorDrawerMotion.shade(offset: pushed ?? 0, travel: travel)
            : Self.dim * Double((pulled ?? 0) / max(width, 1)))
        .contentShape(Rectangle())
        .onTapGesture { navigation.closeDrawerFromOutside() }
        // Before the tap: a tap takes a touch that moved some 30 pt, so a short drag the drawer followed would close
        // it on the lift instead of letting it go back.
        .highPriorityGesture(pushGesture(minimumDistance: 12, onDrawer: false))
        // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
        // a tap or swipe in the window's side or top insets reached the session under the dim.
        .ignoresSafeArea()
        .allowsHitTesting(open)
        .accessibilityHidden(true)
      NavigationStack {
        content.background { DrawerStackAccessibility(outOfTree: !shown) }
      }
        // The drawer's controls wait during the drag below.
        .environment(\.listDrawerTapGate, tapGate)
        // A leftward drag on the open drawer outside its rows takes it out too; the list's scroll and the rows' own
        // swipe actions keep working. Only while it is open: the list filling the window keeps its gestures alone.
        .simultaneousGesture(pushGesture(minimumDistance: 20, onDrawer: true), including: open ? .all : .subviews)
        // The open drawer takes the keyboard from the screen it covers (`InspectorDrawerKeyResponder`, as the right
        // panel's drawer does); Esc closes it. Only while open: the closed list and the list filling the window stay
        // in the window, so a responder there would hold the keys of a screen in sight.
        .background {
          if open { InspectorDrawerKeys { navigation.closeDrawerFromOutside() } }
        }
        .frame(width: full ? nil : width)
        .frame(maxWidth: full ? .infinity : nil, maxHeight: .infinity, alignment: .leading)
        .offset(x: offset(shown: shown, pulled: pulled) - (pushed ?? 0))
        .opacity(ListDrawerMetrics.opacity(shown: shown, pulled: pulled != nil, reduceMotion: reduceMotion))
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(shown ? .isModal : [])
        .accessibilityAction(.escape) { navigation.closeDrawerFromOutside() }
        .accessibilityIdentifier("list.drawer")
        .modifier(ListDrawerPushProbe(farthest: farthest))
    }
    // The whole overlay, from the leading edge: a layer as wide as the drawer would be centred by the overlay, and the
    // closed drawer would stand out into the session.
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .animation(Motion.animation(for: .surface, reduceMotion: reduceMotion), value: open)
    .onChange(of: dragging) { _, now in
      if !now { pushCancelled() }
    }
    .background { ListDrawerWindowReader(rows: rows) }
    .background {
      PanelSwipeFollow(
        followers: followers, side: .list, moved: { travel in swipeMoved(travel) },
        ended: { travel in swipeEnded(travel) })
    }
  }

  /// Where the list stands across: in place when shown, off the leading edge with its shadow when closed (in place under
  /// Reduce Motion, where it fades), and as far out as the finger pulled it during a swipe.
  private func offset(shown: Bool, pulled: CGFloat?) -> CGFloat {
    if shown || reduceMotion { return 0 }
    guard let pulled else { return ListDrawerMetrics.hiddenOffset(width: width) }
    // A pull counts from the window's edge by the finger's travel.
    return -(width + ControlMetrics.Box.screenInset) + pulled
  }

  /// How far the open drawer travels to be off screen: as far as the closed drawer waits.
  private var travel: CGFloat { -ListDrawerMetrics.hiddenOffset(width: width) }

  private var surface: Animation? { Motion.animation(for: .surface, reduceMotion: reduceMotion) }

  /// The swipe opens the drawer only over an open screen with the drawer closed and nothing in front of the session: no
  /// right panel drawer, no window or form of the app.
  private var opensFromSwipe: Bool {
    navigation.detail != nil && !navigation.drawerOpen && navigation.inspector.sheet == nil
      && navigation.sheet == nil && navigation.popup == nil
  }

  /// The finger moved `travel` into the window: the drawer follows it out. Under Reduce Motion nothing moves and
  /// nothing opens until the lift, so a cancel or a finger brought back short of the threshold leaves it closed.
  private func swipeMoved(_ travel: CGFloat) {
    guard opensFromSwipe, !reduceMotion else { return }
    pull = ListDrawerPull.reveal(translation: travel, width: width)
  }

  private func swipeEnded(_ travel: CGFloat?) {
    let opens = travel.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    withAnimation(surface) {
      if opens, opensFromSwipe { navigation.setDrawerOpen(true, cause: .swipe) }
      pull = nil
    }
  }

  // MARK: - The drag on the open drawer

  /// `onDrawer`: on the drawer, where a start on the rows is theirs; on the dim every start is the drawer's.
  private func pushGesture(minimumDistance: CGFloat, onDrawer: Bool) -> some Gesture {
    // The window's space: the drawer moves under the finger, so its own space would shift with every step.
    DragGesture(minimumDistance: minimumDistance, coordinateSpace: .global)
      .updating($dragging) { _, dragging, _ in dragging = true }
      .onChanged { value in pushMoved(value, onDrawer: onDrawer) }
      .onEnded { value in pushEnded(value.translation) }
  }

  /// The drag on the open drawer moved: a horizontal one off the rows and off a view that scrolls sideways holds the
  /// drawer's taps (the header block, the bar's buttons, the jump pills) and takes the drawer out under the finger
  /// (not under Reduce Motion).
  private func pushMoved(_ value: DragGesture.Value, onDrawer: Bool) {
    guard navigation.listDrawerCoversScreen else { return }
    let drag = self.drag ?? ListDrawerPush(
      first: value.translation,
      onRows: onDrawer && rows.keep(value.startLocation, first: value.translation))
    #if DEBUG
    if self.drag == nil { farthest = 0 }
    #endif
    self.drag = drag
    guard drag.moves else { return }
    tapGate.hold()
    guard !reduceMotion, let offset = drag.offset(value.translation, travel: travel) else { return }
    push = offset
    #if DEBUG
    farthest = max(farthest, offset)
    #endif
  }

  /// The finger lifted: far enough out, the drawer closes and slides on off screen from where it stands; shorter, it
  /// goes back in place.
  private func pushEnded(_ translation: CGSize) {
    let drag = self.drag
    self.drag = nil
    tapGate.release()
    let closes = drag?.closes(translation, reduceMotion: reduceMotion) ?? false
    withAnimation(surface) {
      if closes, navigation.listDrawerCoversScreen { navigation.closeDrawerFromOutside() }
      push = nil
    }
  }

  /// The system cancelled the drag on the open drawer (no lift): the drawer goes back in place. It also runs after
  /// every lift, when the drag is over already.
  private func pushCancelled() {
    let drag = self.drag
    self.drag = nil
    tapGate.release()
    guard drag != nil else { return }
    withAnimation(surface) { push = nil }
  }
}

/// The list's rows as a drag on the open drawer finds them: the window the drawer stands in, asked where the drag
/// started. A row is a cell of the list's collection view; the header block, the filter row and the footer stand
/// outside the cells. Not observed: the window redraws nothing.
@MainActor
final class ListDrawerRows {
  weak var window: UIWindow?

  /// Whether a drag that starts at `point` (window points) with the first step `first` keeps to what it started on:
  /// one of the list's rows, or a view that owns horizontal motion in that step's direction as the window's swipe
  /// reads it (`PanelSwipe.startsAtMotionOwner`), such as the filter row while its segments run past it and it
  /// scrolls sideways.
  func keep(_ point: CGPoint, first: CGSize) -> Bool {
    guard let hit = window?.hitTest(point, with: nil) else { return false }
    if sequence(first: hit, next: \.superview).contains(where: { $0 is UICollectionViewCell }) { return true }
    let step = PanelSwipe.firstStep(dx: Double(first.width), dy: Double(first.height))
    return PanelSwipe.startsAtMotionOwner(PanelSwipe.claims(from: hit, at: point), step: step)
  }
}

/// Gives ``ListDrawerRows`` the drawer's window (zero size, no touches).
private struct ListDrawerWindowReader: UIViewRepresentable {
  let rows: ListDrawerRows

  func makeUIView(context: Context) -> ListDrawerWindowView {
    ListDrawerWindowView()
  }

  func updateUIView(_ view: ListDrawerWindowView, context: Context) {
    view.rows = rows
    rows.window = view.window
  }
}

final class ListDrawerWindowView: UIView {
  weak var rows: ListDrawerRows?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    rows?.window = window
  }
}

extension EnvironmentValues {
  /// The open drawer's gate on the taps of the list's filter segments, Inbox button, bar buttons and jump pills
  /// (`InspectorDrawerTapGate`); `nil` outside the drawer. It holds only while a drag moves the open drawer, so the
  /// list filling the window passes every tap.
  @Entry var listDrawerTapGate: InspectorDrawerTapGate? = nil
}

/// UI tests only, a Debug build with `RAROG_UI_TEST_DRAWER_PUSH=1`: the drawer's accessibility value says how far, in
/// whole points, the last drag took the open drawer out while the finger was down. A test cannot read a frame while
/// its finger holds a drag.
private struct ListDrawerPushProbe: ViewModifier {
  let farthest: CGFloat

  #if DEBUG
  private static let enabled = ProcessInfo.processInfo.environment["RAROG_UI_TEST_DRAWER_PUSH"] == "1"
  #endif

  @ViewBuilder func body(content: Content) -> some View {
    #if DEBUG
    if Self.enabled {
      content.accessibilityValue("\(Int(farthest.rounded()))")
    } else {
      content
    }
    #else
    content
    #endif
  }
}

/// Takes the drawer's navigation stack, the list and its bar, out of the accessibility tree while `outOfTree`.
/// SwiftUI puts the stack's view in the tree itself and reaches the list's own host through it, so neither
/// `accessibilityHidden` on the stack nor `isHidden` or `accessibilityElementsHidden` on that view takes the list out;
/// an empty `accessibilityElements` on the view ends the walk there. It stands inside the stack's content, whose
/// responders lead to the navigation controller.
private struct DrawerStackAccessibility: UIViewRepresentable {
  let outOfTree: Bool

  func makeUIView(context: Context) -> DrawerStackAccessibilityView {
    DrawerStackAccessibilityView()
  }

  func updateUIView(_ view: DrawerStackAccessibilityView, context: Context) {
    view.outOfTree = outOfTree
    view.apply()
  }
}

final class DrawerStackAccessibilityView: UIView {
  var outOfTree = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    apply()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    apply()
  }

  func apply() {
    guard window != nil,
      let stack = sequence(first: self as UIResponder, next: \.next).lazy
        .compactMap({ $0 as? UINavigationController }).first?.view
    else { return }
    if outOfTree {
      if stack.accessibilityElements?.isEmpty != true { stack.accessibilityElements = [] }
    } else if stack.accessibilityElements != nil {
      stack.accessibilityElements = nil
    }
  }
}
#endif
