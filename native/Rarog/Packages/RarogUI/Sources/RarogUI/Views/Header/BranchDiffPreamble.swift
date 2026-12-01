#if os(iOS)
import SwiftUI

/// The top of the diff window of a coordinator thread's branch, above the file sections: one line about the base
/// ("against main, after rebase") and the branch commits, newest first, as a window row group under a COMMITS header,
/// each row its short hash and subject. It scrolls with the files; only the file headers stick. Owner: coordination.
struct BranchDiffPreamble: View {
  let branch: BranchDiffHeader

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(branch.baseLine)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("diff.branch.base")
      if !branch.commits.isEmpty {
        ControlGroup(UICopy.coordinationBranchDiffCommitsTitle) {
          ForEach(branch.commits) { commit in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(commit.shortHash)
                .appFont(.footnote.monospaced())
                .foregroundStyle(Color(uiColor: Palette.muted2))
              Text(commit.subject)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.text))
                .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            // A commit is one line of reading, not a target: the plain row height, growing with the subject's lines.
            .frame(minHeight: ControlMetrics.WindowRow.plain)
            .accessibilityElement(children: .combine)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("diff.branch.commits")
      }
    }
    .padding(.horizontal, WindowLayout.sideInset)
    .padding(.top, 14)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .bottom) { Rectangle().fill(Color(uiColor: Palette.border)).frame(height: 1) }
  }
}
#endif
