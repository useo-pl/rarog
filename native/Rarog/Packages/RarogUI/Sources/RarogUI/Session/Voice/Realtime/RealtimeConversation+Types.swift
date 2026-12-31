import Foundation
import RarogContract

// Types of the voice conversation (`RealtimeConversation`): phases, end reasons, diagnostics, dependencies, the
// host's content and tools, event handlers. Owner: voice agent. Rules: `RealtimeConversation.swift`.

extension RealtimeConversation {
  enum Phase: Sendable, Equatable {
    case idle
    /// Until the audio engine starts; the keys, the socket and the session configuration may still run after it.
    case connecting
    /// From the engine start; before the readiness gate the microphone waits in the start buffer
    /// (`RealtimeConversation+Start.swift`).
    case listening
    /// Wypowiedź zamknięta, odpowiedź w drodze.
    case thinking
    case speaking
    /// The `ask_session` tool is running.
    case checkingSession
    case ended(End)
  }

  enum End: Sendable, Equatable {
    /// Zamknięcie z zewnątrz: „Zakończ”, `/clear`, zmiana sesji, tło, usunięcie klucza, wylogowanie…
    case closed
    /// Serwer nie ma klucza OpenAI.
    case keyMissing
    /// OpenAI odrzucił klucz serwera.
    case keyRejected
    /// Limit konta OpenAI (429 przy kluczu krótkim, `error` albo nieudana odpowiedź z kodem limitu).
    case openAILimit
    /// Serwer Raroga dławi pobieranie kluczy krótkich.
    case throttled
    /// The server wants a newer app, with its sentence.
    case appOutdated(String?)
    /// Klucza krótkiego nie dało się pobrać (sieć, serwer).
    case unavailable
    /// Instrukcje ponad limit także po próbie z połową budżetu.
    case instructionsTooLong
    /// Błąd konfiguracji sesji po stronie OpenAI.
    case failed
    /// Gniazdo zamknięte przez drugą stronę albo sieć.
    case dropped
    case microphone(VoiceMicError)
    /// System przerwał audio (rozmowa telefoniczna, Siri, zmiana trasy).
    case audioInterrupted
    /// Soniox speech is off on the server, or its Soniox key does not work (404, `companion-speech-unconfigured`).
    case speechOff
    /// The Soniox speech key could not be fetched (network, server, Soniox) or does not fit the app.
    case speechUnavailable
    /// Soniox speech failed during the conversation (a dropped socket, an error frame, a refused key).
    case speechFailed
    /// The conversation reached its length limit from its start (`VoiceAgentSession.sessionLimit`).
    case sessionLimit
  }

  /// Why a conversation fell asleep (`VoiceAgentSession.asleepReason`): the ends that leave a conversation with the
  /// loop to resume.
  enum AsleepReason: Sendable, Equatable {
    /// The conversation's length limit (`VoiceAgentSession.sessionLimit`).
    case sessionLimit
    /// The system interrupted the audio.
    case audioInterrupted
    /// The socket to OpenAI closed.
    case dropped
    /// No Soniox speech key.
    case speechKeyMissing
    /// The socket to Soniox closed or failed.
    case speechDropped
    /// The connection to the Rarog server was lost.
    case serverLost

    /// Name of the reason in a log line.
    var traceName: String {
      switch self {
      case .sessionLimit: "session-limit"
      case .audioInterrupted: "audio-interrupted"
      case .dropped: "dropped"
      case .speechKeyMissing: "speech-key-missing"
      case .speechDropped: "speech-dropped"
      case .serverLost: "server-lost"
      }
    }
  }

  /// Who ordered a response: a closed utterance of the user, the results of the model's tools, or the app itself at
  /// the thread boundary (`RealtimeConversation+AppOrder.swift`).
  enum ResponseKind: Sendable, Equatable {
    case utterance
    case tools
    case app
  }

  /// A conversation item the host may later delete (`deleteItems`): a system item, a tool call or a tool result.
  enum ItemKind: Sendable, Equatable {
    case system
    case functionCall
    case functionOutput
  }

  /// Zdarzenie diagnostyczne bez treści, do `client.log` (`RarogStore.trace`) przez ekran rozmowy.
  enum Diagnostic: Sendable, Equatable {
    /// From the end of the user's speech (VAD) to the start of the answer's playback, output latency included.
    case firstAudio(milliseconds: Int)
    /// Błąd serwera, który nie kończy rozmowy; sam kod.
    case serverError(code: String)
    /// OpenAI refused `session.update` and the conversation ends: the error's code and the field it names.
    case settingsRefused(code: String, param: String?)
    /// Instrukcje ponad limit: druga próba z połową budżetu.
    case instructionsRetry
    /// `session.created` z innym modelem niż ten, który serwer Raroga związał z kluczem krótkim. Model ustawia
    /// serwer, ale klient z kluczem krótkim mógłby go nadpisać.
    case modelMismatch(expected: String, actual: String)
    /// Co przerwało audio: zdarzenie systemu z jego polami i trasa.
    case audioInterrupted(cause: String)
    /// Silnik audio wystartował od nowa po zmianie konfiguracji (rozmowa trwa).
    case audioRestarted(cause: String)
    /// The model `session.created` names (`nil`: the event names none).
    case session(model: String?)
    /// The audio engine runs: input port, sample rate and channels, output port (no device names).
    case audioStarted(format: String)
    /// The conversation got ready (`RealtimeConversation+Start.swift`), with the stage times from the tap.
    case ready(StartTimes)
    /// The start buffer reached its limit; later chunks before the readiness gate are dropped.
    case startBufferFull
    /// The audio engine did not start: the step and the system error code (`RealtimeAudioHandlers.startFailed`).
    case audioStartFailed(cause: String)
    /// Server VAD heard the start of speech: its `audio_start_ms` (`nil`: the event carried none).
    case speechStarted(ms: Int?)
    /// Server VAD heard the end of speech: its `audio_end_ms` and the length of the speech by the VAD's times
    /// (``RealtimeBargeIn/speechLength(startMs:endMs:)``; `nil` without both times).
    case speechStopped(ms: Int?, lengthMs: Int?)
    /// Speech within the turn grace joined the closed utterance, this long after its `committed`
    /// (`RealtimeConversation+TurnGrace.swift`).
    case turnJoined(milliseconds: Int)
    /// The composer mic muted or unmuted the conversation (`RealtimeConversation+Mute.swift`).
    case muted
    case unmuted
    /// VAD heard speech over the answer end within the window: noise, the answer goes on
    /// (`RealtimeConversation+Noise.swift`).
    case noiseIgnored
    /// Tokens and price of one response (`RealtimeConversation+Usage.swift`).
    case response(UsageLine)
    /// End of the conversation with its reason, time, counters and total.
    case ended(EndSummary)
    /// Soniox speech: the first text of an answer item went to Soniox.
    case speechStart
    /// From the end of the user's speech (VAD) to the first PCM from Soniox.
    case speechFirstPCM(milliseconds: Int)
    /// Soniox finished the synthesis of an answer item.
    case speechEnd
    /// Speech over the answer stopped the synthesis of an answer item (Soniox `cancel`, or it never started).
    case speechCancel
    /// Soniox failed (`SonioxSpeech.Failure.logCode`); the conversation ends, except at an error that ends one stream
    /// (`SonioxSpeech.Failure.endsStreamOnly`).
    case speechError(code: String)
    /// Characters, generated audio and price of the Soniox speech of one response.
    case speechResponse(number: Int, SpeechCount)
    /// A shown prompt placed the mark (`RealtimeConversation+InputMark.swift`): pending (`nil`), then at this input
    /// position, in ms.
    case showMark(ms: Int?)
    /// A kept utterance compared with the mark: the `audio_start_ms` of its `speech_started` (`nil`: none), the mark
    /// (`nil`: pending), and whether it began after the mark.
    case utteranceCompared(startMs: Int?, markMs: Int?, after: Bool)
    /// The consent sent nothing at a `send_prompt` of the session screen (`RealtimePromptConsent`).
    case sendRefused(RealtimePromptConsent.Refusal)
    /// A response the app ordered called a tool: the call did not run (`RealtimeConversation+AppOrder.swift`).
    case toolRefused
    /// The first order of a report did not name its session: its response is dropped unheard, with the count of the
    /// words held (`RealtimeConversation+ReportCheck.swift`).
    case reportMissed(words: Int)
    /// The report was ordered once more after that miss, with no new item.
    case reportOrderedAgain
    /// The second order missed too: the report is dropped, with the count of the words held.
    case reportDropped(words: Int)

    var traceLine: String {
      switch self {
      case let .firstAudio(milliseconds): "voice-agent: first audio \(milliseconds) ms"
      case let .serverError(code): "voice-agent: server error \(code)"
      case let .settingsRefused(code, param):
        "voice-agent: settings refused \(code) at \(String((param ?? "unknown").prefix(80)))"
      case .instructionsRetry: "voice-agent: instructions over the limit, retry with half the budget"
      case let .modelMismatch(expected, actual):
        "voice-agent: session model \(Self.name(actual)) differs from the key model \(Self.name(expected))"
      case let .audioInterrupted(cause): "voice-agent: audio ended by \(cause)"
      case let .audioRestarted(cause): "voice-agent: audio restarted after \(cause)"
      case let .session(model): "voice-agent: session \(model.map(Self.name) ?? "unknown")"
      case let .audioStarted(format): "voice-agent: audio started (\(format))"
      case let .ready(times): times.traceLine
      case .startBufferFull: "voice-agent: start buffer full"
      case let .audioStartFailed(cause): "voice-agent: audio start failed at \(cause)"
      case let .speechStarted(ms): "voice-agent: speech started at \(Self.inputTime(ms))"
      case let .speechStopped(ms, length):
        "voice-agent: speech stopped at \(Self.inputTime(ms)), length \(Self.inputTime(length))"
      case let .turnJoined(milliseconds): "voice-agent: turn joined after \(milliseconds) ms"
      case .muted: "voice-agent: muted"
      case .unmuted: "voice-agent: unmuted"
      case .noiseIgnored: "voice-agent: noise ignored"
      case let .response(line): line.traceLine
      case let .ended(summary): summary.traceLine
      case .speechStart: "voice-agent: tts start"
      case let .speechFirstPCM(milliseconds): "voice-agent: tts first pcm \(milliseconds) ms"
      case .speechEnd: "voice-agent: tts end"
      case .speechCancel: "voice-agent: tts cancel"
      case let .speechError(code): "voice-agent: tts error \(code)"
      case let .speechResponse(number, count): "voice-agent: response \(number) \(count.traceText)"
      case let .showMark(ms): "voice-agent: show mark \(ms.map { "\($0) ms" } ?? "pending")"
      case let .utteranceCompared(startMs, markMs, after):
        "voice-agent: utterance start \(startMs.map { "\($0) ms" } ?? "none") vs mark "
          + "\(markMs.map { "\($0) ms" } ?? "pending"): " + (after ? "after" : "not-after")
      case let .sendRefused(refusal): "voice-agent: send refused (\(refusal.rawValue))"
      case .toolRefused: "voice-agent: tool call refused in an app response"
      case let .reportMissed(words): "voice-agent: report missed its name at order 1, \(words) words held"
      case .reportOrderedAgain: "voice-agent: report ordered again"
      case let .reportDropped(words): "voice-agent: report dropped at order 2, \(words) words held"
      }
    }

    /// A VAD time or length for the log, `none` when the events carried no time.
    static func inputTime(_ value: Int?) -> String { value.map { "\($0) ms" } ?? "none" }

    /// A name from OpenAI (model, response status) for the log: name characters only, at most 64, so the field
    /// cannot carry other content.
    static func name(_ model: String) -> String {
      let allowed = model.unicodeScalars.prefix(64).filter {
        CharacterSet.alphanumerics.contains($0) || "-._".unicodeScalars.contains($0)
      }
      return String(String.UnicodeScalarView(allowed))
    }
  }

  struct Dependencies {
    var keys: any RealtimeEphemeralKeyProvider
    var socket: RealtimeSocketFactory
    var audio: any RealtimeAudio
    var scheduler: any VoiceScheduler
    /// The audio engine's host clock, the clock of the input's capture times (`RealtimeAudioHandlers.input`): the
    /// moment of a show is noted on it (`RealtimeConversation+InputMark.swift`).
    var hostClock: @MainActor () -> TimeInterval
    var socketAuth: RealtimeEndpoint.SocketAuth
    /// Soniox speaks the answers (`RealtimeConversation+Speech.swift`); there is no OpenAI voice.
    var speech: Speech

    init(
      keys: any RealtimeEphemeralKeyProvider, socket: @escaping RealtimeSocketFactory, audio: any RealtimeAudio,
      scheduler: any VoiceScheduler, hostClock: @escaping @MainActor () -> TimeInterval = RealtimeHostClock.now,
      socketAuth: RealtimeEndpoint.SocketAuth = RealtimeEndpoint.socketAuth, speech: Speech
    ) {
      self.keys = keys
      self.socket = socket
      self.audio = audio
      self.scheduler = scheduler
      self.hostClock = hostClock
      self.socketAuth = socketAuth
      self.speech = speech
    }

    /// Gniazdo produkcyjne (`RealtimeNetwork`); klucze, audio i zegar podaje ekran rozmowy.
    static func production(
      keys: any RealtimeEphemeralKeyProvider, audio: any RealtimeAudio, scheduler: any VoiceScheduler, speech: Speech
    ) -> Dependencies {
      Dependencies(keys: keys, socket: RealtimeNetwork.socket, audio: audio, scheduler: scheduler, speech: speech)
    }
  }

  /// What the conversation talks about and what the model can do in it, from its host (`VoiceAgentHost`): the
  /// instructions with the opening content, the content that arrives later, and the tools. The conversation knows
  /// no session, field or screen; the session screen's host is `VoiceAgentSessionHost`.
  struct Content {
    /// Character budget of the opening content; the conversation halves it once when OpenAI refuses the
    /// instructions as too long.
    var budget: Int
    /// The instructions of `session.update` with the opening content in `budget` characters. Every call starts the
    /// later content over from what it put in.
    var instructions: @MainActor (_ budget: Int) -> String
    /// The text of a system item with the content that is new since the instructions or the last update; `nil` =
    /// nothing new. It goes at the end of the turn grace, before the answer to a closed utterance is ordered.
    var update: @MainActor () -> String?
    /// The tools in the order of the `session.update` schema.
    var tools: [RealtimeToolSpec]
    /// `update` goes before every `response.create`, not only at the end of the turn grace: after tool results,
    /// before an order held for fixes, before the retry of a refused order and before the app's order (`orderByApp`).
    var updateBeforeEveryOrder = false
    /// Tokens of the conversation after the instructions that OpenAI keeps before it drops the oldest items
    /// (`RealtimeInstructions.session`); `nil`: OpenAI's own limit.
    var historyLimit: Int?
  }

  struct Handlers {
    var phase: @MainActor (Phase) -> Void
    /// Server VAD heard speech start (`true`) or its end (`false`); the end of the conversation also gives `false`.
    var speech: @MainActor (Bool) -> Void
    /// Input and output levels, at most one event per ``RealtimeLevelMeter/interval``.
    var levels: @MainActor (RealtimeLevels) -> Void
    var diagnostic: @MainActor (Diagnostic) -> Void
    /// A spoken answer played out whole, or speech cut what was in flight (`RealtimeConversation+Answer.swift`).
    var answer: @MainActor (AnswerEvent) -> Void = { _ in }
    /// A sound over an answer that plays opened the noise window (`RealtimeConversation+Noise.swift`), at this many
    /// kept utterances of the user.
    var soundOverAnswer: @MainActor (Int) -> Void = { _ in }
    /// The same events as `answer`, with the response each is about (`RealtimeConversation+Answer.swift`).
    var answerDetail: @MainActor (AnswerDetail) -> Void = { _ in }
    /// The conversation reached the thread boundary (`atThreadBoundary`), once per arrival: an app order goes now.
    var atBoundary: @MainActor () -> Void = {}
    /// OpenAI added an item the host may delete later: its id, its kind, and the call id of a tool call or result.
    /// Called as OpenAI confirms the item (`RealtimeConversation+Items.swift`).
    var itemAdded: @MainActor (_ id: String, _ kind: ItemKind, _ callId: String?) -> Void = { _, _, _ in }
    /// A report the app ordered (`orderByApp(_:id:reportOn:)`) missed its session's name twice, and nothing of it was
    /// heard: the id of the order's system item (`nil`: the order had none), which stays in the conversation
    /// (`RealtimeConversation+ReportCheck.swift`).
    var reportDropped: @MainActor (_ itemId: String?) -> Void = { _ in }
  }
}

/// Where `show_prompt` put the prompt (`VoiceAgentDraft`); the conversation tells the model without the field
/// content.
enum RealtimePromptPlacement: Sendable, Equatable {
  /// The field was empty: the prompt stands alone in it.
  case alone
  /// The prompt stands on a new line under the user's text.
  case underUserText
  /// The previous prompt, untouched, stood alone in the field: the new one took its place.
  case replacedAlone
  /// The previous prompt, untouched, stood under the user's text: the new one took its place.
  case replacedUnderUserText
  /// The user edited the previous prompt: the new one goes on a new line under it, nothing removed.
  case underEditedPrompt
  /// Nothing written: the field is hidden or read-only; the reason goes to the model.
  case refused(reason: String)

  /// The prompt stands alone in the field, so a send takes only it (and the attachments).
  var alone: Bool { self == .alone || self == .replacedAlone }
}

/// What `show_prompt` did in the message field: where the prompt went, and whether attachments wait in the bar
/// (a send takes them too).
struct RealtimePromptShown: Sendable, Equatable {
  let placement: RealtimePromptPlacement
  let attachments: Bool

  init(placement: RealtimePromptPlacement, attachments: Bool = false) {
    self.placement = placement
    self.attachments = attachments
  }
}

/// One tool of a conversation host: its name and schema for `session.update`, the counter it adds to in the end line
/// of `client.log`, and what a call does.
struct RealtimeToolSpec {
  enum Tally: Sendable, Equatable {
    /// A question that checks content (`asks` in the end line).
    case ask
    /// A send of a prompt (`sends` in the end line).
    case send
  }

  let name: String
  /// The function schema (`type`, `name`, `description`, `parameters`) in `session.update`.
  let schema: [String: Any]
  let tally: Tally?
  /// What a call with these JSON arguments does. The conversation asks when the call comes (before speech over the
  /// answer may hold it), so it must change nothing the user would notice: a host may only note the call's moment
  /// (count a show, take a counter for a send). The effects live in the returned action, which the conversation
  /// performs once nothing holds the call.
  let action: @MainActor (_ arguments: String) -> RealtimeToolAction
  /// A call of this tool places the show's mark at its moment, before anything can hold it: the yes to a prompt it
  /// shows counts only in an utterance that began after it (`RealtimePromptConsent`). The session screen's
  /// `showPrompt` action places it itself.
  var marksShow = false
  /// No response follows this tool's result when every call of its response is such a tool: the results go out and
  /// nothing is ordered (`flush`). Next to any other tool in one response, and after a refusal of this tool
  /// (`RealtimeConversation.isToolError`), the response is ordered as usual.
  var noResponseAfterResult = false
}

/// What the conversation does with a tool call. The prompt pair keeps its rules in the conversation (the version, the
/// consent of `RealtimePromptConsent`, once per prompt); the host gives the effects and the words.
enum RealtimeToolAction {
  /// The result for the model at once (encoded result or error), e.g. a missing argument.
  case answer(String)
  /// Work that ends with the result for the model. `checking`: the phase is `checkingSession` while it runs,
  /// otherwise `thinking`.
  case work(checking: Bool, @MainActor () async -> String)
  /// Work as above that learns the call's moment (``RealtimeToolTurn``), so the host can wait for the user's word the
  /// way the prompt pair does: not in the response that asked, and after a kept utterance since.
  case workAtTurn(checking: Bool, @MainActor (RealtimeToolTurn) async -> String)
  /// Shows a prompt to the user with the next version.
  case showPrompt(@MainActor (_ version: Int) -> RealtimePromptOutcome)
  /// Sends the prompt of the last `showPrompt` with its version → the result for the model. `refusals`: the answers
  /// when nothing is sent.
  case sendPrompt(refusals: RealtimePromptRefusals, @MainActor (_ version: Int) async -> String)
}

/// The moment of a tool call, as the conversation saw it when the call came: the response that made the call and the
/// user's kept utterances in this run so far (`RealtimeConversation.utterances`).
struct RealtimeToolTurn: Sendable, Equatable {
  let response: String
  let utterances: Int
  /// The mark of the last shown prompt stands placed, and a kept utterance since began after it by the VAD's time
  /// (`RealtimeConversation+InputMark.swift`). Every doubt reads `false`.
  var utteranceAfterMark = false
  /// A sentence of the app armed to lead an answer still holds and has not played out yet
  /// (`RealtimeConversation+AppSpeech.swift`): the user has not heard all of it.
  var leadUnheard = false
  /// The call's id at OpenAI, which its output item carries too; `nil` for a moment read without a call.
  var callId: String?
  /// The item of the user's last kept utterance in this run, which the host may delete; `nil` before the first.
  var utteranceItem: String?
  /// Calls `response` made up to and with this one; a later call of the same response is not counted yet.
  var callsInResponse = 1
}

/// What a `showPrompt` effect did, as the encoded result for the model.
enum RealtimePromptOutcome {
  /// The prompt stands where the user sees it; the send waits for the user's answer.
  case shown(String)
  /// Nothing shown; the prompt state does not change.
  case refused(String)
}

/// The host's encoded answers of a `sendPrompt` call that sends nothing.
struct RealtimePromptRefusals {
  /// No prompt was shown in this conversation.
  let noPrompt: String
  /// The last prompt no longer stands (sent, cleared, replaced).
  let promptGone: String
  /// The app lost the target since the start (logout, unpairing, another server).
  let unreachable: String
  /// No clear yes yet: the same response as the show, no utterance after it, or none since an attempt.
  let notConfirmed: String
  /// A sound over a playing answer came after the user's last word.
  let soundAfterWord: String
}
