#if os(iOS)
import SwiftUI

// The compact tab bar's row that scrolls sideways. Owner: projects and tabs.

/// The current tab's frame in the scrolling row's coordinates (`space`), with its identifier.
struct TabBarCurrentFrame: Equatable {
  /// The coordinate space of the scrolling row's content, in which the bar measures the current tab.
  static let space = "tabs.row"

  let id: String
  let frame: CGRect
}

/// The tab bar's items in one row that scrolls sideways, on a compact width (the phone, a narrow window): the tabs,
/// the chip, the terminals, the note and "+" all scroll together, nothing is pinned. The first tab stands at the bar's
/// side inset at the start. An edge past which the row goes on fades (`TabBarScroll`, `TabTokens.edgeFade`); there is
/// no scroll indicator. On appear, when the current tab changes and when the bar's width changes, the row scrolls by
/// the least amount that brings the current tab with its "×" into view clear of the fade, animated after the first
/// time unless Reduce Motion, and not at all when it already stands there. The row is a plain stack, so the tabs out
/// of sight stay in the accessibility tree and VoiceOver reaches every one.
struct ProjectTabScrollRow<Content: View>: View {
  let spacing: CGFloat
  let sideInset: CGFloat
  /// The current tab's identifier, which keys the bar's animation of a change of the current tab.
  let currentId: String?
  /// The animation of that change (`ProjectTabBar.roomAnimation`; `nil` = a jump).
  let animation: Animation?
  /// The current tab and its frame, as the bar measured them; `nil` while no tab is current.
  let current: TabBarCurrentFrame?
  @ViewBuilder let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The scroll offset, which only a scroll reports (0 until the first one).
  @State private var offset: CGFloat = 0
  /// The row's width and the bar's visible width, measured on layout, also the first.
  @State private var contentWidth: CGFloat = 0
  @State private var viewport: CGFloat = 0
  /// The current tab the row last brought into view; another one scrolls again, and so does the same one after the
  /// bar's width changes.
  @State private var revealed: String?
  /// The row has brought a current tab into view once: later scrolls animate, the first one jumps.
  @State private var settled = false

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: spacing) {
          content
        }
        // Only a change of the current tab within the same row moves it: other changes switch at once.
        .animation(animation, value: currentId)
        .padding(.horizontal, sideInset)
        .coordinateSpace(.named(TabBarCurrentFrame.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
          contentWidth = width
          requestReveal(proxy)
        }
        // A row narrower than the bar stands at its leading edge.
        .frame(minWidth: viewport, alignment: .leading)
      }
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, now in offset = now }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
        // A bar that changes width (a rotation, a resized window) brings the same current tab into view again: at the
        // new width it may stand past an edge. A change of the row's own width and a scroll by the user do not.
        if viewport > 0, abs(width - viewport) > 0.5 { revealed = nil }
        viewport = width
        requestReveal(proxy)
      }
      .mask { TabBarEdgeFade(leading: scroll.fadesLeading, trailing: scroll.fadesTrailing) }
      .onChange(of: current) { requestReveal(proxy) }
      .onAppear { requestReveal(proxy) }
    }
  }

  private var scroll: TabBarScroll {
    TabBarScroll(offset: offset, contentWidth: contentWidth, viewport: viewport)
  }

  /// Schedules bringing a new current tab into view once the row has been laid out. The scroll runs after this update,
  /// so the row's width and the tab's frame are those of the same layout: a terminal tab added as the current one
  /// would otherwise scroll against the row's old, shorter width.
  private func requestReveal(_ proxy: ScrollViewProxy) {
    guard let id = current?.id, id != revealed, viewport > 0, contentWidth > 0 else { return }
    revealed = id
    Task { @MainActor in reveal(id, proxy) }
  }

  /// Scrolls the row to the offset `TabBarScroll.reveal` picks, through the tab's identifier (the bar's `.id`) and the
  /// unit anchor that lands the tab there.
  private func reveal(_ id: String, _ proxy: ScrollViewProxy) {
    let animated = settled
    settled = true
    guard let current, current.id == id else { return }
    let frame = current.frame
    guard let target = scroll.reveal(minX: frame.minX, maxX: frame.maxX, fade: TabTokens.edgeFade) else { return }
    let point = UnitPoint(x: scroll.anchor(minX: frame.minX, maxX: frame.maxX, offset: target), y: 0.5)
    let timing = animated ? Motion.timing(for: .tabPlateShort, reduceMotion: reduceMotion) : nil
    withAnimation(timing?.animation) {
      proxy.scrollTo(id, anchor: point)
    }
    guard let timing else { return }
    // A window without a scene (the UIKit tests' host) never runs an animated `scrollTo`, so a row that has not moved
    // once the animation's time has passed, with the same current tab and no scroll by the user, jumps to the tab.
    let start = offset
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(timing.delay + timing.duration + 0.1))
      guard revealed == id, abs(offset - start) < 0.5, abs(offset - target) > 0.5 else { return }
      proxy.scrollTo(id, anchor: point)
    }
  }
}

/// The mask of the scrolling row: opaque, with a gradient to clear over `TabTokens.edgeFade` at an edge past which
/// the row goes on.
private struct TabBarEdgeFade: View {
  let leading: Bool
  let trailing: Bool

  var body: some View {
    HStack(spacing: 0) {
      LinearGradient(colors: [.black.opacity(leading ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing)
        .frame(width: TabTokens.edgeFade)
      Rectangle().fill(.black)
      LinearGradient(colors: [.black, .black.opacity(trailing ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
        .frame(width: TabTokens.edgeFade)
    }
  }
}
#endif
