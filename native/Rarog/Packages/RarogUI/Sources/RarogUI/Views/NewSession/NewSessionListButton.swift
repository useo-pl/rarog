#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// „Nowa sesja" w pasku listy. Prośbę o arkusz niesie `NewSessionPresenter` ze środowiska
// (`Model/AppSheet.swift`), pokazuje `SheetHost`. Właściciel: sterowanie sesją.

/// „Nowa sesja" w pasku listy, przed nią the session search magnifier and the voice conversation across sessions
/// (`VoiceAgentSessionsListButton`, only where that mode is offered), a za nią „Ustawienia” (`SettingsListButton`) —
/// jednym elementem paska, cele co
/// `HeaderMetrics.iconSpacing` jak ikony prawego rogu nagłówka sesji. Dwa osobne elementy paska stałyby co odstęp
/// systemu, za daleko od siebie. Przy zakazie zakładania przycisk jest przygaszony,
/// ale klikalny: formularz mówi powód zdaniem serwera pod „Uruchom". Wygląd jak przyciski nagłówka sesji:
/// cichy glif `HeaderIconButtonStyle` z celem 44 pt, bez systemowej kapsuły szkła.
struct NewSessionListButton: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  @Environment(NewSessionPresenter.self) private var presenter: NewSessionPresenter?
  @Environment(SessionSearch.self) private var search: SessionSearch?

  /// The pencil glyph's lift from the centre of its target, level with the gear, and its shift along the bar. The
  /// targets stand one target and one spacing apart, so the glyphs stand evenly when the ink gap before the pencil
  /// equals the one after it. Measured on an iPad with iOS 27: centred, the pencil's ink stood 0.75 pt past its
  /// target's centre and the gear's ink is 1 pt wider than the others, so the gap from the magnifier was 2 pt wider
  /// than the gap to the gear; 1 pt towards the magnifier evens them. Moves only the drawing; the 44 pt target stays
  /// in place.
  static let glyphLift: CGFloat = 0
  static let glyphShift: CGFloat = -1
  /// The whole group's shift towards the trailing edge, targets included: the gear's ink stands in one column with
  /// the note glyph of the project headers below (`ProjectTreeHeaderRow`). Measured on an iPad with iOS 27: without
  /// it, the gear's ink centre stood 8.5 pt left of the note's.
  static let groupShift: CGFloat = 8.5

  func body(content: Content) -> some View {
    let blocked = store.state.launchBlocked ? UICopy.launchBlocked(store.state.launchBlockedDetail) : nil
    content
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          HStack(spacing: HeaderMetrics.iconSpacing) {
            // The session search over every project, the window of Cmd+S. Before the others, so the gear keeps its
            // place.
            Button {
              if let search { SessionSearchHost.openGlobal(search: search, store: store, navigation: navigation) }
            } label: {
              Label(UICopy.shortcutSearch, systemImage: "magnifyingglass")
            }
            .buttonStyle(HeaderIconButtonStyle())
            .shortcutTip(UICopy.shortcutSearch, .search)
            .accessibilityIdentifier("list.search")
            // First of the rest, so the gear keeps its place in the column of the project headers' note glyph.
            VoiceAgentSessionsListButton(navigation: navigation)
            Button {
              presenter?.openNewSession()
            } label: {
              Label(UICopy.newSessionTitle, systemImage: "square.and.pencil")
                .offset(x: Self.glyphShift, y: -Self.glyphLift)
            }
            .buttonStyle(HeaderIconButtonStyle())
            .shortcutTip(UICopy.newSessionTitle, .newSession)
            .opacity(blocked == nil ? 1 : 0.5)
            .accessibilityHint(blocked ?? "")
            .accessibilityIdentifier("list.newSession")
            // Settings: the server, pairing and devices, dictation, the voice agent, text size, language, About.
            SettingsListButton(navigation: navigation)
          }
          .offset(x: Self.groupShift)
        }
        // Cichy glif bez szklanej kapsuły paska — jak ikony w prawym rogu nagłówka sesji (`HeaderSessionSlot`).
        .sharedBackgroundVisibility(.hidden)
      }
  }
}
#endif
