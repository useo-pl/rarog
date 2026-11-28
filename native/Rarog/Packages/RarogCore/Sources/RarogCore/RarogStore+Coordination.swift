import Foundation
import RarogContract
import RarogTransport

// Actions of the project coordinator: Merge of a ready thread and the branch diff of a thread. Owner: coordination.
extension RarogStore {
  /// Merge from a thread's ready card: the owner's prompt `Merge: <name>` to the thread's coordinator through the
  /// outbox, as a typed prompt goes, so a coordinator on a permission, a question or an interrupted turn refuses it
  /// with ``SendOutcome/blocked(_:)`` like its message field. `nil` = no Merge for this thread
  /// (``AppState/mergeRequest(forThread:)``), nothing went out.
  public func mergeThread(_ threadId: String) async -> SendOutcome? {
    guard let request = state.mergeRequest(forThread: threadId) else { return nil }
    return await merge(request)
  }

  /// Merge for a request the caller holds, such as the Merge of an Inbox card (its `name` and `coordinatorId`).
  ///
  /// One ready card sends one prompt: the guard of one message (`WaitCheckState`, under
  /// ``AppState/mergeGuardKey(forThread:)``) binds the card to its outbox entry. While that entry is being written,
  /// is on its way or the server took it, nothing goes out (`.ignored`). A Not confirmed entry, or one refused with
  /// Retry, goes again as that same entry (`retry`, the same `clientMessageId`, which the server takes at most once):
  /// a lost reply never turns into a second prompt the coordinator runs. A request whose thread is not ready on the
  /// list has no card to bind and goes out as a plain send.
  ///
  /// Before the prompt goes out the coordinator must be fresh as the message gate wants it
  /// (``freshenCoordinator(_:)``): after a start from the cache a coordinator never opened still waits for its first
  /// transcript, although the list is fresh.
  public func merge(_ request: ThreadMergeRequest) async -> SendOutcome {
    guard let threadId = state.mergeThreadId(for: request), let key = state.mergeGuardKey(forThread: threadId) else {
      return await send(text: request.prompt, to: request.coordinatorId)
    }
    let login = currentLogin
    switch state.guardedSend(key) {
    case .sending, .sent:
      return .ignored
    case let .retry(entryId):
      await freshenCoordinator(request.coordinatorId)
      // As for a new prompt: the read may take a moment, and a thread that left this ready card meanwhile (the
      // coordinator merges it, or it is ready again with a new card) gets no retry of the old prompt.
      guard isCurrentLogin(login), state.guardedSend(key) == .retry(entryId),
        state.mergeGuardKey(forThread: threadId) == key, state.mergeRequest(forThread: threadId) == request
      else { return .ignored }
      // `retry` checks only the start of the agent; the coordinator's other blocks refuse as its message field does.
      if let block = state.sendBlock(for: request.coordinatorId) { return .blocked(block) }
      return await retry(entryId)
    case .ready:
      break
    }
    let entryId = UUID()
    // Reserved before the read, so a second Merge while it runs finds the card taken.
    dispatch(.waitCheck(.reserved(key: key, entryId: entryId)))
    await freshenCoordinator(request.coordinatorId)
    // The read may take a moment: the Merge belongs to the login of the tap and to the card it came from.
    guard isCurrentLogin(login), state.mergeGuardKey(forThread: threadId) == key,
      state.mergeRequest(forThread: threadId) == request
    else {
      dispatch(.waitCheck(.released(key: key, entryId: entryId)))
      return .ignored
    }
    let outcome = await send(text: request.prompt, to: request.coordinatorId, entryId: entryId)
    switch outcome {
    case .accepted, .unconfirmed, .refused:
      // The entry exists; the reducer follows it (accepted, freed by a final refusal or a Discard).
      break
    case .empty, .blocked, .notPersisted, .ignored:
      dispatch(.waitCheck(.released(key: key, entryId: entryId)))
    }
    return outcome
  }

  /// A coordinator restored from the cache and not opened since waits for its first transcript, and until then the
  /// message gate (`MutationRules`) refuses a message to it, also on a fresh list. Merge reads only the coordinator's
  /// state from the list, so the coordinator's transcript is read once first, as the Inbox reads the transcript of a
  /// decision card: a session stream opened without a cursor and closed after its `transcript-snapshot`, within the
  /// gate's own wait (``CoreTiming/compatWait``). Without the snapshot in time the prompt still goes and the gate
  /// refuses it, so its entry stays with Retry and the next Merge reads again. A coordinator on screen gets its
  /// snapshot from its own stream; a list from the cache refuses every mutation anyway.
  func freshenCoordinator(_ sessionId: String) async {
    guard state.auth == .loggedIn, !state.listStale, state.listCache.awaitingTranscripts.contains(sessionId),
      state.viewedSessionId != sessionId
    else { return }
    let login = currentLogin
    let (signals, feed) = AsyncStream.makeStream(of: SupervisorSignal.self)
    let supervisor = StreamSupervisor(
      scope: .session(id: sessionId), transport: transport, timing: timing, render: renderer,
      threshold: stallThreshold, clock: streamClock
    ) { signal in feed.yield(signal) }
    let read = Task.detached {
      await supervisor.run(cursor: nil)
      feed.finish()
    }
    let limit = timing.compatWait
    let deadline = Task {
      try? await Task.sleep(for: limit)
      feed.finish()
    }
    defer {
      read.cancel()
      deadline.cancel()
      feed.finish()
    }
    for await signal in signals {
      switch signal {
      case let .frame(outcome, data, cursor):
        reporter.record(ContractReporter.lines(for: outcome, data: data))
        flushReport()
        guard case let .success(decoded) = outcome, case .transcriptSnapshot = decoded.event else { continue }
        // The coordinator opened meanwhile, or its own stream brought a snapshot: this one is no newer, and a second
        // snapshot would reset a transcript that is already live.
        guard isCurrentLogin(login), state.listCache.awaitingTranscripts.contains(sessionId),
          state.viewedSessionId != sessionId
        else { return }
        dispatch(.frame(decoded.event, source: .session(sessionId), cursor: cursor))
        return
      case let .oversized(part):
        reporter.record([ContractReporter.line(for: part)])
        flushReport()
      case .unauthorized:
        handleUnauthorized(since: login)
        return
      case .sessionGone:
        return
      case .connecting, .opened, .dropped:
        continue
      }
    }
  }

  /// The files and commits of a thread's branch. `nil` = the server has no `coordination` or the session is no
  /// thread (``AppState/branchDiffAvailable(_:)``), nothing went out. A read, so no gates; the sheet keeps the list.
  public func branchDiffFiles(_ sessionId: String) async -> DiffFetchOutcome<BranchDiffFileList>? {
    guard state.branchDiffAvailable(sessionId) else { return nil }
    let login = currentLogin
    do {
      return .loaded(try await transport.branchDiffFiles(sessionId: sessionId))
    } catch {
      return diffOutcome(error, login: login)
    }
  }

  /// The patch of one file of the branch list; `nil` as for ``branchDiffFiles(_:)``.
  public func branchDiffFile(_ sessionId: String, path: String) async -> DiffFetchOutcome<DiffFilePatch>? {
    guard state.branchDiffAvailable(sessionId) else { return nil }
    let login = currentLogin
    do {
      return .loaded(try await transport.branchDiffFile(sessionId: sessionId, path: path))
    } catch {
      return diffOutcome(error, login: login)
    }
  }
}
