#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The terminals row at the end of an expanded project card and the rows it unfolds under itself, each a row of the
// card. The model (`Model/ProjectTerminalsRow`) gives the texts; the tree (`ProjectTreeRows+Terminals`) owns which
// card's terminals stand unfolded and the rename. Owner: list and terminal.

/// Sizes of the terminals row and the rows it unfolds.
enum TreeTerminalsMetrics {
  /// The row's line; the row keeps the list's 44 pt target around it.
  static let rowHeight: CGFloat = 34
  static let rowSpacing: CGFloat = 8
  /// The glyph's column, as wide as an agent's status dot area, so the count starts at the same place in every card.
  static let glyphWidth: CGFloat = 12
  /// Above and below a terminal's name and process.
  static let itemVertical: CGFloat = 8
  static let itemSpacing: CGFloat = 10
  /// Room above and below the line over the new-terminal item.
  static let separatorSpacing: CGFloat = 6
  /// The line and its room, at the top of the new-terminal item's row: the row's plate starts under it.
  static let separatorBand: CGFloat = 1 + 2 * separatorSpacing
}

/// The last line of an expanded project card: the terminal glyph, "2 terminals", the terminals' labels in mono on one
/// line, and a chevron at the trailing edge. Quieter than an agent row: no state dot. A tap unfolds the terminals
/// under it as rows of the card (``TreeTerminalRow``, ``TreeTerminalsItem``); unfolded, only the chevron turns down
/// like a card's, and the reader hears expanded or collapsed as the value of a disclosure control. Unfolded, the row
/// takes no selection plate: it belongs to the row of the terminal on screen; folded, it takes the plate while one of
/// its terminals is on screen (`RarogNavigation.showsTerminalSelection`).
/// The row draws no plate of its own: the cell's plate (`PlainListRow`) is the pointer's.
struct TreeTerminalsRow: View {
  let model: ProjectTerminalsRowModel
  let open: Bool
  let toggle: () -> Void

  /// From the cell's edge to the glyph: the glyph stands where an agent's status dot does.
  static let glyphLead: CGFloat =
    SessionListMetrics.rowSideInset + ProjectTreeRows.agentIndent - ProjectTreeRows.agentPlateInset
  /// From the cell's edge to the content of the rows it unfolds: under the row's count, one step deeper than its glyph.
  static let sectionLead: CGFloat = glyphLead + TreeTerminalsMetrics.glyphWidth + TreeTerminalsMetrics.rowSpacing

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: TreeTerminalsMetrics.rowSpacing) {
        Image(systemName: TreeTerminalButton.symbol)
          .appFont(.caption2)
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .frame(width: TreeTerminalsMetrics.glyphWidth)
        Text(model.countText)
          .appFont(.caption.monospaced().weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.text2))
          .lineLimit(1)
          .fixedSize()
        Text(model.namesText)
          .appFont(.caption.monospaced())
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .appFont(.caption2.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .rotationEffect(.degrees(open ? 90 : 0))
      }
      .padding(.leading, Self.glyphLead)
      .padding(.trailing, TreeCardMetrics.contentTrailing)
      .frame(maxWidth: .infinity, minHeight: TreeTerminalsMetrics.rowHeight)
      .frame(minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(model.spoken)
    .accessibilityValue(open ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("tree.terminals.\(model.project)")
  }
}

/// What the unfolded rows do: per terminal open, rename, close, save and cancel the field; under the terminals a new
/// shell terminal (Shift+Cmd+N).
struct TreeTerminalsActions {
  let open: (TerminalListEntry) -> Void
  let rename: (TerminalListEntry) -> Void
  let close: (TerminalListEntry) -> Void
  let save: (TerminalListEntry, String) -> Void
  let cancel: () -> Void
  let newTerminal: () -> Void
  let newTerminalEnabled: Bool
}

/// The rows a card's terminals row unfolds are rows of their own, so the reader moves through them one by one, and
/// none is a list selection (its buttons act). Only the first terminal's row (`named`,
/// `ProjectTerminalRowModel.leadsGroup`) is a container named after the project's terminals: the reader hears the name
/// once, on entering them, not again on every row. One view structure for both: a row that comes to lead the group
/// (the terminal above it went) keeps its identity, so a rename field in it keeps the name typed so far.
struct TreeTerminalsGroup: ViewModifier {
  let project: String
  let named: Bool

  func body(content: Content) -> some View {
    content
      .selectionDisabled()
      .accessibilityElement(children: .contain)
      .accessibilityLabel(named ? Text(UICopy.terminalMenuSpoken(project)) : Text(verbatim: ""))
  }
}

/// The line above "New terminal", inside the card with one margin on both sides: the row stands in the plate's
/// width, so the line keeps the content's trailing inset at its leading end too.
struct TreeTerminalsSeparator: View {
  var body: some View {
    Rectangle()
      .fill(Color(uiColor: Palette.border))
      .frame(height: 1)
      .padding(.leading, TreeCardMetrics.contentTrailing)
      .padding(.trailing, TreeCardMetrics.contentTrailing)
      .padding(.vertical, TreeTerminalsMetrics.separatorSpacing)
      .accessibilityHidden(true)
  }
}

/// An item under the terminals' line: its title in `text2` and its shortcut in mono `muted` at the trailing edge.
struct TreeTerminalsItem: View {
  let title: String
  let keys: String
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: TreeTerminalsMetrics.itemSpacing) {
        Text(title)
          .foregroundStyle(Color(uiColor: enabled ? Palette.text2 : Palette.muted2))
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: keys)
          .monospaced()
          .foregroundStyle(Color(uiColor: Palette.muted))
          .accessibilityHidden(true)
      }
      .appFont(.footnote)
      .padding(.leading, TreeTerminalsRow.sectionLead)
      .padding(.trailing, TreeCardMetrics.contentTrailing)
      .frame(minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// One unfolded terminal: the glyph, its label in mono, under it the process when the label is a name the user gave,
/// in a button that opens the terminal as a tap on its tab does. Rename and Close Terminal stand in the row's context
/// menu and swipe (`TreeTerminalRowActions`), and a double tap beside a screen renames (`ProjectTreeRows.terminalRow`).
struct TreeTerminalRow: View {
  let entry: TerminalListEntry
  let open: () -> Void
  /// VoiceOver's actions of the row, as its context menu has them; `nil` = none.
  var rename: (() -> Void)?
  var close: (() -> Void)?

  var body: some View {
    let detail = ProjectTerminalsRowModel.detail(entry)
    return Button(action: open) {
      HStack(alignment: .firstTextBaseline, spacing: TreeTerminalsMetrics.rowSpacing) {
        Image(systemName: TreeTerminalButton.symbol)
          .appFont(.caption2)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .frame(width: TreeTerminalsMetrics.glyphWidth)
        VStack(alignment: .leading, spacing: 1) {
          Text(UICopy.terminalTabLabel(entry))
            .appFont(.subheadline.monospaced().weight(.medium))
            .foregroundStyle(Color(uiColor: Palette.text))
            .lineLimit(1)
          if let detail {
            Text(detail)
              .appFont(.caption.monospaced())
              .foregroundStyle(Color(uiColor: Palette.muted))
              .lineLimit(1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, TreeTerminalsMetrics.itemVertical)
      .padding(.leading, TreeTerminalsRow.sectionLead)
      .padding(.trailing, TreeCardMetrics.contentTrailing)
      .frame(minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(UICopy.terminalTabSpoken(entry, current: false))
    .accessibilityIdentifier("tree.terminals.open.\(entry.id)")
    .accessibilityActions {
      if let rename { Button(UICopy.renameSession, action: rename) }
      if let close { Button(UICopy.terminalClose, action: close) }
    }
  }
}

/// A terminal's row acts like an agent row (`RowActions`): a swipe to the left shows Close Terminal as a red pill with
/// its icon only, and the context menu (touch and hold, secondary click) has Rename and Close Terminal; a close goes at
/// once, the gesture being the confirmation. The pill takes no role: with `.destructive` UIKit deletes the row from the
/// collection at the tap, before the terminal leaves the data (`RowActions.closeButton`), so the row leaves only with
/// the list. `stands`: a terminal's row on a fresh list. The items come and go inside it (`nil` actions: the row being
/// renamed, whose touch and hold belongs to the field's text), so a rename that begins keeps the row's view and the
/// field in it: a new view would end the field's editing, which cancels the rename.
struct TreeTerminalRowActions: ViewModifier {
  let stands: Bool
  let rename: (() -> Void)?
  let close: (() -> Void)?

  func body(content: Content) -> some View {
    if stands {
      content
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
          if let close {
            Button(action: close) {
              Label(UICopy.terminalClose, systemImage: "xmark")
            }
            .tint(Color(uiColor: .systemRed))
            .labelStyle(.iconOnly)
          }
        }
        .contextMenu {
          if let rename, let close {
            Button(UICopy.renameSession, systemImage: "pencil", action: rename)
              .accessibilityIdentifier("tree.terminals.menu.rename")
            Button(UICopy.terminalClose, systemImage: "xmark", role: .destructive, action: close)
              .accessibilityIdentifier("tree.terminals.menu.close")
          }
        }
    } else {
      content
    }
  }
}
#endif
