#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

/// Most SwiftUI → UIKit dla ekranu sesji. Banery prawej kolumny (także „Transkrypt nie dochodzi")
/// stawia `DetailView` (`Model/BannerSlots`).
struct SessionScreen: View {
  let store: RarogStore
  let sessionId: String
  let drafts: ComposerDrafts
  /// The window's vertical bar (`VerticalBarProbe`).
  @State private var verticalBar = VerticalBarSide.none

  var body: some View {
    SessionControllerHost(store: store, sessionId: sessionId, drafts: drafts)
      .background { VerticalBarProbe(side: $verticalBar).frame(width: 0, height: 0) }
      // Under a vertical bar on the trailing edge (a folded foldable's strip) the screen reaches under the strip, so
      // its foot can run to the screen's edge there; the transcript's content and the screen's other views lay out
      // inside the safe area (`SessionViewController+VerticalBar`).
      .ignoresSafeArea(edges: verticalBar == .trailing ? .trailing : [])
      // Ekran sesji sięga dolnej krawędzi ekranu: odstęp pola od niej liczy sam (`FootRest`). Z safe
      // area kontenera widok kończyłby się nad wskaźnikiem home, a pole stałoby jeszcze 10 pt wyżej — 44 pt nad
      // krawędzią na iPhonie Air.
      // Wszystkie regiony, nie sam kontener: klawiaturę — też pigułkę paska skrótów klawiatury sprzętowej — SwiftUI
      // liczy jako osobny region i przy nim kontener nie oddaje już pasa wskaźnika home. Ekran kończyłby się wtedy
      // nad tym pasem, tracił dolną wstawkę i pole podjeżdżałoby o 21 pt nad czarnym pasem okna (iPad).
      // Klawiaturę obsługuje `keyboardLayoutGuide` w UIKit.
      .ignoresSafeArea(edges: .bottom)
  }
}

struct SessionControllerHost: UIViewControllerRepresentable {
  let store: RarogStore
  let sessionId: String
  let drafts: ComposerDrafts
  @Environment(RarogNavigation.self) private var navigation
  /// Dymek o innej sesji nad promptem; bez centrum (testy) ekran nie ma dymka.
  @Environment(ToastCenter.self) private var toasts: ToastCenter?
  /// Przełącznik sesji: ekran pyta go, czy Esc jest jego.
  @Environment(SessionSearch.self) private var search: SessionSearch?
  /// The field's keyboard as the header reads it (`DetailView`); none in tests.
  @Environment(ComposerKeyboardChrome.self) private var keyboard: ComposerKeyboardChrome?

  func makeUIViewController(context: Context) -> SessionViewController {
    let controller = SessionViewController(store: store, sessionId: sessionId, drafts: drafts)
    controller.search = search
    controller.keyboardChrome = keyboard
    // Okno tekstu transkryptu z menu wiadomości staje przez arkusz nawigacji.
    controller.navigation = navigation
    // Pigułki modelu i trybu w rzędzie pod polem (`+Controls`).
    controller.installComposerPills(navigation: navigation)
    // Karta stanu w miejscu pola (karty, `+StateCard`).
    controller.installStateCard(navigation: navigation)
    // The ready card of a coordinator's thread over the field (`+MergeCard`).
    controller.installMergeCard(navigation: navigation)
    // Dymek nad promptem (`+Toast`).
    controller.installToast(center: toasts, navigation: navigation)
    // Ekran „Dyktowanie” z mikrofonu pola, gdy trasa dyktowania pyta (`+Voice`).
    controller.installVoice(navigation: navigation)
    return controller
  }

  /// The list's drawer over the screen lowers a requested keyboard (`+KeyboardOnDemand`); reading the drawer's state
  /// here makes SwiftUI call this again when it changes.
  func updateUIViewController(_ controller: SessionViewController, context: Context) {
    controller.listDrawerChanged(open: navigation.drawerOpen)
  }
}
#endif
