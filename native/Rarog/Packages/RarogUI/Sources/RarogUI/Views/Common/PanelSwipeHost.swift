#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The swipe that starts anywhere on the session screen and brings in or takes away a side panel (`PanelSwipe`): one pan
// recognizer on the window, and the drawers or the iPad panel's box that follow it. Owner: app shell.

/// The pan on the window. A subclass, not a plain `UIPanGestureRecognizer`: the terminal's surface refuses every pan of
/// exactly that class but its own scroll (`SwiftTermSurface.gestureRecognizerShouldBegin`), and the swipe runs over the
/// terminal too. It keeps where its touch went down, so the first step's axis is read from there: its own translation
/// starts only after its hysteresis, some 10 pt later.
final class PanelSwipePan: UIPanGestureRecognizer {
  /// Where the touch went down, in the window; `nil` = no touch.
  private(set) var start: CGPoint?
  /// The touch, whose recognizers tell whether a gesture under the finger already moves.
  private(set) weak var touch: UITouch?

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    if start == nil, let first = touches.first {
      touch = first
      start = first.location(in: view)
    }
    super.touchesBegan(touches, with: event)
  }

  override func reset() {
    super.reset()
    start = nil
    touch = nil
  }
}

/// The drawers' side of the swipe: each drawer, and the iPad panel's column, lends the moves of the swipe that moves
/// it: the action the swipe took at its start, the finger's travel along the swipe while it moves and when it lifts
/// (`nil` = the swipe was cancelled). Where the list is a column there is no list drawer to lend them, and the swipe
/// shows the column on the lift itself.
@MainActor
final class PanelSwipeFollowers {
  struct Follower {
    let began: @MainActor (PanelSwipe.Action) -> Void
    let moved: @MainActor (CGFloat) -> Void
    let ended: @MainActor (CGFloat?) -> Void
  }

  enum Side {
    case list
    case panel
  }

  fileprivate var slots: [Side: (owner: ObjectIdentifier, follower: Follower)] = [:]

  func follower(_ side: Side) -> Follower? {
    slots[side]?.follower
  }
}

/// Lends one drawer's moves to the window's swipe (`PanelSwipeFollowers`): a view of no size that keeps the closures
/// fresh with every update and lets go when the drawer leaves.
struct PanelSwipeFollow: UIViewRepresentable {
  let followers: PanelSwipeFollowers
  let side: PanelSwipeFollowers.Side
  let moved: @MainActor (CGFloat) -> Void
  let ended: @MainActor (CGFloat?) -> Void
  /// The swipe's action, before its first move; the drawers read their own state instead.
  var began: @MainActor (PanelSwipe.Action) -> Void = { _ in }

  func makeUIView(context: Context) -> PanelSwipeFollowView {
    PanelSwipeFollowView()
  }

  func updateUIView(_ view: PanelSwipeFollowView, context: Context) {
    view.followers = followers
    view.side = side
    followers.slots[side] = (ObjectIdentifier(view), .init(began: began, moved: moved, ended: ended))
  }

  static func dismantleUIView(_ view: PanelSwipeFollowView, coordinator: ()) {
    guard let followers = view.followers, let side = view.side,
      followers.slots[side]?.owner == ObjectIdentifier(view)
    else { return }
    followers.slots[side] = nil
  }
}

final class PanelSwipeFollowView: UIView {
  weak var followers: PanelSwipeFollowers?
  var side: PanelSwipeFollowers.Side?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Puts the window's swipe in place. `PanelSwipe` decides from the state at the swipe's start: the list's and the
/// panel's drawers and the iPad panel's box follow the finger, and the list's column shows on a lift past
/// ``ListDrawerPull/opens``. A start on the iPad panel's column is the panel's, and one on its width handle, which
/// reaches out over the session, keeps resizing it.
/// Something on top of the session (a sheet, a popup, a presented controller, the session search window) refuses
/// the swipe; one that comes up during it, a new route or a new window size cancel it, and the state stays as it was
/// before the swipe.
struct PanelSwipeHost: UIViewRepresentable {
  let store: RarogStore
  let navigation: RarogNavigation
  let followers: PanelSwipeFollowers
  /// The width of the list's column, for a start inside it and for the panel's room beside it.
  let listWidth: CGFloat
  /// The width the iPad panel's column takes at the window's trailing side (`0` = none), for a start inside it.
  let panelReserve: CGFloat
  /// A phone has the right panel's drawer; an iPad has its column at a regular width and no panel in a narrow window.
  let phone: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The session search window: an overlay, not a presentation.
  @Environment(SessionSearch.self) private var search: SessionSearch?

  func makeUIView(context: Context) -> PanelSwipeHostView {
    PanelSwipeHostView()
  }

  func updateUIView(_ view: PanelSwipeHostView, context: Context) {
    let navigation = navigation, store = store, listWidth = listWidth, reduceMotion = reduceMotion, phone = phone
    let panelReserve = panelReserve
    let onTop: @MainActor (UIWindow?) -> Bool = { [weak search] window in
      navigation.sheet != nil || navigation.popup != nil || InspectorDrawer.edgeBlocked(window: window, search: search)
    }
    view.followers = followers
    view.onTop = onTop
    view.route = { navigation.detail }
    view.decide = { start, step, pointer, atOwner, window in
      let width = window.bounds.width
      let inColumn = navigation.listBeside && listWidth > 0 && start.x < listWidth
      let panelEdge = width - panelReserve
      let inPanel = panelReserve > 0 && start.x >= panelEdge
      let onHandle = panelReserve > 0 && abs(start.x - panelEdge) <= InspectorResizeHandle.hitWidth / 2
      let touch = PanelSwipe.Touch(
        start: inColumn ? .list : inPanel ? .panel : .session,
        startInEdgeStrip: PanelSwipe.inEdgeStrip(x: Double(start.x), width: Double(width)),
        startAtMotionOwner: atOwner || onHandle, indirectPointer: pointer, somethingOnTop: onTop(window), step: step,
        reduceMotion: reduceMotion)
      let room = PanelSwipe.room(window: Double(width), list: Double(listWidth))
      return PanelSwipe.decide(navigation.panelSwipeInput(store.state, touch: touch, phone: phone, room: room))
    }
    view.showListColumn = {
      withAnimation(Motion.animation(for: .surface, reduceMotion: reduceMotion)) {
        navigation.setListCollapsed(false, cause: .swipe)
      }
    }
  }
}

/// The swipe's recognizer and its course: the decision at the first step, the moves to the follower, and the cancel
/// when the state under the swipe changes.
final class PanelSwipeHostView: UIView, UIGestureRecognizerDelegate {
  var followers: PanelSwipeFollowers?
  /// The decision for a start (window points), a first step, whether a pointer, not a finger, moves and whether the
  /// start is at an owner of horizontal motion.
  var decide: @MainActor (CGPoint, PanelSwipe.Step, Bool, Bool, UIWindow) -> PanelSwipe.Decision = { _, _, _, _, _ in
    PanelSwipe.Decision(action: .none, followsFinger: false)
  }
  /// Something stands on top of the session.
  var onTop: @MainActor (UIWindow?) -> Bool = { _ in false }
  /// The route at this moment.
  var route: @MainActor () -> RarogNavigation.Detail? = { nil }
  var showListColumn: @MainActor () -> Void = {}

  /// The swipe under way: what it does, which way is into the window, who follows it, and the state it started on.
  private struct Course {
    let action: PanelSwipe.Action
    let start: CGPoint
    /// `1` for a rightward swipe, `-1` for a leftward one.
    let sign: CGFloat
    let follower: PanelSwipeFollowers.Follower?
    let route: RarogNavigation.Detail?
    let size: CGSize
  }

  private var course: Course?

  private(set) lazy var recognizer: PanelSwipePan = {
    let recognizer = PanelSwipePan(target: self, action: #selector(pan(_:)))
    recognizer.maximumNumberOfTouches = 1
    recognizer.delegate = self
    return recognizer
  }()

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

  /// The delegate's question about the window's recognizer; `UIView` declares the same selector, and this view holds
  /// no recognizer of its own. The axis comes from the vector since the touch went down. A gesture under the finger
  /// that already moves (a scroll, the caret, a selection's handle) keeps the touch, and so does a view under the
  /// touch's start that owns horizontal motion (`PanelSwipe.startsAtMotionOwner`).
  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === recognizer, let window, let start = recognizer.start else { return false }
    let now = recognizer.location(in: window)
    let step = PanelSwipe.firstStep(dx: Double(now.x - start.x), dy: Double(now.y - start.y))
    let others = recognizer.touch?.gestureRecognizers ?? []
    if others.contains(where: { $0 !== recognizer && [.began, .changed].contains($0.state) }) { return false }
    return begin(
      at: start, step: step, pointer: recognizer.touch?.type == .indirectPointer, startView: recognizer.touch?.view)
  }

  /// Decides the swipe that starts at `start` (window points) with its first step `step`, and keeps its course when it
  /// does something. `startView` is the view the touch went down on; without one (tests drive this without touches)
  /// the window's hit test at `start` stands in.
  @discardableResult
  func begin(at start: CGPoint, step: PanelSwipe.Step, pointer: Bool = false, startView: UIView? = nil) -> Bool {
    course = nil
    guard let window, step != .vertical else { return false }
    let view = startView ?? window.hitTest(start, with: nil)
    let atOwner = PanelSwipe.startsAtMotionOwner(PanelSwipe.claims(from: view, at: start), step: step)
    let follower: PanelSwipeFollowers.Follower?
    let action = decide(start, step, pointer, atOwner, window).action
    switch action {
    case .openList:
      // No list drawer: the list is a column, shown on the lift.
      follower = followers?.follower(.list)
    case .openPanel, .closePanel, .hideListOpenPanel:
      // The phone's drawer, or the iPad panel's column, which commits the column's action itself on the lift.
      guard let panel = followers?.follower(.panel) else { return false }
      follower = panel
    case .none:
      return false
    }
    follower?.began(action)
    course = Course(
      action: action, start: start, sign: step == .right ? 1 : -1, follower: follower, route: route(),
      size: window.bounds.size)
    return true
  }

  @objc private func pan(_ recognizer: PanelSwipePan) {
    guard let course, let window else { return }
    let travel = (recognizer.location(in: window).x - course.start.x) * course.sign
    handle(recognizer.state, travel: travel)
  }

  /// One step of the swipe under way: its state and the finger's travel into the window from where it went down.
  /// Tests drive it without touches.
  func handle(_ state: UIGestureRecognizer.State, travel: CGFloat) {
    guard let course else { return }
    switch state {
    case .began, .changed, .ended:
      guard !interrupted(course) else { return stop() }
      if let follower = course.follower {
        if state == .ended { follower.ended(travel) } else { follower.moved(travel) }
      } else if state == .ended, ListDrawerPull.opensOnRelease(translation: travel) {
        showListColumn()
      }
      if state == .ended { self.course = nil }
    case .cancelled, .failed:
      self.course = nil
      course.follower?.ended(nil)
    default:
      break
    }
  }

  /// Something came on top of the session, the route changed or the window took another size since the swipe began.
  private func interrupted(_ course: Course) -> Bool {
    onTop(window) || route() != course.route || window?.bounds.size != course.size
  }

  /// Cancels the swipe under way: the follower goes back to where it stood, and the recognizer lets the finger go.
  private func stop() {
    let follower = course?.follower
    course = nil
    follower?.ended(nil)
    recognizer.isEnabled = false
    recognizer.isEnabled = true
  }
}
#endif
