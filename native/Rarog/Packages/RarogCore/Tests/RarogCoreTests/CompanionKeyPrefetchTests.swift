import Foundation
import RarogContract
import RarogContractFixtures
@testable import RarogCore
import RarogTransport
import RarogTransportTesting
import Testing

// Voice agent keys fetched ahead of a start: one lane per route, a shared gap clock, a key handed out once and no
// older than the limit, a separate budget for speculation, nothing sent from the background. Real schedules on a
// fake clock (`FakeTunnelClock`) over `VoiceProbe`, whose `hold` delays the answer. Owner: voice agent.

private let openAIJSON =
  #"{"value":"ek_test_prefetch","expiresAt":"2026-11-27T12:01:00.000Z","model":"gpt-realtime-2.1"}"#
private let speechJSON =
  #"{"apiKey":"temp:test-prefetch","expiresAt":"2026-11-27T12:10:00.000Z","#
  + #""webSocketUri":"wss://tts-rt.eu.soniox.com/tts-websocket","model":"tts-rt-v2","voice":"Maya","sampleRate":24000}"#

private func openAIToken() -> CompanionToken {
  // swiftlint:disable:next force_try
  try! JSONDecoder().decode(CompanionToken.self, from: Data(openAIJSON.utf8))
}

private func speechToken() -> CompanionSpeechToken {
  // swiftlint:disable:next force_try
  try! JSONDecoder().decode(CompanionSpeechToken.self, from: Data(speechJSON.utf8))
}

private let throttled = TransportError.rateLimited(APIFailure(status: 429, code: "companion-throttled", message: "Soon."))
private let upstream = TransportError.http(APIFailure(status: 502, code: "companion-openai"))
private let unauthorized = TransportError.unauthorized(APIFailure(status: 401))

/// A mint's outcome reduced to what the cases compare, the same for both routes.
private enum Minted: Equatable {
  case token, throttled, loggedOut, cancelled, other
}

/// The store, its probe and the fake clock of the key lanes, logged in, after `hello`, both routes answering a key.
@MainActor
private struct Rig {
  let store: RarogStore
  let probe: VoiceProbe
  let clock = FakeTunnelClock()

  static func make() async -> Rig {
    let probe = VoiceProbe(base: FakeTransport())
    let rules = MutationRules(timing: fastTiming)
    probe.base.gate = MutationGate(policy: rules)
    let store = RarogStore(
      transport: probe, rules: rules, outboxDirectory: temporaryOutbox(), clientBuild: 7, timing: fastTiming)
    await store.start()
    await until("online") { store.state.global == .online }
    probe.base.push(.global, json: #"{"type":"hello","protocolVersion":3,"serverStartId":"s"}"#)
    await until("hello") { store.state.compat == .ok }
    probe.set {
      $0.companion = .success(openAIToken())
      $0.speech = .success(speechToken())
    }
    let rig = Rig(store: store, probe: probe)
    let clock = rig.clock
    store.companionKeys.clock = CompanionKeyClock(now: { clock.now }, sleep: clock.sleep)
    return rig
  }

  func calls(_ route: CompanionKeyRoute) -> Int {
    probe.probe.withLock { route == .openai ? $0.companionCalls : $0.speechCalls }
  }

  /// The answer of `route` from now on; the other route keeps its own.
  func answer(_ route: CompanionKeyRoute, _ error: TransportError?) {
    probe.set {
      switch route {
      case .openai: $0.companion = error.map { .failure($0) } ?? .success(openAIToken())
      case .speech: $0.speech = error.map { .failure($0) } ?? .success(speechToken())
      }
    }
  }

  func mint(_ route: CompanionKeyRoute) async -> Minted {
    switch route {
    case .openai:
      switch await store.mintCompanionToken() {
      case .token: return .token
      case .throttled: return .throttled
      case .loggedOut: return .loggedOut
      case .cancelled: return .cancelled
      default: return .other
      }
    case .speech:
      switch await store.mintCompanionSpeechToken() {
      case .token: return .token
      case .throttled: return .throttled
      case .loggedOut: return .loggedOut
      case .cancelled: return .cancelled
      default: return .other
      }
    }
  }

  /// No request of either lane in flight or waiting for its slot.
  var idle: Bool {
    store.companionKeys.openai.flights.isEmpty && store.companionKeys.speech.flights.isEmpty
  }

  /// One speculation of both routes, answered: the call count of `route` grows by one.
  func speculate(_ route: CompanionKeyRoute) async {
    let before = calls(route)
    store.prefetchCompanionKeys()
    await until("speculation of \(route) sent") { calls(route) == before + 1 }
    await until("lanes idle") { idle }
  }

  /// Moves the fake clock once `sleepers` sleeps are waiting, so a wake-up never races the step.
  func advance(_ duration: Duration, sleepers: Int = 0) async {
    if sleepers > 0 { #expect(await clock.waitForSleepers(sleepers), "sleepers: \(sleepers)") }
    clock.advance(by: duration)
    await settle()
  }

  /// Lets woken tasks of the main actor run.
  func settle() async {
    for _ in 0..<20 { await Task.yield() }
  }

  func traces() -> [String] {
    probe.base.read { $0.clientLogs.flatMap(\.events) }.map(\.msg)
  }
}

@MainActor
@Suite("store: voice agent keys fetched ahead of a start")
struct CompanionKeyPrefetchTests {
  @Test("a mint 10 s after a speculation takes its key without a request and logs the age",
    arguments: CompanionKeyRoute.allCases)
  func freshKey(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    await rig.speculate(route)
    await rig.advance(.seconds(10))
    #expect(await rig.mint(route) == .token)
    #expect(rig.calls(route) == 1, "no new request")
    await until("prefetch line") {
      rig.traces().contains("voice-agent: key from prefetch \(route.rawValue), age 10000 ms")
    }
  }

  @Test("a mint 46 s after a speculation makes a new request; the stale key never comes back",
    arguments: CompanionKeyRoute.allCases)
  func staleKey(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    await rig.speculate(route)
    await rig.advance(.seconds(46))
    #expect(await rig.mint(route) == .token)
    #expect(rig.calls(route) == 2, "a new request")
    #expect(rig.store.companionKeys.stock(route) == nil, "the stale key was dropped, not kept for the next start")
    #expect(!rig.traces().contains { $0.hasPrefix("voice-agent: key from prefetch \(route.rawValue)") })
  }

  @Test("two mints join one speculation: the first takes its key, the second requests itself at 3.5 s",
    arguments: CompanionKeyRoute.allCases)
  func twoJoiners(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.probe.set { $0.hold = true }
    rig.store.prefetchCompanionKeys()
    await until("speculation in flight") { rig.calls(route) == 1 }
    let first = Task { await rig.mint(route) }
    await until("first joined") { rig.store.companionKeys.claimedFlights(route) == 1 }
    let second = Task { await rig.mint(route) }
    await rig.advance(.milliseconds(3_400), sleepers: 1)
    #expect(rig.calls(route) == 1, "the second waits for the gap")
    await rig.advance(.milliseconds(100))
    await until("second request at 3.5 s") { rig.calls(route) == 2 }
    rig.probe.release()
    #expect(await first.value == .token)
    #expect(await second.value == .token)
    #expect(rig.calls(route) == 2)
    #expect(rig.store.companionKeys.stock(route) == nil, "the speculation's key went to one taker only")
  }

  @Test("the first joiner cancelled: the key is lost, the second requests itself", arguments: CompanionKeyRoute.allCases)
  func cancelledJoiner(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.probe.set { $0.hold = true }
    rig.store.prefetchCompanionKeys()
    await until("speculation in flight") { rig.calls(route) == 1 }
    let first = Task { await rig.mint(route) }
    await until("first joined") { rig.store.companionKeys.claimedFlights(route) == 1 }
    let second = Task { await rig.mint(route) }
    #expect(await rig.clock.waitForSleepers(1))
    first.cancel()
    rig.probe.release()
    #expect(await first.value == .cancelled)
    await rig.advance(.milliseconds(3_500))
    await until("second request") { rig.calls(route) == 2 }
    rig.probe.release()
    #expect(await second.value == .token)
    #expect(rig.calls(route) == 2)
    #expect(rig.store.companionKeys.stock(route) == nil, "the lost key reached no one")
  }

  @Test("a failed speculation at 0 s, a start at 1 s: the start's request goes out at 3.5 s",
    arguments: CompanionKeyRoute.allCases)
  func forStartAfterFailure(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.answer(route, upstream)
    await rig.speculate(route)
    rig.answer(route, nil)
    await rig.advance(.seconds(1))
    rig.store.prefetchCompanionKeys(forStart: true)
    await rig.advance(.milliseconds(2_400), sleepers: 1)
    #expect(rig.calls(route) == 1)
    await rig.advance(.milliseconds(100))
    await until("start request at 3.5 s") { rig.calls(route) == 2 }
    await until("lanes idle") { rig.idle }
    #expect(await rig.mint(route) == .token)
    #expect(rig.calls(route) == 2, "the start took the key fetched for it")
  }

  @Test("the 13th speculation within an hour sends nothing; a start with the budget spent still does",
    arguments: CompanionKeyRoute.allCases)
  func hourlyBudget(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    for _ in 0..<CompanionKeyPrefetch.speculativePerHour {
      await rig.speculate(route)
      await rig.advance(.seconds(61))
    }
    #expect(rig.calls(route) == 12)
    rig.store.prefetchCompanionKeys()
    // A launch registers its request at once, so an idle lane right after the call means nothing was launched.
    #expect(rig.store.companionKeys.flights(route) == 0, "the 13th speculation within the hour")
    await rig.settle()
    #expect(rig.calls(route) == 12)
    rig.store.prefetchCompanionKeys(forStart: true)
    await until("start request") { rig.calls(route) == 13 }
    await until("lanes idle") { rig.idle }
    // The hour rolls past the first speculation (sent at 0 s): a speculation goes out again.
    await rig.advance(.seconds(3_600 - 12 * 61 + 1))
    await rig.speculate(route)
    #expect(rig.calls(route) == 14)
  }

  @Test("speculations at 0 s and 30 s send one request, also when the first failed", arguments: CompanionKeyRoute.allCases)
  func speculativeGap(route: CompanionKeyRoute) async {
    for failing in [false, true] {
      let rig = await Rig.make()
      if failing { rig.answer(route, upstream) }
      await rig.speculate(route)
      await rig.advance(.seconds(30))
      rig.store.prefetchCompanionKeys()
      #expect(rig.store.companionKeys.flights(route) == 0, "failing first: \(failing)")
      await rig.settle()
      #expect(rig.calls(route) == 1, "failing first: \(failing)")
      await rig.advance(.seconds(31))
      await rig.speculate(route)
      #expect(rig.calls(route) == 2, "after the gap, failing first: \(failing)")
    }
  }

  @Test("a mint answered throttled retries once after 3.5 s, then returns the answer",
    arguments: CompanionKeyRoute.allCases)
  func throttledRetry(route: CompanionKeyRoute) async {
    for recovers in [false, true] {
      let rig = await Rig.make()
      rig.answer(route, throttled)
      let mint = Task { await rig.mint(route) }
      await until("first request") { rig.calls(route) == 1 }
      await rig.advance(.milliseconds(3_400), sleepers: 1)
      #expect(rig.calls(route) == 1)
      if recovers { rig.answer(route, nil) }
      await rig.advance(.milliseconds(100))
      #expect(await mint.value == (recovers ? .token : .throttled))
      #expect(rig.calls(route) == 2, "one retry only")
      await until("retry line") { rig.traces().contains("voice-agent: key retry \(route.rawValue) after throttled") }
    }
  }

  @Test("an account limit (also a 429) is not retried")
  func openAILimitNotRetried() async {
    let rig = await Rig.make()
    rig.probe.set {
      $0.companion = .failure(.rateLimited(APIFailure(status: 429, code: "companion-openai-limit", message: "Limit.")))
    }
    #expect(await rig.store.mintCompanionToken() == .openAILimit(message: "Limit."))
    #expect(rig.calls(.openai) == 1)
  }

  @Test("two mints in a row: the second's own request waits for the gap", arguments: CompanionKeyRoute.allCases)
  func ownGap(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    #expect(await rig.mint(route) == .token)
    let second = Task { await rig.mint(route) }
    await rig.advance(.milliseconds(3_400), sleepers: 1)
    #expect(rig.calls(route) == 1)
    await rig.advance(.milliseconds(100))
    #expect(await second.value == .token)
    #expect(rig.calls(route) == 2)
  }

  @Test("pending mints woken together by one clock jump go out one gap apart", arguments: CompanionKeyRoute.allCases)
  func lateWake(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    #expect(await rig.mint(route) == .token)
    let second = Task { await rig.mint(route) }
    let third = Task { await rig.mint(route) }
    // A suspended phone wakes both waiters at 10 s, long past both slots.
    await rig.advance(.seconds(10), sleepers: 2)
    await until("one request after the jump") { rig.calls(route) == 2 }
    #expect(await rig.clock.waitForSleepers(1), "the other waiter waits a gap after the real start")
    await rig.advance(.milliseconds(3_400))
    #expect(rig.calls(route) == 2)
    await rig.advance(.milliseconds(100))
    #expect(await second.value == .token)
    #expect(await third.value == .token)
    #expect(rig.calls(route) == 3)
  }

  @Test("a throttled answer arriving after the gap: the retry still waits a full gap from the refusal",
    arguments: CompanionKeyRoute.allCases)
  func slowThrottledRetry(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.answer(route, throttled)
    rig.probe.set { $0.hold = true }
    let mint = Task { await rig.mint(route) }
    await until("first request") { rig.calls(route) == 1 }
    await rig.advance(.seconds(5))
    rig.answer(route, nil)
    rig.probe.set { $0.hold = false }
    rig.probe.release()
    await rig.advance(.milliseconds(3_400), sleepers: 1)
    #expect(rig.calls(route) == 1, "the retry waits 3.5 s from the refusal at 5 s")
    await rig.advance(.milliseconds(100))
    #expect(await mint.value == .token)
    #expect(rig.calls(route) == 2)
  }

  @Test("a mint joined to a speculation whose key arrives after the age limit fetches a fresh one",
    arguments: CompanionKeyRoute.allCases)
  func joinedKeyTooOld(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.probe.set { $0.hold = true }
    rig.store.prefetchCompanionKeys()
    await until("speculation in flight") { rig.calls(route) == 1 }
    let joined = Task { await rig.mint(route) }
    await until("joined") { rig.store.companionKeys.claimedFlights(route) == 1 }
    await rig.advance(.seconds(46))
    rig.probe.set { $0.hold = false }
    rig.probe.release()
    #expect(await joined.value == .token)
    #expect(rig.calls(route) == 2, "the 46 s old key was dropped and a fresh one fetched")
    #expect(!rig.traces().contains { $0.hasPrefix("voice-agent: key from prefetch \(route.rawValue)") })
  }

  @Test("a start waiting for the gap while the app goes to the background sends nothing",
    arguments: CompanionKeyRoute.allCases)
  func forStartIntoBackground(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.answer(route, upstream)
    await rig.speculate(route)
    rig.store.prefetchCompanionKeys(forStart: true)
    #expect(await rig.clock.waitForSleepers(1))
    rig.store.setScenePhase(.background)
    await rig.advance(.seconds(4))
    await until("lanes idle") { rig.idle }
    #expect(rig.calls(route) == 1)
    for phase in [ScenePhase.background, .inactive] {
      rig.store.setScenePhase(phase)
      rig.store.prefetchCompanionKeys()
      rig.store.prefetchCompanionKeys(forStart: true)
      #expect(rig.idle, "neither starts when \(phase)")
    }
    await rig.settle()
    #expect(rig.calls(route) == 1)
  }

  @Test("a mint in the background goes out", arguments: CompanionKeyRoute.allCases)
  func mintInBackground(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.store.setScenePhase(.background)
    #expect(await rig.mint(route) == .token)
    #expect(rig.calls(route) == 1)
  }

  @Test("logout during a speculation cuts its key off; the next login requests anew", arguments: CompanionKeyRoute.allCases)
  func logoutCutsFlight(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.probe.set { $0.hold = true }
    rig.store.prefetchCompanionKeys()
    await until("speculation in flight") { rig.calls(route) == 1 }
    let joined = Task { await rig.mint(route) }
    await until("joined") { rig.store.companionKeys.claimedFlights(route) == 1 }
    rig.probe.base.end(.global, error: unauthorized)
    await until("logout") { rig.store.state.auth != .loggedIn }
    rig.probe.set { $0.hold = false }
    rig.probe.release()
    #expect(await joined.value == .loggedOut)
    await until("lanes idle") { rig.idle }
    #expect(rig.store.companionKeys.stock(route) == nil)
    await relogin(rig.store, rig.probe)
    let next = Task { await rig.mint(route) }
    await rig.advance(.milliseconds(3_500), sleepers: 1)
    #expect(await next.value == .token)
    #expect(rig.calls(route) == 2, "a new request, not the old login's key")
  }

  @Test("a 401 to a speculation logs out like a mint", arguments: CompanionKeyRoute.allCases)
  func speculation401(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.answer(route, unauthorized)
    rig.store.prefetchCompanionKeys()
    await until("logout") { rig.store.state.auth != .loggedIn }
    #expect(rig.calls(route) == 1)
  }

  @Test("a refused speculation logs its code", arguments: CompanionKeyRoute.allCases)
  func refusalLine(route: CompanionKeyRoute) async {
    let rig = await Rig.make()
    rig.answer(route, upstream)
    await rig.speculate(route)
    await until("refusal line") { rig.traces().contains("voice-agent: key prefetch \(route.rawValue) companion-openai") }
  }

  @Test("the limits leave the server's throttle room and the key's life a margin (read from server/src)")
  func serverMirror() throws {
    let root = try GoldenFrames.repoRoot()
    func constant(_ file: String, _ name: String) throws -> Int {
      let source = try String(contentsOf: root.appending(path: file), encoding: .utf8)
      let pattern = try Regex("export const \(name) = ([0-9_]+);")
      let match = try #require(source.firstMatch(of: pattern), "no \(name) in \(file)")
      let digits = try #require(match.output[1].substring).replacing("_", with: "")
      return try #require(Int(digits))
    }
    let serverGapMs = try constant("server/src/config/voice.ts", "VOICE_TOKEN_MIN_INTERVAL_MS")
    let hourlyCap = try constant("server/src/config/voice.ts", "VOICE_TOKEN_HOURLY_CAP")
    let openAILife = try constant("server/src/companion/openai-token.ts", "COMPANION_TOKEN_EXPIRES_IN_SECONDS")
    let speechLife = try constant("server/src/voice/soniox.ts", "COMPANION_SPEECH_EXPIRES_IN_SECONDS")
    // Three devices speculating at full budget leave 24 requests an hour for starts and renewals.
    #expect(3 * CompanionKeyPrefetch.speculativePerHour <= hourlyCap - 24)
    #expect(CompanionKeyPrefetch.minGap > .milliseconds(serverGapMs))
    #expect(CompanionKeyPrefetch.maxAge + .seconds(10) <= .seconds(min(openAILife, speechLife)))
  }
}
