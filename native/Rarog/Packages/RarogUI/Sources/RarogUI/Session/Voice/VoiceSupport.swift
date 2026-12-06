import Foundation
import RarogContract
import RarogCore

// Styki dyktowania: zegar, gniazdo strumienia, mikrofon i wynik pobrania klucza. Nagrywarka
// (`VoiceRecorder`) i klient strumienia (`SonioxStream`) dostają je wstrzyknięte, więc ich reguły
// testują się na macOS bez mikrofonu, sieci i czekania. Właściciel: dyktowanie.

/// Rytm dyktowania, w sekundach.
public struct VoiceTiming: Sendable, Equatable {
  /// Opóźnienia kolejnych prób połączenia. Trzy próby — potem decyduje człowiek, nie pętla. Budżet wraca do
  /// pełna dopiero przy ramce wyniku (`SonioxStream`), nie przy samym otwarciu gniazda.
  public var reconnectDelays: [TimeInterval] = [0.4, 1.2, 3]
  /// Najkrótszy odstęp między pobraniami klucza. Lustro `VOICE_TOKEN_MIN_INTERVAL_MS` serwera (jeden klucz
  /// na 3 s): próba czeka co najmniej tyle od poprzedniego pobrania, inaczej serwer odpowie 429. To nie
  /// jest limit apki (godzinnego sufitu apka nie liczy), tylko zgranie rytmu prób z dławikiem serwera.
  public var minMintInterval: TimeInterval = 3
  /// Soniox wymaga ruchu co ≤ 20 s; keepalive leci tylko wtedy, gdy audio nie płynie.
  public var keepalive: TimeInterval = 15
  /// Ile czekamy na ostatnie słowa po `finalize` i końcu strumienia.
  public var finalizeTimeout: TimeInterval = 2.5
  /// Speech recorded before the first connection is ready waits for it (`SonioxStream`); above this much audio the
  /// oldest goes. The backlog goes in one burst and Soniox catches up at about speech rate, so the wait for the last
  /// words grows by the backlog sent.
  public var backlogLimit: TimeInterval = 5
  /// How long a stop waits for the first connection when speech is still waiting for it. Past it (or when that
  /// attempt fails) the recording ends with the failure notice and the text already in the field.
  public var stopConnectWait: TimeInterval = 3
  /// Tyknięcie licznika (cisza, limit, odliczanie).
  public var tick: TimeInterval = 1
  /// Minuta ciszy kończy nagrywanie — otwarty mikrofon kosztuje baterię i sesję.
  public var silenceLimit: TimeInterval = 60
  /// How many seconds before the session limit the "m:ss left" countdown shows.
  public var limitWarning: TimeInterval = 120
  /// The session limit when the server gives no `maxSessionSeconds` (the system route has no key at all); a host's
  /// cap (`VoiceRecorder.Deps.sessionCeiling`) can lower it.
  public var defaultMaxSession: TimeInterval = 900

  public init() {}

  public static let production = VoiceTiming()
}

/// Próg „to nie jest mowa" na szczycie amplitudy ramki (0…1), ok. −40 dBFS: cisza z redukcją szumu
/// ma szczyty 0,001–0,005, najcichsza wypowiedź w tramwaju przebija 0,05.
let voiceSilencePeak: Float = 0.01

/// Zegar dyktowania: czas monotoniczny i timery na głównym aktorze.
@MainActor
protocol VoiceScheduler: AnyObject {
  /// Sekundy czasu monotonicznego.
  var now: TimeInterval { get }
  func schedule(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> VoiceTimer
}

/// Uchwyt timera; `cancel()` jest idempotentne.
@MainActor
final class VoiceTimer {
  private var onCancel: (@MainActor () -> Void)?

  init(onCancel: @escaping @MainActor () -> Void) {
    self.onCancel = onCancel
  }

  func cancel() {
    onCancel?()
    onCancel = nil
  }
}

/// Zegar produkcyjny: zadanie na głównym aktorze z `Task.sleep`.
@MainActor
final class TaskVoiceScheduler: VoiceScheduler {
  var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  func schedule(after seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) -> VoiceTimer {
    let task = Task { @MainActor in
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      work()
    }
    return VoiceTimer { task.cancel() }
  }
}

/// Zdarzenia gniazda strumienia. **Gniazdo nie woła ich synchronicznie** w trakcie zakładania
/// (otwarcie przychodzi najwcześniej w następnym obrocie), a po `close()` nie woła żadnego.
struct VoiceSocketEvents {
  var opened: @MainActor () -> Void
  var message: @MainActor (String) -> Void
  /// Zamknięcie ORAZ błąd — dla klienta to ten sam przypadek: strumienia już nie ma.
  var closed: @MainActor () -> Void
}

/// Gniazdo WebSocket do Soniox (produkcja: `URLSessionVoiceSocket`).
@MainActor
protocol VoiceSocket: AnyObject {
  func send(text: String)
  func send(data: Data)
  func close()
}

/// Adres, lista protokołów WebSocket (`Sec-WebSocket-Protocol`, niesie klucz tymczasowy — `SonioxKey`)
/// i zdarzenia.
typealias VoiceSocketFactory = @MainActor (URL, [String], VoiceSocketEvents) -> any VoiceSocket

/// Ramka dźwięku: PCM s16le 16 kHz mono, 100 ms, i szczyt amplitudy (z niego liczy się cisza).
struct VoiceFrame: Sendable, Equatable {
  let pcm: Data
  let peak: Float

  /// 16 000 samples of 2 bytes per second.
  static let bytesPerSecond = 32_000
}

/// Odmowa mikrofonu — zdanie po polsku składa `UICopy`.
public enum VoiceMicError: Error, Sendable, Equatable {
  /// Człowiek nie dał zgody (albo ją cofnął) — ponawianie bez Ustawień nie ma sensu.
  case denied
  /// Urządzenie nie ma wejścia audio.
  case unavailable
  /// Mikrofon zajęty (rozmowa, inna apka nagrywa).
  case busy
  case failed
}

/// Mikrofon: ramki z wątku audio dostarczane na głównym aktorze, w kolejności.
@MainActor
protocol VoiceMicrophone: AnyObject {
  /// Prosi o zgodę (pytanie systemowe potrafi stać minutę) i otwiera wejście.
  func start(
    onFrame: @escaping @MainActor (VoiceFrame) -> Void, onInterrupt: @escaping @MainActor () -> Void
  ) async throws(VoiceMicError)
  /// Wypycha ostatnią, niepełną ramkę — po wszystkich wcześniejszych.
  func flush() async
  /// Zwalnia mikrofon. Idempotentne.
  func stop()
  /// The input the open microphone records from, for the level lines; `nil` before `start` and for a fake microphone.
  var input: MicrophoneInput? { get }
  /// The levels of the input before conversion so far; `nil` once stopped and for a fake microphone.
  var tapLevels: MicrophoneTapLevels? { get }
}

extension VoiceMicrophone {
  var input: MicrophoneInput? { nil }
  var tapLevels: MicrophoneTapLevels? { nil }
}

/// The audio input a recording came from, read when the microphone opens: the route's port type and data source, the
/// input node's format, the session's input channels and the route's other choices. Never the port's name or the
/// device's name, which can carry a person's name.
struct MicrophoneInput: Sendable, Equatable {
  /// `AVAudioSession.Port` raw value, e.g. `MicrophoneBuiltIn`.
  var port: String
  /// The selected data source's name (e.g. `Bottom`); `nil` when the port has none selected.
  var dataSource: String?
  /// The input node's output format, which the converter gets.
  var sampleRate: Double
  var channels: Int
  /// The input node's input format channel count.
  var nodeInputChannels = 0
  /// `AVAudioSession.inputNumberOfChannels`.
  var sessionChannels = 0
  /// The session's preferred input port type; `nil` = none set.
  var preferredPort: String? = nil
  /// The selected data source's polar pattern raw value; `nil` = none.
  var polarPattern: String? = nil
  /// The names of the port's data sources.
  var sources: [String] = []
  var session: AudioSessionFacts? = nil
}

/// The audio session and the device at microphone open: mode, input gain, model identifier, system version and whether
/// voice processing runs.
struct AudioSessionFacts: Sendable, Equatable {
  /// `AVAudioSession.Mode` raw value.
  var mode: String
  var gain: Float
  var gainSettable: Bool
  /// The model identifier (`utsname.machine`, e.g. `iPhone18,3`), never the device's name.
  var device: String
  /// The iOS version.
  var system: String
  /// Voice processing on, or plain recording after the system refused it (`DictationAudioOpen`).
  var processing: DictationProcessing
}

/// Wynik pobrania klucza w języku strumienia: zdania już złożone (`UICopy`).
enum VoiceMint: Sendable, Equatable {
  case token(VoiceToken)
  /// Serwer odmówił drogi Soniox — jedno zdanie; mikrofon zostaje, a następne stuknięcie otwiera ekran
  /// „Dyktowanie”.
  case disabled(String)
  /// Bez kolejnej próby: za szybko, bramka wersji, wylogowanie, koniec dyktowania.
  case stop(String)
  /// Kolejna próba ma sens (sieć, 5xx).
  case retry(String)

  init(_ outcome: VoiceTokenOutcome) {
    switch outcome {
    case let .token(token): self = .token(token)
    case let .disabled(message): self = .disabled(message ?? UICopy.voiceDisabled)
    // Zdanie apki: mówi, co zrobić (odczekać), a nie tylko co się stało.
    case .rateLimited: self = .stop(UICopy.voiceRateLimited)
    case let .refused(message): self = .stop(message)
    case .loggedOut, .cancelled: self = .stop("")
    case let .failed(message): self = .retry(message ?? UICopy.voiceMintFailed)
    }
  }
}

/// Dlaczego rozpoznawanie mowy Apple (trasa systemowa) nie ruszyło albo przerwało nagranie. Strumień Soniox
/// tego błędu nie zwraca.
public enum DictationFailure: Sendable, Equatable, CaseIterable {
  /// Brak zgody na rozpoznawanie mowy (odmowa albo cofnięta w Ustawieniach).
  case speechDenied
  /// Rozpoznawanie mowy zablokowane na urządzeniu (Czas przed ekranem, profil).
  case speechRestricted
  /// Język bez rozpoznawania.
  case localeUnsupported
  /// Brak zasobów rozpoznawania na urządzeniu.
  case assetsMissing
  /// Serwery rozpoznawania Apple nieosiągalne.
  case appleServerUnreachable
  /// Dyktowanie (albo Siri) wyłączone w ustawieniach systemu.
  case dictationDisabled
  case engineFailed
}

/// Strumień rozpoznawania pod nagrywarką: Soniox (`SonioxStream`) albo rozpoznawanie Apple (trasa systemowa).
/// Zdarzenia oddaje przez `SonioxStream.Handlers`, dopiero po `start()`; `done` woła raz.
@MainActor
protocol DictationStream: AnyObject {
  /// Wołane PRZED otwarciem mikrofonu: zgoda na rozpoznawanie, język, zasoby. Błąd = nagranie się nie zaczyna,
  /// a mikrofon zostaje zamknięty. Strumień porzucony po `prepare()` nie dostaje już żadnego wywołania.
  func prepare() async -> DictationFailure?
  func start()
  /// PCM s16le 16 kHz mono, ramki 100 ms (`VoiceFrame`).
  func sendAudio(_ pcm: Data)
  func finish()
  func abort()
  func resetBuffers()
  var buffers: VoiceBuffers { get }
  /// `true`: `start()` may run before the microphone opens, so the connection is set up while the microphone opens
  /// and the stream keeps the speech until it is ready (`SonioxStream`). The recorder does it only when the
  /// microphone permission is already granted, so no system prompt stands between the tap and the key fetch.
  /// Default (extension): `false`, `start()` after the microphone.
  var startsBeforeMicrophone: Bool { get }
  /// Times of the first connection that carried audio; `nil` until then and for a stream without one.
  var readiness: DictationReadiness? { get }
}

extension DictationStream {
  var startsBeforeMicrophone: Bool { false }
  var readiness: DictationReadiness? { nil }
}

/// Clock times (`VoiceScheduler.now`) of the connection that first carried audio, and the audio sent to it in one
/// burst when it opened.
struct DictationReadiness: Sendable, Equatable {
  /// The key request of that attempt.
  var keyRequested: TimeInterval
  /// The key in hand.
  var keyReceived: TimeInterval
  /// The socket open and configured: audio flows.
  var streaming: TimeInterval
  /// Seconds of audio sent in the burst.
  var backlog: TimeInterval
}

/// The trace line of a recording that got ready (microphone open and the first connection streaming): stage times in
/// whole milliseconds from the tap, never any text or audio.
enum DictationReadyTrace {
  static func line(tap: TimeInterval, microphoneOpen: TimeInterval, readiness: DictationReadiness) -> String {
    func ms(_ seconds: TimeInterval) -> Int { Int((seconds * 1000).rounded()) }
    let ready = max(microphoneOpen, readiness.streaming)
    return "dictation: ready after \(ms(ready - tap)) ms (microphone \(ms(microphoneOpen - tap)) ms, "
      + "key \(ms(readiness.keyReceived - readiness.keyRequested)) ms, "
      + "socket \(ms(readiness.streaming - readiness.keyReceived)) ms), backlog \(ms(readiness.backlog)) ms"
  }
}

/// The reason word of `dictation: ended <reason>` for a recording that ended by itself, from its notice; never the
/// notice's sentence (a key refusal carries the server's text).
enum DictationEndTrace {
  /// The word of a recording that a Send from outside the app's screens ended (`ComposerDictation.sendFromLockScreen`).
  static let liveActivitySend = "live-activity-send"

  static func reason(_ notice: VoiceNotice) -> String {
    switch notice {
    case .silence: "silence"
    case .sessionLimit: "session-limit"
    case .interrupted: "interrupted"
    case .streamFailed: "stream-failed"
    case .microphone: "microphone"
    case .dictation: "dictation-failed"
    case .message: "refused"
    }
  }
}

/// The level lines of a recording, each within the 200 characters of a trace line: how many frames and how many
/// reached `voiceSilencePeak` with percentiles of each frame's peak, RMS and signed mean; the same for the first second
/// against the rest; the microphone input and the session; the levels before conversion per channel. Peak about 3–4×
/// the RMS is steady noise, a mean close to the peak a DC offset, a peak far above the RMS clicks, a loud first second
/// a start transient. Never any audio or text; no lines for a recording without frames.
struct DictationLevelTrace {
  /// Set when the microphone opens; `nil` = a fake microphone, or none opened.
  var input: MicrophoneInput?
  /// The microphone's levels before conversion; `nil` = a fake microphone.
  var tap: MicrophoneTapLevels?
  /// Frames of the first second (100 ms each) in the time split.
  static let firstSecondFrames = 10
  private var peaks: [Float] = []
  private var rms: [Float] = []
  private var means: [Float] = []

  /// Adds one microphone frame (`VoiceFrame.pcm`: s16le samples).
  mutating func add(_ frame: VoiceFrame) {
    var sum: Double = 0
    var squares: Double = 0
    let count = frame.pcm.count / 2
    frame.pcm.withUnsafeBytes { bytes in
      for index in 0..<count {
        let value = Double(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32768
        sum += value
        squares += value * value
      }
    }
    peaks.append(frame.peak)
    rms.append(count == 0 ? 0 : Float((squares / Double(count)).squareRoot()))
    means.append(count == 0 ? 0 : Float(sum / Double(count)))
  }

  /// Every line of the recording, written together at its end; empty without frames.
  var lines: [String] {
    guard let line, let timeLine else { return [] }
    return ([line, timeLine] + inputLines + [tap?.line].compactMap { $0 }).map(Self.fit)
  }

  /// The whole recording's levels.
  var line: String? {
    guard !peaks.isEmpty else { return nil }
    let peak = peaks.sorted(), rms = rms.sorted(), mean = means.sorted()
    let voiced = peaks.filter { $0 >= voiceSilencePeak }.count
    let f = Self.format, p = Self.percentile
    return "dictation: levels \(peaks.count) frames, \(voiced) voiced; "
      + "peak p10 \(f(p(peak, 10))) p50 \(f(p(peak, 50))) p90 \(f(p(peak, 90))) max \(f(peak[peak.count - 1])); "
      + "rms p50 \(f(p(rms, 50))) p90 \(f(p(rms, 90))); mean p50 \(f(p(mean, 50)))"
  }

  /// Peak and RMS p50 of the first second against the rest: a start transient or a gain ramp against a steady floor.
  var timeLine: String? {
    guard !peaks.isEmpty else { return nil }
    let split = Self.firstSecondFrames
    func part(_ peaks: ArraySlice<Float>, _ rms: ArraySlice<Float>) -> String {
      guard !peaks.isEmpty else { return "peak p50 - rms p50 -" }
      let f = Self.format, p = Self.percentile
      return "peak p50 \(f(p(peaks.sorted(), 50))) rms p50 \(f(p(rms.sorted(), 50)))"
    }
    return "dictation: levels by time; first 1 s \(part(peaks.prefix(split), rms.prefix(split))); "
      + "rest \(part(peaks.dropFirst(split), rms.dropFirst(split)))"
  }

  /// The input line (route and channels, the data sources last, as they are the part cut to fit) and the session line;
  /// `dictation: input -` alone without the facts.
  var inputLines: [String] {
    guard let input else { return ["dictation: \(Self.inputPart(nil))"] }
    let sources = input.sources.isEmpty ? "-" : input.sources.joined(separator: ",")
    let route = "dictation: \(Self.inputPart(input)); node in \(input.nodeInputChannels) ch; "
      + "session \(input.sessionChannels) ch; preferred \(input.preferredPort ?? "-"); "
      + "polar \(input.polarPattern ?? "-"); sources \(sources)"
    guard let session = input.session else { return [route] }
    let gain = String(format: "%.2f", Double(session.gain))
    return [
      route,
      "dictation: session mode \(session.mode); gain \(gain) settable \(session.gainSettable ? "yes" : "no"); "
        + "device \(session.device) iOS \(session.system); \(session.processing.trace)",
    ]
  }

  /// `input <port> <data source or -> <rate> Hz <channels> ch`, or `input -` without the facts.
  static func inputPart(_ input: MicrophoneInput?) -> String {
    guard let input else { return "input -" }
    return "input \(input.port) \(input.dataSource ?? "-") \(Int(input.sampleRate.rounded())) Hz \(input.channels) ch"
  }

  /// `RarogStore.trace` keeps 200 characters of a line; a longer one ends in `…` here, so the cut is visible.
  static func fit(_ line: String) -> String {
    line.count <= 200 ? line : String(line.prefix(199)) + "…"
  }

  /// Nearest rank of an ascending, non-empty list, in integers (floating point would make 10 % of 30 frames rank 4).
  static func percentile(_ sorted: [Float], _ percent: Int) -> Float {
    let rank = max(1, (percent * sorted.count + 99) / 100)
    return sorted[rank - 1]
  }

  /// Four decimals, the same in every app language; a mean that rounds to zero prints without a minus.
  static func format(_ value: Float) -> String {
    let text = String(format: "%.4f", Double(value))
    return text == "-0.0000" ? "0.0000" : text
  }
}
