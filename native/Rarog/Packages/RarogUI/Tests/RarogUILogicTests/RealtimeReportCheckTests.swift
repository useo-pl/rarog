import Foundation
@testable import RarogUI
import Testing

// The name check of a report the app orders about one session (`RealtimeConversation+ReportCheck.swift`): the held
// response, its release from the first word, the miss with its cancel, delete and second order, the items of both
// orders, the drop for the host (also with a muted microphone), speech during the hold, the thread boundary meanwhile,
// a failed held response, the name matching against the measurement script's own cases, and `client.log`. Fakes:
// `RealtimeHarness` (sockets, audio, clock, Soniox); the rig builds its own conversation from the harness's
// dependencies and content, with handlers that record the boundary, the answer details and the drops, and can act
// inside a drop as a host would; the port case runs on `VoiceAgentFakeDevice`. Owner: voice agent.

@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<1000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}

private typealias Detail = RealtimeConversation.AnswerDetail

/// What the rig's handlers saw: arrivals at the boundary and drops in the order they came, the answer details and
/// the item ids of the drops.
@MainActor
private final class ReportLog {
  var events: [String] = []
  var details: [Detail] = []
  var dropped: [String?] = []
  /// Whether the conversation stood at the thread boundary inside each drop call.
  var boundaryAtDrop: [Bool] = []
  /// Runs inside each drop call, as a host that speaks or orders from there, and what it saw.
  var onDrop: (@MainActor (RealtimeConversation) -> String)?
  var atDrop: [String] = []
  weak var conversation: RealtimeConversation?
}

/// A conversation on the harness's fakes that records the boundary, the answer details and the drops.
@MainActor
private final class ReportRig {
  let h: RealtimeHarness
  let log = ReportLog()
  let conversation: RealtimeConversation

  init(update: (@MainActor () -> String?)? = nil, updateBeforeEveryOrder: Bool = false) {
    let log = log
    h = RealtimeHarness(speech: SpeechFakeKeys())
    var handlers = h.conversation.handlers
    handlers.atBoundary = { log.events.append("boundary") }
    handlers.answerDetail = { log.details.append($0) }
    handlers.reportDropped = {
      log.dropped.append($0)
      log.events.append("dropped")
      log.boundaryAtDrop.append(log.conversation?.atThreadBoundary ?? false)
      if let conversation = log.conversation, let onDrop = log.onDrop { log.atDrop.append(onDrop(conversation)) }
    }
    var content = h.conversation.content
    if let update { content.update = update }
    content.updateBeforeEveryOrder = updateBeforeEveryOrder
    conversation = RealtimeConversation(dependencies: h.conversation.dependencies, content: content, handlers: handlers)
    log.conversation = conversation
  }

  var boundaries: Int { log.events.filter { $0 == "boundary" }.count }

  /// Both keys and the engine → socket → `session.updated` → listening.
  func ready() async {
    conversation.start()
    #expect(await eventually { h.sockets.count == 1 })
    h.speechSocket.open()
    h.socket.open()
    h.socket.reply(#"{"type":"session.updated","session":{}}"#)
    #expect(await eventually { conversation.phase == .listening })
  }

  func order(_ text: String = "Report.", id: String? = "rarogsys1", name: String? = "atlas") -> Bool {
    conversation.orderByApp(text, id: id, reportOn: name)
  }

  func created(_ response: String) { h.socket.reply(RealtimeSample.created(response)) }
  func delta(_ response: String, _ item: String, _ text: String) {
    h.socket.reply(RealtimeSample.textDelta(response, item: item, text))
  }

  /// `conversation.item.added` of an assistant message of the running response.
  func itemAdded(_ item: String) {
    let added: [String: Any] = ["id": item, "type": "message", "role": "assistant"]
    h.socket.reply(SpeechSample.encoded(["type": "conversation.item.added", "item": added]))
  }

  func textDone(_ response: String, _ item: String) {
    h.socket.reply(
      SpeechSample.encoded(["type": "response.output_text.done", "response_id": response, "item_id": item]))
  }

  func done(_ response: String, status: String = "completed") {
    h.socket.reply(RealtimeSample.done(response, status: status))
  }

  /// A whole response: created, one item's text in the given deltas, its text done, the response done.
  func respond(_ response: String, item: String, _ deltas: [String], status: String = "completed") {
    created(response)
    for text in deltas { delta(response, item, text) }
    textDone(response, item)
    done(response, status: status)
  }

  /// `speech_started` of speech that goes on: over an answer that plays, the noise window passes and the cut follows.
  func speechStarts() {
    h.socket.reply(RealtimeSample.speechStarted)
    if conversation.bargeInWindow != nil { h.scheduler.advance(RealtimeBargeIn.window) }
  }

  /// The Soniox streams started so far.
  var streams: [String] { SpeechSample.streams(h.speechSocket) }
  /// Every text sent to Soniox, joined.
  var spoken: String { streams.map { h.speechText($0) }.joined() }
  var ttsStarts: Int { h.diagnostics.filter { $0 == .speechStart }.count }

  /// The frames sent to OpenAI from `index` on, without microphone audio, in short: `system <text>`, `create <tool
  /// choice or any>`, `cancel <response>`, `delete <item>`.
  func trace(from index: Int = 0) -> [String] {
    h.socket.texts[index...].compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
      .compactMap { frame -> String? in
        switch frame["type"] as? String {
        case "conversation.item.create":
          let item = frame["item"] as? [String: Any]
          let text = ((item?["content"] as? [[String: Any]])?.first)?["text"] as? String ?? ""
          return "\(item?["role"] as? String ?? "item") \(text)"
        case "response.create":
          return "create " + ((frame["response"] as? [String: Any])?["tool_choice"] as? String ?? "any")
        case "response.cancel": return "cancel " + (frame["response_id"] as? String ?? "")
        case "conversation.item.delete": return "delete " + (frame["item_id"] as? String ?? "")
        case "input_audio_buffer.append", "session.update": return nil
        case let type: return type
        }
      }
  }

  /// The stream's audio plays out: Soniox ends the stream and the queue drains.
  func playOut(_ stream: String) throws {
    h.speechSocket.reply(SpeechSample.audio(stream, Data(count: 4800)))
    h.speechSocket.reply(SpeechSample.terminated(stream))
    h.audio.playedSamples = h.audio.queuedSamples
    try #require(h.audio.handlers).drained()
  }
}

@MainActor
@Suite("voice conversation: the name check of a report the app orders")
struct RealtimeReportCheckTests {
  @Test("the name within the first 8 words: speech starts only after the check, from the first word")
  func passReleasesFromFirstWord() async throws {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("Report about atlas."))
    r.created("r1")
    r.delta("r1", "m1", "Atlas has finished: ")
    r.delta("r1", "m1", "the tests passed ")
    #expect(r.streams.isEmpty, "held: nothing to Soniox")
    #expect(r.ttsStarts == 0)
    #expect(r.conversation.phase == .thinking)
    #expect(r.log.details.isEmpty)
    r.delta("r1", "m1", "and the build ")
    #expect(r.streams.count == 1, "the eighth word released it")
    #expect(r.spoken == "Atlas has finished: the tests passed and the build ")
    r.delta("r1", "m1", "is green.")
    #expect(r.spoken == "Atlas has finished: the tests passed and the build is green.", "the rest streams")
    r.textDone("r1", "m1")
    r.done("r1")
    let stream = try #require(r.streams.first)
    #expect(r.h.speechEnded(stream))
    try r.playOut(stream)
    #expect(r.log.details.last == Detail(event: .playedWhole, kind: .app, audible: true))
    #expect(r.trace(from: mark) == ["system Report about atlas.", "create none"])
    #expect(r.conversation.atThreadBoundary)
    #expect(r.log.dropped.isEmpty)
  }

  @Test("a response shorter than 8 words without the name: nothing spoken, its item deleted, one second order")
  func shortMissOrdersOnceMore() async throws {
    let r = ReportRig(update: { "<session-update> beta: working" }, updateBeforeEveryOrder: true)
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER"))
    r.respond("r1", item: "m1", ["Done, all ", "good."])
    #expect(r.streams.isEmpty && r.ttsStarts == 0)
    #expect(
      r.trace(from: mark) == ["system <session-update> beta: working", "system ORDER", "create none", "delete m1", "create none"],
      "no new item and no update before the second order")
    #expect(r.h.diagnostics.contains(.reportMissed(words: 3)))
    #expect(r.h.diagnostics.contains(.reportOrderedAgain))
    #expect(r.log.dropped.isEmpty)
    #expect(r.log.details.isEmpty, "no answer event names it")
    #expect(!r.conversation.atThreadBoundary)
  }

  // Catches a miss that deletes only the text items, leaving the refused call and an empty message of the dropped
  // report in the conversation.
  @Test("a missed report's items leave once each: its text item, an empty message and a refused tool call")
  func missDeletesEveryItem() async throws {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER"))
    r.created("r1")
    for item in ["m0", "m1"] {
      let added: [String: Any] = ["id": item, "type": "message", "role": "assistant"]
      r.h.socket.reply(SpeechSample.encoded(["type": "conversation.item.added", "item": added]))
    }
    r.delta("r1", "m1", "Done.")
    r.h.socket.reply(
      SpeechSample.encoded([
        "type": "response.output_item.added", "response_id": "r1",
        "item": ["id": "fc1", "type": "function_call", "call_id": "c1", "name": "read_sessions"],
      ]))
    r.h.socket.reply(RealtimeSample.call("r1", id: "c1", name: "read_sessions"))
    r.textDone("r1", "m1")
    r.done("r1")
    let deleted = r.trace(from: mark).filter { $0.hasPrefix("delete") }.sorted()
    #expect(deleted == ["delete fc1", "delete m0", "delete m1"])
    #expect(r.trace(from: mark).last == "create none", "every delete before the second order")
    #expect(r.h.diagnostics.contains(.toolRefused))
  }

  // Catches a second order whose done deletes the first order's items once more, though they left the conversation
  // at the first done.
  @Test("two missed orders: every item of both responses leaves exactly once")
  func secondMissDeletesItemsOnce() async {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER", id: "rarogsys7"))
    r.created("r1")
    r.itemAdded("m0")
    r.itemAdded("m1")
    r.delta("r1", "m1", "Done.")
    r.textDone("r1", "m1")
    r.done("r1")
    r.created("r2")
    r.itemAdded("m2")
    r.delta("r2", "m2", "Finished, all good.")
    r.textDone("r2", "m2")
    r.done("r2")
    let deleted = r.trace(from: mark).filter { $0.hasPrefix("delete") }.sorted()
    #expect(deleted == ["delete m0", "delete m1", "delete m2"])
    #expect(r.log.dropped == ["rarogsys7"])
  }

  @Test("a first miss, then a second response that fails: every item leaves once, no drop, the boundary comes back")
  func failedSecondDeletesItemsOnce() async {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER"))
    r.created("r1")
    r.itemAdded("m1")
    r.delta("r1", "m1", "Done.")
    r.textDone("r1", "m1")
    r.done("r1")
    r.created("r2")
    r.itemAdded("m2")
    r.delta("r2", "m2", "Finished.")
    r.textDone("r2", "m2")
    r.done("r2", status: "failed")
    let deleted = r.trace(from: mark).filter { $0.hasPrefix("delete") }.sorted()
    #expect(deleted == ["delete m1", "delete m2"])
    #expect(r.streams.isEmpty)
    #expect(r.log.dropped.isEmpty)
    #expect(r.conversation.atThreadBoundary)
  }

  @Test("a running response without the name is cancelled at its eighth word, deleted at its done, ordered again")
  func runningMissCancels() async throws {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER"))
    r.created("r1")
    r.delta("r1", "m1", "Sure, if you want I can tell ")
    #expect(r.trace(from: mark) == ["system ORDER", "create none"])
    r.delta("r1", "m1", "you more about it later.")
    #expect(r.trace(from: mark) == ["system ORDER", "create none", "cancel r1"])
    r.delta("r1", "m1", " More words that never play.")
    r.done("r1", status: "cancelled")
    #expect(r.trace(from: mark) == ["system ORDER", "create none", "cancel r1", "delete m1", "create none"])
    #expect(r.streams.isEmpty && r.ttsStarts == 0)
    // The second order holds and releases the same way.
    r.created("r2")
    r.delta("r2", "m2", "Atlas: tests passed.")
    #expect(r.streams.isEmpty)
    r.textDone("r2", "m2")
    r.done("r2")
    #expect(r.spoken == "Atlas: tests passed.")
    #expect(r.log.dropped.isEmpty)
  }

  @Test("a second miss: nothing spoken, the host hears the drop once with the item id before the boundary, no third order")
  func secondMissDrops() async throws {
    let r = ReportRig()
    await r.ready()
    let mark = r.h.socket.texts.count
    #expect(r.order("ORDER", id: "rarogsys7"))
    r.respond("r1", item: "m1", ["Done."])
    r.respond("r2", item: "m2", ["Finished, ", "all good."])
    #expect(r.trace(from: mark) == ["system ORDER", "create none", "delete m1", "create none", "delete m2"])
    #expect(r.streams.isEmpty && r.ttsStarts == 0)
    #expect(r.log.dropped == ["rarogsys7"])
    #expect(r.log.events == ["boundary", "dropped", "boundary"], "the drop comes before the boundary's arrival")
    #expect(r.log.boundaryAtDrop == [true], "the host may speak or order from inside the drop")
    #expect(r.h.diagnostics.contains(.reportDropped(words: 3)))
    #expect(r.conversation.atThreadBoundary)
    r.respond("r3", item: "m3", ["Late."])
    #expect(r.trace(from: mark).filter { $0.hasPrefix("create") }.count == 2, "no third order")
    #expect(r.log.dropped.count == 1)
  }

  // The drop does not wait for the thread boundary, so the host can remove the order's item at once; a muted
  // microphone keeps the boundary closed, and what the host would say or order goes at the next arrival.
  @Test("muted during the hold, two misses: the drop comes while muted, nothing goes from it, the unmute arrives")
  func dropWhileMuted() async {
    let r = ReportRig()
    r.log.onDrop = { [h = r.h] conversation in
      let frames = h.socket.texts.count
      let said = conversation.sayByApp("Sentence.")
      let ordered = conversation.orderByApp("Late.", id: "rarogsys8")
      return "muted \(conversation.muted), said \(said), ordered \(ordered), \(h.socket.texts.count - frames) frames"
    }
    await r.ready()
    #expect(r.order("ORDER", id: "rarogsys7"))
    r.created("r1")
    r.delta("r1", "m1", "Done ")
    r.conversation.setMuted(true)
    r.delta("r1", "m1", "now.")
    r.textDone("r1", "m1")
    r.done("r1")
    r.respond("r2", item: "m2", ["Finished."])
    #expect(r.log.dropped == ["rarogsys7"])
    #expect(r.log.events == ["boundary", "dropped"], "no arrival while muted")
    #expect(r.log.boundaryAtDrop == [false])
    #expect(r.log.atDrop == ["muted true, said false, ordered false, 0 frames"])
    #expect(r.streams.isEmpty && r.ttsStarts == 0, "nothing to Soniox")
    let mark = r.h.socket.texts.count
    r.conversation.setMuted(false)
    #expect(r.log.events == ["boundary", "dropped", "boundary"], "the unmute arrives once")
    #expect(r.order("Late.", id: "rarogsys8", name: nil))
    #expect(r.trace(from: mark) == ["system Late.", "create none"])
  }

  @Test("the user speaks during the hold, in the gap after the cancel or before the second response: a cut, no more")
  func speechEndsReport() async throws {
    let unheard = Detail(event: .cut, kind: .app, audible: false)

    // During the first hold.
    let hold = ReportRig()
    await hold.ready()
    var mark = hold.h.socket.texts.count
    #expect(hold.order("ORDER"))
    hold.created("r1")
    hold.delta("r1", "m1", "Atlas has ")
    hold.speechStarts()
    #expect(hold.log.details.last == unheard)
    hold.delta("r1", "m1", "finished.")
    hold.done("r1", status: "cancelled")
    #expect(hold.trace(from: mark) == ["system ORDER", "create none", "cancel r1", "delete m1"])
    #expect(hold.streams.isEmpty && hold.log.dropped.isEmpty)

    // In the gap after a running miss's cancel, before its done.
    let gap = ReportRig()
    await gap.ready()
    mark = gap.h.socket.texts.count
    #expect(gap.order("ORDER"))
    gap.created("r1")
    gap.delta("r1", "m1", "Sure, if you want I can tell you more ")
    gap.speechStarts()
    #expect(gap.log.details.last == unheard)
    gap.done("r1", status: "cancelled")
    #expect(gap.trace(from: mark).filter { $0.hasPrefix("create") } == ["create none"], "no second order")
    #expect(gap.trace(from: mark).contains("delete m1"))
    #expect(gap.streams.isEmpty && gap.log.dropped.isEmpty)

    // The second order sent, its response not created yet.
    let second = ReportRig()
    await second.ready()
    mark = second.h.socket.texts.count
    #expect(second.order("ORDER"))
    second.respond("r1", item: "m1", ["Done."])
    second.speechStarts()
    #expect(second.log.details.last == unheard)
    second.respond("r2", item: "m2", ["Finished."])
    #expect(second.trace(from: mark) == ["system ORDER", "create none", "delete m1", "create none", "cancel r2", "delete m2"])
    #expect(second.streams.isEmpty && second.log.dropped.isEmpty)
    #expect(second.log.details.count == 1, "the dead report is not named by a later cut")
  }

  @Test("an order without a name (the dialog order) and the answer to an utterance are not held")
  func noNameNotHeld() async throws {
    let r = ReportRig()
    await r.ready()
    #expect(r.order("Dialog.", name: nil))
    r.created("r1")
    r.delta("r1", "m1", "Done.")
    #expect(r.streams.count == 1, "spoken at once")
    r.textDone("r1", "m1")
    r.done("r1")
    try r.playOut(try #require(r.streams.last))
    r.h.utterance()
    r.created("r2")
    r.delta("r2", "m2", "Fine.")
    #expect(r.streams.count == 2, "spoken at once")
    #expect(r.trace().filter { $0.hasPrefix("delete") || $0.hasPrefix("cancel") }.isEmpty)
    #expect(r.trace().filter { $0.hasPrefix("create") } == ["create none", "create any"])
  }

  @Test("from the order until the second order the conversation is off the boundary; no order or sentence between")
  func offBoundaryBetweenOrders() async throws {
    for running in [false, true] {
      let r = ReportRig()
      await r.ready()
      #expect(r.boundaries == 1)
      #expect(r.order("ORDER"))
      r.created("r1")
      r.delta("r1", "m1", running ? "Sure, if you want I can tell you more " : "Done.")
      r.textDone("r1", "m1")
      #expect(!r.conversation.atThreadBoundary)
      #expect(!r.order("OTHER", name: nil), "running \(running): another order")
      #expect(!r.conversation.sayByApp("Sentence."), "running \(running): an app sentence")
      r.done("r1", status: running ? "cancelled" : "completed")
      // Whatever went to speech plays out: only the second order may keep the boundary closed now.
      for stream in r.streams { try r.playOut(stream) }
      #expect(!r.conversation.atThreadBoundary, "running \(running): the second order went with the done")
      #expect(r.boundaries == 1, "running \(running): no arrival between the orders")
      #expect(!r.trace().contains("system OTHER"))
    }
  }

  @Test("a held response that fails or ends incomplete orders nothing more; a named one still speaks")
  func failedHeldOrdersNothing() async throws {
    for status in ["failed", "incomplete"] {
      let r = ReportRig()
      await r.ready()
      let mark = r.h.socket.texts.count
      #expect(r.order("ORDER"))
      r.respond("r1", item: "m1", ["Done."], status: status)
      #expect(r.trace(from: mark) == ["system ORDER", "create none", "delete m1"], "\(status): deleted unheard")
      #expect(r.streams.isEmpty, "\(status)")
      #expect(r.log.dropped.isEmpty, "\(status)")
      #expect(!r.h.diagnostics.contains(.reportMissed(words: 1)), "\(status): no miss")
      #expect(r.conversation.atThreadBoundary, "\(status)")

      let named = ReportRig()
      await named.ready()
      #expect(named.order("ORDER"))
      named.respond("r1", item: "m1", ["Atlas stopped."], status: status)
      #expect(named.spoken == "Atlas stopped.", "\(status)")
      #expect(named.trace().filter { $0.hasPrefix("create") } == ["create none"], "\(status)")
    }
  }

  @Test("the name matching agrees with the measurement script on its own cases")
  func matchingAgreesWithScript() {
    let miss = "Jasne, jeśli chcesz, mogę powiedzieć więcej o tej sesji."
    // Expected verdicts come from `reportCheck` and `namesWithin` of the script on the same input.
    let cases: [(text: String, name: String, done: Bool, check: RealtimeReportCheck.Verdict, within: Bool)] = [
      ("Jasne, jeśli chcesz, mogę powiedzieć więcej o te", "atlas", false, .hold, false),
      (String(miss.dropLast(7)) + " ", "atlas", false, .miss, false),
      ("Atlas", "atlas", false, .hold, true),
      ("Gotowe.", "atlas", true, .miss, false),
      ("Atlas: testy przeszły, gotowe.", "atlas", true, .pass, true),
      ("Raport: jeden dwa trzy cztery pięć sześć Fixture ", "Fixture session 3", false, .hold, false),
      ("Raport: jeden dwa trzy cztery pięć sześć Fixture session ", "Fixture session 3", false, .hold, false),
      ("Raport: jeden dwa trzy cztery pięć sześć Fixture session 3", "Fixture session 3", false, .hold, true),
      ("Raport: jeden dwa trzy cztery pięć sześć Fixture session 3 ", "Fixture session 3", false, .pass, true),
      ("Raport: jeden dwa trzy cztery pięć sześć fixture-SESSION, 3 skończyła.", "Fixture session 3", true, .pass, true),
      ("Raport: jeden dwa trzy cztery pięć sześć siedem Fixture session 3.", "Fixture session 3", true, .miss, false),
      ("Fixture session skończyła.", "Fixture session 3", true, .miss, false),
      ("Łódź: agent skończył.", "lodz", true, .pass, true),
      ("Lodz: agent skończył.", "Łódź", true, .pass, true),
      ("Atlasowy raport: testy przeszły, wszystko gotowe, nic więcej nie trzeba.", "atlas", true, .miss, false),
      ("Atlasowy raport: testy przeszły, wszystko gotowe, nic więcej ", "atlas", false, .miss, false),
      ("Atlas skończył pracę.", "atlas-2", true, .miss, false),
      ("Raport\u{00A0}jeden dwa trzy cztery pięć sześć siedem\u{00A0}osiem", "atlas", false, .miss, false),
      ("Raport jeden dwa trzy cztery pięć sześć siedem\tosiem", "atlas", false, .miss, false),
      ("ATLAS — gotowe", "Atlas", true, .pass, true),
      ("jeden dwa trzy cztery pięć sześć siedem atlas", "atlas", false, .hold, true),
      ("jeden dwa trzy cztery pięć sześć siedem atlas ", "atlas", false, .pass, true),
      ("jeden dwa trzy cztery pięć sześć siedem atlas", "atlas", true, .pass, true),
      ("Gotowe.", "", true, .miss, false),
      ("Ｆｕｌｌ ｗｉｄｔｈ atlas", "full width", true, .pass, true),
    ]
    for c in cases {
      #expect(RealtimeReportCheck.check(c.text, name: c.name, done: c.done) == c.check, "\(c.text) / \(c.name)")
      #expect(RealtimeReportCheck.names(c.text, c.name) == c.within, "\(c.text) / \(c.name)")
    }
  }

  @Test("the report's log lines carry counts only: no word of the report, the name or the order")
  func logLinesWithoutText() async {
    let r = ReportRig()
    await r.ready()
    #expect(r.order("Zebracorn order text", name: "quokkaname"))
    r.respond("r1", item: "m1", ["Platypus ", "marmalade ", "xylophone."])
    r.respond("r2", item: "m2", ["Narwhal ", "kumquat."])
    #expect(r.log.dropped == ["rarogsys1"])
    let report = r.h.diagnostics.filter {
      switch $0 {
      case .reportMissed, .reportOrderedAgain, .reportDropped: true
      default: false
      }
    }
    #expect(report == [.reportMissed(words: 3), .reportOrderedAgain, .reportDropped(words: 2)])
    let lines = r.h.diagnostics.map(\.traceLine).joined(separator: "\n").lowercased()
    for word in ["zebracorn", "quokkaname", "platypus", "marmalade", "xylophone", "narwhal", "kumquat"] {
      #expect(!lines.contains(word), "\(word) in client.log")
    }
  }
}

/// A host that records the drops it hears through the session.
@MainActor
private final class DropHost: VoiceAgentHost {
  private(set) var dropped: [String?] = []

  func content() -> RealtimeConversation.Content {
    RealtimeConversation.Content(budget: 1000, instructions: { _ in "Probe." }, update: { nil }, tools: [])
  }

  func startRefusal() -> VoiceAgentWatch.Reason? { nil }
  func endReason() -> VoiceAgentWatch.Reason? { nil }
  func reportDropped(itemId: String?) { dropped.append(itemId) }
}

extension RealtimeReportCheckTests {
  // Catches a session that drops the name on the way to the conversation, or the drop on the way to the host.
  @Test("through the port: the name reaches the conversation, and the drop reaches the host with the item id")
  func portPassesNameAndDrop() async {
    let device = VoiceAgentFakeDevice()
    let host = DropHost()
    let session = VoiceAgentSession(host: host, backend: FakeVoiceAgentBackend(), dependencies: { device.dependencies($0) })
    session.start()
    await device.ready(session)
    let port: any VoiceAgentConversationPort = session
    #expect(port.orderByApp("Report.", id: "rarogsys3", reportOn: "atlas"))
    for (response, item) in [("r1", "m1"), ("r2", "m2")] {
      device.socket.reply(RealtimeSample.created(response))
      device.socket.reply(RealtimeSample.textDelta(response, item: item, "Done."))
      device.socket.reply(RealtimeSample.done(response))
    }
    #expect(host.dropped == ["rarogsys3"])
    #expect(device.speechSocket.texts.allSatisfy { !$0.contains("Done.") }, "nothing went to Soniox")
  }
}
