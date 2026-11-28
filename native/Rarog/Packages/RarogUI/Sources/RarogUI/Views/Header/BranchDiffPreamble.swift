#if os(iOS)
import SwiftUI

/// The top of the diff window of a coordinator thread's branch, above the file sections: one line about the base
/// ("against main, after rebase") and the branch commits, newest first, each as its short hash and subject. It
/// scrolls with the files; only the file headers stick. Owner: coordination.
struct BranchDiffPreamble: View {
  let branch: BranchDiffHeader

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(branch.baseLine)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .accessibilityIdentifier("diff.branch.base")
      if !branch.commits.isEmpty {
        Text(UICopy.coordinationBranchDiffCommitsTitle)
          .eyebrow()
          // The small caps are visual only: VoiceOver gets the title in its own case.
          .accessibilityLabel(UICopy.coordinationBranchDiffCommitsTitle)
          .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: 6) {
          ForEach(branch.commits) { commit in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(commit.shortHash)
                .appFont(.footnote.monospaced())
                .foregroundStyle(Color(uiColor: Palette.muted2))
              Text(commit.subject)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.text))
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
          }
        }
        .accessibilityIdentifier("diff.branch.commits")
      }
    }
    .padding(.horizontal, WindowLayout.sideInset)
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .overlay(alignment: .bottom) { Rectangle().fill(Color(uiColor: Palette.border)).frame(height: 1) }
  }
}
#endif
