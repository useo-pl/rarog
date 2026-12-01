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

  /// Catches a merged twin left among the open threads, and a header that counts the wrong group or says "0 open".
  @Test("open threads first and closed ones after them, a merged twin among the closed; the header counts both")
  func openClosedSplit() {
    let merged = #""coordination":{"role":"thread","name":"Report layout","coordinatorId":"C","#
      + #""merge":{"state":"merged","commits":1,"files":2,"since":"2026-11-21T09:30:00.000Z"}}"#
    let twin = Sample.session(id: "M", title: "atlas", extra: merged + #","artifacts":[\#(artifact(report))]"#)
    let groups = InspectorThreads.groups(
      coordinator: coordinator,
      open: [open("R", "Checkout fix", #""artifacts":[\#(artifact(mockups))]"#), twin],
      closed: [
        closed("Report layout", closedAt: "2026-11-21T09:30:00.000Z"),
        closed("Widget mockups", state: "abandoned", artifacts: "[\(artifact(mockups))]"),
        closed("Demo spike", state: "abandoned", closedAt: nil),
      ],
      timeZone: utc)
    let split = InspectorThreads.split(groups)
    #expect(split.open.map(\.id) == ["thread.open.R"])
    #expect(split.closed.map(\.id) == ["thread.open.M", "thread.closed.Widget mockups", "thread.closed.Demo spike"])
    #expect(InspectorThreads.header(groups) == "1 otwarty · 3 zamknięte")
    #expect(InspectorThreads.header(split.closed) == "3 zamknięte", "a part whose count is 0 is left out")
    #expect(InspectorThreads.header(split.open) == "1 otwarty")
    #expect(UICopy.threadsCounts(open: 2, closed: 5, language: .en) == "2 open · 5 closed")
    #expect(UICopy.threadsCounts(open: 0, closed: 1, language: .en) == "1 closed")
    #expect(UICopy.threadsCounts(open: 2, closed: 5, language: .pl) == "2 otwarte · 5 zamkniętych")
    // The disclosure row: the count and the newest known close, which here is the twin's, not the first server row's.
    let now = ServerTime.parse("2026-11-21T11:30:00.000Z")!
    #expect(InspectorThreads.closedSummary(split.closed, now: now) == ["3", "ostatni 2\u{00A0}h\u{00A0}temu"])
    #expect(InspectorThreads.closedSummary([groups[3]], now: now) == ["1"], "no known close, no \"last\"")
    #expect(InspectorThreads.closedSpoken(split.closed, now: now)
      == "3 zamknięte wątki, ostatni zamknięty 2 godziny temu")
  }

  /// Catches a count button that says "1 artifacts", shows "0 PR", or keeps English plural rules in Polish.
  @Test("the count button of a closed thread: plurals in English and Polish, a zero part left out")
  func itemsLabel() {
    #expect(UICopy.threadItems(artifacts: 1, pullRequests: 0, language: .en) == "1 artifact")
    #expect(UICopy.threadItems(artifacts: 2, pullRequests: 1, language: .en) == "2 artifacts · 1 PR")
    #expect(UICopy.threadItems(artifacts: 0, pullRequests: 5, language: .en) == "5 PRs")
    #expect(UICopy.threadItems(artifacts: 1, pullRequests: 0, language: .pl) == "1 artefakt")
    #expect(UICopy.threadItems(artifacts: 2, pullRequests: 1, language: .pl) == "2 artefakty · 1 PR")
    #expect(UICopy.threadItems(artifacts: 5, pullRequests: 2, language: .pl) == "5 artefaktów · 2 PR-y")
    #expect(UICopy.threadItems(artifacts: 0, pullRequests: 5, language: .pl) == "5 PR-ów")
    let groups = InspectorThreads.groups(
      coordinator: coordinator, open: [],
      closed: [
        closed("Report layout", artifacts: "[\(artifact(mockups)),\(artifact(report))]", pullRequests: pullRequest),
      ],
      timeZone: utc)
    #expect(groups.first?.itemsLabel == "2 artefakty · 1 PR")
    // VoiceOver hears the words in full, not the abbreviation.
    #expect(UICopy.threadItemsSpoken(name: "Report layout", artifacts: 2, pullRequests: 1, language: .en)
      == "Items of thread Report layout: 2 artifacts, 1 pull request")
    #expect(groups.first?.itemsSpoken == "Elementy wątku Report layout: 2 artefakty, 1 pull request")
  }

  /// Catches an open thread whose dot or word drifts from its row on the session list (a ready thread that is not
  /// amber, a working one that says "open"), or whose line loses the list's clock.
  @Test("an open thread takes the list row's tone, word and clock: ready to merge, working, idle")
  func openThreadMatchesList() throws {
    let ready = Sample.session(
      id: "A", title: "atlas", state: "waiting-input",
      extra: #""coordination":{"role":"thread","name":"Report layout","coordinatorId":"C","#
        + #""merge":{"state":"ready","commits":1,"files":2,"since":"\#(Sample.iso(180))"}},"#
        + #""artifacts":[\#(artifact(report))]"#,
      activityAgo: 180)
    let working = Sample.session(
      id: "B", title: "atlas", state: "running",
      extra: #""coordination":{"role":"thread","name":"Checkout fix","coordinatorId":"C"}"#, stateAgo: 300)
    let idle = Sample.session(
      id: "D", title: "atlas", state: "waiting-input",
      extra: #""seen":true,"coordination":{"role":"thread","name":"Demo spike","coordinatorId":"C"}"#,
      activityAgo: 1500)
    let groups = InspectorThreads.groups(
      coordinator: coordinator, open: [ready, working, idle], closed: [], timeZone: utc)
    #expect(groups.map(\.status) == [.open, .open, .open])
    #expect(groups.map { $0.live?.status.tone } == [.waiting, .working, .quiet])
    for (group, session) in zip(groups, [ready, working, idle]) {
      let row = SessionRowModel(session, ordinal: nil)
      let live = try #require(group.live)
      #expect(live.status == row.status, "\(group.name)")
      #expect(group.status(now: Sample.now) == [row.status.text, row.clock(now: Sample.now)], "\(group.name)")
      #expect(group.spoken(now: Sample.now).contains(row.status.text))
    }
    #expect(groups[0].status(now: Sample.now).first == UICopy.coordinationStateReadyToMerge)
    #expect(groups[0].status(now: Sample.now).last == "3\u{00A0}min")
  }

  /// Catches an open thread whose clock keeps growing in the working tone while its session has no contact (`stale`)
  /// or the whole list comes from the cache, and whose reader sentence leaves out why the numbers stand still.
  @Test("a thread without contact freezes like its list row: still clock, the row's tone and the row's spoken part")
  func frozenThread() throws {
    let fields = #""coordination":{"role":"thread","name":"Checkout fix","coordinatorId":"C"},"#
      + #""artifacts":[\#(artifact(report))]"#
    let stale = Sample.session(id: "B", title: "atlas", state: "running", extra: #""stale":true,"# + fields, stateAgo: 300)
    let fresh = Sample.session(id: "B", title: "atlas", state: "running", extra: fields, stateAgo: 300)
    let later = Sample.now.addingTimeInterval(600)
    let cases: [(SessionSummary, Bool, String)] = [
      (stale, false, "dane mogą być nieaktualne"), (fresh, true, "stan sprzed ponownego połączenia"),
    ]
    for (session, listStale, why) in cases {
      let group = try #require(InspectorThreads.groups(
        coordinator: coordinator, open: [session], closed: [], listStale: listStale, timeZone: utc).first)
      let live = try #require(group.live)
      let row = SessionRowModel(session, ordinal: nil, listStale: listStale)
      #expect(live.frozen && row.frozen, "\(why)")
      // The tone stays the row's own, as a frozen list row keeps its dot's colour under the dim.
      #expect(live.status.tone == .working && live.status == row.status)
      let now = live.clockNow(later, frozenAt: Sample.now)
      #expect(now == Sample.now, "the clock stops at the moment contact went")
      #expect(group.status(now: now) == ["pracuje", "5\u{00A0}min"])
      #expect(group.spoken(now: now) == "Wątek Checkout fix, pracuje, od 5 minut, \(why).")
      #expect(row.spoken(now: row.clockNow(later, frozenAt: Sample.now)).hasSuffix("pracuje, od 5 minut, \(why)"))
    }
    let live = try #require(InspectorThreads.groups(
      coordinator: coordinator, open: [fresh], closed: [], timeZone: utc).first?.live)
    #expect(!live.frozen && live.clockNow(later, frozenAt: Sample.now) == later, "a live thread's clock runs")
  }

  /// Catches a closed thread's unfolded items folding by themselves when a merged thread's session leaves the list:
  /// the same thread then comes from the route under another view id.
  @Test("the item fold key of a merged thread is the same from its live card and from the closed list")
  func expansionKeySurvivesCard() throws {
    let merged = #""coordination":{"role":"thread","name":"Report layout","coordinatorId":"C","#
      + #""merge":{"state":"merged","commits":1,"files":2,"since":"2026-11-21T09:30:00.000Z"}}"#
    let twin = Sample.session(id: "M", title: "atlas", extra: merged + #","artifacts":[\#(artifact(report))]"#)
    let closedList = [
      closed("Report layout", closedAt: "2026-11-21T09:30:00.000Z", artifacts: "[\(artifact(report))]"),
      closed("Report layout", state: "abandoned", artifacts: "[\(artifact(mockups))]"),
      closed("Widget mockups", state: "abandoned", artifacts: "[\(artifact(mockups))]"),
    ]
    let before = InspectorThreads.groups(coordinator: coordinator, open: [twin], closed: closedList, timeZone: utc)
    let after = InspectorThreads.groups(coordinator: coordinator, open: [], closed: closedList, timeZone: utc)
    let card = try #require(before.first { $0.name == "Report layout" })
    let route = try #require(after.first { $0.name == "Report layout" })
    #expect(card.id != route.id, "the view identity changes with the source")
    #expect(card.expansionKey == route.expansionKey)
    let keys = after.map(\.expansionKey)
    #expect(Set(keys).count == keys.count, "a repeated name gets its own key: \(keys)")
    let widget = try #require(before.first { $0.name == "Widget mockups" })
    #expect(widget.expansionKey == after.last?.expansionKey)
  }

  /// Catches an open thread whose visible clock ("ready to merge · 3m") reaches VoiceOver without the time, or with
  /// the "closed …" words of a close.
  @Test("VoiceOver hears an open thread's clock in full words, in the list's wording")
  func spokenClock() throws {
    let ready = Sample.session(
      id: "A", title: "atlas", state: "waiting-input",
      extra: #""coordination":{"role":"thread","name":"Report layout","coordinatorId":"C","#
        + #""merge":{"state":"ready","commits":1,"files":2,"since":"\#(Sample.iso(180))"}},"#
        + #""artifacts":[\#(artifact(report))]"#,
      activityAgo: 180)
    let asking = Sample.session(
      id: "Q", title: "atlas", state: "waiting-permission",
      extra: #""coordination":{"role":"thread","name":"Checkout fix","coordinatorId":"C"}"#, activityAgo: 240)
    let groups = InspectorThreads.groups(coordinator: coordinator, open: [ready, asking], closed: [], timeZone: utc)
    #expect(groups.first?.spoken(now: Sample.now) == "Wątek Report layout, gotowy do scalenia, od 3 minut.")
    let decision = try #require(groups.last?.live)
    #expect(groups.last?.spoken(now: Sample.now) == "Wątek Checkout fix, \(decision.status.text), czeka od 4 minut.")
    #expect(groups.allSatisfy { !$0.spoken(now: Sample.now).contains("zamknięty") })
  }
}
