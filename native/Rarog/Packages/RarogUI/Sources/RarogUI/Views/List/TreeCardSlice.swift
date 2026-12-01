#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// A project's card on the tree list, drawn by the rows themselves: every row of a project draws its slice of the card
// in its own cell (header on top, agents in the middle, the last row at the bottom, `TreeCardRole`), so the card
// changes in the same transaction as the rows on collapse and expand. Owner: list.

/// Card geometry and colours, in one place for the slices, the row plates and the swipe stand-in.
@MainActor
enum TreeCardMetrics {
  /// The card's edges from the cell's: the leading edge 8 pt from the column (the cell starts 4 pt in), the trailing
  /// edge at the cell's end (8 pt from the column).
  static let leading: CGFloat = SessionListMetrics.rowPlateInset
  static let trailing: CGFloat = 0
  /// A row's plate inside the card stands this far from the card's edge, so its corner is concentric with the card's.
  static let rowInset: CGFloat = Radius.card - Radius.cardRow
  /// Where a row's plate starts in its cell.
  static let plateLeading: CGFloat = leading + rowInset
  /// Where a row's plate ends, from the cell's trailing edge.
  static let plateTrailing: CGFloat = trailing + rowInset
  /// A row's content ends this far inside its plate (the mockup's row padding).
  static let contentTrailing: CGFloat = 9

  /// The list's column under the cards: the box beside the detail, the phone's list ground in the stack.
  static func ground(besideDetail: Bool) -> PaletteTokens.Pair {
    besideDetail ? PaletteTokens.box : PaletteTokens.listPhone
  }

  static func fill(active: Bool, besideDetail: Bool) -> UIColor {
    Palette.dynamic(PaletteTokens.treeCard(active: active, on: ground(besideDetail: besideDetail)))
  }

  static func plate(active: Bool, besideDetail: Bool) -> UIColor {
    Palette.dynamic(PaletteTokens.treeCardPlate(active: active, on: ground(besideDetail: besideDetail)))
  }

  static func hover(active: Bool, besideDetail: Bool, header: Bool) -> UIColor {
    let ground = ground(besideDetail: besideDetail)
    return Palette.dynamic(header
      ? PaletteTokens.treeCardHeaderHover(active: active, on: ground)
      : PaletteTokens.treeCardHover(active: active, on: ground))
  }

  /// The fold's curve and length for Core Animation (`Motion.Move.cardCollapse`).
  static var foldDuration: CFTimeInterval { Motion.timing(for: .cardCollapse, reduceMotion: false)?.duration ?? 0 }
  static var foldCurve: CAMediaTimingFunction {
    let curve = Motion.timing(for: .cardCollapse, reduceMotion: false)?.curve ?? .standard
    return CAMediaTimingFunction(
      controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2))
  }
}

/// One row's slice of its project's card, as a UIKit view over the row's whole cell (the row content's background with
/// the cell insets undone). A UIKit view, so the guide's swipe watch (`TreeGuideLineView`) can leave a copy of it at
/// the row's resting place while the list swipes the row aside, and so the slice can follow its cell's move frame by
/// frame (`TreeCardSliceView`).
struct TreeCardSlice: UIViewRepresentable, Equatable {
  let role: TreeCardRole
  /// The project the card belongs to: the rows of one card find each other in the list by it.
  var cardID = ""
  /// The breath above a header: the card starts under it.
  var topInset: CGFloat = 0
  var active = false
  var besideDetail = true

  func makeUIView(context: Context) -> TreeCardSliceView {
    TreeCardSliceView()
  }

  func updateUIView(_ view: TreeCardSliceView, context: Context) {
    view.slice = self
  }
}

/// The slice: a clipping box over the slice's part of the cell holding a rounded card that reaches past the box's open
/// edges, so only the slice's own corners and rim edges show and neighbouring slices join into one card.
///
/// A row that moves inside its card (its project folds or unfolds around it, so the rows between it and the header
/// fade in place while it slides) would open a gap in the card for the length of the move. While its cell moves, the
/// slice keeps an underlay in the collection view, below every cell: the card from its header's top (the list's
/// visible top when the header has scrolled out of the list) to the moving row's bottom, both read from the
/// presentation layers every frame, so the card under fading rows stays whole and
/// shrinks or grows with the row. The underlay goes once the row and the header rest.
final class TreeCardSliceView: UIView {
  var slice = TreeCardSlice(role: .single) {
    didSet {
      guard slice != oldValue else { return }
      // A header that gains or loses the rows under it (fold, unfold) rounds or squares its bottom corners with the
      // rows' animation, so the corners do not change before the rows have gone or come. Core Animation directly:
      // the list applies row updates with UIKit animations off.
      animateCorners = window != nil && oldValue.role.roundsBottom != slice.role.roundsBottom
        && !UIAccessibility.isReduceMotionEnabled
      apply()
    }
  }

  private var animateCorners = false
  /// The clipping box (hidden while the row is swiped and a copy stands in its place).
  let box = UIView()
  private let card = UIView()
  /// How far the card reaches past an open edge of the box: exactly its corner, so an animated change of the role
  /// slides the corner in or out over the whole animation.
  private static let reach: CGFloat = Radius.card
  /// The card under the rows while this row moves in its card; `nil` at rest.
  private(set) var underlay: TreeCardSliceView?
  private weak var followed: UICollectionViewCell?
  private var observation: NSKeyValueObservation?
  private var link: CADisplayLink?
  /// When the move started, in the followed cell's animation time (`animationNow`).
  private var linkStart: CFTimeInterval = 0
  /// The longest an underlay stays, in animation time, whatever the presentation says.
  private static let underlayLimit: CFTimeInterval = 1

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    backgroundColor = .clear
    box.clipsToBounds = true
    box.isUserInteractionEnabled = false
    card.layer.roundCorners(Radius.card)
    box.addSubview(card)
    addSubview(box)
    registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) {
      (view: TreeCardSliceView, _) in view.apply()
    }
    apply()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  /// A copy for the swipe stand-in and the underlay: same slice, same size. It goes into the list and takes the list's
  /// theme from there, also when the theme changes while it stands.
  func standInCopy() -> TreeCardSliceView {
    let view = TreeCardSliceView(frame: bounds)
    view.slice = slice
    view.layoutIfNeeded()
    return view
  }

  private func apply() {
    card.backgroundColor = TreeCardMetrics.fill(active: slice.active, besideDetail: slice.besideDetail)
    card.layer.borderWidth = slice.active ? 1 / max(traitCollection.displayScale, 1) : 0
    card.layer.borderColor = Palette.activeCardRim.resolvedColor(with: traitCollection).cgColor
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let scale = max(traitCollection.displayScale, 1)
    func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
    let pixel = 1 / scale
    let top = slice.role.roundsTop ? snap(slice.topInset) : 0
    // An open bottom reaches one pixel into the next cell: opaque fills of the same colour, so no hairline between.
    let bottom = slice.role.roundsBottom ? bounds.height : bounds.height + pixel
    let minX = snap(TreeCardMetrics.leading)
    let maxX = snap(bounds.width - TreeCardMetrics.trailing)
    box.frame = CGRect(x: minX, y: top, width: max(0, maxX - minX), height: max(0, bottom - top))
    let reachTop = slice.role.roundsTop ? 0 : Self.reach
    let reachBottom = slice.role.roundsBottom ? 0 : Self.reach
    let old = card.layer.presentation() ?? card.layer
    let from = (position: old.position, bounds: old.bounds)
    card.frame = CGRect(
      x: 0, y: -reachTop, width: box.bounds.width, height: box.bounds.height + reachTop + reachBottom)
    follow()
    guard animateCorners else { return }
    animateCorners = false
    for (key, value) in [("position", NSValue(cgPoint: from.position)), ("bounds", NSValue(cgRect: from.bounds))] {
      let animation = CABasicAnimation(keyPath: key)
      animation.fromValue = value
      animation.duration = TreeCardMetrics.foldDuration
      animation.timingFunction = TreeCardMetrics.foldCurve
      card.layer.add(animation, forKey: "fold.\(key)")
    }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      stopFollowing()
    } else {
      // The rim is a resolved colour: a copy made outside the window resolves it again in the window's theme.
      apply()
      follow()
    }
  }

  // MARK: Underlay while the row moves in its card

  /// The list cell this slice stands in (`nil` outside a list).
  private var cell: UICollectionViewCell? {
    var view = superview
    while let current = view {
      if let cell = current as? UICollectionViewCell { return cell }
      view = current.superview
    }
    return nil
  }

  private func follow() {
    let cell = self.cell
    guard cell !== followed else { return }
    stopFollowing()
    guard let cell else { return }
    followed = cell
    observation = cell.layer.observe(\.position, options: [.old, .new]) { [weak self] _, change in
      let moved = (change.oldValue?.y).flatMap { old in change.newValue.map { abs($0.y - old) >= 0.5 } } ?? false
      MainActor.assumeIsolated { if moved { self?.cellMoved() } }
    }
  }

  private func stopFollowing() {
    observation?.invalidate()
    observation = nil
    followed = nil
    endUnderlay()
  }

  /// A row inside a card moved along the list: keep the card whole under it until it rests.
  private func cellMoved() {
    guard !slice.role.roundsTop, window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
    linkStart = animationNow
    if link == nil {
      let link = CADisplayLink(target: self, selector: #selector(underlayTick))
      link.add(to: .main, forMode: .common)
      self.link = link
    }
    placeUnderlay()
  }

  @objc private func underlayTick() {
    guard placeUnderlay(), animationNow - linkStart < Self.underlayLimit else {
      endUnderlay()
      return
    }
  }

  /// Places the underlay from the header's top to this row's bottom, as both stand in this frame; `false` once both
  /// rest, and the underlay can go. A header scrolled out of the list has no cell: the card then reaches above the
  /// list's visible top, so the underlay starts there, with an open top.
  @discardableResult
  private func placeUnderlay() -> Bool {
    guard let cell = followed, let list = cell.superview else { return false }
    let header = Self.header(of: slice.cardID, in: list, above: cell)
    let shownCell = cell.layer.presentation()?.frame ?? cell.frame
    let shownHeader = header.map { $0.cell.layer.presentation()?.frame ?? $0.cell.frame }
    let headerMoving = header.map { abs((shownHeader?.minY ?? 0) - $0.cell.frame.minY) >= 0.01 } ?? false
    let moving = abs(shownCell.minY - cell.frame.minY) >= 0.01 || headerMoving
    let elapsed = animationNow - linkStart
    // The first frames of a move: the presentation can still stand at rest while the move is already set.
    guard moving || elapsed < 0.05 else { return false }
    let role: TreeCardRole = header == nil
      ? (slice.role.roundsBottom ? .bottom : .middle)
      : (slice.role.roundsBottom ? .single : .top)
    let top = shownHeader?.minY ?? (list.layer.presentation()?.bounds ?? list.bounds).minY
    let bottom = shownCell.maxY
    // The move can start inside the caller's animation block: the underlay appears whole, in the list's colours, at
    // once.
    UIView.performWithoutAnimation {
      let view: TreeCardSliceView
      if let underlay {
        view = underlay
      } else {
        view = standInCopy()
        list.insertSubview(view, at: 0)
        underlay = view
      }
      view.slice = TreeCardSlice(
        role: role, cardID: slice.cardID, topInset: header?.slice.topInset ?? 0, active: slice.active,
        besideDetail: slice.besideDetail)
      view.frame = CGRect(x: shownCell.minX, y: top, width: shownCell.width, height: max(0, bottom - top))
      view.layoutIfNeeded()
    }
    return true
  }

  /// Now in the followed cell's layer time: the move runs on that clock, so a window or list with a slowed layer speed
  /// keeps the underlay for the whole move, not for a wall-clock second of it.
  private var animationNow: CFTimeInterval {
    let now = CACurrentMediaTime()
    return followed?.layer.convertTime(now, from: nil) ?? now
  }

  private func endUnderlay() {
    link?.invalidate()
    link = nil
    underlay?.removeFromSuperview()
    underlay = nil
  }

  /// The header cell of card `cardID` above `cell` in `list` (by place), with its slice.
  private static func header(
    of cardID: String, in list: UIView, above cell: UICollectionViewCell
  ) -> (cell: UICollectionViewCell, slice: TreeCardSlice)? {
    var best: (cell: UICollectionViewCell, slice: TreeCardSlice)?
    for case let candidate as UICollectionViewCell in list.subviews where candidate !== cell && !candidate.isHidden {
      guard candidate.frame.minY <= cell.frame.minY,
            let slice = sliceView(in: candidate)?.slice, slice.cardID == cardID, slice.role.roundsTop
      else { continue }
      if let current = best, current.cell.frame.minY >= candidate.frame.minY { continue }
      best = (candidate, slice)
    }
    return best
  }

  /// The card slice in a cell, if its row draws one.
  static func sliceView(in view: UIView) -> TreeCardSliceView? {
    for subview in view.subviews {
      if let slice = subview as? TreeCardSliceView { return slice }
      if let slice = sliceView(in: subview) { return slice }
    }
    return nil
  }
}

/// The selected or hovered row's plate inside a card: 5 pt from the card's edge, concentric with its corner; the
/// selection carries the flat rim of where you are.
struct TreeCardRowPlate: View {
  let fill: Color
  let rim: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Radius.cardRow, style: .continuous)
    shape.fill(fill).overlay {
      if rim { shape.strokeBorder(Color(uiColor: Palette.selectedRowRim), lineWidth: 1) }
    }
  }
}
#endif
