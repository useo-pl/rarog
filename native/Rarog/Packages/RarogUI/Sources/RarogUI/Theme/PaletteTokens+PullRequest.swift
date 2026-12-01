import Foundation
import RarogContract

/// PR state label in the inspector (`docs/pull-requests.md`): a filled capsule in GitHub's state colours, with
/// the state word in `ink`. The fills start from the Primer "emphasis" colours of GitHub's own PR state label (open
/// `success`, draft `neutral`, merged `done`, closed `danger`) and are muted, because the pure ones glared in the
/// panel (twice: "przydymiłbym trochę kolory", then "jeszcze bardziej stonuj"): dark theme 50 %
/// colour + 50 % #2A2A2A, light theme 60 % colour + 40 % `muted2` (#6B6B73). The word on every fill ≥ 4.5:1
/// (`PaletteContrastTests`). Colour never carries the state alone: the word stays. Owner: panel.
public enum PullRequestStateTokens {
  public static let open = PaletteTokens.Pair(dark: 0x265830, light: 0x3D7C53)
  /// GitHub's grey draft label (`neutral` emphasis #656C76 dark, #59636E light), muted the same way.
  public static let draft = PaletteTokens.Pair(dark: 0x484B50, light: 0x606670)
  public static let merged = PaletteTokens.Pair(dark: 0x5A4088, light: 0x795BB4)
  public static let closed = PaletteTokens.Pair(dark: 0x82302E, light: 0xA73F4A)
  /// The word on the fill: white in the light theme, a softer grey-white in the dark one next to the muted fills.
  public static let ink = PaletteTokens.Pair(dark: 0xE6E6E6, light: 0xFFFFFF)

  public static func fill(_ state: PullRequestState) -> PaletteTokens.Pair {
    switch state {
    case .open: open
    case .draft: draft
    case .merged: merged
    case .closed: closed
    }
  }
}

/// Review mark at the end of an open or draft PR row's second line (`docs/pull-requests.md`): an SF Symbol per
/// review, so the shape alone tells them apart. Approved and changes requested wear green and red muted like the state
/// capsules (dark theme towards #2A2A2A, light towards `muted2`); reviewed and review required stay in `muted2`. The
/// mark is a graphic: ≥ 3:1 on the inspector grounds (`PaletteContrastTests`). Owner: panel.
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

  /// Ink of the mark; `nil` = `muted2`, the grey of the row's secondary line.
  public static func ink(_ review: PullRequestReview) -> PaletteTokens.Pair? {
    switch review {
    case .approved: approved
    case .changesRequested: changesRequested
    case .reviewed, .required: nil
    }
  }
}
