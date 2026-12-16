#if os(iOS)
import RarogCore
import UIKit

// Dyktowanie w ekranie sesji: rdzeń kontrolera woła te funkcje po jednej linii
// (`viewDidLoad`, `render`, `viewDidDisappear`), most SwiftUI wpina nawigację (`SessionControllerHost`).
// Logika w `ComposerDictation`. Właściciel: dyktowanie.
extension SessionViewController {
  /// Mikrofon i wiersz stanu w polu wiadomości; po `buildComposer` (opakowuje jego `onSend`/`onEdit`).
  func buildVoice() {
    // Every end of a recording, a takeover of the microphone and leaving the screen write the field the same way as
    // the rest of the draft (`+Drafts`); an end in the background waits (`dictationEndWait`) before its background
    // work ends.
    dictation.install(
      in: composer, store: store, sessionId: sessionId, persistDraft: { [weak self] in self?.persistDraftNow() },
      draftOnDisk: dictationEndWait())
    dictation.onLockScreenSend = { [weak self] login in self?.lockScreenSend(login) }
    dictation.dictationFirst = { [weak self] in self?.dictationFirst ?? false }
    buildVoiceAgent()
  }

  /// The dictation-first rule for this screen now (`DictationFirstPolicy`), with the screen's hardware keyboard
  /// reading (`hardwareKeyboard`, which tests replace).
  var dictationFirst: Bool {
    DictationFirstPolicy.applies(idiom: traitCollection.userInterfaceIdiom, hardwareKeyboard: hardwareKeyboard())
  }

  /// The field's send for a Send from outside the screens (`ComposerDictation.sendFromLockScreen`): the one send of
  /// the field with the login of the press, registered as the field's last send, which the end of the recording
  /// waits for (`dictationEndWait`). A field with attachments does not go: their send may take minutes, more than the
  /// background time behind the Lock Screen covers; the text and the attachments stay in the field. Neither does a
  /// field whose whole text is an app command (`AppCommand`): on the screen Send opens its sheet, but a press from
  /// outside the screens does not act on the app; the field stays as it is.
  private func lockScreenSend(_ login: ComposerSendLogin) -> Task<ComposerSendResult, Never> {
    let stays = composer.hasAttachmentEntry || AppCommand.recognize(composer.text) != nil
    let send = stays ? Task { .notSent } : sendField(byVoice: true, login: login)
    turnChrome.fieldSend = send
    return send
  }

  /// What the background work of a recording's end waits for. A Send that end woke has its answer: the message is
  /// stored in the queue, or its text is back in the field and goes to the draft. Then the disk ran the draft write.
  /// The wait holds the send and the draft store, not this screen: it stands also when the screen went with the
  /// recording.
  func dictationEndWait() -> @MainActor () async -> Void {
    { [weak self, turnChrome, drafts] in
      if let send = turnChrome.fieldSend {
        _ = await send.value
        self?.persistDraftNow()
      }
      await drafts.written()
    }
  }

  /// Ekran „Dyktowanie” jako arkusz, gdy trasa dyktowania pyta (brak wyboru, Soniox niedostępny).
  func installVoice(navigation: RarogNavigation) {
    dictation.onAsk = { [weak navigation] in navigation?.openDictation() }
  }

  /// Po `renderComposer` — mikrofon przy każdym polu, które przyjmuje tekst; trasę bierze stuknięcie.
  func renderVoice(_ state: AppState) {
    dictation.render(editable: composer.isEditable)
    renderVoiceAgent(state)
  }

  /// The screen disappeared. A change of the window's width (a foldable folded or unfolded, a large phone turned across
  /// the list column's width) takes the same screen out of the window and puts it back before the main actor runs the
  /// next queued job: the recording and the voice conversation run on. A screen still out of the window at that job
  /// left for good (another session, the session closed, a logout) and ends them. The job holds the screen, so a
  /// screen released meanwhile still ends its recording.
  func leaveVoiceUnlessBack() {
    Task { @MainActor [self] in
      guard viewIfLoaded?.window == nil else { return }
      leaveVoice()
    }
  }

  /// Ekran zniknął (inna sesja, wylogowanie, lista): nagranie kończy się, tekst zostaje w szkicu.
  /// The voice conversation ends too.
  func leaveVoice() {
    dictation.leave()
    leaveVoiceAgent()
  }
}
#endif
