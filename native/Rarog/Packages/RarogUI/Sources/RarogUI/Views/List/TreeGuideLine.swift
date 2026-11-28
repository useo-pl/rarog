#if os(iOS)
import SwiftUI
import UIKit

// The tree guide's line drawn by UIKit, so it can stay in place while the list swipes its row. Owner: list.

/// One row's guide segment (`ProjectTreeGuide` picks the span, `TreeGuideShape` gives the geometry) as a UIKit view
/// in the row content: it changes in the same transaction as the rows on collapse and expand, like the shape it
/// replaces.
struct TreeGuideLine: UIViewRepresentable {
  /// `nil` — no line (a row without a segment that still moves its swipe actions).
  let shape: TreeGuideShape?
  /// A thread row's dotted branch connector under its coordinator; `nil` for any other row.
  var connector: TreeConnectorShape?
  /// How far the row's card starts into the cell: the leading swipe actions stand next to it
  /// (`TreeSwipeActionsShift`).
  var actionsInset: CGFloat = 0
  /// The active project's guide: brighter (`PaletteTokens.treeGuideActive`).
  var active = false

  func makeUIView(context: Context) -> TreeGuideLineView {
    TreeGuideLineView()
  }

  func updateUIView(_ view: TreeGuideLineView, context: Context) {
    view.shape = shape
    view.connector = connector
    view.actionsInset = actionsInset
    view.active = active
  }
}

/// The guide line, and its stand-in while the row is swiped.
///
/// A swipe moves the whole list cell (measured on iOS 27): the list sets the cell's `layer.position`
/// outside any UIView animation, once per touch move and once at release, and the cell's presentation follows the
/// model a few frames later (smoothing during the drag, a spring after release, ~0.6 s). The cell's
/// `configurationState.isSwiped` is already set at the first move, while the presentation is still at rest. The
/// layout attributes of the item follow the swipe, so they do not say where the cell rests. Anything in the cell
/// content travels with the row, the selection plate too, and countering the move frame by frame would trail the
/// presentation by a frame.
///
/// So the line does not move at all. At the first move of a swipe (key-value observation of the cell's `position`, in
/// the same transaction as the list's change) the line in the cell hides and a stand-in with the same frame and colour
/// shows in the collection view, above the cell, where the cell stood before that move. It stays there while the
/// actions are open. When the cell's model is back at that place, a display link watches the cell's presentation
/// until it gets there too, then the line comes back and the stand-in goes. Both swaps happen with the row at rest,
/// so nothing jumps. Without a swipe there is no per-frame work. A thread row's dotted connector is part of the same
/// guide: it hides with the line and the stand-in carries a copy of it. The same swipe moves the leading actions next to the
/// row's card (`TreeSwipeActionsShift`), once per side and back when the stand-in goes.
final class TreeGuideLineView: UIView {
  /// Geometry of the segment in this view's bounds (the row's whole cell).
  var shape: TreeGuideShape? {
    didSet { if shape != oldValue { setNeedsLayout() } }
  }

  /// A thread row's branch connector in this view's bounds.
  var connector: TreeConnectorShape? {
    didSet { if connector != oldValue { setNeedsLayout() } }
  }

  /// How far the row's card starts into the cell (`TreeSwipeActionsShift.inset`).
  var actionsInset: CGFloat {
    get { actionsShift.inset }
    set { actionsShift.inset = newValue }
  }

  /// The active project's guide is brighter; a stand-in already showing (the row swiped) changes with the line.
  var active = false {
    didSet {
      guard active != oldValue else { return }
      line.backgroundColor = Self.color(active: active)
      for dots in connectorLines { dots.color = line.backgroundColor ?? .clear }
      syncStandIn()
    }
  }

  static func color(active: Bool) -> UIColor {
    Palette.dynamic(active ? PaletteTokens.treeGuideActive : PaletteTokens.treeGuide)
  }

  /// Whether the list has the cell swiped. Tests replace the read: they move the cell without a touch.
  var readSwiped: @MainActor (UICollectionViewCell) -> Bool = { $0.configurationState.isSwiped }

  /// The line in the row content; hidden while the stand-in shows.
  let line = UIView()
  /// A thread's connector: its vertical and its branch, dotted; zero frames on any other row.
  let connectorLines = [TreeDottedLineView(vertical: true), TreeDottedLineView(vertical: false)]
  /// The stand-in in the collection view while the row is swiped: a clear view over the visible lines with a copy of
  /// each, in the same order as ``lines``.
  private(set) var standIn: UIView?
  /// The line and the connector's two lines.
  private var lines: [UIView] { [line] + connectorLines }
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

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    backgroundColor = .clear
    line.isUserInteractionEnabled = false
    line.backgroundColor = Self.color(active: false)
    addSubview(line)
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
    line.frame = lineFrame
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

  /// The line's frame in this view: the path of `TreeGuideShape` (one screen pixel wide, on the pixel grid).
  var lineFrame: CGRect {
    guard let shape else { return .zero }
    let path = shape.path(in: bounds)
    return path.isEmpty ? .zero : path.boundingRect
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
    let solid = UIView()
    solid.isUserInteractionEnabled = false
    view.addSubview(solid)
    for dots in connectorLines { view.addSubview(TreeDottedLineView(vertical: dots.vertical)) }
    list.addSubview(view)
    standIn = view
    syncStandIn()
    self.rest = rest
    restWidth = cell.bounds.width
    for line in lines { line.isHidden = true }
    actionsShift.update(cell: cell, rest: rest)
    placeStandIn()
  }

  /// The stand-in at the lines' place with the cell at rest; above the cell, so the lines lie over the selection
  /// plate as in the row. Its frame is the union of the visible lines (the line alone on an ordinary row).
  private func placeStandIn() {
    guard let standIn, let rest, let cell = followed else { return }
    let frames = lines.map(\.frame)
    let union = frames.filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
    let box = union.isNull ? .zero : union
    let inCell = convert(box, to: cell)
    UIView.performWithoutAnimation {
      standIn.frame = inCell.offsetBy(dx: cell.frame.minX + rest - cell.layer.position.x, dy: cell.frame.minY)
      standIn.layer.zPosition = cell.layer.zPosition + 1
      for (copy, frame) in zip(standIn.subviews, frames) {
        copy.frame = frame.isEmpty ? .zero : frame.offsetBy(dx: -box.minX, dy: -box.minY)
      }
    }
  }

  /// The stand-in's copies take the lines' colours.
  private func syncStandIn() {
    guard let copies = standIn?.subviews else { return }
    for (copy, original) in zip(copies, lines) {
      if let dots = copy as? TreeDottedLineView, let source = original as? TreeDottedLineView {
        dots.color = source.color
      } else {
        copy.backgroundColor = original.backgroundColor
      }
    }
  }

  private func dropStandIn() {
    standIn?.removeFromSuperview()
    standIn = nil
    rest = nil
    restWidth = nil
    actionsShift.reset()
    for line in lines { line.isHidden = false }
  }

  /// Moves the place the cell rests at with a new width, so the stand-in stays in the column and the swipe's end is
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
