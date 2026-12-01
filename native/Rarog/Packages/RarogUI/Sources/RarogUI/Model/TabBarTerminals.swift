import CoreGraphics

// What the project tab bar shows as tabs, which sessions stand behind the siblings chip and which terminals fold into
// the terminals chip. Pure, tested on macOS (`TabTokensTests`); the view is `Views/Projects/ProjectTabBar`. Owner:
// projects and tabs.

/// The bar's row: only the current session is a tab, the project's other sessions stand behind the siblings chip
/// ("●● +N", `TabSiblingsChip`), so the bar never scrolls. On a terminal no session is current, and every session
/// stands behind the chip. The project's terminals fold into the terminals chip ("terminal glyph N") on a compact
/// width, and on a regular width when the bar is narrower than the row in which nothing folds
/// (`TabBarMinimums`): the current terminal stays a tab, because its "×" stands in it, and the terminal invitation
/// stays, because there is no terminal yet. The order of every list is the bar's order, the order Cmd+1…9 counts
/// (`RarogNavigation.stripTabs`).
struct TabBarTerminals: Equatable {
  /// The tabs in the bar's row: the current session, then the terminals (and the invitation).
  let tabs: [ProjectTabModel]
  /// The sessions behind the siblings chip; empty = no chip.
  let siblings: [ProjectTabModel]
  /// The terminals behind the terminals chip; empty = no chip.
  let folded: [ProjectTabModel]

  /// `width` is the bar's measured width and `minimums` its items' smallest widths; a width of 0 (not measured yet)
  /// or no minimums fold nothing by width.
  init(_ all: [ProjectTabModel], compact: Bool, width: CGFloat = 0, minimums: TabBarMinimums? = nil) {
    let unfolded = TabBarTerminals(all, folding: false)
    // Measured on the row in which nothing folds, never on the row on screen, so the choice does not flip back.
    let narrow = minimums.map { width > 0 && $0.width(of: unfolded) > width } ?? false
    self = compact || narrow ? TabBarTerminals(all, folding: true) : unfolded
  }

  private init(_ all: [ProjectTabModel], folding: Bool) {
    let sessions = all.filter { $0.kind == .session }
    let others = all.filter { $0.kind != .session }
    siblings = sessions.filter { !$0.current }
    let folds = { (tab: ProjectTabModel) in folding && tab.kind == .terminal && !tab.current }
    tabs = sessions.filter(\.current) + others.filter { !folds($0) }
    folded = others.filter(folds)
  }

  /// The line between the sessions (the current tab and the siblings chip) and the terminals (their tabs, the
  /// invitation or their chip): only when both groups stand.
  var separator: Bool {
    let sessions = tabs.contains { $0.kind == .session } || !siblings.isEmpty
    let terminals = tabs.contains { $0.kind != .session } || !folded.isEmpty
    return sessions && terminals
  }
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

  /// The smallest width of a row in which no terminal folds: its items at their minimums, the gaps between them and
  /// the insets.
  func width(of row: TabBarTerminals) -> CGFloat {
    var items = row.tabs.map { $0.closes ? currentTab : tab }
    if !row.siblings.isEmpty { items.append(siblingsChip) }
    if row.separator { items.append(separator) }
    items.append(trailing)
    // The spacer after "+" is an item of the row too: it adds a gap, no width.
    items.append(0)
    return insets + items.reduce(0, +) + spacing * CGFloat(items.count - 1)
  }
}
