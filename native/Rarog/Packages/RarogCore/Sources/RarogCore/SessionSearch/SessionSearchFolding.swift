import Foundation

// Folding for the session search: lower case, no diacritics, `ł` as `l`, one Character at a time, with a map from
// each folded Character back to the original Character it came from, so a highlight never splits a composed
// character or an emoji. Owner: shortcuts.

enum SessionSearchFolding {
  /// Characters dictation adds to a query; they drop out before the split into terms.
  static let dictationPunctuation: Set<Character> = [".", ",", "!", "?", ";", ":"]

  /// A field folded once, with the way back to the original string.
  struct Text: Sendable {
    /// Folded Characters.
    let chars: [Character]
    /// For each folded Character, the original Character it came from (its start and its end).
    let origin: [Range<String.Index>]
    /// Positions of folded Characters that start a word: a letter or digit at the start or after a character that
    /// is neither.
    let wordStarts: [Int]

    init(_ original: String) {
      var chars: [Character] = []
      var origin: [Range<String.Index>] = []
      var index = original.startIndex
      while index < original.endIndex {
        let next = original.index(after: index)
        for folded in fold(original[index]) {
          chars.append(folded)
          origin.append(index..<next)
        }
        index = next
      }
      self.chars = chars
      self.origin = origin
      wordStarts = chars.indices.filter { at in
        isWordCharacter(chars[at]) && (at == 0 || !isWordCharacter(chars[at - 1]))
      }
    }
  }

  /// The folded form of one Character; it may be empty or longer than one Character.
  static func fold(_ character: Character) -> String {
    let folded = String(character)
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .lowercased()
    // Foundation keeps the stroke of U+0142 (l with stroke): it is a letter of its own, not `l` with a mark.
    // Written as an escape because it is matching data, not text for a person.
    let stroke = "\u{0142}"
    return folded.contains(stroke) ? folded.replacingOccurrences(of: stroke, with: "l") : folded
  }

  static func isWordCharacter(_ character: Character) -> Bool {
    character.isLetter || character.isNumber
  }

  /// Folded terms of a query: punctuation from dictation out, split on whitespace, each term folded.
  static func terms(_ query: String) -> [[Character]] {
    query
      .filter { !dictationPunctuation.contains($0) }
      .split(whereSeparator: \.isWhitespace)
      .map { term in term.flatMap { Array(fold($0)) } }
      .filter { !$0.isEmpty }
  }
}
