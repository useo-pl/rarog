#if os(iOS)
import RarogCore
import UIKit

// The Google Vertex mark of the message field: the outline in the mark's color and the label on its top trailing
// corner. Off Vertex the field is closed, so the outline is dashed like every disabled field's, in amber, and the
// warning card stands over it (`Session/Cards/VertexWarningCard`). Without a mark the field looks as it does in any
// session. The label takes room of its own: the card's content starts under it, so it covers neither the message nor
// the activity row at any text size. Owner: Google Vertex.
extension ComposerView {
  /// The card's top to its first line, without a mark.
  static let contentTopGap: CGFloat = 4
  /// The label's trailing edge from the card's, past the bend of its corner.
  private static let badgeInset: CGFloat = 20
  /// Air between the label and what stands under and over it.
  private static let badgeGap: CGFloat = 2
  private static let outlineWidth: CGFloat = 1.5

  /// `build`: over the card, outside it, because every view inside the card shapes the scroll edge under it.
  func installVertexBadge() {
    vertexBadge.isHidden = true
    vertexBadge.translatesAutoresizingMaskIntoConstraints = false
    insertSubview(vertexBadge, aboveSubview: card)
    NSLayoutConstraint.activate([
      vertexBadge.centerYAnchor.constraint(equalTo: card.topAnchor),
      vertexBadge.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Self.badgeInset),
      vertexBadge.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: Self.badgeInset),
    ])
  }

  /// The label, the room for it over and in the card, the outline and what VoiceOver reads. Also after a step of the
  /// text size, because the room follows the label's height.
  func applyVertexMark() {
    vertexBadge.show(vertexMark)
    let half = vertexMark == nil ? 0 : ceil(vertexBadge.intrinsicContentSize.height / 2) + Self.badgeGap
    contentTop.constant = max(Self.contentTopGap, half)
    cardAtTop.constant = half
    cardUnderRow.constant = max(ComposerFloatingRow.gap, half)
    applyFieldLabel()
    applyEditable()
    setNeedsLayout()
  }

  func applyFieldLabel() {
    textView.accessibilityLabel = ComposerModel.fieldLabel(placeholder: placeholderText, vertex: vertexMark)
  }

  /// Dashes say "disabled" (reserved for a closed field, `docs/design.md`); the mark gives the color.
  func applyOutline() {
    surface.showsEdge = isEditable && vertexMark == nil
    outline.lineDashPattern = isEditable ? nil : [5, 4]
    outline.lineWidth = vertexMark == nil ? 1 : Self.outlineWidth
    let color: UIColor? =
      switch vertexMark {
      case .vertex: Palette.vertexEdge
      case .notRunning: Palette.wait
      case nil: isEditable ? nil : Palette.muted2
      }
    outline.strokeColor = color?.resolvedColor(with: traitCollection).cgColor
    placeOutline()
  }

  func placeOutline() {
    let inset = outline.lineWidth / 2
    outline.frame = card.bounds
    outline.path = UIBezierPath(
      roundedRect: card.bounds.insetBy(dx: inset, dy: inset), cornerRadius: Self.cardRadius - inset).cgPath
  }
}

/// The label on the field's outline: a capsule with an opaque ground, so the outline does not run through the word.
/// VoiceOver hears the word with the field (`ComposerView.applyFieldLabel`).
final class VertexBadge: UIView {
  private let label = UILabel()
  private static let side: CGFloat = 8
  private static let lead: CGFloat = 1

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    label.isAccessibilityElement = false
    label.accessibilityIdentifier = "composer.vertexMark"
    addSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  func show(_ mark: VertexMark?) {
    isHidden = mark == nil
    guard let mark else { return }
    label.text = UICopy.vertexMark(mark)
    label.font = Fonts.mono(.caption1, weight: .medium, traits: traitCollection)
    label.textColor = mark == .vertex ? Palette.linkInk : Palette.wait
    backgroundColor = mark == .vertex ? Palette.vertexFill : Palette.vertexOffFill
    invalidateIntrinsicContentSize()
    setNeedsLayout()
  }

  override var intrinsicContentSize: CGSize {
    let text = label.intrinsicContentSize
    return CGSize(width: ceil(text.width) + 2 * Self.side, height: ceil(text.height) + 2 * Self.lead)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
    label.frame = bounds.insetBy(dx: Self.side, dy: Self.lead)
  }
}
#endif
