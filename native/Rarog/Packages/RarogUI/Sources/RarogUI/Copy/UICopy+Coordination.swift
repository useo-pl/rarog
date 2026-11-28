import Foundation

// Texts of the project coordinator and its threads: the list element, the header tags, the ready and merged cards,
// the branch changes sheet, New Session, the armed close of the coordinator's tab, and the empty coordinator
// conversation with its message field. The Inbox's armed Merge says
// `UICopy.confirmQuestion`. Owner: coordination.
extension UICopy {
  // MARK: List and header

  /// The header tag of a coordinator session; "coordinator · 5 threads" joins it with `coordinationThreadCount`.
  public static var coordinationTagCoordinator: String { L("coordination.tag.coordinator") }
  public static var coordinationTagThread: String { L("coordination.tag.thread") }
  /// The number of a coordinator's threads: "5 threads".
  public static func coordinationThreadCount(_ count: Int) -> String { L("coordination.threadCount", count) }
  /// The chevron of a collapsed coordinator for VoiceOver: "Show 5 threads".
  public static func coordinationChevronShow(_ count: Int) -> String { L("coordination.chevron.show", count) }
  /// The chevron of an expanded coordinator for VoiceOver.
  public static var coordinationChevronHide: String { L("coordination.chevron.hide") }

  // MARK: Line of state dots of a collapsed coordinator

  /// "2 failed": threads stopped on an error or a plan limit.
  public static func coordinationDotsFailed(_ count: Int) -> String { L("coordination.dots.failed", count) }
  /// "2 waiting": threads waiting for the owner.
  public static func coordinationDotsWaiting(_ count: Int) -> String { L("coordination.dots.waiting", count) }
  /// "2 done": threads with an unread result.
  public static func coordinationDotsDone(_ count: Int) -> String { L("coordination.dots.done", count) }
  /// "2 working": threads at work or being merged.
  public static func coordinationDotsWorking(_ count: Int) -> String { L("coordination.dots.working", count) }
  /// "2 idle": threads read and idle, or merged.
  public static func coordinationDotsIdle(_ count: Int) -> String { L("coordination.dots.idle", count) }

  // MARK: Thread state words

  public static var coordinationStateReadyToMerge: String { L("coordination.state.readyToMerge") }
  public static var coordinationStateMerging: String { L("coordination.state.merging") }
  public static var coordinationStateMerged: String { L("coordination.state.merged") }

  // MARK: Ready to merge card

  public static var coordinationReadyCardEyebrow: String { L("coordination.readyCard.eyebrow") }
  /// "3 commits, 6 files. Checks passed."
  public static func coordinationReadyCardDetail(commits: Int, files: Int) -> String {
    L("coordination.readyCard.detail", commits, files)
  }

  public static var coordinationShowChanges: String { L("coordination.showChanges") }
  public static var coordinationMerge: String { L("coordination.merge") }
  /// The result line after a Merge the coordinator ended without merging.
  public static var coordinationOutcomeNotMerged: String { L("coordination.outcome.notMerged") }
  /// The result line after tapping a muted Merge: the coordinator waits on a permission.
  public static var coordinationMergeBlockedPermission: String { L("coordination.mergeBlocked.permission") }
  /// The result line after tapping a muted Merge: the coordinator waits on a question.
  public static var coordinationMergeBlockedQuestion: String { L("coordination.mergeBlocked.question") }
  /// The result line after tapping a muted Merge: the coordinator's turn was interrupted.
  public static var coordinationMergeBlockedInterrupted: String { L("coordination.mergeBlocked.interrupted") }

  // MARK: Merged card

  public static var coordinationMergedCardEyebrow: String { L("coordination.mergedCard.eyebrow") }
  public static var coordinationMergedCardBody: String { L("coordination.mergedCard.body") }
  public static var coordinationMergedCardRemove: String { L("coordination.mergedCard.remove") }

  // MARK: Branch changes sheet

  /// "against main, after rebase"; `base` is the base branch name.
  public static func coordinationBranchDiffBase(_ base: String) -> String { L("coordination.branchDiff.base", base) }
  public static var coordinationBranchDiffCommitsTitle: String { L("coordination.branchDiff.commitsTitle") }

  // MARK: New Session and the tab

  public static var coordinationNewSessionToggle: String { L("coordination.newSession.toggle") }
  public static var coordinationNewSessionToggleNote: String { L("coordination.newSession.toggleNote") }
  /// The line for a project that already has a coordinator; `project` is the project name.
  public static func coordinationNewSessionExisting(_ project: String) -> String {
    L("coordination.newSession.existing", project)
  }

  /// The armed close of the coordinator's tab.
  public static var coordinationCloseArmed: String { L("coordination.closeArmed") }

  // MARK: Coordinator conversation

  /// The sentence of an empty coordinator conversation, where an ordinary session says what to tell the agent.
  public static var coordinationEmptyTranscript: String { L("coordination.emptyTranscript") }
  /// The message field of a coordinator session: placeholder and VoiceOver label.
  public static var coordinationComposerPlaceholder: String { L("coordination.composerPlaceholder") }
}
