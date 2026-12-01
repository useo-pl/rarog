import CoreGraphics

// Whether list rows stand under the list's header block and under its footer. Pure numbers from the scroll geometry,
// tested on macOS (`ListEdgeStateTests`); the surfaces that read it: `Views/List/ListEdgeSurface.swift`. Owner: list.

/// The two edge flags of the session list. The header block (navigation bar band and filter row) and the footer are
/// solid while nothing is under them and turn to glass while rows pass beneath (`PaletteTokens.ListEdge`): the header
/// once the list is scrolled up, the footer while more rows wait below. The same geometry as the jump pills read
/// (`ListJumpPill.Viewport`), with nothing counted: a flag flips only when an edge starts or stops covering rows.
public struct ListEdgeState: Sendable, Equatable {
  /// Rows hidden under the header block.
  public var contentAbove: Bool
  /// Rows hidden under the footer.
  public var contentBelow: Bool

  /// Rows count as under an edge once more than this many points of them are hidden there; less is measurement noise.
  /// Rubber-band overscroll hides nothing.
  public static let threshold: CGFloat = 2

  public init(contentAbove: Bool = false, contentBelow: Bool = false) {
    self.contentAbove = contentAbove
    self.contentBelow = contentBelow
  }

  public init(_ viewport: ListJumpPill.Viewport) {
    contentAbove = viewport.visibleTop > Self.threshold
    contentBelow = viewport.contentHeight - viewport.visibleBottom > Self.threshold
  }
}
