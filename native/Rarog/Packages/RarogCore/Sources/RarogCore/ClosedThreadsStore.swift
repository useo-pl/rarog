import Foundation
import Observation
import RarogContract

// The closed threads of the coordinator whose inspector is open: the request policy of
// `GET /api/sessions/<id>/closed-threads` and its latest answer. Not a field of `AppState`: up to 20 threads with 40
// items each do not belong in the value the reducer copies on every frame, and the archive is read only while a
// person looks at it. Owner: coordination.

/// The latest closed threads of the coordinator whose inspector is open, and when they are asked for.
///
/// Rules:
/// - a request goes out only while the panel stands for a coordinator on a server with `closed-threads`
///   (``AppState/closedThreadsAvailable(_:)``) and the global stream is online;
/// - triggers (the panel opening, the return to the foreground, the stream coming back online, a change of the
///   coordinator's threads) fold into requests at least ``CoreTiming/closedThreadsGap`` apart, and a trigger during a
///   request asks once more after its answer;
/// - an answer with `pullRequestsPending` is asked again after ``CoreTiming/closedThreadsRetry``, at most
///   ``maxRetries`` times in a row; a trigger starts the count again;
/// - an answer that comes after the panel's session changed or after `reset` (logout, another server) is dropped, and
///   so is one from an ended login (the store answers `.loggedOut`);
/// - a failed request leaves no closed threads: the inspector shows the open ones only, without a message.
@MainActor
@Observable
public final class ClosedThreadsStore {
  /// How many times in a row an answer with `pullRequestsPending` is asked again.
  public static let maxRetries = 6

  private struct Runtime {
    var generation = 0
    var inFlight: Task<Void, Never>?
    var scheduled: Task<Void, Never>?
    var retry: Task<Void, Never>?
    var lastRequest: ContinuousClock.Instant?
    var wanted = false
    /// Retries since the last trigger.
    var retries = 0
  }

  /// The session whose threads the panel shows (also after the panel closes, until another one opens).
  public private(set) var openSessionId: String?
  /// The panel is on screen: only then do triggers ask the server.
  public private(set) var panelOpen = false
  /// The latest answer and the session it belongs to.
  private var answer: (sessionId: String, threads: [ClosedThread])?

  @ObservationIgnored private var runtime = Runtime()
  @ObservationIgnored let gap: Duration
  @ObservationIgnored let retryDelay: Duration
  /// The store whose route and state the archive uses; set once by the store's initializer.
  @ObservationIgnored weak var owner: RarogStore?

  init(gap: Duration, retry: Duration) {
    self.gap = gap
    retryDelay = retry
  }

  // MARK: - Reading

  /// The closed threads of `sessionId` from the latest answer, newest close first; empty while none came, after a
  /// failure, and for a session that is not a coordinator on a server with `closed-threads`.
  public func threads(_ sessionId: String) -> [ClosedThread] {
    guard let answer, answer.sessionId == sessionId, owner?.state.closedThreadsAvailable(sessionId) == true else {
      return []
    }
    return answer.threads
  }

  // MARK: - Inputs from the screen

  /// The panel shows `sessionId`: a request. Another session than before drops the previous one's answer, its
  /// requests and their late answers.
  public func panelOpened(_ sessionId: String) {
    if sessionId != openSessionId {
      cancelRequests()
      answer = nil
      openSessionId = sessionId
    }
    panelOpen = true
    requestRefresh()
  }

  /// The panel left the screen: no new requests and no retries; a request in flight still lands.
  public func panelClosed() {
    panelOpen = false
    runtime.wanted = false
    runtime.scheduled?.cancel()
    runtime.scheduled = nil
    runtime.retry?.cancel()
    runtime.retry = nil
  }

  // MARK: - Inputs the store wires itself

  /// A trigger: the panel opening, the return to the foreground, the stream back online, a change of the
  /// coordinator's threads. It starts the retry count again.
  func requestRefresh() {
    guard let sessionId = openSessionId, canRequest(sessionId) else { return }
    runtime.retries = 0
    runtime.retry?.cancel()
    runtime.retry = nil
    runtime.wanted = true
    schedule()
  }

  /// Logout or another server: the answer goes, and answers in flight are dropped.
  func reset() {
    cancelRequests()
    answer = nil
    openSessionId = nil
    panelOpen = false
  }

  // MARK: - Requests

  /// Only while the global stream is online: a request without the connection would fail anyway, and the stream
  /// coming back online is a trigger of its own, so the return to the foreground (whose streams reopen) asks once.
  private func canRequest(_ sessionId: String) -> Bool {
    guard panelOpen, sessionId == openSessionId, let state = owner?.state else { return false }
    return state.global == .online && state.closedThreadsAvailable(sessionId)
  }

  private func cancelRequests() {
    runtime.inFlight?.cancel()
    runtime.scheduled?.cancel()
    runtime.retry?.cancel()
    runtime = Runtime(generation: runtime.generation + 1)
  }

  private func schedule() {
    guard runtime.scheduled == nil else { return }
    let generation = runtime.generation
    var wait = Duration.zero
    if let last = runtime.lastRequest {
      let since = ContinuousClock.now - last
      if since < gap { wait = gap - since }
    }
    runtime.scheduled = Task { [weak self] in
      if wait > .zero { try? await Task.sleep(for: wait) }
      guard !Task.isCancelled else { return }
      self?.run(generation: generation)
    }
  }

  private func run(generation: Int) {
    guard generation == runtime.generation else { return }
    runtime.scheduled = nil
    // A request in flight carries the wish over: its answer schedules the next one.
    guard runtime.wanted, runtime.inFlight == nil, let sessionId = openSessionId, canRequest(sessionId), let owner
    else { return }
    runtime.wanted = false
    runtime.lastRequest = .now
    runtime.inFlight = Task { [weak self, weak owner] in
      guard let owner else { return }
      let outcome = await owner.readClosedThreads(sessionId)
      self?.finish(generation: generation, sessionId: sessionId, outcome: outcome)
    }
  }

  private func finish(
    generation: Int, sessionId: String, outcome: DiffFetchOutcome<ClosedThreadsResponse>?
  ) {
    guard generation == runtime.generation, sessionId == openSessionId else { return }
    runtime.inFlight = nil
    var pending = false
    switch outcome {
    case let .loaded(response)?:
      answer = (sessionId, response.threads)
      pending = response.pullRequestsPending
    case .loggedOut?:
      return
    case nil, .refused?, .offline?, .timedOut?, .failed?:
      answer = nil
    }
    if runtime.wanted, canRequest(sessionId) {
      schedule()
    } else if pending, runtime.retries < Self.maxRetries, canRequest(sessionId) {
      runtime.retries += 1
      let delay = retryDelay
      runtime.retry = Task { [weak self] in
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled else { return }
        self?.retryFired(generation: generation)
      }
    }
  }

  private func retryFired(generation: Int) {
    guard generation == runtime.generation else { return }
    runtime.retry = nil
    guard let sessionId = openSessionId, canRequest(sessionId) else { return }
    runtime.wanted = true
    schedule()
  }

  // MARK: - Tests

  /// Nothing in flight, scheduled or waiting to retry: the synchronization point of tests.
  var idle: Bool {
    runtime.inFlight == nil && runtime.scheduled == nil && runtime.retry == nil
  }
}
