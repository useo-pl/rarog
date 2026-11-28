import Foundation
import RarogCore
@testable import RarogUI
import Testing

// The prompt block of the voice conversation at an Inbox card without a view (`InboxPromptBlock`): every transition of
// the block's state, the block's own answers to the model's `send_prompt` and their order before the owner's consent,
// the outcomes of a send as the field's recovery plans them (`SendRecovery`), and what the end of the conversation
// hands back. Mutating calls stand outside `#expect`, whose expansion may take its operands as values. Owner: voice
// agent.

private typealias Block = InboxPromptBlock

private let firstSend = UUID()
private let secondSend = UUID()
private let agentText = "Run the tests"
private let personText = "Run all the tests"
private let tooLong = String(repeating: "a", count: 1001)

/// `show_prompt` of `text` at the card's turn `turn`, over `block`.
private func show(_ text: String = agentText, turn: String = "t1", over block: inout Block?) -> Block.ShowRefusal? {
  Block.show(text, turnId: turn, on: &block)
}

/// `show_prompt` with no block before: version 1, ready.
private func shown(_ text: String = agentText, turn: String = "t1") throws -> Block {
  var block: Block?
  let refusal = show(text, turn: turn, over: &block)
  #expect(refusal == nil)
  return try #require(block)
}

/// A block of version 1 in `phase`: editing holds the person's text, sending carries the agent's text.
private func prepared(in phase: Block.Phase) throws -> Block {
  var block = try shown()
  switch phase {
  case .ready:
    break
  case .editing:
    block.edit()
    block.editText(personText)
  case .sending:
    let sent = block.send(id: firstSend)
    _ = try #require(sent)
  }
  return block
}

/// A ready block of version 1 whose voice send came back: the text stands again, and the version was attempted.
private func cameBack() throws -> Block {
  var current = try prepared(in: .ready)
  let first = try voice(&current).get()
  var block: Block? = current
  let outcome = Block.settle(&block, send: first, .restoreToField(discard: nil), reason: "Busy")
  #expect(outcome == .restored)
  return try #require(block)
}

/// `block` after a `show_prompt` too long over it: the version stands, withdrawn from a voice send.
private func withdrawn(_ block: Block) throws -> Block {
  var current: Block? = block
  let refusal = show(tooLong, turn: "t2", over: &current)
  #expect(refusal == .tooLong)
  return try #require(current)
}

/// `send_prompt` with the owner's consent refusal `consent` (`nil`: the person's yes counts), logged in, unless a test
/// changes one of them.
private func voice(
  _ block: inout Block, id: UUID = firstSend, consent: RealtimePromptConsent.Refusal? = nil, loggedIn: Bool = true
) -> Result<Block.Send, Block.VoiceSendRefusal> {
  block.sendByVoice(id: id, consent: consent, loggedIn: loggedIn)
}

/// The refusal of a voice send, or `nil` when it went to `sending`.
private func refusal(_ result: Result<Block.Send, Block.VoiceSendRefusal>) -> Block.VoiceSendRefusal? {
  if case let .failure(refusal) = result { return refusal }
  return nil
}

/// The send in flight of `block`.
private func inFlight(_ block: Block?) throws -> Block.Send {
  try #require(block?.inFlight)
}

/// A state of the block or the login that answers `send_prompt` before the consent, met together with a consent
/// refusal.
enum InboxVoiceRefusalOrder: Sendable, CaseIterable {
  case loggedOut, editing, sending, withdrawn, attempted, withdrawnAndAttempted
}

@Suite("voice conversation at an Inbox card: the prompt block")
struct InboxPromptBlockTests {
  // MARK: show_prompt

  @Test("no block → show_prompt → ready version 1 with the turn of the show")
  func showWithoutBlock() throws {
    let block = try shown(turn: "t1")
    #expect(block.phase == .ready)
    #expect(block.version == 1)
    #expect(block.text == agentText)
    #expect(block.edited == nil)
    #expect(block.turnId == "t1")
    #expect(block.reason == nil)
    #expect(block.inFlight == nil)
  }

  @Test(
    "show_prompt takes at most 1000 characters; a longer prompt is refused and no block stands",
    arguments: [
      (String(repeating: "a", count: 1000), true),
      (String(repeating: "ż", count: 1000), true),
      (String(repeating: "a", count: 1001), false),
      (String(repeating: "🐛", count: 1001), false),
    ])
  func showLimit(text: String, accepted: Bool) {
    var block: Block?
    let refusal = show(text, over: &block)
    #expect(refusal == (accepted ? nil : .tooLong))
    #expect((block != nil) == accepted)
  }

  @Test("over 1000 characters over a ready block → refused; block and button stay, voice needs a new show")
  func showLimitOverBlock() throws {
    let before = try prepared(in: .ready)
    var current = try withdrawn(before)
    #expect(current.phase == .ready)
    #expect(current.version == 1)
    #expect(current.text == agentText)
    #expect(current.turnId == "t1")
    var voiced = current
    let result = voice(&voiced)
    #expect(refusal(result) == .withdrawn)
    #expect(voiced == current)
    var replaced: Block? = current
    let shownAgain = show("Run the linter", turn: "t3", over: &replaced)
    #expect(shownAgain == nil)
    var next = try #require(replaced)
    let again = voice(&next)
    #expect(try again.get() == Block.Send(id: firstSend, version: 2, text: "Run the linter", turnId: "t3"))
    let sent = current.send(id: firstSend)
    #expect(sent == Block.Send(id: firstSend, version: 1, text: agentText, turnId: "t1"))
  }

  @Test("ready → show_prompt → the next version, ready, with the new text and the new turn")
  func showReplaces() throws {
    var block: Block? = try prepared(in: .ready)
    let refusal = show("Run the linter", turn: "t2", over: &block)
    #expect(refusal == nil)
    let current = try #require(block)
    #expect(current.phase == .ready)
    #expect(current.version == 2)
    #expect(current.text == "Run the linter")
    #expect(current.turnId == "t2")
    #expect(current.edited == nil)
  }

  @Test("a new version drops the reason of a send that came back and gets its own voice send")
  func showResetsSendState() throws {
    var block: Block? = try cameBack()
    let refusal = show("Run the linter", turn: "t2", over: &block)
    #expect(refusal == nil)
    var current = try #require(block)
    #expect(current.reason == nil)
    let result = voice(&current, id: secondSend)
    #expect(try result.get() == Block.Send(id: secondSend, version: 2, text: "Run the linter", turnId: "t2"))
  }

  @Test(
    "editing or sending → show_prompt → refused with the reason, the block stays as it was",
    arguments: [(Block.Phase.editing, Block.ShowRefusal.editing), (.sending, .sending)])
  func showRefused(phase: InboxPromptBlock.Phase, expected: InboxPromptBlock.ShowRefusal) throws {
    var block: Block? = try prepared(in: phase)
    let before = block
    let refusal = show("Run the linter", turn: "t2", over: &block)
    #expect(refusal == expected)
    #expect(block == before)
  }

  // MARK: Edit and Cancel

  @Test("ready → Edit → editing the agent's text")
  func editWhenReady() throws {
    var block = try prepared(in: .ready)
    block.edit()
    #expect(block.phase == .editing)
    #expect(block.edited == agentText)
  }

  @Test("editing → Cancel → ready with the agent's text, the person's text gone")
  func cancelEdit() throws {
    var block = try prepared(in: .ready)
    block.edit()
    block.editText(personText)
    #expect(block.edited == personText)
    block.cancelEdit()
    #expect(block.phase == .ready)
    #expect(block.edited == nil)
    #expect(block.text == agentText)
  }

  @Test("Edit, a typed text and Cancel outside the phases that take them change nothing")
  func actionsOutsideTheirPhases() throws {
    var ready = try prepared(in: .ready)
    let readyBefore = ready
    ready.cancelEdit()
    ready.editText(personText)
    #expect(ready == readyBefore)

    var sending = try prepared(in: .sending)
    let sendingBefore = sending
    sending.edit()
    sending.editText(personText)
    sending.cancelEdit()
    #expect(sending == sendingBefore)
  }

  // MARK: The Send button

  @Test("ready → Send → sending the agent's text with the turn of the show")
  func buttonSendWhenReady() throws {
    var block = try prepared(in: .ready)
    let sent = block.send(id: firstSend)
    let started = try #require(sent)
    #expect(started == Block.Send(id: firstSend, version: 1, text: agentText, turnId: "t1"))
    #expect(block.phase == .sending)
    #expect(block.inFlight == started)
  }

  @Test("editing → Send → sending the person's text with the turn kept from the show")
  func buttonSendEdited() throws {
    var block: Block? = try shown(turn: "t1")
    let refusal = show(turn: "t2", over: &block)
    #expect(refusal == nil)
    var current = try #require(block)
    current.edit()
    current.editText(personText)
    let sent = current.send(id: firstSend)
    let started = try #require(sent)
    #expect(started == Block.Send(id: firstSend, version: 2, text: personText, turnId: "t2"))
    #expect(current.phase == .sending)
  }

  @Test("sending → Send or send_prompt → refused, nothing goes out a second time")
  func noSecondSend() throws {
    var block = try prepared(in: .sending)
    let before = block
    let again = block.send(id: secondSend)
    let result = voice(&block, id: secondSend)
    #expect(again == nil)
    #expect(refusal(result) == .sending)
    #expect(block == before)
  }

  // MARK: send_prompt

  @Test("ready → send_prompt with the person's yes → sending the agent's text with the turn of the show")
  func voiceSend() throws {
    var block = try prepared(in: .ready)
    let result = voice(&block)
    #expect(try result.get() == Block.Send(id: firstSend, version: 1, text: agentText, turnId: "t1"))
    #expect(block.phase == .sending)
  }

  /// Catches a consent refusal logged or answered under another code than the consent's own.
  @Test(
    "ready → send_prompt with a consent refusal → refused with the consent's code, the block stays as it was",
    arguments: [RealtimePromptConsent.Refusal.noPrompt, .sameResponse, .notConfirmed, .noNewUtterance, .sound])
  func voiceRefusedByConsent(consent: RealtimePromptConsent.Refusal) throws {
    var block = try prepared(in: .ready)
    let before = block
    let result = voice(&block, consent: consent)
    #expect(refusal(result)?.rawValue == consent.rawValue)
    #expect(block == before)
  }

  /// Catches a consent refusal that hides the block's own state: the model would ask the person again for a prompt
  /// that is being edited, is in flight, was withdrawn or already went once.
  @Test(
    "the login and the block's own state answer send_prompt before the consent; withdrawn before attempted",
    arguments: InboxVoiceRefusalOrder.allCases)
  func voiceRefusalOrder(order: InboxVoiceRefusalOrder) throws {
    var block: Block
    var loggedIn = true
    let consent: RealtimePromptConsent.Refusal
    let expected: Block.VoiceSendRefusal
    switch order {
    case .loggedOut:
      block = try prepared(in: .editing)
      loggedIn = false
      consent = .sound
      expected = .loggedOut
    case .editing:
      block = try prepared(in: .editing)
      consent = .sameResponse
      expected = .editing
    case .sending:
      block = try prepared(in: .sending)
      consent = .noNewUtterance
      expected = .sending
    case .withdrawn:
      block = try withdrawn(prepared(in: .ready))
      consent = .notConfirmed
      expected = .withdrawn
    case .attempted:
      block = try cameBack()
      consent = .noNewUtterance
      expected = .attempted
    case .withdrawnAndAttempted:
      block = try withdrawn(cameBack())
      consent = .notConfirmed
      expected = .withdrawn
    }
    let before = block
    let result = voice(&block, consent: consent, loggedIn: loggedIn)
    #expect(refusal(result) == expected)
    #expect(block == before)
  }

  @Test("a voice send that came back is not repeated by voice for the same version; the button still sends it")
  func voiceOnceAVersion() throws {
    var current = try cameBack()
    #expect(current.phase == .ready)
    let result = voice(&current, id: secondSend)
    #expect(refusal(result) == .attempted)
    let sent = current.send(id: secondSend)
    #expect(sent?.text == agentText)
  }

  @Test("a button send that came back counts as this version's attempt for send_prompt")
  func voiceAfterButtonAttempt() throws {
    var current = try prepared(in: .ready)
    let sent = current.send(id: firstSend)
    let first = try #require(sent)
    var block: Block? = current
    let outcome = Block.settle(&block, send: first, .restoreToField(discard: nil), reason: nil)
    #expect(outcome == .restored)
    current = try #require(block)
    let result = voice(&current, id: secondSend)
    #expect(refusal(result) == .attempted)
  }

  // MARK: The outcome of a send

  @Test("accepted or queued by the server → the block goes and the bar says it was sent")
  func sendDelivered() throws {
    var block: Block? = try prepared(in: .sending)
    let send = try inFlight(block)
    let outcome = Block.settle(&block, send: send, .none, reason: nil)
    #expect(outcome == .sent)
    #expect(block == nil)
  }

  @Test("the text comes back after the agent's text was sent → ready with that text and the reason")
  func sendRestoredToReady() throws {
    var block: Block? = try prepared(in: .sending)
    let send = try inFlight(block)
    let outcome = Block.settle(&block, send: send, .restoreToField(discard: UUID()), reason: "Busy")
    #expect(outcome == .restored)
    let current = try #require(block)
    #expect(current.phase == .ready)
    #expect(current.text == agentText)
    #expect(current.edited == nil)
    #expect(current.reason == "Busy")
    #expect(current.turnId == "t1")
    #expect(current.version == 1)
    #expect(current.inFlight == nil)
  }

  @Test("the text comes back after the person's text was sent → editing that text with the reason")
  func sendRestoredToEditing() throws {
    var current = try prepared(in: .editing)
    let sent = current.send(id: firstSend)
    let send = try #require(sent)
    var block: Block? = current
    let outcome = Block.settle(&block, send: send, .restoreToField(discard: nil), reason: "Busy")
    #expect(outcome == .restored)
    current = try #require(block)
    #expect(current.phase == .editing)
    #expect(current.edited == personText)
    #expect(current.text == agentText)
    #expect(current.reason == "Busy")
    // Cancel goes back to the agent's text; voice sends only what stands in `ready`, and only once a version.
    current.cancelEdit()
    #expect(current.phase == .ready)
    #expect(current.edited == nil)
    let result = voice(&current, id: secondSend)
    #expect(refusal(result) == .attempted)
    let again = current.send(id: secondSend)
    #expect(again?.text == agentText)
  }

  @Test("the entry stays in the transcript with Retry → the block goes, and no copy of the text is handed back")
  func sendKeptInTranscript() throws {
    var block: Block? = try prepared(in: .sending)
    let send = try inFlight(block)
    let outcome = Block.settle(&block, send: send, .keepEntry, reason: nil)
    #expect(outcome == .keptInTranscript)
    #expect(block == nil)
  }

  @Test(
    "the text goes to the draft → the block goes and hands the sent text back",
    arguments: [Block.Phase.ready, .editing])
  func sendToDraft(from phase: InboxPromptBlock.Phase) throws {
    var current = try prepared(in: phase)
    let sent = current.send(id: firstSend)
    let send = try #require(sent)
    var block: Block? = current
    let outcome = Block.settle(&block, send: send, .saveDraft, reason: "Not saved")
    #expect(outcome == .handOver(phase == .editing ? personText : agentText))
    #expect(block == nil)
  }

  @Test(
    "the outcome of a send of an ended block does not change the newer block's send",
    arguments: [SendRecovery.none, .restoreToField(discard: nil), .keepEntry, .saveDraft])
  func olderSendOutcome(recovery: SendRecovery) throws {
    var block: Block? = try prepared(in: .sending)
    let older = try inFlight(block)
    let handedBack = Block.end(&block)
    #expect(handedBack == nil)
    let refusal = show(over: &block)
    #expect(refusal == nil)
    var current = try #require(block)
    let sent = current.send(id: secondSend)
    let newer = try #require(sent)
    #expect(newer.version == older.version)
    block = current
    let stale = Block.settle(&block, send: older, recovery, reason: "Busy")
    #expect(stale == .notMine)
    #expect(block == current)
    let own = Block.settle(&block, send: newer, .none, reason: nil)
    #expect(own == .sent)
  }

  @Test("an outcome with no send in flight is not the block's: no block, or a repeat after the text came back")
  func outcomeWithoutSendInFlight() throws {
    var none: Block?
    let ticket = Block.Send(id: firstSend, version: 1, text: agentText, turnId: "t1")
    let withoutBlock = Block.settle(&none, send: ticket, .none, reason: nil)
    #expect(withoutBlock == .notMine)
    #expect(none == nil)

    var block: Block? = try prepared(in: .sending)
    let send = try inFlight(block)
    let first = Block.settle(&block, send: send, .restoreToField(discard: nil), reason: nil)
    #expect(first == .restored)
    let restored = block
    let repeated = Block.settle(&block, send: send, .none, reason: nil)
    #expect(repeated == .notMine)
    #expect(block == restored)
  }

  // MARK: The end of the conversation

  @Test(
    "the end with the block ready or editing hands back the person's text, or else the agent's",
    arguments: [Block.Phase.ready, .editing])
  func endHandsBack(phase: InboxPromptBlock.Phase) throws {
    var block: Block? = try prepared(in: phase)
    let handedBack = Block.end(&block)
    #expect(handedBack == (phase == .editing ? personText : agentText))
    #expect(block == nil)
  }

  @Test("the end while sending leaves the text to that send's recovery: nothing handed back, the block goes")
  func endWhileSending() throws {
    var block: Block? = try prepared(in: .sending)
    let send = try inFlight(block)
    let handedBack = Block.end(&block)
    #expect(handedBack == nil)
    #expect(block == nil)
    let outcome = Block.settle(&block, send: send, .saveDraft, reason: nil)
    #expect(outcome == .notMine)
  }

  @Test("the end with no block hands nothing back")
  func endWithoutBlock() {
    var block: Block?
    let handedBack = Block.end(&block)
    #expect(handedBack == nil)
  }
}
