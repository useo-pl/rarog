import CoreGraphics
#if os(iOS)
import SwiftUI
import UIKit
#endif

// Capsule segments with one plate that slides under the chosen segment. The columns come from one pure function
// (`CapsuleSegments.Geometry`), so the drawing, the plate and the tests agree on where each segment stands.
// Accessibility comes from a system segmented picker in `.accessibilityRepresentation`: VoiceOver, Full Keyboard
// Access and XCUITest see a segmented control with one button per segment; the identifier is set by the caller.
// Owner: shared look.

enum CapsuleSegments {
  /// Where the segments stand inside the track.
  struct Geometry: Sendable {
    /// The gap between two columns.
    static let gap: CGFloat = 2

    let size: ControlMetrics.Segment
    /// Room on each side of a title inside its column.
    let labelPadding: CGFloat

    init(size: ControlMetrics.Segment) {
      self.size = size
      labelPadding = size.height >= ControlMetrics.Segment.regular.height ? 12 : 10
    }

    /// How far above and below the drawn track a tap still chooses a column, so a small control keeps the 44 pt
    /// touch target (`ControlMetrics.slack(for:)`); zero for the regular size, whose track is the target.
    var tapOutset: CGFloat { ControlMetrics.slack(for: size.height) }

    /// The width the control asks for when nothing proposes one: every column as wide as the widest title, so the
    /// plate is the same size under each segment and no title is cut.
    func idealWidth(titles: [CGFloat]) -> CGFloat {
      guard let widest = titles.max() else { return 2 * size.inset }
      let count = CGFloat(titles.count)
      return count * (widest + 2 * labelPadding) + (count - 1) * Self.gap + 2 * size.inset
    }

    /// The columns of `count` segments in a control of `bounds`: equal shares of the track inside its inset.
    func slots(count: Int, in bounds: CGSize) -> [CGRect] {
      guard count > 0 else { return [] }
      let room = max(0, bounds.width - 2 * size.inset - CGFloat(count - 1) * Self.gap)
      let column = room / CGFloat(count)
      let height = max(0, bounds.height - 2 * size.inset)
      return (0..<count).map { index in
        CGRect(x: size.inset + CGFloat(index) * (column + Self.gap), y: size.inset, width: column, height: height)
      }
    }

    /// The plate under segment `selected`; a choice past the last segment stays on the last one.
    func plate(selected: Int, count: Int, in bounds: CGSize) -> CGRect {
      let slots = slots(count: count, in: bounds)
      guard !slots.isEmpty else { return .zero }
      return slots[min(max(selected, 0), slots.count - 1)]
    }
  }

  /// The segment of `value`; a value outside the options puts the plate under the first segment.
  static func index<Value: Equatable>(of value: Value, in options: [Value]) -> Int {
    options.firstIndex(of: value) ?? 0
  }
}

#if os(iOS)
/// The plate and the label of a chosen segment that stands out from the neutral plate (the Auto mode of New Session).
struct SegmentTint {
  let plate: UIColor
  let ink: UIColor
}

/// Segments that pick one of `options`. The plate slides under the chosen segment (`Motion.Move.segmentPlate`) and
/// stops moving under Reduce Motion; a tap, VoiceOver and the keyboard all change the same binding, so the plate
/// follows every way of choosing. The width follows the proposal; with none (`fixedSize()`) it follows the widest
/// title.
struct CapsuleSegmented<Value: Hashable>: View {
  let label: String
  @Binding var selection: Value
  let options: [Value]
  let size: ControlMetrics.Segment
  let ground: ControlGround
  let title: (Value) -> String
  /// Replaces the system's Reduce Motion setting when set; `nil` reads the setting.
  let reduceMotion: Bool?
  /// The plate and label of the chosen segment when it is this value; `nil` keeps the neutral plate and `text`.
  let tint: (Value) -> SegmentTint?

  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  /// The drawn control's size: the representation takes it, so each of its buttons stands over its drawn segment.
  @State private var drawnSize: CGSize = .zero

  init(
    _ label: String, selection: Binding<Value>, options: [Value], size: ControlMetrics.Segment = .regular,
    ground: ControlGround, reduceMotion: Bool? = nil, tint: @escaping (Value) -> SegmentTint? = { _ in nil },
    title: @escaping (Value) -> String
  ) {
    self.label = label
    _selection = selection
    self.options = options
    self.size = size
    self.ground = ground
    self.reduceMotion = reduceMotion
    self.tint = tint
    self.title = title
  }

  private var selectedIndex: Int { CapsuleSegments.index(of: selection, in: options) }

  private var font: AppFont {
    size.height >= ControlMetrics.Segment.regular.height ? .subheadline.weight(.semibold) : .caption.weight(.semibold)
  }

  var body: some View {
    let selected = selectedIndex
    let geometry = CapsuleSegments.Geometry(size: size)
    let chosenTint = tint(selection)
    SegmentColumns(geometry: geometry, selected: selected) {
      Capsule()
        .fill(Color(uiColor: chosenTint?.plate ?? ground.segmentPlate))
        .selectedRim()
      ForEach(Array(options.enumerated()), id: \.offset) { index, value in
        Text(title(value))
          .appFont(font)
          .lineLimit(1)
          .foregroundStyle(Color(uiColor: index == selected ? chosenTint?.ink ?? Palette.text : Palette.muted))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .contentShape(VerticalOutset(outset: geometry.tapOutset))
          // A gesture, not a `Button`: in a `Form` row every button of the row fires on a tap anywhere in it.
          .onTapGesture { selection = value }
      }
    }
    .background(Capsule().fill(Color(uiColor: ground.rest)))
    .animation(Motion.animation(for: .segmentPlate, reduceMotion: reduceMotion ?? systemReduceMotion), value: selection)
    .onGeometryChange(for: CGSize.self) { $0.size } action: { drawnSize = $0 }
    .accessibilityRepresentation {
      Picker(label, selection: $selection) {
        ForEach(Array(options.enumerated()), id: \.offset) { _, value in Text(title(value)).tag(value) }
      }
      .pickerStyle(.segmented)
      .padding(.horizontal, size.inset)
      .frame(width: drawnSize.width, height: drawnSize.height)
    }
    // The picker's own label does not reach the control's element; the label is set here, from the same parameter.
    .accessibilityLabel(label)
  }
}

/// A column's tap shape: its own width, taller than the track by `outset` above and below, so columns never
/// overlap and a small control still answers a finger 44 pt tall.
private struct VerticalOutset: Shape {
  let outset: CGFloat

  func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: -outset)) }
}

/// Places the plate (the first subview) under the chosen column and each title in its column.
private struct SegmentColumns: Layout {
  let geometry: CapsuleSegments.Geometry
  let selected: Int

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let titles = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
    let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
    let width = proposed ?? geometry.idealWidth(titles: titles.map(\.width))
    // Large text grows the control; the plate keeps its inset and grows with it.
    let tallest = titles.map(\.height).max() ?? 0
    let height = max(geometry.size.height, tallest + 2 * geometry.size.inset + geometry.labelPadding)
    return CGSize(width: width, height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let plate = subviews.first else { return }
    let count = subviews.count - 1
    let frame = geometry.plate(selected: selected, count: count, in: bounds.size)
    plate.place(
      at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
    for (slot, title) in zip(geometry.slots(count: count, in: bounds.size), subviews.dropFirst()) {
      // The whole height of the control is the title's touch target, not only the plate's.
      title.place(
        at: CGPoint(x: bounds.minX + slot.minX, y: bounds.minY),
        proposal: ProposedViewSize(width: slot.width, height: bounds.height))
    }
  }
}

#endif
