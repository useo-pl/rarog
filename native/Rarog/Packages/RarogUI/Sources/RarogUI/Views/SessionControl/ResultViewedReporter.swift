#if os(iOS)
import RarogCore
import SwiftUI

// Odbiór wyniku z ekranu bez kontrolera sesji: stan Codexa i terminal Raroga. Właściciel: sterowanie sesją.

/// Odbiór wyniku z ekranu, który nie jest ekranem sesji: stan Codexa i terminal Raroga, w którym
/// stoi agent (Codex albo Claude). `nil` = na ekranie nie ma sesji (goła powłoka).
struct ResultViewedReporter: ViewModifier {
  let store: RarogStore
  let sessionId: String?
  /// The list's drawer stands over the screen: the result waits until it closes.
  var covered = false
  @Environment(\.scenePhase) private var scenePhase
  /// Wejście w sesję: zwalnia ręczne „nieprzeczytane” RAZ na wejście (`ResultEntryMemory`).
  @State private var entry = ResultEntryMemory()

  func body(content: Content) -> some View {
    content
      .task(id: seenKey) {
        if entry.enters(sessionId), let sessionId { store.enterResultView(sessionId) }
        guard scenePhase == .active, let sessionId else { return }
        // Under the list's drawer no receipt is sent, but the memory of one is cleared once no result stands.
        if covered, store.state.seenTarget(sessionId) != nil { return }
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

  /// Zmiana sesji, wyniku, powrót apki na wierzch albo zamknięta szuflada listy — ponowna ocena „obejrzane" (dedup
  /// trzyma rdzeń).
  private var seenKey: String {
    let target = sessionId.flatMap { store.state.seenTarget($0) } ?? ""
    return "\(sessionId ?? "")\u{0}\(target)\u{0}\(scenePhase == .active)\u{0}\(covered)"
  }
}
#endif
