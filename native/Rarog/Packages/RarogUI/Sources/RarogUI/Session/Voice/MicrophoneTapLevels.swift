import Foundation

/// The microphone's levels before conversion to 16 kHz mono, for the tap line of a recording: the first tap buffer's
/// format, how often the converter was rebuilt for another format, and per channel (at most `maxChannels`) the running
/// max peak and each buffer's RMS. A multichannel input that the converter downmixes then reads apart from a mono floor.
/// `AudioPipeline` fills it on the audio thread under its lock: no work per sample beyond the running sums and one
/// value appended per buffer and channel. Owner: dictation.
struct MicrophoneTapLevels: Sendable, Equatable {
  static let maxChannels = 4

  /// One channel's levels for the line: the max peak and the p50 of the buffers' RMS.
  struct ChannelLevel: Sendable, Equatable {
    var max: Float
    var rms: Float
  }

  /// The first tap buffer's format.
  private(set) var firstRate: Double?
  private(set) var firstChannels: Int?
  /// Converter rebuilds for a buffer whose format differed from the converter's input.
  var rebuilds = 0
  private var peaks: [Float] = []
  private var rms: [[Float]] = []

  /// A tap buffer arrived: the first one's format stays.
  mutating func buffer(rate: Double, channels: Int) {
    guard firstRate == nil else { return }
    firstRate = rate
    firstChannels = channels
  }

  /// One channel of one tap buffer: `count` samples `stride` apart (interleaved buffers have the channel count).
  mutating func add(channel: Int, samples: UnsafePointer<Float>, count: Int, stride: Int) {
    guard channel < Self.maxChannels, count > 0 else { return }
    while peaks.count <= channel {
      peaks.append(0)
      rms.append([])
    }
    var peak: Float = 0
    var squares: Float = 0
    for index in 0..<count {
      let value = samples[index * stride]
      guard !value.isNaN else { continue }
      peak = Swift.max(peak, abs(value))
      squares += value * value
    }
    peaks[channel] = Swift.max(peaks[channel], peak)
    rms[channel].append((squares / Float(count)).squareRoot())
  }

  var line: String {
    let levels = zip(peaks, rms).compactMap { peak, rms -> ChannelLevel? in
      rms.isEmpty ? nil : ChannelLevel(max: peak, rms: DictationLevelTrace.percentile(rms.sorted(), 50))
    }
    return Self.line(rate: firstRate, channels: firstChannels, rebuilds: rebuilds, levels: levels)
  }

  /// `dictation: tap <rate> Hz <channels> ch; rebuilds <n>; channels max/rms-p50 <max>/<rms> …`, `tap -` before any
  /// buffer and `-` for no channel levels.
  static func line(rate: Double?, channels: Int?, rebuilds: Int, levels: [ChannelLevel]) -> String {
    let format = rate.map { "\(Int($0.rounded())) Hz \(channels ?? 0) ch" } ?? "-"
    let f = DictationLevelTrace.format
    let values = levels.isEmpty ? "-" : levels.map { "\(f($0.max))/\(f($0.rms))" }.joined(separator: " ")
    return "dictation: tap \(format); rebuilds \(rebuilds); channels max/rms-p50 \(values)"
  }
}
