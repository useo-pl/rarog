#if os(iOS)
import Observation
import RarogCore
import UIKit

/// Dyktowanie w polu wiadomości jednego ekranu sesji.
/// Właściciel: dyktowanie.
///
/// - Mikrofon stoi zawsze, gdy pole przyjmuje tekst: brak dyktowania na serwerze zmienia trasę, nie chowa go.
/// - Tap mikrofonu (albo ⌥⌘M, `DictationShortcut`) bierze trasę z rdzenia (`RarogStore.dictationRoute`): ekran
///   „Dyktowanie” (`onAsk`, bez mikrofonu — po wyborze nagrywa dopiero następne stuknięcie), rozpoznawanie mowy
///   Apple albo Soniox z kluczem tymczasowym z serwera. Apka nigdy sama nie przełącza dostawcy: błąd jednej trasy
///   kończy nagranie zdaniem, a nie przejściem na drugą. Drugi tap kończy z zatwierdzeniem: tekst zostaje w polu,
///   nic się nie wysyła.
/// - During a voice agent conversation the tap and ⌥⌘M mute or unmute the conversation (`onConversationMic`)
///   instead of dictating; to dictate, the user ends the conversation first.
/// - The dictation goes in at the caret of a focused field (at the end of an unfocused one), and the caret follows
///   the dictated words (`VoiceFieldText`, `voiceCaret`).
/// - Under the dictation-first rule (`dictationFirst`, `DictationFirstPolicy`) the dictation stays at the cursor for
///   the whole recording (`DictationCursorBinding`, `DictationAnchor`): a caret put elsewhere (also by the field
///   taking focus) takes the next words there, an edit takes them at the caret, and each write replaces only the
///   recording's own stretch of the field. A recording that already finishes keeps its place: its last words go
///   where the caret last stood.
/// - Pisanie w trakcie ustawia nowy punkt startu; kursor zostaje tam, gdzie człowiek poprawia. Tak samo
///   zmiana pola z kodu ekranu (tekst oddany po odmowie wysyłki, szkic, prompt po Esc) — inaczej
///   następny token nadpisałby ją wartością sprzed zmiany (`VoiceFieldBinding`).
/// - Send during a recording, or while it finishes, ends it and waits for the last words, then sends the whole text.
///   A Send from outside the app's screens (`sendFromLockScreen`, a Live Activity's button) takes the same way, with
///   the screen's send (`onLockScreenSend`) and the login of the press; its task gives how it ended
///   (`LockScreenSend`) once the field's draft is on disk, and writes `dictation: live activity send <result>`.
/// - The background, a conversation and a locked field end the recording; its text stays in the field. The
///   background keeps a recording whose microphone opened while `BackgroundRecording` says so (on a phone its tile
///   stands, on a device without tiles the screen has not locked): its text keeps landing in this field, which is the
///   session's draft, and the tile removed or the lock while the app stays in the background ends it then. A
///   recording that already finishes keeps its own end. Closing the screen and a takeover of the microphone
///   turn the hypothesis into text, and the durable draft gets the field's state (`persistDraftNow` of the screen:
///   the field IS the draft, so no second copy is appended).
/// - Every end of a recording of this field writes the durable draft once the last words are in the field: the
///   dictation writes the field through its replace path, which persists nothing. An end that a waiting Send takes
///   writes none: `draftOnDisk` waits for that send, which stores the message or gives the text back.
/// - A recording that finishes while the app is in the background holds a background task (`holdFinalization`)
///   from its finalization until the disk confirmed the draft write (`draftOnDisk`): the open microphone keeps the
///   app running, and once it stops nothing else does. An end without a finalization (a stream that failed for
///   good) takes it for the draft write alone.
/// - Each recording ends with one `client.log` line, `dictation: ended <reason>`, never its text; a field that goes
///   away with its screen mid-recording writes `hand-off`. A recording with microphone frames adds its level lines
///   (`DictationLevelTrace`): frame level percentiles, the microphone input and session, never audio.
@MainActor
final class ComposerDictation: DictationHost {
  /// A message-field recording lasts at most this many seconds, below the server's limit
  /// (`VoiceRecorder.Deps.sessionCeiling`). A note's and an Inbox reply's recording keep the server's.
  static let sessionCeiling: TimeInterval = 600

  private weak var composer: ComposerView?
  private weak var store: RarogStore?
  /// The session of this message field (`install`).
  private var sessionId: String?
  /// Zapis stanu pola do trwałego szkicu sesji (`SessionViewController.persistDraftNow`).
  private var persistDraft: (@MainActor () -> Void)?
  /// Waits until the disk ran the draft write `persistDraft` asked for (`ComposerDrafts.written`); a held background
  /// work ends after it. `nil`: the work ends once the write is asked for.
  private var draftOnDisk: (@MainActor () async -> Void)?
  private let services: VoiceServices
  let buttons = VoiceButtons()
  /// The notices under the field: a refused microphone with Settings, a failed stream, silence.
  let status = VoiceStatusView()
  /// The running recording at the top of the field card, in the activity row's place (`DictationBandRow`).
  let band = DictationBandRow()

  private var recorder: VoiceRecorder?
  /// Numer nagrania: widok od nagrywarki, której już nie ma, nie rusza ekranu.
  private var recording = 0
  /// Sklejenie z polem; `nil` = dyktowanie już nie pisze do pola (wysyłka, odejście).
  private var field: (any DictationFieldBinding)?
  /// Ostatni stan ogłoszony czytnikowi — mówimy ZMIANĘ stanu, nie każde tyknięcie.
  private var spoken: VoiceView.Phase?
  private var warned = false
  /// Kto czeka na kompletny tekst (wysyłka w trakcie kończenia).
  private var idleWaiters: [@MainActor () -> Void] = []
  private var sendWaiting = false
  private var editable = true
  /// A voice agent conversation runs (`nil` = none) and whether it is muted: the mic mutes it instead of dictating.
  private var conversationMuted: Bool?
  private var renderedButtons: (recording: Bool, editable: Bool, conversationMuted: Bool?)?
  /// Praca w tle kończenia nagrania (przez magazyn, `RarogStore.beginBackgroundWork`).
  private var backgroundWork: BackgroundWorkToken?
  /// The route of the running recording; `nil` once its end line is written.
  private var engine: DictationEngine?
  /// Why this field ended the running recording, for its end line; `nil` = it ended by itself.
  private var ending: String?
  /// The app's microphone that holds this field: it learns each change of the recording and the deinit
  /// (`DictationCenter.changed(_:)`).
  private weak var microphoneCenter: DictationCenter?
  private var observers: [any NSObjectProtocol] = []
  /// The app is in the background: between its background and foreground notifications.
  private var inBackground = false
  /// The background rule's inputs are watched for the recording kept in the background (`watchBackgroundRule`).
  private var watchingRule = false
  /// The Send from outside the screens that runs: the recording it ended, its task and the handover of the field's
  /// send to that task.
  private var lockScreenSend: (recording: Int, task: Task<LockScreenSend, Never>, handover: FieldSendHandover)?

  init(services: VoiceServices = .current) {
    self.services = services
  }

  isolated deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    // The recorder's view does not reach a field in its deinit, so the end line of a running recording goes here.
    traceEnd(ending ?? "hand-off")
    // Ekran zniknął bez `leave` — mikrofon i strumień nie mogą żyć dłużej niż on.
    recorder?.cancel()
    finishBackgroundWork()
    // A Send from outside the screens that still waits for the last words gets no send: its task ends as not sent.
    lockScreenSend?.handover.give(nil)
    // The recorder's view no longer reaches this field, so the center learns the end here.
    microphoneCenter?.changed(self)
  }

  var isActive: Bool { recorder?.active ?? false }

  /// Zmiana stanu nagrania (start, kończenie, koniec): ekran przelicza przycisk pola — trwające dyktowanie,
  /// także kończone, to wpis, więc przycisk zostaje „Wyślij".
  var onActiveChange: (() -> Void)?

  /// Stuknięcie przy trasie, która pyta: ekran „Dyktowanie” (`RarogNavigation.openDictation`, wpina ekran sesji).
  var onAsk: (@MainActor () -> Void)?

  /// The mic (and ⌥⌘M) during a voice agent conversation: mute or unmute it (`SessionViewController+VoiceAgent`).
  var onConversationMic: (@MainActor () -> Void)?

  /// Whether the dictation-first rule holds for this field now (`DictationFirstPolicy`), read at each recording's
  /// start: the recording keeps the dictation at the cursor (`DictationCursorBinding`). The session screen gives its
  /// reading (`SessionViewController.dictationFirst`); `false` keeps the caret of the start (`VoiceFieldBinding`).
  var dictationFirst: @MainActor () -> Bool = { false }

  /// The screen's send of the field for a Send from outside the screens, with the login of the press, registered as
  /// the field's last send (`SessionViewController+Voice`); `nil` = no screen sends this field.
  var onLockScreenSend: (@MainActor (ComposerSendLogin) -> Task<ComposerSendResult, Never>?)?

  /// Skrót dyktowania i mikrofon: zaczyna (albo pyta o trasę), gdy pole przyjmuje tekst; kończy zawsze.
  /// During a voice agent conversation they mute it, also with a read-only field.
  var canToggle: Bool { isActive || editable || conversationMuted != nil }

  /// The voice agent conversation of the screen: `nil` = none runs, otherwise whether it is muted.
  func renderConversation(muted: Bool?) {
    conversationMuted = muted
    renderButtons()
  }

  // MARK: - Wpięcie

  /// `sessionId`: the session whose message field this is; the app's microphone names it by its project and name
  /// (`nil`: a session without names).
  func install(
    in composer: ComposerView, store: RarogStore, sessionId: String? = nil,
    persistDraft: @escaping @MainActor () -> Void, draftOnDisk: (@MainActor () async -> Void)? = nil
  ) {
    self.composer = composer
    self.store = store
    self.sessionId = sessionId
    self.persistDraft = persistDraft
    self.draftOnDisk = draftOnDisk
    composer.installVoice(mic: buttons.mic, status: status)
    composer.installTopLine(band)
    buttons.onMic = { [weak self] in self?.toggle() }
    let services = services
    status.onSettings = { services.openSettings() }
    let edit = composer.onEdit
    composer.onEdit = { [weak self] in
      edit?()
      self?.noticeEdit()
    }
    // Zmiana pola z kodu ekranu (tekst nieudanej wysyłki, szkic, prompt po Esc) w trakcie nagrania
    // to nowy punkt startu jak pisanie — `textViewDidChange` jej nie zgłasza.
    let replace = composer.onReplace
    composer.onReplace = { [weak self] in
      replace?()
      self?.noticeReplace()
    }
    let selection = composer.onSelectionChange
    composer.onSelectionChange = { [weak self] in
      selection?()
      self?.noticeSelection()
    }
    // A field that takes focus during the recording shows its caret, and the next words go there; focus taken with
    // the caret already in place reports no selection change.
    observers.append(NotificationCenter.default.addObserver(
      forName: UITextView.textDidBeginEditingNotification, object: composer.textView, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.noticeSelection() }
    })
    let send = composer.onSend
    composer.onSend = { [weak self] in
      guard let self else {
        send?()
        return
      }
      self.send(send)
    }
    observers.append(NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.enteredBackground() }
    })
    observers.append(NotificationCenter.default.addObserver(
      forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.inBackground = false }
    })
  }

  /// Stan z rdzenia przy każdym renderze ekranu: czy pole przyjmuje tekst.
  func render(editable: Bool) {
    self.editable = editable
    // Pole przestało przyjmować tekst (decyzja, koniec sesji): nagranie kończy się z zatwierdzeniem.
    if !editable, let recorder, recorder.active {
      ending = ending ?? "field-locked"
      recorder.stop()
    }
    renderButtons()
  }

  // MARK: - Gesty

  func toggle() {
    if let recorder, recorder.active {
      // Drugie stuknięcie = „koniec, bierz to": ostatnie słowa wchodzą do pola.
      ending = ending ?? "stopped"
      recorder.stop()
      return
    }
    // A running conversation owns the microphone: the mic mutes it; dictation waits for the conversation's end.
    if conversationMuted != nil {
      onConversationMic?()
      return
    }
    guard editable, let composer, let store else { return }
    switch store.dictationRoute {
    case .ask:
      onAsk?()
    case .system:
      start(composer, engine: .system)
    case .soniox:
      start(composer, engine: .soniox)
    }
  }

  /// Ekran znika (inna sesja, wylogowanie, wyjście do listy).
  func leave() {
    handOff()
  }

  /// Ekran znika albo mikrofon przejmuje inne miejsce: hipoteza staje się tekstem, strumień w dół
  /// bez czekania (pola zaraz nie będzie), a stan pola ląduje w trwałym szkicu sesji.
  func handOff() {
    guard let recorder, recorder.active else { return }
    traceEnd(ending ?? "hand-off")
    if let field { field.write(SonioxText.fold(recorder.view.buffers)) }
    // A Send waiting for the last words still goes, with what the field holds now: leaving the screen is not
    // taking the message back.
    let pendingSend = sendWaiting ? idleWaiters : []
    detach()
    recorder.cancel()
    for wake in pendingSend { wake() }
    persistDraft?()
    finishBackgroundWorkAfterDraft()
  }

  /// The recording's use while its microphone is open (a recording still preparing reports none): it dictates into
  /// the field of its session, named by the session's project and name, never by the field's text.
  var microphoneUse: MicrophoneUse? {
    guard let recorder, recorder.microphoneOpened else { return nil }
    let live = recorder.live
    let session = sessionId.flatMap { store?.state.sessions[$0] }
    return MicrophoneUse(
      kind: .dictation, audio: live.audio, openAI: false, soniox: engine == .soniox && live.stream,
      phase: .dictating, subject: .of(session))
  }

  /// Ends the recording as the second tap does: the last words land in the field; its end line says
  /// `live-activity`.
  func endFromLockScreen() {
    guard let recorder, recorder.active else { return }
    ending = ending ?? "live-activity"
    // The background time comes before the stop, while the open microphone still keeps the app running.
    if inBackground { holdFinalization() }
    recorder.stop()
  }

  /// Ends the recording as Send during it does and, once the last words are in the field, sends the field through the
  /// screen (`onLockScreenSend`) with the login and the interface of this moment: a pairing or a server that changes
  /// meanwhile gets nothing. The task gives the result once the field's draft is on disk (`draftOnDisk`: the send
  /// emptied the field, and a refusal gives the text back), then writes its line. A second call while it runs, also
  /// after the recording ended, gets the same task. `nil`: nothing of this field to send (no recording whose
  /// microphone opened, no screen behind the field), or a Send of the screen already waits for the last words.
  func sendFromLockScreen() -> Task<LockScreenSend, Never>? {
    if let running = lockScreenSend, running.recording == recording { return running.task }
    guard let recorder, recorder.microphoneOpened, !sendWaiting, let store, let send = onLockScreenSend else {
      return nil
    }
    let login = ComposerSendLogin(store)
    ending = ending ?? DictationEndTrace.liveActivitySend
    // The background time comes before the stop, while the open microphone still keeps the app running.
    if inBackground { holdFinalization() }
    let handover = FieldSendHandover()
    waitForLastWords(recorder) { handover.give(send(login)) }
    let id = recording
    let task = Task { @MainActor [weak self, weak store, draftOnDisk] in
      let result = LockScreenSend(await handover.value()?.value)
      await draftOnDisk?()
      store?.trace(result.traceLine, budget: .voiceAgent)
      if let self, self.lockScreenSend?.recording == id { self.lockScreenSend = nil }
      return result
    }
    lockScreenSend = (id, task, handover)
    return task
  }

  func claimed(by center: DictationCenter) { microphoneCenter = center }

  // MARK: - Nagranie

  private func start(_ composer: ComposerView, engine: DictationEngine) {
    DictationCenter.shared.claim(self)
    self.engine = engine
    ending = nil
    field = dictationFirst() ? DictationCursorBinding(target: composer) : VoiceFieldBinding(target: composer)
    spoken = nil
    warned = false
    recording += 1
    let id = recording
    let services = services
    var deps = services.recorder(
      engine, mint: { [weak self] in await self?.mint() ?? .stop("") },
      trace: { [weak self] line in self?.store?.trace(line) })
    deps.sessionCeiling = Self.sessionCeiling
    let recorder = VoiceRecorder(
      deps: deps,
      handlers: .init(
        view: { [weak self] view in
          guard let self, self.recording == id else { return }
          self.show(view)
        },
        level: { [weak self] peak in self?.band.level(peak) },
        disabled: { [weak self] message in self?.serverDisabled(message) }))
    self.recorder = recorder
    recorder.start()
  }

  private func mint() async -> VoiceMint {
    guard let store else { return .stop("") }
    return VoiceMint(await store.mintVoiceToken())
  }

  private func show(_ view: VoiceView) {
    // A recording of this field that starts finishing in the background (silence, the session limit, a locked
    // field): its first finalizing view comes before the recorder closes the microphone.
    if view.phase == .finalizing, inBackground, field != nil { holdFinalization() }
    field?.show(view.buffers, final: view.phase == .idle)
    // The running phases stand in the band, the notices of an idle field under it.
    band.render(view)
    status.render(view.active ? VoiceView() : view, recordingInBand: view.active)
    renderButtons()
    onActiveChange?()
    announce(view)
    if view.phase == .idle { finished(view) }
    microphoneCenter?.changed(self)
  }

  private func finished(_ view: VoiceView) {
    traceEnd(ending ?? view.notice.map(DictationEndTrace.reason) ?? "ended")
    // A field `handOff` detached writes its draft and ends the background work there, after its waiting Send.
    guard field != nil else { return }
    field = nil
    // An end with no finalizing view (a stream that failed for good) took no background time yet, and its microphone
    // is closed: the draft write below gets it here.
    if inBackground { holdFinalization() }
    let waiters = idleWaiters
    idleWaiters = []
    for wake in waiters { wake() }
    // The last words are in the field: it goes to the durable draft, words said after the lock included, and a held
    // background work ends once the disk has it. A waiting Send took the field instead: writing the emptied field
    // here would delete the draft before the message is stored, and `draftOnDisk` waits for that send.
    if waiters.isEmpty { persistDraft?() }
    finishBackgroundWorkAfterDraft()
  }

  /// Człowiek pisał: w trakcie nagrania to nowy punkt startu, po nagraniu — odpowiedź na komunikat,
  /// który znika razem z nim.
  private func noticeEdit() {
    guard let recorder, recorder.active else {
      // Notices go; a running voice conversation keeps its row (`VoiceStatusOwner`).
      if !status.isHidden { status.noticeEdit() }
      return
    }
    if field?.fieldChanged() == true { recorder.rebase() }
  }

  /// Pole zmienione z kodu: w trakcie nagrania nowy punkt startu (własny zapis dyktowania się nie
  /// liczy); poza nagraniem nic — to nie odpowiedź człowieka na komunikat.
  private func noticeReplace() {
    guard let recorder, recorder.active, field?.fieldChanged() == true else { return }
    recorder.rebase()
  }

  /// The caret or the selection moved during the recording: at the cursor, a new place for the next words. A
  /// recording that already finishes keeps its place, so its last words never wait for a new recognition.
  private func noticeSelection() {
    guard let recorder, recorder.active, recorder.view.phase != .finalizing, field?.selectionChanged() == true else {
      return
    }
    recorder.rebase()
  }

  private func send(_ send: (() -> Void)?) {
    guard let recorder, recorder.active else {
      send?()
      return
    }
    ending = ending ?? "send"
    guard !sendWaiting else { return }
    waitForLastWords(recorder) { send?() }
  }

  /// Ends the recording like a second mic tap and runs `send` once the last words are in the field (at most the
  /// finalization limit), so the message carries the whole sentence and no late word lands in the emptied field. One
  /// send waits at a time (`sendWaiting`).
  private func waitForLastWords(_ recorder: VoiceRecorder, then send: @escaping @MainActor () -> Void) {
    // The waiter goes in before `stop()`: a recording with no stream yet (asking for the microphone permission) ends
    // synchronously, and a waiter added after that would miss this end and fire at the next recording's.
    sendWaiting = true
    idleWaiters.append { [weak self] in
      self?.sendWaiting = false
      send()
    }
    if recorder.view.phase != .finalizing { recorder.stop() }
  }

  /// Dyktowanie przestaje pisać do pola i nikogo już nie budzi. „Kończę…" porzuconego nagrania nie
  /// idzie do czytnika: po anulowaniu to zdanie byłoby nieprawdą.
  private func detach() {
    field = nil
    idleWaiters = []
    sendWaiting = false
    spoken = .finalizing
  }

  private func enteredBackground() {
    inBackground = true
    applyBackgroundRule()
  }

  /// The background rule for this field's recording, at the background and at every change of the rule's inputs
  /// while the app stays there. A recording whose microphone opened goes on while the rule keeps it: its text keeps
  /// landing in this field. A recording still preparing ends, so its microphone never opens in the background.
  private func applyBackgroundRule() {
    guard inBackground, let recorder, recorder.active else { return }
    // One that already finishes (a second tap, Send, an end from the Lock Screen, silence, the limit) keeps its own
    // end and gets the background time for its last words; its tile may go away meanwhile.
    if recorder.view.phase == .finalizing {
      holdFinalization()
      return
    }
    if store?.voiceAgent.background.keeps(running: recorder.microphoneOpened) == true {
      watchBackgroundRule()
      return
    }
    // Zejście w tło kończy nagranie; finalizacja dostaje chwilę w tle, tekst zostaje w polu.
    holdFinalization()
    ending = ending ?? "background"
    recorder.interrupt()
  }

  /// While the recording is kept in the background, the next change of the rule's inputs (the tile, the lock) applies
  /// the rule again. The change comes before the new value is in place, so the rule runs on the next main-actor turn.
  private func watchBackgroundRule() {
    guard !watchingRule, let background = store?.voiceAgent.background else { return }
    watchingRule = true
    let owner = WeakOwner(self)
    withObservationTracking {
      _ = background.keeps(running: true)
    } onChange: {
      Task { @MainActor in
        guard let self = owner.value as? ComposerDictation else { return }
        self.watchingRule = false
        self.applyBackgroundRule()
      }
    }
  }

  /// Background time for the finalization of this field's recording and the draft write after it; one at a time,
  /// ended in `finished`, `handOff` or the deinit. Without the server: the audio goes straight to Soniox, and the key
  /// of a retry has its own background work (`RarogStore.mintVoiceToken`). When the system's time runs out the
  /// adapter closes the task, and an end after that does nothing.
  private func holdFinalization() {
    guard backgroundWork == nil else { return }
    backgroundWork = store?.beginBackgroundWork("dyktowanie", needsServer: false)
  }

  /// One end line per recording of this field, on the voice agent budget: the app's 20 lines per hour would drop it
  /// behind other lines during a long recording. Only the reason word, never the text. The level lines of its frames and
  /// microphone follow on a budget of their own, so they never drop an end line; every end passes here while the
  /// recorder still holds them.
  private func traceEnd(_ reason: String) {
    guard engine != nil else { return }
    engine = nil
    store?.trace("dictation: ended \(reason)", budget: .voiceAgent)
    for line in recorder?.levels.lines ?? [] { store?.trace(line, budget: .dictationLevels) }
  }

  private func finishBackgroundWork() {
    guard let work = backgroundWork else { return }
    backgroundWork = nil
    store?.endBackgroundWork(work)
  }

  /// Ends a held background work once the disk confirmed the draft the field just handed over: the screen only
  /// queues that write, and a process suspended right after the work ends could be removed before the queue ran.
  /// The work is taken out first, so a recording that starts meanwhile holds its own.
  private func finishBackgroundWorkAfterDraft() {
    guard let work = backgroundWork else { return }
    guard let draftOnDisk else { return finishBackgroundWork() }
    backgroundWork = nil
    Task { @MainActor [store] in
      await draftOnDisk()
      store?.endBackgroundWork(work)
    }
  }

  /// Serwer odmówił drogi Soniox przy pobraniu klucza (404, 503 `voice_unconfigured`): rdzeń zapisuje odmowę
  /// (`sonioxOnServer`), tekst zostaje w polu, mikrofon też — następne stuknięcie otwiera ekran „Dyktowanie”.
  private func serverDisabled(_ message: String) {
    status.render(VoiceView(notice: .message(message)))
    Announcer.shared.say(message)
  }

  private func renderButtons() {
    let next = (recording: recorder?.active ?? false, editable: editable, conversationMuted: conversationMuted)
    if let last = renderedButtons, last == next { return }
    renderedButtons = next
    buttons.render(
      available: true, recording: next.recording, enabled: next.editable, conversationMuted: next.conversationMuted)
  }

  private func announce(_ view: VoiceView) {
    if spoken != view.phase {
      spoken = view.phase
      var quiet = view
      quiet.secondsLeft = nil
      let text = UICopy.voiceStatus(quiet)
      if !text.isEmpty { Announcer.shared.say(text) }
    }
    if let left = view.secondsLeft, !warned {
      warned = true
      Announcer.shared.say(UICopy.voiceLimitSpoken(seconds: left))
    }
  }
}

extension ComposerView: DictationCursorTarget {
  var isComposing: Bool { textView.markedTextRange != nil }

  var dictationSelection: NSRange {
    get { textView.selectedRange }
    set { textView.selectedRange = newValue }
  }

  var dictationFocused: Bool { textView.isFirstResponder }

  /// The recording's stretch only (`replaceText(in:with:)`); the selection follows `DictationAnchor`.
  func replaceDictation(_ range: NSRange, with replacement: String, selection: NSRange) {
    replaceText(in: range, with: replacement)
    textView.selectedRange = selection
    textView.scrollRangeToVisible(selection)
  }

  /// The caret of a focused field; an unfocused field shows none, so the dictation goes at the end.
  var dictationCaret: Int? { textView.isFirstResponder ? textView.selectedRange.location : nil }

  var dictationEdit: NSRange? { lastEdit?.range }

  /// Zapis dyktowania; a caret at the end of the dictated words follows them (`voiceCaret`).
  func writeDictation(_ value: String, region: VoiceRegion) {
    let selection = voiceCaret(
      old: textView.selectedRange, region: region, oldLength: (text as NSString).length,
      newLength: (value as NSString).length)
    text = value
    textView.selectedRange = selection
    textView.scrollRangeToVisible(selection)
  }
}
#endif
