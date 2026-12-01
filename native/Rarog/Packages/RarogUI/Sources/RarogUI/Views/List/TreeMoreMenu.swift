#if os(iOS)
import SwiftUI

// The "⋯" circle in a project header of the tree and its menu. Owner: list and projects.

/// The last circle of the project header (`TreeHeaderCircleStyle`): a system menu with Recent Sessions of the project
/// and the Project Note, whose subtitle says the note's state (`NoteTabModel.spokenValue`), then, after a separator,
/// the red Close Project. The circle carries no mark for the note. The items keep a fixed order, top to bottom.
struct TreeMoreMenu: View {
  let name: String
  var width: CGFloat = SessionListMetrics.treeButtonWidth
  var reach: CGFloat = 0
  var ground: ControlGround = .box
  /// Opens Recent Sessions of the project; `nil` — no item (view without a presenter).
  var openRecent: (() -> Void)?
  /// The project note's state; `nil` — no item (server without notes, or a view without the notes registry).
  var note: NoteTabModel?
  var openNote: () -> Void = {}
  /// Close Project (`RarogNavigation.requestProjectClose`); `nil` — no item (a server without open projects, or the
  /// list from the cache).
  var closeProject: (() -> Void)?

  var body: some View {
    Menu {
      if let openRecent {
        Button(action: openRecent) {
          Label(UICopy.recentSessionsTitle, systemImage: "clock.arrow.circlepath")
        }
        .accessibilityIdentifier("tree.recent.\(name)")
      }
      if let note {
        // A text after the label: the system menu shows it as the item's subtitle, and the reader hears it after the
        // title ("Project Note, empty").
        Button(action: openNote) {
          Label(UICopy.noteProject, systemImage: note.glyph)
          Text(note.spokenValue)
        }
        .accessibilityIdentifier("tree.note.\(name)")
      }
      if let closeProject {
        Divider()
        Button(role: .destructive, action: closeProject) {
          Label(UICopy.closeProject(), systemImage: "xmark.circle")
        }
        .accessibilityIdentifier("tree.close.\(name)")
      }
    } label: {
      Image(systemName: "ellipsis")
    }
    .menuStyle(.button)
    .menuOrder(.fixed)
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground))
    // On the menu, not on its label: the system puts a menu's label in a UIKit button of its own.
    .pointerTip(UICopy.treeMore, pressGesture: false)
    .accessibilityLabel(UICopy.treeMore)
    .accessibilityIdentifier("tree.more.\(name)")
  }
}
#endif
