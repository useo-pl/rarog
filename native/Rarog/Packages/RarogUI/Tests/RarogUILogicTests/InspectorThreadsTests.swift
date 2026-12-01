import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The THREADS section of a coordinator's inspector: open threads on top, closed ones after them in server order, row
// ids under the thread's prefix, a quiet line for a thread with nothing in it, the "no history" note, and no section
// for an ordinary session or when no thread has anything to show. Owner: panel.

@Suite("right panel: THREADS of a coordinator")
struct InspectorThreadsTests {
  private let utc = TimeZone(identifier: "UTC")!
  private let mockups = "https://claude.ai/artifact/AtlasMockups01"
  private let report = "https://claude.ai/artifact/ReportLayout02"
  private let pr = "https://github.com/atlas/demo/pull/42"

  private var coordinator: SessionSummary {
    Sample.session(id: "C", title: "atlas", extra: #""coordination":{"role":"coordinator","threads":2}"#)
  }

  /// An open thread `id` named `name` of coordinator `C`, with `items` (`"artifacts":[…]` and the like) in its summary.
  private func open(_ id: String, _ name: String, _ items: String = "") -> SessionSummary {
    let fields = #""coordination":{"role":"thread","name":"\#(name)","coordinatorId":"C"}"#
    return Sample.session(id: id, title: "atlas", extra: items.isEmpty ? fields : "\(fields),\(items)")
  }

  private func artifact(_ url: String, title: String = "Mockups") -> String {
    #"{"url":"\#(url)","title":"\#(title)","publishedAt":"2026-11-20T10:00:00.000Z"}"#
  }

  /// A closed thread; `artifacts` and `pullRequests` are JSON arrays.
  private func closed(
    _ name: String, state: String = "merged", closedAt: String? = "2026-11-20T11:00:00.000Z",
    history: String = "full", artifacts: String = "[]", pullRequests: String = "[]"
  ) -> ClosedThread {
    let at = closedAt.map { #""closedAt":"\#($0)","# } ?? ""
    return Sample.decode(ClosedThread.self, #"""
      {"name":"\#(name)","state":"\#(state)",\#(at)"history":"\#(history)",
       "artifacts":\#(artifacts),"pullRequests":\#(pullRequests)}
      """#)
  }

  private var pullRequest: String {
    #"[{"url":"\#(pr)","repo":"atlas/demo","number":42,"createdAt":"2026-11-21T08:00:00.000Z","title":"Report layout","state":"merged"}]"#
  }

  @Test("open threads first, then closed ones in server order (newest close first), each with state and close time")
  func order() {
    let groups = InspectorThreads.groups(
      coordinator: coordinator,
      open: [open("R", "Checkout fix", #""artifacts":[\#(artifact(report))]"#)],
      closed: [
        closed("Report layout", closedAt: "2026-11-21T09:30:00.000Z", pullRequests: pullRequest),
        closed("Widget mockups", state: "abandoned", artifacts: "[\(artifact(mockups))]"),
      ],
      timeZone: utc)
    #expect(groups.map(\.name) == ["Checkout fix", "Report layout", "Widget mockups"])
    #expect(groups.map(\.status) == [.open, .merged, .abandoned])
    #expect(groups.map(\.stateWord) == ["otwarty", "scalony", "porzucony"])
    let now = ServerTime.parse("2026-11-21T11:30:00.000Z")!
    #expect(groups.map { $0.ago(now: now) } == [nil, "2\u{00A0}h\u{00A0}temu", "1\u{00A0}d\u{00A0}temu"])
    #expect(groups[1].pullRequests.map(\.ref) == ["atlas/demo#42"])
    #expect(groups[1].pullRequests.first?.state == .merged)
    #expect(groups[2].artifacts.map(\.title) == ["Mockups"])
    #expect(groups[1].spoken(now: now) == "Wątek Report layout, scalony, zamknięty 2 godziny temu.")
  }

  /// Catches two rows with one id in the panel's lazy stack: the same page under two threads, or a thread's page
  /// that the coordinator's own Artifacts section shows too.
  @Test("row ids carry the thread's prefix and are unique in the section; the address stays as it is")
  func prefixedIds() {
    let groups = InspectorThreads.groups(
      coordinator: coordinator,
      open: [open("R", "Checkout fix", #""artifacts":[\#(artifact(mockups))]"#)],
      closed: [
        closed("Widget mockups", artifacts: "[\(artifact(mockups))]", pullRequests: pullRequest),
        closed("Widget mockups", state: "abandoned", artifacts: "[\(artifact(mockups))]"),
      ],
      timeZone: utc)
    let ids = groups.flatMap { [$0.id] + $0.artifacts.map(\.id) + $0.pullRequests.map(\.id) }
    #expect(Set(ids).count == ids.count, "unique: \(ids)")
    #expect(groups.map(\.id) == ["thread.open.R", "thread.closed.Widget mockups", "thread.closed.Widget mockups.2"])
    #expect(groups[0].artifacts.first?.id == "thread.open.R/\(mockups)")
    #expect(groups[1].pullRequests.first?.id == "thread.closed.Widget mockups/\(pr)")
    #expect(groups.allSatisfy { $0.artifacts.first?.link == URL(string: mockups) })
    #expect(groups[1].pullRequests.first?.link == URL(string: pr))
  }

  @Test("a thread with nothing in it is one quiet line while another thread has items")
  func quietLine() {
    let groups = InspectorThreads.groups(
      coordinator: coordinator, open: [open("R", "Checkout fix")],
      closed: [closed("Widget mockups", artifacts: "[\(artifact(mockups))]"), closed("Demo spike", state: "abandoned")],
      timeZone: utc)
    #expect(groups.map(\.isQuiet) == [true, false, true])
  }

  @Test("`history: none` adds the note; `partial` shows what it has without one; an unknown close has no time")
  func history() {
    let groups = InspectorThreads.groups(
      coordinator: coordinator, open: [],
      closed: [
        closed("Widget mockups", history: "partial", artifacts: "[\(artifact(mockups))]"),
        closed("Old cleanup", closedAt: nil, history: "none"),
      ],
      timeZone: utc)
    let now = ServerTime.parse("2026-11-21T11:00:00.000Z")!
    #expect(groups.map(\.noHistory) == [false, true])
    #expect(groups[0].status(now: now) == ["scalony", "1\u{00A0}d\u{00A0}temu"])
    #expect(groups[1].status(now: now) == ["scalony", "brak historii"])
    #expect(groups[1].spoken(now: now) == "Wątek Old cleanup, scalony, brak historii.")
  }

  @Test("no section for an ordinary session, a thread, or when no thread has an artifact or a pull request")
  func noSection() {
    let closedWithItems = [closed("Widget mockups", artifacts: "[\(artifact(mockups))]")]
    #expect(InspectorThreads.groups(coordinator: Sample.session(id: "S"), open: [], closed: closedWithItems).isEmpty)
    #expect(InspectorThreads.groups(coordinator: open("R", "Checkout fix"), open: [], closed: closedWithItems).isEmpty)
    #expect(InspectorThreads.groups(coordinator: nil, open: [], closed: closedWithItems).isEmpty)
    #expect(InspectorThreads.groups(
      coordinator: coordinator, open: [open("R", "Checkout fix")],
      closed: [closed("Demo spike", state: "abandoned"), closed("Old cleanup", history: "none")]
    ).isEmpty)
  }

  /// A thread whose file says merged while its session is still on the list comes both from the summaries and from
  /// the route; it is the same thread file, so it stands once, and it reads as merged, not open.
  @Test("a closed thread with the name of an open one shows once, in the open place with the closed state and time")
  func openWinsOverClosedTwin() {
    let merged = #""coordination":{"role":"thread","name":"Report layout","coordinatorId":"C","#
      + #""merge":{"state":"merged","commits":1,"files":2,"since":"2026-11-21T09:30:00.000Z"}}"#
    let live = Sample.session(id: "R", title: "atlas", extra: merged + #","artifacts":[\#(artifact(report))]"#)
    let groups = InspectorThreads.groups(
      coordinator: coordinator, open: [live],
      closed: [
        closed("Report layout", closedAt: "2026-11-21T09:30:00.000Z", artifacts: "[\(artifact(report))]"),
        closed("Demo spike", state: "abandoned"),
      ],
      timeZone: utc)
    #expect(groups.map(\.id) == ["thread.open.R", "thread.closed.Demo spike"])
    #expect(groups[0].status == .merged)
    #expect(groups[0].closedAt == ServerTime.parse("2026-11-21T09:30:00.000Z"))
    #expect(groups[0].artifacts.map(\.id) == ["thread.open.R/\(report)"], "the live summary's items")
    // Without the route's answer (no capability yet) the list's merge state still names it merged.
    let alone = InspectorThreads.groups(coordinator: coordinator, open: [live], closed: [], timeZone: utc)
    #expect(alone.map(\.status) == [.merged] && alone[0].closedAt == nil)
  }
}
