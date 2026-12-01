import Foundation

// Standby of the voice loop in the conversation across sessions: when the conversation goes on standby, what ends
// it, and the tool `stand_by`. Owner: voice agent. Only with the loop (`VoiceAgentSessionsHost.loop`); without it
// nothing here runs and `stand_by` is not a tool. Standby is a flag of the host and of the conversation's session
// (`VoiceAgentConversationPort.setStandby`), not a phase of the core: the indicator shows it while the conversation
// listens; the conversation's deadline does not move. On standby a delivery of the queue does not
// wait for the quiet (`VoiceAgentSessionsHost+Loop.swift`).
//
// - Entry: ``VoiceAgentSessionsHost/standbyQuiet`` after an answer that played out whole, when the conversation still
//   stands at the thread boundary, the queue is empty, nothing of the loop is in flight, no prompt waits for the
//   user's word, no check is announced or running and no tool would be refused. A moment that misses only because
//   the boundary, the queue or a delivery held it waits for the next arrival at the boundary and counts the quiet
//   again from there; a cut and a tool call drop it. Or the tool `stand_by`, which no response follows. `stand_by`
//   refuses (`VoiceAgentLoopText.standByRefused`) while a prompt waits, and when an earlier call of the same response
//   ran another tool, and the refusal is a tool error, so a response follows it; a tool called after `stand_by` in
//   the same response ends the standby it began (below).
// - Each entry plays the standby cue and trims the context: every item lets go of the sessions other than the
//   discussed one, and their read records go (`VoiceAgentSessionsHost+Context.swift`).
// - Exit: the user heard a model answer (an answer to an utterance or to tool results that played out whole or was
//   cut after its audio began, or a report or a dialog notice heard the same way), a tool other than `stand_by`
//   runs, or a tap on the lit circle (``VoiceAgentSessionsHost/wake()``). A report not heard, the app's own sentence
//   and a cut with nothing heard leave standby on. Each exit fetches the voice keys ahead.
// - False wake: on standby, `stand_by` again is the model's verdict that the utterance before it was not for the
//   agent. Standby stays on with no cue, the utterance's item and the `stand_by` call with its output leave the
//   conversation once OpenAI confirmed the output (the output goes out only with the response's results, so deleting
//   the call first would leave the output without its call), and `client.log` gets `voice-agent: false wake`. A
//   standby that ends before that confirmation (another tool of the same response ran) keeps the utterance. The
//   host cannot see whether that response also spoke.
// - `client.log`: `voice-agent: standby on <quiet|tool>`, `voice-agent: standby off <cause>`,
//   `voice-agent: standby refused` and `voice-agent: false wake`, without sessions.

/// The loop's standby bookkeeping in one conversation.
struct VoiceAgentStandby: Sendable, Equatable {
  /// The utterance item a false wake deleted last, so a second `stand_by` on the same utterance deletes nothing more.
  var lastWake: String?
  /// The item of each tool call OpenAI confirmed, by call id, until its output is confirmed.
  var callItems: [String: String] = [:]
  /// The false wakes whose items go once their `stand_by` output is confirmed: the utterance item by call id.
  var wakes: [String: String] = [:]
  /// The quiet's moment missed only because the conversation was busy: the next arrival at the boundary arms it again.
  var quietOwed = false
}

extension VoiceAgentSessionsHost {
  /// Quiet after an answer that played out whole before the conversation goes on standby by itself.
  static let standbyQuiet: TimeInterval = 15

  /// Why standby ended, for `client.log`.
  enum StandbyExit: String {
    /// The user heard a model answer, or a tool other than `stand_by` ran.
    case answer, tool
    /// A report or a dialog notice the app ordered was heard.
    case report
    /// A tap on the lit circle.
    case tap
  }

  /// The conversation stands by now (the tool or the quiet put it there and nothing ended it yet).
  var standingBy: Bool { loop && loopRun.standby }

  /// The tap on the lit circle: standby ends. `false`: the conversation was not on standby, so the tap means the end.
  @discardableResult
  func wake() -> Bool {
    guard standingBy else { return false }
    leaveStandby(.tap)
    pump()
    return true
  }

  // MARK: - The tool

  /// The loop's tools with standby in mind: a tool other than `stand_by` ends standby when it runs.
  func standbyAware(_ tools: [RealtimeToolSpec]) -> [RealtimeToolSpec] {
    tools.map { tool in
      RealtimeToolSpec(
        name: tool.name, schema: tool.schema, tally: tool.tally,
        action: { [weak self] arguments in
          // The call's moment changes nothing the user would notice; the standby ends when the work runs.
          switch tool.action(arguments) {
          case let .work(checking, work):
            return .work(checking: checking) {
              self?.toolRuns()
              return await work()
            }
          case let .workAtTurn(checking, work):
            return .workAtTurn(checking: checking) { turn in
              self?.toolRuns()
              return await work(turn)
            }
          case let other:
            return other
          }
        },
        marksShow: tool.marksShow, noResponseAfterResult: tool.noResponseAfterResult)
    }
  }

  /// The spec of `stand_by`.
  func standByTool() -> RealtimeToolSpec {
    RealtimeToolSpec(
      name: VoiceAgentLoopText.standByName, schema: VoiceAgentLoopText.standByTool(), tally: nil,
      action: { [weak self] _ in
        .workAtTurn(checking: false) { turn in self?.standBy(at: turn) ?? Refusal.unreachable.output }
      },
      noResponseAfterResult: true)
  }

  /// `stand_by` at the moment of its call.
  func standBy(at turn: RealtimeToolTurn) -> String {
    let accepted = RealtimeConversation.toolResult(VoiceAgentLoopText.standByResult)
    if standingBy {
      falseWake(turn)
      return accepted
    }
    guard !promptWaits, turn.callsInResponse <= 1 else {
      trace("voice-agent: standby refused")
      // A refusal, so the conversation orders the response this tool otherwise goes without.
      return RealtimeConversation.toolError(VoiceAgentLoopText.standByRefused)
    }
    guard enterStandby(.tool) else { return Refusal.unreachable.output }
    return accepted
  }

  /// `stand_by` again on standby: the utterance before it was not for the agent.
  private func falseWake(_ turn: RealtimeToolTurn) {
    guard let item = turn.utteranceItem, item != standby.lastWake else { return }
    standby.lastWake = item
    if let callId = turn.callId { standby.wakes[callId] = item } else { port?.deleteItems([item]) }
    trace("voice-agent: false wake")
  }

  // MARK: - Entry and exit

  enum StandbyEntry: String { case quiet, tool }

  /// Standby on, with its cue and the context trimmed to the discussed session; `false`: the conversation refused it.
  @discardableResult
  func enterStandby(_ cause: StandbyEntry) -> Bool {
    guard loop, !loopRun.standby, let port, port.setStandby(true) else { return false }
    loopRun.standby = true
    cancelStandbyQuiet()
    port.cue(.standby)
    trimContextForStandby()
    trace("voice-agent: standby on \(cause.rawValue)")
    return true
  }

  func leaveStandby(_ cause: StandbyExit) {
    guard standingBy else { return }
    loopRun.standby = false
    // What ends the standby also answers the utterance a false wake was about to delete, so it stays.
    standby.wakes = [:]
    port?.setStandby(false)
    backend.prefetchCompanionKeys(forStart: false)
    trace("voice-agent: standby off \(cause.rawValue)")
  }

  /// A tool other than `stand_by` runs: standby ends, and the quiet counts from the next answer.
  private func toolRuns() {
    cancelStandbyQuiet()
    leaveStandby(.tool)
  }

  /// An answer event as standby reads it; `appOrder`: the app's report or dialog notice was in flight before it.
  func standbyAnswer(_ detail: RealtimeConversation.AnswerDetail, appOrder: Bool) {
    guard loop else { return }
    let heard = detail.event == .playedWhole || detail.audible
    switch detail.kind {
    case .utterance?, .tools?:
      if heard { leaveStandby(.answer) }
    case .app?:
      if heard, appOrder { leaveStandby(.report) }
    case nil:
      break
    }
    if detail.event == .playedWhole {
      armStandbyQuiet()
    } else {
      cancelStandbyQuiet()
    }
  }

  /// The conversation arrived at the thread boundary: a quiet's moment missed while it was busy counts from now.
  func standbyArrival() {
    guard loop, standby.quietOwed, !loopRun.standby else { return }
    armStandbyQuiet()
  }

  /// OpenAI confirmed an item: a call's item is kept for a false wake, and the output of a false wake's `stand_by`
  /// deletes the utterance, the call and the output together.
  func standbyItemAdded(id: String, kind: RealtimeConversation.ItemKind, callId: String?) {
    guard loop, let callId else { return }
    switch kind {
    case .functionCall:
      standby.callItems[callId] = id
    case .functionOutput:
      let call = standby.callItems.removeValue(forKey: callId)
      guard let utterance = standby.wakes.removeValue(forKey: callId) else { return }
      port?.deleteItems([utterance] + (call.map { [$0] } ?? []) + [id])
    case .system:
      break
    }
  }

  // MARK: - The quiet

  private func armStandbyQuiet() {
    cancelStandbyQuiet()
    guard !loopRun.standby else { return }
    standbyTimer = scheduler.schedule(after: Self.standbyQuiet) { [weak self] in
      self?.standbyTimer = nil
      self?.quietEnded()
    }
  }

  func cancelStandbyQuiet() {
    standby.quietOwed = false
    standbyTimer?.cancel()
    standbyTimer = nil
  }

  /// The quiet after an answer is over: standby when nothing waits; a busy conversation owes it to the next arrival.
  private func quietEnded() {
    guard loop, !loopRun.standby, let port, blocked() == nil else { return }
    guard !promptWaits, check == VoiceAgentCheck(), checkRun == nil else { return }
    let busy =
      !port.atThreadBoundary || !board.queue.isEmpty || loopRun.reading != nil || loopRun.report != nil
      || loopRun.dialogOrdered || loopRun.sentence != nil
    guard !busy else {
      standby.quietOwed = true
      return
    }
    enterStandby(.quiet)
  }
}
