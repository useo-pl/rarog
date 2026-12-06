#if os(iOS)
import AVFAudio
import Foundation
import UIKit

/// Mikrofon dyktowania na `AVAudioEngine`: wejście → `AVAudioConverter` do 16 kHz mono →
/// ramki PCM s16le po 100 ms (`PCMFramer`). Właściciel: dyktowanie.
///
/// The microphone opens with the system's voice processing, as the voice agent does (`DictationAudioOpen`): a built-in
/// microphone on some devices delivers a loud constant noise in plain recording, while the system's own call and
/// voice-chat path is clean. When the system refuses it, dictation records as plain `.record`.
///
/// Ramki powstają na wątku audio i jadą na główny `DispatchQueue.main.async` — w kolejności
/// przyjścia, więc spłukanie ostatniej ramki (też przez główną kolejkę, po zdjęciu podsłuchu)
/// stoi zawsze za wszystkimi wcześniejszymi. Przerwanie przez system (rozmowa, Siri, zmiana wejścia,
/// restart usług audio) to zdarzenie `onInterrupt`, nie błąd: tekst zostaje w polu.
@MainActor
final class MicrophoneCapture: VoiceMicrophone {
  /// Replaced by `resetEngine` when its voice processing does not turn off; the observers bind to the engine `start`
  /// ends with.
  private var engine = AVAudioEngine()
  private var pipeline: AudioPipeline?
  private var onFrame: (@MainActor (VoiceFrame) -> Void)?
  private var onInterrupt: (@MainActor () -> Void)?
  private var tapInstalled = false
  private var running = false
  /// Sesja audio aktywna — `stop` oddaje ją innym apkom także po nieudanym starcie silnika.
  private var sessionActive = false
  private var observers: [any NSObjectProtocol] = []
  /// The path `start` opened; `nil` before it and after `stop`.
  private var processing: DictationProcessing?
  /// Engine configuration changes of this recording (`reconfigured`).
  private var restarts = DictationRestarts()
  /// The input port the recording opened on, for `DictationRestarts`; its identity never goes to a log.
  private var startPort: DictationInputPort?
  /// The route's first input, the input node's formats and the session, as `start` opened them (the level lines).
  private(set) var input: MicrophoneInput?

  /// The levels before conversion while the microphone records (`AudioPipeline`).
  var tapLevels: MicrophoneTapLevels? { pipeline?.tapLevels }

  func start(
    onFrame: @escaping @MainActor (VoiceFrame) -> Void, onInterrupt: @escaping @MainActor () -> Void
  ) async throws(VoiceMicError) {
    guard await Self.permission() else { throw .denied }
    self.onFrame = onFrame
    self.onInterrupt = onInterrupt
    restarts = DictationRestarts()
    do {
      processing = try DictationAudioOpen.open(self)
    } catch {
      stop()
      throw error
    }
    running = true
    observe()
  }

  /// Frames from the audio thread to `onFrame` on the main actor, in the order of capture.
  private func delivery() -> @Sendable ([VoiceFrame]) -> Void {
    { [weak self] frames in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, let deliver = self.onFrame else { return }
          for frame in frames { deliver(frame) }
        }
      }
    }
  }

  /// A tap on the engine's node; frames go to `deliver` from the audio thread (`RealtimeMessenger`). The function
  /// is `nonisolated`: a closure passed to `installTap` in a method of this class would inherit main-actor
  /// isolation, and Swift 6 (SE-0423) adds an isolation check to a closure given to an Objective-C API — on the
  /// audio thread that is the `_dispatch_assert_queue_fail` trap (a crash at the first dictation on iPhone).
  /// Dictation UI tests use a fake microphone; `MicrophoneTapTests` checks this path
  /// on a running engine.
  nonisolated static func installTap(
    on node: AVAudioNode, format: AVAudioFormat?, pipeline: AudioPipeline,
    deliver: @escaping @Sendable ([VoiceFrame]) -> Void
  ) {
    node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
      let frames = pipeline.process(buffer)
      guard !frames.isEmpty else { return }
      deliver(frames)
    }
  }

  func flush() async {
    guard running else { return }
    // A configuration change from here on restarts nothing: a restart would put the tap back and deliver frames
    // after the last one. `onFrame` stays, so the frames already on the way still arrive.
    restarts.finish()
    // Po zdjęciu podsłuchu wątek audio nie dołoży już ramki; ostatnia, niepełna jedzie główną
    // kolejką ZA wszystkimi, które są już w drodze.
    removeTap()
    let last = pipeline?.flush()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          if let last { self.onFrame?(last) }
          continuation.resume()
        }
      }
    }
  }

  func stop() {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    removeTap()
    if engine.isRunning { engine.stop() }
    onFrame = nil
    onInterrupt = nil
    pipeline = nil
    running = false
    processing = nil
    startPort = nil
    if sessionActive {
      sessionActive = false
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
  }

  private func removeTap() {
    guard tapInstalled else { return }
    tapInstalled = false
    engine.inputNode.removeTap(onBus: 0)
  }

  /// Rozmowa, Siri, zmiana wejścia (słuchawki), restart usług audio — mikrofon przestaje dawać
  /// próbki, więc nagranie kończy się tak, jak przy zejściu w tło. A configuration change of the engine with
  /// voice processing on the same input restarts the engine instead (`reconfigured`).
  private func observe() {
    let center = NotificationCenter.default
    let interrupt: @Sendable (Notification) -> Void = { [weak self] note in
      let began: Bool
      if note.name == AVAudioSession.interruptionNotification {
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        began = raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
      } else {
        began = true
      }
      guard began else { return }
      MainActor.assumeIsolated { self?.onInterrupt?() }
    }
    let reconfigure: @Sendable (Notification) -> Void = { [weak self] _ in
      MainActor.assumeIsolated { self?.reconfigured() }
    }
    observers = [
      center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: interrupt),
      center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: interrupt),
      center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main, using: reconfigure),
    ]
  }

  /// An engine configuration change: a restart with the same pipeline when `DictationRestarts` allows it (its
  /// converter follows a new format, the framer keeps its remainder), nothing while the recording finishes, otherwise
  /// an interruption; a failed restart is an interruption too.
  private func reconfigured() {
    guard running else { return }
    let outcome = restarts.change(
      at: ProcessInfo.processInfo.systemUptime, processing: processing, port: Self.inputPort(), startPort: startPort)
    switch outcome {
    case .ignore: return
    case .interrupt:
      onInterrupt?()
      return
    case .restart: break
    }
    guard let pipeline else {
      onInterrupt?()
      return
    }
    removeTap()
    if engine.isRunning { engine.stop() }
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      onInterrupt?()
      return
    }
    Self.installTap(on: node, format: format, pipeline: pipeline, deliver: delivery())
    tapInstalled = true
    engine.prepare()
    do {
      try engine.start()
    } catch {
      onInterrupt?()
    }
  }

  /// The route's first input port now; `nil` = no input.
  private static func inputPort() -> DictationInputPort? {
    AVAudioSession.sharedInstance().currentRoute.inputs.first.map {
      DictationInputPort(type: $0.portType.rawValue, uid: $0.uid)
    }
  }

  /// What the level lines say about the input: the route's first port, the node's formats, the session and the device.
  /// Never `portName`, the port's `uid` or the device's name.
  private static func facts(
    session: AVAudioSession, node: AVAudioInputNode, format: AVAudioFormat, processing: DictationProcessing
  ) -> MicrophoneInput? {
    guard let port = session.currentRoute.inputs.first else { return nil }
    let selected = port.selectedDataSource
    var system = utsname()
    uname(&system)
    let machine = withUnsafeBytes(of: &system.machine) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return MicrophoneInput(
      port: port.portType.rawValue, dataSource: selected?.dataSourceName, sampleRate: format.sampleRate,
      channels: Int(format.channelCount), nodeInputChannels: Int(node.inputFormat(forBus: 0).channelCount),
      sessionChannels: session.inputNumberOfChannels, preferredPort: session.preferredInput?.portType.rawValue,
      polarPattern: selected?.selectedPolarPattern?.rawValue,
      sources: port.dataSources?.map(\.dataSourceName) ?? [],
      session: AudioSessionFacts(
        mode: session.mode.rawValue, gain: session.inputGain, gainSettable: session.isInputGainSettable,
        device: machine, system: UIDevice.current.systemVersion, processing: processing))
  }

  /// The permission is already granted, so `start` asks nothing.
  static var permissionGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }

  /// Zgoda na mikrofon; pytanie systemowe tylko przy pierwszym razie.
  private static func permission() async -> Bool {
    switch AVAudioApplication.shared.recordPermission {
    case .granted: true
    case .denied: false
    default: await AVAudioApplication.requestRecordPermission()
    }
  }

  private static func error(_ error: any Error) -> VoiceMicError {
    let code = AVAudioSession.ErrorCode(rawValue: (error as NSError).code)
    switch code {
    case .cannotInterruptOthers?, .insufficientPriority?, .isBusy?: return .busy
    default: return .failed
    }
  }
}

/// The steps `DictationAudioOpen` runs, on the shared audio session and this engine.
extension MicrophoneCapture: DictationAudioSteps {
  /// The voice agent's session. A connected hands-free headset is dictation's input, as in the conversation
  /// (`.allowBluetoothHFP`; the `.voiceChat` mode would apply it by itself, it stands here because it is meant).
  /// Dictation plays nothing, but `.defaultToSpeaker` keeps the route the agent's clean recording runs on (the
  /// speaker, not the receiver). Plain recording (`record`) keeps the built-in microphone.
  func voiceChat() throws(VoiceMicError) {
    do {
      try AVAudioSession.sharedInstance().setCategory(
        .playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
    } catch {
      throw Self.error(error)
    }
  }

  /// Plain recording without voice processing. In both categories (neither mixes with others) other audio goes quiet
  /// for the recording and comes back after it (`notifyOthersOnDeactivation` in `stop`).
  func record() throws(VoiceMicError) {
    do {
      try AVAudioSession.sharedInstance().setCategory(.record, mode: .default, options: [])
    } catch {
      throw Self.error(error)
    }
  }

  func activate() throws(VoiceMicError) {
    do {
      try AVAudioSession.sharedInstance().setActive(true)
      sessionActive = true
    } catch {
      throw Self.error(error)
    }
  }

  /// Both I/O nodes, as the voice agent sets them; a node already in the asked state is left alone.
  func voiceProcessing(_ enabled: Bool) throws(VoiceMicError) {
    do {
      let input = engine.inputNode, output = engine.outputNode
      if input.isVoiceProcessingEnabled != enabled { try input.setVoiceProcessingEnabled(enabled) }
      if output.isVoiceProcessingEnabled != enabled { try output.setVoiceProcessingEnabled(enabled) }
    } catch {
      throw .failed
    }
  }

  /// The input format is read after voice processing changed it (rate, channel count).
  func startEngine(_ processing: DictationProcessing) throws(VoiceMicError) {
    let session = AVAudioSession.sharedInstance()
    guard session.isInputAvailable else { throw .unavailable }
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0,
      let pipeline = AudioPipeline(input: format, processing: processing)
    else { throw .unavailable }
    Self.installTap(on: node, format: format, pipeline: pipeline, deliver: delivery())
    tapInstalled = true
    engine.prepare()
    do {
      try engine.start()
    } catch {
      removeTap()
      if engine.isRunning { engine.stop() }
      throw Self.error(error)
    }
    self.pipeline = pipeline
    startPort = Self.inputPort()
    input = Self.facts(session: session, node: node, format: format, processing: processing)
  }

  /// The old engine has no tap and does not run (`startEngine` leaves none after a throw); it goes with its voice
  /// processing state. Nothing observes an engine yet: `observe` binds to this one once `start` succeeds.
  func resetEngine() {
    removeTap()
    if engine.isRunning { engine.stop() }
    engine = AVAudioEngine()
  }
}

/// Konwersja i cięcie na ramki. Używana z wątku audio (podsłuch) i raz z głównego (spłukanie),
/// więc pod zamkiem; konwerter trzyma stan próbkowania między blokami.
final class AudioPipeline: @unchecked Sendable {
  private let lock = NSLock()
  private var converter: AVAudioConverter
  private let output: AVAudioFormat
  private let voiceProcessing: Bool
  private var framer = PCMFramer()
  private var tap = MicrophoneTapLevels()

  /// The levels before conversion so far.
  var tapLevels: MicrophoneTapLevels {
    lock.lock()
    defer { lock.unlock() }
    return tap
  }

  /// With `processing` on, a multichannel input takes channel 0 instead of a downmix (`MicrophoneConverter`).
  init?(input: AVAudioFormat, processing: DictationProcessing) {
    let voiceProcessing = processing == .on
    guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
      let converter = MicrophoneConverter.make(from: input, to: output, voiceProcessing: voiceProcessing)
    else { return nil }
    self.converter = converter
    self.output = output
    self.voiceProcessing = voiceProcessing
  }

  func process(_ buffer: AVAudioPCMBuffer) -> [VoiceFrame] {
    lock.lock()
    defer { lock.unlock() }
    measure(buffer)
    // Konwerter przyjmuje wyłącznie swój format wejścia; podsłuch potrafi oddać bufor w innym (inny układ
    // kanałów węzła, zmiana trasy audio) i wtedy KAŻDY blok odpadał z „required condition is false”.
    if !buffer.format.isEqual(converter.inputFormat) {
      tap.rebuilds += 1
      guard let rebuilt = MicrophoneConverter.make(from: buffer.format, to: output, voiceProcessing: voiceProcessing)
      else { return [] }
      converter = rebuilt
    }
    let ratio = output.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
    guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
    let source = OneShotInput(buffer)
    var error: NSError?
    let status = converter.convert(to: converted, error: &error) { _, inputStatus in
      source.next(inputStatus)
    }
    guard status != .error, let channel = converted.floatChannelData?[0] else { return [] }
    return framer.push(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
  }

  /// The tap buffer's levels per channel, before the converter downmixes them; float buffers only.
  private func measure(_ buffer: AVAudioPCMBuffer) {
    let channels = Int(buffer.format.channelCount)
    tap.buffer(rate: buffer.format.sampleRate, channels: channels)
    guard let data = buffer.floatChannelData else { return }
    let interleaved = buffer.format.isInterleaved
    let stride = buffer.stride
    let frames = Int(buffer.frameLength)
    for channel in 0..<min(channels, MicrophoneTapLevels.maxChannels) {
      let start = interleaved ? UnsafePointer(data[0]) + channel : UnsafePointer(data[channel])
      tap.add(channel: channel, samples: start, count: frames, stride: stride)
    }
  }

  func flush() -> VoiceFrame? {
    lock.lock()
    defer { lock.unlock() }
    return framer.flush()
  }
}

/// Blok wejścia konwertera: oddaje bufor podsłuchu raz, potem „na razie nic" — nie „koniec
/// strumienia", bo wtedy konwerter zgubiłby stan próbkowania przed następnym blokiem.
private final class OneShotInput: @unchecked Sendable {
  private var buffer: AVAudioPCMBuffer?

  init(_ buffer: AVAudioPCMBuffer) {
    self.buffer = buffer
  }

  func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
    guard let buffer else {
      status.pointee = .noDataNow
      return nil
    }
    self.buffer = nil
    status.pointee = .haveData
    return buffer
  }
}
#endif
