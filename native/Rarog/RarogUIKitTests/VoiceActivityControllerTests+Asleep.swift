import Foundation
import RarogActivity
@testable import RarogCore
@testable import RarogUI
import XCTest

/// The asleep conversation's tile in the voice Live Activity's controller (`VoiceActivityController+Asleep.swift`):
/// the conversation's tile ends as asleep with Resume until the sleep's end, stands only while the microphone carries
/// that sleep, and leaves before a new recording's tile. The fake keeps an ended tile until its date, as ActivityKit
/// does. Owner: voice agent.
extension VoiceActivityControllerTests {
  private static let value = MicrophoneResumeValue(text: "0b7e4d2a-5c1f-4e8a-9d3b-6f2a1c0e9b47")!
  private static let other = MicrophoneResumeValue(text: "5d1c9e7a-2b4f-4a6e-8c3d-1f0e9a7b6c25")!

  /// A conversation across sessions on its tile (`voice-1`) that falls asleep with `value` as its owner does: the
  /// sleep first, then the end's report. Returns the sleep's end.
  @discardableResult
  private func asleep(_ rig: Rig, value: MicrophoneResumeValue = value) async -> Date {
    let place = rig.record(.conversation)
    // A tile still leaving goes first: the conversation's tile is requested once it is off.
    await rig.controller.settled()
    place.microphoneUse?.subject = .allSessions
    place.report()
    rig.clock.now += 120
    let until = rig.clock.now + 3600
    rig.center.fallAsleep(MicrophoneAsleep(until: until, value: value))
    place.microphoneUse = nil
    place.report()
    return until
  }

  /// Catches an asleep conversation whose tile goes at the end like any other (no Resume), a tile that keeps the
  /// countdown or the running phase, a value missing from its state, a dismissal the system would not carry out by
  /// itself, and an asleep tile counted by the background rule: the tile ends with the asleep state and Resume, left
  /// until the sleep's end, and the background rule sees no tile.
  func testAConversationThatFallsAsleepEndsItsTileAsAsleepUntilTheSleepsEnd() async throws {
    let rig = Rig()
    let until = await asleep(rig)
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls, [
      .request(.conversation, .working), .update("voice-1", .conversation, .working),
      .endShowing("voice-1", .asleep, until: until),
    ])
    let final = try XCTUnwrap(rig.system.finals.last)
    XCTAssertEqual(final.resume?.text, Self.value.text)
    XCTAssertNil(final.endsAt, "no countdown on the asleep tile")
    XCTAssertEqual(final.scope, .allSessions)
    XCTAssertEqual(final.startedAt, Date(timeIntervalSince1970: 1000))
    XCTAssertFalse(rig.background.tileShown)
    XCTAssertEqual(rig.system.shownIds(), ["voice-1"], "the ended tile stays")
    XCTAssertEqual(rig.lines.all, [])
  }

  /// Catches a tile ended as asleep while the conversation still records (the sleep reaches the observers before the
  /// end's report), and a conversation's end without a sleep that leaves its tile: the sleep alone changes nothing,
  /// the end without one takes the tile off at once.
  func testOnlyTheEndWithASleepLeavesTheTile() async {
    let rig = Rig()
    let place = rig.record(.conversation)
    rig.center.fallAsleep(MicrophoneAsleep(until: rig.clock.now + 3600, value: Self.value))
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls, [.request(.conversation, .working)], "still recording")
    rig.center.wake(Self.value)
    place.microphoneUse = nil
    place.report()
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls, [.request(.conversation, .working), .end("voice-1")])
    XCTAssertEqual(rig.system.shownIds(), [])
  }

  /// Catches an asleep tile that outlives the sleep (Resume would stand without anything to resume): the sleep's end
  /// (a resume used or refused, a logout, the hour) takes the tile off at once, and the next conversation gets its own.
  func testTheSleepsEndTakesTheTileOff() async {
    let rig = Rig()
    await asleep(rig)
    rig.center.wake(Self.value)
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls.suffix(1), [.end("voice-1")])
    XCTAssertEqual(rig.system.shownIds(), [])
    rig.center.wake(Self.value)
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls.filter { $0 == .end("voice-1") }.count, 1, "the tile goes once")
    rig.record(.conversation)
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls.last, .request(.conversation, .working))
    XCTAssertEqual(rig.system.live, ["voice-2"])
  }

  /// Catches a new recording whose tile is asked for before the asleep tile is off (on the Lock Screen the ended tile
  /// would lie over it), and a claim that leaves the asleep tile: a dictation's claim clears the sleep, the asleep
  /// tile ends at once, and only then the dictation's tile is requested.
  func testANewRecordingTakesTheAsleepTileOffBeforeItsOwn() async {
    let rig = Rig()
    await asleep(rig)
    await rig.controller.settled()
    let before = rig.system.calls.count
    // Kept alive: the center holds its host weakly, and the request comes after the asleep tile's end.
    let dictation = rig.record(.dictation)
    await rig.controller.settled()
    XCTAssertNotNil(dictation.microphoneUse)
    XCTAssertEqual(Array(rig.system.calls.dropFirst(before)), [.end("voice-1"), .request(.dictation, .dictating)])
    XCTAssertEqual(rig.system.shownIds(), ["voice-2"])
    XCTAssertTrue(rig.background.tileShown)
  }

  /// Catches a late press of an old tile, or a newer sleep, that takes the newer tile off: a second conversation's
  /// sleep keeps its own tile, and the old value's resume (which finds nothing) changes no tile.
  func testANewerSleepKeepsItsTileAgainstTheOldValue() async {
    let rig = Rig()
    await asleep(rig)
    let until = await asleep(rig, value: Self.other)
    await rig.controller.settled()
    XCTAssertTrue(rig.system.calls.contains(.end("voice-1")), "the first sleep's tile went with its sleep")
    XCTAssertFalse(rig.center.wake(Self.value), "the old value is not the sleep")
    await rig.controller.settled()
    XCTAssertEqual(rig.system.calls.last, .endShowing("voice-2", .asleep, until: until))
    XCTAssertEqual(rig.system.shownIds(), ["voice-2"])
  }

  /// Catches an asleep tile from an ended process that stays with nothing to resume: a new process has no sleep, so
  /// its launch ends the leftover tile and asks for none. The system shows the ended tile until its date only.
  func testTheLaunchAfterAStoppedProcessTakesTheAsleepTileOff() async {
    let rig = Rig()
    let until = await asleep(rig)
    await rig.controller.settled()
    let center = DictationCenter()
    let next = VoiceActivityController(
      microphone: AppMicrophone(center: center), background: BackgroundRecording(), system: rig.system,
      work: rig.work.work, now: { Date() }, trace: { _ in })
    next.start()
    await next.settled()
    XCTAssertEqual(rig.system.calls.last, .end("voice-1"))
    XCTAssertEqual(rig.system.shownIds(), [])
    XCTAssertNil(AppMicrophone(center: center).asleep, "the microphone stays closed")
    let leftover = Rig()
    await asleep(leftover)
    await leftover.controller.settled()
    leftover.clock.now = until + 3600
    XCTAssertEqual(leftover.system.shownIds(), [], "the system took it off at its date")
  }
}
