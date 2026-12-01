import Foundation
@testable import RarogUI
import Testing

// The discussed session of the voice conversation across sessions and its pick-up, without the conversation
// (`VoiceAgentDiscussion`): a pointing armed only by a call that no cut overtook, one pick-up per read, a cut that uses
// the pointing up, a new read that gives a session its pick-up again. The host's use of it:
// `VoiceAgentSessionsHostTests+Discussion.swift`. All data is synthetic. Owner: voice agent.

private let alpha = VoiceAgentDiscussed(sessionId: "id-a", handle: "s1", project: "orbit", name: "Alpha")
private let birch = VoiceAgentDiscussed(sessionId: "id-b", handle: "s2", project: "willow", name: "Birch")

@Suite("voice conversation across sessions: the discussed session and its pick-up")
struct VoiceAgentDiscussionTests {
  // Catches: a pointing that never arms, or a whole answer that names no session.
  @Test("a pointing, then an answer played whole: that session is picked up, once")
  func pointThenWhole() {
    var discussion = VoiceAgentDiscussion()
    discussion.read(["id-a"])
    discussion.point(alpha, since: discussion.cuts)
    #expect(discussion.session == alpha)
    #expect(discussion.playedWhole() == alpha)
    #expect(discussion.playedWhole() == nil, "the pointing is used")
    #expect(discussion.session == alpha, "the session stays the discussed one")
  }

  // Catches: a cleared pointing that still picks up the session read before.
  @Test("a read that points at no session clears the discussed one: an answer played whole picks up nothing")
  func clearedPicksUpNothing() {
    var discussion = VoiceAgentDiscussion()
    discussion.point(alpha, since: discussion.cuts)
    discussion.read(["id-a", "id-b"])
    discussion.point(nil, since: discussion.cuts)
    #expect(discussion.session == nil)
    #expect(discussion.playedWhole() == nil)
  }

  // Catches: a cut that leaves the pointing armed, so the next whole answer picks up a result nobody heard about.
  @Test("a cut uses the pointing up: the next answer played whole picks up nothing until the session is pointed at")
  func cutUsesThePointingUp() {
    var discussion = VoiceAgentDiscussion()
    discussion.read(["id-a"])
    discussion.point(alpha, since: discussion.cuts)
    discussion.cut()
    #expect(discussion.playedWhole() == nil)
    #expect(discussion.session == alpha, "the bar still names the session")
    discussion.point(alpha, since: discussion.cuts)
    #expect(discussion.playedWhole() == alpha, "pointed at again, the read is still not picked up")
  }

  // Catches: a call overtaken by speech that names its session, or that returns late and replaces the pointing of a
  // call made after the speech, so the answer about that one picks up nothing.
  @Test("a cut between the start and the return of the pointing call: the call points at nothing")
  func cutDuringTheCall() {
    var discussion = VoiceAgentDiscussion()
    let start = discussion.cuts
    discussion.cut()
    discussion.point(alpha, since: start)
    #expect(discussion.session == nil)
    discussion.read(["id-b"])
    discussion.point(birch, since: discussion.cuts)
    discussion.point(alpha, since: start)
    #expect(discussion.session == birch)
    #expect(discussion.playedWhole() == birch)
  }

  // Catches: a second pick-up of the same read, and a newer read that never gets one.
  @Test("one pick-up per read: pointed at again without a new read nothing; after a new read again")
  func onePickUpPerRead() {
    var discussion = VoiceAgentDiscussion()
    discussion.read(["id-a"])
    discussion.point(alpha, since: discussion.cuts)
    #expect(discussion.playedWhole() == alpha)
    discussion.point(alpha, since: discussion.cuts)
    #expect(discussion.playedWhole() == nil, "the same read")
    discussion.read(["id-a", "id-b"])
    discussion.point(nil, since: discussion.cuts)
    discussion.point(alpha, since: discussion.cuts)
    #expect(discussion.playedWhole() == alpha, "a read of several sessions is a new read of each")
  }

  // Catches: the pick-up of the session pointed at before, after the pointing moved on.
  @Test("a pointing that moves on picks up the newer session only")
  func movesOn() {
    var discussion = VoiceAgentDiscussion()
    discussion.read(["id-a", "id-b"])
    discussion.point(alpha, since: discussion.cuts)
    discussion.point(birch, since: discussion.cuts)
    #expect(discussion.playedWhole() == birch)
    #expect(discussion.playedWhole() == nil)
  }
}

private let notes = VoiceAgentDiscussed(sessionId: "id-x", handle: "s1", project: "atlas", name: "Release notes")
private let docs = VoiceAgentDiscussed(sessionId: "id-y", handle: "s2", project: "atlas", name: "Docs")
private let build = VoiceAgentDiscussed(sessionId: "id-z", handle: "s3", project: "demo", name: "Build")

/// The voice loop's report on `session` as the host makes it: shown when its order went out, then heard.
private func reportHeard(_ discussion: inout VoiceAgentDiscussion, _ session: VoiceAgentDiscussed) {
  discussion.show(session)
  discussion.read([session.sessionId])
}

@Suite("voice conversation across sessions: the session of the last report")
struct VoiceAgentDiscussionReportTests {
  // Catches a report that leaves no trace, and one that a tool's pointing at the reported session itself (the show of
  // its prompt) or speech lifts.
  @Test("a heard report stays the reported session through a pointing at it, a cut and an overtaken pointing")
  func reportStays() {
    var discussion = VoiceAgentDiscussion()
    discussion.show(notes)
    #expect(discussion.reported == notes)
    discussion.read([notes.sessionId])
    #expect(discussion.reported == notes, "the report was heard")
    discussion.point(notes, since: discussion.cuts)
    discussion.cut()
    let start = discussion.cuts
    discussion.cut()
    discussion.point(build, since: start)
    #expect(discussion.reported == notes)
    #expect(discussion.session == notes)
  }

  // Catches a reported session that a later tool pointing or read does not lift.
  @Test(
    "a tool's pointing at another session or at none, or a read, lifts the reported session",
    arguments: ["another session", "none", "read of the reported one", "read of several"])
  func toolLifts(_ pointing: String) {
    var discussion = VoiceAgentDiscussion()
    reportHeard(&discussion, notes)
    switch pointing {
    case "another session":
      discussion.point(build, since: discussion.cuts)
    case "none":
      discussion.point(nil, since: discussion.cuts)
    case "read of the reported one":
      discussion.read([notes.sessionId])
      discussion.point(notes, since: discussion.cuts)
    default:
      discussion.read([docs.sessionId, build.sessionId])
      discussion.point(nil, since: discussion.cuts)
    }
    #expect(discussion.reported == nil)
  }

  // Catches a report that was not heard and leaves a reported session behind, or that drops the one before it.
  @Test(
    "a report not heard brings back the discussed and the reported session from before it",
    arguments: ["nothing", "a tool pointing at another session", "a tool pointing at the same session", "a heard report"])
  func notHeardRestores(_ before: String) {
    var discussion = VoiceAgentDiscussion()
    switch before {
    case "nothing": break
    case "a tool pointing at another session": discussion.point(docs, since: discussion.cuts)
    case "a tool pointing at the same session": discussion.point(notes, since: discussion.cuts)
    default: reportHeard(&discussion, docs)
    }
    let previous = discussion.session
    let reported = discussion.reported
    discussion.show(notes)
    #expect(discussion.reported == notes)
    discussion.cut()
    discussion.show(previous)
    #expect(discussion.session == previous)
    #expect(discussion.reported == reported)
    discussion.show(build)
    #expect(discussion.reported == build, "the next report is a report, not a restore")
  }

  // Catches a restore armed by a report whose discussed session a tool replaced meanwhile, which would take the next
  // report for a restore.
  @Test("a tool pointing during a report's outcome leaves nothing to restore")
  func pointingDuringOutcome() {
    var discussion = VoiceAgentDiscussion()
    discussion.show(notes)
    discussion.point(docs, since: discussion.cuts)
    #expect(discussion.reported == nil)
    discussion.show(build)
    #expect(discussion.reported == build)
    #expect(discussion.session == build)
  }

  // Catches a heard report that leaves its restore armed, so the next report of the same session counts as a restore.
  @Test("after a heard report the next report of the same session is a report again")
  func secondReportSameSession() {
    var discussion = VoiceAgentDiscussion()
    discussion.point(notes, since: discussion.cuts)
    reportHeard(&discussion, notes)
    discussion.show(notes)
    #expect(discussion.reported == notes, "a report, not the restore of the tool's pointing")
    discussion.show(notes)
    #expect(discussion.reported == notes, "not heard: back to the heard report")
  }
}
