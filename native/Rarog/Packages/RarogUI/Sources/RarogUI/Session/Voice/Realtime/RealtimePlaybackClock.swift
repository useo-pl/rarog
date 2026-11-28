import Foundation

// Where the voice conversation's playback stands on the engine's sample axis (`RealtimeAudio.playedSamples`): the
// buffers in the player's queue and a clock estimate of how much of the first one has played. A pause holds the
// estimate until the resume. Owner: voice agent.
// Pure arithmetic on the time the caller passes in; `VoiceChatAudio` keeps it and feeds it the system uptime, so its
// rules test on macOS without an engine.

struct RealtimePlaybackClock {
  /// Samples of the buffers played out whole, since the engine's first start; grows monotonically.
  private(set) var completed = 0
  /// Lengths of the buffers in the player's queue, in playing order.
  private var pending: [Int] = []
  /// The moment the first buffer of the queue started playing; a resume moves it by the length of the pause.
  private var headStartedAt: TimeInterval = 0
  /// The moment of the pause, while paused.
  private var pausedAt: TimeInterval?

  var isPaused: Bool { pausedAt != nil }

  /// Nothing queued: everything that went in has played (or was thrown away).
  var isIdle: Bool { pending.isEmpty }

  /// Samples played up to `now`: the whole buffers and the clock estimate of the first one, never more than it.
  func played(at now: TimeInterval) -> Int { completed + headPartial(at: now) }

  /// A buffer of `samples` at the end of the queue. True when the queue was idle, so playback starts with it.
  mutating func enqueue(_ samples: Int, at now: TimeInterval) -> Bool {
    let wasIdle = pending.isEmpty
    pending.append(samples)
    if wasIdle { headStartedAt = pausedAt ?? now }
    return wasIdle
  }

  /// The first buffer played out; the next one starts at `now`. True when the queue is now idle. Without a queue
  /// (a late end after a clear) nothing.
  mutating func headPlayed(at now: TimeInterval) -> Bool {
    guard !pending.isEmpty else { return false }
    completed += pending.removeFirst()
    headStartedAt = pausedAt ?? now
    return pending.isEmpty
  }

  /// The queue thrown away (the cut, an engine restart): what played of the first buffer counts, up to the pause when
  /// paused, and the pause ends. Returns the samples played.
  mutating func clear(at now: TimeInterval) -> Int {
    completed += headPartial(at: now)
    pending = []
    pausedAt = nil
    return completed
  }

  /// The output stops at `now`; the position stands until ``resume(at:)``. Already paused: nothing.
  mutating func pause(at now: TimeInterval) {
    guard pausedAt == nil else { return }
    pausedAt = now
  }

  /// The output plays on at `now` from where it paused. Not paused: nothing.
  mutating func resume(at now: TimeInterval) {
    guard let pausedAt else { return }
    headStartedAt += now - pausedAt
    self.pausedAt = nil
  }

  /// The engine stopped: the queue goes and the part of the first buffer is not counted, so the next conversation's
  /// cursor starts at the last whole buffer.
  mutating func drop() {
    pending = []
    pausedAt = nil
  }

  private func headPartial(at now: TimeInterval) -> Int {
    guard let head = pending.first else { return 0 }
    let elapsed = (pausedAt ?? now) - headStartedAt
    return min(head, max(0, Int(elapsed * Double(RealtimeAudioFormat.sampleRate))))
  }
}
