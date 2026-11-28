import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The branch changes of a coordinator's thread in the diff window: the same file sections as the session diff, plus
// the branch commits and the line about the base. Owner: coordination.

@MainActor
private final class FakeBranchServer {
  private(set) var calls: [String] = []
  var list: DiffFetchOutcome<BranchDiffFileList>

  init(_ json: String) {
    list = .loaded(Sample.decode(BranchDiffFileList.self, json))
  }

  func fetchList(_ sessionId: String) async -> DiffFetchOutcome<BranchDiffFileList> {
    calls.append("list:\(sessionId)")
    return list
  }

  func fetchFile(_ sessionId: String, _ path: String) async -> DiffFetchOutcome<DiffFilePatch> {
    calls.append("file:\(path)")
    return .loaded(DiffFilePatch(path: path, patch: "diff --git a/\(path) b/\(path)\n@@ -1 +1 @@\n+new\n", truncated: false))
  }
}

private let head = String(repeating: "a", count: 40)

private let ready = #"""
  {"files":[{"path":"cart/total.ts","status":"M","linesAdded":4,"linesDeleted":1},
            {"path":"cart/total.test.ts","status":"A","linesAdded":20,"linesDeleted":0}],
   "truncated":false,
   "commits":[{"hash":"\#(String(repeating: "c", count: 40))","subject":"Add the coupon removal test","at":"2026-10-03T08:00:00.000Z"},
              {"hash":"\#(String(repeating: "b", count: 40))","subject":"Recalculate the discount","at":"2026-10-03T07:50:00.000Z"}],
   "base":{"branch":"main"},"head":"\#(head)"}
  """#

@MainActor
@Suite("diff window: the branch changes of a thread")
struct DiffWindowModelBranchTests {
  private func until(_ what: String, _ condition: () -> Bool) async {
    for _ in 0..<20_000 where !condition() { await Task.yield() }
    #expect(condition(), "\(what)")
  }

  @Test("the branch list: file sections, the commits newest first and the base line")
  func commitsAndBase() async throws {
    let server = FakeBranchServer(ready)
    let model = DiffWindowModel(sessionId: "t1", focus: nil)
    let pump = Task { await model.run(branchList: server.fetchList, file: server.fetchFile) }
    defer { pump.cancel() }
    #expect(model.branch == nil)
    await until("list") { model.idle && model.phase == .loaded }
    #expect(server.calls == ["list:t1"])
    #expect(model.sections.map(\.path) == ["cart/total.ts", "cart/total.test.ts"])
    let branch = try #require(model.branch)
    #expect(branch.baseLine == UICopy.coordinationBranchDiffBase("main"))
    #expect(branch.commits.map(\.subject) == ["Add the coupon removal test", "Recalculate the discount"])
    #expect(branch.commits.map(\.shortHash) == ["ccccccc", "bbbbbbb"])
    // A file of the branch opens through the branch route the window was given.
    model.toggle("cart/total.ts")
    await until("patch") { model.idle }
    #expect(server.calls == ["list:t1", "file:cart/total.ts"])
  }

  @Test("a merged thread on a deleted branch: no files and no commits (0/0), the base line still stands")
  func deletedBranch() async throws {
    let server = FakeBranchServer(#"{"files":[],"truncated":false,"commits":[],"base":{"branch":"main"},"head":"\#(head)"}"#)
    let model = DiffWindowModel(sessionId: "t1", focus: nil)
    let pump = Task { await model.run(branchList: server.fetchList, file: server.fetchFile) }
    defer { pump.cancel() }
    await until("list") { model.idle && model.phase == .loaded }
    #expect(model.fileCount == 0 && model.sections.isEmpty)
    let branch = try #require(model.branch)
    #expect(branch.commits.isEmpty)
    #expect(branch.baseLine == UICopy.coordinationBranchDiffBase("main"))
  }

  @Test("a failed branch list: the window's failure, no branch part")
  func failed() async {
    let server = FakeBranchServer(ready)
    server.list = .offline
    let model = DiffWindowModel(sessionId: "t1", focus: nil)
    let pump = Task { await model.run(branchList: server.fetchList, file: server.fetchFile) }
    defer { pump.cancel() }
    await until("failure") { model.idle && model.phase != .loading }
    #expect(model.phase == .failed(UICopy.serverSilent))
    #expect(model.branch == nil)
  }

  @Test("Show Changes opens the diff window of the branch, from the top; the session diff stays the session's")
  func request() throws {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.openBranchDiff(sessionId: "t1")
    guard case let .diff(branch)? = navigation.sheet else { throw CancellationError() }
    #expect(branch.sessionId == "t1" && branch.branch && branch.path == nil)
    navigation.openDiff(sessionId: "t1", path: "a.ts")
    guard case let .diff(session)? = navigation.sheet else { throw CancellationError() }
    #expect(!session.branch && session.path == "a.ts")
  }

  @Test("the session diff has no branch part")
  func sessionDiff() async {
    let model = DiffWindowModel(sessionId: "s1", focus: nil)
    let pump = Task {
      await model.run(
        list: { _ in .loaded(DiffFileList(files: [], truncated: false)) },
        file: { _, path in .loaded(DiffFilePatch(path: path, patch: "", truncated: false)) })
    }
    defer { pump.cancel() }
    await until("list") { model.idle && model.phase == .loaded }
    #expect(model.branch == nil)
  }
}
