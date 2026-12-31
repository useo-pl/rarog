#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// Google Vertex on the session screen: the mark of the message field (`ComposerView+Vertex`) and the warning card
// over it, in `vertexCardSlot`. Owner: Google Vertex.
extension SessionViewController {
  /// Installs the warning card; the screen host calls it when it creates the controller.
  func installVertexCard() {
    let card = VertexWarningCard(store: store, sessionId: sessionId) { [weak self] in
      let scope = self?.announcementScope
      return { text in
        guard let self, let scope, self.canAnnounce(in: scope) else { return }
        self.announcer.say(text, priority: .urgent)
      }
    }
    let host = UIHostingController(rootView: card.textScaleHost())
    host.sizingOptions = [.intrinsicContentSize]
    host.safeAreaRegions = []
    host.view.backgroundColor = .clear
    host.view.translatesAutoresizingMaskIntoConstraints = false
    addChild(host)
    vertexCardSlot.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.topAnchor.constraint(equalTo: vertexCardSlot.topAnchor),
      host.view.leadingAnchor.constraint(equalTo: vertexCardSlot.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: vertexCardSlot.trailingAnchor),
      host.view.bottomAnchor.constraint(equalTo: vertexCardSlot.bottomAnchor),
    ])
    host.didMove(toParent: self)
  }

  /// The card stands with the field it explains: a decision or a state card in the field's place needs no warning,
  /// because its answers do not go through the field.
  func renderVertexCard(_ state: AppState) {
    let shown = !composer.isHidden && VertexWarningCard.stands(state, sessionId: sessionId)
    if vertexCardSlot.isHidden == shown { vertexCardSlot.isHidden = !shown }
  }
}
#endif
