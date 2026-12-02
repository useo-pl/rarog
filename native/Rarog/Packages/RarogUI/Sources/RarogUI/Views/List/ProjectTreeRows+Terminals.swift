#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// A project card's terminals row in the tree list, the rows it unfolds under itself, the toggle and what the
// terminals' rows do. The views are in `TreeTerminalsRow`, the model in `Model/ProjectTerminalsRow`. Owner: list and
// terminal.

extension ProjectTreeRows {
  /// The row is a card's terminals row.
  static func terminalsRow(_ row: ProjectTreeRow) -> Bool {
    if case .terminals = row { true } else { false }
  }

  /// The row is a card's terminals row with its terminals unfolded under it.
  func unfoldsTerminals(_ row: ProjectTreeRow) -> Bool {
    guard case let .terminals(model) = row else { return false }
    return navigation.terminalMenu?.cwd == model.cwd
  }

  /// The terminals row. Its terminals, unfolded, are rows of their own under it (`terminalRow`, `terminalActionRow`).
  func terminalsRow(_ model: ProjectTerminalsRowModel) -> some View {
    TreeTerminalsRow(model: model, open: navigation.terminalMenu?.cwd == model.cwd) {
      Self.toggleTerminals(
        model.cwd, navigation: navigation, store: store, anchor: anchor, reduceMotion: reduceMotion)
    }
    // The row is no list selection: its button unfolds the terminals.
    .selectionDisabled()
    .onChange(of: model.entries) { _, entries in
      guard navigation.terminalMenu?.cwd == model.cwd else { return }
      navigation.terminalMenu?.keep(entries)
    }
  }

  /// The row is an unfolded terminal's: it has the swipe watch of an agent row (`ProjectTreeGuide`), which keeps the
  /// card in place while the row swipes.
  static func unfoldedTerminalRow(_ row: ProjectTreeRow) -> Bool {
    if case .terminal = row { true } else { false }
  }

  /// A terminal's row takes the selection plate of an open agent's row while the detail shows that terminal.
  func showsOpenTerminal(_ row: ProjectTreeRow) -> Bool {
    guard case let .terminal(model) = row else { return false }
    return navigation.currentTab(store.state) == .terminal(model.entry.id)
  }

  /// What a terminal's row offers like an agent row: Rename and Close Terminal (`terminalActions`); `nil` on the list
  /// from the cache, for the row being renamed (a touch and hold in the field belongs to the text) and for any other
  /// row.
  func terminalRowOffer(_ row: ProjectTreeRow) -> (rename: () -> Void, close: () -> Void)? {
    guard case let .terminal(model) = row, !store.state.listStale,
          navigation.terminalMenu.map({ $0.cwd == model.cwd && $0.renaming?.id == model.entry.id }) != true
    else { return nil }
    let actions = Self.terminalActions(model.cwd, navigation: navigation, store: store)
    return ({ actions.rename(model.entry) }, { actions.close(model.entry) })
  }

  /// The context menu and the swipe of a terminal's row (`TreeTerminalRowActions`); none for any other row.
  func terminalRowActions(_ row: ProjectTreeRow) -> TreeTerminalRowActions {
    let offer = terminalRowOffer(row)
    return TreeTerminalRowActions(
      stands: Self.unfoldedTerminalRow(row) && !store.state.listStale, rename: offer?.rename, close: offer?.close)
  }

  /// One unfolded terminal's row, or its rename field while a rename has turned it into one. The field stands over
  /// the row, which stays in the cell invisible, without touches and hidden from VoiceOver: the cell keeps the row's
  /// height (one line, or two under a name the user gave), so the rename, Return and Esc move no card below. Beside a
  /// screen a double tap or a double click on the row renames; in the stack the first tap already covers the list with
  /// the terminal, so the row has no double tap there.
  @ViewBuilder func terminalRow(_ model: ProjectTerminalRowModel) -> some View {
    let actions = Self.terminalActions(model.cwd, navigation: navigation, store: store)
    let entry = model.entry
    let renaming = navigation.terminalMenu.flatMap { menu in
      menu.cwd == model.cwd && menu.renaming?.id == entry.id ? menu.renaming : nil
    }
    let offer = terminalRowOffer(.terminal(model))
    TreeTerminalRow(entry: entry, open: { actions.open(entry) }, rename: offer?.rename, close: offer?.close)
      .background {
        if besideDetail, let offer {
          RenameDoubleClick(touches: true, open: offer.rename).accessibilityHidden(true)
        }
      }
      .opacity(renaming == nil ? 1 : 0)
      .allowsHitTesting(renaming == nil)
      .accessibilityHidden(renaming != nil)
      .overlay {
        if let renaming {
          SessionRenameField(
            initial: entry.name ?? "", edit: renaming.edit, hardwareKeyboard: hardwareKeyboard, rules: .terminal,
            oneLine: true, save: { actions.save(entry, $0) }, cancel: actions.cancel)
            .padding(.leading, TreeTerminalsRow.sectionLead)
            .padding(.trailing, TreeCardMetrics.contentTrailing)
        }
      }
      .modifier(TreeTerminalsGroup(project: model.project, named: model.leadsGroup))
  }

  /// "Terminal in a window" (with the line above it) or "New terminal" under the unfolded terminals.
  @ViewBuilder func terminalActionRow(_ model: ProjectTerminalActionRowModel, window: Bool) -> some View {
    let actions = Self.terminalActions(model.cwd, navigation: navigation, store: store)
    Group {
      if window {
        VStack(spacing: 0) {
          TreeTerminalsSeparator()
          TreeTerminalsItem(
            title: UICopy.shortcutPopupShell, keys: AppShortcut.popupShell.glyphs, action: actions.window)
            .accessibilityIdentifier("tree.terminals.window")
        }
      } else {
        TreeTerminalsItem(title: UICopy.newTerminal, keys: AppShortcut.newTerminal.glyphs, action: actions.newTerminal)
          .disabled(!actions.newTerminalEnabled)
          .accessibilityIdentifier("tree.terminals.new")
      }
    }
    .modifier(TreeTerminalsGroup(project: model.project, named: false))
  }

  /// A tap on a card's terminals row: unfolds its terminals under it as rows of the card, or folds them, and a tap on
  /// another card's row moves them there (`TerminalMenuState.toggled`). The rows come and go like a card's agent rows
  /// on expand and collapse, on the card's curve, and the cards below move with them: an unfold in one animated
  /// update, a fold in two steps (`startFold`), so the rows that go never stand faded over the card sliding up. The
  /// card's header stays, so the anchor is told the rows the change gives, like for one project's chevron.
  @MainActor
  static func toggleTerminals(
    _ cwd: String, navigation: RarogNavigation, store: RarogStore, anchor: TreeListAnchor, reduceMotion: Bool
  ) {
    // A fold waiting for its second step runs first: a gesture never overtakes it.
    finishFold(navigation: navigation, store: store, anchor: anchor)
    let next = TerminalMenuState.toggled(navigation.terminalMenu, cwd: cwd)
    if !reduceMotion {
      let hidden = navigation.rowsFoldingAway(terminals: next, state: store.state)
      if startFold(.terminals(next?.cwd), hidden: hidden, navigation: navigation, store: store, anchor: anchor) { return }
    }
    applyTerminals(next, navigation: navigation, store: store, anchor: anchor, reduceMotion: reduceMotion)
  }

  /// The terminals' unfold, fold or move itself, in one animated update; it ends a fold's first step.
  @MainActor
  static func applyTerminals(
    _ next: TerminalMenuState?, navigation: RarogNavigation, store: RarogStore, anchor: TreeListAnchor,
    reduceMotion: Bool
  ) {
    withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion)) {
      navigation.pendingFold = nil
      navigation.terminalMenu = next
    }
    anchor.expect(navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil).map(\.id))
  }

  /// What the terminals' rows do. A terminal opens as a tap on its tab opens it, also from another project's card, but
  /// not while its close is in flight (`RarogStore.isClosingTerminal`: the row stays until the answer), and closes at
  /// once from its row (`RarogNavigation.closeListedTerminal`);
  /// "Terminal in a window" and "New terminal" are the actions of Cmd+F and Shift+Cmd+N for the card's project, with
  /// the gates of the header menu's "New terminal" (`newTabMenu`). None of them folds the terminals: they stay
  /// unfolded as the card stays expanded.
  @MainActor
  static func terminalActions(_ cwd: String, navigation: RarogNavigation, store: RarogStore) -> TreeTerminalsActions {
    TreeTerminalsActions(
      open: { entry in
        guard !store.isClosingTerminal(entry.id) else { return }
        let tab = ProjectTabRef.terminal(entry.id)
        if tab != navigation.currentTab(store.state) { navigation.open(tab, state: store.state) }
      },
      rename: { navigation.terminalMenu?.beginRename($0.id) },
      close: { navigation.closeListedTerminal($0.id, store: store) },
      save: { saveTerminalName($0, $1, navigation: navigation, store: store) },
      cancel: { navigation.terminalMenu?.endRename() },
      window: { navigation.togglePopup(.popup, in: cwd, state: store.state) },
      newTerminal: { navigation.openTerminal(.next, in: cwd, state: store.state) },
      newTerminalEnabled: !navigation.creating && store.state.terminalFeature == .on)
  }

  /// Return in the terminal's field: the name goes out unless it is the one the terminal has (`TerminalRename.save`);
  /// the store puts the stored name on every label at once. A refusal leaves the old name and says why on a sentence
  /// card (`RarogNavigation.post`).
  @MainActor
  private static func saveTerminalName(
    _ entry: TerminalListEntry, _ draft: String, navigation: RarogNavigation, store: RarogStore
  ) {
    navigation.terminalMenu?.endRename()
    guard case let .send(name) = TerminalRename.save(draft, current: entry.name) else { return }
    Task {
      switch await store.renameTerminal(id: entry.id, name: name) {
      case .renamed: break
      case .gone: navigation.post(UICopy.terminalRenameRefused(nil))
      case let .failed(message): navigation.post(UICopy.terminalRenameRefused(message))
      }
    }
  }
}
#endif
