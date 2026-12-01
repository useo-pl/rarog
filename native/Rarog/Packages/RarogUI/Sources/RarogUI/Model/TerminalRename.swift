import Foundation
import RarogTransport

// Renaming a terminal from the terminals menu of a project card: the field's rules and what Return sends. The rules
// mirror the server's (`TerminalName`); the view (`Views/List/TreeTerminalsRow`) only draws. Owner: list and terminal.

/// Rules of the terminal rename field and of its save.
public enum TerminalRename {
  /// Longest name the field takes, in Unicode scalars like the server (`TerminalName.maxChars`).
  public static var limit: Int { TerminalName.maxChars }

  /// How the counter under the field counts: Unicode scalars, as the server does.
  public static func count(_ text: String) -> Int { text.unicodeScalars.count }

  /// What the field keeps of the name it starts with.
  public static func fieldText(_ text: String) -> String { TerminalName.fitted(text) }

  /// A keystroke or paste of `replacement` over `range` (UTF-16, as UIKit gives it) of `text`. The text around the
  /// range stays whole; the replacement loses its control characters and keeps only what fits in the room left, so a
  /// full field refuses a character typed anywhere. Returns the new text and the caret after the inserted part.
  public static func edit(
    _ text: String, replacing range: NSRange, with replacement: String
  ) -> (text: String, caret: Int) {
    let source = text as NSString
    let start = min(max(range.location, 0), source.length)
    let end = min(max(start + range.length, start), source.length)
    let prefix = source.substring(to: start)
    let suffix = source.substring(from: end)
    let room = max(0, limit - count(prefix) - count(suffix))
    let inserted = TerminalName.fitted(replacement, room: room)
    return (prefix + inserted + suffix, prefix.utf16.count + inserted.utf16.count)
  }

  /// Outcome of Return in the field.
  public enum Save: Sendable, Equatable {
    /// The name the terminal already has (also empty when it has none): nothing goes out.
    case cancel
    /// The name to store; `nil` clears it.
    case send(name: String?)
  }

  /// Return: the draft in its wire form (trimmed; empty is `nil`). Equal to `current`, the name the terminal has
  /// (`nil` = none), cancels; empty with a name set clears it.
  public static func save(_ draft: String, current: String?) -> Save {
    let name = TerminalName.wire(draft)
    guard name != TerminalName.wire(current) else { return .cancel }
    return .send(name: name)
  }
}
