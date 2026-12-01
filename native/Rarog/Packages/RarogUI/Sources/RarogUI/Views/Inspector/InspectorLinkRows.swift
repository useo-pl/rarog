#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Rows of the inspector that open an address outside the app: an artifact page and a pull request, with the GitHub
// state label of a PR. Sections place them flat, so each row is a target of the panel anchor. Owner: panel.

/// Wiersz artefaktu w gramatyce „Skończonych” (`FinishedTaskRowView`): glif w kolumnie znaku (`RowMark`), tytuł
/// `footnote`, pełny, pod nim linia czasu w `muted2` (`StateLine`: „2 h temu · 14:05”, od doby „3 d temu · 9 paź”).
/// Aktywny artefakt (link) ma glif i tytuł w kolorze linku transkryptu (`linkInk`, bez podkreślenia), żeby był
/// lepiej widoczny; tytuł pod wskaźnikiem w `text`. Stuknięcie otwiera adres
/// systemem (`openURL`) w przeglądarce domyślnej, nie w apce Claude: adres po walidacji dostaje `#no_universal_links`;
/// przeglądarki w apce nie ma. Usunięty (i adres spoza gramatyki) nie jest przyciskiem: glif bez
/// strzałki w `muted2`, a usunięty ma tytuł w `muted` i linię „usunięty · …”.
struct ArtifactRowView: View {
  let row: ArtifactRow
  @Environment(\.openURL) private var openURL
  @State private var hovered = false
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  private var identifier: String { "inspector.artifact.\(row.id)" }

  var body: some View {
    // Zegar per wiersz, jak `FinishedTaskRowView`: wiersz zostaje bezpośrednim dzieckiem stosu z kotwicą panelu.
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      content(now: context.date)
    }
  }

  @ViewBuilder
  private func content(now: Date) -> some View {
    if let link = row.link {
      Button {
        openURL(BrowserLinks.outside(link))
      } label: {
        label(now: now)
      }
      .buttonStyle(.plain)
      .onHover { hovered = $0 }
      .accessibilityLabel(row.spoken(now: now))
      .accessibilityRemoveTraits(.isButton)
      .accessibilityAddTraits(.isLink)
      .accessibilityIdentifier(identifier)
    } else {
      label(now: now)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken(now: now))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(identifier)
    }
  }

  private func label(now: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      RowMark(capMid: capMid) {
        // Strzałka z kwadratu zapowiada wyjście z apki; kwadrat z przerywaną krawędzią — strony już nie ma. Skala
        // średnia, nie mała jak znak „Skończonych”: w małej strzałka w kwadracie na zrzucie ginęła.
        Image(systemName: row.link != nil ? "arrow.up.right.square" : "square.dashed")
          .appFont(.caption.weight(.medium))
          .imageScale(.medium)
          .foregroundStyle(Color(uiColor: row.link != nil ? Palette.linkInk : Palette.muted2))
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(row.title)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: titleInk))
          .fixedSize(horizontal: false, vertical: true)
        StateLine(parts: status(now: now))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
  }

  private var titleInk: UIColor {
    if row.gone { return Palette.muted }
    guard row.link != nil else { return Palette.text2 }
    return hovered ? Palette.text : Palette.linkInk
  }

  /// „usunięty · 2 h temu · 14:05” albo samo „2 h temu · 14:05”; czas, który nie jest czasem, nie daje członów.
  private func status(now: Date) -> [StateLine.Part] {
    let gone = row.gone ? [UICopy.artifactGone] : []
    return (gone + [row.ago(now: now), row.stamp(now: now)].compactMap { $0 })
      .map { StateLine.Part(text: $0, ink: Palette.muted2) }
  }
}

/// PR row in the artifact look (`ArtifactRowView`): the PR glyph in the mark column, the first line in `footnote`
/// (the `--title`, without it `owner/repo#n`), under it the GitHub state label when the server knows it (the word
/// in a capsule of GitHub's state colour, `PullRequestStateTokens`) and a line in `muted2` ("acme/widget#42 · 2 h
/// ago · 14:05").
/// A PR whose address passes the grammar is a link: glyph and first line in `linkInk`, no underline, the first line
/// in `text` under the pointer. A tap hands the address to the system (`openURL`): the default browser or an app
/// that takes github.com addresses; the app has no browser of its own. An address outside the grammar is
/// not a button: glyph and first line in `muted2`/`text2`.
struct PullRequestRowView: View {
  let row: PullRequestRow
  @Environment(\.openURL) private var openURL
  @State private var hovered = false
  @AppScaledMetric(relativeTo: .footnote) private var capMid: CGFloat = 4.6

  private var identifier: String { "inspector.pullRequest.\(row.id)" }

  var body: some View {
    // Zegar per wiersz, jak `FinishedTaskRowView`: wiersz zostaje bezpośrednim dzieckiem stosu z kotwicą panelu.
    TimelineView(.periodic(from: .now, by: FinishedTaskRowView.refresh)) { context in
      content(now: context.date)
    }
  }

  @ViewBuilder
  private func content(now: Date) -> some View {
    if let link = row.link {
      Button {
        openURL(BrowserLinks.outside(link))
      } label: {
        label(now: now)
      }
      .buttonStyle(.plain)
      .onHover { hovered = $0 }
      .accessibilityLabel(row.spoken(now: now))
      .accessibilityRemoveTraits(.isButton)
      .accessibilityAddTraits(.isLink)
      .accessibilityIdentifier(identifier)
    } else {
      label(now: now)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken(now: now))
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier(identifier)
    }
  }

  private func label(now: Date) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: RowGrid.gap) {
      RowMark(capMid: capMid) {
        Image(systemName: "arrow.triangle.pull")
          .appFont(.caption.weight(.medium))
          .imageScale(.medium)
          .foregroundStyle(Color(uiColor: row.link != nil ? Palette.linkInk : Palette.muted2))
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(row.heading)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: headingInk))
          .fixedSize(horizontal: false, vertical: true)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let state = row.state, let word = row.stateWord {
            PullRequestStateLabel(state: state, word: word)
          }
          StateLine(parts: row.status(now: now).map { StateLine.Part(text: $0, ink: Palette.muted2) })
            // With a mark the line keeps to one line and truncates before it; without one it wraps as before.
            .lineLimit(row.reviewMark == nil ? nil : 1)
          if let review = row.reviewMark, let word = row.reviewWord {
            Spacer(minLength: 0)
            PullRequestReviewMark(review: review, word: word)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
  }

  private var headingInk: UIColor {
    guard row.link != nil else { return Palette.text2 }
    return hovered ? Palette.text : Palette.linkInk
  }
}

/// GitHub state of a PR as a label: the word in white on a capsule of GitHub's state colour (green open, grey draft,
/// purple merged, red closed; `PullRequestStateTokens`). The row's VoiceOver label already speaks the word.
struct PullRequestStateLabel: View {
  let state: PullRequestState
  let word: String

  var body: some View {
    Text(word)
      .appFont(.caption.weight(.semibold))
      .foregroundStyle(Color(uiColor: Palette.dynamic(PullRequestStateTokens.ink)))
      .padding(.horizontal, 6)
      .padding(.vertical, 1)
      .background(Capsule().fill(Color(uiColor: Palette.dynamic(PullRequestStateTokens.fill(state)))))
      .fixedSize()
      // Aligned on the text baseline the capsule read as sitting high next to the grey line;
      // 1 pt down, drawing only, the row height does not change.
      .offset(y: 1)
      .accessibilityHidden(true)
  }
}

/// GitHub review of an open or draft PR as a mark at the trailing edge of the row's second line: an SF Symbol per
/// review in its ink (`PullRequestReviewTokens`), so the marks of a list stand in one column. The word is not on
/// screen: the row's VoiceOver label speaks it after the state, and the mark carries it as `help` text (SwiftUI shows
/// that as a tooltip on macOS and visionOS only). The mark keeps its size; the line's text truncates before it.
struct PullRequestReviewMark: View {
  let review: PullRequestReview
  let word: String

  var body: some View {
    Image(systemName: PullRequestReviewTokens.symbol(review))
      .appFont(.caption.weight(.semibold))
      .imageScale(.medium)
      .foregroundStyle(Color(uiColor: PullRequestReviewTokens.ink(review).map { Palette.dynamic($0) } ?? Palette.muted2))
      .fixedSize()
      .layoutPriority(1)
      .help(word)
      .accessibilityHidden(true)
  }
}
#endif
