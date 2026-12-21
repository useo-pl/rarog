import Foundation

// The project rows of the session search: which projects a query names by their name alone, in which order and how
// many. A project row starts something new in its project (a session, a terminal), so it shows only when the query
// clearly names a project: at least three characters, held as a whole by the project's name (exactly, at its start or
// inside it), never by initials or scattered letters and never by a session's title. The window machine, which adds
// the project of a Tab scope whatever the query, lives in RarogUI. Owner: shortcuts.

/// A project the window can offer: its name as the list shows it, folded once, and its place in the list.
public struct SessionSearchProjectCandidate<ID: Hashable & Sendable>: Sendable {
  public let id: ID
  public let name: String
  /// The place of the project in the session list. Lower comes first among projects matched equally well.
  public let listOrder: Int

  let foldedName: SessionSearchFolding.Text

  public init(id: ID, name: String, listOrder: Int) {
    self.id = id
    self.name = name
    self.listOrder = listOrder
    foldedName = SessionSearchFolding.Text(name)
  }
}

/// A project the query named, with the matched part of its name.
public struct SessionSearchProjectMatch<ID: Hashable & Sendable>: Sendable {
  public let candidate: SessionSearchProjectCandidate<ID>
  public let level: SessionSearchRanking.ProjectLevel
  /// The matched part, a range in ``SessionSearchProjectCandidate/name`` at Character boundaries.
  public let highlights: [Range<String.Index>]

  public init(
    candidate: SessionSearchProjectCandidate<ID>, level: SessionSearchRanking.ProjectLevel,
    highlights: [Range<String.Index>]
  ) {
    self.candidate = candidate
    self.level = level
    self.highlights = highlights
  }

  public var id: ID { candidate.id }
  public var name: String { candidate.name }
}

extension SessionSearchRanking {
  /// How well a query names a project, best first.
  public enum ProjectLevel: Int, Sendable, Comparable {
    case exact
    case prefix
    case inside

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  /// Folded characters a query needs before it names a project: one or two letters would name half the list.
  public static let projectQueryMinimum = 3
  /// Project rows the window shows at most: the session rows stay the main result.
  public static let projectRowLimit = 2

  /// The projects the query names, best first: the exact name, then a name that starts with the query, then a name
  /// that holds it; equal levels in the order of the list; at most `limit`. The query's words count as one text with
  /// one space between them, folded like every field of the window (case, diacritics, the l with stroke, dictation
  /// punctuation). A query of fewer than ``projectQueryMinimum`` folded characters, spaces aside, names none.
  public static func projects<ID>(
    _ candidates: [SessionSearchProjectCandidate<ID>], query: SessionSearchQuery, limit: Int = projectRowLimit
  ) -> [SessionSearchProjectMatch<ID>] {
    guard query.terms.reduce(0, { $0 + $1.count }) >= projectQueryMinimum else { return [] }
    let text = Array(query.terms.joined(separator: [" "]))
    let found = candidates.enumerated().compactMap { index, candidate in
      projectMatch(candidate, text).map { (match: $0, index: index) }
    }
    return found.sorted { a, b in
      if a.match.level != b.match.level { return a.match.level < b.match.level }
      return (a.match.candidate.listOrder, a.index) < (b.match.candidate.listOrder, b.index)
    }
    .prefix(limit).map(\.match)
  }

  /// The match of the folded query in one project's name, or `nil`.
  private static func projectMatch<ID>(
    _ candidate: SessionSearchProjectCandidate<ID>, _ text: [Character]
  ) -> SessionSearchProjectMatch<ID>? {
    let name = candidate.foldedName
    let chars = name.chars
    guard !text.isEmpty, text.count <= chars.count else { return nil }
    guard let start = (0...(chars.count - text.count)).first(where: { chars[$0..<($0 + text.count)].elementsEqual(text) })
    else { return nil }
    let level: ProjectLevel = start > 0 ? .inside : text.count == chars.count ? .exact : .prefix
    let range = name.origin[start].lowerBound..<name.origin[start + text.count - 1].upperBound
    return SessionSearchProjectMatch(candidate: candidate, level: level, highlights: [range])
  }
}
