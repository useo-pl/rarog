import Foundation
import RarogContract
import RarogTransport

// Voice agent keys fetched ahead of a start, and the one path every key request of the two routes takes (the
// OpenAI key, the Soniox speech key). Owner: voice agent. `RarogStore+Companion` maps the outcomes; RarogUI says when
// to fetch ahead (``RarogStore/prefetchCompanionKeys(forStart:)``).
//
// One lane per route:
// - every own request of the lane (a mint, a start, a speculation) goes out at least `minGap` after the previous one
//   actually started (a retry after the server's throttle also `minGap` after the refusal arrived), because the
//   server's throttle is shared by every device and counts failed attempts too;
// - a request in flight takes joiners, but its key goes to one taker only: the first joiner, or the stock when no one
//   joined. A second joiner makes its own request; a taker cancelled before the key arrives loses the key;
// - the stock holds one key of the current login, handed out while it is at most `maxAge` old (counted from the
//   request's start; the OpenAI key lives 60 s from the moment OpenAI makes it);
// - a speculation has its own budget (`speculativeGap`, `speculativePerHour`), so prefetching never eats the hourly cap
//   that starts and renewals need;
// - a speculation and a start never go out from the background; a mint does (a conversation in the background
//   renews its speech key).
// Logout, unpairing and a server switch clear the stock and cut the requests in flight; the gap clock and the
// speculation history stay, because the server still counts those attempts.

/// Route of a voice agent key.
enum CompanionKeyRoute: String, Sendable, CaseIterable {
  case openai
  case speech
}

/// Time of the key lanes: time since an origin, and a sleep. Tests swap in a fake clock.
struct CompanionKeyClock: Sendable {
  var now: @Sendable () -> Duration
  var sleep: @Sendable (Duration) async throws -> Void

  static func system() -> CompanionKeyClock {
    let origin = ContinuousClock.now
    return CompanionKeyClock(now: { ContinuousClock.now - origin }, sleep: { try await Task.sleep(for: $0) })
  }
}

/// A request of a lane that went out: its answer and when it started.
struct CompanionKeySent<Key: Sendable>: Sendable {
  let result: Result<Key, TransportError>
  let sentAt: Duration
}

/// The key requests of one route (the store field `companionKeys`).
struct CompanionKeyLane<Key: Sendable> {
  enum Kind {
    case mint
    case forStart
    case speculative
  }

  struct Flight {
    let task: Task<CompanionKeySent<Key>?, Never>
    let login: Int
    let kind: Kind
    /// A taker holds the key of this request; nobody else gets it, and it never goes to the stock.
    var claimed: Bool
  }

  struct Stock {
    let key: Key
    let login: Int
    let sentAt: Duration
  }

  /// Start of the latest own request of the lane that actually went out.
  var lastStart: Duration?
  /// Starts of the speculations sent within the last hour.
  var speculations: [Duration] = []
  var stock: Stock?
  var flights: [UUID: Flight] = [:]
}

/// The voice agent's key lanes and their clock (store field, owner: this file).
struct CompanionKeyPrefetch {
  /// Gap between the starts of two own requests of one route; above the server's 3 s.
  static let minGap: Duration = .milliseconds(3_500)
  /// Oldest key handed out from the stock, counted from its request's start.
  static let maxAge: Duration = .seconds(45)
  /// Gap between two speculations of one route.
  static let speculativeGap: Duration = .seconds(60)
  /// Speculations of one route per rolling hour on this device.
  static let speculativePerHour = 12
  static let hour: Duration = .seconds(3_600)

  var clock = CompanionKeyClock.system()
  var openai = CompanionKeyLane<CompanionToken>()
  var speech = CompanionKeyLane<CompanionSpeechToken>()

  /// Requests of `route` a taker holds (tests).
  func claimedFlights(_ route: CompanionKeyRoute) -> Int {
    switch route {
    case .openai: openai.flights.values.count(where: \.claimed)
    case .speech: speech.flights.values.count(where: \.claimed)
    }
  }

  /// Requests of `route` in flight or waiting for their slot (tests).
  func flights(_ route: CompanionKeyRoute) -> Int {
    switch route {
    case .openai: openai.flights.count
    case .speech: speech.flights.count
    }
  }

  /// When the stocked key of `route` was requested, `nil` without one (tests).
  func stock(_ route: CompanionKeyRoute) -> Duration? {
    switch route {
    case .openai: openai.stock?.sentAt
    case .speech: speech.stock?.sentAt
    }
  }
}

/// What a mint got from its lane, before the route names the outcome.
enum CompanionKeyTake<Key: Sendable> {
  case key(Key)
  /// A refusal of the request; `login` is the login it went out in (a 401 logs out only that one).
  case failure(TransportError, login: Int)
  case loggedOut
  case cancelled
}

/// How one route fetches its key and which answers are the server's throttle.
struct CompanionKeyRouteSpec<Key: Sendable>: Sendable {
  let route: CompanionKeyRoute
  let lane: WritableKeyPath<CompanionKeyPrefetch, CompanionKeyLane<Key>> & Sendable
  let fetch: @Sendable (any RarogTransporting) async -> Result<Key, TransportError>
  /// The server's throttle (another device took the slot): worth one retry after the gap.
  let isThrottled: @Sendable (TransportError) -> Bool
}

extension CompanionKeyRouteSpec where Key == CompanionToken {
  /// `vertexAware`: the server has the capability `vertex-sessions`, so the body may say that this app keeps the voice
  /// agent away from Google Vertex sessions (`AppState.voiceAgentAccess(_:)`).
  static func openai(vertexAware: Bool) -> CompanionKeyRouteSpec {
    CompanionKeyRouteSpec(
      route: .openai, lane: \.openai,
      fetch: { transport in
        do throws(TransportError) {
          return .success(try await transport.companionToken(vertexAware: vertexAware))
        } catch {
          return .failure(error)
        }
      },
      isThrottled: { error in
        // `companion-openai-limit` is the OpenAI account's limit, also a 429: a retry would not help.
        if case let .rateLimited(failure) = error { return failure.code != "companion-openai-limit" }
        return false
      })
  }
}

extension CompanionKeyRouteSpec where Key == CompanionSpeechToken {
  static var speech: CompanionKeyRouteSpec {
    CompanionKeyRouteSpec(
      route: .speech, lane: \.speech,
      fetch: { transport in
        do throws(TransportError) {
          return .success(try await transport.companionSpeechToken())
        } catch {
          return .failure(error)
        }
      },
      isThrottled: { error in
        if case .rateLimited = error { return true }
        return false
      })
  }
}

extension RarogStore {
  /// Fetches both voice agent keys ahead of a start, so the start takes them without waiting. `forStart: false` is a
  /// speculation (the agent's button is shown and enabled): it has its own budget. `forStart: true` is a tap before
  /// the conversation's own preparation: no speculation budget, only the gap. Neither does anything without a login,
  /// in the background, with a fresh key in the stock or with a request of the route already running.
  public func prefetchCompanionKeys(forStart: Bool = false) {
    prefetchCompanionKey(.openai, forStart: forStart)
    prefetchCompanionKey(.speech, forStart: forStart)
  }

  /// Logout, unpairing, a server switch: the stock goes, the requests in flight are cut off.
  func forgetCompanionKeys() {
    for flight in companionKeys.openai.flights.values { flight.task.cancel() }
    for flight in companionKeys.speech.flights.values { flight.task.cancel() }
    companionKeys.openai.flights = [:]
    companionKeys.speech.flights = [:]
    companionKeys.openai.stock = nil
    companionKeys.speech.stock = nil
  }

  /// A key for a conversation: the stocked one, the key of a request in flight it joins, or its own request (one
  /// retry after the gap when the server's throttle answers).
  func takeCompanionKey<Key>(_ spec: CompanionKeyRouteSpec<Key>) async -> CompanionKeyTake<Key> {
    guard state.auth == .loggedIn else { return .loggedOut }
    let login = currentLogin
    let clock = companionKeys.clock
    if let stock = companionKeys[keyPath: spec.lane].stock {
      // Taken once, fresh or not: a stale key never comes back.
      companionKeys[keyPath: spec.lane].stock = nil
      let age = clock.now() - stock.sentAt
      if stock.login == login, age <= CompanionKeyPrefetch.maxAge {
        traceKeyFromPrefetch(spec.route, age: age)
        return .key(stock.key)
      }
    }
    var sent: CompanionKeySent<Key>?
    let joinable = companionKeys[keyPath: spec.lane].flights.first { !$0.value.claimed && $0.value.login == login }
    if let joined = joinable {
      companionKeys[keyPath: spec.lane].flights[joined.key]?.claimed = true
      sent = await awaitFlight(joined.value.task)
      guard isCurrentLogin(login), state.auth == .loggedIn else { return .loggedOut }
      if Task.isCancelled { return .cancelled }
      if let joinedSent = sent, case .success = joinedSent.result {
        let age = clock.now() - joinedSent.sentAt
        if age <= CompanionKeyPrefetch.maxAge {
          traceKeyFromPrefetch(spec.route, age: age)
        } else {
          // The joined request answered too late: its key is dropped and a fresh one fetched, not a retry.
          sent = nil
        }
      }
    }
    var retried = false
    var notBefore: Duration?
    while true {
      if let sent {
        switch sent.result {
        case let .success(key):
          return .key(key)
        case let .failure(error):
          guard spec.isThrottled(error), !retried else { return .failure(error, login: login) }
          retried = true
          // The server's slot was taken when the refusal came: the retry waits a full gap from that moment.
          notBefore = clock.now() + CompanionKeyPrefetch.minGap
          trace("voice-agent: key retry \(spec.route.rawValue) after throttled", budget: .voiceAgent)
        }
      }
      let task = launchCompanionKeyRequest(spec, kind: .mint, login: login, notBefore: notBefore)
      sent = await awaitFlight(task)
      guard isCurrentLogin(login), state.auth == .loggedIn else { return .loggedOut }
      if Task.isCancelled || sent == nil { return .cancelled }
    }
  }

  /// The OpenAI key's route for the server as the app knows it now.
  var openAIKeyRoute: CompanionKeyRouteSpec<CompanionToken> {
    .openai(vertexAware: state.capabilities?.vertexSessions == true)
  }

  private func prefetchCompanionKey(_ route: CompanionKeyRoute, forStart: Bool) {
    switch route {
    case .openai: prefetchCompanionKey(openAIKeyRoute, forStart: forStart)
    case .speech: prefetchCompanionKey(CompanionKeyRouteSpec.speech, forStart: forStart)
    }
  }

  private func prefetchCompanionKey<Key>(_ spec: CompanionKeyRouteSpec<Key>, forStart: Bool) {
    guard state.auth == .loggedIn, phase == .active else { return }
    let login = currentLogin
    let now = companionKeys.clock.now()
    let lane = companionKeys[keyPath: spec.lane]
    if let stock = lane.stock, stock.login == login, now - stock.sentAt <= CompanionKeyPrefetch.maxAge { return }
    guard lane.flights.isEmpty else { return }
    if !forStart {
      let recent = lane.speculations.filter { now - $0 < CompanionKeyPrefetch.hour }
      companionKeys[keyPath: spec.lane].speculations = recent
      if let last = recent.last, now - last < CompanionKeyPrefetch.speculativeGap { return }
      guard recent.count < CompanionKeyPrefetch.speculativePerHour else { return }
    }
    launchCompanionKeyRequest(spec, kind: forStart ? .forStart : .speculative, login: login)
  }

  /// One own request of the lane. It goes out at least `minGap` after the last request of the lane that actually
  /// started (and not before `notBefore`); the gap is checked again after every wake-up, so waiters woken together
  /// (a suspended phone, an oversleep) still go out one gap apart. It goes out unless the login changed, or, for a
  /// speculation or a start, the app left the foreground. `nil` = it never went out.
  @discardableResult
  private func launchCompanionKeyRequest<Key>(
    _ spec: CompanionKeyRouteSpec<Key>, kind: CompanionKeyLane<Key>.Kind, login: Int, notBefore: Duration? = nil
  ) -> Task<CompanionKeySent<Key>?, Never> {
    let clock = companionKeys.clock
    let transport = transport
    let id = UUID()
    let task = Task { @MainActor [weak self] () -> CompanionKeySent<Key>? in
      while true {
        guard let self else { return nil }
        let now = clock.now()
        var due = notBefore.map { max(now, $0) } ?? now
        if let last = self.companionKeys[keyPath: spec.lane].lastStart {
          due = max(due, last + CompanionKeyPrefetch.minGap)
        }
        if due <= now { break }
        do {
          try await clock.sleep(due - now)
        } catch {
          self.companionKeys[keyPath: spec.lane].flights[id] = nil
          return nil
        }
      }
      guard let self else { return nil }
      let foreground = kind == .mint || self.phase == .active
      guard !Task.isCancelled, foreground, self.isCurrentLogin(login), self.state.auth == .loggedIn else {
        self.companionKeys[keyPath: spec.lane].flights[id] = nil
        return nil
      }
      // Checked and recorded in one step on the main actor: no other request of the lane can start in between.
      let sentAt = clock.now()
      self.companionKeys[keyPath: spec.lane].lastStart = sentAt
      if kind == .speculative { self.companionKeys[keyPath: spec.lane].speculations.append(sentAt) }
      let result = await spec.fetch(transport)
      let sent = CompanionKeySent(result: result, sentAt: sentAt)
      self.finishCompanionKeyRequest(spec, id: id, sent: sent, login: login)
      return sent
    }
    companionKeys[keyPath: spec.lane].flights[id] = .init(task: task, login: login, kind: kind, claimed: kind == .mint)
    return task
  }

  /// The answer of a request: the key of a request nobody took goes to the stock; a refusal nobody took is logged,
  /// and a 401 logs out the login it went out in. A request cut off by logout leaves nothing.
  private func finishCompanionKeyRequest<Key>(
    _ spec: CompanionKeyRouteSpec<Key>, id: UUID, sent: CompanionKeySent<Key>, login: Int
  ) {
    guard let flight = companionKeys[keyPath: spec.lane].flights.removeValue(forKey: id),
      isCurrentLogin(login), state.auth == .loggedIn
    else { return }
    guard !flight.claimed else { return }
    switch sent.result {
    case let .success(key):
      companionKeys[keyPath: spec.lane].stock = .init(key: key, login: login, sentAt: sent.sentAt)
    case .failure(.cancelled):
      break
    case let .failure(error):
      trace("voice-agent: key prefetch \(spec.route.rawValue) \(Self.companionKeyCode(error))", budget: .voiceAgent)
      if case .unauthorized = error { handleUnauthorized(since: login) }
    }
  }

  /// Waits for a lane's request; the waiter's cancel cancels it, so its key is lost rather than handed on.
  private func awaitFlight<Key>(_ task: Task<CompanionKeySent<Key>?, Never>) async -> CompanionKeySent<Key>? {
    await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      task.cancel()
    }
  }

  private func traceKeyFromPrefetch(_ route: CompanionKeyRoute, age: Duration) {
    let milliseconds = age.components.seconds * 1_000 + age.components.attoseconds / 1_000_000_000_000_000
    trace("voice-agent: key from prefetch \(route.rawValue), age \(milliseconds) ms", budget: .voiceAgent)
  }

  /// The code a refused speculation logs: the server's code, else the status or the kind of failure.
  private static func companionKeyCode(_ error: TransportError) -> String {
    switch error {
    case let .http(failure), let .forbidden(failure), let .rateLimited(failure), let .unauthorized(failure):
      return failure.code ?? String(failure.status)
    case .refused: return "refused"
    case .timedOut: return "timeout"
    case .offline: return "offline"
    case .cancelled: return "cancelled"
    case .invalidResponse: return "invalid-response"
    }
  }
}
