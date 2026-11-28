import Foundation
@testable import RarogUI
import Testing

// The playback position of the voice conversation's engine (`RealtimePlaybackClock`): the clock estimate inside the
// first buffer, whole buffers, the cut and an engine restart (both count what played), the stop (it does not), and
// the pause over speech: the position stands until the resume, and a clear, a restart or a stop ends it.
// Times are seconds passed in by hand; 24 samples per millisecond. Owner: voice agent.

@Suite("voice conversation: playback clock")
struct RealtimePlaybackClockTests {
  @Test("the first buffer plays by the clock from the moment it went into an idle queue, never past its length")
  func headByClock() {
    var clock = RealtimePlaybackClock()
    let first = clock.enqueue(24_000, at: 10)
    let second = clock.enqueue(24_000, at: 10.2)
    #expect(first && !second)
    #expect(clock.played(at: 10.5) == 12_000)
    #expect(clock.played(at: 12) == 24_000)
  }

  @Test("a buffer played out counts whole and the next one starts at that moment; the last one leaves the queue idle")
  func headPlayed() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(24_000, at: 0)
    _ = clock.enqueue(12_000, at: 0)
    let firstOut = clock.headPlayed(at: 1.1)
    #expect(!firstOut)
    #expect(clock.played(at: 1.6) == 36_000)
    let lastOut = clock.headPlayed(at: 1.6)
    #expect(lastOut && clock.isIdle)
    #expect(clock.played(at: 5) == 36_000)
    let lateEnd = clock.headPlayed(at: 6)
    #expect(!lateEnd)
  }

  @Test("the cut counts what played of the first buffer, and time after it moves nothing")
  func clearCounts() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(48_000, at: 0)
    let played = clock.clear(at: 0.25)
    #expect(played == 6_000)
    #expect(clock.isIdle)
    #expect(clock.played(at: 3) == 6_000)
    let restarts = clock.enqueue(24_000, at: 4)
    #expect(restarts)
    #expect(clock.played(at: 4.5) == 18_000)
  }

  @Test("the stop drops the queue without its part of the first buffer; the total stays for the next conversation")
  func dropKeepsWholeBuffers() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(2_400, at: 0)
    _ = clock.headPlayed(at: 0.1)
    _ = clock.enqueue(24_000, at: 0.1)
    clock.drop()
    #expect(clock.isIdle)
    #expect(clock.played(at: 0.6) == 2_400)
  }

  // MARK: - Pause

  @Test("the pause holds the position however long it lasts; the resume plays on from it")
  func pauseHolds() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(48_000, at: 0)
    clock.pause(at: 0.5)
    #expect(clock.isPaused)
    #expect(clock.played(at: 3) == 12_000)
    clock.resume(at: 3)
    #expect(!clock.isPaused)
    #expect(clock.played(at: 3.5) == 24_000)
  }

  @Test("the cut or an engine restart in a pause gives the pause point and ends the pause")
  func clearInPause() {
    // An engine restart throws the queue away through the same clear as the cut (`VoiceChatAudio.restart`).
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(48_000, at: 0)
    clock.pause(at: 0.5)
    let played = clock.clear(at: 2)
    #expect(played == 12_000)
    #expect(!clock.isPaused)
    _ = clock.enqueue(24_000, at: 3)
    #expect(clock.played(at: 3.5) == 24_000)
  }

  @Test("audio queued in a pause does not move the position; it plays from the resume")
  func enqueueInPause() {
    var clock = RealtimePlaybackClock()
    clock.pause(at: 1)
    _ = clock.enqueue(24_000, at: 1.5)
    #expect(clock.played(at: 3) == 0)
    clock.resume(at: 3)
    #expect(clock.played(at: 3.5) == 12_000)
  }

  @Test("a buffer end that arrives in the pause starts the next buffer at the resume, not before")
  func headPlayedInPause() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(24_000, at: 0)
    _ = clock.enqueue(24_000, at: 0)
    clock.pause(at: 0.9)
    _ = clock.headPlayed(at: 1)
    #expect(clock.played(at: 2) == 24_000)
    clock.resume(at: 2)
    #expect(clock.played(at: 2.5) == 36_000)
  }

  @Test("the stop ends the pause: the next conversation's audio plays")
  func dropEndsPause() {
    var clock = RealtimePlaybackClock()
    _ = clock.enqueue(24_000, at: 0)
    clock.pause(at: 0.5)
    clock.drop()
    #expect(!clock.isPaused)
    _ = clock.enqueue(24_000, at: 1)
    #expect(clock.played(at: 1.5) == 12_000)
  }
}
