#if os(iOS)
import RarogCore
import SwiftUI

// Odbiór wyniku z ekranu bez kontrolera sesji: stan Codexa i terminal Raroga. Właściciel: sterowanie sesją.

/// Odbiór wyniku z ekranu, który nie jest ekranem sesji: stan Codexa i terminal Raroga, w którym
/// stoi agent (Codex albo Claude). `nil` = na ekranie nie ma sesji (goła powłoka).
struct ResultViewedReporter: ViewModifier {
  let store: RarogStore
  let sessionId: String?
  /// The drawers over the screen (``RarogNavigation/drawerCoversScreen(_:)``): the result waits until none covers it.
  let navigation: RarogNavigation
  @Environment(\.scenePhase) private var scenePhase
  /// Wejście w sesję: zwalnia ręczne „nieprzeczytane” RAZ na wejście (`ResultEntryMemory`).
  @State private var entry = ResultEntryMemory()

  func body(content: Content) -> some View {
    content
      .task(id: seenKey) {
        if entry.enters(sessionId), let sessionId { store.enterResultView(sessionId) }
        guard scenePhase == .active, let sessionId else { return }
        // Under a drawer no receipt is sent, but the memory of one is cleared once no result stands. The cover is read
        // now, not taken from the render that started this task: a drawer on its way open from a lift changes nothing
        // a render reads.
        if navigation.drawerCoversScreen(store.state), store.state.seenTarget(sessionId) != nil { return }
        store.noteResultViewed(sessionId)
      }
      .onChange(of: sessionId) { old, _ in
        // Agent w terminalu się zmienił albo zniknął: wejście w następny wynik liczy się od nowa.
        if let old { store.leaveResultView(old) }
      }
      .onDisappear {
        if let sessionId { store.leaveResultView(sessionId) }
      }
  }

  /// A change of the session, of its result, the app coming back to the front, or the screen coming out from under a
  /// drawer (``RarogNavigation/screenUncovers``, also after a drawer opened and closed between two renders) looks
  /// again whether the result is seen (the core drops repeats).
  private var seenKey: String {
    let target = sessionId.flatMap { store.state.seenTarget($0) } ?? ""
    return "\(sessionId ?? "")\u{0}\(target)\u{0}\(scenePhase == .active)\u{0}\(navigation.screenUncovers)"
  }
}
#endif
