@testable import RarogUI
import UIKit
import XCTest

// The dictation wave in the recording's row at the top of the field card (`DictationBandRow`, `VoiceWaveView`): it
// shows only while the field records, and each frame's level enters on the right. The row under the field carries
// notices without a wave. The history rule has package tests (`VoiceWaveTests`). Owner: dictation.

@MainActor
final class VoiceWaveViewTests: XCTestCase {
  private func row() -> DictationBandRow {
    let view = DictationBandRow(frame: CGRect(x: 0, y: 0, width: 600, height: 40))
    view.layoutIfNeeded()
    return view
  }

  /// Recording shows the wave right after the sentence, starting as a line of dots; a voiced frame raises only the
  /// rightmost bar; the end of the recording hides the wave again.
  func testRecordingShowsTheWaveAndTheLevelMovesIt() throws {
    let view = row()
    let wave = view.wave
    XCTAssertTrue(view.isHidden, "no row before dictation")
    XCTAssertTrue(wave.isHidden, "no wave before dictation")

    view.render(VoiceView(phase: .recording))
    view.setNeedsLayout()
    view.layoutIfNeeded()
    XCTAssertEqual(view.sentence, UICopy.voiceStatus(VoiceView(phase: .recording)))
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
      XCTAssertEqual(silence, VoiceWave.still, "under Reduce Motion the still picture")
      XCTAssertEqual(wave.barHeights, silence, "under Reduce Motion the bars stand still")
    } else {
      XCTAssertTrue(silence.allSatisfy { $0 == VoiceWave.dot }, "a new wave is a line of dots: \(silence)")
      let voiced = wave.barHeights
      XCTAssertGreaterThan(voiced.last ?? 0, VoiceWave.dot, "the frame enters on the right")
      XCTAssertEqual(Array(voiced.dropLast()), Array(silence.dropLast()), "older bars keep their silence")
    }

    view.render(VoiceView(phase: .finalizing))
    XCTAssertEqual(view.sentence, UICopy.voiceStatus(VoiceView(phase: .finalizing)), "finishing stays in the row")
    XCTAssertTrue(wave.isHidden, "no wave once the recording finishes")
    let before = wave.barHeights
    view.level(0.3)
    XCTAssertEqual(wave.barHeights, before, "the level does not reach a hidden wave")
    view.render(VoiceView())
    XCTAssertNil(view.sentence, "the end hides the row")
    XCTAssertTrue(wave.isHidden)
  }

  /// A notice of an idle field is not a running recording: the row stays hidden (the notice stands under the field).
  func testNoticeLeavesTheRowHidden() {
    let view = row()
    view.render(VoiceView(notice: .streamFailed))
    XCTAssertNil(view.sentence)
    XCTAssertTrue(view.wave.isHidden)
  }
}
