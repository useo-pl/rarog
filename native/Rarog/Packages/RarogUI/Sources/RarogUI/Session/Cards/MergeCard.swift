#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The ready card of a coordinator's thread: `READY TO MERGE`, the branch numbers, Show Changes on the left and Merge
// on the right (ink, never amber). `MergeCardView` draws one model with the caller's actions, so the Inbox card can
// stand the same card with its own arming; `ThreadMergeCard` is the thread screen's card over the message field. The
// rules (when the card stands, muted Merge, the line after a tap) live in `Model/MergeCardModel`. Owner: coordination.

/// What a Merge tap did.
enum MergeTapResult: Equatable {
  /// The prompt went out: Merge stays busy until the card changes (the stream brings `merging`).
  case sent
  /// Nothing went out; the line says why or where to act.
  case line(MergeCardLine)
  /// Nothing to say (the Inbox's first tap only arms it).
  case nothing
}

/// The ready card: one model, the caller's Show Changes and Merge.
struct MergeCardView: View {
  let model: MergeCardModel
  /// The Merge label; the Inbox's armed Merge asks instead.
  var mergeLabel = UICopy.coordinationMerge
  /// Show Changes; `nil` = the server shows no branch changes.
  let showChanges: (() -> Void)?
  let merge: () async -> MergeTapResult
  /// The line of a tap and the busy Merge belong to the card they came from (`MergeCardModel.key`).
  @State private var line: Keyed<MergeCardLine>?
  @State private var busy: String?

  private struct Keyed<Value: Equatable>: Equatable {
    let key: String
    let value: Value
  }

  @Environment(\.horizontalSizeClass) private var sizeClass

  /// The permission card's rhythm, because both cards stand in the same frame (`cardSurface()`): `edge` above the
  /// eyebrow and below the buttons, `side` on both sides (a step narrower on the phone), `gap` between the eyebrow, the
  /// line and the buttons, and no rule above the buttons.
  private static let edge: CGFloat = 14
  private static let gap: CGFloat = 10
  private var side: CGFloat { sizeClass == .regular ? 16 : 14 }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(eyebrow)
        .eyebrow(model.phase == .ready ? Palette.wait : Palette.run)
        // The small caps are visual only: VoiceOver gets the word in its own case.
        .accessibilityLabel(eyebrow)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, side)
        .padding(.top, Self.edge)
      Text(model.detail)
        .appFont(.subheadline)
        .foregroundStyle(Color(uiColor: Palette.text))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("merge.detail")
        .padding(.horizontal, side)
        .padding(.top, Self.gap)
      if hasButtons {
        // The card footer's row: Show Changes from the left, Merge at the right edge; when the row is too narrow (large
        // text) Merge goes whole to the next row instead of squeezing both labels.
        CardFooter(status: nil, style: .open(side: side)) {
          if model.showsChanges, let showChanges {
            Button(UICopy.coordinationShowChanges, action: showChanges)
              .buttonStyle(NeutralButtonStyle(variant: .sec(.field)))
              .accessibilityIdentifier("merge.showChanges")
          }
          CardFooterSpacer()
          if model.phase == .ready { mergeButton }
        }
      } else {
        Spacer().frame(height: Self.edge)
      }
      CardResultLine(text: shownLine?.text, isError: shownLine?.isError ?? false, identifier: "merge.line", side: side)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardSurface()
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card.merge")
  }

  /// A row of buttons stands: Merge on a ready card, Show Changes where the server shows the branch.
  private var hasButtons: Bool {
    model.phase == .ready || (model.showsChanges && showChanges != nil)
  }

  private var eyebrow: String {
    model.phase == .ready ? UICopy.coordinationReadyCardEyebrow : UICopy.coordinationStateMerging
  }

  /// A tap's own line wins over the server's "didn't merge" line of the same card.
  private var shownLine: MergeCardLine? {
    if let line, line.key == model.key { return line.value }
    return model.outcome.map { MergeCardLine(text: $0, isError: false) }
  }

  /// A tap in progress, or the card's Merge prompt in flight or taken by the server (`MergeCardModel.mergeBusy`), which
  /// outlives this view.
  private var isBusy: Bool { busy == model.key || model.mergeBusy }

  @ViewBuilder private var mergeButton: some View {
    let button = Button(mergeLabel) { tap() }
      .disabled(isBusy)
      .accessibilityIdentifier("merge.merge")
    // A coordinator that does not take the prompt now: Merge looks muted but stays tappable, and the tap says where to
    // act instead of greying out without a reason.
    if model.mergeMuted {
      button.buttonStyle(OutlineButtonStyle(color: Color(uiColor: Palette.muted2)))
    } else {
      button.buttonStyle(PrimaryButtonStyle(size: .inline))
    }
  }

  private func tap() {
    guard !isBusy else { return }
    let key = model.key
    busy = key
    line = nil
    Task {
      let result = await merge()
      switch result {
      case .sent:
        // Busy until the card changes: a second tap would send a second Merge prompt.
        return
      case let .line(value):
        line = Keyed(key: key, value: value)
        Announcer.shared.say(value.text)
      case .nothing:
        break
      }
      if busy == key { busy = nil }
    }
  }
}

/// The ready card on the thread screen, over the message field (`mergeCardSlot`): it reads the state itself, Merge
/// sends the prompt to the thread's coordinator, Show Changes opens the branch diff window.
struct ThreadMergeCard: View {
  let store: RarogStore
  let sessionId: String
  @Environment(RarogNavigation.self) private var navigation

  var body: some View {
    if let card = MergeCards.make(state: store.state, sessionId: sessionId) {
      MergeCardView(
        model: card,
        showChanges: { navigation.openBranchDiff(sessionId: sessionId) },
        merge: { await merge(card) })
        .id(card.key)
        // The foot's cards stand 10 pt from the column's edges, like the field card under it, and the card keeps 8 pt of
        // air above and below: the field's glass starts at its own top edge, so without it the card sits on the field.
        .padding(.horizontal, ListFooterMetrics.cardSide)
        .padding(.vertical, 8)
    }
  }

  private func merge(_ card: MergeCardModel) async -> MergeTapResult {
    // Built from the state at the tap, not from the card's render: a thread that left `ready` meanwhile sends nothing.
    guard let request = card.request, let outcome = await store.mergeThread(sessionId) else { return .nothing }
    let coordinatorStale = store.state.sessionStale(request.coordinatorId)
    if let line = MergeCards.line(
      outcome, coordinator: store.state.sessions[request.coordinatorId], coordinatorStale: coordinatorStale)
    {
      return .line(line)
    }
    if case .accepted = outcome { return .sent }
    return .nothing
  }
}
#endif
