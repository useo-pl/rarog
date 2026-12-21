#if os(iOS)
import UIKit

// The status pill of the message field: the activity row, the recording's row or the conversation's row standing at
// the leading side of the floating row, on the height of its round buttons, while the row shows
// (`ActivityBand.Place.pill`). `ComposerView+StatusPill` places the lines and the pill's width; the session screen
// says which line shows (`SessionViewController+FootActivity`). Owner: message field.

/// Where a status line stands: the field card's band (and the narrow card of the foot), or the status pill.
enum FieldStatusFit: Equatable {
  case band
  case pill

  /// The line's sides from its host's edges: in a card the line starts where the field's text starts; in the pill
  /// the content keeps a capsule's air from its round ends.
  var side: CGFloat { self == .band ? 14 : 10 }

  /// Activates the geometry of this layout and deactivates the other's.
  func swap(band: [NSLayoutConstraint], pill: [NSLayoutConstraint]) {
    NSLayoutConstraint.deactivate(self == .band ? pill : band)
    NSLayoutConstraint.activate(self == .band ? band : pill)
  }
}

/// A row that stands in the field card's band or in the status pill, with the geometry of each.
@MainActor
protocol FieldStatusLine: UIView {
  func fit(_ layout: FieldStatusFit)
  /// The most the line may take in the narrow pill; `nil` = no limit (a card, the widened pill). A line whose content
  /// cannot narrow by itself (the activity row's workflow bar) fits to it.
  func limit(_ room: CGFloat?)
}

extension FieldStatusLine {
  func limit(_ room: CGFloat?) {}
}

/// A capsule in the field's control look (`RoundIconLook` at rest on the card's ground, the fill of the floating row's
/// circles), opaque over the transcript that scrolls under the row. It holds the field's status lines over each other;
/// only one shows at a time and only a shown line gives the pill its width, so the pill hugs it. Narrow, it stands
/// between the card's leading edge and the first visible button; a tap widens it over the whole row for
/// ``StatusPillExpansion/hold`` (``StatusPillExpansion``). A line never pushes the buttons: its pin gives way under
/// their widths and the pill clips it. The lines keep their own VoiceOver elements; the pill is none.
final class ComposerStatusPill: UIView {
  /// The visible capsule's height: the floating row's circle.
  static let height = ComposerFloatingRow.circle
  /// The gap between the narrow pill and the first visible button's circle.
  static let buttonGap: CGFloat = 6

  /// The registered lines (``ComposerView/installActivity(_:)``, ``ComposerView/installTopLine(_:)``), placed in the
  /// band or here by ``ComposerView/placeStatusLines()``.
  var activityLine: FieldStatusLine?
  var topLines: [FieldStatusLine] = []
  /// The trailing pin of each line standing in the pill; only the shown lines' pins are active (``fitWidth()``).
  private var trailingPins: [ObjectIdentifier: NSLayoutConstraint] = [:]
  /// The narrow pill beside the buttons and the wide one over the row; the field sets them (`installStatusPill`).
  var narrow: [NSLayoutConstraint] = []
  var wide: [NSLayoutConstraint] = []
  /// The most the narrow pill may take, measured by the field on every layout between the edges of ``narrow``
  /// (`measureStatusPillRoom`); `nil` before the first measure. The lines fit to it while the pill is narrow.
  var narrowRoom: CGFloat? {
    didSet { if narrowRoom != oldValue { limitLines() } }
  }
  /// The pill shows a line now (`show(_:)`).
  private(set) var isShowing = false
  private(set) var expansion = StatusPillExpansion()
  /// The narrowing at the end of the hold; tests fire it.
  private(set) var collapseTimer: Timer?
  /// The pill widened or narrowed: the floating row stops taking touches under it.
  var onExpansionChange: ((Bool) -> Void)?
  /// The clock and Reduce Motion; tests replace them.
  var now: () -> Date = Date.init
  var reduceMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }

  override init(frame: CGRect) {
    super.init(frame: frame)
    accessibilityIdentifier = "composer.statusPill"
    isAccessibilityElement = false
    backgroundColor = RoundIconLook.resolve(ground: .field, selected: false, hovered: false, pressed: false).fill
    alpha = 0
    clipsToBounds = true
    // The capsule is a circle's height and grows only with a line taller than that (the largest text sizes).
    let resting = heightAnchor.constraint(equalToConstant: Self.height)
    resting.priority = .defaultLow
    NSLayoutConstraint.activate([heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height), resting])
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(takeTap)))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
  }

  /// The touch target is as tall as the floating row's buttons (44 pt), around the 32 pt capsule as it stands on
  /// screen: mid-move that is the frame the person sees, not the one the pill moves to, so a button the narrowing pill
  /// still covers takes no touch until the move ends, also when a tap interrupts the move.
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let band = max(0, (ComposerFloatingRow.side - bounds.height) / 2)
    return onScreen.insetBy(dx: 0, dy: -band).contains(point)
  }

  /// The pill's bounds together with its frame on screen (the presentation layer's), in its own coordinates.
  private var onScreen: CGRect {
    guard let shown = layer.presentation(), let superview else { return bounds }
    return bounds.union(convert(shown.frame, from: superview))
  }

  /// The pill shows, or still fades out on screen.
  var isVisible: Bool { isShowing || (layer.presentation()?.opacity ?? 0) > 0.01 }

  /// A line moves into the pill.
  func host(_ line: FieldStatusLine) {
    line.removeFromSuperview()
    line.translatesAutoresizingMaskIntoConstraints = false
    addSubview(line)
    NSLayoutConstraint.activate([
      line.topAnchor.constraint(equalTo: topAnchor),
      line.bottomAnchor.constraint(equalTo: bottomAnchor),
      line.leadingAnchor.constraint(equalTo: leadingAnchor),
    ])
    // Under the floating row's button widths (999): a line wider than the room overflows the pill, which clips it,
    // instead of squeezing the buttons.
    let pin = line.trailingAnchor.constraint(equalTo: trailingAnchor)
    pin.priority = .required - 2
    trailingPins[ObjectIdentifier(line)] = pin
    line.fit(.pill)
    line.limit(lineRoom)
    fitWidth()
  }

  /// The room the lines fit to: the narrow pill's, none while wide.
  private var lineRoom: CGFloat? { expansion.isExpanded ? nil : narrowRoom }

  private func limitLines() {
    let room = lineRoom
    for case let line as FieldStatusLine in subviews { line.limit(room) }
  }

  /// A hidden line keeps its own width: pinning it too would hold the pill as wide as the widest line.
  private func fitWidth() {
    var pins: [ObjectIdentifier: NSLayoutConstraint] = [:]
    for case let line as FieldStatusLine in subviews {
      guard let pin = trailingPins[ObjectIdentifier(line)] else { continue }
      pins[ObjectIdentifier(line)] = pin
      if pin.isActive == line.isHidden { pin.isActive = !line.isHidden }
    }
    trailingPins = pins
  }

  /// The line the pill shows now; `nil` hides it. A line of another kind and a line that goes away narrow it.
  func show(_ line: ActivityBand.Line?) {
    let shown = line != nil
    if isShowing != shown {
      isShowing = shown
      let fade = { self.alpha = shown ? 1 : 0 }
      if window != nil, !reduceMotion() {
        UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: fade)
      } else {
        fade()
      }
    }
    fitWidth()
    let was = expansion.isExpanded
    expansion.show(line)
    applyExpansion(from: was)
  }

  /// A tap on the pill (its gesture; tests call it).
  @objc func takeTap() {
    let was = expansion.isExpanded
    expansion.tap(now: now())
    applyExpansion(from: was)
  }

  /// The end of the hold: the pill narrows.
  private func collapseDue() {
    let was = expansion.isExpanded
    expansion.tick(now: now())
    applyExpansion(from: was)
  }

  /// Swaps the narrow and the wide widths with a short move (none with Reduce Motion or off screen) and keeps the
  /// narrowing timer in step with the model.
  private func applyExpansion(from was: Bool) {
    scheduleCollapse()
    let expanded = expansion.isExpanded
    guard expanded != was else { return }
    let host = superview?.superview
    let animated = window != nil && !reduceMotion()
    if animated { host?.layoutIfNeeded() }
    NSLayoutConstraint.deactivate(expanded ? narrow : wide)
    NSLayoutConstraint.activate(expanded ? wide : narrow)
    limitLines()
    onExpansionChange?(expanded)
    guard animated else { return }
    // Touches pass during the move: a second tap may come before it ends, and the pill on screen covers the buttons
    // under it until then (``point(inside:with:)``).
    UIView.animate(
      withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]
    ) {
      host?.layoutIfNeeded()
    }
  }

  /// One timer at the moment the model names, in the common run loop modes (a drag of the transcript must not hold a
  /// wide pill open). Off screen none: the model keeps the moment and the return to the window arms it.
  private func scheduleCollapse() {
    collapseTimer?.invalidate()
    collapseTimer = nil
    guard window != nil, let moment = expansion.collapseAt else { return }
    let timer = Timer(timeInterval: max(0, moment.timeIntervalSince(now())), repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.collapseDue() }
    }
    RunLoop.main.add(timer, forMode: .common)
    collapseTimer = timer
  }

  /// Off screen no timer runs; back on screen a wide pill gets its hold's end again (at once when it has passed), so
  /// it never stays wide over the buttons.
  override func didMoveToWindow() {
    super.didMoveToWindow()
    scheduleCollapse()
  }
}
#endif
