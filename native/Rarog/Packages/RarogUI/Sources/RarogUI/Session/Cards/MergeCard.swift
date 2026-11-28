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

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(eyebrow)
        .eyebrow(model.phase == .ready ? Palette.wait : Palette.run)
        // The small caps are visual only: VoiceOver gets the word in its own case.
        .accessibilityLabel(eyebrow)
        .accessibilityAddTraits(.isHeader)
      Text(model.detail)
        .appFont(.subheadline)
        .foregroundStyle(Color(uiColor: Palette.text))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("merge.detail")
      HStack(spacing: 12) {
        if model.showsChanges, let showChanges {
          Button(UICopy.coordinationShowChanges, action: showChanges)
            .buttonStyle(NeutralButtonStyle())
            .accessibilityIdentifier("merge.showChanges")
        }
        Spacer(minLength: 0)
        if model.phase == .ready { mergeButton }
      }
      if let text = shownLine {
        Text(text.text)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: text.isError ? Palette.err : Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("merge.line")
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .cardSurface()
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card.merge")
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
        // The foot's cards stand 10 pt from the column's edges, like the field card under it.
        .padding(.horizontal, ListFooterMetrics.cardSide)
        .padding(.top, 8)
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
