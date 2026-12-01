import Foundation
import RarogContract

// The branch diff of a coordinator's thread: the files and commits of the thread's branch against the branch of the
// project's main checkout (`GET /api/sessions/<id>/branch-diff/files`) and the patch of one of its files
// (`GET /api/sessions/<id>/branch-diff/file?path=`). Both are reads, so they skip the mutation gate; they refuse with
// the codes of the session diff routes. A server without the capability `coordination` has no such routes, so the
// app does not call them there. The closed threads of a coordinator's project (`GET /api/sessions/<id>/closed-threads`)
// are a read too, called only on a server with the capability `closed-threads`. Owner: coordination (native app).
extension RarogClient {
  /// `GET /api/sessions/<id>/branch-diff/files` → what the thread's branch changes, its commits past the base, the
  /// base branch and the head the list shows.
  public func branchDiffFiles(sessionId: String) async throws(TransportError) -> BranchDiffFileList {
    let path = Self.branchDiffFilesRoute(sessionId: sessionId)
    let response = try await perform(.get(path))
    return try decodeCatalog(BranchDiffFileList.self, from: response.body, path: path)
  }

  /// `GET /api/sessions/<id>/branch-diff/file?path=…` → the patch of one file of the branch list. Refusals with the
  /// code: 400 `bad-path` (the path's shape), 404 `diff-file-not-found` (not on the list of the branch's current
  /// range: the branch moved), 503 `git-failed`.
  public func branchDiffFile(sessionId: String, path: String) async throws(TransportError) -> DiffFilePatch {
    let response = try await perform(.get(Self.branchDiffFileRoute(sessionId: sessionId, path: path)))
    // The file path does not go into the error description: that one reaches the diagnostic log.
    return try decodeCatalog(
      DiffFilePatch.self, from: response.body, path: "/api/sessions/\(Self.segment(sessionId))/branch-diff/file")
  }

  /// `GET /api/sessions/<id>/closed-threads` → the closed threads of the session's project, newest close first, with
  /// their artifacts and pull requests. An unknown session is 404 `session-not-found`.
  public func closedThreads(sessionId: String) async throws(TransportError) -> ClosedThreadsResponse {
    let path = "/api/sessions/\(Self.segment(sessionId))/closed-threads"
    let response = try await perform(.get(path))
    return try decodeCatalog(ClosedThreadsResponse.self, from: response.body, path: path)
  }

  static func branchDiffFilesRoute(sessionId: String) -> String {
    "/api/sessions/\(segment(sessionId))/branch-diff/files"
  }

  /// The path is encoded like the session diff's file path (``diffFileRoute(sessionId:path:)``): the server reads a
  /// plus in a query as a space.
  static func branchDiffFileRoute(sessionId: String, path: String) -> String {
    "/api/sessions/\(segment(sessionId))/branch-diff/file?path=\(segment(path))"
  }
}
