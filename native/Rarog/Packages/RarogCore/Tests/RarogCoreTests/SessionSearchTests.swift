import Foundation
@testable import RarogCore
import Testing

// The session search core: match levels and field weights, folding, the order of rows with and without a query, and
// highlight ranges that never split a Character. Owner: shortcuts.

private let now = Date(timeIntervalSince1970: 1_790_000_000)

private func ago(_ minutes: Int) -> Date { now.addingTimeInterval(TimeInterval(-60 * minutes)) }

private func row(
  _ id: String, _ name: String, _ project: String, branch: String? = nil, attention: Int, activity: Date?, bar: Int
) -> SessionSearchCandidate<String> {
  SessionSearchCandidate(
    id: id, name: name, project: project, branch: branch, attention: attention, lastActivity: activity, barOrder: bar)
}

/// Tab bars of five projects. `term-o-1` is a session that runs in a terminal of the app: the terminal row carries
/// the session's name and attention. Terminals have no activity time.
private let projects: [SessionSearchCandidate<String>] = [
  row("a-parser", "Refactor parser", "atlas", branch: "main", attention: 3, activity: ago(50), bar: 0),
  row("a-zsh", "zsh", "atlas", attention: SessionSearchRanking.terminalAttention, activity: nil, bar: 1),
  row("a-htop", "htop", "atlas", attention: SessionSearchRanking.terminalAttention, activity: nil, bar: 2),
  row("h-docs", "Update docs index", "harbor", branch: "docs-index", attention: 2, activity: ago(5), bar: 3),
  row("h-review", "Review deploy notes", "harbor", branch: "main", attention: 0, activity: ago(30), bar: 4),
  row("l-vat", "Fix rounding in VAT", "ledger", branch: "vat-rounding", attention: 3, activity: ago(20), bar: 5),
  row("l-export", "Export monthly report", "ledger", branch: "main", attention: 1, activity: ago(10), bar: 6),
  row("l-lazygit", "lazygit", "ledger", attention: SessionSearchRanking.terminalAttention, activity: nil, bar: 7),
  row("term-o-1", "Fix login redirect loop", "orbit", branch: "fix-login", attention: 0, activity: ago(40), bar: 8),
  row("o-pg", "Migrate to Postgres 17", "orbit", branch: "pg-17", attention: 2, activity: ago(15), bar: 9),
  row("k-lodz", "Łódź timezone bug", "kiosk", branch: "tz-fix", attention: 3, activity: ago(60), bar: 10),
]

/// Equal scores and equal attention: the latest activity first, a terminal without one after, terminals by bar.
private let ties: [SessionSearchCandidate<String>] = [
  row("t-sh-2", "deploy.sh", "atlas", attention: SessionSearchRanking.terminalAttention, activity: nil, bar: 0),
  row("t-sh-1", "deploy.sh", "atlas", attention: SessionSearchRanking.terminalAttention, activity: nil, bar: 1),
  row("s-api", "Deploy api", "atlas", attention: 3, activity: ago(10), bar: 2),
  row("s-web", "Deploy web", "atlas", attention: 3, activity: ago(2), bar: 3),
]

/// The global order of an empty field over `projects`: attention, then the latest activity, then the bar.
private let globalEmptyOrder = [
  "h-review", "term-o-1", "l-export", "h-docs", "o-pg", "l-vat", "a-parser", "k-lodz", "a-zsh", "a-htop", "l-lazygit",
]

struct SearchCase: CustomTestStringConvertible, Sendable {
  let query: String
  let candidates: [SessionSearchCandidate<String>]
  let expected: [String]
  var testDescription: String { "\(query) → \(expected.first ?? "no match")" }
}

private let cases: [SearchCase] = [
  // The project matches both harbor sessions alike; the one waiting for the owner wins.
  SearchCase(query: "harb", candidates: projects, expected: ["h-review", "h-docs"]),
  // Terms in two fields: the project and the session name.
  SearchCase(query: "led ro", candidates: projects, expected: ["l-vat"]),
  // The session in a terminal of the app is found by its own name.
  SearchCase(query: "fix log", candidates: projects, expected: ["term-o-1"]),
  SearchCase(query: "lodz", candidates: projects, expected: ["k-lodz"]),
  // Dictation: capitals, diacritics, `Ł` and a trailing full stop.
  SearchCase(query: "Łódź.", candidates: projects, expected: ["k-lodz"]),
  // Letters in order inside "Postgres".
  SearchCase(query: "pstg", candidates: projects, expected: ["o-pg"]),
  // The same letters spread over "Migrate … Postgres": the span is too wide.
  SearchCase(query: "mgpg", candidates: projects, expected: []),
  SearchCase(query: "lazy", candidates: projects, expected: ["l-lazygit"]),
  SearchCase(query: "zzz", candidates: projects, expected: []),
  // Punctuation only is an empty query.
  SearchCase(query: ".,", candidates: projects, expected: globalEmptyOrder),
  SearchCase(query: "  ", candidates: projects, expected: globalEmptyOrder),
  // Same score: attention first (waiting, then quiet), then the branch match that weighs less.
  SearchCase(query: "fix", candidates: projects, expected: ["term-o-1", "l-vat", "k-lodz"]),
  // Same score and attention: the session with activity, then terminals without it in bar order.
  SearchCase(query: "atlas", candidates: projects, expected: ["a-parser", "a-zsh", "a-htop"]),
  SearchCase(query: "deploy", candidates: ties, expected: ["s-web", "s-api", "t-sh-2", "t-sh-1"]),
]

struct LevelCase: CustomTestStringConvertible, Sendable {
  let term: String
  let field: SessionSearchField
  let text: String
  /// `nil`: no match.
  let score: Int?
  var testDescription: String { "\(term) in \(field) \"\(text)\" → \(score.map(String.init) ?? "none")" }
}

private let levels: [LevelCase] = [
  LevelCase(term: "fix", field: .name, text: "Fix login", score: 1200),
  // The best occurrence counts: "lo" also sits inside "hello".
  LevelCase(term: "lo", field: .name, text: "hello login", score: 1000),
  LevelCase(term: "fl", field: .name, text: "fix login", score: 800),
  // Initials may skip a word.
  LevelCase(term: "frl", field: .name, text: "fix the rounding loop", score: 800),
  LevelCase(term: "ab", field: .name, text: "a-b", score: 800),
  LevelCase(term: "og", field: .name, text: "login", score: 600),
  LevelCase(term: "lgn", field: .name, text: "login", score: 300),
  // Letters in order need a term of three; one word gives no initials.
  LevelCase(term: "lg", field: .name, text: "login", score: nil),
  // The span limit for three letters is 8.
  LevelCase(term: "abc", field: .name, text: "a12345bc", score: 300),
  LevelCase(term: "abc", field: .name, text: "a123456bc", score: nil),
  // The narrowest span counts, not the first letter found.
  LevelCase(term: "abc", field: .name, text: "a1234567 a1bc", score: 300),
  LevelCase(term: "atl", field: .project, text: "atlas", score: 1200),
  LevelCase(term: "lo", field: .branch, text: "lo-fi", score: 720),
  // A word start in the branch ties exactly with a substring in the name.
  LevelCase(term: "lo", field: .branch, text: "x-lo", score: 600),
  LevelCase(term: "lo", field: .branch, text: "hello", score: 360),
  // The query loses its dot, the name keeps it: "v12" still finds "v1.2" as letters in order.
  LevelCase(term: "v1.2", field: .name, text: "release v1.2", score: 300),
]

struct HighlightCase: CustomTestStringConvertible, Sendable {
  let query: String
  let field: SessionSearchField
  let text: String
  /// The matched parts in order, as they stand in `text`.
  let parts: [String]
  var testDescription: String { "\(query) in \"\(text)\"" }
}

private let highlightCases: [HighlightCase] = [
  HighlightCase(query: "fix log", field: .name, text: "Fix login redirect loop", parts: ["Fix", "log"]),
  // Overlapping matches merge.
  HighlightCase(query: "fix fi", field: .name, text: "Fix login", parts: ["Fix"]),
  HighlightCase(query: "lodz", field: .name, text: "Łódź timezone bug", parts: ["Łódź"]),
  HighlightCase(query: "pstg", field: .name, text: "Migrate to Postgres 17", parts: ["P", "stg"]),
  // A decomposed `é` stays whole.
  HighlightCase(query: "cafe deploy", field: .name, text: "Cafe\u{301} 👩🏽‍💻 deploy", parts: ["Cafe\u{301}", "deploy"]),
  // An emoji sequence is one Character: it matches whole, and its parts do not match it.
  HighlightCase(query: "👩🏽‍💻", field: .name, text: "Cafe\u{301} 👩🏽‍💻 deploy", parts: ["👩🏽‍💻"]),
  HighlightCase(query: "abc", field: .name, text: "a👩🏽‍💻bc", parts: ["a", "bc"]),
  HighlightCase(query: "launch", field: .name, text: "🚀launch", parts: ["launch"]),
  HighlightCase(query: "led", field: .project, text: "ledger", parts: ["led"]),
]

/// A candidate with one field filled; the others hold nothing to match.
private func single(_ field: SessionSearchField, _ text: String, attention: Int = 3) -> SessionSearchCandidate<String> {
  switch field {
  case .name: row("x", text, "", attention: attention, activity: nil, bar: 0)
  case .project: row("x", "", text, attention: attention, activity: nil, bar: 0)
  case .branch: row("x", "", "", branch: text, attention: attention, activity: nil, bar: 0)
  }
}

@Suite("session search: matching and order")
struct SessionSearchTests {
  @Test("query → rows in order", arguments: cases)
  func rows(_ search: SearchCase) {
    // Reversed input: the order must not come from the input order.
    let rows = SessionSearchRanking.rank(search.candidates.reversed(), query: SessionSearchQuery(search.query))
    #expect(rows.map(\.id) == search.expected)
  }

  @Test("match level times field weight", arguments: levels)
  func level(_ level: LevelCase) {
    let rows = SessionSearchRanking.rank([single(level.field, level.text)], query: SessionSearchQuery(level.term))
    #expect(rows.first?.score == level.score)
  }

  @Test("highlights cover whole Characters of the original text", arguments: highlightCases)
  func highlight(_ highlight: HighlightCase) throws {
    let candidate = single(highlight.field, highlight.text)
    let found = try #require(SessionSearchRanking.rank([candidate], query: SessionSearchQuery(highlight.query)).first)
    let ranges = found.highlights[highlight.field] ?? []
    let original = try #require(found.candidate.text(highlight.field))
    // Compared scalar by scalar: `String ==` would call a composed and a decomposed `é` equal.
    #expect(ranges.map { Array(original[$0].unicodeScalars) } == highlight.parts.map { Array($0.unicodeScalars) })
    for range in ranges {
      #expect(original.indices.contains(range.lowerBound))
      #expect(range.upperBound == original.endIndex || original.indices.contains(range.upperBound))
    }
  }

  @Test("a part of an emoji sequence does not match the whole sequence")
  func emojiPart() {
    let rows = SessionSearchRanking.rank([single(.name, "👩🏽‍💻 deploy")], query: SessionSearchQuery("👩"))
    #expect(rows.isEmpty)
  }

  @Test("each term highlights only the field it scored in")
  func highlightPerField() throws {
    let found = try #require(SessionSearchRanking.rank(projects, query: SessionSearchQuery("led ro")).first)
    let parts = { (field: SessionSearchField) in
      (found.highlights[field] ?? []).map { String(found.candidate.text(field)![$0]) }
    }
    #expect(parts(.project) == ["led"])
    #expect(parts(.name) == ["ro"])
    #expect(parts(.branch) == [])
  }

  @Test("an empty field: the global order without visits puts who needs the owner first, the scoped one keeps the bar")
  func emptyOrders() {
    let shuffled = Array(projects.reversed())
    let global = SessionSearchRanking.ordered(shuffled, by: .recent)
    #expect(global.map(\.id) == globalEmptyOrder, "no visit: who needs the owner first")
    #expect(global.allSatisfy { $0.score == 0 && $0.highlights.isEmpty })
    #expect(SessionSearchRanking.ordered(shuffled, by: .bar).map(\.id) == projects.map(\.id))
  }

  @Test("an empty global field: visited rows first, newest visit first, whatever the attention; the rest by attention")
  func recentFirst() {
    func visited(_ id: String, _ visit: Int?, attention: Int, bar: Int) -> SessionSearchCandidate<String> {
      SessionSearchCandidate(
        id: id, name: id, project: "atlas", attention: attention, lastActivity: ago(bar), barOrder: bar, visit: visit)
    }
    let rows = [
      visited("waiting", nil, attention: 0, bar: 0),
      visited("calm-old-visit", 2, attention: 3, bar: 1),
      visited("working", nil, attention: 2, bar: 2),
      visited("calm-new-visit", 0, attention: 3, bar: 3),
      visited("unread-visit", 1, attention: 1, bar: 4),
      visited("calm", nil, attention: 3, bar: 5),
    ]
    #expect(
      SessionSearchRanking.ordered(rows, by: .recent).map(\.id)
        == ["calm-new-visit", "unread-visit", "calm-old-visit", "waiting", "working", "calm"])
    #expect(
      SessionSearchRanking.ordered(rows, by: .bar).map(\.id) == rows.map(\.id), "the scoped window ignores visits")
    #expect(
      SessionSearchRanking.rank(rows, query: SessionSearchQuery("calm")).map(\.id).first == "calm-old-visit",
      "a query ranks by the match, then attention and time, never by the visit")
  }

  @Test("attention from the row tone", arguments: [
    (StatusTone.waiting, 0), (.failed, 0), (.unread, 1), (.working, 2), (.quiet, 3), (.backgroundWait, 3)
  ])
  func attention(_ tone: StatusTone, _ expected: Int) {
    #expect(SessionSearchRanking.attention(tone) == expected)
  }
}
