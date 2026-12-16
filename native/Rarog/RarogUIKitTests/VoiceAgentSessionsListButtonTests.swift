import RarogContract
@testable import RarogCore
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// The list bar's voice conversation button in the open list drawer: while a drag moves the drawer (its tap gate holds)
/// the button's lift opens nothing; with the gate open it opens the mode's consent. The demo server never offers the
/// mode across sessions, so no XCUITest reaches this button. Owner: voice agent.
@MainActor
final class VoiceAgentSessionsListButtonTests: XCTestCase {
  func testTheButtonOpensNothingWhileADragHoldsTheDrawer() throws {
    let gate = InspectorDrawerTapGate()
    gate.hold()
    let (navigation, window) = try show(gate: gate)
    defer { window.isHidden = true }
    try InboxScreenTests.activate("list.voiceAgentSessions", in: window)
    XCTAssertNil(navigation.sheet, "no consent sheet opens on the lift of a drag that took the drawer along")
  }

  func testTheButtonOpensTheConsentOnceTheGateLetsGo() throws {
    let gate = InspectorDrawerTapGate()
    gate.hold()
    gate.release(at: Date().addingTimeInterval(-1))
    let (navigation, window) = try show(gate: gate)
    defer { window.isHidden = true }
    try InboxScreenTests.activate("list.voiceAgentSessions", in: window)
    guard case .voiceAgentSessionsConsent = navigation.sheet else {
      return XCTFail("a tap after the drag opens the mode's consent, got \(String(describing: navigation.sheet))")
    }
  }

  /// The button alone in a window, under `gate`, for a server that offers the mode across sessions and a device that
  /// has not consented to it yet.
  private func show(gate: InspectorDrawerTapGate) throws -> (RarogNavigation, UIWindow) {
    let store = try ProjectTreeListTests.store()
    let version = #"{"version":"0.1.0","protocolVersion":3,"serverStartId":"test","companionEnabled":true,"#
      + #""companionSpeech":true,"companionSessions":true,"capabilities":["companion-sessions"]}"#
    store.dispatch(.versionProbed(try JSONDecoder().decode(VersionInfo.self, from: Data(version.utf8))))
    let owner = VoiceAgentSessionsConversation(
      backend: store, settings: store.voiceAgent, sonioxAllowed: true, microphone: DictationCenter(),
      dependencies: { keys in
        .production(
          keys: keys, audio: VoiceChatAudio(), scheduler: TaskVoiceScheduler(),
          speech: RealtimeConversation.Speech(keys: keys))
      })
    XCTAssertEqual(owner.entry, .consent, "the button leads to the consent")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    let button = VoiceAgentSessionsListButton(
      store: store, navigation: navigation, circle: ListBarCircle(diameter: 44, ground: .box)
    )
    .environment(owner)
    .environment(\.listDrawerTapGate, gate)
    InboxScreenTests.enableAccessibility()
    let host = UIHostingController(rootView: button)
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
    window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
    window.rootViewController = host
    window.makeKeyAndVisible()
    ProjectTreeListTests.spin()
    return (navigation, window)
  }
}
