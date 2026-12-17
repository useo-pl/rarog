import CoreGraphics

// Where the session list stands for the window the split view measures: a column beside the screen, or a drawer over
// it. Every compact width (a phone in either orientation, a folded foldable, a narrow iPad window) and a phone whose
// window is regular in both size classes but too narrow for the list beside a readable transcript (an unfolded
// foldable in portrait) get the drawer: the session takes the whole width and the list opens over it from the header's
// toggle. Logic without SwiftUI, tested on macOS. Owner: app shell.

/// Where the list stands (`RarogNavigation.listPlacement`).
public enum ListPlacement: Sendable, Equatable {
  /// The list beside the screen in its own column (an iPad, a phone in landscape, an unfolded foldable in landscape).
  case column
  /// A compact width, or a phone at a regular width and height too narrow for the column: the list is a drawer over
  /// the open screen, and with no screen open it fills the window.
  case drawer

  /// The narrowest list column the split view lays out on a large phone.
  public static let listMinWidth: CGFloat = 280

  /// Below this split view width a phone at regular size classes gets the drawer: the list's column and the narrowest
  /// readable transcript do not both fit.
  public static var drawerBelowWidth: CGFloat { CGFloat(InspectorModel.transcriptMinWidth) + listMinWidth }

  /// The placement for the window: `phone` the device idiom, the size classes as the window reports them, `width` the
  /// width the split view measures (0 before the first measurement: the column at a regular width, as before the
  /// drawer existed). A compact width is a drawer on any device: the split view stays collapsed with the screen on
  /// top, and the list opens over it.
  public static func of(phone: Bool, compactWidth: Bool, compactHeight: Bool, width: CGFloat) -> ListPlacement {
    if compactWidth { return .drawer }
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

/// Where the list drawer stands as drawn: open over a screen or not, filling the window, its place across and the dim's
/// opacity.
struct ListDrawerDrawn: Equatable {
  let open: Bool
  let full: Bool
  /// A finger holds the drawer: a swipe pulls it, or a drag on the open drawer pushes it.
  let held: Bool
  let offset: CGFloat
  let dim: Double

  /// The slide that carries the drawer from here to `new` on screen when the open state flips with no lift waiting
  /// for it (`ListDrawer`): what the place and the dim jump by at once. `nil` = nothing slides: no flip, the list
  /// filling the window on either side, Reduce Motion, a flip that lands where the drawer already stands (the one a
  /// lift asked for, its own slide having put the drawer there), or a finger holding the drawer as it flips (a gesture
  /// that took the drawer over from a lift's slide runs that lift's flip first, and the finger moves the drawer on).
  func slide(to new: ListDrawerDrawn, reduceMotion: Bool) -> (box: CGFloat, dim: Double)? {
    guard open != new.open, !full, !new.full, !new.held, !reduceMotion else { return nil }
    let box = offset - new.offset
    let dim = self.dim - new.dim
    guard abs(box) > 0.5 || abs(dim) > 0.001 else { return nil }
    return (box, dim)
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

  /// The counts on the capsule, in order, zeros left out; empty = no capsule (also on the column and over the open
  /// drawer).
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

  // MARK: - Giving way to the bar's row

  /// The capsule's padding on each side, and the space between two of its counts (`ListToggleBadgeCapsule`).
  static let capsuleInset: CGFloat = 6
  static let partSpacing: CGFloat = 6

  /// The order the counts leave the capsule when the bar's row runs short: the working sessions first, then the
  /// unread results; the sessions that need the owner last.
  static let givesWay: [Kind] = [.working, .finished, .waiting]

  /// The capsule's width for `parts`, each count with its dot `partWidth` wide; no parts = no capsule (0).
  static func width(_ parts: [Part], partWidth: (Part) -> CGFloat) -> CGFloat {
    guard !parts.isEmpty else { return 0 }
    return 2 * capsuleInset + parts.map(partWidth).reduce(0, +) + CGFloat(parts.count - 1) * partSpacing
  }

  /// The counts the capsule shows where it may hang at most `room` past the circle (the title's ceiling without a
  /// capsule,
  /// ``HeaderMetrics/headerTitleMaxWidth(compact:columnWidth:toggle:icons:closeArmed:badgeOverhang:verticalBar:)``;
  /// `nil` = no limit): `parts` less the counts that give way, in ``givesWay`` order, until it fits. None left = the
  /// plain circle. The capsule gives way before the icons of the right corner, which the bar would hide in its
  /// overflow "⋯".
  static func fitting(
    _ parts: [Part], room: CGFloat?, circle: CGFloat, partWidth: (Part) -> CGFloat
  ) -> [Part] {
    guard let room else { return parts }
    var shown = parts
    for kind in givesWay where overhang(width: width(shown, partWidth: partWidth), circle: circle) > room {
      shown.removeAll { $0.kind == kind }
    }
    return shown
  }
}

/// The swipe that pulls a closed drawer out under the finger.
enum ListDrawerPull {
  /// A pull at least this long opens the drawer when the finger lifts; a shorter one springs back.
  static var opens: CGFloat { 40 }

  /// How far the drawer stands out for a finger `translation` into the window: never past its own `width`, never back
  /// past the edge.
  static func reveal(translation: CGFloat, width: CGFloat) -> CGFloat {
    min(max(0, translation), width)
  }

  /// Whether the drawer opens when the finger lifts after `translation`.
  static func opensOnRelease(translation: CGFloat) -> Bool {
    translation >= opens
  }
}

/// A drag on the open list drawer that takes it back out under the finger, leftward: the right panel's push
/// (`InspectorDrawerPush`) mirrored. Its first step settles its direction: a mostly vertical drag scrolls and never
/// moves the drawer, a horizontal one moves it by the finger's travel across from that step. A drag that starts on
/// the list's rows (`onRows`) is theirs (a row's own swipe actions, the list's scroll) and never moves the drawer, nor
/// does one that starts on a view that scrolls sideways (the drawer counts it with the rows); one that starts on the
/// dim beside it, the header, the filter row while it fits or the footer does. Lifted at least
/// ``ListDrawerPull/opens`` out, the drawer closes; shorter, it goes back to its place.
struct ListDrawerPush: Equatable {
  /// The panel's push for the mirrored drag; `nil` = a drag that started on the rows.
  private let push: InspectorDrawerPush?

  init(first translation: CGSize, onRows: Bool) {
    push = onRows ? nil : InspectorDrawerPush(first: Self.mirrored(translation))
  }

  /// The drag moves the drawer: it took the horizontal direction off the rows.
  var moves: Bool { push?.start != nil }

  /// How far out of its place, leftward, the drawer stands for the drag's `translation`, never past `travel` (off
  /// screen); `nil` = the drag does not move it.
  func offset(_ translation: CGSize, travel: CGFloat) -> CGFloat? {
    push?.offset(Self.mirrored(translation), travel: travel)
  }

  /// Whether the drawer closes when the finger lifts after `translation`; under `reduceMotion` the drawer stays in
  /// place, so the whole travel across counts.
  func closes(_ translation: CGSize, reduceMotion: Bool = false) -> Bool {
    push?.closes(Self.mirrored(translation), reduceMotion: reduceMotion) ?? false
  }

  private static func mirrored(_ translation: CGSize) -> CGSize {
    CGSize(width: -translation.width, height: translation.height)
  }
}
