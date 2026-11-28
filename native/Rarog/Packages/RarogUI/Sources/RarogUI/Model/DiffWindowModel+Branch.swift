import Foundation
import RarogContract
import RarogCore

// The branch changes of a coordinator's thread in the diff window: the same file sections and request queue as the
// session diff, read from the branch routes, plus the branch commits and one line about the base. Logic without
// UIKit, tested on macOS. Owner: coordination.

/// What the branch window shows above the files: the line about the base and the commits past it, newest first.
public struct BranchDiffHeader: Sendable, Equatable {
  public struct Commit: Sendable, Equatable, Identifiable {
    public let hash: String
    public let subject: String

    public var id: String { hash }
    /// The abbreviated hash git prints by default.
    public var shortHash: String { String(hash.prefix(7)) }
  }

  /// "against main, after rebase".
  public let baseLine: String
  public let commits: [Commit]

  init(_ list: BranchDiffFileList) {
    baseLine = UICopy.coordinationBranchDiffBase(list.base.branch)
    commits = list.commits.map { Commit(hash: $0.hash, subject: $0.subject) }
  }
}

extension DiffWindowModel {
  public typealias BranchListFetch = (_ sessionId: String) async -> DiffFetchOutcome<BranchDiffFileList>

  /// The pump of ``run(list:file:)`` on the branch routes: each list that arrives also sets ``branch``; a failed one
  /// leaves the last known branch part, as it leaves the last known files.
  public func run(branchList: @escaping BranchListFetch, file: FileFetch) async {
    await run(list: { @MainActor [weak self] sessionId in
      let outcome = await branchList(sessionId)
      guard case let .loaded(list) = outcome else { return Self.files(of: outcome) }
      if !Task.isCancelled { self?.branch = BranchDiffHeader(list) }
      return .loaded(DiffFileList(files: list.files, truncated: list.truncated))
    }, file: file)
  }

  /// The failure of a branch list as the failure of a file list (the window says the same sentence).
  private static func files(of outcome: DiffFetchOutcome<BranchDiffFileList>) -> DiffFetchOutcome<DiffFileList> {
    switch outcome {
    case let .loaded(list): .loaded(DiffFileList(files: list.files, truncated: list.truncated))
    case let .refused(refusal): .refused(refusal)
    case .offline: .offline
    case .timedOut: .timedOut
    case .failed: .failed
    case .loggedOut: .loggedOut
    }
  }
}
