import Foundation
import RarogContract

/// Review mark at the end of an open or draft PR row's second line (`docs/pull-requests.md`): an SF Symbol per
/// review, so the shape alone tells them apart. Approved and changes requested wear muted green and red; reviewed and
/// review required stay in the grey of the line. The mark is a graphic: ≥ 3:1 on the inspector grounds (`PaletteContrastTests`). Owner: panel.
public enum PullRequestReviewTokens {
  public static let approved = PaletteTokens.Pair(dark: 0x5E9E6E, light: 0x3F7D50)
  public static let changesRequested = PaletteTokens.Pair(dark: 0xC4625F, light: 0xB0454C)

  /// SF Symbol of the mark.
  public static func symbol(_ review: PullRequestReview) -> String {
    switch review {
    case .approved: "checkmark"
    case .changesRequested: "exclamationmark"
    case .reviewed: "text.bubble"
    case .required: "clock"
    }
  }

  /// Ink of the mark; `nil` = the grey of the row's secondary line (`InspectorTokens.meta`).
  public static func ink(_ review: PullRequestReview) -> PaletteTokens.Pair? {
    switch review {
    case .approved: approved
    case .changesRequested: changesRequested
    case .reviewed, .required: nil
    }
  }
}
