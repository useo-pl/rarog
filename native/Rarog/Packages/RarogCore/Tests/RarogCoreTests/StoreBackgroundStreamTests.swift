import Foundation
import RarogContract
import RarogTransport
@testable import RarogCore
import Testing

// The global stream kept in the background (`RarogStore+BackgroundStream.swift`): the input the owner of the voice
// conversation across sessions sets, in either order with the scene phase, a drop in the background, and the return
// to the foreground. Fakes: `FakeTransport` with its stream calls. Every test ends with the input cleared in the
// background, so no stream outlives it. Owner: voice agent.

@MainActor
@Suite("store: the global stream kept in the background")
struct StoreBackgroundStreamTests {
  /// A store online with sessions `A` and `B` on the global stream and the stream of `A` open.
  private func online() async throws -> (RarogStore, FakeTransport) {
    let (store, transport) = makeStore()
    await store.start()
    await until("online") { store.state.global == .online }
    transport.push(
      .global, json: #"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("A")),\#(Frames.summary("B"))]}"#)
    await until("list") { store.state.sessionsLoaded }
    store.openSession("A")
    await until("stream of A") { store.state.sessionStream == .online }
    return (store, transport)
  }

  private func stop(_ store: RarogStore) {
    store.keepGlobalStreamInBackground(false)
    store.setScenePhase(.background)
  }

  /// A state frame of session `B` on the global stream.
  private func stateFrame(_ state: String) -> String {
    #"{"type":"state","sessionId":"B","state":"\#(state)","since":"2026-10-03T09:00:00.000Z"}"#
  }

  // Catches the background closing the global stream although the conversation's owner asked to keep it: a locked
  // phone would learn no session state change.
  @Test("kept: the background leaves the global stream open and its frames change the state; the session stream stops")
  func keptInBackground() async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    store.keepGlobalStreamInBackground(true)
    let calls = transport.streamCalls.count
    store.setScenePhase(.background)
    #expect(store.state.global == .online)
    #expect(store.state.sessionStream == .idle)
    transport.push(.global, json: stateFrame("waiting-input"))
    await until("state of B from the background") { store.state.sessions["B"]?.state == .waitingInput }
    #expect(transport.streamCalls.count == calls, "no new connection")
    #expect(store.keepsGlobalStreamInBackground)
  }

  // Catches a kept stream that the return to the foreground trusts: back in front the app reads fresh streams, as
  // without the input.
  @Test("kept: back in front both streams open fresh, as without the input")
  func keptThenForeground() async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    store.keepGlobalStreamInBackground(true)
    store.setScenePhase(.background)
    let calls = transport.streamCalls.count
    store.setScenePhase(.active)
    await until("fresh global and session streams") {
      transport.streamCalls.count == calls + 2 && store.state.global == .online && store.state.sessionStream == .online
    }
    let resumed = transport.streamCalls.suffix(2).map(\.scope)
    #expect(resumed.contains(.global) && resumed.contains(.session(id: "A")))
  }

  // Catches the input staying on after it was cleared, or holding the stream when nobody set it.
  @Test("without the input, or with it cleared before, the background stops the global stream",
        arguments: [false, true])
  func notKept(setThenCleared: Bool) async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    if setThenCleared {
      store.keepGlobalStreamInBackground(true)
      store.keepGlobalStreamInBackground(false)
    }
    store.setScenePhase(.background)
    #expect(store.state.global == .idle && store.state.sessionStream == .idle)
    let calls = transport.streamCalls.count
    try await Task.sleep(for: .milliseconds(60))
    #expect(transport.streamCalls.count == calls)
    #expect(!store.keepsGlobalStreamInBackground)
  }

  // Catches a stream that outlives the conversation that held it: cleared in the background, the stream stops there.
  @Test("the input cleared in the background stops the global stream at once")
  func clearedInBackground() async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    store.keepGlobalStreamInBackground(true)
    store.setScenePhase(.background)
    #expect(store.state.global == .online)
    store.keepGlobalStreamInBackground(false)
    #expect(store.state.global == .idle)
    let calls = transport.streamCalls.count
    transport.push(.global, json: stateFrame("waiting-input"))
    try await Task.sleep(for: .milliseconds(60))
    #expect(store.state.sessions["B"]?.state == .running, "a frame of the stopped stream changes nothing")
    #expect(transport.streamCalls.count == calls)
  }

  // Catches the order the app does not fix: the scene phase reaching the store before the owner's input would leave
  // the phone without a stream for the whole conversation.
  @Test("set in the background after the streams stopped, the input opens the global stream again, not the session's")
  func setAfterBackground() async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    store.setScenePhase(.background)
    #expect(store.state.global == .idle)
    let calls = transport.streamCalls.count
    store.keepGlobalStreamInBackground(true)
    await until("global stream again") { transport.streamCalls.count == calls + 1 && store.state.global == .online }
    #expect(transport.streamCalls.last?.scope == .global)
    transport.push(
      .global, json: #"{"type":"sessions-snapshot","sessions":[\#(Frames.summary("A")),\#(Frames.summary("B"))]}"#)
    transport.push(.global, json: stateFrame("waiting-input"))
    await until("state of B") { store.state.sessions["B"]?.state == .waitingInput }
    #expect(store.state.sessionStream == .idle)
    #expect(transport.streamCalls.count == calls + 1, "no session stream in the background")
  }

  // Catches a kept stream that a drop in the background ends for good: the stream's own retries bring it back.
  @Test("kept: after a drop in the background the stream's own retries bring it back online")
  func dropInBackground() async throws {
    let (store, transport) = try await online()
    defer { stop(store) }
    store.keepGlobalStreamInBackground(true)
    store.setScenePhase(.background)
    let calls = transport.streamCalls.count
    transport.set { $0.openFailures = [.offline(.notConnectedToInternet)] }
    transport.end(.global, error: .offline(.networkConnectionLost))
    await until("back online in the background") {
      transport.streamCalls.count == calls + 2 && store.state.global == .online
    }
    #expect(transport.streamCalls.suffix(2).allSatisfy { $0.scope == .global })
  }

  // Catches a start of the global stream while logged out: the input alone never logs in.
  @Test("set in the background while logged out, the input opens nothing")
  func loggedOut() async throws {
    let (store, transport) = makeStore(transport: FakeTransport(credential: false))
    await store.start()
    store.setScenePhase(.background)
    store.keepGlobalStreamInBackground(true)
    try await Task.sleep(for: .milliseconds(40))
    #expect(transport.streamCalls.isEmpty)
    store.keepGlobalStreamInBackground(false)
  }
}
