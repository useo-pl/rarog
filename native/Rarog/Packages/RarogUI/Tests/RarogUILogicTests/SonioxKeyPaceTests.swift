import Foundation
import RarogContract
@testable import RarogUI
import Testing

// The server gives one dictation key per 3 s to all of the app's recordings. A recording started right after another
// one's key waits out the rest of that interval and then fetches its own, instead of ending on the server's 429.
// On the manual clock, the socket fake and the server-like key fetch (`DictationTestSupport.swift`).

@MainActor
@Suite("dictation: key interval across recordings")
struct SonioxKeyPaceTests {
  @Test("a recording started 1 s after another one's key fetches its own 3 s after that key, without a 429")
  func nextRecordingWaitsForInterval() async {
    let h = StreamHarness()
    h.stream.start()
    await dictationSettle()
    h.stream.abort()
    await h.pass(1)
    var states: [SonioxStream.State] = []
    var ends: [SonioxStream.End] = []
    let next = h.another(state: { states.append($0) }, done: { ends.append($0) })
    next.start()
    await dictationSettle()
    #expect(h.mints == 1 && states == [.connecting], "no fetch inside the interval, the recording shows connecting")
    await h.pass(1.9)
    #expect(h.mints == 1)
    await h.pass(0.1)
    #expect(h.mint.calls == [0, 3] && h.mint.throttled == 0)
    #expect(h.sockets.count == 2)
    h.last.open()
    #expect(next.state == .streaming && ends.isEmpty)
  }

  @Test("a stop while the key interval runs still connects and delivers the speech")
  func stopDuringWaitDeliversSpeech() async {
    let h = StreamHarness()
    h.stream.start()
    await dictationSettle()
    h.stream.abort()
    await h.pass(0.5)
    var ends: [SonioxStream.End] = []
    let next = h.another(done: { ends.append($0) })
    next.start()
    await dictationSettle()
    next.sendAudio(Data(count: 3200))
    next.finish()
    await h.pass(2.5)
    #expect(h.mint.calls == [0, 3] && h.mint.throttled == 0 && ends.isEmpty)
    h.last.open()
    #expect(h.last.audio == 1 && h.last.texts.contains(SonioxStream.finalizeFrame))
  }

  @Test("a recording started while a cancelled recording's key is still on its way waits for it, then 3 s, without a 429")
  func nextRecordingWaitsForKeyInFlight() async {
    let h = StreamHarness()
    h.mint.hold = true
    h.stream.start()
    await dictationSettle()
    await h.pass(0.5)
    h.stream.abort()
    var ends: [SonioxStream.End] = []
    let next = h.another(done: { ends.append($0) })
    next.start()
    await dictationSettle()
    #expect(h.mints == 1, "no fetch while the first one is in flight")
    await h.pass(0.5)
    h.mint.hold = false
    h.mint.release()
    await dictationSettle()
    await h.pass(2.9)
    #expect(h.mints == 1, "3 s from the return of the first key, not from its request")
    await h.pass(0.1)
    #expect(h.mint.calls == [0, 4] && h.mint.throttled == 0 && ends.isEmpty)
    h.last.open()
    #expect(next.state == .streaming)
  }

  @Test("a stop during the key interval waits for the connection past the usual stop wait")
  func stopWaitGrowsByInterval() async {
    let h = StreamHarness()
    h.stream.start()
    await dictationSettle()
    h.stream.abort()
    await h.pass(0.5)
    var ends: [SonioxStream.End] = []
    let next = h.another(done: { ends.append($0) })
    next.start()
    await dictationSettle()
    next.sendAudio(Data(count: 3200))
    next.finish()
    await h.pass(3.5)
    #expect(h.mints == 2 && ends.isEmpty, "4 s after the stop, past the 3 s stop wait, the connection is still awaited")
    h.last.open()
    #expect(h.last.audio == 1 && h.last.texts.contains(SonioxStream.finalizeFrame))
  }

  @Test("a cancel during the key interval ends once and fetches no key")
  func abortDuringIntervalFetchesNothing() async {
    let h = StreamHarness()
    h.stream.start()
    await dictationSettle()
    h.stream.abort()
    await h.pass(1)
    var ends: [SonioxStream.End] = []
    let next = h.another(done: { ends.append($0) })
    next.start()
    await dictationSettle()
    next.sendAudio(Data(count: 3200))
    next.abort()
    #expect(ends == [.finished])
    await h.pass(3)
    #expect(h.mints == 1 && ends.count == 1)
  }

  @Test("a stop with no speech while the key interval runs ends at once and fetches no key")
  func stopWithoutSpeechFetchesNothing() async {
    let h = StreamHarness()
    h.stream.start()
    await dictationSettle()
    h.stream.abort()
    await h.pass(1)
    var ends: [SonioxStream.End] = []
    let next = h.another(done: { ends.append($0) })
    next.start()
    await dictationSettle()
    next.finish()
    #expect(ends == [.finished])
    await h.pass(3)
    #expect(h.mints == 1)
  }
}
