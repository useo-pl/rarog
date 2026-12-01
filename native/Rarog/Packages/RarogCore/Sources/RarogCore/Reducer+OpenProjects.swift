import Foundation
import RarogContract

// The projects the server keeps open. Branches of the reducer called from the main `switch` in `Reducer.swift` and
// from the version probe; the groups they make: `projectGroups(pinned:)` in `Selectors+Projects`; the close action:
// `RarogStore+Projects`. Owner: open projects.

/// A snapshot's `notesCwds` with the snapshot's number (`notesEpoch`), and the directories a newer note signal (a
/// `notes` event, the app's own read) answered since.
struct SnapshotNotes: Sendable, Equatable {
  let cwds: Set<String>
  let epoch: Int
  var superseded: Set<String> = []
}

extension AppState {
  /// `open-projects` carries the full list, also empty, so it replaces what the app knew. The frame is taken whatever
  /// the last version probe said: the probe after a new connection's `hello` answers after the frame, and a server
  /// without the capability never sends it. The first frame after a snapshot settles every key with that snapshot's
  /// notes, also a key holding an old bit: the server reads the notes of the open projects into `notesCwds` and sends
  /// no `notes` event for them later, and a project back on the list during a disconnect was not in the list the
  /// snapshot settled. A note signal newer than the snapshot wins. A later frame gives a key with no bit yet the
  /// snapshot's answer. A changed list goes to the list cache.
  mutating func applyOpenProjects(_ event: OpenProjectsEvent) -> [CoreEffect] {
    let previous = openProjects
    openProjects = event.projects
    if let notes = snapshotNotes, notes.epoch == notesEpoch {
      for key in openProjectKeys where !notes.superseded.contains(key) {
        noteServerBit(key, present: notes.cwds.contains(key))
      }
    }
    snapshotNotes = nil
    if notesListed {
      for project in event.projects {
        let key = ProjectPath.normalized(project.key)
        if notesPresent[key] == nil { notesPresent[key] = false }
      }
    }
    return previous == event.projects ? [] : [.persistListCache]
  }

  /// The version probe says the server has no open projects (an older server after an update went back): the list
  /// goes, and a project exists again only while it has sessions.
  mutating func settleOpenProjectsCapability() {
    guard capabilities?.openProjects == false else { return }
    openProjects = nil
  }

  /// The open keys known now, without a trailing `/`, for the snapshot's note bits.
  var openProjectKeys: [String] {
    (openProjects ?? []).map { ProjectPath.normalized($0.key) }
  }
}
