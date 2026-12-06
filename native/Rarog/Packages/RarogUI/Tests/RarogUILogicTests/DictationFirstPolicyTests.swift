@testable import RarogUI
import Testing

// The rule that switches the message field to dictation first. Owner: message field.

@Suite("message field: dictation first only on a phone without a hardware keyboard and VoiceOver")
struct DictationFirstPolicyTests {
  @Test(
    "phone, iPad, hardware keyboard, VoiceOver",
    arguments: [
      (phone: true, hardwareKeyboard: false, voiceOver: false, applies: true),
      (phone: false, hardwareKeyboard: false, voiceOver: false, applies: false),
      (phone: true, hardwareKeyboard: true, voiceOver: false, applies: false),
      (phone: true, hardwareKeyboard: false, voiceOver: true, applies: false),
      (phone: false, hardwareKeyboard: true, voiceOver: true, applies: false),
    ])
  func table(row: (phone: Bool, hardwareKeyboard: Bool, voiceOver: Bool, applies: Bool)) {
    let applies = DictationFirstPolicy.applies(
      phone: row.phone, hardwareKeyboard: row.hardwareKeyboard, voiceOver: row.voiceOver)
    #expect(applies == row.applies)
  }
}
