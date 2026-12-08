import Foundation

// The session search: which candidates a query matches, how well, where, and in which order the rows stand; for an
// empty query, the order of the global and of the scoped window. Pure functions over prepared candidates; the window
// machine (selection, keys, the row on screen) lives in RarogUI. Owner: shortcuts.

public enum SessionSearchRanking {
  /// The attention of a terminal row: it never waits for the owner by itself.
  public static let terminalAttention = 3

  /// The attention of a session row from its tone: waiting and failed 0, unread result 1, working 2, the calm
  /// tones 3.
  public static func attention(_ tone: StatusTone) -> Int {
    switch tone {
    case .waiting, .failed: 0
    case .unread: 1
    case .working: 2
    case .quiet, .backgroundWait: 3
    }
  }

  /// Rows matching the query, best first: score, then attention, then the latest activity (none goes after), then
  /// the bar order. Every term must match some field. The visit history never counts here. An empty query matches
  /// every candidate with score 0 in attention order; the window shows an empty field with ``ordered(_:by:)``.
  public static func rank<ID>(
    _ candidates: [SessionSearchCandidate<ID>], query: SessionSearchQuery
  ) -> [SessionSearchMatch<ID>] {
    var found: [(row: SessionSearchMatch<ID>, index: Int)] = []
    for (index, candidate) in candidates.enumerated() {
      if let row = match(candidate, query.terms) { found.append((row, index)) }
    }
    return found.sorted { a, b in
      if a.row.score != b.row.score { return a.row.score > b.row.score }
      return attentionFirst(a.row.candidate, a.index, b.row.candidate, b.index)
    }.map(\.row)
  }

  /// Every candidate in the order of an empty query, without highlights.
  public static func ordered<ID>(
    _ candidates: [SessionSearchCandidate<ID>], by order: SessionSearchEmptyOrder
  ) -> [SessionSearchMatch<ID>] {
    let indexed = Array(candidates.enumerated())
    let sorted: [(offset: Int, element: SessionSearchCandidate<ID>)] =
      switch order {
      case .recent: indexed.sorted { recentFirst($0.element, $0.offset, $1.element, $1.offset) }
      case .bar: indexed.sorted { ($0.element.barOrder, $0.offset) < ($1.element.barOrder, $1.offset) }
      }
    return sorted.map { SessionSearchMatch(candidate: $0.element, score: 0, highlights: [:]) }
  }

  /// A visited row before one never visited, the more recent visit first; between two rows without a visit
  /// ``attentionFirst(_:_:_:_:)``.
  private static func recentFirst<ID>(
    _ a: SessionSearchCandidate<ID>, _ aIndex: Int, _ b: SessionSearchCandidate<ID>, _ bIndex: Int
  ) -> Bool {
    switch (a.visit, b.visit) {
    case let (aVisit?, bVisit?) where aVisit != bVisit: return aVisit < bVisit
    case (.some, nil): return true
    case (nil, .some): return false
    default: return attentionFirst(a, aIndex, b, bIndex)
    }
  }

  /// Attention, then the latest activity (a row without one after a row with one), then the bar order, then the
  /// input position, so the order is total.
  private static func attentionFirst<ID>(
    _ a: SessionSearchCandidate<ID>, _ aIndex: Int, _ b: SessionSearchCandidate<ID>, _ bIndex: Int
  ) -> Bool {
    if a.attention != b.attention { return a.attention < b.attention }
    switch (a.lastActivity, b.lastActivity) {
    case let (aTime?, bTime?) where aTime != bTime: return aTime > bTime
    case (.some, nil): return true
    case (nil, .some): return false
    default: break
    }
    return (a.barOrder, aIndex) < (b.barOrder, bIndex)
  }

  // MARK: - Matching

  /// Match levels from the best: the field starts with the term, a word starts with it, the term is the initials
  /// of words, the term stands inside a word, the letters of the term stand in order close together.
  enum Level: Int {
    case fieldStart = 120
    case wordStart = 100
    case initials = 80
    case substring = 60
    case inOrder = 30
  }

  /// Field weight in tenths.
  static func weight(_ field: SessionSearchField) -> Int {
    switch field {
    case .name, .project: 10
    case .branch: 6
    }
  }

  /// A matched term in one field: its level and the folded positions it covers.
  struct FieldMatch {
    let level: Level
    let positions: [Range<Int>]
  }

  /// The row for a candidate, or `nil` when a term matches no field. Each term takes its best field; on an equal
  /// score the earlier field (name, project, branch) wins.
  static func match<ID>(_ candidate: SessionSearchCandidate<ID>, _ terms: [[Character]]) -> SessionSearchMatch<ID>? {
    var score = 0
    var folded: [SessionSearchField: [Range<Int>]] = [:]
    for term in terms {
      var best: (field: SessionSearchField, score: Int, positions: [Range<Int>])?
      for field in SessionSearchField.allCases {
        guard let text = candidate.folded(field), let found = match(term, in: text) else { continue }
        let fieldScore = found.level.rawValue * weight(field)
        if fieldScore > best?.score ?? 0 { best = (field, fieldScore, found.positions) }
      }
      guard let best else { return nil }
      score += best.score
      folded[best.field, default: []] += best.positions
    }
    var highlights: [SessionSearchField: [Range<String.Index>]] = [:]
    for (field, positions) in folded {
      guard let text = candidate.folded(field) else { continue }
      // A folded range covers every original Character it touches.
      let original = positions.map { text.origin[$0.lowerBound].lowerBound..<text.origin[$0.upperBound - 1].upperBound }
      highlights[field] = merged(original)
    }
    return SessionSearchMatch(candidate: candidate, score: score, highlights: highlights)
  }

  /// The best match of one term in one folded field.
  static func match(_ term: [Character], in text: SessionSearchFolding.Text) -> FieldMatch? {
    let chars = text.chars
    let count = term.count
    guard count > 0, count <= chars.count else { return nil }

    // Contiguous occurrences: the field start, then a word start, else the first one inside a word.
    var inside: Int?
    var wordStart: Int?
    for start in 0...(chars.count - count) where chars[start] == term[0] {
      guard chars[start..<(start + count)].elementsEqual(term) else { continue }
      if start == 0 { return FieldMatch(level: .fieldStart, positions: [0..<count]) }
      if wordStart == nil, isWordStart(start, chars) { wordStart = start }
      if inside == nil { inside = start }
    }
    if let wordStart { return FieldMatch(level: .wordStart, positions: [wordStart..<(wordStart + count)]) }
    if count >= 2, let initials = initials(term, text) {
      return FieldMatch(level: .initials, positions: initials.map { $0..<($0 + 1) })
    }
    if let inside { return FieldMatch(level: .substring, positions: [inside..<(inside + count)]) }
    if count >= 3, let letters = inOrder(term, chars) {
      return FieldMatch(level: .inOrder, positions: runs(letters))
    }
    return nil
  }

  private static func isWordStart(_ at: Int, _ chars: [Character]) -> Bool {
    SessionSearchFolding.isWordCharacter(chars[at])
      && (at == 0 || !SessionSearchFolding.isWordCharacter(chars[at - 1]))
  }

  /// Each letter of the term starts a word, in order; words in between may be skipped. Greedy: each letter takes
  /// the first word start after the previous one.
  private static func initials(_ term: [Character], _ text: SessionSearchFolding.Text) -> [Int]? {
    var positions: [Int] = []
    var next = 0
    for start in text.wordStarts where next < term.count && text.chars[start] == term[next] {
      positions.append(start)
      next += 1
    }
    return next == term.count ? positions : nil
  }

  /// The letters of the term in order with the narrowest span, if it is at most twice the term plus two.
  private static func inOrder(_ term: [Character], _ chars: [Character]) -> [Int]? {
    let limit = 2 * term.count + 2
    var best: [Int]?
    for start in chars.indices where chars[start] == term[0] {
      var positions = [start]
      var at = start + 1
      while positions.count < term.count, at < chars.count, at - start < limit {
        if chars[at] == term[positions.count] { positions.append(at) }
        at += 1
      }
      guard positions.count == term.count else { continue }
      let span = positions[positions.count - 1] - start + 1
      if span <= limit, span < (best.map { $0[$0.count - 1] - $0[0] + 1 } ?? Int.max) { best = positions }
    }
    return best
  }

  /// Sorted positions as runs of neighbours.
  private static func runs(_ positions: [Int]) -> [Range<Int>] {
    var result: [Range<Int>] = []
    for position in positions {
      if let last = result.last, last.upperBound == position {
        result[result.count - 1] = last.lowerBound..<(position + 1)
      } else {
        result.append(position..<(position + 1))
      }
    }
    return result
  }

  /// Ranges sorted, with overlapping and touching ones joined.
  private static func merged(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
    var result: [Range<String.Index>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
      if let last = result.last, range.lowerBound <= last.upperBound {
        result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
      } else {
        result.append(range)
      }
    }
    return result
  }
}
