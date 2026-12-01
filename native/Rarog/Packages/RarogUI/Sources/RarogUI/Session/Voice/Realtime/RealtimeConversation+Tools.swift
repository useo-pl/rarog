import Foundation

// Model tools of the voice conversation (`RealtimeConversation`): the call of a host tool (`RealtimeToolSpec`), its
// asynchronous result and one `response.create` after all results of a closed response. Owner: voice agent.
// Conversation rules: `RealtimeConversation.swift`. While speech over the answer waits for its verdict, calls wait
// too (`RealtimeConversation+Noise.swift`).
//
// After the results: with `Content.updateBeforeEveryOrder` the host's new content goes right before that
// `response.create` (`noteBeforeOrder`, also used by the held order and the retry). A response whose every call is a
// tool with `RealtimeToolSpec.noResponseAfterResult` sends its results and orders nothing (no note either); one such
// call next to any other tool orders the response as usual, also when the mute dropped that other call
// (`orderingResponses` remembers the response as the model made it), and so does such a call whose output is a
// refusal (`isToolError`).
//
// The prompt pair of the session screen: `showPrompt`, shown or refused (an empty text too), places the show's mark
// (`RealtimeConversation+InputMark.swift`), and so does the call of a tool with `RealtimeToolSpec.marksShow`.
// `sendPrompt` goes only while the field holds the prompt of the last show and `RealtimePromptConsent` lets it. Right
// before the field goes to the send, the send task asks all of it again as of that moment: the same conversation run,
// the prompt of the last show in the field, the whole consent, and a sound over the answer since the call. A send
// that passes counts as an attempt before the field gets it, so a repeat needs a new kept utterance, also while the
// first send is in flight; nothing after the send touches the consent.

extension RealtimeConversation {
  func call(response: String, callId: String, name: String, arguments: String) {
    guard audioRunning, !interrupted.contains(response) else { return }
    answers.calledTool.insert(response)
    callsByResponse[response, default: []].append(callId)
    let tool = content.tools.first { $0.name == name }
    usage.toolCall(tool?.tally)
    if tool?.marksShow == true { markShow() }
    if tool?.noResponseAfterResult != true { orderingResponses.insert(response) }
    // The host reads the arguments now; the effects wait in the action until the call is performed.
    let action = tool.map { $0.action(arguments) }
    // Speech over the answer may be the user stopping it: the call waits for the verdict, registered with its
    // response, so the response's results do not go out without it.
    if hold(.call(response: response, callId: callId, action: action)) { return }
    perform(action, response: response, callId: callId)
  }

  /// The call itself, once no window holds it. `nil`: a tool the host does not have.
  func perform(_ action: RealtimeToolAction?, response: String, callId: String) {
    switch action {
    case let .answer(output)?:
      deliver(output, callId: callId, response: response, token: turnToken)
      return
    case let .work(checking, work)?:
      if checking { asking.insert(callId) } else { sending.insert(callId) }
      run(callId: callId, response: response) { await work() }
    case let .workAtTurn(checking, work)?:
      if checking { asking.insert(callId) } else { sending.insert(callId) }
      var turn = toolTurn(response)
      turn.callId = callId
      run(callId: callId, response: response) { await work(turn) }
    case let .showPrompt(place)?:
      let version = promptVersion + 1
      // A refused show moves the mark too: a yes to the earlier prompt does not carry past a show the user did not
      // see.
      markShow()
      switch place(version) {
      case let .refused(output):
        deliver(output, callId: callId, response: response, token: turnToken)
        return
      case let .shown(output):
        promptVersion = version
        fieldPrompt = version
        consent.shown(response: response)
        deliver(output, callId: callId, response: response, token: turnToken)
      }
    case let .sendPrompt(refusals, send)?:
      guard let version = fieldPrompt else {
        let output = promptVersion == 0 ? refusals.noPrompt : refusals.promptGone
        deliver(output, callId: callId, response: response, token: turnToken)
        return
      }
      let turn = toolTurn(response)
      if let refusal = consent.refusal(for: turn) {
        handlers.diagnostic(.sendRefused(refusal))
        deliver(Self.output(refusal, refusals), callId: callId, response: response, token: turnToken)
        return
      }
      sending.insert(callId)
      let generation = generation
      run(callId: callId, response: response) { [weak self] in
        // The last moment before the hand-off asks everything again, as of now: a conversation gone or ended sends
        // nothing, the field must still hold this prompt, and the whole consent must still let it (a show since the
        // call moved the mark, a send since the call is an attempt).
        guard let self, self.current(generation) else { return refusals.promptGone }
        guard self.fieldPrompt == version else { return refusals.promptGone }
        let now = self.toolTurn(response)
        if let refusal = self.consent.refusal(for: now) {
          self.handlers.diagnostic(.sendRefused(refusal))
          return Self.output(refusal, refusals)
        }
        // A short no over the answer since the yes of the call.
        guard !self.consent.soundAfter(utterances: turn.utterances) else {
          self.handlers.diagnostic(.sendRefused(.sound))
          return refusals.soundAfterWord
        }
        // The attempt counts before the field gets the prompt, so a second call on the same yes sends nothing while
        // this one is in flight. Nothing after the send touches the consent or the field state: the conversation may
        // have ended and started again meanwhile, with versions and counts from zero.
        self.consent.attempted(utterances: now.utterances)
        return await send(version)
      }
    case nil:
      deliver(Self.toolError("Unknown tool."), callId: callId, response: response, token: turnToken)
    }
    updatePhase()
  }

  /// What `send_prompt` hears when the consent sends nothing.
  private static func output(_ refusal: RealtimePromptConsent.Refusal, _ refusals: RealtimePromptRefusals) -> String {
    switch refusal {
    case .noPrompt: refusals.noPrompt
    case .sameResponse, .notConfirmed, .noNewUtterance: refusals.notConfirmed
    case .sound: refusals.soundAfterWord
    }
  }

  /// The moment of a call that `response` makes (``RealtimeToolTurn``).
  func toolTurn(_ response: String) -> RealtimeToolTurn {
    RealtimeToolTurn(
      response: response, utterances: utterances, utteranceAfterMark: inputMark.afterMark, leadUnheard: leadWaits,
      utteranceItem: inputMark.lastUtterance, callsInResponse: max(1, callsByResponse[response]?.count ?? 1))
  }

  /// The work of a call between `run` and the start of its task.
  struct UnstartedWork {
    let callId: String
    let response: String
    let generation: Int
    let token: Int
    let work: @MainActor () async -> String
  }

  /// Wywołanie asynchroniczne: wynik liczy się tylko w tej samej generacji i przed przerwaniem mową. The work is
  /// registered before its task, so a window of speech over the answer that opens before the task starts takes it
  /// over (`RealtimeConversation+Noise.swift`).
  func run(callId: String, response: String, _ work: @escaping @MainActor () async -> String) {
    if hold(.work(response: response, callId: callId, work: work)) { return }
    unstartedWork.append(
      UnstartedWork(callId: callId, response: response, generation: generation, token: turnToken, work: work))
    Task { [weak self] in
      // Koniec rozmowy albo przerwanie mową między wywołaniem a startem zadania: narzędzie nie rusza (wysyłka
      // promptu po końcu rozmowy poszłaby do sesji). Nor when a window took the work over.
      guard let entry = self?.startWork(callId) else { return }
      let output = await entry.work()
      guard let self, self.current(entry.generation) else { return }
      self.deliver(output, callId: callId, response: entry.response, token: entry.token)
    }
  }

  /// The task of a call starts: its work, while it still waits here, from the same generation and with no cut since
  /// the call.
  private func startWork(_ callId: String) -> UnstartedWork? {
    guard let index = unstartedWork.firstIndex(where: { $0.callId == callId }) else { return nil }
    let entry = unstartedWork.remove(at: index)
    return accepts(generation: entry.generation, token: entry.token, response: entry.response) ? entry : nil
  }

  func accepts(generation: Int, token: Int, response: String) -> Bool {
    current(generation) && token == turnToken && !interrupted.contains(response)
  }

  func deliver(_ output: String, callId: String, response: String, token: Int) {
    guard token == turnToken, !interrupted.contains(response) else { return }
    // A refusal needs the model's word, also from a tool that otherwise wants no response after its result.
    if Self.isToolError(output) { orderingResponses.insert(response) }
    asking.remove(callId)
    sending.remove(callId)
    results[callId] = RealtimeSecretMask.apply(output)
    flush(response)
    updatePhase()
  }

  /// The results of every call of a closed response, then one `response.create` unless every call it made wants none;
  /// `true` when it ordered the response (a held order or a waiting retry goes otherwise).
  @discardableResult
  func flush(_ response: String) -> Bool {
    // A closed response gets no more calls; with none left (the mute dropped them all) nothing orders after it.
    if doneResponses.contains(response), callsByResponse[response] == nil { orderingResponses.remove(response) }
    guard doneResponses.contains(response), let calls = callsByResponse[response], !calls.isEmpty,
      calls.allSatisfy({ results[$0] != nil })
    else { return false }
    // The item of a noise is still in the conversation: the results go after its delete
    // (`RealtimeConversation+Noise.swift`).
    if resultsAfterNoise != nil {
      resultsAfterNoise?.insert(response)
      return false
    }
    for callId in calls {
      let id = itemIds.output(callId: callId)
      send(RealtimeClientEvent.functionOutput(callId: callId, id: id, output: results[callId] ?? ""))
      results[callId] = nil
    }
    callsByResponse[response] = nil
    guard orderingResponses.remove(response) != nil else { return false }
    noteBeforeOrder()
    orderResponse()
    return true
  }

  /// The host's new content before an order other than the answer at the turn grace's end (which sends it in any
  /// case): after tool results, the order held for fixes, the retry of a refused order. Only with
  /// `Content.updateBeforeEveryOrder`; without it these orders go as before, with no note.
  func noteBeforeOrder() {
    if content.updateBeforeEveryOrder { syncContent() }
  }

  static func argument(_ arguments: String, _ field: String) -> String? {
    guard let data = arguments.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let value = object[field] as? String
    else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  /// The prompt of the last `show_prompt` left the message field (a send took it, the user cleared or replaced it):
  /// `send_prompt` refuses until the next `show_prompt`.
  func promptLeftField() {
    fieldPrompt = nil
  }

  static func toolError(_ message: String) -> String { RealtimeClientEvent.encode(["error": message]) }
  /// The output is a refusal (``toolError(_:)``) or not an object at all, so not a result.
  static func isToolError(_ output: String) -> Bool {
    guard let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else {
      return true
    }
    return object["error"] != nil
  }
  static func toolResult(_ message: String) -> String { RealtimeClientEvent.encode(["result": message]) }
}
