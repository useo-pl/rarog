@testable import RarogUI
import UIKit
import XCTest

// The dictation wave in the status row of the message field (`VoiceStatusView`, `VoiceWaveView`): it shows only
// while dictation owns the row and records, and the level moves its bars. The level → heights rule has package
// tests (`VoiceWaveTests`). Owner: dictation.

@MainActor
final class VoiceWaveViewTests: XCTestCase {
  private func row() -> VoiceStatusView {
    let view = VoiceStatusView(frame: CGRect(x: 0, y: 0, width: 600, height: 40))
    view.layoutIfNeeded()
    return view
  }

  private func wave(in view: VoiceStatusView) throws -> VoiceWaveView {
    try XCTUnwrap(view.subviews.compactMap { $0 as? VoiceWaveView }.first, "the wave in the status row")
  }

  /// Recording shows the wave right after the sentence, and a louder frame raises its bars; the end of the
  /// recording hides it again.
  func testRecordingShowsTheWaveAndTheLevelMovesIt() throws {
    let view = row()
    let wave = try wave(in: view)
    XCTAssertTrue(wave.isHidden, "no wave before dictation")

    view.render(VoiceView(phase: .recording))
    view.setNeedsLayout()
    view.layoutIfNeeded()
    XCTAssertFalse(wave.isHidden, "the wave shows while it records")
    XCTAssertFalse(wave.isAccessibilityElement, "the sentence speaks, the wave only draws")
    let label = try XCTUnwrap(view.subviews.compactMap { $0 as? UILabel }.first)
    // A short sentence in a wide row: the label keeps its text's width, so the wave stands right after the words
    // and not pushed toward the row's end by a stretched label.
    XCTAssertEqual(label.frame.width, label.intrinsicContentSize.width, accuracy: 1, "the label hugs its text")
    XCTAssertEqual(wave.frame.minX - label.frame.maxX, 8, accuracy: 0.5, "the wave follows the sentence")
    XCTAssertLessThanOrEqual(wave.frame.maxX, view.bounds.width + 0.5)
    let silence = wave.barHeights
    XCTAssertEqual(silence.count, VoiceWave.barCount)

    view.level(0.3)
    if UIAccessibility.isReduceMotionEnabled {
      XCTAssertEqual(wave.barHeights, silence, "under Reduce Motion the bars stand still")
    } else {
      XCTAssertTrue(zip(silence, wave.barHeights).allSatisfy { $0 < $1 }, "\(silence) → \(wave.barHeights)")
    }

    view.render(VoiceView(phase: .finalizing))
    XCTAssertTrue(wave.isHidden, "no wave once the recording finishes")
    view.render(VoiceView())
    XCTAssertTrue(wave.isHidden)
  }

  /// A notice of dictation and the voice conversation's row have no wave, and a level then moves nothing.
  func testNoticeAndConversationHaveNoWave() throws {
    let view = row()
    let wave = try wave(in: view)

    view.render(VoiceView(notice: .streamFailed))
    XCTAssertFalse(view.isHidden, "the notice shows")
    XCTAssertTrue(wave.isHidden, "a notice has no wave")

    view.render(VoiceView(phase: .recording))
    XCTAssertFalse(wave.isHidden)
    view.renderAgent(.listening)
    XCTAssertTrue(wave.isHidden, "a running conversation owns the row, without the wave")
    let before = wave.barHeights
    view.level(0.3)
    XCTAssertEqual(wave.barHeights, before, "dictation's level does not reach a hidden wave")
  }
}
