import Foundation

// The values of the session search: the query as typed, a candidate row with its text folded once, and a ranked row
// with highlight ranges in the original strings. The matching and ordering rules live in
// `SessionSearchRanking.swift`; the window, its keys and the set of candidates live in RarogUI. Owner: shortcuts.

/// A searchable text field of a row.
public enum SessionSearchField: Sendable, Hashable, CaseIterable {
  /// The session name or the terminal label.
  case name
  /// The project name.
  case project
  /// The git branch; it weighs less than the other two.
  case branch
}

/// The query as typed. Dictation punctuation (`.,!?;:`) drops out, whitespace splits the terms, and each term is
/// folded like the fields (lower case, no diacritics, `ł` as `l`). A query of punctuation and spaces only is empty.
public struct SessionSearchQuery: Sendable, Equatable {
  /// The text as typed.
  public let text: String
  /// Folded terms; every one must match (AND).
  let terms: [[Character]]

  public init(_ text: String) {
    self.text = text
    terms = SessionSearchFolding.terms(text)
  }

  /// No term to match: the window shows its empty-field order.
  public var isEmpty: Bool { terms.isEmpty }
}

/// A row the window can find: its fields, how much it needs the owner, when this device last visited it and where it
/// stands in the tab bar. The
/// fields are folded when the candidate is built, so keep candidates across keystrokes and rebuild one only when
/// its text changes.
public struct SessionSearchCandidate<ID: Hashable & Sendable>: Sendable {
  public let id: ID
  public let name: String
  public let project: String
  public let branch: String?
  /// 0 needs the owner (waiting, failed), 1 unread result, 2 working, 3 the rest and terminals
  /// (``SessionSearchRanking/attention(_:)``, ``SessionSearchRanking/terminalAttention``). Lower comes first.
  public let attention: Int
  /// The last activity; a terminal has none and goes after rows that have one.
  public let lastActivity: Date?
  /// The position in the tab bar order (across projects in the global window). Lower comes first.
  public let barOrder: Int
  /// The place of the row in the visit order of sessions and terminals (`AppState.serverVisitOrder`, or this device's
  /// history of sessions): smaller = more recently visited, `nil` = never visited. Only the empty global field reads it.
  public let visit: Int?

  let foldedName: SessionSearchFolding.Text
  let foldedProject: SessionSearchFolding.Text
  let foldedBranch: SessionSearchFolding.Text?

  public init(
    id: ID, name: String, project: String, branch: String? = nil, attention: Int, lastActivity: Date?, barOrder: Int,
    visit: Int? = nil
  ) {
    self.id = id
    self.name = name
    self.project = project
    self.branch = branch
    self.attention = attention
    self.lastActivity = lastActivity
    self.barOrder = barOrder
    self.visit = visit
    foldedName = SessionSearchFolding.Text(name)
    foldedProject = SessionSearchFolding.Text(project)
    foldedBranch = branch.map(SessionSearchFolding.Text.init)
  }

  /// The original string of a field (`nil` for a missing branch).
  public func text(_ field: SessionSearchField) -> String? {
    switch field {
    case .name: name
    case .project: project
    case .branch: branch
    }
  }

  func folded(_ field: SessionSearchField) -> SessionSearchFolding.Text? {
    switch field {
    case .name: foldedName
    case .project: foldedProject
    case .branch: foldedBranch
    }
  }
}

/// A row of the result: the candidate, its score and the matched parts of its fields.
public struct SessionSearchMatch<ID: Hashable & Sendable>: Sendable {
  public let candidate: SessionSearchCandidate<ID>
  /// The sum over terms of the match level times the field weight in tenths (name and project 10, branch 6), so a
  /// name that starts with the term gives 1200. 0 for an empty query.
  public let score: Int
  /// Matched ranges per field, in the candidate's own string for that field (``SessionSearchCandidate/text(_:)``),
  /// sorted and merged. Every bound is a Character boundary. Empty for an empty query.
  public let highlights: [SessionSearchField: [Range<String.Index>]]

  public var id: ID { candidate.id }
}

/// The order of rows for an empty query.
public enum SessionSearchEmptyOrder: Sendable, Equatable {
  /// The global window: the visited rows first, the most recently visited first; then the rest by attention, the
  /// latest activity and the bar order.
  case recent
  /// The window scoped to a project: the bar order.
  case bar
}
