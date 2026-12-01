import Foundation
@testable import RarogUI
import Testing

// Prawy panel sesji na iPadzie: układ sekcji w JEDNYM przewijaniu (`InspectorPanel`). Widoku SwiftUI test logiki nie
// renderuje, więc kolejność sekcji, warunek „sekcja tylko z wierszami” i kolor linku PR-ów pilnuje strażnik źródeł;
// wygląd i drzewo dostępności sprawdza `InspectorUITests` przeciw serwerowi demo. Właściciel: panel.

@Suite("prawy panel: sekcje w jednym przewijaniu — kolejność, warunek, PULL REQUESTY w kolorze linku")
struct InspectorSectionsTests {
  static let inspector = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Sources/RarogUI/Views/Inspector")

  /// The panel, the rows it places that open an address outside the app, and the threads section of a coordinator.
  static let files = ["InspectorPanel.swift", "InspectorLinkRows.swift", "InspectorThreadsSection.swift"]
    .map { inspector.appending(path: $0) }

  /// Code of both files without `//` comments.
  static func code() throws -> String {
    try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line) }
      .joined(separator: "\n")
  }

  /// Body of type `name` from its declaration to the next type declaration or the end of the `#if` block.
  static func body(of name: String, in code: String) throws -> String {
    let start = try #require(code.range(of: "struct \(name):"), "brak `struct \(name)`")
    let rest = code[start.upperBound...]
    let end = ["\nprivate struct ", "\nstruct ", "\n#endif"]
      .compactMap { rest.range(of: $0)?.lowerBound }.min() ?? rest.endIndex
    return String(rest[..<end])
  }

  @Test("order: BACKGROUND, FINISHED, SCHEDULED TASKS, ARTIFACTS, PULL REQUESTS, THREADS, FILES; sections only with rows")
  func order() throws {
    let panel = try Self.body(of: "InspectorPanel", in: try Self.code())
    let markers = [
      "BackgroundTasksHeader(", "if !finished.isEmpty", "InspectorFinishedSection(", "if !scheduled.isEmpty",
      "InspectorScheduledSection(", "if !artifacts.isEmpty",
      "InspectorArtifactsSection(", "if !pullRequests.isEmpty", "InspectorPullRequestsSection(",
      "if !threads.isEmpty", "InspectorThreadsSection(", "InspectorFilesContainer(",
    ]
    var cursor = panel.startIndex
    for marker in markers {
      let hit = try #require(panel.range(of: marker, range: cursor..<panel.endIndex), "\(marker) nie stoi po poprzednim")
      cursor = hit.upperBound
    }
    #expect(panel.contains("PullRequestRows.rows(session?.pullRequests ?? [])"), "wiersze z podsumowania sesji")
    #expect(panel.contains("ScheduledTaskRows.rows(scheduledTasks, now: scheduleNow)"), "rows under the panel's clock")
    #expect(panel.contains("store.closedThreads.threads(sessionId)"), "closed threads from the archive store")
  }

  @Test("sekcja PR-ów ma własną kotwicę, różną od pozostałych, i identyfikatory dla testów UI")
  func anchorAndIdentifiers() throws {
    let anchors = [
      InspectorModel.backgroundAnchor, InspectorModel.finishedAnchor, InspectorModel.scheduledAnchor,
      InspectorModel.artifactsAnchor,
      InspectorModel.pullRequestsAnchor, InspectorModel.threadsAnchor, InspectorModel.changesAnchor,
    ]
    #expect(Set(anchors).count == anchors.count)
    let code = try Self.code()
    let section = try Self.body(of: "InspectorPullRequestsSection", in: code)
    #expect(section.contains(".id(InspectorModel.pullRequestsAnchor)"))
    #expect(section.contains("\"inspector.pullRequests.title\""))
    #expect(section.contains("UICopy.inspectorPullRequestsTitle"))
    let row = try Self.body(of: "PullRequestRowView", in: code)
    #expect(row.contains("\"inspector.pullRequest.\\(row.id)\""))
    let threads = try Self.body(of: "InspectorThreadsSection", in: code)
    #expect(threads.contains(".id(InspectorModel.threadsAnchor)"))
    #expect(threads.contains("\"inspector.threads.title\""))
  }

  /// Catches a threads section that draws its own copy of the artifact or PR row instead of the session's rows.
  @Test("thread items use the session's artifact and PR rows, flat under the open and the closed thread lines")
  func threadItemsReuseRows() throws {
    let section = try Self.body(of: "InspectorThreadsSection", in: try Self.code())
    let markers = ["ForEach(split.open)", "OpenThreadLineView(", "items(of: group)", "ForEach(split.closed)",
      "ClosedThreadLineView(", "items(of: group)", "ForEach(group.artifacts)", "ArtifactRowView(",
      "ForEach(group.pullRequests)", "PullRequestRowView("]
    var cursor = section.startIndex
    for marker in markers {
      let hit = try #require(section.range(of: marker, range: cursor..<section.endIndex), "\(marker) out of order")
      cursor = hit.upperBound
    }
  }

  @Test("wiersz PR jak artefakt: glif i pierwsza linia w linkInk, link systemem, cecha linku, bez linku tekst")
  func rowLooksLikeArtifact() throws {
    let row = try Self.body(of: "PullRequestRowView", in: try Self.code())
    #expect(row.contains("row.link != nil ? Palette.linkInk : Palette.muted2"), "glif w kolorze linku")
    #expect(row.contains("hovered ? Palette.text : Palette.linkInk"), "pierwsza linia w kolorze linku")
    #expect(row.contains("openURL(BrowserLinks.outside(link))"), "adres idzie do systemu")
    #expect(row.contains(".accessibilityAddTraits(.isLink)") && row.contains(".accessibilityRemoveTraits(.isButton)"))
    #expect(row.contains(".accessibilityAddTraits(.isStaticText)"), "adres spoza gramatyki to tekst")
    #expect(!row.contains(".underline"), "bez podkreślenia, jak artefakt")
  }

  @Test("merged and closed PRs fold under a disclosure button after the PRs in view, split by the model")
  func settledFold() throws {
    let code = try Self.code()
    let section = try Self.body(of: "InspectorPullRequestsSection", in: code)
    let markers = [
      "PullRequestRows.split(rows)", "ForEach(split.shown)", "if !split.folded.isEmpty", "PullRequestsSettledRow(",
      "if settledOpen", "ForEach(split.folded)",
    ]
    var cursor = section.startIndex
    for marker in markers {
      let hit = try #require(section.range(of: marker, range: cursor..<section.endIndex), "\(marker) out of order")
      cursor = hit.upperBound
    }
    let row = try Self.body(of: "PullRequestsSettledRow", in: code)
    #expect(row.contains("Button(action: toggle)"))
    #expect(row.contains(".accessibilityLabel(UICopy.pullRequestsSettledSpoken(count))"))
    #expect(row.contains(".accessibilityValue(open ? UICopy.disclosureExpanded : UICopy.disclosureCollapsed)"))
    #expect(row.contains("\"inspector.pullRequests.settled\""))
  }

  /// Catches a review mark drawn before the grey line (it would not close the line at the trailing edge) or one that
  /// shows without the model's gate on open and draft PRs.
  @Test("the GitHub state word is its own label, the rest of the line stays in muted2, the review mark closes the line")
  func stateInSecondaryLine() throws {
    let row = try Self.body(of: "PullRequestRowView", in: try Self.code())
    let markers = [
      "PullRequestStateLabel(state: state, word: word)",
      "StateLine(parts: row.status(now: now).map { StateLine.Part(text: $0, ink: Palette.muted2) })",
      "if let review = row.reviewMark, let word = row.reviewWord", "Spacer(minLength: 0)",
      "PullRequestReviewMark(review: review, word: word)",
    ]
    var cursor = row.startIndex
    for marker in markers {
      let hit = try #require(row.range(of: marker, range: cursor..<row.endIndex), "\(marker) out of order")
      cursor = hit.upperBound
    }
  }
}
