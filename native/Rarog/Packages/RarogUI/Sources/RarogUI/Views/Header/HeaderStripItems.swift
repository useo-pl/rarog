#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The session header's icons as separate items where the window has a vertical bar (`HeaderSessionSlot`,
// `VerticalBarProbe`). Owner: header.

/// Where the window has a vertical bar (the trailing strip of a folded foldable), the session header's icons stand as
/// separate standard items that prefer it (`axisBehavior(.verticalPreferred)`), so the system puts them in the strip
/// instead of the navigation bar. The items are a `Button` or `Menu` with a `Label` and no style of their own, so the
/// bar draws them like its own back button: a button with the group's circle style moves there too (iOS 27.2
/// simulator), but its circle then stands inside the bar's capsule. Items left at the automatic axis (the lit circle
/// of a running voice conversation, the terminal's corner "×", whose armed state is text) are custom views, which
/// stand only in a horizontal bar, so they keep one group of their own in the navigation bar. The actions are the
/// group's (`HeaderSessionSlot`); what stays beside the title is ``HeaderTrailingIcons/inTitleRow(verticalBar:)``,
/// which the title's ceiling counts. The strip's items carry no shortcut tip (`shortcutTip`), which adds a background
/// view and a gesture around the button.
struct HeaderStripItems: ViewModifier {
  /// The window has a vertical bar.
  let shown: Bool
  let icons: HeaderTrailingIcons
  let circle: VoiceAgentIndicator?
  let store: RarogStore
  let terminal: TerminalChrome
  @Environment(RarogNavigation.self) private var navigation

  func body(content: Content) -> some View {
    if #available(iOS 27.1, *) {
      content.toolbar {
        if shown {
          if icons.popup {
            ToolbarItem(placement: .topBarTrailing) { popupButton }
              .axisBehavior(.verticalPreferred)
          }
          if icons.inspector {
            ToolbarItem(placement: .topBarTrailing) { inspectorButton }
              .axisBehavior(.verticalPreferred)
          }
          if icons.terminalMenu {
            ToolbarItem(placement: .topBarTrailing) { TerminalMenuButton(chrome: terminal, styled: false) }
              .axisBehavior(.verticalPreferred)
          }
          if icons.terminalMenu && terminal.keyboard != .absent {
            ToolbarItem(placement: .topBarTrailing) { keyboardButton }
              .axisBehavior(.verticalPreferred)
          }
          if icons.inTitleRow(verticalBar: true) > 0 {
            ToolbarItem(placement: .topBarTrailing) {
              HStack(spacing: HeaderMetrics.iconSpacing) {
                if let circle { VoiceAgentSessionsHeaderCircle(indicator: circle, navigation: navigation) }
                if icons.terminalClose {
                  TerminalCornerClose(chrome: terminal, machine: store.state.serverMachine)
                }
              }
            }
            .sharedBackgroundVisibility(.hidden)
          }
        }
      }
    } else {
      content
    }
  }

  private var popupButton: some View {
    Button {
      navigation.togglePopup(.popup, state: store.state)
    } label: {
      Label(UICopy.shortcutPopupShell, systemImage: "terminal")
    }
    .accessibilityIdentifier("header.terminalPopup")
  }

  /// Hides the terminal's on-screen keyboard or brings it back. Only here: without a vertical bar the terminal's key
  /// bar has the button.
  private var keyboardButton: some View {
    Button {
      terminal.toggleKeyboard()
    } label: {
      Label(terminal.keyboard.label, systemImage: terminal.keyboard.symbol)
    }
    .accessibilityIdentifier("terminal.keyboard")
  }

  /// The right panel toggle (`InspectorToggleButton`'s action and state) as a bar item.
  private var inspectorButton: some View {
    let phone = PopoverLayout.sheetBar
    let open = navigation.inspectorButtonSelected(store.state, phone: phone)
    return Button {
      navigation.pressInspectorButton(store.state, phone: phone)
    } label: {
      Label(UICopy.inspectorButton, systemImage: "sidebar.right")
    }
    .accessibilityAddTraits(open ? .isSelected : [])
    .accessibilityIdentifier("header.inspector")
  }
}
#endif
