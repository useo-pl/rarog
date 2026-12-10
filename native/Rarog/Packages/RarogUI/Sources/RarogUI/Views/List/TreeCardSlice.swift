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

  /// Where a row's plate stands in its cell. On an edge the slice rounds, the plate stands `rowInset` from the card's
  /// edge, as on its sides: under the breath above a header (`topInset`), and above a bottom that reaches below the
  /// cell (`bottomReach`). On an open edge the plate keeps `ListRowBackground.verticalInset` from the cell's edge, so
  /// the plates of neighbouring rows stand apart.
  static func plateInsets(_ slice: TreeCardSlice) -> EdgeInsets {
    EdgeInsets(
      top: slice.role.roundsTop ? slice.topInset + rowInset : ListRowBackground.verticalInset,
      leading: plateLeading,
      bottom: slice.role.roundsBottom ? rowInset - slice.bottomReach : ListRowBackground.verticalInset,
      trailing: plateTrailing)
  }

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
  /// How far a rounded bottom reaches below the cell (`ProjectTreeRowLayout.bottomPadding`), into the gap above the
  /// next header, so the last row's plate stays inside the card without the row growing.
  var bottomReach: CGFloat = 0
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
/// fade in place while it slides) would open a gap in the card for the length of the move. While its cell moves in an
/// animation, the slice keeps an underlay in the collection view, below every cell: the card from its header's middle
/// (the list's visible top when the header has scrolled out of the list) to the moving row's middle, or to its bottom,
/// in the row's own bottom shape, while the row moves down, both read from the presentation layers every frame, so
/// the card under fading rows stays whole and shrinks or grows with the row. Its edges stay inside the header and the
/// row, so the frame it trails the move never reaches the gaps between cards, and a row moving down never outruns it.
/// A row that moves with the cell above it in its card (the whole card moves), or that the list places without an
/// animation (scrolling), gets no underlay. The underlay goes once the row and the header rest.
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
  /// The watch on the followed cell's clip (`releaseCellClip`).
  private var clipObservation: NSKeyValueObservation?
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
  /// theme from there, also when the theme changes while it stands. It is built outside any running animation: the
  /// list makes it inside its swipe spring, where the copy's first frame and its card's would grow from zero, and its
  /// corner and colours fade in from none, for a fifth of a second and leave the row without its card.
  func standInCopy() -> TreeCardSliceView {
    var view: TreeCardSliceView?
    UIView.performWithoutAnimation {
      let copy = TreeCardSliceView(frame: bounds)
      copy.slice = slice
      copy.layoutIfNeeded()
      view = copy
    }
    return view ?? TreeCardSliceView(frame: bounds)
  }

  /// The card's colours never animate: a copy enters the list inside the list's swipe spring, where the colours it sets
  /// as it takes the list's theme would fade in from those it resolved outside the window.
  private func apply() {
    UIView.performWithoutAnimation {
      card.backgroundColor = TreeCardMetrics.fill(active: slice.active, besideDetail: slice.besideDetail)
      card.layer.borderWidth = slice.active ? 1 / max(traitCollection.displayScale, 1) : 0
      card.layer.borderColor = Palette.activeCardRim.resolvedColor(with: traitCollection).cgColor
    }
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let scale = max(traitCollection.displayScale, 1)
    func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
    let pixel = 1 / scale
    let top = slice.role.roundsTop ? snap(slice.topInset) : 0
    // An open bottom reaches one pixel into the next cell: opaque fills of the same colour, so no hairline between.
    let bottom = slice.role.roundsBottom ? bounds.height + snap(slice.bottomReach) : bounds.height + pixel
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
    releaseCellClip()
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
    // The list sets the cell's clip again whenever it gives the cell its layout attributes (a fold or an unfold) or
    // updates it for a new state (a finger down on the row), without laying this view out.
    clipObservation = cell.layer.observe(\.masksToBounds, options: [.new]) { [weak self] _, change in
      let clips = change.newValue ?? false
      MainActor.assumeIsolated { if clips { self?.releaseCellClip() } }
    }
  }

  /// The card's rounded edges are the slice's own, and a rounded bottom reaches below the cell (`bottomReach`). The
  /// phone's list clips its cells (the list beside a session does not): each to its bounds, which would cut the
  /// card's bottom corners flat a few points under the row, and the list's first cell to the list's own top corners,
  /// wider than the card's and on the cell's edges, which would give the first card's top corners the list's curve,
  /// off-centre on the leading side where the card starts inside the cell. So the cell of a slice that rounds an edge
  /// does not clip.
  private func releaseCellClip() {
    guard slice.role.roundsTop || slice.role.roundsBottom, let cell = followed, cell.clipsToBounds else { return }
    cell.clipsToBounds = false
  }

  private func stopFollowing() {
    observation?.invalidate()
    observation = nil
    clipObservation?.invalidate()
    clipObservation = nil
    followed = nil
    endUnderlay()
  }

  /// A row inside a card moved along the list: keep the card whole under it until it rests. Only an animated move
  /// (a fold or an unfold: the list sets the cell's place inside an animation block) opens a gap. A cell the list
  /// places while it scrolls (a reused cell put at its new row, often still showing the previous row's slice, or a
  /// row resized after it is filled) jumps in one frame, and an underlay there would reach from that slice's header,
  /// or from the list's top, over the gaps between the cards.
  private func cellMoved() {
    guard !slice.role.roundsTop, window != nil, !UIAccessibility.isReduceMotionEnabled, let cell = followed,
          (UIView.areAnimationsEnabled && UIView.inheritedAnimationDuration > 0) || Self.movesAnimated(cell)
    else { return }
    linkStart = animationNow
    if link == nil {
      let link = CADisplayLink(target: self, selector: #selector(underlayTick))
      link.add(to: .main, forMode: .common)
      self.link = link
    }
    placeUnderlay(duringUpdate: true)
  }

  @objc private func underlayTick() {
    guard placeUnderlay(), animationNow - linkStart < Self.underlayLimit else {
      endUnderlay()
      return
    }
  }

  /// Places the underlay from the header's middle into this row, as both stand in this frame; `false` once both
  /// rest, and the underlay can go. A header scrolled out of the list has no cell: the card then reaches above the
  /// list's visible top, so the underlay starts there, with an open top.
  @discardableResult
  private func placeUnderlay(duringUpdate: Bool = false) -> Bool {
    guard let cell = followed, let list = cell.superview else { return false }
    let header = Self.header(of: slice.cardID, in: list, above: cell)
    let shownCell = cell.layer.presentation()?.frame ?? cell.frame
    let shownHeader = header.map { $0.cell.layer.presentation()?.frame ?? $0.cell.frame }
    let headerMoving = header.map { abs((shownHeader?.minY ?? 0) - $0.cell.frame.minY) >= 0.01 } ?? false
    let moving = abs(shownCell.minY - cell.frame.minY) >= 0.01 || headerMoving
    let elapsed = animationNow - linkStart
    // The first frames of a move: the presentation can still stand at rest while the move is already set.
    guard moving || elapsed < 0.05 else { return false }
    // The list sets its cells' new places one by one in an update, so when this cell moves, the cells after it can
    // still stand at their old places: a card that moves whole then looks like a row whose header stands below it, or
    // whose cell above has not moved yet, and would get an underlay over the gaps for the frame. A row with the same
    // move left as its header, or with its header cell below it, waits for the next display frame, when every cell
    // has its place; a row that moves past its header, or with no header cell in the list, gets its underlay now.
    // The list does not set the places in order either: a row whose own place is not set yet (no move left, while
    // its header moves), or which already has its new place while its header still stands at the old one (the
    // header's cell then reaches into the row's), waits the same way.
    if duringUpdate {
      func left(_ view: UIView) -> CGFloat { view.frame.minY - (view.layer.presentation()?.frame ?? view.frame).minY }
      let withHeader = header.map { abs(left($0.cell) - left(cell)) < 0.5 } ?? false
      if withHeader || (header == nil && Self.hasHeader(of: slice.cardID, in: list)) { return true }
      if abs(left(cell)) < 0.5 { return true }
      if let header, header.cell.frame.maxY > cell.frame.minY + 0.5 { return true }
      // A row that already has its new place while its header still waits for its own (an unfold above the card)
      // waits too: the card would look like a row sliding under a header that stays.
      if let header, Self.awaitsPlace(header.cell, in: list) { return true }
    }
    // A card that moves whole (a card above it folds or unfolds) opens no gap: the row moves with the cell above it in
    // its card. An underlay there would only trail the card by a frame and fill the gaps next to it.
    if Self.movesWithCellAbove(cell, cardID: slice.cardID, in: list) { return false }
    // The underlay is placed from this frame's presentation and drawn in the next frame, so its edges trail the move:
    // they stay inside the header and the row, whose own slices cover them, and never reach a gap. The top is open.
    // The bottom has the row's own shape (a card's last row rounds it and reaches below the cell), so where it meets
    // the row's slice it never shows a corner the row does not have. A row moving up gets the bottom at its middle: a
    // frame's move up to half the row stays inside the row and never reaches the gap below it. A row moving down
    // outruns its middle on a long unfold (a frame there moves 40 pt and more), so its bottom goes to the row's
    // bottom: the next frame's row lies below it, so it never reaches the gap below either.
    let role: TreeCardRole = slice.role.roundsBottom ? .bottom : .middle
    let reach = role.roundsBottom ? slice.bottomReach : 0
    let top = shownHeader?.midY ?? (list.layer.presentation()?.bounds ?? list.bounds).minY
    let movingDown = cell.frame.minY - shownCell.minY >= 0.5
    let bottom = movingDown ? shownCell.maxY : shownCell.midY - reach
    // The move can start inside the caller's animation block: the underlay appears whole, in the list's colours, at
    // once.
    let shape = TreeCardSlice(
      role: role, cardID: slice.cardID, topInset: header?.slice.topInset ?? 0, bottomReach: slice.bottomReach,
      active: slice.active, besideDetail: slice.besideDetail)
    UIView.performWithoutAnimation {
      let view: TreeCardSliceView
      if let underlay, underlay.slice.role == role {
        view = underlay
      } else {
        // Its shape before it enters the window: a role change in the window would animate the card's corners, so a
        // row whose own role changes during the move gets a new underlay.
        underlay?.removeFromSuperview()
        view = standInCopy()
        view.slice = shape
        list.insertSubview(view, at: 0)
        underlay = view
      }
      view.slice = shape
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

  /// Whether `cell` moves together with the nearest cell of card `cardID` above it in `list`: both have a move left
  /// (model against presentation) and it is the same. A row whose card moves whole needs no underlay; a row that slides
  /// past fading rows (they stand still) or under a header that stays does. A cell the list is removing (its alpha is
  /// already 0 while it fades in place) is no neighbour: when a card moves down past the place of rows it gives up (its
  /// unfolded terminals go while rows above it come), those cells stand still above the card's moved rows, and the
  /// card, which moves whole, would get an underlay for the whole move.
  ///
  /// A row that comes into view with the move moves whole with the cell above too when the two touch or overlap both
  /// in this frame and at rest, though their moves differ. The list starts a cell that enters the screen in an update
  /// from the place its layout estimated for it, with every row it has never laid out at one estimated height, which
  /// is not a header's: a row that enters under its header can start inside it. Both run on the update's one curve,
  /// so the overlap shrinks to the touch at rest and no gap opens between them. A cell above that stands still (a
  /// header that stays, a row fading in place) does not count.
  static func movesWithCellAbove(_ cell: UICollectionViewCell, cardID: String, in list: UIView) -> Bool {
    func left(_ view: UIView) -> CGFloat { view.frame.minY - (view.layer.presentation()?.frame ?? view.frame).minY }
    let own = left(cell)
    guard abs(own) >= 0.5 else { return false }
    var above: UICollectionViewCell?
    for case let candidate as UICollectionViewCell in list.subviews
    where candidate !== cell && !candidate.isHidden && candidate.alpha > 0.01 {
      guard candidate.frame.maxY <= cell.frame.minY + 0.5, sliceView(in: candidate)?.slice.cardID == cardID
      else { continue }
      if let current = above, current.frame.minY >= candidate.frame.minY { continue }
      above = candidate
    }
    guard let above else { return false }
    let aboveLeft = left(above)
    if abs(aboveLeft - own) < 0.5 { return true }
    guard abs(aboveLeft) >= 0.5 else { return false }
    let shownAbove = above.layer.presentation()?.frame ?? above.frame
    let shownCell = cell.layer.presentation()?.frame ?? cell.frame
    return above.frame.maxY >= cell.frame.minY - 0.5 && shownAbove.maxY >= shownCell.minY - 0.5
  }

  /// Whether an animation already moves `view` along the list (a move set in an earlier animation block). A swipe's
  /// spring animates the cell's position sideways only: a row the list places while it springs is no move in its card.
  private static func movesAnimated(_ view: UIView) -> Bool {
    let layer = view.layer
    return (layer.animationKeys() ?? []).contains { key in
      guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation else { return false }
      switch animation.keyPath {
      case "position.y": return true
      case "position": return movesVertically(animation)
      default: return false
      }
    }
  }

  /// Whether a `position` animation changes y; one whose values cannot be read counts as moving.
  private static func movesVertically(_ animation: CAPropertyAnimation) -> Bool {
    func y(_ value: Any?) -> CGFloat? { (value as? NSValue)?.cgPointValue.y }
    if let keyframes = animation as? CAKeyframeAnimation {
      let ys = (keyframes.values ?? []).compactMap(y)
      guard let low = ys.min(), let high = ys.max() else { return true }
      return high - low >= 0.5
    }
    guard let basic = animation as? CABasicAnimation else { return true }
    if let by = y(basic.byValue) { return abs(by) >= 0.5 }
    guard let from = y(basic.fromValue), let to = y(basic.toValue) else { return true }
    return abs(from - to) >= 0.5
  }

  /// Whether an update of the list has not given `cell` its place yet: the list has no item for the cell for now, or
  /// its layout puts the item somewhere other than where the cell stands.
  private static func awaitsPlace(_ cell: UICollectionViewCell, in list: UIView) -> Bool {
    guard let collection = list as? UICollectionView else { return false }
    guard let path = collection.indexPath(for: cell) else { return true }
    guard let target = collection.layoutAttributesForItem(at: path)?.frame else { return false }
    return abs(target.minY - cell.frame.minY) >= 0.5
  }

  /// Whether card `cardID` has its header cell in `list`, wherever it stands.
  private static func hasHeader(of cardID: String, in list: UIView) -> Bool {
    list.subviews.contains { candidate in
      guard let cell = candidate as? UICollectionViewCell, !cell.isHidden, let slice = sliceView(in: cell)?.slice
      else { return false }
      return slice.cardID == cardID && slice.role.roundsTop
    }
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
