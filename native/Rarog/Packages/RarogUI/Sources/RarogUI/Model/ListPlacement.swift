import CoreGraphics

// Where the session list stands for the window the split view measures: a screen of the stack, a column beside the
// screen, or a drawer over it. A phone whose window is regular in both size classes and too narrow for the list beside
// a readable transcript (an unfolded foldable in portrait) gets the drawer: the session takes the whole width and
// the list opens over it from the header's toggle. Logic without SwiftUI, tested on macOS. Owner: app shell.

/// Where the list stands (`RarogNavigation.listPlacement`).
public enum ListPlacement: Sendable, Equatable {
  /// A compact width: the split view collapsed to a stack, the list a screen of its own.
  case stack
  /// The list beside the screen in its own column (an iPad, a phone in landscape, an unfolded foldable in landscape).
  case column
  /// A phone at a regular width and height too narrow for the column: the list is a drawer over the open screen, and
  /// with no screen open it fills the window, as in the stack.
  case drawer

  /// The narrowest list column the split view lays out on a large phone.
  public static let listMinWidth: CGFloat = 280

  /// Below this split view width a phone at regular size classes gets the drawer: the list's column and the narrowest
  /// readable transcript do not both fit.
  public static var drawerBelowWidth: CGFloat { CGFloat(InspectorModel.transcriptMinWidth) + listMinWidth }

  /// The placement for the window: `phone` the device idiom, the size classes as the window reports them, `width` the
  /// width the split view measures (0 before the first measurement: the column, as before the drawer existed).
  public static func of(phone: Bool, compactWidth: Bool, compactHeight: Bool, width: CGFloat) -> ListPlacement {
    if compactWidth { return .stack }
    guard phone, !compactHeight, width > 0 else { return .column }
    return width < drawerBelowWidth ? .drawer : .column
  }
}

/// The drawer's width: the list column's ideal width, leaving a strip of the session to tap the drawer closed.
enum ListDrawerMetrics {
  /// The strip of the session that stays uncovered beside the open drawer.
  static let sessionStrip: CGFloat = 64

  static func width(window: CGFloat, ideal: CGFloat) -> CGFloat {
    max(0, min(ideal, window - sessionStrip))
  }

  /// How far left of its place the closed drawer waits: its width, the box's screen inset and the reach of the box's
  /// shadow, so nothing of it shows at the leading edge while it waits opaque.
  static func hiddenOffset(width: CGFloat) -> CGFloat {
    -(width + ControlMetrics.Box.screenInset + CGFloat(PaletteTokens.BoxRim.shadowBlur))
  }

  /// The drawer's opacity: whole while it stands, slides and waits off screen, so a close slides the whole box out
  /// as the column does. Under Reduce Motion it does not slide, so it fades out instead.
  static func opacity(shown: Bool, pulled: Bool, reduceMotion: Bool) -> Double {
    shown || pulled || !reduceMotion ? 1 : 0
  }
}

/// The badge on the session header's list toggle while the list is a closed drawer (an open list shows the counts
/// itself): a grey capsule hanging on the toggle's top right corner with up to three counts, each after a dot in its
/// state's colour, in this order: unread results (blue), sessions that need the owner (amber), working sessions
/// (green). A zero hides its dot and number; all three zero leave the toggle plain.
enum ListToggleBadge {
  /// Above this a count reads "99+".
  static let cap = 99

  /// One count of the capsule.
  enum Kind: CaseIterable, Equatable {
    /// A fresh result the owner has not opened (`ListFilter.unread`).
    case finished
    /// A session waiting for the owner (`ListFilter.needsYou`).
    case waiting
    /// A session at work (`ListFilter.working`).
    case working
  }

  /// The three counts as the list's filter counts them.
  struct Counts: Equatable {
    var finished = 0
    var waiting = 0
    var working = 0

    func count(_ kind: Kind) -> Int {
      switch kind {
      case .finished: finished
      case .waiting: waiting
      case .working: working
      }
    }
  }

  /// A count the capsule shows: its kind, its number and the number's text.
  struct Part: Equatable {
    let kind: Kind
    let count: Int
    let text: String
  }

  /// The counts on the capsule, in order, zeros left out; empty = no capsule (also on the column, on the stack and
  /// over the open drawer).
  static func parts(_ counts: Counts, placement: ListPlacement, listHidden: Bool) -> [Part] {
    guard placement == .drawer, listHidden else { return [] }
    return Kind.allCases.compactMap { kind in
      let count = counts.count(kind)
      return count > 0 ? Part(kind: kind, count: count, text: text(count)) : nil
    }
  }

  /// A count's text: the number, "99+" above the cap.
  static func text(_ count: Int) -> String {
    count > cap ? "\(cap)+" : "\(count)"
  }

  // MARK: - Where the capsule hangs

  /// How far the capsule reaches past the circle's trailing edge at the least: a narrow capsule ends there, as the
  /// app's count badges do.
  static let reach: CGFloat = 4
  /// The capsule's leading edge never stands further left than this from the circle's leading edge, so the glyph
  /// stays clear; a wider capsule grows to the right instead.
  static let leadingLimit: CGFloat = 26

  /// The capsule's leading edge from the circle's leading edge, for a circle `circle` wide.
  static func leading(width: CGFloat, circle: CGFloat) -> CGFloat {
    max(leadingLimit, circle + reach - width)
  }

  /// How far the capsule stands past the circle's trailing edge: the room the title gives up beside the toggle.
  /// No capsule (width 0) = none.
  static func overhang(width: CGFloat, circle: CGFloat) -> CGFloat {
    guard width > 0 else { return 0 }
    return leading(width: width, circle: circle) + width - circle
  }
}

/// The swipe from the left edge that pulls the closed drawer out under the finger.
enum ListDrawerPull {
  /// A pull at least this long opens the drawer when the finger lifts; a shorter one springs back.
  static var opens: CGFloat { 40 }

  /// How far the drawer stands out for a finger `translation` from the edge: never past its own `width`, never back
  /// past the edge.
  static func reveal(translation: CGFloat, width: CGFloat) -> CGFloat {
    min(max(0, translation), width)
  }

  /// Whether the drawer opens when the finger lifts after `translation`.
  static func opensOnRelease(translation: CGFloat) -> Bool {
    translation >= opens
  }
}
