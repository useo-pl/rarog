#if os(iOS)
import RarogCore
import SwiftUI

// The warning over the message field of a Google Vertex conversation whose process is not on Vertex: what is wrong,
// why the field is closed, and the button that brings the session back to Vertex. Placed by
// `SessionViewController+Vertex`; what the button shows is `Model/VertexCardModel`. Owner: Google Vertex.

struct VertexWarningCard: View {
  let store: RarogStore
  let sessionId: String
  /// Taken at a tap: speaks the late refusal of that tap, while the same screen still stands.
  let refusalSpeaker: () -> (String) -> Void

  static func stands(_ state: AppState, sessionId: String) -> Bool {
    VertexCardModel.make(state: state, sessionId: sessionId) != nil
  }

  var body: some View {
    // The outcome of a tap goes with the card: a card that comes back starts without it.
    if Self.stands(store.state, sessionId: sessionId) {
      VertexWarningContent(store: store, sessionId: sessionId, refusalSpeaker: refusalSpeaker)
    }
  }
}

private struct VertexWarningContent: View {
  let store: RarogStore
  let sessionId: String
  let refusalSpeaker: () -> (String) -> Void
  /// The wait whose tap is out (`VertexCardModel.key`).
  @State private var sending: String?
  @State private var refusal: Refusal?

  private struct Refusal: Equatable {
    let key: String
    let text: String
  }

  var body: some View {
    if let card = model {
      VStack(alignment: .leading, spacing: 6) {
        Text(UICopy.vertexCardTitle)
          .appFont(.subheadline.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.wait))
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("vertex.title")
        Text(UICopy.vertexCardText)
          .appFont(.subheadline)
          .foregroundStyle(Color(uiColor: Palette.text))
          .accessibilityIdentifier("vertex.text")
        // One tap, like the restart under a blocked prompt: the server checks the session before it stops anything.
        Button { resume(card) } label: {
          HStack(spacing: 6) {
            if card.busy { ProgressView().controlSize(.mini) }
            Text(card.label)
          }
        }
        .buttonStyle(PrimaryButtonStyle(size: .inline))
        .disabled(!card.enabled)
        .accessibilityIdentifier("vertex.resume")
        .padding(.top, 6)
        if let note = card.note {
          line(note, Palette.muted, "vertex.note")
        } else if let refusal, refusal.key == card.key, !card.busy {
          line(refusal.text, Palette.err, "vertex.result")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardSurface()
      // The ready card's place over the field (`ThreadMergeCard`): the field card's sides and 8 pt of air.
      .padding(.horizontal, ListFooterMetrics.cardSide)
      .padding(.vertical, 8)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("card.vertex")
    }
  }

  private var model: VertexCardModel? {
    guard let card = VertexCardModel.make(state: store.state, sessionId: sessionId) else { return nil }
    return sending == card.key ? VertexCardModel.make(state: store.state, sessionId: sessionId, sending: true) : card
  }

  private func line(_ text: String, _ color: UIColor, _ identifier: String) -> some View {
    Text(text)
      .appFont(.footnote)
      .foregroundStyle(Color(uiColor: color))
      .accessibilityIdentifier(identifier)
  }

  private func resume(_ card: VertexCardModel) {
    guard card.enabled else { return }
    sending = card.key
    refusal = nil
    Announcer.shared.say(UICopy.resuming)
    let speak = refusalSpeaker()
    let restarts = store.state.vertexReturn(for: sessionId) == .restart
    Task {
      let outcome = await store.resumeThroughVertex(sessionId)
      // An accepted resume stays busy until the list brings the new state; a restart keeps its own progress in the core.
      if (outcome != .accepted || restarts), sending == card.key { sending = nil }
      if let text = UICopy.controlMessage(outcome, fallback: UICopy.resumeFailed),
        card.stands(in: store.state, sessionId: sessionId) {
        refusal = Refusal(key: card.key, text: text)
        speak(text)
      }
    }
  }
}
#endif
