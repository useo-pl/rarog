import Foundation

// How dictation opens its audio: the system's voice processing first, plain recording when the system refuses
// it. The steps run against `DictationAudioSteps`, which `MicrophoneCapture` implements on `AVAudioSession` and
// `AVAudioEngine`; the order and the fallback are tested without a device. Owner: dictation.

/// Whether the open microphone runs the system's voice processing.
enum DictationProcessing: Sendable, Equatable {
  /// `.playAndRecord`, mode `.voiceChat`, voice processing on the engine's input and output nodes.
  case on
  /// The system refused one of those steps: `.record`, mode `.default`, voice processing off.
  case fallback

  /// The level lines' word for it.
  var trace: String {
    switch self {
    case .on: "processing on"
    case .fallback: "processing off (fallback)"
    }
  }
}

/// The steps that open dictation's audio session and engine.
@MainActor
protocol DictationAudioSteps: AnyObject {
  /// Category `.playAndRecord`, mode `.voiceChat`, a connected hands-free headset as the input.
  func voiceChat() throws(VoiceMicError)
  /// Category `.record`, mode `.default`, no options: the path without voice processing.
  func record() throws(VoiceMicError)
  func activate() throws(VoiceMicError)
  func voiceProcessing(_ enabled: Bool) throws(VoiceMicError)
  /// Reads the input format, installs the tap and starts the engine; on a throw it leaves no tap and no running engine.
  func startEngine(_ processing: DictationProcessing) throws(VoiceMicError)
  /// Replaces the engine with a new one, which has no voice processing.
  func resetEngine()
}

@MainActor
enum DictationAudioOpen {
  /// Voice processing first: a built-in microphone on some devices delivers a loud constant noise in plain recording,
  /// while the system's own call and voice-chat path is clean. Any refusal on that path (the category, the activation,
  /// voice processing, an unusable input format or an engine that does not start with it) turns voice processing off
  /// and opens plain recording; only that path's failure is the caller's error.
  static func open(_ steps: some DictationAudioSteps) throws(VoiceMicError) -> DictationProcessing {
    do {
      try steps.voiceChat()
      try steps.activate()
      try steps.voiceProcessing(true)
      try steps.startEngine(.on)
      return .on
    } catch {
      // Plain recording needs an engine without voice processing, and the engine is reused by the next recording. An
      // engine whose voice processing does not turn off is in an unknown state, so plain recording gets a new one.
      do {
        try steps.voiceProcessing(false)
      } catch {
        steps.resetEngine()
      }
      try steps.record()
      try steps.activate()
      try steps.startEngine(.fallback)
      return .fallback
    }
  }
}

/// When an engine configuration change restarts the engine instead of ending the recording. Voice processing
/// reconfigures the input right after the engine starts on an iPad (the built-in microphone, no route change), and the
/// engine then stands until it is started again. So with voice processing on the input port the recording opened on,
/// the engine restarts, at most 3 times in 10 s (more is a loop). Plain recording, another input port (a headset
/// connected or gone) or no input end the recording as an interruption. Once the recording finishes (its last frame
/// is taken), a change does nothing: a restart would put the tap back and deliver frames after the last one.
struct DictationRestarts {
  enum Outcome: Equatable {
    case restart
    case interrupt
    case ignore
  }

  /// Changes within the window, on the system uptime clock.
  private var times: [TimeInterval] = []
  private var finishing = false

  /// The recording takes its last frame; later changes are ignored.
  mutating func finish() {
    finishing = true
  }

  /// Records a change at `now`. The same input is the same port identity (`uid`), not the same port type: two built-in
  /// microphones share a type.
  mutating func change(
    at now: TimeInterval, processing: DictationProcessing?, port: DictationInputPort?, startPort: DictationInputPort?
  ) -> Outcome {
    guard !finishing else { return .ignore }
    times = times.filter { now - $0 < 10 } + [now]
    guard processing == .on, let port, let startPort, port.uid == startPort.uid, times.count <= 3 else {
      return .interrupt
    }
    return .restart
  }
}

/// The route's first input port: its type and its identity. The identity can carry a device's address, so it stays
/// in memory and never goes to a log; the level lines carry the type only (`MicrophoneInput.port`).
struct DictationInputPort: Sendable {
  /// `AVAudioSession.Port` raw value.
  var type: String
  /// `AVAudioSessionPortDescription.uid`.
  var uid: String
}
