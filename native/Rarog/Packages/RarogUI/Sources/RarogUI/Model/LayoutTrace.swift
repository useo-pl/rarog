import CoreGraphics

// The window layout line in `client.log`: what a report from a device needs to tell why the session header lost an
// item (the session column's bar beside the status bar, the list beside it, the size classes). Sizes and size classes
// only, no content. The app writes it at every layout change through `LayoutTraceProbe` on the foreground budget, and
// `LayoutTraceGate` keeps one line per distinct layout. Owner: app shell.

/// One measurement of the window layout.
struct LayoutTrace: Equatable {
  enum Idiom: String {
    case phone, pad, mac, unknown
  }

  enum SizeClass: String {
    case compact, regular, unknown
  }

  /// The list column: beside the session with its width, collapsed beside it, or a screen of the stack. Where the list
  /// is a drawer (`ListPlacement.drawer`): the open drawer with its width, or the list over the whole window with no
  /// screen open; a closed drawer is `hidden`.
  enum List: Equatable {
    case beside(CGFloat)
    case hidden
    case stack
    case drawer(CGFloat)
    case full
  }

  struct Insets: Equatable {
    var top: CGFloat
    var leading: CGFloat
    var bottom: CGFloat
    var trailing: CGFloat
  }

  var idiom: Idiom
  var horizontal: SizeClass
  var vertical: SizeClass
  var window: CGSize
  /// The width the split view itself measures (`MainSplitView`), inside the side safe area: the width the layout
  /// rules read.
  var split: CGFloat
  var list: List
  /// The width of the session column's navigation bar; `nil` when no session column stands.
  var bar: CGFloat?
  var statusBar: CGRect
  var safeArea: Insets

  /// "layout: phone h=regular v=regular window=734x902 split=734 list=320 bar=414 status=0,0,734x54
  /// safe=54,0,34,0" on one line: whole points, the safe area as top, leading, bottom, trailing.
  var line: String {
    let list =
      switch list {
      case let .beside(width): Self.points(width)
      case .hidden: "hidden"
      case .stack: "stack"
      case let .drawer(width): "drawer\(Self.points(width))"
      case .full: "full"
      }
    let status = statusBar
    let safe = [safeArea.top, safeArea.leading, safeArea.bottom, safeArea.trailing].map(Self.points)
    return "layout: \(idiom.rawValue) h=\(horizontal.rawValue) v=\(vertical.rawValue)"
      + " window=\(Self.points(window.width))x\(Self.points(window.height)) split=\(Self.points(split))"
      + " list=\(list)"
      + " bar=\(bar.map(Self.points) ?? "?")"
      + " status=\(Self.points(status.minX)),\(Self.points(status.minY)),"
      + "\(Self.points(status.width))x\(Self.points(status.height))"
      + " safe=\(safe.joined(separator: ","))"
  }

  private static func points(_ value: CGFloat) -> String {
    value.isFinite ? String(Int(value.rounded())) : "?"
  }
}

/// Passes a layout line only when it differs from the last one passed: a redraw with the same layout writes nothing.
struct LayoutTraceGate {
  private var last: String?

  mutating func admit(_ line: String) -> String? {
    guard line != last else { return nil }
    last = line
    return line
  }
}
