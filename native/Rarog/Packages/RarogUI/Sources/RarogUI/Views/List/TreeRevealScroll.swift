#if os(iOS)
import RarogCore
import UIKit

// A session or terminal screen opened elsewhere than the list: the scroll that brings the screen's row into view, on
// the live UIKit collection in which SwiftUI hosts the tree `List`. The rule: `Model/ListRevealScroll.swift`. Owner:
// list.

/// After a route change the list did not make itself (``RarogNavigation/pendingListReveal``), the row that carries the
/// plate for the screen (`ListRevealScroll.row(for:in:mirrored:)`) comes into view when it does not stand whole in the
/// visible part, once per route change. The visible part is the list's less the bands of the jump pills drawn over it
/// (`ListRevealScroll.PillBands`): the pills float over the list without changing its insets.
///
/// When: the first layout of the collection that holds the rows for the new route. The list body asks for that layout
/// (the helper view's `setNeedsLayout`) while a reveal is pending; a session whose row the tree only builds once the
/// core mirrors the list selection waits for that update, and a session this device just started waits for the
/// sessions frame that brings its row (``ListRevealScroll/Target/launching(_:)``). Otherwise the reveal is spent at
/// that first evaluation whatever the verdict (row whole on screen, no row for the screen, a finger on the list, the
/// anchor holding the selected row), so no later layout (a list refresh, the human's own scroll) scrolls for it again.
///
/// How: the offset is measured first without animation, since rows far from the screen have estimated heights until
/// they are laid out. Beside the screen in sight the list then slides to it
/// (``ListRevealScroll/animates(_:listOnScreen:reduceMotion:)``), over at most one visible height. Elsewhere the offset
/// stays set at once: in the closed drawer the list waits off screen at its open width, so when the drawer opens its
/// first frame already shows the row. A route that already stands when the list lays out its tree the first time
/// (a launch, a restored screen) is spent without a scroll. A new route while the slide still runs stops the slide
/// where it is before the new row is judged.
///
/// `TreeListAnchor` keeps a WHOLE selected row in place while rows change; this scroll moves only a row that is not
/// whole, and it stands aside while the anchor holds a reading, so the two never move the list against each other.
///
/// One per list (`SessionListParts`), without observation: layout and scrolling redraw nothing.
@MainActor
final class TreeRevealScroll {
  private weak var list: UICollectionView?
  private var helper: TreeRevealScrollView?
  private weak var navigation: RarogNavigation?
  private weak var anchor: TreeListAnchor?
  /// The jump pills over the list: a drawn pill covers its band of the visible part.
  private weak var pills: ListJumpPillTracker?
  /// Tree rows the collection gets with the latest list body (empty for the skeleton and the empty list).
  private var rows: [ProjectTreeID] = []
  /// The core mirrors the list selection already (`AppState.listSelection`), so the tree holds the selected row.
  private var mirrored = false
  private var reduceMotion = false
  /// The screen's row, read live (`RarogNavigation.listRevealTarget`).
  private var target: @MainActor () -> ListRevealScroll.Target? = { nil }
  /// A scroll in progress: its own `layoutIfNeeded` does not enter the evaluation again.
  private var scrolling = false
  /// This scroll started an animated slide; it may still run. Nothing reports the end of the slide (the collection's
  /// scroll delegate belongs to SwiftUI), so a running scroll counts as the slide unless a jump pill's tap moves the
  /// list (`ListJumpPillTracker.jumping`).
  private var sliding = false
  /// The list laid out the tree before. A route that stands when the tree is laid out the first time (a launch, a
  /// restored screen) is not a switch: the list starts where it starts, as before any switch.
  private var treeShown = false

  /// List body: the rows, whether the core mirrors the selection, Reduce Motion, the jump pills and the target. The
  /// anchor's adoption of the tree collection brings the collection here too.
  func body(
    ids: [ProjectTreeID], mirrored: Bool, reduceMotion: Bool, navigation: RarogNavigation, anchor: TreeListAnchor,
    pills: ListJumpPillTracker, target: @escaping @MainActor () -> ListRevealScroll.Target?
  ) {
    rows = ids
    self.pills = pills
    self.mirrored = mirrored
    self.reduceMotion = reduceMotion
    self.navigation = navigation
    self.anchor = anchor
    self.target = target
    anchor.addRecipient(self) { [weak self] list in self?.adopt(list) }
    if navigation.pendingListReveal != nil { helper?.setNeedsLayout() }
  }

  /// The tree collection (reported through `TreeListAnchor.adopt`): the helper view moves into it.
  func adopt(_ list: UICollectionView) {
    if self.list === list, helper?.superview === list { return }
    helper?.removeFromSuperview()
    self.list = list
    let view = TreeRevealScrollView()
    view.owner = self
    list.insertSubview(view, at: 0)
    helper = view
  }

  /// After the collection's layout, in the window: once the rows for the route stand, spends the pending reveal and
  /// scrolls when the rule says so.
  fileprivate func afterLayout() {
    guard !scrolling, let list, list.window != nil, !rows.isEmpty, list.bounds.height > 0, list.numberOfSections > 0,
          list.numberOfItems(inSection: 0) == rows.count
    else { return }
    let shownBefore = treeShown
    treeShown = true
    guard let navigation, let pending = navigation.pendingListReveal else { return }
    guard shownBefore else { return navigation.spendListReveal() }
    // A new route while the slide to the previous one's row still runs: the slide stops where it is, before the new
    // row's place is judged, or it would carry a row whole on screen now out of sight. A jump pill's scroll, which
    // follows a tap after the slide, goes on.
    if sliding {
      sliding = false
      if list.isScrollAnimating, pills?.jumping != true { list.setContentOffset(list.contentOffset, animated: false) }
    }
    guard let target = target() else { return navigation.spendListReveal() }
    let item: Int
    switch ListRevealScroll.row(for: target, in: rows, mirrored: mirrored) {
    case .wait: return
    case .none: return navigation.spendListReveal()
    case let .row(index): item = index
    }
    navigation.spendListReveal()
    // The human's finger moves the list, or the anchor keeps the selected row where it stood: neither is overruled.
    guard TreeListAnchor.motion(list, animated: false) == nil, anchor?.state.pending == nil else { return }
    let frame: (Int) -> ListReturnScroll.Span? = { index in
      list.layoutAttributesForItem(at: IndexPath(item: index, section: 0)).map {
        ListReturnScroll.Span(minY: $0.frame.minY, maxY: $0.frame.maxY)
      }
    }
    guard let span = frame(item), let wanted = ListRevealScroll.offset(span, in: Self.viewport(list), pills: bands())
    else { return }
    let animated = ListRevealScroll.animates(
      pending, listOnScreen: navigation.listOnScreen, reduceMotion: reduceMotion)
    scroll(list, to: wanted, item: item, frame: frame, animated: animated)
  }

  /// Rows far from the screen have estimated heights until they are laid out, so after the jump the collection
  /// measures the rows that came on screen and the target moves: the centering repeats with the fresh frame (at most
  /// `TreeReturnScroll.maxPasses` times), all in this layout pass. Animated, the list then goes back, before the frame
  /// is drawn, to where it stood (or one visible height before the row) and slides to the measured offset.
  private func scroll(
    _ list: UICollectionView, to first: CGFloat, item: Int, frame: (Int) -> ListReturnScroll.Span?, animated: Bool
  ) {
    scrolling = true
    defer { scrolling = false }
    let start = list.contentOffset
    var wanted = first
    for _ in 0..<TreeReturnScroll.maxPasses {
      guard abs(list.contentOffset.y - wanted) > TreeListAnchor.precision || list.isScrollAnimating else { break }
      list.setContentOffset(CGPoint(x: list.contentOffset.x, y: wanted), animated: false)
      list.layoutIfNeeded()
      guard let span = frame(item) else { break }
      wanted = ListRevealScroll.centered(span, in: Self.viewport(list), pills: bands())
    }
    guard animated else { return }
    // The slide starts where the list stood, or at most one visible height before the row, so every row it passes
    // was laid out by now (the start's, the approach's and the end's) and none changes height under the slide.
    let insets = list.adjustedContentInset
    let reach = max(0, list.bounds.height - insets.top - insets.bottom)
    let approach = wanted - min(max(wanted - start.y, -reach), reach)
    list.setContentOffset(CGPoint(x: start.x, y: approach), animated: false)
    list.layoutIfNeeded()
    if let span = frame(item) { wanted = ListRevealScroll.centered(span, in: Self.viewport(list), pills: bands()) }
    list.setContentOffset(CGPoint(x: start.x, y: wanted), animated: true)
    sliding = true
  }

  /// The bands of the jump pills drawn now, read on every pass: the pills recount as the list moves.
  private func bands() -> ListRevealScroll.PillBands {
    guard let pills else { return .init() }
    return .init(pills.result, fits: pills.fits, heights: pills.heights)
  }

  private static func viewport(_ list: UICollectionView) -> ListReturnScroll.Viewport {
    let insets = list.adjustedContentInset
    return .init(
      offset: list.contentOffset.y, boundsHeight: list.bounds.height, contentHeight: list.contentSize.height,
      insetTop: insets.top, insetBottom: insets.bottom)
  }
}

/// Helper view in the tree collection: invisible, without touches and accessibility. Its `layoutSubviews` runs after
/// the collection's (parent before children).
final class TreeRevealScrollView: UIView {
  weak var owner: TreeRevealScroll?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isHidden = true
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window != nil { setNeedsLayout() }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    owner?.afterLayout()
  }
}
#endif
