#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The terminals row at the end of an expanded project card and the menu it opens under itself. The model
// (`Model/ProjectTerminalsRow`) gives the texts; the tree (`ProjectTreeRows`) owns which menu is open and the rename.
// Owner: list and terminal.

/// Sizes of the terminals row and its menu.
enum TreeTerminalsMetrics {
  /// The row's plate; the cell keeps the list's 44 pt target around it.
  static let rowHeight: CGFloat = 34
  static let rowSpacing: CGFloat = 8
  /// The glyph's column, as wide as an agent's status dot area, so the count starts at the same place in every card.
  static let glyphWidth: CGFloat = 12
  /// The menu's inset from its edge to its rows.
  static let menuPadding: CGFloat = 8
  static let menuRowSpacing: CGFloat = 10
  /// The pencil's circle; its target is the list's 44 pt.
  static let renameCircle: CGFloat = 28
  /// The line above the window and new-terminal items: inset from the menu's sides, with room above and below.
  static let separatorInset: CGFloat = 12
  static let separatorSpacing: CGFloat = 6
  /// From the menu's edge to an item's title.
  static let itemPadding: CGFloat = 12
}

/// The measured width of the terminals row, which the menu under it takes (`ProjectTreeRows`).
@MainActor @Observable
final class TerminalRowWidth {
  var value: CGFloat = 0
}

/// The last line of an expanded project card: the terminal glyph, "2 terminals", the terminals' labels in mono on one
/// line, and a chevron at the trailing edge. Quieter than an agent row: no state dot. While its menu stands the row
/// takes the selected fill with the lit rim and its chevron turns up.
struct TreeTerminalsRow: View {
  let model: ProjectTerminalsRowModel
  let open: Bool
  /// The ground the row stands on: the box beside a session, the phone's list in the stack.
  let ground: ControlGround
  let toggle: () -> Void

  /// From the plate's edge to the glyph: the glyph stands where an agent's status dot does.
  static let glyphLead: CGFloat =
    SessionListMetrics.rowSideInset + ProjectTreeRows.agentIndent - ProjectTreeRows.agentPlateInset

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
          .foregroundStyle(Color(uiColor: open ? Palette.muted : Palette.muted2))
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .appFont(.caption2.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .rotationEffect(.degrees(open ? -90 : 90))
      }
      .padding(.leading, Self.glyphLead)
      .padding(.trailing, TreeCardMetrics.contentTrailing)
      .frame(maxWidth: .infinity, minHeight: TreeTerminalsMetrics.rowHeight)
      .background { plate }
      .frame(minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .animation(.easeOut(duration: 0.2), value: open)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(model.spoken)
    .accessibilityAddTraits(open ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("tree.terminals.\(model.project)")
  }

  @ViewBuilder private var plate: some View {
    let shape = RoundedRectangle(cornerRadius: Radius.block, style: .continuous)
    if open {
      shape.fill(Color(uiColor: ground.selected)).overlay(shape.selectionRimStroke())
    }
  }
}

/// What the terminals menu does: per terminal open, rename, save and cancel the field; under the terminals the
/// project's pop-up window (Cmd+F) and a new shell terminal (Shift+Cmd+N).
struct TreeTerminalsMenuActions {
  let open: (TerminalListEntry) -> Void
  let rename: (TerminalListEntry) -> Void
  let save: (TerminalListEntry, String) -> Void
  let cancel: () -> Void
  let window: () -> Void
  let newTerminal: () -> Void
  let newTerminalEnabled: Bool
}

/// The menu of a project's terminals under its terminals row: per terminal the glyph, its label in mono, under it the
/// process when the label is a name the user gave, and a pencil that renames it. A tap on a row opens the terminal, as
/// a tap on its tab does. A row being renamed turns into the rename field (`SessionRenameField` with the terminal's
/// rules). Under a line: "Terminal in a window" and "New terminal", each with its shortcut.
struct TreeTerminalsMenu: View {
  let model: ProjectTerminalsRowModel
  /// The terminal whose row is the rename field, and the edit it serves; `nil` = none.
  let renaming: TerminalRenameEdit?
  let hardwareKeyboard: Bool
  let actions: TreeTerminalsMenuActions

  var body: some View {
    VStack(spacing: 0) {
      ForEach(model.entries, id: \.id) { entry in
        if let renaming, renaming.id == entry.id {
          SessionRenameField(
            initial: entry.name ?? "", edit: renaming.edit, hardwareKeyboard: hardwareKeyboard, rules: .terminal,
            save: { actions.save(entry, $0) }, cancel: actions.cancel)
            .padding(.horizontal, TreeTerminalsMetrics.menuPadding)
        } else {
          TreeTerminalsMenuRow(entry: entry, open: { actions.open(entry) }, rename: { actions.rename(entry) })
        }
      }
      Rectangle()
        .fill(Color(uiColor: Palette.border))
        .frame(height: 1)
        .padding(.horizontal, TreeTerminalsMetrics.separatorInset)
        .padding(.vertical, TreeTerminalsMetrics.separatorSpacing)
        .accessibilityHidden(true)
      TreeTerminalsMenuItem(
        title: UICopy.shortcutPopupShell, keys: AppShortcut.popupShell.glyphs, action: actions.window)
        .accessibilityIdentifier("tree.terminals.window")
      TreeTerminalsMenuItem(
        title: UICopy.newTerminal, keys: AppShortcut.newTerminal.glyphs, action: actions.newTerminal)
        .disabled(!actions.newTerminalEnabled)
        .accessibilityIdentifier("tree.terminals.new")
    }
    .padding(TreeTerminalsMetrics.menuPadding)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(UICopy.terminalMenuSpoken(model.project))
    .accessibilityIdentifier("tree.terminals.menu")
  }
}

/// An item under the menu's line: its title in `text2` and its shortcut in mono `muted` at the trailing edge.
private struct TreeTerminalsMenuItem: View {
  let title: String
  let keys: String
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    Button(action: action) {
      HStack(spacing: TreeTerminalsMetrics.menuRowSpacing) {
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
      .padding(.horizontal, TreeTerminalsMetrics.itemPadding)
      .frame(minHeight: ControlMetrics.target)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// One terminal in the menu: a button that opens it, and the pencil beside it.
private struct TreeTerminalsMenuRow: View {
  let entry: TerminalListEntry
  let open: () -> Void
  let rename: () -> Void

  var body: some View {
    let detail = ProjectTerminalsRowModel.detail(entry)
    HStack(spacing: TreeTerminalsMetrics.menuRowSpacing) {
      Button(action: open) {
        HStack(alignment: .firstTextBaseline, spacing: TreeTerminalsMetrics.menuRowSpacing) {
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
        .padding(.vertical, TreeTerminalsMetrics.menuPadding)
        .padding(.leading, TreeTerminalsMetrics.menuPadding + 4)
        .frame(minHeight: ControlMetrics.target)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(UICopy.terminalTabSpoken(entry, current: false))
      .accessibilityIdentifier("tree.terminals.open.\(entry.id)")
      Button(action: rename) {
        Image(systemName: "pencil")
      }
      .buttonStyle(RenameCircleStyle())
      .accessibilityLabel(UICopy.terminalRenameSpoken(entry))
      .accessibilityIdentifier("tree.terminals.rename.\(entry.id)")
    }
  }
}

/// The pencil: a 28 pt circle of the control fill with the ink of a round icon button (`RoundIconLook`), in a 44 pt
/// target.
private struct RenameCircleStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    RarogHoverReader { hovered in
      let look = RoundIconLook.resolve(
        ground: .window, selected: false, hovered: hovered, pressed: configuration.isPressed, enabled: true)
      configuration.label
        .appFont(.caption.weight(.medium))
        .foregroundStyle(Color(uiColor: look.ink))
        .frame(width: TreeTerminalsMetrics.renameCircle, height: TreeTerminalsMetrics.renameCircle)
        .background(Circle().fill(Color(uiColor: look.fill)))
        .frame(width: ControlMetrics.target, height: ControlMetrics.target)
        .contentShape(Rectangle())
    }
  }
}
#endif
