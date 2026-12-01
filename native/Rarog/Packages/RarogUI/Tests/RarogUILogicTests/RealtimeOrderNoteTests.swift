import Foundation
@testable import RarogUI
import Testing

// The host's new content before the responses the conversation orders, and the tool results that order no response
// (`RealtimeConversation+Tools.swift`, `+TurnGrace.swift`, `+SpeechBargeIn.swift`). With
// `Content.updateBeforeEveryOrder` the note goes right before every `response.create`: after an utterance, after tool
// results, after results released behind noise, after the order held for the fixes of a cut answer, and before the
// retry of a refused order. Without it the note goes only at the end of the turn grace. A response that called only
// tools with `RealtimeToolSpec.noResponseAfterResult` sends their results and orders nothing. Fakes:
// `RealtimeHarness`; the rig builds its own conversation from the harness's dependencies, with its own `update` and
// tools, so it drives the VAD itself (the harness's `utterance()` reads the harness's conversation). Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

/// OpenAI refuses a `response.create` while a response is still active.
private let activeResponseError =
  #"{"type":"error","error":{"type":"invalid_request_error","code":"conversation_already_has_active_response","#
  + #""message":"Conversation already has an active response"}}"#

/// The prefix of every note the rig's host gives.
private let notePrefix = "<session-update>"

/// How many notes the rig's host gave.
@MainActor
private final class NoteLog {
  var notes = 0
}

/// A conversation on the harness's fakes whose host always has new content, with a plain tool (`probe_tool`) and a
/// tool whose result wants no response (`quiet_tool`).
@MainActor
private final class NoteRig {
  let h: RealtimeHarness
  let log = NoteLog()
  let conversation: RealtimeConversation

  init(updateBeforeEveryOrder: Bool) {
    let probe = RealtimeToolSpec(
      name: "probe_tool", schema: ["type": "function", "name": "probe_tool"], tally: nil,
      action: { _ in .answer(#"{"result":"probe"}"#) })
    var quiet = RealtimeToolSpec(
      name: "quiet_tool", schema: ["type": "function", "name": "quiet_tool"], tally: nil,
      action: { _ in .answer(#"{"result":"quiet"}"#) })
    quiet.noResponseAfterResult = true
    var refusing = RealtimeToolSpec(
      name: "refusing_tool", schema: ["type": "function", "name": "refusing_tool"], tally: nil,
      action: { _ in .answer(RealtimeConversation.toolError("Not now.")) })
    refusing.noResponseAfterResult = true
    h = RealtimeHarness(speech: SpeechFakeKeys(), tools: [probe, quiet, refusing])
    let log = log
    var content = h.conversation.content
    content.update = {
      log.notes += 1
      return "\(notePrefix) note \(log.notes)"
    }
    content.updateBeforeEveryOrder = updateBeforeEveryOrder
    conversation = RealtimeConversation(
      dependencies: h.conversation.dependencies, content: content, handlers: h.conversation.handlers)
  }

  /// Both keys and the engine → socket → `session.updated` → listening, as `RealtimeHarness.ready`.
  func ready() async {
    conversation.start()
    #expect(await eventually { h.sockets.count == 1 })
    h.speechSocket.open()
    h.socket.open()
    h.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { conversation.phase == .listening })
  }

  /// `speech_started` of speech that goes on: over an answer that plays, the noise window passes and the cut follows.
  func speechStarts() {
    h.socket.reply(RealtimeSample.speechStarted)
    if conversation.bargeInWindow != nil { h.scheduler.advance(RealtimeBargeIn.window) }
  }

  /// A kept utterance, closed and committed; the turn grace passes, so its answer is ordered unless something holds it.
  func utterance(_ item: String = "in1") {
    speechStarts()
    h.socket.reply(RealtimeSample.speechStopped)
    h.socket.reply(RealtimeSample.committed(item))
    h.scheduler.advance(RealtimeTurnGrace.seconds)
  }

  /// Response `id` calls these tools (call ids `c1`, `c2`, …) and ends.
  func calls(_ id: String, _ names: [String]) {
    h.socket.reply(RealtimeSample.created(id))
    for (index, name) in names.enumerated() {
      h.socket.reply(RealtimeSample.call(id, id: "c\(index + 1)", name: name))
    }
    h.socket.reply(RealtimeSample.done(id))
  }

  /// The frames sent from `index` on that this file is about: `note`, `output <call id>`, `delete <item id>` and
  /// `order` (`response.create`).
  func steps(from index: Int) -> [String] {
    h.socket.texts[index...].compactMap { text -> String? in
      guard let frame = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
      switch frame["type"] as? String {
      case "response.create":
        return "order"
      case "conversation.item.delete":
        return "delete \(frame["item_id"] as? String ?? "")"
      case "conversation.item.create":
        let item = frame["item"] as? [String: Any] ?? [:]
        if let callId = item["call_id"] as? String { return "output \(callId)" }
        let text = ((item["content"] as? [[String: Any]])?.first)?["text"] as? String ?? ""
        return item["role"] as? String == "system" && text.hasPrefix(notePrefix) ? "note" : nil
      default:
        return nil
      }
    }
  }

  var mark: Int { h.socket.texts.count }
  var orders: Int { h.socket.sent("response.create").count }
}

@MainActor
@Suite("voice conversation: the host's note before every order, and no response after a quiet tool")
struct RealtimeOrderNoteTests {
  @Test("the answer to an utterance gets the note with and without updateBeforeEveryOrder", arguments: [false, true])
  func noteAfterSpeech(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    let mark = r.mark
    r.utterance()
    #expect(r.steps(from: mark) == ["note", "order"])
  }

  @Test("tool results: output, then the note only with updateBeforeEveryOrder, then the order", arguments: [false, true])
  func noteAfterTools(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    let mark = r.mark
    r.calls("r1", ["probe_tool"])
    #expect(r.steps(from: mark) == (every ? ["output c1", "note", "order"] : ["output c1", "order"]))
  }

  @Test("results released after the noise item's delete: the note only with updateBeforeEveryOrder, before the order",
    arguments: [false, true])
  func noteAfterNoiseRelease(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    #expect(r.conversation.phase == .speaking)
    let mark = r.mark
    // A sound over the answer holds the call; it ends as noise, so the result waits for the noise item's delete.
    r.h.socket.reply(RealtimeSample.speechStarted)
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "probe_tool"))
    r.h.socket.reply(RealtimeSample.done("r1"))
    r.h.scheduler.advance(0.2)
    r.h.socket.reply(RealtimeSample.speechStopped)
    #expect(r.steps(from: mark).isEmpty)
    r.h.socket.reply(RealtimeSample.committed("in2"))
    let expected = every ? ["delete in2", "output c1", "note", "order"] : ["delete in2", "output c1", "order"]
    #expect(r.steps(from: mark) == expected)
  }

  @Test("the order held for the fixes of a cut answer: the note again before it only with updateBeforeEveryOrder",
    arguments: [false, true])
  func noteBeforeHeldOrder(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 4800))
    // Speech over the playing answer outlasts the noise window: the cut, r1 still open, so the next order waits.
    r.speechStarts()
    r.h.socket.reply(RealtimeSample.speechStopped)
    r.h.socket.reply(RealtimeSample.committed("in2"))
    r.h.scheduler.advance(RealtimeTurnGrace.seconds * 4)
    #expect(r.orders == 1, "held for the fixes")
    let mark = r.mark
    r.h.socket.reply(RealtimeSample.done("r1", status: "cancelled"))
    #expect(r.steps(from: mark).filter { $0 == "note" || $0 == "order" } == (every ? ["note", "order"] : ["order"]))
    #expect(r.orders == 2)
  }

  @Test("the retry of a refused order: the note before it only with updateBeforeEveryOrder", arguments: [false, true])
  func noteBeforeRetry(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    r.h.socket.reply(activeResponseError)
    let mark = r.mark
    r.h.socket.reply(RealtimeSample.done("r0", status: "cancelled"))
    #expect(r.steps(from: mark) == (every ? ["note", "order"] : ["order"]))
  }

  @Test("a response that called only quiet tools: their results go out, no note and no order follow",
    arguments: [false, true])
  func quietToolOrdersNothing(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    let mark = r.mark
    r.calls("r1", ["quiet_tool"])
    #expect(r.steps(from: mark) == ["output c1"])
    #expect(r.orders == 1)
    #expect(r.conversation.phase == .listening)
    #expect(r.conversation.atThreadBoundary)

    let second = r.mark
    r.utterance("in2")
    r.calls("r2", ["quiet_tool", "quiet_tool"])
    #expect(r.steps(from: second) == ["note", "order", "output c1", "output c2"], "two quiet calls order nothing too")
  }

  // Catches a refusal the model never gets to act on: the user would hear nothing after asking.
  @Test("a quiet tool that refuses: its result goes out and the response is ordered", arguments: [false, true])
  func refusingQuietToolOrders(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    let mark = r.mark
    r.calls("r1", ["refusing_tool"])
    #expect(r.steps(from: mark) == (every ? ["output c1", "note", "order"] : ["output c1", "order"]))
  }

  @Test("a quiet tool next to another tool in one response: the response is ordered as usual", arguments: [false, true])
  func quietToolBesideAnother(every: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: every)
    await r.ready()
    r.utterance()
    let mark = r.mark
    r.calls("r1", ["quiet_tool", "probe_tool"])
    let expected = every ? ["output c1", "output c2", "note", "order"] : ["output c1", "output c2", "order"]
    #expect(r.steps(from: mark) == expected)
  }

  @Test("a quiet tool next to a call the mute drops from the noise window: the response is still ordered")
  func quietToolBesideDroppedCall() async {
    let r = NoteRig(updateBeforeEveryOrder: false)
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    let mark = r.mark
    // The quiet call goes before any sound, so its result is ready; the sound then holds the plain call.
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "quiet_tool"))
    r.h.socket.reply(RealtimeSample.speechStarted)
    #expect(r.conversation.bargeInWindow != nil)
    r.h.socket.reply(RealtimeSample.call("r1", id: "c2", name: "probe_tool"))
    r.h.socket.reply(RealtimeSample.done("r1"))
    #expect(r.steps(from: mark).isEmpty)
    // The mute drops the held call; the response held a plain call, so its remaining result orders the response.
    r.conversation.setMuted(true)
    #expect(r.steps(from: mark) == ["output c1", "order"])
  }

  @Test("the mute drops every call of a response, before or after its done: nothing is ordered, nothing is kept",
    arguments: [false, true])
  func droppedCallsLeaveNothing(doneFirst: Bool) async {
    let r = NoteRig(updateBeforeEveryOrder: false)
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.say("r1", item: "m1", pcm: Data(count: 96_000))
    let mark = r.mark
    r.h.socket.reply(RealtimeSample.speechStarted)
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "probe_tool"))
    if doneFirst { r.h.socket.reply(RealtimeSample.done("r1")) }
    r.conversation.setMuted(true)
    if !doneFirst { r.h.socket.reply(RealtimeSample.done("r1")) }
    #expect(r.steps(from: mark).isEmpty)
    #expect(r.conversation.callsByResponse.isEmpty && r.conversation.orderingResponses.isEmpty)
  }

  @Test("quiet results that order nothing still let a waiting retry go at the response's done")
  func quietToolKeepsTheRetry() async {
    let r = NoteRig(updateBeforeEveryOrder: false)
    await r.ready()
    r.utterance()
    r.h.socket.reply(RealtimeSample.created("r1"))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "quiet_tool"))
    // An order refused while r1 is still active waits for r1's done.
    r.h.socket.reply(activeResponseError)
    let mark = r.mark
    r.h.socket.reply(RealtimeSample.done("r1"))
    #expect(r.steps(from: mark) == ["output c1", "order"])
  }
}
