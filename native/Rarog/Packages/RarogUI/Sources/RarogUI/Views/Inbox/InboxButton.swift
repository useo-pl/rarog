#if os(iOS)
import RarogCore
import SwiftUI

// The Inbox button beside the filter segments of the session list, a circle on their right. It exists only when the
// server has an Inbox; the amber badge counts the cards that wait for the human or carry an unread result
// (`inboxCount`), and zero shows no badge. Owner: Inbox.

/// The tray glyph in a 44 pt circle of the control fill (`RoundIconButtonStyle`), apart from the filter segments: it
/// opens a screen instead of filtering the list. The open Inbox has the selected fill with the selection rim and
/// `text` ink; the pointer lights the glyph.
struct InboxButton: View {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The ground the circle stands on, the filter row's.
  var ground: ControlGround = .box
  /// The open list drawer's gate: the button does not open the Inbox on the lift of a drag that took the drawer along.
  @Environment(\.listDrawerTapGate) private var tapGate

  var body: some View {
    let state = store.state
    if state.inboxAvailable {
      let count = state.inboxCount
      let active = navigation.detail == .inbox
      Button {
        guard tapGate?.passes() != false else { return }
        navigation.openInbox()
      } label: {
        Label(UICopy.inboxTitle, systemImage: "tray")
      }
      .buttonStyle(RoundIconButtonStyle(size: .large, ground: ground, selected: active))
      .overlay(alignment: .topTrailing) {
        if count > 0 { CountBadge(count: count) }
      }
      .pointerTip(UICopy.inboxTitle)
      .accessibilityLabel(UICopy.inboxTitle)
      .accessibilityValue(count > 0 ? UICopy.inboxCountSpoken(count) : "")
      .accessibilityIdentifier("list.inbox")
    }
  }
}

/// The count over the circle's top right: an amber capsule with a dark digit (white in the light theme), reaching
/// past the circle so the glyph stays clear. The Inbox button carries it.
struct CountBadge: View {
  let count: Int

  var body: some View {
    Text(count, format: .number)
      .appFont(.caption.weight(.bold).monospacedDigit())
      .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.inboxBadgeInk)))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 6)
      .frame(minWidth: 23, minHeight: 18)
      .background(Capsule().fill(Color(uiColor: Palette.dynamic(PaletteTokens.inboxBadge))))
      .offset(x: 4, y: -7)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
#endif
