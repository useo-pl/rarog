import Foundation
@testable import RarogCore
import Testing

// The project rows of the session search: which projects a query names, in which order, how many, and the matched
// part of the name. Only the project's name counts, and only as a whole: exact, prefix or inside. Owner: shortcuts.

private func project(_ id: String, _ name: String, _ order: Int) -> SessionSearchProjectCandidate<String> {
  SessionSearchProjectCandidate(id: id, name: name, listOrder: order)
}

/// Projects in the order of the list.
private let list = [
  project("/p/web-harbor", "web-harbor", 0),
  project("/p/harbor", "harbor", 1),
  project("/p/harbor-api", "harbor-api", 2),
  project("/p/ledger", "ledger", 3),
  project("/p/Łódź", "Łódź", 4),
]

private func ids(_ query: String, _ candidates: [SessionSearchProjectCandidate<String>] = list) -> [String] {
  SessionSearchRanking.projects(candidates, query: SessionSearchQuery(query)).map(\.id)
}

@Suite("session search: project rows")
struct SessionSearchProjectRankingTests {
  @Test("a query shorter than three characters names no project")
  func threshold() {
    #expect(ids("ha").isEmpty, "two letters")
    #expect(ids("le").isEmpty)
    #expect(ids("led") == ["/p/ledger"], "three letters")
    #expect(ids("  le. ").isEmpty, "spaces and dictation punctuation do not count")
  }

  @Test("exact name, then prefix, then inside; ties in the order of the list; at most two rows")
  func order() {
    #expect(ids("harbor") == ["/p/harbor", "/p/harbor-api"], "exact before prefix; inside cut by the cap")
    #expect(ids("harb") == ["/p/harbor", "/p/harbor-api"], "two prefixes in the list order, inside cut off")
    #expect(ids("arbor") == ["/p/web-harbor", "/p/harbor"], "only inside matches: the list order")
    let reversed = [project("/p/b", "harbor-b", 0), project("/p/a", "harbor-a", 1)]
    #expect(ids("harbor", reversed) == ["/p/b", "/p/a"], "equal level: the list order, not the name")
  }

  @Test("only the name as a whole: no initials, no scattered letters")
  func nameOnly() {
    #expect(ids("hba").isEmpty, "initials of harbor-api name no project")
    #expect(ids("hrbr").isEmpty, "letters in order name no project")
    #expect(ids("zzz").isEmpty)
  }

  @Test("case and diacritics do not count, the l with stroke counts as l")
  func folding() {
    #expect(ids("LODZ") == ["/p/Łódź"])
    #expect(ids("HARBOR-API") == ["/p/harbor-api"])
  }

  @Test("the matched part of the name, in the name's own characters")
  func highlight() throws {
    let match = try #require(
      SessionSearchRanking.projects(list, query: SessionSearchQuery("odz")).first, "the project")
    #expect(match.highlights.map { String(match.name[$0]) } == ["ódź"])
    let exact = try #require(SessionSearchRanking.projects(list, query: SessionSearchQuery("ledger")).first)
    #expect(exact.highlights.map { String(exact.name[$0]) } == ["ledger"])
  }

  @Test("words of a query are one text: the name must hold them with one space between")
  func words() {
    let spaced = [project("/p/x", "atlas site", 0), project("/p/y", "atlas-site", 1)]
    #expect(ids("atlas  site", spaced) == ["/p/x"])
  }
}
