import Foundation
import Testing
@testable import RarogUI

// The level line of a recording (`DictationLevelTrace`): it must tell steady noise (peak a few times the RMS), a DC
// offset (mean close to the peak) and clicks (peak far above the RMS) apart, with the microphone input it came from.
// Frames come from `PCMFramer`, so the decoding of `VoiceFrame.pcm` is checked against its real producer.

@Suite("dictation: the level line of a recording")
struct DictationLevelTraceTests {
  /// Frames of 100 ms made by `PCMFramer` from the given samples.
  private static func frames(_ samples: [Float]) -> [VoiceFrame] {
    var framer = PCMFramer()
    var frames = framer.push(samples)
    if let rest = framer.flush() { frames.append(rest) }
    return frames
  }

  private static func trace(_ frames: [VoiceFrame], input: MicrophoneInput? = nil) -> DictationLevelTrace {
    var trace = DictationLevelTrace()
    trace.input = input
    for frame in frames { trace.add(frame) }
    return trace
  }

  private static let frameSamples = PCMFramer.frameSamples

  @Test("silence: all levels zero, no frame voiced")
  func silence() {
    let frames = Self.frames([Float](repeating: 0, count: 3 * Self.frameSamples))
    #expect(frames.count == 3)
    #expect(
      Self.trace(frames).line
        == "dictation: levels 3 frames, 0 voiced; peak p10 0.0000 p50 0.0000 p90 0.0000 max 0.0000; "
        + "rms p50 0.0000 p90 0.0000; mean p50 0.0000")
  }

  @Test("a DC offset: peak, rms and mean all near the bias, every frame voiced")
  func dcOffset() {
    let frames = Self.frames([Float](repeating: 0.02, count: 3 * Self.frameSamples))
    #expect(
      Self.trace(frames).line
        == "dictation: levels 3 frames, 3 voiced; peak p10 0.0200 p50 0.0200 p90 0.0200 max 0.0200; "
        + "rms p50 0.0200 p90 0.0200; mean p50 0.0200")
  }

  @Test("a sine of amplitude 0.1: rms is peak over root two, mean is zero")
  func sine() {
    // 1 kHz at 16 kHz: 16 samples a period, whole periods in each frame.
    let samples = (0..<(2 * Self.frameSamples)).map { Float(0.1 * sin(2 * Double.pi * Double($0) / 16)) }
    #expect(
      Self.trace(Self.frames(samples)).line
        == "dictation: levels 2 frames, 2 voiced; peak p10 0.1000 p50 0.1000 p90 0.1000 max 0.1000; "
        + "rms p50 0.0707 p90 0.0707; mean p50 0.0000")
  }

  @Test("mostly silence with two loud frames: low percentiles stay low, the top ones and max go high")
  func mixed() {
    let quiet = [Float](repeating: 0.002, count: Self.frameSamples)
    let loud = [Float](repeating: 0.5, count: Self.frameSamples)
    // The loud frames sit between quiet ones: the percentiles sort, they do not follow the order of arrival.
    let samples = quiet + quiet + loud + quiet + quiet + quiet + loud + quiet + quiet + quiet
    #expect(
      Self.trace(Self.frames(samples)).line
        == "dictation: levels 10 frames, 2 voiced; peak p10 0.0020 p50 0.0020 p90 0.5000 max 0.5000; "
        + "rms p50 0.0020 p90 0.5000; mean p50 0.0020")
  }

  @Test("no frames, no line")
  func empty() {
    #expect(DictationLevelTrace().line == nil)
    var trace = DictationLevelTrace()
    trace.input = MicrophoneInput(port: "MicrophoneBuiltIn", dataSource: "Bottom", sampleRate: 48_000, channels: 1)
    #expect(trace.line == nil)
  }

  @Test("the input part: port, data source, rate and channels; a fake microphone gives a dash")
  func input() {
    #expect(
      DictationLevelTrace.inputPart(
        MicrophoneInput(port: "MicrophoneBuiltIn", dataSource: "Bottom", sampleRate: 48_000, channels: 1))
        == "input MicrophoneBuiltIn Bottom 48000 Hz 1 ch")
    #expect(
      DictationLevelTrace.inputPart(
        MicrophoneInput(port: "BluetoothHFP", dataSource: nil, sampleRate: 16_000, channels: 1))
        == "input BluetoothHFP - 16000 Hz 1 ch")
    #expect(DictationLevelTrace.inputPart(nil) == "input -")
  }

  @Test("the time split: the first second against the rest, a dash for a part without frames")
  func timeSplit() {
    let quiet = [Float](repeating: 0.002, count: 10 * Self.frameSamples)
    let loud = [Float](repeating: 0.05, count: 10 * Self.frameSamples)
    #expect(
      Self.trace(Self.frames(quiet + loud)).timeLine
        == "dictation: levels by time; first 1 s peak p50 0.0020 rms p50 0.0020; rest peak p50 0.0500 rms p50 0.0500")
    let short = [Float](repeating: 0.002, count: 4 * Self.frameSamples)
    #expect(
      Self.trace(Self.frames(short)).timeLine
        == "dictation: levels by time; first 1 s peak p50 0.0020 rms p50 0.0020; rest peak p50 - rms p50 -")
    #expect(DictationLevelTrace().timeLine == nil)
  }

  @Test("the tap line: the first buffer's format, converter rebuilds, max peak and rms p50 per channel")
  func tapLineFormat() {
    #expect(
      MicrophoneTapLevels.line(rate: 48_000, channels: 1, rebuilds: 0, levels: [.init(max: 0.0123, rms: 0.004)])
        == "dictation: tap 48000 Hz 1 ch; rebuilds 0; channels max/rms-p50 0.0123/0.0040")
    #expect(
      MicrophoneTapLevels.line(
        rate: 44_100, channels: 2, rebuilds: 1,
        levels: [.init(max: 0.0123, rms: 0.004), .init(max: 0.5, rms: 0.0311)])
        == "dictation: tap 44100 Hz 2 ch; rebuilds 1; channels max/rms-p50 0.0123/0.0040 0.5000/0.0311")
    #expect(
      MicrophoneTapLevels.line(rate: nil, channels: nil, rebuilds: 0, levels: [])
        == "dictation: tap -; rebuilds 0; channels max/rms-p50 -")
  }

  @Test("tap buffers: running max and per-buffer rms per channel, at most four channels")
  func tapAccumulates() {
    var tap = MicrophoneTapLevels()
    tap.buffer(rate: 48_000, channels: 6)
    tap.buffer(rate: 16_000, channels: 1)
    // Interleaved: channel 0 is a 0.1 DC level, channel 1 alternates 0.5 and -0.5.
    let interleaved: [Float] = [0.1, 0.5, 0.1, -0.5, 0.1, 0.5, 0.1, -0.5]
    interleaved.withUnsafeBufferPointer { buffer in
      tap.add(channel: 0, samples: buffer.baseAddress!, count: 4, stride: 2)
      tap.add(channel: 1, samples: buffer.baseAddress! + 1, count: 4, stride: 2)
    }
    // A second buffer of channel 0, and a fifth channel that stays out of the line.
    [Float](repeating: 0.2, count: 4).withUnsafeBufferPointer {
      tap.add(channel: 0, samples: $0.baseAddress!, count: 4, stride: 1)
    }
    [Float](repeating: 0.9, count: 4).withUnsafeBufferPointer {
      tap.add(channel: 4, samples: $0.baseAddress!, count: 4, stride: 1)
    }
    #expect(tap.line == "dictation: tap 48000 Hz 6 ch; rebuilds 0; channels max/rms-p50 0.2000/0.1000 0.5000/0.5000")
  }

  @Test("the input and session lines: route, node and session channels, data sources, device; a dash without facts")
  func inputLines() {
    var trace = Self.trace(Self.frames([Float](repeating: 0, count: Self.frameSamples)))
    #expect(trace.inputLines == ["dictation: input -"])
    trace.input = MicrophoneInput(
      port: "MicrophoneBuiltIn", dataSource: "Bottom", sampleRate: 48_000, channels: 1, nodeInputChannels: 1,
      sessionChannels: 1, preferredPort: nil, polarPattern: "Cardioid", sources: ["Bottom", "Front", "Back"],
      session: AudioSessionFacts(
        mode: "AVAudioSessionModeDefault", gain: 0.5, gainSettable: true, device: "iPhone18,3", system: "27.2",
        processing: .fallback))
    #expect(
      trace.inputLines == [
        "dictation: input MicrophoneBuiltIn Bottom 48000 Hz 1 ch; node in 1 ch; session 1 ch; preferred -; "
          + "polar Cardioid; sources Bottom,Front,Back",
        "dictation: session mode AVAudioSessionModeDefault; gain 0.50 settable yes; device iPhone18,3 iOS 27.2; "
          + "processing off (fallback)",
      ])
  }

  @Test("the session line says whether the microphone ran with voice processing or fell back without it")
  func processingState() {
    var trace = Self.trace(Self.frames([Float](repeating: 0, count: Self.frameSamples)))
    let cases: [(DictationProcessing, String)] = [(.on, "; processing on"), (.fallback, "; processing off (fallback)")]
    for (processing, tail) in cases {
      trace.input = MicrophoneInput(
        port: "MicrophoneBuiltIn", dataSource: nil, sampleRate: 48_000, channels: 1,
        session: AudioSessionFacts(
          mode: "AVAudioSessionModeVoiceChat", gain: 1, gainSettable: false, device: "iPhone18,3", system: "27.2",
          processing: processing))
      #expect(trace.inputLines.last?.hasSuffix(tail) == true, "\(trace.inputLines)")
    }
  }

  // `RarogStore.trace` cuts a line at 200 characters.
  @Test("every line of the longest recording fits the 200 characters of a trace line")
  func fitsTraceLine() throws {
    var trace = DictationLevelTrace()
    trace.input = MicrophoneInput(
      port: "MicrophoneBuiltIn", dataSource: "Bottom", sampleRate: 48_000, channels: 4, nodeInputChannels: 4,
      sessionChannels: 4, preferredPort: "MicrophoneBuiltIn", polarPattern: "Omnidirectional",
      sources: ["Bottom", "Front", "Back", "Top", "Left", "Right", "Bottom Rear", "Front Upper", "Back Lower"],
      session: AudioSessionFacts(
        mode: "AVAudioSessionModeVoiceChat", gain: 1, gainSettable: false, device: "iPhone18,3", system: "27.2.10",
        processing: .fallback))
    var tap = MicrophoneTapLevels()
    tap.buffer(rate: 48_000, channels: 8)
    for _ in 0..<100 { tap.buffer(rate: 44_100, channels: 2) }
    for channel in 0..<8 {
      [Float](repeating: -1, count: 4).withUnsafeBufferPointer {
        tap.add(channel: channel, samples: $0.baseAddress!, count: 4, stride: 1)
      }
    }
    trace.tap = tap
    // More frames than the longest recording (900 s) has, each at full scale with a negative bias.
    let frame = VoiceFrame(pcm: Self.frames([-1, -0.5])[0].pcm, peak: 1)
    for _ in 0..<10_000 { trace.add(frame) }
    let lines = trace.lines
    #expect(lines.count == 5)
    #expect(try #require(lines.first).hasPrefix("dictation: levels 10000 frames, 10000 voiced;"))
    for line in lines { #expect(line.count <= 200, "\(line.count) characters: \(line)") }
    #expect(lines[2].hasSuffix("…"), "the data source list is cut to fit")
  }

  @Test("the recorder collects the frames of its recording and starts over with the next one")
  @MainActor
  func recorderCollects() async {
    let h = RecorderHarness()
    await h.recording()
    h.mic.frame(peak: 0.5)
    h.mic.frame(peak: 0.001)
    let lines = h.recorder.levels.lines
    #expect(lines.first?.hasPrefix("dictation: levels 2 frames, 1 voiced;") == true)
    #expect(lines.contains("dictation: input -"))
    #expect(!lines.contains { $0.hasPrefix("dictation: tap") }, "a fake microphone has no tap")
    h.recorder.cancel()
    h.recorder.start()
    #expect(h.recorder.levels.lines.isEmpty)
  }
}
