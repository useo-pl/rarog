import Foundation
import RarogContract
import RarogCore
import RarogTransport
import Synchronization

// The one `RarogTransporting` of the UIKit test target, with its shared behaviours: a held close (`CloseHold`), a held
// read (`ReadHold`) and the results of the dictation token in order (`VoiceTokenScript`). A new route of the protocol
// changes this file only (a refusal, plus an `on<Route>` handler when a test needs the route); a new test file uses
// this transport instead of its own copy. Tests: `UIKitTransportTests`. Owner: UIKit tests.

/// Test transport for a real `RarogStore`: a test gives the routes it needs as handlers. A route without a handler
/// refuses with `TransportError.invalidResponse` naming the route, so nothing reaches the network and an unexpected
/// call shows up in the test. Presence and the client log, which the store sends on its own, are accepted silently;
/// the transport has a credential.
struct UIKitTransport: RarogTransporting {
  var onCommands: (@Sendable (_ sessionId: String) async throws(TransportError) -> CommandList)?
  var onSend: (@Sendable (_ sessionId: String, _ upload: MessageUpload) async throws(TransportError) -> MessageAccepted?)?
  var onInterrupt: (@Sendable (_ sessionId: String) async throws(TransportError) -> InterruptResponse)?
  var onDecidePermission: (@Sendable (_ body: PermissionDecisionBody) async throws(TransportError) -> Void)?
  var onCloseSession: (@Sendable (_ sessionId: String) async throws(TransportError) -> Void)?
  var onVoiceToken: (@Sendable () async throws(TransportError) -> VoiceToken)?
  var onIssuePairingCode: (@Sendable () async throws(TransportError) -> PairingIssued)?
  var onCancelPairingCode: (@Sendable () async throws(TransportError) -> Void)?
  var onTakeBackQueue: (@Sendable (_ sessionId: String, _ operationId: UUID) async throws(TransportError) -> QueueTakeBackResponse)?
  var onInboxCards: (@Sendable () async throws(TransportError) -> InboxList)?
  var onRemoveInboxCard: (@Sendable (_ sessionId: String, _ body: InboxActionBody) async throws(TransportError) -> InboxActionResponse)?
  /// The JSON frames a stream of `scope` sends at once; the stream then stays open until its reader ends it.
  var onOpenStream: (@Sendable (_ scope: StreamScope) async throws(TransportError) -> [String])?
  var onDecideDialog: (@Sendable (_ sessionId: String, _ body: PermissionDecisionBody) async throws(TransportError) -> Void)?
  /// The voice agent's keys: the Realtime token and the Soniox speech key.
  var onCompanionToken: (@Sendable () async throws(TransportError) -> CompanionToken)?
  var onCompanionSpeechToken: (@Sendable () async throws(TransportError) -> CompanionSpeechToken)?
  var onSessionFiles: (@Sendable (_ sessionId: String, _ dir: String) async throws(TransportError) -> FileListing)?
  var onFetchSessionFile: (@Sendable (_ sessionId: String, _ path: String, _ maxBytes: Int) async throws(TransportError) -> SessionFileFetch)?
  var onSessionFileIndex: (@Sendable (_ sessionId: String) async throws(TransportError) -> FileIndex)?
  /// The voice agent's session catalog, which a start across sessions reads before it opens the conversation.
  var onCompanionSessions: (@Sendable () async throws(TransportError) -> CompanionSessions)?
  /// A key of the live dialog card; a test holds it here to see the card between the key and its answer.
  var onPressDialogKey: (@Sendable (_ sessionId: String, _ body: DialogKeyBody) async throws(TransportError) -> DialogKeyResponse)?
  var onBranchDiffFiles: (@Sendable (_ sessionId: String) async throws(TransportError) -> BranchDiffFileList)?
  var onClosedThreads: (@Sendable (_ sessionId: String) async throws(TransportError) -> ClosedThreadsResponse)?
  var onRenameTerminal: (@Sendable (_ id: String, _ name: String?) async throws(TransportError) -> TerminalRenameResponse)?
  /// `DELETE /api/term/<id>`; without it the close refuses.
  var onCloseTerminal: (@Sendable (_ id: String) async throws(TransportError) -> Void)?
  /// `GET /api/term`; without it the read ends as cancelled, which leaves the store's terminal list as it is.
  var onTerminals: (@Sendable () async throws(TransportError) -> TerminalList)?
  /// `POST /api/sessions/<id>/seen`: a screen received the session's result.
  var onMarkSeen: (@Sendable (_ sessionId: String) async throws(TransportError) -> Void)?
  /// `POST /api/sessions/<id>/visit`: a person opened the session; without it the visit refuses, which the store
  /// drops silently.
  var onVisit: (@Sendable (_ sessionId: String) async throws(TransportError) -> Void)?
  /// The answer of a question card; without it the answer refuses.
  var onAnswerQuestion: (@Sendable (_ sessionId: String, _ qId: String, _ body: AnswersBody) async throws(TransportError) -> Void)?

  /// `POST /api/sessions`, `POST /api/sessions/vertex` and `POST /api/sessions/<id>/restart`; without one it refuses.
  var onCreateSession: (@Sendable (_ body: CreateSessionBody) async throws(TransportError) -> CreateSessionResponse)?
  var onCreateVertexSession: (@Sendable (_ body: CreateVertexSessionBody) async throws(TransportError) -> CreateSessionResponse)?
  var onRestartSession: (@Sendable (_ sessionId: String) async throws(TransportError) -> RestartResponse)?
  /// `GET /api/models`; without it the read refuses and the New Session window has no model list.
  var onModels: (@Sendable () async throws(TransportError) -> ModelList)?
  /// `GET /api/resumable`: the conversations of the New Session window.
  var onResumable: (@Sendable (_ cwd: String) async throws(TransportError) -> ResumableList)?

  /// Every close waits in `hold` until the test releases it by its session id.
  static func holdingCloses(_ hold: CloseHold) -> UIKitTransport {
    UIKitTransport(onCloseSession: { sessionId in await hold.pause(sessionId) })
  }

  /// `voiceToken()` answers from `script`, one result per call.
  static func scriptedVoiceTokens(_ script: VoiceTokenScript) -> UIKitTransport {
    UIKitTransport(onVoiceToken: { () throws(TransportError) -> VoiceToken in try script.next() })
  }

  var hasCredential: Bool { true }
  func presence(_ body: PresenceBody) async throws(TransportError) {}
  func clientLog(_ body: ClientLogBody) async throws(TransportError) {}

  func commands(sessionId: String) async throws(TransportError) -> CommandList {
    guard let onCommands else { return try refused() }
    return try await onCommands(sessionId)
  }
  func sendMessage(
    sessionId: String, _ upload: MessageUpload, timeout: Duration?, progress: (@Sendable (UploadProgress) -> Void)?
  ) async throws(TransportError) -> MessageAccepted? {
    guard let onSend else { return try refused() }
    return try await onSend(sessionId, upload)
  }
  func interruptSession(sessionId: String) async throws(TransportError) -> InterruptResponse {
    guard let onInterrupt else { return try refused() }
    return try await onInterrupt(sessionId)
  }
  func decidePermission(sessionId: String, permId: String, _ body: PermissionDecisionBody) async throws(TransportError) {
    guard let onDecidePermission else { return try refused() }
    try await onDecidePermission(body)
  }
  func closeSession(sessionId: String, _ body: CloseSessionBody) async throws(TransportError) {
    guard let onCloseSession else { return try refused() }
    try await onCloseSession(sessionId)
  }
  func voiceToken() async throws(TransportError) -> VoiceToken {
    guard let onVoiceToken else { return try refused() }
    return try await onVoiceToken()
  }

  func version() async throws(TransportError) -> VersionInfo { try refused() }
  func usage() async throws(TransportError) -> PlanUsage { try refused() }
  func usageDetails() async throws(TransportError) -> PlanUsage { try refused() }
  func mac() async throws(TransportError) -> MacLoad { try refused() }
  func openStream(
    _ scope: StreamScope, lastEventId: String?, watch: StreamStallGuard
  ) async throws(TransportError) -> AsyncThrowingStream<SSEParser.Output, any Error> {
    guard let onOpenStream else { return try refused() }
    let frames = try await onOpenStream(scope)
    let (stream, continuation) = AsyncThrowingStream<SSEParser.Output, any Error>.makeStream()
    continuation.onTermination = { _ in watch.ended() }
    // The stall guard hears the request and its first bytes, as `RarogClient` reports them.
    watch.sent()
    watch.received()
    for frame in frames { continuation.yield(.event(SSEEvent(data: frame))) }
    return stream
  }
  func recentProjects() async throws(TransportError) -> RecentProjectList { try refused() }
  func createSession(_ body: CreateSessionBody) async throws(TransportError) -> CreateSessionResponse {
    guard let onCreateSession else { return try refused() }
    return try await onCreateSession(body)
  }
  func createVertexSession(_ body: CreateVertexSessionBody) async throws(TransportError) -> CreateSessionResponse {
    guard let onCreateVertexSession else { return try refused() }
    return try await onCreateVertexSession(body)
  }
  func models() async throws(TransportError) -> ModelList {
    guard let onModels else { return try refused() }
    return try await onModels()
  }
  func setSessionModel(sessionId: String, _ body: SessionModelBody) async throws(TransportError) -> SessionModelAccepted {
    try refused()
  }
  func setSessionMode(sessionId: String, _ body: SessionModeBody) async throws(TransportError) { try refused() as Void }
  func restartSession(sessionId: String, resend: SessionPromptBlocked?) async throws(TransportError) -> RestartResponse {
    guard let onRestartSession else { return try refused() }
    return try await onRestartSession(sessionId)
  }
  func sessionDiff(sessionId: String) async throws(TransportError) -> SessionDiff { try refused() }
  func sessionDiffFiles(sessionId: String) async throws(TransportError) -> DiffFileList { try refused() }
  func sessionDiffFile(sessionId: String, path: String) async throws(TransportError) -> DiffFilePatch { try refused() }
  func branchDiffFiles(sessionId: String) async throws(TransportError) -> BranchDiffFileList {
    guard let onBranchDiffFiles else { return try refused() }
    return try await onBranchDiffFiles(sessionId)
  }
  func branchDiffFile(sessionId: String, path: String) async throws(TransportError) -> DiffFilePatch { try refused() }
  func closedThreads(sessionId: String) async throws(TransportError) -> ClosedThreadsResponse {
    guard let onClosedThreads else { return try refused() }
    return try await onClosedThreads(sessionId)
  }
  func notes(cwd: String) async throws(TransportError) -> NotesDoc { try refused() }
  func saveNotes(_ body: NotesPutBody) async throws(TransportError) -> NotesSaveResult { try refused() }
  func answerQuestion(sessionId: String, qId: String, _ body: AnswersBody) async throws(TransportError) {
    guard let onAnswerQuestion else { return try refused() }
    try await onAnswerQuestion(sessionId, qId, body)
  }
  func decideDialog(sessionId: String, _ body: PermissionDecisionBody) async throws(TransportError) {
    guard let onDecideDialog else { return try refused() }
    try await onDecideDialog(sessionId, body)
  }
  func resumeSession(sessionId: String) async throws(TransportError) -> ResumeResponse { try refused() }
  func markSeen(sessionId: String) async throws(TransportError) {
    guard let onMarkSeen else { return try refused() }
    try await onMarkSeen(sessionId)
  }
  func markUnseen(sessionId: String) async throws(TransportError) { try refused() as Void }
  func directory(_ path: String?) async throws(TransportError) -> DirListing { try refused() }
  func resumable(cwd: String) async throws(TransportError) -> ResumableList {
    guard let onResumable else { return try refused() }
    return try await onResumable(cwd)
  }
  func recentResumable(cwd: String) async throws(TransportError) -> ResumableList { try refused() }
  func makeDirectory(_ body: MakeDirBody) async throws(TransportError) -> DirEntry { try refused() }
  func uploadImage(sessionId: String, file: String) async throws(TransportError) -> Data { try refused() }
  func issuePairingCode() async throws(TransportError) -> PairingIssued {
    guard let onIssuePairingCode else { return try refused() }
    return try await onIssuePairingCode()
  }
  func cancelPairingCode() async throws(TransportError) {
    guard let onCancelPairingCode else { return try refused() }
    try await onCancelPairingCode()
  }

  func companionToken(vertexAware: Bool) async throws(TransportError) -> CompanionToken {
    guard let onCompanionToken else { return try refused() }
    return try await onCompanionToken()
  }
  func companionSpeechToken() async throws(TransportError) -> CompanionSpeechToken {
    guard let onCompanionSpeechToken else { return try refused() }
    return try await onCompanionSpeechToken()
  }
  func takeBackQueue(sessionId: String, operationId: UUID) async throws(TransportError) -> QueueTakeBackResponse {
    guard let onTakeBackQueue else { return try refused() }
    return try await onTakeBackQueue(sessionId, operationId)
  }
  func companionAsk(sessionId: String, _ body: CompanionAskBody) async throws(TransportError) -> CompanionAnswer {
    try refused()
  }
  func companionSessions() async throws(TransportError) -> CompanionSessions {
    guard let onCompanionSessions else { return try refused() }
    return try await onCompanionSessions()
  }
  func companionTurns(sessionId: String, count: Int) async throws(TransportError) -> CompanionTurns { try refused() }
  func pickUpResult(sessionId: String, _ pickUp: SeenPickUp) async throws(TransportError) { try refused() as Void }
  func inboxCards() async throws(TransportError) -> InboxList {
    guard let onInboxCards else { return try refused() }
    return try await onInboxCards()
  }
  func inboxCard(sessionId: String) async throws(TransportError) -> InboxCardResponse { try refused() }
  func removeInboxCard(sessionId: String, _ body: InboxActionBody) async throws(TransportError) -> InboxActionResponse {
    guard let onRemoveInboxCard else { return try refused() }
    return try await onRemoveInboxCard(sessionId, body)
  }
  func restoreInboxCard(sessionId: String, _ body: InboxActionBody) async throws(TransportError) -> InboxActionResponse {
    try refused()
  }
  func sessionFiles(sessionId: String, dir: String) async throws(TransportError) -> FileListing {
    guard let onSessionFiles else { return try refused() }
    return try await onSessionFiles(sessionId, dir)
  }
  func fetchSessionFile(sessionId: String, path: String, maxBytes: Int) async throws(TransportError) -> SessionFileFetch {
    guard let onFetchSessionFile else { return try refused() }
    return try await onFetchSessionFile(sessionId, path, maxBytes)
  }
  func sessionFileIndex(sessionId: String) async throws(TransportError) -> FileIndex {
    guard let onSessionFileIndex else { return try refused() }
    return try await onSessionFileIndex(sessionId)
  }
  func pressDialogKey(sessionId: String, _ body: DialogKeyBody) async throws(TransportError) -> DialogKeyResponse {
    guard let onPressDialogKey else { return try refused() }
    return try await onPressDialogKey(sessionId, body)
  }
  func renameTerminal(id: String, name: String?) async throws(TransportError) -> TerminalRenameResponse {
    guard let onRenameTerminal else { return try refused() }
    return try await onRenameTerminal(id, name)
  }
  func closeProject(key: String) async throws(TransportError) -> ProjectCloseResponse { try refused() }
  func visitSession(sessionId: String) async throws(TransportError) {
    guard let onVisit else { return try refused() }
    try await onVisit(sessionId)
  }
  func visitTerminal(id: String) async throws(TransportError) -> TerminalVisitResponse { try refused() }
  func registerApns(
    token: String, environment: ApnsEnvironment, topic: String?, alerts: Bool, test: Bool
  ) async throws(TransportError) {
    try refused() as Void
  }
  func apnsStatus(token: String) async throws(TransportError) -> ApnsStatus { try refused() }
  func registerLiveActivity(_ body: LiveActivityRegisterBody) async throws(TransportError) { try refused() as Void }
  func endLiveActivity(_ body: LiveActivityEndBody) async throws(TransportError) { try refused() as Void }

  /// The refusal of a route the test did not give: `invalidResponse` with the route's name.
  static func refusal(_ route: String) -> TransportError { .invalidResponse("unexpected call in a UIKit test: \(route)") }

  private func refused<T>(_ route: String = #function) throws(TransportError) -> T { throw Self.refusal(route) }
}

/// The terminal routes: a test gives the close and the list read it needs; a screen's routes refuse.
extension UIKitTransport: TerminalTransporting {
  func openTerminal(_ body: TerminalOpenBody) async throws(TransportError) -> TerminalOpenResponse {
    throw Self.refusal(#function)
  }
  func terminals() async throws(TransportError) -> TerminalList {
    guard let onTerminals else { throw .cancelled }
    return try await onTerminals()
  }
  func terminalHistory(id: String, lines: Int) async throws(TransportError) -> TerminalHistory {
    throw Self.refusal(#function)
  }
  func closeTerminal(id: String) async throws(TransportError) {
    guard let onCloseTerminal else { throw Self.refusal(#function) }
    try await onCloseTerminal(id)
  }
  func checkTerminalInput() async throws(MutationRefusal) {}
  func terminalSocket(id: String, fresh: Bool, direct: Bool, grid: TerminalGrid?) throws(TransportError)
    -> any TerminalSocketing {
    throw Self.refusal(#function)
  }
}

/// Held close requests: each waits until the test releases it by its session id.
actor CloseHold {
  /// Session ids in the order their closes reached the transport.
  private(set) var requested: [String] = []
  private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

  func pause(_ sessionId: String) async {
    requested.append(sessionId)
    await withCheckedContinuation { waiting[sessionId] = $0 }
  }

  func release(_ sessionId: String) {
    waiting.removeValue(forKey: sessionId)?.resume()
  }

  func releaseAll() {
    for continuation in waiting.values { continuation.resume() }
    waiting = [:]
  }
}

/// A held read: each call of `pause()` waits until the test calls `release()`, and a call after the release returns at
/// once. `reached` hears each call once it waits, so a release that follows it always finds the call.
actor ReadHold {
  private let reached: @Sendable () -> Void
  private var released = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init(reached: @escaping @Sendable () -> Void = {}) {
    self.reached = reached
  }

  func pause() async {
    guard !released else { return }
    await withCheckedContinuation { continuation in
      waiting.append(continuation)
      reached()
    }
  }

  func release() {
    released = true
    for continuation in waiting { continuation.resume() }
    waiting = []
  }
}

/// Results of `voiceToken()` in order: the queue first, then `otherwise` for every further call; counts the calls.
final class VoiceTokenScript: Sendable {
  private struct Plan {
    var queue: [Result<VoiceToken, TransportError>] = []
    var otherwise: Result<VoiceToken, TransportError>
    var calls = 0
  }

  private let fallback: Result<VoiceToken, TransportError>
  private let plan: Mutex<Plan>

  /// `otherwise`: the result while no script is set, and after a `script` without its own `otherwise`.
  init(otherwise: Result<VoiceToken, TransportError>) {
    fallback = otherwise
    plan = Mutex(Plan(otherwise: otherwise))
  }

  /// Calls of `voiceToken()` so far.
  var mints: Int { plan.withLock { $0.calls } }

  /// Replaces the queue; `otherwise` (default: the result from `init`) answers once the queue is empty.
  func script(_ queue: [Result<VoiceToken, TransportError>], otherwise: Result<VoiceToken, TransportError>? = nil) {
    plan.withLock {
      $0.queue = queue
      $0.otherwise = otherwise ?? fallback
    }
  }

  func next() throws(TransportError) -> VoiceToken {
    let result = plan.withLock { plan in
      plan.calls += 1
      return plan.queue.isEmpty ? plan.otherwise : plan.queue.removeFirst()
    }
    return try result.get()
  }
}
