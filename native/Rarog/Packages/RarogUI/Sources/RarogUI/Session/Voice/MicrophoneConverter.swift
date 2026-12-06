import AVFAudio

// The converter from a microphone tap's format to the mono format of a recording, for dictation (`AudioPipeline`) and
// the voice agent (`RealtimeInputPipeline`). Owner: dictation.

enum MicrophoneConverter {
  /// With voice processing, channel 0 only: on a Mac (the iPad app) the voice processing input has 5 or 7 discrete
  /// channels, each carrying the processed voice, and a downmix of a discrete layout to mono gives silence; on iPhone
  /// and iPad that input is already mono. Without voice processing a multichannel input is downmixed.
  static func make(from input: AVAudioFormat, to output: AVAudioFormat, voiceProcessing: Bool) -> AVAudioConverter? {
    let converter = AVAudioConverter(from: input, to: output)
    guard input.channelCount > 1 else { return converter }
    if voiceProcessing {
      converter?.channelMap = [0]
    } else {
      converter?.downmix = true
    }
    return converter
  }
}
