import RarogActivity
import UIKit
import XCTest

/// The standby glyph of the voice Live Activity as the system draws it. Owner: voice agent.
extension VoiceActivityViewTests {
  /// Catches a standby glyph named after a symbol the system does not have: the tile would show an empty circle.
  func testStandbyGlyphIsASystemSymbol() {
    let state = VoiceActivityAttributes.ContentState(
      kind: .conversation, phase: .standby, scope: .allSessions, startedAt: Date(timeIntervalSince1970: 0))
    XCTAssertNotNil(UIImage(systemName: VoiceActivityPresentation(state).symbol))
  }
}
