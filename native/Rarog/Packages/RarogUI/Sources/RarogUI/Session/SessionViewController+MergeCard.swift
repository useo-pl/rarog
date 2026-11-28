#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The ready card of a coordinator's thread on the session screen: SwiftUI (`ThreadMergeCard`) in `mergeCardSlot`, the
// first element of the foot, so the message field stays under the card; while the coordinator merges the field hides
// (`FootContent.merging`) and the card stays. Owner: coordination.
extension SessionViewController {
  /// Installs the ready card. The screen host calls it when it creates the controller: SwiftUI embedded in UIKit does
  /// not inherit the environment, so it passes the navigation (Show Changes opens the branch diff window).
  func installMergeCard(navigation: RarogNavigation) {
    let host = UIHostingController(
      rootView: ThreadMergeCard(store: store, sessionId: sessionId).environment(navigation).textScaleHost())
    host.sizingOptions = [.intrinsicContentSize]
    host.safeAreaRegions = []
    host.view.backgroundColor = .clear
    host.view.translatesAutoresizingMaskIntoConstraints = false
    addChild(host)
    mergeCardSlot.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.topAnchor.constraint(equalTo: mergeCardSlot.topAnchor),
      host.view.leadingAnchor.constraint(equalTo: mergeCardSlot.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: mergeCardSlot.trailingAnchor),
      host.view.bottomAnchor.constraint(equalTo: mergeCardSlot.bottomAnchor),
    ])
    host.didMove(toParent: self)
  }

  /// Shows the slot exactly when the card stands; an empty slot takes no room in the foot.
  func renderMergeCard(_ state: AppState) {
    let shown = MergeCards.make(state: state, sessionId: sessionId) != nil
    if mergeCardSlot.isHidden == shown { mergeCardSlot.isHidden = !shown }
  }
}
#endif
