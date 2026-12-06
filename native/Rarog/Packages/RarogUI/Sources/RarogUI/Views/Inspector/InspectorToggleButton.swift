#if os(iOS)
import RarogCore
import SwiftUI

/// The right panel button in the session header's icon group: the same toggle as Cmd+I, a filled circle like its
/// neighbours; with the panel open, the selected fill with its rim and the selected state for VoiceOver. On the iPad
/// it stands only where the panel fits (`inspectorAvailable`), so a tap always toggles; on a phone it opens the panel
/// beside the transcript where it fits and the panel's sheet otherwise (`pressInspectorButton`). Owner: panel.
struct InspectorToggleButton: View {
  let store: RarogStore
  let navigation: RarogNavigation

  var body: some View {
    let phone = PopoverLayout.sheetBar
    let open = navigation.inspectorButtonSelected(store.state, phone: phone)
    Button {
      navigation.pressInspectorButton(store.state, phone: phone)
    } label: {
      Label(UICopy.inspectorButton, systemImage: "sidebar.right")
    }
    .buttonStyle(RoundIconButtonStyle(ground: .column, selected: open))
    .shortcutTip(UICopy.inspectorButton, .toggleInspector)
    .accessibilityLabel(UICopy.inspectorButton)
    .accessibilityAddTraits(open ? .isSelected : [])
    .accessibilityIdentifier("header.inspector")
  }
}
#endif
