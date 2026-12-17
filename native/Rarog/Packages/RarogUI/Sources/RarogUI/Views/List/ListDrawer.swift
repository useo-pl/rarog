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
  /// The drawer's helper objects, made once per identity of the drawer (`ListDrawerParts`).
  @StateObject private var parts = ListDrawerParts()
  /// The farthest the open drawer stood out under the last drag; a UI test reads it (Debug only).
  @State private var farthest: CGFloat = 0
  /// Where the drawer stands from a lift until its open state flips: already at rest, while the slide carries it
  /// there on screen; `nil` = where the open state puts it.
  @State private var rest: Rest?
  /// The last slide, which the dim's update starts.
  @State private var slide: DrawerSlide.Slide?

  /// The drawer's rest after a lift.
  enum Rest {
    case open
    case closed
  }

  /// The dim over the session beside the open drawer.
  static var dim: Double { 0.25 }
  /// The drawer's controls (the header block's filter segments and Inbox button, the bar's magnifier, voice button,
  /// New Session and Settings, the jump pills) wait while a drag on the drawer runs across them.
  private var tapGate: InspectorDrawerTapGate { parts.tapGate }
  /// The drawer's window, where a drag's start is looked up among the list's rows.
  private var rows: ListDrawerRows { parts.rows }
  /// The slide to rest after a lift, outside the main thread (`DrawerSlide`).
  private var motion: DrawerSlide { parts.motion }
  var body: some View {
    let full = navigation.detail == nil
    // The open state as the drawer draws it. The cover the covered screen reads from a lift that opens the drawer
    // (`listDrawerCoversScreen`) is not observed, so no render reads it.
    let open = navigation.drawerOpen && !full
    let shown = full || open
    // Who takes touches from a lift on: the drawer and the dim from the lift that opens the drawer, the uncovered
    // screen from the one that closes it, before the open state flips.
    let covering = rest.map { $0 == .open } ?? open
    let pulled = open || full ? nil : pull
    let pushed = open && !reduceMotion ? push : nil
    let drawn = ListDrawerDrawn(
      open: open, full: full, held: pulled != nil || pushed != nil,
      offset: rest.map(offset(at:)) ?? offset(shown: shown, pulled: pulled) - (pushed ?? 0),
      dim: rest.map(dim(at:)) ?? dim(open: open, pulled: pulled, pushed: pushed))
    ZStack(alignment: .topLeading) {
      DrawerDim(opacity: drawn.dim, slide: slide, motion: motion)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      // Always in the tree: clear while the drawer is closed and not pulled, taking touches only while it covers. A
      // view that leaves with a transition keeps its last hit testing and tap until the transition ends, some 0.45 s
      // after the close, so a tap on the uncovered screen in that time would close the closed drawer again.
      Color.clear
        .contentShape(Rectangle())
        .onTapGesture { navigation.closeDrawerFromOutside() }
        // Before the tap: a tap takes a touch that moved some 30 pt, so a short drag the drawer followed would close
        // it on the lift instead of letting it go back.
        .highPriorityGesture(pushGesture(minimumDistance: 12, onDrawer: false))
        // Last, so the gestures extend with the dim: a content shape taken after it covered only the safe area, and
        // a tap or swipe in the window's side or top insets reached the session under the dim.
        .ignoresSafeArea()
        .allowsHitTesting(covering)
        .accessibilityHidden(true)
      NavigationStack {
        content.background { DrawerStackAccessibility(outOfTree: !shown, motion: motion) }
      }
        // The drawer's controls wait during the drag below.
        .environment(\.listDrawerTapGate, tapGate)
        // A leftward drag on the open drawer outside its rows takes it out too; the list's scroll and the rows' own
        // swipe actions keep working. Only while it is open: the list filling the window keeps its gestures alone.
        .simultaneousGesture(pushGesture(minimumDistance: 20, onDrawer: true), including: open ? .all : .subviews)
        // The open drawer takes the keyboard from the screen it covers (`InspectorDrawerKeyResponder`, as the right
        // panel's drawer does); Esc closes it. Only while open: the closed list and the list filling the window stay
        // in the window, so a responder there would hold the keys of a screen in sight. It leaves with the drawer's
        // motion, not at the flip: handing the keys back is main-thread work that would otherwise fall in the
        // closing flip's update and hold back the slide's first frame.
        .background {
          if open {
            InspectorDrawerKeys { navigation.closeDrawerFromOutside() }
              .transition(AnyTransition.opacity.animation(surface))
          }
        }
        .frame(width: full ? nil : width)
        .frame(maxWidth: full ? .infinity : nil, maxHeight: .infinity, alignment: .leading)
        .offset(x: drawn.offset)
        .opacity(ListDrawerMetrics.opacity(shown: shown, pulled: pulled != nil, reduceMotion: reduceMotion))
        .allowsHitTesting(full || covering)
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
    // A flip of the open state over a screen moves the drawer by a slide outside the main thread (`slideFlip`), so
    // SwiftUI animates nothing of it; under Reduce Motion the drawer fades by SwiftUI, and the list filling the window
    // as the screen goes widens by SwiftUI too.
    .animation(full || reduceMotion ? surface : nil, value: open)
    .onChange(of: drawn) { old, new in slideFlip(from: old, to: new) }
    .onChange(of: dragging) { _, now in
      if !now { pushCancelled() }
    }
    // The drawer gone (the list no longer a drawer, another screen in the window): a lift's opening ends first, so the
    // flip still waiting for its frames, run at once, leaves the drawer closed, and a close the lift asked for lands.
    .onDisappear {
      navigation.endListDrawerOpening()
      motion.finish()
    }
    .background { ListDrawerWindowReader(rows: rows) }
    .background {
      PanelSwipeFollow(
        followers: followers, side: .list, moved: { travel in swipeMoved(travel) },
        ended: { travel in swipeEnded(travel) }, began: { _ in swipeBegan() })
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

  /// Where the drawer stands across at its rest after a lift.
  private func offset(at rest: Rest) -> CGFloat {
    rest == .open ? 0 : ListDrawerMetrics.hiddenOffset(width: width)
  }

  /// The dim's opacity at the drawer's rest after a lift.
  private func dim(at rest: Rest) -> Double {
    rest == .open ? Self.dim : 0
  }

  /// The dim's opacity: deepening with the pull, full beside the open drawer and lifting as a drag takes it out. A
  /// gesture that took the drawer from a slide carries how far the dim on screen stood from its own then
  /// (`ListDrawerParts.dimTaken`), so the dim goes on from there instead of jumping.
  private func dim(open: Bool, pulled: CGFloat?, pushed: CGFloat?) -> Double {
    let own = ownDim(open: open, pulled: pulled, pushed: pushed)
    guard pulled != nil || pushed != nil else { return own }
    return min(max(own + parts.dimTaken, 0), Self.dim)
  }

  /// The dim's opacity by the gesture alone.
  private func ownDim(open: Bool, pulled: CGFloat?, pushed: CGFloat?) -> Double {
    open
      ? Self.dim * InspectorDrawerMotion.shade(offset: pushed ?? 0, travel: travel)
      : Self.dim * Double((pulled ?? 0) / max(width, 1))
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

  /// The window's swipe took the closed drawer, maybe while a slide still carries it off: the pull goes on from where
  /// the drawer stands on screen (`DrawerSlide.takeOver()`), not from the window's edge, and the dim from how dark it
  /// is there (the closed drawer's own dim is none).
  private func swipeBegan() {
    guard !reduceMotion else { return }
    let left = motion.takeOver()
    let stands = offset(shown: false, pulled: nil) + left.box
    parts.taken = max(0, stands - offset(shown: false, pulled: 0))
    parts.dimTaken = left.dim - ownDim(open: false, pulled: parts.taken, pushed: nil)
  }

  /// The finger moved `travel` into the window: the drawer follows it out. Under Reduce Motion nothing moves and
  /// nothing opens until the lift, so a cancel or a finger brought back short of the threshold leaves it closed.
  private func swipeMoved(_ travel: CGFloat) {
    guard opensFromSwipe, !reduceMotion else { return }
    pull = ListDrawerPull.reveal(translation: travel + parts.taken, width: width)
  }

  /// The finger lifted: after the threshold the drawer opens, shorter it springs back. The finger's own travel decides,
  /// also for a pull that took the drawer from a slide.
  private func swipeEnded(_ travel: CGFloat?) {
    parts.taken = 0
    defer { parts.dimTaken = 0 }
    let opens = travel.map(ListDrawerPull.opensOnRelease(translation:)) ?? false
    if opens, opensFromSwipe, !reduceMotion, let pull {
      settle(.open, from: offset(shown: false, pulled: pull), dim: dim(open: false, pulled: pull, pushed: nil))
      return
    }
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
    let fresh = self.drag == nil
    let drag = self.drag ?? ListDrawerPush(
      first: value.translation,
      onRows: onDrawer && rows.keep(value.startLocation, first: value.translation))
    #if DEBUG
    if fresh { farthest = 0 }
    #endif
    self.drag = drag
    guard drag.moves else { return }
    if fresh { pushBegan() }
    tapGate.hold()
    // From where the drawer stood when the drag took it over.
    let translation = CGSize(width: value.translation.width - parts.taken, height: value.translation.height)
    guard !reduceMotion, let offset = drag.offset(translation, travel: travel) else { return }
    push = offset
    #if DEBUG
    farthest = max(farthest, offset)
    #endif
  }

  /// A drag took the open drawer, maybe while a slide still carries it in (and a flip still waiting runs first): the
  /// drag goes on from where the drawer stands on screen (`DrawerSlide.takeOver()`), not from its place, and the dim
  /// from how dark it is there (the open drawer's own dim is full).
  private func pushBegan() {
    guard !reduceMotion else { return }
    let left = motion.takeOver()
    parts.taken = max(0, -left.box)
    parts.dimTaken = Self.dim + left.dim - ownDim(open: true, pulled: nil, pushed: parts.taken)
  }

  /// The finger lifted: far enough out, the drawer closes and slides on off screen from where it stands; shorter, it
  /// goes back in place. The finger's own travel decides, also for a drag that took the drawer from a slide.
  private func pushEnded(_ translation: CGSize) {
    parts.taken = 0
    defer { parts.dimTaken = 0 }
    let drag = self.drag
    self.drag = nil
    tapGate.release()
    let closes = drag?.closes(translation, reduceMotion: reduceMotion) ?? false
    if closes, navigation.listDrawerCoversScreen, !reduceMotion {
      let pushed = push ?? 0
      settle(.closed, from: -pushed, dim: dim(open: true, pulled: nil, pushed: pushed))
      return
    }
    withAnimation(surface) {
      if closes, navigation.listDrawerCoversScreen { navigation.closeDrawerFromOutside() }
      push = nil
    }
  }

  /// The finger lifted far enough: the drawer's place and the dim jump to `target` at once, and `DrawerSlide`
  /// slides them there on screen from `from` (across) and `dim`, outside the main thread. The open state flips two
  /// frames later, so the main thread's work for it no longer holds the slide. Meanwhile the screen under a drawer on
  /// its way open reads the cover (`RarogNavigation.noteListDrawerOpening()`); Esc, a tap, the toggle or a new screen
  /// in those frames end that opening, and the drawer then stays closed. The flip's frames always end with the place
  /// the open state gives.
  private func settle(_ target: Rest, from: CGFloat, dim: Double) {
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      slide = motion.slide(box: from - offset(at: target), dim: dim - self.dim(at: target))
      rest = target
      pull = nil
      push = nil
    }
    motion.after {
      withAnimation(surface) {
        switch target {
        case .open:
          if navigation.listDrawerOpens, opensFromSwipe { navigation.setDrawerOpen(true, cause: .swipe) }
        case .closed:
          if navigation.drawerOpen { navigation.closeDrawerFromOutside() }
        }
        navigation.endListDrawerOpening()
        rest = nil
      }
    }
    // After the wait starts: a wait still under way runs its flip first, and that flip ends any opening.
    if target == .open { navigation.noteListDrawerOpening() }
  }

  /// The open state flipped over a screen with no lift waiting for it: the toggle, Cmd+B, the menu command, a tap or
  /// Esc beside the open drawer, VoiceOver's escape, a screen picked or opened. The drawer's place and the dim already
  /// stand at their rest in this update, and `DrawerSlide` carries them there on screen from where they stood, outside
  /// the main thread: the work the flip starts there holds the drawer at its old place before the first frame of the
  /// slide instead of in mid-travel. The flip a lift asked for lands where its slide already put the drawer, so it moves
  /// nothing; a flip while a slide still runs adds to it, so the drawer goes on from where it stands on screen.
  private func slideFlip(from old: ListDrawerDrawn, to new: ListDrawerDrawn) {
    // The list coming to fill the window (the last screen gone) stops a slide still under way: it would stand the
    // whole list off its place.
    if new.full, !old.full { motion.stop() }
    guard let flip = old.slide(to: new, reduceMotion: reduceMotion) else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { slide = motion.slide(box: flip.box, dim: flip.dim) }
  }

  /// The system cancelled the drag on the open drawer (no lift): the drawer goes back in place. It also runs after
  /// every lift, when the drag is over already.
  private func pushCancelled() {
    parts.taken = 0
    parts.dimTaken = 0
    let drag = self.drag
    self.drag = nil
    tapGate.release()
    guard drag != nil else { return }
    withAnimation(surface) { push = nil }
  }
}

/// The list drawer's helper objects, made once per identity of the drawer. A `@State` default of a class runs at every
/// init of the view, and the fresh object makes each redraw of the parent count as a change of the drawer; a
/// `@StateObject` runs its initial value only for a new identity (as `SessionListParts`). Nothing here is published.
@MainActor
final class ListDrawerParts: ObservableObject {
  let tapGate = InspectorDrawerTapGate()
  let rows = ListDrawerRows()
  let motion = DrawerSlide()
  /// How far out from where its gesture alone would put it the drawer stood when the gesture took it from a slide
  /// (`DrawerSlide.takeOver()`): a pull starts that far into the window, a drag on the open drawer that far out.
  var taken: CGFloat = 0
  /// How far the dim on screen stood from the gesture's own opacity when the gesture took the drawer from a slide; the
  /// gesture adds it to its dim until the lift.
  var dimTaken: Double = 0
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
/// responders lead to the navigation controller. It also hands that view to the drawer's slide (`DrawerSlide`).
private struct DrawerStackAccessibility: UIViewRepresentable {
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

final class DrawerStackAccessibilityView: UIView {
  var outOfTree = false
  weak var motion: DrawerSlide?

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
    motion?.box = stack
    if outOfTree {
      if stack.accessibilityElements?.isEmpty != true { stack.accessibilityElements = [] }
    } else if stack.accessibilityElements != nil {
      stack.accessibilityElements = nil
    }
  }
}
#endif
