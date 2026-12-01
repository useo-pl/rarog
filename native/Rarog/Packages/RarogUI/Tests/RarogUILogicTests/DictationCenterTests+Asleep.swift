import Foundation
@testable import RarogUI
import Testing

// The app's microphone carries the conversation that fell asleep (`DictationCenter.asleep`, `AppMicrophone.asleep`):
// apart from what records, each change told to the observers, cleared by any claim and only by the owner's own value.
// Owner: dictation.

/// A place that records, as the microphone center sees it.
@MainActor
private final class Recorder: DictationHost {
  private(set) var handedOff = false
  func handOff() { handedOff = true }
}

@MainActor
@Suite("the app's microphone: the asleep conversation")
struct DictationCenterAsleepTests {
  private let until = Date(timeIntervalSince1970: 1_800_000_000)

  // Catches an asleep state the observers never learn of, or one the app target reads differently.
  @Test("a sleep reaches the observers with its end and value; the app target reads the same, with no recording")
  func fallAsleepTold() throws {
    let center = DictationCenter()
    var seen: [MicrophoneAsleep?] = []
    center.observe { seen.append(center.asleep) }
    let value = try #require(MicrophoneResumeValue(text: "value-one"))
    center.fallAsleep(MicrophoneAsleep(until: until, value: value))
    #expect(seen == [MicrophoneAsleep(until: until, value: value)])
    #expect(AppMicrophone(center: center).asleep == MicrophoneAsleep(until: until, value: value))
    #expect(AppMicrophone(center: center).recording == nil)
  }

  // Catches a claim that leaves the sleep standing: a resume would then take the microphone from a recording that
  // started after it, also one that still prepares.
  @Test("any claim clears the sleep and tells the observers; the recording that claimed is not handed off")
  func claimClears() throws {
    let center = DictationCenter()
    let value = try #require(MicrophoneResumeValue(text: "value-one"))
    center.fallAsleep(MicrophoneAsleep(until: until, value: value))
    var told = 0
    center.observe { told += 1 }
    let recorder = Recorder()
    center.claim(recorder)
    #expect(center.asleep == nil && told == 1 && !recorder.handedOff)
  }

  // Catches a stale owner that clears a newer sleep.
  @Test("only the sleep's own value clears it; another value changes nothing and tells nobody")
  func wakeByValue() throws {
    let center = DictationCenter()
    let older = try #require(MicrophoneResumeValue(text: "value-old"))
    let newer = try #require(MicrophoneResumeValue(text: "value-new"))
    center.fallAsleep(MicrophoneAsleep(until: until, value: newer))
    var told = 0
    center.observe { told += 1 }
    #expect(!center.wake(older))
    #expect(center.asleep?.value == newer && told == 0)
    #expect(center.wake(newer))
    #expect(center.asleep == nil && told == 1)
  }

  // Catches the bearer value leaking into a log line through string interpolation.
  @Test("the resume value prints without its text, and an empty text is no value")
  func valueRedacted() throws {
    let value = try #require(MicrophoneResumeValue(text: "secret-value-text"))
    #expect(!"\(value)".contains("secret-value-text"))
    #expect(!String(reflecting: value).contains("secret-value-text"))
    // `dump` and a mirror of what holds the value (the asleep state, a waiting press) read its fields.
    var dumped = ""
    dump(MicrophoneAsleep(until: Date(timeIntervalSince1970: 0), value: value), to: &dumped)
    #expect(!dumped.contains("secret-value-text"))
    #expect(MicrophoneResumeValue(text: "") == nil)
    #expect(MicrophoneResumeValue.random() != MicrophoneResumeValue.random())
  }
}
