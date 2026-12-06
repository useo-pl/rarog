#if os(iOS)
import UIKit
#endif

// The rule that switches the message field to dictation first: dictation at the cursor (`DictationAnchor`). The pure
// rule has no UIKit and is tested on macOS (`RarogUILogicTests`); the reading of the device stands below it, for iOS.
// Owner: message field.

/// The message field works dictation first only on a phone without a hardware keyboard and without VoiceOver: there
/// the person dictates and moves the cursor with a finger. An iPad, a hardware keyboard and VoiceOver keep the field
/// and its dictation as they are elsewhere (dictation at the caret the field had when the recording started).
enum DictationFirstPolicy {
  static func applies(phone: Bool, hardwareKeyboard: Bool, voiceOver: Bool) -> Bool {
    phone && !hardwareKeyboard && !voiceOver
  }
}

#if os(iOS)
extension DictationFirstPolicy {
  /// The rule for a view with this idiom now; VoiceOver is read from the system.
  @MainActor
  static func applies(idiom: UIUserInterfaceIdiom, hardwareKeyboard: Bool) -> Bool {
    applies(phone: idiom == .phone, hardwareKeyboard: hardwareKeyboard, voiceOver: UIAccessibility.isVoiceOverRunning)
  }
}
#endif
