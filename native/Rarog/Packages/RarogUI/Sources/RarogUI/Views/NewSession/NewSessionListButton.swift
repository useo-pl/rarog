#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// New Session in the list bar. The request for the sheet travels through `NewSessionPresenter` from the environment
// (`Model/AppSheet.swift`); `SheetHost` shows it. Owner: session control.

/// New Session in the list bar, after the session search magnifier and the voice conversation across sessions
/// (`VoiceAgentSessionsListButton`, only where that mode is offered) and before Settings (`SettingsListButton`) —
/// one toolbar item; separate items would stand the system's spacing apart. Every button is a filled circle
/// (`ListBarCircleStyle`) on the list's ground, without the bar's glass capsule; the circle of an open window (New
/// Session, Settings) has the selected fill with the selection rim. While launching is blocked the button is dimmed
/// but still taps: the form gives the reason in the server's sentence under Launch. In the open list drawer every
/// button waits on the drawer's tap gate (`listDrawerTapGate`), so the lift of a drag that took the drawer along opens
/// nothing. The list alone under a vertical bar
/// on the trailing edge (a folded foldable) gives the magnifier, New Session and Settings to the strip
/// (`ListStripItems`), after the mode menu of "AGENTS (N)"; the bar keeps only the voice conversation's button, after
/// the filter row that stands in the title's place there (`ListFilterBarLine`).
struct NewSessionListButton: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  /// The ground the circles stand on: the box beside a session, the column while the list stands alone.
  var ground: ControlGround = .box
  /// How far the list box stands in from the column's leading edge (`ControlMetrics.Box.screenInset` beside a
  /// session, 0 alone), where "AGENTS (N)" moves by it (`ListHeaderLine`): the circles are sized from where
  /// the title stands.
  var boxInset: CGFloat = 0
  /// The list stands alone (no screen open), not beside a session.
  var stacked = false
  @Environment(NewSessionPresenter.self) private var presenter: NewSessionPresenter?
  @Environment(SessionSearch.self) private var search: SessionSearch?
  @Environment(\.voiceAgentSessionsFeed) private var feed
  @Environment(VoiceAgentSessionsConversation.self) private var owner: VoiceAgentSessionsConversation?
  /// The open list drawer's gate: the magnifier and New Session do not open on the lift of a drag that took the drawer
  /// along. Set again on the bar's group for the voice conversation's button and Settings.
  @Environment(\.listDrawerTapGate) private var tapGate
  /// The list column's width, measured on the content this modifier is applied to.
  @State private var columnWidth: CGFloat = 0
  /// The window's vertical bar (`VerticalBarProbe`): under a trailing strip (a folded foldable) the list alone gives
  /// its mode menu, search, New Session and Settings to the strip (`ListStripItems`).
  @State private var verticalBar = VerticalBarSide.none

  /// The pencil glyph's lift from the centre of its circle, level with the gear, and its shift along the bar. Measured
  /// on an iPad with iOS 27: centred, the pencil's ink stood 0.75 pt past its target's centre and the gear's ink is
  /// 1 pt wider than the others, so the gap from the magnifier was 2 pt wider than the gap to the gear; 1 pt towards
  /// the magnifier evens them. Moves only the drawing; the target stays in place.
  static let glyphLift: CGFloat = 0
  static let glyphShift: CGFloat = -1

  func body(content: Content) -> some View {
    let state = store.state
    let blocked = state.launchBlocked ? UICopy.launchBlocked(state.launchBlockedDetail) : nil
    let voiceHeader = VoiceAgentSessionsListHeader.make(
      content: feed?.content, action: owner.map(VoiceAgentSessionsListAction.of))
    let voiceButton = voiceHeader.trailing != .none
    let inStrip = stacked && verticalBar == .trailing
    content
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
      .background { if stacked { VerticalBarProbe(side: $verticalBar).frame(width: 0, height: 0) } }
      .toolbar {
        // Under the strip only the voice conversation's button stays in the bar, after the filter row
        // (`ListFilterBarLine`); without it the bar has no trailing item.
        if !inStrip || voiceButton {
          ToolbarItem(placement: .primaryAction) {
            ListBarGroup(
              title: navigation.listHeaderTitle(state).sizing, columnWidth: columnWidth, voiceButton: voiceButton,
              ground: ground, boxInset: boxInset
            ) { circle in
              // The targets touch; the circles stand `SessionListMetrics.headerCircleGap` apart.
              HStack(spacing: 0) {
                // The session search over every project, the window of Cmd+S. Before the others, so the gear keeps
                // its place.
                if !inStrip {
                  Button {
                    guard tapGate?.passes() != false else { return }
                    if let search { SessionSearchHost.openGlobal(search: search, store: store, navigation: navigation) }
                  } label: {
                    Label(UICopy.shortcutSearch, systemImage: "magnifyingglass")
                  }
                  .buttonStyle(ListBarCircleStyle(circle: circle))
                  .shortcutTip(UICopy.shortcutSearch, .search)
                  .accessibilityIdentifier("list.search")
                }
                // First of the rest, so the gear keeps its place at the group's trailing end.
                VoiceAgentSessionsListButton(store: store, navigation: navigation, circle: circle)
                if !inStrip {
                  Button {
                    guard tapGate?.passes() != false else { return }
                    presenter?.openNewSession()
                  } label: {
                    Label(UICopy.newSessionTitle, systemImage: "square.and.pencil")
                      .offset(x: Self.glyphShift, y: -Self.glyphLift)
                  }
                  .buttonStyle(ListBarCircleStyle(circle: circle, selected: presenter?.request != nil))
                  .shortcutTip(UICopy.newSessionTitle, .newSession)
                  .opacity(blocked == nil ? 1 : 0.5)
                  .accessibilityHint(blocked ?? "")
                  .accessibilityIdentifier("list.newSession")
                  // Settings: the server, pairing and devices, dictation, the voice agent, text size, language, About.
                  SettingsListButton(navigation: navigation, circle: circle)
                }
              }
            }
            // Set here, on the toolbar item's content, so it does not depend on the bar inheriting it.
            .environment(\.listDrawerTapGate, tapGate)
          }
          // Circles on the list's ground, without the bar's glass capsule, like the session header's circles.
          .sharedBackgroundVisibility(.hidden)
        }
      }
      // Under a trailing strip the mode menu and the three as separate items that prefer it.
      .modifier(ListStripItems(shown: inStrip, store: store, navigation: navigation, blocked: blocked))
  }
}

/// The list bar's button group, sized beside "AGENTS (N)": it reads the text size in the bar, where the title line
/// reads it (`ListHeaderLine`), measures the title (`ListHeaderTitle.width`) and gives every button one circle
/// (`SessionListMetrics.headerBar`). The whole group, targets included, moves towards the trailing edge so the gear's
/// circle stands the bar's gear margin from the edge of the list box.
private struct ListBarGroup<Buttons: View>: View {
  /// The title the bar sizes its circles by, as the header line does (`ListHeaderTitleText.sizing`).
  let title: String
  let columnWidth: CGFloat
  let voiceButton: Bool
  let ground: ControlGround
  /// The list box's inset from the column's leading edge, by which the title moves.
  let boxInset: CGFloat
  @ViewBuilder let group: (ListBarCircle) -> Buttons
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.textStyleFlat) private var flat

  var body: some View {
    let titleWidth = ListHeaderTitle.width(text: title, typeSize: typeSize, flat: flat)
    let bar = SessionListMetrics.headerBar(
      columnWidth: columnWidth, voiceButton: voiceButton, titleWidth: titleWidth, boxInset: boxInset)
    group(ListBarCircle(diameter: bar.circle, ground: ground))
      .offset(x: bar.shift(barInset: Self.barInset(columnWidth: columnWidth)))
  }

  /// Where the bar ends the group before its shift: a phone's bar keeps a wider margin than the iPad's list column,
  /// and a wide phone's bar a wider one still (`SessionListMetrics.headerBarTrailingInsetPhone(columnWidth:)`).
  @MainActor private static func barInset(columnWidth: CGFloat) -> CGFloat {
    UIDevice.current.userInterfaceIdiom == .phone
      ? SessionListMetrics.headerBarTrailingInsetPhone(columnWidth: columnWidth)
      : SessionListMetrics.headerBarTrailingInset
  }
}

/// The size and ground of the list bar's circles, one for the whole group.
struct ListBarCircle: Equatable {
  let diameter: CGFloat
  let ground: ControlGround

  /// The circle's drawing size.
  var size: RoundIconButtonStyle.Size {
    diameter < ControlMetrics.Icon.large ? .listBarCompact : .large
  }

  /// The target: the circle and half the gap to its neighbours on either side.
  var targetWidth: CGFloat { SessionListMetrics.headerButtonWidth(circle: diameter) }
}

/// A circle of the list bar (`RoundIconFace`: `ctl` with `muted` ink, open `ctlOn` with the selection rim and `text`
/// ink, the pointer lights the ink) in a target as wide as the circle and the gap, so neighbouring targets touch.
struct ListBarCircleStyle: ButtonStyle {
  let circle: ListBarCircle
  /// The button's window is open.
  var selected = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    RarogHoverReader(enabled: enabled) { hovered in
      RoundIconFace(
        label: configuration.label, size: circle.size,
        look: .resolve(
          ground: circle.ground, selected: selected, hovered: hovered, pressed: configuration.isPressed,
          enabled: enabled))
    }
    .frame(width: circle.targetWidth)
    .contentShape(Rectangle())
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityShowsLargeContentViewer()
  }
}
#endif
