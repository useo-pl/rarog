#if os(iOS)
import RarogCore
import SwiftUI

/// The app's global shortcuts: the scene's command menu (the iPadOS menu bar; Cmd+Shift+N, Cmd+F and
/// Cmd+G of the terminal). From iPadOS 26 the system shows no list under a held Cmd; the
/// app's own shortcut sheet (`ShortcutSheet/`) does, from its own rows. The app attaches the menu with one
/// `.commands` line in `RarogApp`. Owner: shortcuts.
///
/// Polecenia menu działają z fokusem w transkrypcie, w polu wiadomości i na liście, a kombinacje
/// z Cmd niczego nie wpisują do pola. Stan menu (numery zakładek, cel Cmd+L) przychodzi
/// z korzenia widoków jako wartość sceny — numer wskazuje to, co widać na pasku w chwili rysowania.
///
/// Cmd+S opens the session search over every project, and closes it when it stands (`RarogShortcutContext.search`,
/// past the rule below). While it stands, Cmd+1–9 stay tab shortcuts: like the other menu shortcuts that go through
/// `perform` they close the window and do their own thing.
///
/// Kombinacje (poza cyframi zakładek) przychodzą z `AppShortcut` — z tej samej definicji podpowiedź przycisku „Nazwa
/// (⌘B)”, więc podpowiedź i skrót nie rozjadą się.
///
/// Cmd+X NIE jest tu poleceniem: menu ma już systemowe „Wytnij". Zamknięcie zakładki to skrót
/// ekranu sesji (`SessionViewController+KeysTabs`), który przy zaznaczeniu w polu wiadomości
/// wycina zamiast zamykać.
public struct RarogCommands: Commands {
  let store: RarogStore
  @FocusedValue(\.rarogShortcuts) private var shortcuts

  public init(store: RarogStore) {
    self.store = store
  }

  public var body: some Commands {
    let menu = shortcuts?.menu ?? ShortcutMenu()
    // „Nowa sesja" zamiast systemowego „Nowe okno" (apka ma jedno okno).
    CommandGroup(replacing: .newItem) {
      Button(UICopy.shortcutNewSession) { shortcuts?.perform(.newSession) }
        .keyboardShortcut(AppShortcut.newSession.keyboardShortcut)
        .disabled(!menu.canNewSession)
      // Kolejny terminal projektu: te same bramki co „Nowy terminal" pod „+".
      Button(UICopy.newTerminal) { shortcuts?.perform(.newTerminal) }
        .keyboardShortcut(AppShortcut.newTerminal.keyboardShortcut)
        .disabled(!menu.canTerminal)
    }
    // Pogrubienie (Cmd+B) nie ma sensu w polu bez formatowania, a zderzałoby się ze zwijaniem listy.
    CommandGroup(replacing: .textFormatting) {}
    CommandGroup(after: .sidebar) {
      Button(menu.listHidden ? UICopy.shortcutShowList : UICopy.shortcutHideList) {
        shortcuts?.perform(.toggleList)
      }
      .keyboardShortcut(AppShortcut.toggleList.keyboardShortcut)
      .disabled(!menu.canToggleList)
      // Prawy panel sesji na iPadzie. Kursywy nie ma (formatowanie zdjęte wyżej).
      Button(menu.inspectorVisible ? UICopy.shortcutHideInspector : UICopy.shortcutShowInspector) {
        shortcuts?.perform(.toggleInspector)
      }
      .keyboardShortcut(AppShortcut.toggleInspector.keyboardShortcut)
      .disabled(!menu.canToggleInspector)
      textSizeCommands
    }
    CommandMenu(UICopy.shortcutsMenu) {
      // A constant title and always enabled: a title or state changed with the window would fire the command a
      // second time (open, then close). Without login or under a presentation the command is silent.
      Button(UICopy.shortcutSearch) { shortcuts?.search() }
        .keyboardShortcut(AppShortcut.search.keyboardShortcut)
      Divider()
      ForEach(menu.tabs, id: \.number) { tab in
        Button(UICopy.shortcutTab(tab.number, label: tab.label)) { shortcuts?.perform(.tab(tab.target)) }
        .keyboardShortcut(KeyEquivalent(Character(String(tab.number))), modifiers: .command)
      }
      if let last = menu.lastTab {
        Button(UICopy.shortcutLastTerminal) { shortcuts?.perform(.tab(last)) }
        .keyboardShortcut("9", modifiers: .command)
      }
      Divider()
      Button(UICopy.shortcutPreviousProject(menu.previousProject)) { shortcuts?.perform(.previousProject) }
        .keyboardShortcut(AppShortcut.previousProject.keyboardShortcut)
        .disabled(menu.previousProject == nil)
      // Read ↔ unread of the selected session. A constant title and always enabled: a title or state changed on the
      // fly fires the command a second time. Without a standing result the command is silent.
      Button(UICopy.shortcutReadToggle) { shortcuts?.perform(.toggleRead) }
        .keyboardShortcut(AppShortcut.toggleRead.keyboardShortcut)
      listFilterCommands(menu)
      Divider()
      // Okna terminala nad ekranem: ten sam skrót zamyka, drugi przełącza. Litery F i G
      // zostają apce także z fokusem w terminalu (`TerminalKeyMap.appLetters`).
      Button(UICopy.shortcutPopupShell) { shortcuts?.perform(.popup(.popup)) }
        .keyboardShortcut(AppShortcut.popupShell.keyboardShortcut)
        .disabled(!menu.canPopup)
      Button(UICopy.shortcutPopupLazygit) { shortcuts?.perform(.popup(.lazygit)) }
        .keyboardShortcut(AppShortcut.popupLazygit.keyboardShortcut)
        .disabled(!menu.canPopup)
      Divider()
      // Notatka projektu: ten sam skrót otwiera formularz i zamyka go z zapisem.
      Button(UICopy.noteShortcut) { shortcuts?.perform(.note) }
        .keyboardShortcut(AppShortcut.note.keyboardShortcut)
        .disabled(!menu.canNote)
    }
  }

  /// The filter segments over the session list: Option+Cmd and the segment's position, in the order the segments
  /// stand, then Option+Cmd+0 for the Active only mode. Constant titles and no mark on the chosen segment or the
  /// mode: a menu changed by the press fires the command again.
  @ViewBuilder private func listFilterCommands(_ menu: ShortcutMenu) -> some View {
    Section(UICopy.listFilterGroup) {
      ForEach(Array(ListFilter.allCases.enumerated()), id: \.element) { index, filter in
        Button(UICopy.listFilterLabel(filter)) { shortcuts?.perform(.listFilter(filter)) }
          .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.option, .command])
          .disabled(!menu.canListFilter)
      }
      Button(UICopy.listModeToggle) { shortcuts?.perform(.listHidesIdle) }
        .keyboardShortcut("0", modifiers: [.option, .command])
        .disabled(!menu.canListFilter)
    }
  }

  /// The app's text size (`TextScale`). Make Text Bigger shows “⌘+” in tips and the shortcut sheet and is registered
  /// here as ⌘=; its ⇧⌘= sits on an invisible button at the root of the views (`TextScaleAlternateKeys`). The commands
  /// work over sheets and next to the open session search, which stays open and picks nothing. A command at the end
  /// of its range is disabled, and so is every command while the scene has given no state yet, like the other commands
  /// of the menu.
  @ViewBuilder private var textSizeCommands: some View {
    // The state comes as a value of the scene (drawn by the root view), so the menu draws again after each step.
    let size = shortcuts?.textSize ?? TextSizeMenu()
    Divider()
    Button(UICopy.textSizeBigger) { shortcuts?.textScale.grow() }
      .keyboardShortcut(AppShortcut.textBigger.keyboardShortcut)
      .disabled(!size.canGrow)
    Button(UICopy.textSizeSmaller) { shortcuts?.textScale.shrink() }
      .keyboardShortcut(AppShortcut.textSmaller.keyboardShortcut)
      .disabled(!size.canShrink)
    Button(UICopy.textSizeActualSize) { shortcuts?.textScale.reset() }
    .keyboardShortcut(AppShortcut.textActualSize.keyboardShortcut)
    .disabled(!size.canReset)
  }
}
#endif
