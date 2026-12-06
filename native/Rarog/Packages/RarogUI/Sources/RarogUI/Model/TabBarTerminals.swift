import CoreGraphics

// What the project tab bar shows as tabs, which sessions stand behind the siblings chip and which terminals fold into
// the terminals chip; on a compact width the scrolling row's label limit, faded edges and scroll to the current tab.
// Pure, tested on macOS (`TabTokensTests`, `ProjectTabBarScrollTests`); the view is `Views/Projects/ProjectTabBar`.
// Owner: projects and tabs.

/// The bar's row: only the current session is a tab, the project's other sessions stand behind the siblings chip
/// ("●● +N", `TabSiblingsChip`). On a terminal no session is current: the project's last session keeps its tab
/// (`ProjectTabModel.kept`), so a tap goes back to it, and the other sessions stand behind the chip. On a compact
/// width the row scrolls sideways (`ProjectTabScrollRow`), so every terminal stays a tab and the kept session keeps
/// its tab whatever the width. On a regular width the row never scrolls: the terminals fold into the terminals chip
/// ("terminal glyph N") when the bar is narrower than the row in which nothing folds (`TabBarMinimums`), the current
/// terminal staying a tab, because its "×" stands in it, and the terminal invitation staying, because there is no
/// terminal yet; when even the folded row does not fit, the kept session goes behind the siblings chip too. The order
/// of every list is the bar's order, the order Cmd+1…9 counts (`RarogNavigation.stripTabs`).
struct TabBarTerminals: Equatable {
  /// The tabs in the bar's row: the current (or kept) session, then the terminals (and the invitation).
  let tabs: [ProjectTabModel]
  /// The sessions behind the siblings chip; empty = no chip.
  let siblings: [ProjectTabModel]
  /// The terminals behind the terminals chip; empty = no chip.
  let folded: [ProjectTabModel]

  /// `compact`: the row scrolls, so nothing folds and nothing gives way. `width` is the bar's measured width and
  /// `minimums` its items' smallest widths; a width of 0 (not measured yet) or no minimums fold nothing by width.
  init(_ all: [ProjectTabModel], compact: Bool, width: CGFloat = 0, minimums: TabBarMinimums? = nil) {
    let unfolded = TabBarTerminals(all, folding: false)
    if compact {
      self = unfolded
      return
    }
    // Measured on the row in which nothing folds, never on the row on screen, so the choice does not flip back.
    let narrow = minimums.map { width > 0 && $0.width(of: unfolded) > width } ?? false
    let row = narrow ? TabBarTerminals(all, folding: true) : unfolded
    // Nothing else folds, so a kept session's tab gives way when even the folded row runs past the bar: the session
    // goes back behind the siblings chip, still one tap away.
    if row.tabs.contains(where: \.kept), let minimums, width > 0, minimums.width(of: row) > width {
      self = TabBarTerminals(all.map { tab in var tab = tab; tab.kept = false; return tab }, folding: true)
    } else {
      self = row
    }
  }

  private init(_ all: [ProjectTabModel], folding: Bool) {
    let sessions = all.filter { $0.kind == .session }
    let others = all.filter { $0.kind != .session }
    let stands = { (tab: ProjectTabModel) in tab.current || tab.kept }
    siblings = sessions.filter { !stands($0) }
    let folds = { (tab: ProjectTabModel) in folding && tab.kind == .terminal && !tab.current }
    tabs = sessions.filter(stands) + others.filter { !folds($0) }
    folded = others.filter(folds)
  }

  /// The line between the sessions (the current tab and the siblings chip) and the terminals (their tabs, the
  /// invitation or their chip): only when both groups stand.
  var separator: Bool {
    let sessions = tabs.contains { $0.kind == .session } || !siblings.isEmpty
    let terminals = tabs.contains { $0.kind != .session } || !folded.isEmpty
    return sessions && terminals
  }

  /// The row scrolls sideways: at a compact width (the phone, a narrow iPad window), and on a phone at any width, so
  /// an unfolded foldable or a phone in landscape keeps every label whole beside the list instead of squeezing the
  /// tabs. An iPad at a regular width keeps the row that folds and truncates.
  static func scrolls(compactWidth: Bool, phone: Bool) -> Bool {
    compactWidth || phone
  }

  /// The longest label a tab of the scrolling row shows, in characters. The label is mono, so the limit is a width
  /// too: long enough for a session's name to read, short enough that two tabs still share a phone's bar.
  static let scrollingLabelLimit = 24

  /// A tab's label on the scrolling row: whole up to `scrollingLabelLimit` characters, past it the head and a tail
  /// ellipsis in the same number of characters. The row gives every tab its whole width, so this is the only
  /// truncation there and a label never shrinks to a bare ellipsis.
  static func scrollingLabel(_ label: String) -> String {
    guard label.count > scrollingLabelLimit else { return label }
    return String(label.prefix(scrollingLabelLimit - 1)) + "…"
  }
}

/// Where the compact bar's scrolling row stands: its offset, its width and the bar's visible width, in points. An
/// edge fades only where the row goes on past it, and the current tab comes into view by the least scroll that puts
/// it clear of the fade.
struct TabBarScroll: Equatable {
  let offset: CGFloat
  let contentWidth: CGFloat
  let viewport: CGFloat

  static let zero = TabBarScroll(offset: 0, contentWidth: 0, viewport: 0)

  /// The farthest offset: the row's end on the bar's trailing edge.
  var maxOffset: CGFloat { max(0, contentWidth - viewport) }
  /// The row goes on before the leading edge.
  var fadesLeading: Bool { offset > Self.tolerance }
  /// The row goes on past the trailing edge.
  var fadesTrailing: Bool { offset < maxOffset - Self.tolerance }

  /// The offset that brings the tab spanning `minX…maxX` (row coordinates) into view clear of a faded edge `fade`
  /// wide, or `nil` when it already stands there. The least scroll: a tab before the view puts its start just after
  /// the leading fade, a tab past it its end just before the trailing fade; a tab wider than the view keeps its start
  /// in view. The offset never passes the row's ends, where no edge fades.
  func reveal(minX: CGFloat, maxX: CGFloat, fade: CGFloat) -> CGFloat? {
    let first = offset + (fadesLeading ? fade : 0)
    let last = offset + viewport - (fadesTrailing ? fade : 0)
    let target: CGFloat
    if minX < first - Self.tolerance {
      target = minX - fade
    } else if maxX > last + Self.tolerance {
      target = min(maxX - viewport + fade, minX - fade)
    } else {
      return nil
    }
    let clamped = min(max(0, target), maxOffset)
    return abs(clamped - offset) > Self.tolerance ? clamped : nil
  }

  /// The unit anchor that scrolls the tab spanning `minX…maxX` to `offset`: a scroll to a view with a unit anchor `a`
  /// lines up the point at `a` of the view with the point at `a` of the visible bar, so the offset is
  /// `minX + a · (tab width − viewport)`. A tab as wide as the bar or wider takes its leading edge.
  func anchor(minX: CGFloat, maxX: CGFloat, offset: CGFloat) -> CGFloat {
    let room = viewport - (maxX - minX)
    guard room > Self.tolerance else { return 0 }
    return min(1, max(0, (minX - offset) / room))
  }

  private static let tolerance: CGFloat = 0.5
}

/// The smallest widths of the bar's items, in points: what each keeps when the row runs out of room and the labels
/// have truncated as far as they go. The bar folds the terminals when the row in which nothing folds needs more than
/// the bar's width, so the row never runs past the column.
struct TabBarMinimums: Equatable {
  /// A tab that is not current: its 44 pt target, down to which its frame gives up room.
  let tab: CGFloat
  /// The current tab: its label at its smallest with the room of its "×" (`currentTab(label:target:close:)`).
  let currentTab: CGFloat
  /// The siblings chip, which does not shrink.
  let siblingsChip: CGFloat
  /// The note (when it stands) and "+", which do not shrink.
  let trailing: CGFloat
  let separator: CGFloat
  /// The gap between two items of the row.
  let spacing: CGFloat
  /// The bar's two side insets together.
  let insets: CGFloat

  /// The current tab's smallest width: its label at its smallest, `label` (the parts that never shrink: the insets,
  /// the state square and, under "Differentiate Without Color", the state mark, at the text size), never under the
  /// tab's `target`, and the room `close` of its "×". A tab's frame gives up room down to its target whatever its
  /// content, and the current tab's content past that would run out of its frame over the "×".
  static func currentTab(label: CGFloat, target: CGFloat, close: CGFloat) -> CGFloat {
    max(target, label) + close
  }

  /// The smallest width of a row: its items at their minimums (a folded row's terminals chip at a tab's target), the
  /// gaps between them and the insets.
  func width(of row: TabBarTerminals) -> CGFloat {
    var items = row.tabs.map { $0.closes ? currentTab : tab }
    if !row.siblings.isEmpty { items.append(siblingsChip) }
    // The terminals chip of a folded row keeps at least a tab's target.
    if !row.folded.isEmpty { items.append(tab) }
    if row.separator { items.append(separator) }
    items.append(trailing)
    // The spacer after "+" is an item of the row too: it adds a gap, no width.
    items.append(0)
    return insets + items.reduce(0, +) + spacing * CGFloat(items.count - 1)
  }
}
