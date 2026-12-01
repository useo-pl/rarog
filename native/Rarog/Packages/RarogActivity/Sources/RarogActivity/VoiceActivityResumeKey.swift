import Foundation

// The one-time value on the asleep conversation's tile, which the Resume button carries in its address. Owner: voice
// agent.

/// The one-time value that resumes the asleep voice conversation, on its tile only
/// (``VoiceActivityAttributes/ContentState/resume``). It is a bearer right: whoever has the address resumes. So it
/// encodes as its bare text for the tile, and prints and reflects without it; nothing logs it.
public struct VoiceActivityResumeKey: Codable, Sendable, Hashable, CustomStringConvertible,
  CustomDebugStringConvertible, CustomReflectable
{
  /// The value's text, for the Resume button's address (``VoiceActivityPresentation/resumeLink``).
  public let text: String

  /// `nil` for an empty text.
  public init?(text: String) {
    guard !text.isEmpty else { return nil }
    self.text = text
  }

  public init(from decoder: any Decoder) throws {
    text = try decoder.singleValueContainer().decode(String.self)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(text)
  }

  public var description: String { "VoiceActivityResumeKey(redacted)" }
  public var debugDescription: String { description }
  public var customMirror: Mirror { Mirror(self, children: [:]) }
}
