import Foundation
import RarogContract
@testable import RarogCore
@testable import RarogUI
import RarogTransport
import Synchronization
import UIKit
import XCTest

// The voice conversation in the session screen: the status row of the message field and the voice agent
// button on a real `SessionViewController`, with a fake Realtime socket, audio, clock and route to Rarog
// (`VoiceAgentRig.swift`). The prompt in the field and the send by voice: `VoiceAgentFieldTests`. The rules without a
// view have package tests (`VoiceAgentIndicatorTests`, `VoiceAgentStatusRowTests`). Owner: voice agent.

@MainActor
final class VoiceAgentRowTests: XCTestCase {
  /// Before a conversation the button is a ring with the waveform icon; during it the button is filled with the
  /// state color, its bars show and it ends the conversation; the row says what happens.
  func testRunningConversationFillsTheButtonAndOwnsTheRow() async throws {
    let rig = try Rig()
    defer { rig.close() }
    XCTAssertFalse(rig.button.isHidden)
    XCTAssertNil(rig.button.fill)
    XCTAssertEqual(rig.button.accessibilityLabel, UICopy.voiceAgentButton)
    XCTAssertTrue(rig.barsHidden)
    XCTAssertNil(rig.status)

    try await rig.ready()
    XCTAssertEqual(rig.topStatus, UICopy.voiceAgentStatus(.listening), "the running state stands at the card's top")
    XCTAssertNil(rig.fieldStatus)
    XCTAssertEqual(rig.button.fill, VoiceStatusView.color(.run))
    XCTAssertEqual(rig.button.accessibilityLabel, UICopy.voiceAgentEndButton)
    XCTAssertTrue(rig.button.accessibilityTraits.contains(.selected))
    XCTAssertFalse(rig.barsHidden)

    rig.socket.reply(speechStarted)
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.hearing))
    rig.socket.reply(speechStopped)
    rig.socket.reply(committed("in1"))
    rig.scheduler.advance(RealtimeTurnGrace.seconds)
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.thinking))
    XCTAssertEqual(rig.button.fill, VoiceStatusView.color(.wait))

    rig.button.sendActions(for: .primaryActionTriggered)
    XCTAssertNil(rig.status, "a conversation ended by the button leaves no sentence")
    XCTAssertNil(rig.button.fill)
    XCTAssertEqual(rig.button.accessibilityLabel, UICopy.voiceAgentButton)
    XCTAssertTrue(rig.barsHidden)
    XCTAssertTrue(rig.socket.closed)
  }

  /// Catches a conversation in an idle session whose state has no line on screen: the field card's top band opens for
  /// the conversation's status row in place of the activity row, and closes again at its end.
  func testConversationOpensTheBandOfAnIdleSession() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.controller.withoutFloatingRow()
    XCTAssertFalse(rig.composer.activityBandOpen, "idle, no band")

    try await rig.ready()
    rig.controller.view.layoutIfNeeded()
    XCTAssertTrue(rig.composer.activityBandOpen, "the conversation opens the band")
    XCTAssertTrue(rig.controller.activityRow.isHidden, "the activity row gives way to the conversation")
    let row = rig.controller.voiceAgentChrome.statusRow
    XCTAssertEqual(rig.topStatus, UICopy.voiceAgentStatus(.listening))
    XCTAssertNil(rig.fieldStatus, "nothing under the field while the conversation runs")
    XCTAssertTrue(row.isDescendant(of: rig.composer.activitySlot), "the status row is the card's first line")
    let frame = row.convert(row.bounds, to: rig.controller.view)
    let rule = rig.composer.activityRule.convert(rig.composer.activityRule.bounds, to: rig.controller.view)
    let text = rig.composer.textView.convert(rig.composer.textView.bounds, to: rig.controller.view)
    XCTAssertGreaterThan(frame.height, 10, "the row has a line's height")
    XCTAssertLessThanOrEqual(frame.maxY, rule.minY + 0.5, "the status row stands above the rule")
    XCTAssertLessThanOrEqual(rule.maxY, text.minY + 0.5, "the rule stands above the text")
    let foot = rig.controller.footStack.arrangedSubviews
    let order: [UIView] = [
      rig.controller.mergeCardSlot, rig.controller.activityCard, rig.controller.vertexCardSlot, rig.composer,
      rig.controller.decisionSlot, rig.controller.stateCardSlot,
    ]
    XCTAssertEqual(foot.count, order.count)
    XCTAssertTrue(zip(foot, order).allSatisfy { $0 === $1 }, "the foot keeps its order during a conversation")

    rig.button.sendActions(for: .primaryActionTriggered)
    rig.controller.view.layoutIfNeeded()
    XCTAssertFalse(rig.composer.activityBandOpen, "the end closes the band of an idle session")
    XCTAssertFalse(rig.controller.activityRow.isHidden, "the activity row is back")
    XCTAssertNil(rig.topStatus)
  }

  /// Catches an activity row that does not come back after a conversation in a working session: the band stays open
  /// for the turn, and the row is in it again at the end.
  func testConversationEndBringsTheActivityRowBack() async throws {
    let rig = try Rig(state: "running")
    defer { rig.close() }
    rig.controller.withoutFloatingRow()
    rig.controller.renderNow()
    rig.controller.view.layoutIfNeeded()
    XCTAssertTrue(rig.composer.activityBandOpen, "a turn holds the band")
    XCTAssertFalse(rig.controller.activityRow.isHidden)

    try await rig.ready()
    XCTAssertTrue(rig.controller.activityRow.isHidden, "the status row takes the activity row's place")
    XCTAssertEqual(rig.topStatus, UICopy.voiceAgentStatus(.listening))

    rig.button.sendActions(for: .primaryActionTriggered)
    rig.controller.view.layoutIfNeeded()
    XCTAssertFalse(rig.controller.activityRow.isHidden, "the activity row is back")
    XCTAssertTrue(rig.controller.activityRow.isDescendant(of: rig.composer.activitySlot))
    XCTAssertTrue(rig.composer.activityBandOpen, "the turn still holds the band")
    XCTAssertNil(rig.topStatus)
  }

  /// Catches the conversation's row left in the card on a phone with the field's floating row: it stands in the
  /// status pill beside the row's buttons, the card has no band, and the pill goes with the conversation's end.
  func testConversationRowStandsInTheStatusPillOnAPhone() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let controller = rig.controller
    controller.traitOverrides.userInterfaceIdiom = .phone
    controller.updateTraitsIfNeeded()
    controller.hardwareKeyboard = { false }
    controller.keyboardRuleChanged()
    controller.view.layoutIfNeeded()
    let pill = rig.composer.statusPill
    XCTAssertFalse(rig.composer.floatingRow.isHidden, "the floating row on a phone")
    XCTAssertFalse(pill.isShowing, "idle, no pill")

    try await rig.ready()
    controller.view.layoutIfNeeded()
    let row = controller.voiceAgentChrome.statusRow
    XCTAssertEqual(rig.topStatus, UICopy.voiceAgentStatus(.listening))
    XCTAssertTrue(row.isDescendant(of: pill), "the status row stands in the pill")
    XCTAssertTrue(pill.isShowing)
    XCTAssertTrue(controller.activityRow.isHidden, "the activity row gives way")
    XCTAssertFalse(rig.composer.activityBandOpen, "no band in the card")
    XCTAssertTrue(pill.bounds.contains(row.frame), "the pill holds the whole row")
    XCTAssertGreaterThan(row.frame.width, 40, "the pill is as wide as the row's sentence")

    rig.button.sendActions(for: .primaryActionTriggered)
    controller.view.layoutIfNeeded()
    XCTAssertNil(rig.topStatus)
    XCTAssertFalse(pill.isShowing, "the end hides the pill of an idle session")
    XCTAssertFalse(rig.composer.activityBandOpen)
  }

  /// An older server announces the voice agent without Soniox speech (`companionSpeech` false): no button and no
  /// ⌥⌘V; the voice agent needs Soniox.
  func testServerWithoutSonioxSpeechHidesTheButtonAndTheShortcut() throws {
    let rig = try Rig(speech: false)
    XCTAssertTrue(rig.button.isHidden)
    XCTAssertTrue(rig.controller.voiceAgentKeyCommands.isEmpty)
    rig.close()
    let offered = try Rig()
    defer { offered.close() }
    XCTAssertFalse(offered.button.isHidden)
    XCTAssertEqual(offered.controller.voiceAgentKeyCommands.count, 1)
  }

  /// ⌥⌘V that reaches the screen while the list's drawer covers it starts no conversation: the drawer holds the keys,
  /// and a conversation started under it would talk about a session the user cannot see. Once the drawer closes, the
  /// shortcut is the screen's again.
  func testTheShortcutUnderADrawerStartsNothing() throws {
    let rig = try Rig()
    defer { rig.close() }
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.noteListPlacement(.drawer)
    navigation.detail = .session(rig.controller.sessionId)
    rig.controller.navigation = navigation
    let command = try XCTUnwrap(rig.controller.voiceAgentKeyCommands.first, "⌥⌘V")
    let action = try XCTUnwrap(command.action)
    XCTAssertTrue(rig.controller.canPerformAction(action, withSender: command), "⌥⌘V is the uncovered screen's")

    navigation.setDrawerOpen(true, cause: .toggle)
    XCTAssertTrue(navigation.drawerCoversScreen(rig.store.state), "the drawer covers the session")
    XCTAssertFalse(rig.controller.canPerformAction(action, withSender: command), "⌥⌘V is not the covered screen's")
    rig.controller.perform(action, with: command)
    XCTAssertNil(rig.controller.voiceAgentChrome.session, "no conversation under the drawer")

    navigation.setDrawerOpen(false, cause: .outside)
    XCTAssertTrue(rig.controller.canPerformAction(action, withSender: command), "⌥⌘V is the screen's again")
  }

  /// During a conversation the composer mic mutes it instead of dictating: a crossed microphone, lit while muted,
  /// "Muted" in the row, no microphone audio to OpenAI; after the end it dictates again.
  func testComposerMicMutesTheConversation() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let mic = rig.controller.dictation.buttons.mic
    XCTAssertEqual(mic.accessibilityLabel, UICopy.voiceMic)
    try await rig.ready()
    XCTAssertEqual(mic.accessibilityLabel, UICopy.voiceAgentMute)
    XCTAssertNil(mic.tone)
    XCTAssertFalse(mic.accessibilityTraits.contains(.selected))
    XCTAssertTrue(rig.controller.dictation.canToggle)

    mic.sendActions(for: .primaryActionTriggered)
    XCTAssertFalse(rig.controller.dictation.isActive, "the mic does not start dictation during a conversation")
    XCTAssertTrue(rig.controller.voiceAgentChrome.session?.isActive == true, "nor does it end the conversation")
    XCTAssertEqual(mic.accessibilityLabel, UICopy.voiceAgentUnmute)
    XCTAssertEqual(mic.tone, Palette.err)
    XCTAssertTrue(mic.accessibilityTraits.contains(.selected))
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.muted))
    XCTAssertEqual(rig.socket.sent("input_audio_buffer.clear").count, 1)
    rig.audio.handlers?.input(loudPCM(1200))
    XCTAssertTrue(rig.socket.sent("input_audio_buffer.append").isEmpty)

    rig.controller.toggleVoiceAgentMute()
    XCTAssertEqual(mic.accessibilityLabel, UICopy.voiceAgentMute)
    XCTAssertNil(mic.tone)
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.listening))
    rig.audio.handlers?.input(loudPCM(1200))
    XCTAssertEqual(rig.socket.sent("input_audio_buffer.append").count, 1)

    mic.sendActions(for: .primaryActionTriggered)
    rig.button.sendActions(for: .primaryActionTriggered)
    XCTAssertEqual(mic.accessibilityLabel, UICopy.voiceMic, "after the end the mic dictates again")
    XCTAssertNil(mic.tone)
  }

  /// The microphone level moves the bars of the button between the rest heights and the maximum.
  func testMicrophoneLevelMovesTheBars() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    let quiet = rig.controller.voiceAgentChrome.bars.shownHeights
    rig.audio.handlers?.input(loudPCM(1200))
    rig.scheduler.advance(RealtimeLevelMeter.interval)
    let loud = rig.controller.voiceAgentChrome.bars.shownHeights
    XCTAssertGreaterThan(loud[2], quiet[2], "\(quiet) → \(loud)")
    XCTAssertLessThanOrEqual(loud[2], VoiceAgentBars.maxHeight)
    rig.end()
  }

  /// The field sent with ↑ while the conversation listens: "Sent to the session".
  func testSendShowsSent() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.composer.text = "A"
    rig.composer.onSend?()
    await rig.sendSettled("A")
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.sent))
  }

  /// ↑ sends the field (A) and its result comes late, after the agent wrote a newer prompt (B): "Sent to the
  /// session" is about A, so it leaves the state of B.
  func testLateSendResultKeepsTheNewerPrompt() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.calls.record { $0.holdSends = true }
    rig.composer.text = "A"
    rig.composer.onSend?()
    let requested = await waitUntil { rig.calls.read(\.sends) == ["A"] }
    XCTAssertTrue(requested)
    rig.showPrompt("B")
    let placed = await waitUntil { rig.outputs.count == 1 }
    XCTAssertTrue(placed)
    rig.socket.reply(created("r2"))
    rig.socket.reply(done("r2"))
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.promptInField))
    rig.calls.record { $0.holdSends = false }
    await rig.sendSettled("A")
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.promptInField))
  }

  /// A send result that belongs to the previous conversation does not touch the next one.
  func testSendResultOfThePreviousConversationKeepsTheNextOne() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.calls.record { $0.holdSends = true }
    rig.composer.text = "A"
    rig.composer.onSend?()
    let requested = await waitUntil { rig.calls.read(\.sends) == ["A"] }
    XCTAssertTrue(requested)
    rig.end()
    try await rig.ready()
    rig.calls.record { $0.holdSends = false }
    await rig.sendSettled("A")
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.listening))
  }

  /// After speech, silence brings the bars and the dot back to rest: they do not stop at the last fallen level.
  func testSilenceBringsTheBarsToRest() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    let rest = VoiceAgentBars.heights(level: 0, motion: .microphone, reduceMotion: false)
    rig.audio.handlers?.input(loudPCM(1200))
    rig.scheduler.advance(RealtimeLevelMeter.interval)
    XCTAssertGreaterThan(rig.controller.voiceAgentChrome.bars.shownHeights[2], rest[2])
    rig.scheduler.advance(2)
    XCTAssertEqual(rig.controller.voiceAgentChrome.bars.shownHeights, rest)
    XCTAssertEqual(rig.controller.voiceAgentChrome.level, 0, "the dot follows the same level")
    rig.end()
  }

  /// `show_prompt` writes the prompt under the user's text with the cursor at its end; the row says so once the
  /// answer is over. A field edit during the conversation keeps the row.
  func testShowPromptWritesUnderTheUserText() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.composer.text = "Fix the login"
    rig.showPrompt("Run the tests")
    let placed = await waitUntil { rig.outputs.count == 1 }
    XCTAssertTrue(placed)
    XCTAssertEqual(rig.composer.text, "Fix the login\nRun the tests")
    XCTAssertEqual(rig.composer.textView.selectedRange, NSRange(location: (rig.composer.text as NSString).length, length: 0))
    XCTAssertTrue(rig.outputs[0].contains("under the user's text"), rig.outputs[0])
    rig.socket.reply(created("r2"))
    rig.socket.reply(done("r2"))
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.promptInField))

    rig.controller.dictation.status.noticeEdit()
    XCTAssertEqual(rig.status, UICopy.voiceAgentStatus(.promptInField), "an edit does not hide a running row")
    rig.end()
  }

  /// A read-only field refuses the prompt: the text stays as it was and the model hears why.
  func testReadOnlyFieldRefusesThePrompt() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.composer.text = "Mine"
    rig.composer.isEditable = false
    rig.showPrompt("Run the tests")
    let answered = await waitUntil { rig.outputs.count == 1 }
    XCTAssertTrue(answered)
    XCTAssertEqual(rig.composer.text, "Mine")
    XCTAssertTrue(rig.outputs[0].contains("read-only"), rig.outputs[0])
    rig.end()
  }

  /// The field goes away (a state card or the decision dock takes its place): the conversation ends and the row
  /// says why; the button is a ring again.
  func testHiddenFieldEndsTheConversation() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.composer.isHidden = true
    rig.controller.renderVoiceAgent(rig.store.state)
    XCTAssertEqual(rig.controller.voiceAgentChrome.session?.closedBy, .fieldHidden)
    XCTAssertEqual(rig.fieldStatus, UICopy.voiceAgentClosed(.fieldHidden), "the end sentence stands under the field")
    XCTAssertNil(rig.topStatus)
    XCTAssertFalse(rig.controller.activityRow.isHidden, "the activity row stands again, alone in the foot")
    XCTAssertNil(rig.button.fill)
    XCTAssertTrue(rig.socket.closed)
    XCTAssertEqual(rig.audio.stops, 1)
  }

  /// Catches a conversation at the session screen that its length limit does not end, or that ends without its
  /// sentence in the row.
  func testLengthLimitEndsTheConversationWithItsSentence() async throws {
    let rig = try Rig()
    defer { rig.close() }
    try await rig.ready()
    rig.scheduler.advance(VoiceAgentSession.sessionLimit)
    XCTAssertEqual(rig.fieldStatus, UICopy.voiceAgentEnd(.sessionLimit), "the end sentence stands under the field")
    XCTAssertNil(rig.topStatus)
    XCTAssertFalse(rig.composer.activityBandOpen, "the band of an idle session closes")
    XCTAssertNil(rig.button.fill)
    XCTAssertTrue(rig.socket.closed)
    XCTAssertEqual(rig.audio.stops, 1)
  }

  // MARK: - Background

  /// Catches a conversation at the session screen that outlives its tile removed while the app is in the
  /// background: the store's state does not change then, so the screen must follow the background rule itself.
  func testTileRemovedInTheBackgroundEndsTheConversation() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.store.voiceAgent.background.tile(shown: true)
    let session = try await backgroundReady(rig)
    rig.store.voiceAgent.background.tile(shown: false)
    try await expectEndedByBackground(rig, session)
  }

  /// Catches a device without tiles (an iPad) whose conversation at the session screen ends at an app switch, or
  /// outlives the screen lock that comes while the app is in the background with no other change.
  func testWithoutTilesTheLockEndsTheConversation() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let rule = BackgroundRecording(noTiles: true)
    rig.store.attachVoiceAgent(VoiceAgentSettings(preferences: .memory(), background: rule))
    rig.store.voiceAgent.acceptConsent()
    let session = try await backgroundReady(rig)
    rig.store.voiceAgent.background.screenLocked()
    try await expectEndedByBackground(rig, session)
  }

  /// Catches a tile removal that a render waiting behind the screen's render throttle swallows: the conversation
  /// must end from the rule's change, not wait for a later change of the store.
  func testTileRemovedWithARenderPendingEndsTheConversation() async throws {
    let rig = try Rig()
    defer { rig.close() }
    rig.store.voiceAgent.background.tile(shown: true)
    let session = try await backgroundReady(rig)
    rig.controller.renderNow()
    rig.controller.scheduleRender()
    rig.store.voiceAgent.background.tile(shown: false)
    try await expectEndedByBackground(rig, session)
  }

  /// The button that turns enabled fetches both keys ahead through the store, once; the renders after it ask nothing,
  /// and a start within 45 s takes both keys without a request and logs it. No button: nothing is fetched.
  func testEnabledButtonFetchesTheKeysAheadOnce() async throws {
    let hiddenKeys = CompanionKeyRequests()
    let hidden = try Rig(speech: false, routes: hiddenKeys.serve)
    XCTAssertTrue(hidden.button.isHidden)
    try? await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(hiddenKeys.counts, [0, 0], "no button: no keys ahead")
    // The owners of the Inbox and across sessions call the store through their backend protocol: the store's own
    // method answers there, not the protocol's empty default.
    let backend: any VoiceAgentInboxBackend = hidden.store
    backend.prefetchCompanionKeys(forStart: true)
    let reached = await waitUntil { hiddenKeys.counts == [1, 1] }
    XCTAssertTrue(reached, "the store fetched through the protocol: \(hiddenKeys.counts)")
    hidden.close()

    let keys = CompanionKeyRequests()
    let rig = try Rig(routes: keys.serve)
    defer { rig.close() }
    let fetched = await waitUntil { keys.counts == [1, 1] && rig.store.companionKeys.openai.stock != nil }
    XCTAssertTrue(fetched, "one request of each key: \(keys.counts)")
    let speechStocked = await waitUntil { rig.store.companionKeys.speech.stock != nil }
    XCTAssertTrue(speechStocked)
    rig.controller.renderVoiceAgent(rig.store.state)
    rig.controller.renderVoiceAgent(rig.store.state)
    try? await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(keys.counts, [1, 1], "the renders after the turn ask nothing")

    // The conversation's key provider over the store, as a tap builds it.
    let provider = VoiceAgentKeys(backend: rig.store)
    _ = try await provider.ephemeralKey()
    _ = try await provider.speechKey()
    XCTAssertEqual(keys.counts, [1, 1], "the start takes the keys fetched ahead")
    for route in ["openai", "speech"] {
      XCTAssertTrue(
        rig.store.reporter.pending.contains { $0.hasPrefix("voice-agent: key from prefetch \(route), age ") }, route)
    }
  }

  /// The agent button lives in the message field: a decision that hides the field hides the button, so nothing is
  /// fetched ahead while it waits, and both keys are fetched once the decision is settled and the field comes back.
  func testKeysAheadWaitForTheFieldHiddenByADecision() async throws {
    let keys = CompanionKeyRequests()
    let rig = try Rig(routes: keys.serve) { store, controller in
      try apply(store, #"{"type":"session-changed","session":\#(session("waiting-permission", second: 1))}"#)
      try apply(
        store,
        #"""
        {"type":"permission-pending","request":{"permId":"p1","sessionId":"s1","toolName":"Write",
         "displayText":"npm test","risk":"normal","cwd":"/Users/demo/project",
         "createdAt":"2026-10-17T10:00:01.000Z","canAllow":true}}
        """#, source: .session("s1"))
      controller.renderNow()
    }
    defer { rig.close() }
    XCTAssertTrue(rig.composer.isHidden, "the decision hides the field")
    try? await Task.sleep(for: .milliseconds(150))
    XCTAssertEqual(keys.counts, [0, 0], "no keys ahead behind a hidden field")

    try apply(
      rig.store, #"{"type":"permission-resolved","sessionId":"s1","permId":"p1","decision":"allow","by":"test"}"#,
      source: .session("s1"))
    try apply(rig.store, #"{"type":"session-changed","session":\#(session("running", second: 2))}"#)
    rig.controller.renderNow()
    XCTAssertFalse(rig.composer.isHidden, "the field is back")
    let fetched = await waitUntil { keys.counts == [1, 1] }
    XCTAssertTrue(fetched, "one request of each key once the field is back: \(keys.counts)")
  }

  /// A ready conversation, then the app in the background (the screen's own notification) with the rule keeping it.
  private func backgroundReady(_ rig: Rig) async throws -> VoiceAgentSession {
    try await rig.ready()
    let session = try XCTUnwrap(rig.controller.voiceAgentChrome.session)
    XCTAssertTrue(session.isReady, "the microphone records")
    TranscriptAppPhase.isBackground = { true }
    addTeardownBlock { @MainActor in
      TranscriptAppPhase.isBackground = { UIApplication.shared.applicationState == .background }
    }
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    try? await Task.sleep(for: .milliseconds(150))
    XCTAssertTrue(session.isActive, "the background keeps the conversation while the rule keeps it")
    XCTAssertFalse(rig.socket.closed)
    XCTAssertEqual(rig.audio.stops, 0)
    return session
  }

  private func expectEndedByBackground(_ rig: Rig, _ session: VoiceAgentSession) async throws {
    let ended = await waitUntil { !session.isActive }
    XCTAssertTrue(ended, "the rule's change alone ends the conversation")
    XCTAssertEqual(session.closedBy, .background)
    XCTAssertTrue(rig.socket.closed)
    XCTAssertEqual(rig.audio.stops, 1)
  }
}

// MARK: - Fakes and events (`VoiceAgentRig.swift`)

private typealias Rig = VoiceAgentRig
private let speechStarted = VoiceAgentEvents.speechStarted
private let speechStopped = VoiceAgentEvents.speechStopped
private func committed(_ item: String) -> String { VoiceAgentEvents.committed(item) }
private func created(_ id: String) -> String { VoiceAgentEvents.created(id) }
private func done(_ id: String) -> String { VoiceAgentEvents.done(id) }
private func loudPCM(_ samples: Int) -> Data { VoiceAgentEvents.loudPCM(samples) }

/// A server frame reaching the store as its streams deliver it.
@MainActor
private func apply(_ store: RarogStore, _ json: String, source: FrameSource = .global) throws {
  let event = try EventDecoder.decode(Data(json.utf8)).get().event
  store.dispatch(.frame(event, source: source, cursor: nil))
}

/// Session `s1` of the rig in `state`, changed `second` seconds after the rig's own state.
private func session(_ state: String, second: Int) -> String {
  #"""
  {"id":"s1","cwd":"/Users/demo/project","title":"project","state":"\#(state)",
   "stateSince":"2026-10-17T10:00:0\#(second).000Z","createdAt":"2026-10-17T10:00:00.000Z",
   "lastActivityAt":"2026-10-17T10:00:0\#(second).000Z"}
  """#
}

/// The store's key routes, each answering a valid key and counting its requests (`counts`: OpenAI, speech).
private final class CompanionKeyRequests: Sendable {
  private let calls = Mutex([0, 0])

  var counts: [Int] { calls.withLock { $0 } }

  func serve(_ transport: inout UIKitTransport) {
    transport.onCompanionToken = { [self] () throws(TransportError) -> CompanionToken in
      calls.withLock { $0[0] += 1 }
      return try InboxVoiceFakes.decode(
        #"{"value":"ek_test_ahead","expiresAt":"2099-01-01T00:00:00.000Z","model":"gpt-realtime-2.1"}"#)
    }
    transport.onCompanionSpeechToken = { [self] () throws(TransportError) -> CompanionSpeechToken in
      calls.withLock { $0[1] += 1 }
      return try InboxVoiceFakes.decode(
        #"{"apiKey":"snx_temp_ahead","expiresAt":"2099-01-01T00:00:00.000Z","webSocketUri":"wss://tts-rt.eu.soniox.com/tts-websocket","model":"tts-rt-v2","voice":"Maya","sampleRate":24000}"#)
    }
  }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async -> Bool {
  await VoiceAgentEvents.waitUntil(condition)
}
