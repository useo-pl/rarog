#if os(iOS)
import SwiftUI
import UIKit

// What stays in place while the list swipes a tree row: the row's card slice and a thread's dotted connector, and the
// leading swipe actions moved next to the row's plate. Owner: list.

/// A tree row's swipe watch as a UIKit view in the row content, over the whole cell: a thread's connector
/// (`TreeConnectorShape`) and the row's leading swipe actions next to its plate (`TreeSwipeActionsShift`).
struct TreeGuideLine: UIViewRepresentable {
  /// A thread row's dotted branch connector under its coordinator; `nil` for any other row.
  var connector: TreeConnectorShape?
  /// How far the row's plate starts into the cell: the leading swipe actions stand next to it
  /// (`TreeSwipeActionsShift`).
  var actionsInset: CGFloat = 0
  /// The active project's connector: brighter (`PaletteTokens.treeGuideActive`).
  var active = false

  func makeUIView(context: Context) -> TreeGuideLineView {
    TreeGuideLineView()
  }

  func updateUIView(_ view: TreeGuideLineView, context: Context) {
    view.connector = connector
    view.actionsInset = actionsInset
    view.active = active
  }
}

/// The connector, the card slice's stand-in while the row is swiped, and the swipe actions' shift.
///
/// A swipe moves the whole list cell (measured on iOS 27): the list sets the cell's `layer.position`
/// outside any UIView animation, once per touch move and once at release, and the cell's presentation follows the
/// model a few frames later (smoothing during the drag, a spring after release, ~0.6 s). The cell's
/// `configurationState.isSwiped` is already set at the first move, while the presentation is still at rest. The
/// layout attributes of the item follow the swipe, so they do not say where the cell rests. Anything in the cell
/// content travels with the row, the selection plate too, and countering the move frame by frame would trail the
/// presentation by a frame.
///
/// So the card and the connector do not move at all. At the first move of a swipe (key-value observation of the
/// cell's `position`, in the same transaction as the list's change) the connector and the card slice in the cell hide,
/// and stand-ins with the same frames and colours show in the collection view where the cell stood before that move:
/// the connector's above the cell (it lies over the plate), the card's below every cell and the swipe actions. They
/// stay there while the actions are open. When the cell's model is back at that place, a display link watches the
/// cell's presentation until it gets there too, then the originals come back and the stand-ins go. Both swaps happen
/// with the row at rest, so nothing jumps. Without a swipe there is no per-frame work. The same swipe moves the leading
/// actions next to the row's plate, once per side and back when the stand-ins go.
final class TreeGuideLineView: UIView {
  /// A thread row's branch connector in this view's bounds.
  var connector: TreeConnectorShape? {
    didSet { if connector != oldValue { setNeedsLayout() } }
  }

  /// How far the row's plate starts into the cell (`TreeSwipeActionsShift.inset`).
  var actionsInset: CGFloat {
    get { actionsShift.inset }
    set { actionsShift.inset = newValue }
  }

  /// The active project's connector is brighter; a stand-in already showing (the row swiped) changes with it.
  var active = false {
    didSet {
      guard active != oldValue else { return }
      for dots in connectorLines { dots.color = Self.color(active: active) }
      syncStandIn()
    }
  }

  static func color(active: Bool) -> UIColor {
    Palette.dynamic(active ? PaletteTokens.treeGuideActive : PaletteTokens.treeGuide)
  }

  /// Whether the list has the cell swiped. Tests replace the read: they move the cell without a touch.
  var readSwiped: @MainActor (UICollectionViewCell) -> Bool = { $0.configurationState.isSwiped }

  /// A thread's connector: its vertical and its branch, dotted; zero frames on any other row.
  let connectorLines = [TreeDottedLineView(vertical: true), TreeDottedLineView(vertical: false)]
  /// The connector's stand-in in the collection view while the row is swiped: a clear view over the visible lines
  /// with a copy of each, in the same order as ``connectorLines``.
  private(set) var standIn: UIView?
  /// The row's card slice in the same cell, hidden while the row is swiped (`TreeCardSliceView`).
  private weak var cardSlice: TreeCardSliceView?
  /// A copy of the card slice in the collection view, below every cell and the swipe actions, at the slice's resting
  /// place: the card stays whole while the row's content and plate travel with the swipe.
  private(set) var cardStandIn: TreeCardSliceView?
  /// The cell's `position.x` before the swipe's first move (its place in the list); `nil` without a swipe.
  private var rest: CGFloat?
  /// The cell's width that `rest` belongs to. The list resizes a row from its leading edge (rotation, a resized
  /// window), so a new width moves the cell's place in the list by half the change, swiped or not.
  private var restWidth: CGFloat?
  private weak var followed: UICollectionViewCell?
  private var observation: NSKeyValueObservation?
  private var resizeObservation: NSKeyValueObservation?
  private var settle: CADisplayLink?
  private var actionsShift = TreeSwipeActionsShift()
  /// Whether a display link watches the cell's presentation settle (tests).
  var isWatchingSettle: Bool { settle != nil }
  /// Whether the row is swiped aside and its stand-ins show (tests).
  var isStandingIn: Bool { rest != nil }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    backgroundColor = .clear
    for dots in connectorLines {
      dots.color = Self.color(active: false)
      addSubview(dots)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let connectorFrames = connector?.frames(in: bounds) ?? [.zero, .zero]
    for (dots, frame) in zip(connectorLines, connectorFrames) { dots.frame = frame }
    follow()
    placeStandIn()
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if window == nil {
      stopFollowing()
    } else {
      follow()
    }
  }

  /// The list cell this row stands in (`nil` outside a list).
  private var cell: UICollectionViewCell? {
    var view = superview
    while let current = view {
      if let cell = current as? UICollectionViewCell { return cell }
      view = current.superview
    }
    return nil
  }

  /// Observes the cell's position; a reused cell or a row moved to another cell switches the observation.
  private func follow() {
    let cell = self.cell
    guard cell !== followed else { return }
    stopFollowing()
    guard let cell else { return }
    followed = cell
    observation = cell.layer.observe(\.position, options: [.old]) { [weak self] _, change in
      let old = change.oldValue
      MainActor.assumeIsolated { self?.cellMoved(from: old) }
    }
    resizeObservation = cell.layer.observe(\.bounds) { [weak self] _, _ in
      MainActor.assumeIsolated { self?.cellResized() }
    }
  }

  private func stopFollowing() {
    observation?.invalidate()
    observation = nil
    resizeObservation?.invalidate()
    resizeObservation = nil
    followed = nil
    endSettle()
    dropStandIn()
  }

  private func cellMoved(from old: CGPoint?) {
    guard let cell = followed else { return }
    let x = cell.layer.position.x
    guard let rest else {
      // A move along the list (layout, collapse and expand) is not a swipe.
      if let old, old.x != x, readSwiped(cell) { showStandIn(over: cell, rest: old.x) }
      return
    }
    if abs(x - rest) < 0.01 {
      watchSettle()
    } else {
      endSettle()
      actionsShift.update(cell: cell, rest: rest)
    }
    placeStandIn()
  }

  private func showStandIn(over cell: UICollectionViewCell, rest: CGFloat) {
    guard let list = cell.superview else { return }
    let view = UIView()
    view.isUserInteractionEnabled = false
    view.isAccessibilityElement = false
    view.backgroundColor = .clear
    for dots in connectorLines { view.addSubview(TreeDottedLineView(vertical: dots.vertical)) }
    list.addSubview(view)
    standIn = view
    if let slice = TreeCardSliceView.sliceView(in: cell) {
      let copy = slice.standInCopy()
      // Outside the list's swipe spring: nothing the copy sets as it takes the list's theme animates in.
      UIView.performWithoutAnimation { list.insertSubview(copy, at: 0) }
      cardStandIn = copy
      cardSlice = slice
      slice.box.isHidden = true
    }
    syncStandIn()
    self.rest = rest
    restWidth = cell.bounds.width
    for dots in connectorLines { dots.isHidden = true }
    actionsShift.update(cell: cell, rest: rest)
    placeStandIn()
  }

  /// The stand-ins at the originals' place with the cell at rest: the connector's above the cell, so it lies over the
  /// selection plate as in the row; the card's at the slice's frame.
  private func placeStandIn() {
    guard let standIn, let rest, let cell = followed else { return }
    let offset = cell.frame.minX + rest - cell.layer.position.x
    let frames = connectorLines.map(\.frame)
    let union = frames.filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
    let box = union.isNull ? .zero : union
    let inCell = convert(box, to: cell)
    UIView.performWithoutAnimation {
      standIn.frame = inCell.offsetBy(dx: offset, dy: cell.frame.minY)
      standIn.layer.zPosition = cell.layer.zPosition + 1
      for (copy, frame) in zip(standIn.subviews, frames) {
        copy.frame = frame.isEmpty ? .zero : frame.offsetBy(dx: -box.minX, dy: -box.minY)
      }
      if let cardStandIn, let cardSlice {
        cardStandIn.frame = cardSlice.convert(cardSlice.bounds, to: cell).offsetBy(dx: offset, dy: cell.frame.minY)
        cardStandIn.slice = cardSlice.slice
        cardStandIn.layoutIfNeeded()
      }
    }
  }

  /// The stand-in's copies take the connector's colour.
  private func syncStandIn() {
    guard let copies = standIn?.subviews else { return }
    for (copy, source) in zip(copies, connectorLines) {
      if let dots = copy as? TreeDottedLineView { dots.color = source.color }
    }
  }

  private func dropStandIn() {
    standIn?.removeFromSuperview()
    standIn = nil
    cardStandIn?.removeFromSuperview()
    cardStandIn = nil
    cardSlice?.box.isHidden = false
    cardSlice = nil
    rest = nil
    restWidth = nil
    actionsShift.reset()
    for dots in connectorLines { dots.isHidden = false }
  }

  /// Moves the place the cell rests at with a new width, so the stand-ins stay in the column and the swipe's end is
  /// still found where the list puts the cell back.
  private func cellResized() {
    guard let rest, let restWidth, let cell = followed else { return }
    let width = cell.bounds.width
    guard abs(width - restWidth) >= 0.01 else { return }
    self.rest = rest + (width - restWidth) / 2
    self.restWidth = width
    placeStandIn()
  }

  /// Watches the cell's presentation after the swipe is over, until it reaches the model.
  private func watchSettle() {
    guard settle == nil else { return }
    let link = CADisplayLink(target: self, selector: #selector(settleTick))
    link.add(to: .main, forMode: .common)
    settle = link
  }

  private func endSettle() {
    settle?.invalidate()
    settle = nil
  }

  @objc private func settleTick() {
    guard let cell = followed, let rest, abs(cell.layer.position.x - rest) < 0.01 else {
      endSettle()
      return
    }
    let shown = cell.layer.presentation()?.position.x ?? rest
    guard abs(shown - rest) < 0.01 else { return }
    endSettle()
    dropStandIn()
  }
}


/// A thread row's branch connector in its cell: a dotted vertical on the coordinator's dot axis from the top of the
/// cell, to the bottom on a thread with another one under it (├) or to its branch on the last one (└), and the branch
/// to the thread's dot on the dot's centre line. One screen pixel wide, on the pixel grid like the guide.
struct TreeConnectorShape: Equatable {
  let axis: CGFloat
  /// The branch's height from the top of the cell: the thread dot's centre.
  let branchY: CGFloat
  let branchLength: CGFloat
  let last: Bool
  let scale: CGFloat

  /// The vertical's and the branch's frames in `rect`.
  func frames(in rect: CGRect) -> [CGRect] {
    let scale = max(scale, 1)
    let width = 1 / scale
    let minX = ((rect.minX + axis - width / 2) * scale).rounded(.down) / scale
    let y = ((rect.minY + branchY - width / 2) * scale).rounded(.down) / scale
    let bottom = last ? y + width : rect.maxY
    let vertical = bottom > rect.minY ? CGRect(x: minX, y: rect.minY, width: width, height: bottom - rect.minY) : .zero
    let branch = CGRect(x: minX, y: y, width: branchLength, height: width)
    return [vertical, branch]
  }
}

/// A dotted line: a one-point dot every three points along its length, in a colour that follows the theme.
final class TreeDottedLineView: UIView {
  let vertical: Bool
  var color: UIColor = .clear {
    didSet { if color != oldValue { setNeedsDisplay() } }
  }

  init(vertical: Bool) {
    self.vertical = vertical
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    isOpaque = false
    backgroundColor = .clear
    contentMode = .redraw
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TreeDottedLineView, _) in
      view.setNeedsDisplay()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not used")
  }

  override func draw(_ rect: CGRect) {
    color.resolvedColor(with: traitCollection).setFill()
    let length = vertical ? bounds.height : bounds.width
    var offset: CGFloat = 0
    while offset < length {
      let dot = vertical
        ? CGRect(x: 0, y: offset, width: bounds.width, height: min(1, length - offset))
        : CGRect(x: offset, y: 0, width: min(1, length - offset), height: bounds.height)
      UIRectFill(dot)
      offset += 3
    }
  }
}
#endif
