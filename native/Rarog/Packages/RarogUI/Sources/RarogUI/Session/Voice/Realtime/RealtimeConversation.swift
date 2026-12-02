import Foundation
import RarogContract

// The voice conversation with OpenAI Realtime about what its host gives it (`Content`: instructions, later content,
// tools; the session screen's host is `VoiceAgentSessionHost`). Owner: voice agent.
//
// Flow: at the tap the Soniox speech key, the ephemeral OpenAI key from the server (injected providers; the app has
// no standing OpenAI key) and the audio engine start side by side (`RealtimeConversation+Start.swift`) → with both
// keys the socket with the ephemeral key → `session.update` with the host's instructions and tools → with the
// engine running and `session.updated` the conversation is ready (it listens from the engine start and buffers the
// microphone until then) → the user speaks to OpenAI, OpenAI answers with text and Soniox reads it aloud
// (`RealtimeConversation+Speech.swift`); there is no OpenAI voice. Everything that comes from the network or a tool
// checks two things:
// - generację rozmowy: koniec rozmowy (i każdy nowy start) podnosi numer, więc klucz, zdarzenie gniazda, wynik
//   narzędzia i start audio sprzed niego przepadają bez śladu (wzór `RarogStore+Voice.swift`, `mints == …`);
// - przerwaną odpowiedź: mowa rozmówcy (`input_audio_buffer.speech_started`) przerywa odpowiedzi w toku i grane
//   audio, a ich spóźnione delty, karty i wyniki narzędzi są odrzucane i nie wołają `response.create`. Over an
//   answer that plays the cut waits for the window of `RealtimeConversation+Noise.swift` (a short sound is noise);
//   OpenAI cancels nothing itself (`interrupt_response: false`), so the cut sends `response.cancel`. Tool calls
//   wait for that verdict.
//
// The app orders the answer (`create_response: false`): after `input_audio_buffer.committed` and a short grace in
// which further speech joins the turn (`RealtimeConversation+TurnGrace.swift`), first the host's new content
// (`conversation.item.create`), then `response.create`. The tool results of an answer go after its
// `response.done`, together, with one `response.create`. The OpenAI limit ends the conversation without a retry. At
// the thread boundary the host may order a response itself, one that calls no tool
// (`RealtimeConversation+AppOrder.swift`). Tool results and system items go out with the client's ids, and the host
// hears of each such item and of each tool call as OpenAI confirms it (`RealtimeConversation+Items.swift`).
//
// The conversation has no captions and no copy: its host's screen shows its state (`VoiceAgentIndicator`; the
// session screen in the status row of the message field) and its levels (`RealtimeConversation+Levels.swift`).
// The composer mic mutes it (`RealtimeConversation+Mute.swift`).

@MainActor
final class RealtimeConversation {
  let dependencies: Dependencies
  let content: Content
  let handlers: Handlers

  private(set) var phase = Phase.idle
  /// Version of the prompt of the last `show_prompt` while it stands in the message field; `nil` = none, or it left
  /// the field (sent, cleared, replaced by the user: ``promptLeftField()``).
  var fieldPrompt: Int?

  /// Levels for the voice agent button (`RealtimeConversation+Levels.swift`).
  var meter = RealtimeLevelMeter()
  var levelTimer: VoiceTimer?
  var lastLevels = RealtimeLevels.zero

  var generation = 0
  /// Key fetches, readiness and stage times of the start (`RealtimeConversation+Start.swift`).
  var starting = StartState()
  private var audioTask: Task<Void, Never>?
  private var socket: (any VoiceSocket)?
  /// The Realtime socket to OpenAI is open (a remote close ends the conversation, so it reads `false` only around
  /// the end).
  var socketOpen: Bool { socket != nil }
  /// The Soniox speech socket of this run is open.
  var speechOpen: Bool { tts.client?.isOpen == true }
  /// The clock time of the last microphone frame of this run, muted or not.
  private var lastInputAt: TimeInterval?
  /// Model, który serwer Raroga związał z kluczem krótkim (porównanie z `session.created`).
  private var keyModel: String?
  /// `session.update` wysłane, `session.updated` jeszcze nie.
  private var configuring = false
  private var budget: Int
  private var retriedInstructions = false
  /// The readiness gate: the audio engine runs and `session.updated` came (`RealtimeConversation+Start.swift`).
  /// Live microphone input and the answer paths wait for it; input before it waits in the start buffer.
  var audioRunning = false
  /// The composer mic muted the conversation: no microphone audio goes to OpenAI (`RealtimeConversation+Mute.swift`).
  /// Every conversation starts unmuted.
  var muted = false
  /// The utterance that a mute cut, or noise over the answer: its late VAD events order nothing, and its committed
  /// item leaves the conversation (`RealtimeConversation+Mute.swift`, `RealtimeConversation+Noise.swift`).
  var droppingUtterance = false
  /// Speech over an answer that plays: the window in which its end can make it noise, and the tool calls it holds
  /// (`RealtimeConversation+Noise.swift`).
  var bargeInWindow: BargeInWindow?
  /// After a noise verdict, until its utterance's `committed` is handled: the responses whose tool results wait, so
  /// the noise item leaves the conversation first (`RealtimeConversation+Noise.swift`). `nil`: nothing waits.
  var resultsAfterNoise: Set<String>?
  /// After a noise verdict, until its utterance's `committed` came or a counted `speech_started` showed it is not
  /// coming. The mute does not end it, so the thread boundary stays closed after the unmute while the noise item still
  /// stands (`RealtimeConversation+AppOrder.swift`).
  var noiseCommitAwaited = false
  /// Generacja, która ostatnia wołała `audio.start` — tylko ona może zatrzymać silnik po spóźnionym starcie.
  private var audioOwner = 0

  // Odpowiedzi i przerwania.
  var activeResponses: Set<String> = []
  var doneResponses: Set<String> = []
  var interrupted: Set<String> = []
  /// The answer owed to a closed utterance until the turn grace ends (`RealtimeConversation+TurnGrace.swift`).
  var turnGrace: TurnGrace?
  /// `committed` → `response.create` wysłane, `response.created` jeszcze nie.
  var awaitingResponse = false
  /// Wysłane `response.create` bez `response.created`, każde z numerem wymiany (`turnToken`) z chwili wysłania.
  /// Serwer tworzy odpowiedzi w kolejności zamówień, więc `response.created` zdejmuje pierwszy wpis.
  var orderedResponses: [Order] = []
  /// The kind of every response created in this run and its number in creation order (`responseCreated`).
  var created: [String: (kind: ResponseKind, number: Int)] = [:]
  /// Responses a cut already reported (`RealtimeConversation+Answer.swift`).
  var cutReported: Set<String> = []
  /// Kept utterances when the last response was ordered: more now means an utterance still waits for its answer.
  private var answeredUtterances = 0
  /// `response.create` odrzucone, bo serwer miał jeszcze odpowiedź w toku: ponowienie po jej `response.done`.
  var retryResponse = false
  /// The kind of the refused order while its retry waits (`nil`: none), so the retry goes out the same way and a cut
  /// that drops it names it (`RealtimeConversation+Answer.swift`).
  var retryKind: ResponseKind?
  /// The host heard of the current stay at the thread boundary (`RealtimeConversation+AppOrder.swift`).
  var boundaryNoted = false
  /// The report order whose response is held for its name check (`RealtimeConversation+ReportCheck.swift`).
  var report: ReportOrder?
  /// Numer „kolejki” wyników narzędzi: przerwanie mową go podnosi, więc wyniki sprzed niego przepadają.
  var turnToken = 0

  // Narzędzia.
  private var functionNames: [String: String] = [:]
  /// Wywołania odpowiedzi w kolejności przyjścia.
  var callsByResponse: [String: [String]] = [:]
  /// Responses that called any tool without `RealtimeToolSpec.noResponseAfterResult`: their results order a response
  /// (`RealtimeConversation+Tools.swift`). Kept per response as the model made it, so a call the mute drops later does
  /// not make the response quiet.
  var orderingResponses: Set<String> = []
  var results: [String: String] = [:]
  var asking: Set<String> = []
  var sending: Set<String> = []
  /// Work of tool calls whose task has not started yet, in call order (`run`).
  var unstartedWork: [UnstartedWork] = []
  /// Client ids of the items sent in this run and the call of each tool output (`RealtimeConversation+Items.swift`).
  var itemIds = ItemIds()

  // The prompt in the message field: the last version `show_prompt` gave, and the consent its send waits for.
  var promptVersion = 0
  var consent = RealtimePromptConsent()
  /// Kept utterances of the user in this run (noise and muted speech do not count): a host tool that waits for the
  /// user's word compares it (`RealtimeToolTurn`).
  var utterances = 0

  // Odtwarzanie: oś próbek silnika (`playedSamples`), na której leżą elementy odpowiedzi.
  // Playback and barge-in: `RealtimeConversation+Playback.swift`.
  var cursor = 0
  var items: [String: (response: String, start: Int, count: Int)] = [:]
  var itemOrder: [String] = []
  var playbackPending = false
  var speechStoppedAt: TimeInterval?

  /// Tokens, price and counters for `client.log` (`RealtimeConversation+Usage.swift`).
  var usage = UsageLog(startedAt: 0)
  /// Soniox speech of this run (`RealtimeConversation+Speech.swift`).
  var tts = SpeechState()
  /// What the host learns about the answers of this run (`RealtimeConversation+Answer.swift`).
  var answers = AnswerLog()
  /// The position on the input audio axis and the mark on it (`RealtimeConversation+InputMark.swift`).
  var inputMark = InputMarkState()

  init(dependencies: Dependencies, content: Content, handlers: Handlers) {
    self.dependencies = dependencies
    self.content = content
    self.handlers = handlers
    budget = content.budget
  }

  // MARK: - Start i koniec

  /// Otwiera rozmowę. Po końcu wolno wołać ponownie: nowa generacja, nowy klucz krótki, nowe gniazdo.
  func start() {
    switch phase {
    case .idle, .ended: break
    default: return
    }
    reset()
    generation += 1
    let generation = generation
    setPhase(.connecting)
    fetchStartKeys(generation: generation)
    startAudio(generation: generation)
  }

  /// End of the conversation: audio and socket closed, requests in flight invalidated (the ephemeral key fetch too),
  /// levels and speech back to zero. `detail`: what in the app closed it (`VoiceAgentWatch.Reason`), for the end
  /// line in `client.log`.
  func end(_ reason: End = .closed, detail: String? = nil) {
    if case .ended = phase { return }
    if phase == .idle { return }
    generation += 1
    starting.cancel()
    audioTask?.cancel()
    audioTask = nil
    socket?.close()
    socket = nil
    stopSpeech()
    closeBargeInWindow()
    dropTurnGrace()
    let spoken = speechTotal
    unstartedWork = []
    resultsAfterNoise = nil
    noiseCommitAwaited = false
    dependencies.audio.stop()
    audioRunning = false
    muted = false
    droppingUtterance = false
    configuring = false
    fieldPrompt = nil
    stopLevels()
    zeroLevels()
    handlers.speech(false)
    var line = usage.ended(reason, now: dependencies.scheduler.now, ordered: !orderedResponses.isEmpty)
    if case var .ended(summary) = line {
      summary.detail = detail
      summary.spoken = spoken
      line = .ended(summary)
    }
    handlers.diagnostic(line)
    setPhase(.ended(reason))
  }

  private func reset() {
    starting.cancel()
    starting = StartState(tappedAt: dependencies.scheduler.now)
    keyModel = nil
    configuring = false
    budget = content.budget
    retriedInstructions = false
    audioRunning = false
    muted = false
    droppingUtterance = false
    bargeInWindow = nil
    resultsAfterNoise = nil
    noiseCommitAwaited = false
    dropTurnGrace()
    activeResponses = []
    doneResponses = []
    interrupted = []
    awaitingResponse = false
    orderedResponses = []
    created = [:]
    cutReported = []
    answeredUtterances = 0
    retryResponse = false
    retryKind = nil
    boundaryNoted = false
    report = nil
    turnToken = 0
    functionNames = [:]
    callsByResponse = [:]
    orderingResponses = []
    results = [:]
    asking = []
    sending = []
    unstartedWork = []
    itemIds = ItemIds()
    promptVersion = 0
    consent = RealtimePromptConsent()
    utterances = 0
    fieldPrompt = nil
    cursor = dependencies.audio.playedSamples
    items = [:]
    itemOrder = []
    playbackPending = false
    speechStoppedAt = nil
    usage = UsageLog(startedAt: dependencies.scheduler.now)
    tts = SpeechState()
    answers = AnswerLog()
    inputMark = InputMarkState()
    lastInputAt = nil
  }

  /// A microphone frame of this run came within `seconds` by the conversation's clock.
  func inputFresh(within seconds: TimeInterval) -> Bool {
    guard let lastInputAt else { return false }
    return dependencies.scheduler.now - lastInputAt < seconds
  }

  func current(_ generation: Int) -> Bool {
    guard self.generation == generation else { return false }
    if case .ended = phase { return false }
    return true
  }

  func setPhase(_ next: Phase) {
    guard phase != next else { return }
    phase = next
    handlers.phase(next)
  }

  // MARK: - Gniazdo i sesja

  func connect(_ key: RealtimeEphemeralKey, speech: SonioxSpeechConfig, generation: Int) {
    startSpeech(speech, generation: generation)
    keyModel = key.model
    usage.model = key.model
    let request = RealtimeEndpoint.socketRequest(model: key.model, secret: key.value, auth: dependencies.socketAuth)
    let events = VoiceSocketEvents(
      opened: { [weak self] in
        guard let self, self.current(generation) else { return }
        self.configure()
      },
      message: { [weak self] text in
        guard let self, self.current(generation) else { return }
        self.receive(text, generation: generation)
      },
      closed: { [weak self] in
        guard let self, self.current(generation) else { return }
        self.socket = nil
        self.end(.dropped)
      })
    socket = dependencies.socket(request, events)
  }

  /// `session.update` with the host's instructions in the current budget and its tools: a text session, Soniox
  /// speaks the answers.
  private func configure() {
    let instructions = content.instructions(budget), tools = content.tools.map(\.schema)
    configuring = true
    send(RealtimeClientEvent.sessionUpdate(instructions: instructions, tools: tools, historyLimit: content.historyLimit))
  }

  func send(_ event: String) {
    socket?.send(text: event)
  }

  private func receive(_ text: String, generation: Int) {
    guard let event = RealtimeServerEvent.parse(text) else { return }
    apply(event)
    noteBoundary()
  }

  private func apply(_ event: RealtimeServerEvent) {
    switch event {
    case let .sessionCreated(model):
      // Model wiąże klucz krótki; inny w sesji to wpis w `client.log`, nie koniec rozmowy.
      if let expected = keyModel, let model, model != expected {
        handlers.diagnostic(.modelMismatch(expected: expected, actual: model))
      }
      handlers.diagnostic(.session(model: model ?? keyModel))
      if let model { usage.model = model }
    case .sessionUpdated:
      guard configuring else { return }
      configuring = false
      sessionConfigured()
    case let .error(error):
      handle(error)
    case let .speechStarted(itemId, audioStartMs):
      guard speechStartCounts() else { return }
      noteSpeechStart(item: itemId, ms: audioStartMs)
      // The server sends a noise's `committed` before any later `speech_started`: it is not coming now.
      noiseCommitAwaited = false
      releaseResultsAfterNoise()
      usage.speechStarted()
      handlers.diagnostic(.speechStarted(ms: audioStartMs))
      turnGraceSpeechStarted()
      speechOverAnswer(startMs: audioStartMs)
      handlers.speech(true)
    case let .speechStopped(audioEndMs):
      guard !muted, !droppingUtterance else { return }
      let length = RealtimeBargeIn.speechLength(startMs: inputMark.speechStart?.ms, endMs: audioEndMs)
      handlers.diagnostic(.speechStopped(ms: audioEndMs, lengthMs: length.map { Int(($0 * 1000).rounded()) }))
      handlers.speech(false)
      // Noise over the answer: the answer goes on, and its time to first audio is not this sound's.
      if noiseOverAnswer(endMs: audioEndMs) { return }
      speechStoppedAt = dependencies.scheduler.now
    case let .committed(itemId):
      // The first `committed` after a noise verdict is the noise's own.
      noiseCommitAwaited = false
      let start = takeSpeechStart()
      guard commitCounts(itemId) else {
        // A noise item left the conversation: the tool results that waited for it go now.
        releaseResultsAfterNoise()
        startTurnGrace(kept: false)
        return
      }
      committed(itemId, start: start)
    case let .responseCreated(id):
      responseCreated(id)
      reportResponseCreated(id)
    case let .textDelta(responseId, itemId, text):
      // A report's text waits for its name check (`RealtimeConversation+ReportCheck.swift`).
      guard !holdReportText(text, response: responseId, item: itemId) else { return }
      speak(text, response: responseId, item: itemId)
    case let .textDone(responseId, itemId):
      guard !holdReportTextDone(response: responseId, item: itemId) else { return }
      speechTextDone(item: itemId)
    case let .assistantItemAdded(itemId, previousId):
      speechItemAdded(itemId, previous: previousId)
      reportItemAdded(itemId)
    case let .itemAdded(id, kind, callId):
      itemConfirmed(id: id, kind: kind, callId: callId)
    case let .functionCallAdded(itemId, callId, name):
      functionNames[callId] = name
      if let itemId {
        itemConfirmed(id: itemId, kind: .functionCall, callId: callId)
        reportItemAdded(itemId)
      }
    case let .functionCall(responseId, callId, name, arguments):
      // A response the app ordered runs no tool (`RealtimeConversation+AppOrder.swift`).
      if created[responseId]?.kind == .app {
        if !interrupted.contains(responseId) { handlers.diagnostic(.toolRefused) }
        return
      }
      call(response: responseId, callId: callId, name: name.isEmpty ? functionNames[callId] ?? "" : name, arguments: arguments)
    case let .responseDone(id, status, error, usage):
      if let line = self.usage.done(id: id, status: status, usage: usage) { handlers.diagnostic(line) }
      let step = reportResponseDone(id, status: status)
      responseDone(id: id, status: status, error: error)
      reportAfterDone(step)
    case .other:
      return
    }
  }

  private func handle(_ error: RealtimeServerError) {
    switch error.kind {
    case .rateLimit:
      end(.openAILimit)
    case .instructionsTooLong where configuring && !retriedInstructions:
      retriedInstructions = true
      budget /= 2
      handlers.diagnostic(.instructionsRetry)
      configure()
    case .instructionsTooLong:
      end(.instructionsTooLong)
    case .activeResponse:
      // Zamówienie przegrało wyścig z odpowiedzią, której serwer jeszcze nie zamknął (zwykle przerwanej mową):
      // tego `response.create` serwer nie wykona, więc ponowienie idzie po jej `response.done`.
      handlers.diagnostic(.serverError(code: error.code ?? "unknown"))
      retryKind = orderedResponses.popLast()?.kind ?? .utterance
      awaitingResponse = !orderedResponses.isEmpty
      retryResponse = true
      updatePhase()
    case .other:
      if configuring {
        handlers.diagnostic(.settingsRefused(code: error.code ?? error.type ?? "unknown", param: error.param))
        end(.failed)
      } else {
        handlers.diagnostic(.serverError(code: error.code ?? error.type ?? "unknown"))
      }
    }
  }

  // MARK: - Audio

  private func startAudio(generation: Int) {
    let audio = dependencies.audio
    audioOwner = generation
    let handlers = RealtimeAudioHandlers(
      started: { [weak self] format in
        guard let self, self.current(generation) else { return }
        self.handlers.diagnostic(.audioStarted(format: format))
      },
      input: { [weak self] pcm, capturedAt in
        guard let self, self.current(generation) else { return }
        self.lastInputAt = self.dependencies.scheduler.now
        // Muted: the engine runs (playback, echo cancellation), but nothing goes out or counts.
        guard !self.muted else { return }
        // Before the readiness gate the start buffer keeps it (`RealtimeConversation+Start.swift`).
        guard self.audioRunning else {
          self.bufferStartInput(pcm, capturedAt: capturedAt)
          return
        }
        self.meter.input(pcm)
        self.sendInput(pcm, capturedAt: capturedAt)
      },
      playbackStarted: { [weak self] latency in
        guard let self, self.current(generation) else { return }
        self.playbackStarted(latency: latency)
      },
      drained: { [weak self] in
        guard let self, self.current(generation) else { return }
        self.drained()
      },
      interrupted: { [weak self] cause in
        guard let self, self.current(generation) else { return }
        self.handlers.diagnostic(.audioInterrupted(cause: cause))
        self.end(.audioInterrupted)
      },
      restarted: { [weak self] cause, lostPlayback in
        guard let self, self.current(generation) else { return }
        self.handlers.diagnostic(.audioRestarted(cause: cause))
        if lostPlayback { self.playbackLost() }
        // The start buffer stays: what the user said before the restart still goes out at the gate.
        self.zeroLevels()
      },
      startFailed: { [weak self] cause in
        guard let self, self.current(generation) else { return }
        self.handlers.diagnostic(.audioStartFailed(cause: cause))
      })
    audioTask = Task { [weak self] in
      do throws(VoiceMicError) {
        try await audio.start(handlers)
      } catch {
        guard let self, self.current(generation) else { return }
        self.end(.microphone(error))
        return
      }
      guard let self else {
        audio.stop()
        return
      }
      guard self.current(generation) else {
        // Rozmowa skończyła się w trakcie startu (np. pytania o zgodę na mikrofon). Silnik, który właśnie ruszył,
        // zatrzymuje tylko ten start, który jest wciąż ostatni: nowsza rozmowa mogła już wystartować ten sam silnik.
        if self.audioOwner == generation { audio.stop() }
        return
      }
      self.audioTask = nil
      self.engineStarted()
    }
  }

  /// Microphone audio to OpenAI's input buffer, live or from the start buffer: it counts in the usage and moves the
  /// input axis (`RealtimeConversation+InputMark.swift`).
  func sendInput(_ pcm: Data, capturedAt: TimeInterval?) {
    usage.input(pcm)
    send(RealtimeClientEvent.appendAudio(pcm))
    inputAppended(pcm, capturedAt: capturedAt)
  }

  // MARK: - Wypowiedź i odpowiedź

  /// The utterance is closed and counts now; its answer waits for the turn grace
  /// (`RealtimeConversation+TurnGrace.swift`). `start`: its `speech_started`, compared with the mark
  /// (`RealtimeConversation+InputMark.swift`).
  private func committed(_ itemId: String?, start: SpeechStart?) {
    guard audioRunning else { return }
    utterances += 1
    compareUtterance(itemId, start: start)
    if speechStoppedAt == nil { speechStoppedAt = dependencies.scheduler.now }
    startTurnGrace(kept: true)
    updatePhase()
  }

  /// The host's content that is new since the instructions or the last call, as a system item before a response is
  /// ordered: at the end of the turn grace, and before the other orders where the host asks (`noteBeforeOrder`).
  func syncContent() {
    guard let update = content.update() else { return }
    send(RealtimeClientEvent.systemItem(update, id: itemIds.next()))
  }

  /// A `response.create` sent before the last speech over the answer has neither its `response.created` nor its
  /// `activeResponse` error yet.
  var ordersBeforeSpeechPending: Bool { orderedResponses.contains { $0.token != turnToken } }

  /// A `response.create` without its `response.created`: the exchange number (`turnToken`) when it went out, its kind,
  /// and whether a cut already reported it (`RealtimeConversation+Answer.swift`).
  struct Order {
    let token: Int
    let kind: ResponseKind
    var cutReported = false
  }

  /// Orders a response with the number of the current exchange. A kept utterance not answered yet makes it that
  /// utterance's answer; otherwise it follows tool results (`flush`): every speech that counts cuts the tool work in
  /// flight first, so tool results never go out after a new utterance.
  func orderResponse() {
    order(utterances > answeredUtterances ? .utterance : .tools)
  }

  /// `response.create` of this kind; the app's order runs no tool (`RealtimeConversation+AppOrder.swift`).
  func order(_ kind: ResponseKind) {
    send(kind == .app ? RealtimeClientEvent.responseCreateWithoutTools() : RealtimeClientEvent.responseCreate())
    orderedResponses.append(Order(token: turnToken, kind: kind))
    answeredUtterances = utterances
    awaitingResponse = true
  }

  /// Odpowiedź zamówiona przed ostatnim przerwaniem mową należy do starej wymiany: anulowana i odrzucona, zanim
  /// przyjdzie jej audio albo narzędzie.
  private func responseCreated(_ id: String) {
    usage.created(id)
    let placed = orderedResponses.isEmpty ? Order(token: turnToken, kind: .utterance) : orderedResponses.removeFirst()
    created[id] = (placed.kind, created.count)
    awaitingResponse = !orderedResponses.isEmpty
    if placed.token != turnToken {
      // The cut that made the order stale reported it while it waited (`RealtimeConversation+Answer.swift`).
      cutReported.insert(id)
      interrupted.insert(id)
      send(RealtimeClientEvent.responseCancel(id))
      speechResponseCancelled(id)
    } else {
      activeResponses.insert(id)
    }
    updatePhase()
  }

  private func responseDone(id: String, status: String, error: RealtimeServerError?) {
    activeResponses.remove(id)
    doneResponses.insert(id)
    if status == "failed", let error, error.kind == .rateLimit {
      end(.openAILimit)
      return
    }
    speechResponseDone(id)
    var ordered = !interrupted.contains(id) && flush(id)
    if releaseHeldOrder(ordered: ordered) { ordered = true }
    if retryResponse {
      retryResponse = false
      // Within the turn grace the retry folds into the owed answer, ordered at the grace's end.
      if !ordered, turnGrace == nil {
        noteBeforeOrder()
        order(retryKind ?? .utterance)
      }
      retryKind = nil
    }
    updatePhase()
  }

  func updatePhase() {
    guard audioRunning else { return }
    if case .ended = phase { return }
    // Speech over the answer pauses it: the conversation listens until the window's verdict.
    // An answer item speaks until its Soniox synthesis and its playback are over, not until `response.done`.
    if bargeInWindow != nil {
      setPhase(.listening)
    } else if playbackPending || speechSpeaking {
      setPhase(.speaking)
    } else if !asking.isEmpty {
      setPhase(.checkingSession)
    } else if awaitingResponse || !activeResponses.isEmpty || !sending.isEmpty || speechWaiting {
      setPhase(.thinking)
    } else {
      setPhase(.listening)
    }
    noteBoundary()
  }
}
