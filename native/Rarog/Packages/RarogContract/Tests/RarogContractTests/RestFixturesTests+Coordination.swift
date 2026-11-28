// `GET /api/sessions/:id/branch-diff/files`: the branch diff of a coordinator's thread decodes with its files, commits,
// base branch and head, and a broken head, base or commit rejects the whole answer, as the TypeScript schema does
// (`shared/test/rest-fixtures.test.ts`).
// Owner: coordinator (native app).
import Foundation
import RarogContract
import Testing

extension RestFixturesTests {
  @Test("branch diff: files and commits of the branch, its base branch and its head")
  func branchDiffDecodes() throws {
    let list = try Self.decode(BranchDiffFileList.self, "branch-diff.files.json")
    #expect(!list.files.isEmpty && !list.commits.isEmpty)
    #expect(list.base.branch == "main" && list.truncated == false)
    #expect(list.head == "4b8e1d6a3f9c2e7b5a0d8f1c6e3b9a2d7f4c0e5b")
    #expect(list.commits.first?.hash == "4b8e1d6")
  }

  @Test(
    "branch diff: a missing or bad head, an empty or missing base branch and broken commits reject the answer",
    arguments: [
      ("head", nil), ("head", #""4b8e1d6""#), ("head", #""4B8E1D6A3F9C2E7B5A0D8F1C6E3B9A2D7F4C0E5B""#),
      ("base", #"{"branch":""}"#), ("base", nil), ("commits", #""none""#),
      ("commits", #"[{"hash":7,"subject":"x","at":"2026-10-08T10:00:00.000Z"}]"#),
      ("commits", #"[{"hash":"4b8e1d6","at":"2026-10-08T10:00:00.000Z"}]"#),
    ] as [(String, String?)])
  func branchDiffRejects(field: String, json: String?) throws {
    let golden = try JSONSerialization.jsonObject(with: Self.body("branch-diff.files.json"))
    var body = try #require(golden as? [String: Any])
    if let json {
      body[field] = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
    } else {
      body.removeValue(forKey: field)
    }
    let data = try JSONSerialization.data(withJSONObject: body)
    #expect(throws: (any Error).self, "\(field) \(json ?? "missing")") {
      _ = try JSONDecoder().decode(BranchDiffFileList.self, from: data)
    }
  }
}
