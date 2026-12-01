import Foundation
import RarogActivity
@testable import RarogUI
import XCTest

/// A conversation standing by as the voice Live Activity's controller turns it into the activity's state. Owner: voice
/// agent.
extension VoiceActivityControllerTests {
  /// Catches a standby recording shown on the tile as another phase (listening would say the agent hears every
  /// word): the activity's state carries standby with the recording's kind and subject.
  func testStandbyRecordingGivesTheStandbyPhase() {
    let started = Date(timeIntervalSince1970: 1000)
    let recording = AppMicrophone.Recording(kind: .conversation, phase: .standby, subject: .allSessions)
    XCTAssertEqual(
      VoiceActivityController.state(recording, startedAt: started),
      State(kind: .conversation, phase: .standby, scope: .allSessions, startedAt: started))
  }
}
