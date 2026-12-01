#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The filter segments over the session list: All · Needs You · Working · Unread as glyphs with their counts.
// Membership and counts come from the core (`ListFilter`), the chosen segment from the navigation
// (`Navigation+ListFilter.swift`); the container (`SessionListView`) puts the row in its top inset, beside the Inbox
// button. Owner: list.

/// One capsule track of segments under the navigation bar and the banners, a flat control on the list's ground: the
/// track in the control fill (`ground.rest`), the chosen segment on a plate in the selected fill (`ground.selected`)
/// with the selection rim, like every segmented control, no glass. It stands from the first frame: on the skeleton and
/// on an empty list the segments are disabled and the counts muted, so the list appearing does not change the top
/// inset. The segments share the track's width inside its 4 pt inset and 2 pt gaps (`ListFilterSegmentWidths`), so
/// the plate is one segment of the track and the row fits without scrolling; it scrolls sideways only when even the
/// glyphs do not fit, and never truncates.
struct ListFilterBar: View {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The ground the row stands on: the box beside a session, the column while the list stands alone.
  var ground: ControlGround = .box
  /// The row's width, measured; the segments spread over it when they fit.
  @State private var width: CGFloat = 0

  var body: some View {
    let state = store.state
    let ready = state.sessionsLoaded && !state.sessions.isEmpty
    // One scroll view at every text size: equal segments across the column when they fit, so it does not scroll;
    // only when even the glyphs do not fit (the largest accessibility sizes in a narrow column) the row scrolls
    // sideways instead of truncating. Not `ViewThatFits`: swapping the view on a text size change made the Dynamic
    // Type audit see the counts as partially unsupported.
    ScrollView(.horizontal) { segments(state, ready: ready) }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(UICopy.listFilterGroup)
      .accessibilityIdentifier("list.filter")
  }

  private func segments(_ state: AppState, ready: Bool) -> some View {
    FilterSegmentsLayout(available: width) {
      ForEach(ListFilter.allCases, id: \.self) { filter in
        segment(filter, count: state.listFilterCount(filter), ready: ready)
      }
    }
    .background(Capsule().fill(Color(uiColor: ground.rest)))
  }

  /// The gap between the track's edge and a segment's plate. The segment's target includes it above and below.
  static let trackInset = ListFilterSegmentWidths.inset
  /// The plate's height; with the inset above and below the track and every target are 44 pt tall.
  static let plateHeight = ControlMetrics.Segment.regular.plate
  /// The row's distance from the column's sides and from the navigation bar above it.
  static let glassEdge: CGFloat = 12

  /// A segment is its glyph and its count; the word is what VoiceOver says and what the pointer shows in the app's
  /// own tip (`pointerTip`: the system `help` does not show on an iPad). Words did not fit the column without
  /// scrolling. Under the pointer a segment gets the hover fill without a rim, so hover never reads as the choice,
  /// and its glyph lights to full text ink.
  private func segment(_ filter: ListFilter, count: Int, ready: Bool) -> some View {
    RarogHoverReader(enabled: ready) { hovered in
      segmentButton(filter, count: count, ready: ready, hovered: hovered)
    }
  }

  private func segmentButton(_ filter: ListFilter, count: Int, ready: Bool, hovered: Bool) -> some View {
    let active = navigation.listFilter == filter
    let lit = active || hovered
    let label = UICopy.listFilterLabel(filter)
    return Button {
      navigation.selectListFilter(filter, state: store.state)
    } label: {
      HStack(spacing: 5) {
        Image(systemName: Self.glyph(filter))
          .foregroundStyle(Color(uiColor: ready ? (lit ? Palette.text : Palette.muted) : Palette.muted2))
        Text(count, format: .number)
          .appFont(.subheadline.monospacedDigit())
          .foregroundStyle(Color(uiColor: Self.countInk(filter, count: count, ready: ready, lit: lit)))
      }
      .appFont(.subheadline.weight(active ? .semibold : .regular))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: Self.plateHeight)
      .background {
        if active {
          Capsule().fill(Color(uiColor: ground.selected)).selectedRim()
        } else if hovered {
          Capsule().fill(Color(uiColor: Palette.hoverFill))
        }
      }
      .padding(.vertical, Self.trackInset)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!ready)
    .pointerTip(label)
    .accessibilityLabel(label)
    .accessibilityValue(Text(count, format: .number))
    .accessibilityAddTraits(active ? .isSelected : [])
    .accessibilityIdentifier("list.filter.\(filter.rawValue)")
  }

  /// The segment's glyph: a list for All, a speech bubble with a question for the sessions that ask the human, a bolt
  /// for work and a check for a result handed over.
  static func glyph(_ filter: ListFilter) -> String {
    switch filter {
    case .all: "list.bullet"
    case .needsYou: "questionmark.bubble"
    case .working: "bolt"
    case .unread: "checkmark"
    }
  }

  /// How far the top inset (banners and this row) rises under the navigation bar: the bar leaves empty space under
  /// the title; a larger rise put the row against the bar. The container applies it to the whole inset, never to
  /// this row alone: the row is opaque and would cover the bottom of a banner over it.
  static let rise: CGFloat = 4

  /// The count's ink: Needs You in amber (`filterCountWait`) and Unread in blue (`filterCountUnread`) while they count
  /// something; otherwise the glyph's ink, `muted` at rest and `text` on the plate or under the pointer (`lit`).
  /// The skeleton and an empty list are muted (`muted2`, disabled).
  static func countInk(_ filter: ListFilter, count: Int, ready: Bool, lit: Bool = false) -> UIColor {
    guard ready else { return Palette.muted2 }
    switch filter {
    case .needsYou where count > 0: return Palette.filterCountWait
    case .unread where count > 0: return Palette.filterCountUnread
    default: return lit ? Palette.text : Palette.muted
    }
  }
}

/// The segments in one track at the widths and places of `ListFilterSegmentWidths`: spread over `available` when
/// they fit, at their own widths when they do not (the scroll view around them then scrolls).
private struct FilterSegmentsLayout: Layout {
  let available: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    return CGSize(width: ListFilterSegmentWidths.trackWidth(widths(subviews)), height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let widths = widths(subviews)
    for ((subview, width), x) in zip(zip(subviews, widths), ListFilterSegmentWidths.origins(widths)) {
      subview.place(
        at: CGPoint(x: bounds.minX + x, y: bounds.minY), anchor: .topLeading,
        proposal: ProposedViewSize(width: width, height: bounds.height))
    }
  }

  private func widths(_ subviews: Subviews) -> [CGFloat] {
    ListFilterSegmentWidths.widths(ideal: subviews.map { $0.sizeThatFits(.unspecified).width }, available: available)
  }
}

extension Palette {
  /// The Needs You count on the filter row.
  static let filterCountWait = Palette.dynamic(PaletteTokens.filterCountWait)
  /// The Unread count on the filter row.
  static let filterCountUnread = Palette.dynamic(PaletteTokens.filterCountUnread)
}
#endif
