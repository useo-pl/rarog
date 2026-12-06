#if os(iOS)
import RarogCore
import UIKit

// Podpowiedzi slash-komend nad polem wiadomości: lista sesji z magazynu do pola, prośba
// o odczyt przy pierwszym „/”, pasek „Przewiń na dół” i dymek nad listą, sufit listy pod górą safe area,
// the field's ceiling in the foot's room. Model,
// widok i klawisze: `ComposerView`; Esc: `+KeysInterrupt`. Właściciel: pole.
extension SessionViewController {
  /// `viewDidLoad`, po pasku „na dół” (`buildReading`) i dymku (`buildToast`).
  func buildCommandSuggestions() {
    composer.onCommandToken = { [weak self] in
      guard let self else { return }
      let store = self.store
      let sessionId = self.sessionId
      Task { await store.loadCommandsIfNeeded(sessionId) }
    }
    composer.onSuggestionsShown = { [weak self] shown in self?.placeAboveSuggestions(shown) }
    let list = composer.suggestionsView
    // Lista nie wchodzi pod pasek nagłówka: niskie okno (telefon w poziomie z klawiaturą) skraca ją, a reszta
    // przewija się w środku. Only while the list shows (`placeAboveSuggestions`): the hidden list's floor would hold
    // the card 14 pt under the header and push a tall field's control row under the keyboard.
    composer.suggestionsFloor = list.topAnchor.constraint(
      greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: Self.underHeader)
    // Pasek „na dół” nad listą — o ile jest na to miejsce. W niskim oknie (telefon w poziomie z klawiaturą) lista
    // dochodzi do sufitu, a pasek zostaje 8 pt pod górą safe area, nad listą w kolejności warstw: widoczny
    // i stukalny (wymagany więz wypychałby go poza ekran). Wysokość listy (999) wygrywa z miejscem paska.
    let above = readingChrome.jumpBar.bottomAnchor.constraint(lessThanOrEqualTo: list.topAnchor, constant: -8)
    above.priority = Self.aboveSuggestionsPriority
    // Więz nad listą (760) jest mocniejszy od domyślnego oporu ściśnięcia przycisku (750): bez tego układ spłaszczał
    // pasek do zera wysokości zamiast przesunąć go pod sufit (test UIKit niskiego okna).
    readingChrome.jumpBar.setContentCompressionResistancePriority(.required, for: .vertical)
    readingChrome.jumpAboveSuggestions = above
    readingChrome.jumpUnderTop = readingChrome.jumpBar.topAnchor.constraint(
      greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 8)
  }

  /// The gap the list and the field card keep under the header (the top of the safe area).
  static let underHeader: CGFloat = 8

  /// The field's ceiling from the room the foot has: from its bottom (on the keyboard or at rest) up to
  /// ``underHeader`` under the header, less the rest of the foot (the card's other rows, cards over the field).
  /// Every layout of the screen calls it (keyboard, rotation, window, the foot's content); a taller text then scrolls
  /// inside the field. The list shows only while the field holds a lone command token (one line unless blank lines
  /// lead it), so the ceiling keeps no room for it.
  func placeFieldCeiling() {
    guard let foot = footStack, !composer.isHidden, foot.frame.height > 0 else { return }
    let top = view.safeAreaLayoutGuide.layoutFrame.minY + Self.underHeader
    let rest = foot.frame.height - composer.textHeight.constant
    composer.fieldCeiling = foot.frame.maxY - top - rest
  }

  /// Pasek „na dół” i dymek nad listą: mocniej niż ich zwykłe miejsce (749), słabiej niż wysokość listy (999)
  /// i sufit ekranu.
  static let aboveSuggestionsPriority = UILayoutPriority.defaultHigh + 10

  /// Każdy render: komendy oglądanej sesji (zmiana sesji albo wylogowanie czyszczą je w rdzeniu) razem z komendami
  /// apki (`/model`, `/effort` z dopiskiem „w apce”) — tych serwer nie zwraca.
  func renderCommandSuggestions(_ state: AppState) {
    composer.setCommandChoices(AppCommand.merged(with: state.commandChoices(for: sessionId)))
  }

  /// Pasek „na dół” i dymek wchodzą nad listę, gdy ta stoi — lista ich nie zasłania i nie zabiera im stuknięcia.
  /// Bez animacji: lista pojawia się od razu, więc i to, co nad nią, staje od razu. Sufit paska (`jumpUnderTop`)
  /// działa tylko przy liście: bez niej układ paska jest taki jak przed podpowiedziami.
  private func placeAboveSuggestions(_ shown: Bool) {
    composer.suggestionsFloor?.isActive = shown
    readingChrome.jumpAboveSuggestions?.isActive = shown
    readingChrome.jumpUnderTop?.isActive = shown
    toastChrome.aboveSuggestions?.isActive = shown
    view.setNeedsLayout()
  }
}

/// Stopa ekranu sesji (pole albo karta stanu). Lista podpowiedzi komend wystaje z pola NAD stopę, więc stopa
/// przepuszcza do pola dotyk, który pole uznaje za swój (`ComposerView.point(inside:with:)`). The field's floating
/// row band beside the row's buttons is the transcript's (`ComposerView.passesTouch(at:with:)`).
final class SessionFootStack: UIStackView {
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let shown = arrangedSubviews.filter { !$0.isHidden }
    if shown.contains(where: { $0.point(inside: convert(point, to: $0), with: event) }) { return true }
    guard super.point(inside: point, with: event) else { return false }
    return !shown.contains { view in
      (view as? ComposerView)?.passesTouch(at: convert(point, to: view), with: event) == true
    }
  }
}
#endif
