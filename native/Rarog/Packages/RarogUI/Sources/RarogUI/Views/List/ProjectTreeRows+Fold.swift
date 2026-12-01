#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// A fold in two steps, so the gap under the folding card stays clear in every frame: first the rows the fold takes
// from under the card (a card's agents, or the terminals under its terminals row) go at once, then the fold runs, the
// list removes those rows and the cards below slide up. Owner: list.

extension ProjectTreeRows {
  /// The first step of a fold of projects `cwds`: hides the rows the fold takes from under their cards
  /// (`RarogNavigation.rowsFoldingAway`). `false` = no row to hide, the fold goes in one step.
  @MainActor
  static func startFold(
    _ cwds: [String], gesture: TreeToggleGesture, navigation: RarogNavigation, store: RarogStore,
    anchor: TreeListAnchor
  ) -> Bool {
    let present = store.state.projectMemoryKeys
    let hidden = navigation.rowsFoldingAway(cwds, state: store.state, present: present)
    return startFold(.cards(cwds, gesture), hidden: hidden, navigation: navigation, store: store, anchor: anchor)
  }

  /// A fold's first step: hides rows `hidden`, without animation, and runs `change` at the next display frame, once
  /// the list has drawn them hidden. The list removes rows in the same update that changes the state, without drawing
  /// them again: hidden in the fold's own update they would fade in place over the gap while the cards below slide
  /// up. `false` = no row to hide, nothing waits.
  @MainActor
  static func startFold(
    _ change: PendingFold.Change, hidden: Set<ProjectTreeID>, navigation: RarogNavigation, store: RarogStore,
    anchor: TreeListAnchor
  ) -> Bool {
    guard !hidden.isEmpty else { return false }
    let fold = PendingFold(change: change, hidden: hidden)
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) { navigation.pendingFold = fold }
    NextFrame.run {
      guard navigation.pendingFold?.id == fold.id else { return }
      finishFold(navigation: navigation, store: store, anchor: anchor)
    }
    return true
  }

  /// The fold's second step: the fold waiting in `navigation`, if there is one, now.
  @MainActor
  static func finishFold(navigation: RarogNavigation, store: RarogStore, anchor: TreeListAnchor) {
    guard let fold = navigation.pendingFold else { return }
    switch fold.change {
    case let .cards(cwds, gesture):
      applyToggle(
        cwds, collapse: true, gesture: gesture, navigation: navigation, store: store, anchor: anchor,
        reduceMotion: false)
    case let .terminals(cwd):
      // The state now, not at the tap: a rename or a kept list since then stays when it is the target card's.
      applyTerminals(
        TerminalMenuState.settled(navigation.terminalMenu, target: cwd), navigation: navigation, store: store,
        anchor: anchor, reduceMotion: false)
    }
  }
}

/// Runs an action once, at the next display frame: after the update that is being built now has gone to the screen.
@MainActor
private final class NextFrame: NSObject {
  private var action: (@MainActor () -> Void)?
  private var link: CADisplayLink?

  static func run(_ action: @escaping @MainActor () -> Void) {
    let step = NextFrame()
    step.action = action
    let link = CADisplayLink(target: step, selector: #selector(fire))
    link.add(to: .main, forMode: .common)
    step.link = link
  }

  @objc private func fire() {
    link?.invalidate()
    link = nil
    let action = self.action
    self.action = nil
    action?()
  }
}
#endif
