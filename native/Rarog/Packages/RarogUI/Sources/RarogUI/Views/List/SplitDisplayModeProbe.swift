#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The split view's display-mode probe: the system sidebar button off on the `UISplitViewController` itself, the edge
// gesture as the split view's own probe wants it, held against SwiftUI's later writes, and one trace line at the first
// split. Owner: app shell.

/// Sonda UIKit podziału, na wypadek systemowej ikony zwijania listy, którą iPad pokazał po aktualizacji apki.
/// OSTROŻNOŚĆ, nie diagnoza: na symulatorze zgłoszenia nie odtworzył ani start nowego buildu
/// zainstalowanego na stary bez resetu stanu, ani zmiana szerokości `compact` → `regular` (`SplitToggleUITests`),
/// a ślad pierwszego podziału mówił wtedy `uchwyt=never` (zmierzone na iOS 27: `.toolbar(removing:)`
/// ustawia to samo). Obok `.toolbar(removing: .sidebarToggle)` na liście sonda ustawia
/// `displayModeButtonVisibility = .never` wprost na `UISplitViewController`, za każdym razem, gdy widok wchodzi do
/// okna, gdy zmienia się rozmiar okna i gdy lista się przerysowuje — tylko gdy wartość jest inna, więc nie dokłada
/// przebiegów układu (pętla z `.sidebarToggle` na kolumnie, komentarz w `SessionListView.body`).
/// `presentsWithGesture` is set only by the split view's own probe on the detail column (`MainSplitView`), which
/// stands whether or not the list column ever loaded (a launch with the list hidden never loads it); the same probe on
/// the drawer's empty side column and the list's own probe leave it (`nil`). One holder, because SwiftUI updates the
/// probes one after the other when a phone's list turns between the drawer and the column, and a second holder still at
/// the old value would write it back against the first without end. SwiftUI turns it back on at some of its own
/// updates of the split view that no probe update follows, so that probe holds its value (`holdGesture`). Off on the
/// iPad and wherever the list is a drawer: the window's swipe (`PanelSwipeHost`) shows and hides the list there, and
/// the edge gesture beside it took a fast swipe from the leading edge as its own, laying the list over the session
/// while the swipe laid it beside. On beside a phone's list column. Where the list is a drawer the split view stands
/// at the screen alone with an empty side column, which the edge gesture would slide in.
/// Przy pierwszym podziale jedna linia śladu (`client.log`): rozmiar okna, faza sceny, stan apki i to, czy system
/// stawiał wtedy swój przycisk — z niej następne zgłoszenie powie, w jakim stanie apka wstała.
struct SplitDisplayModeProbe: UIViewRepresentable {
  let store: RarogStore
  /// The split view's edge gesture on or off; `nil` leaves it to the probe that holds it.
  var presentsWithGesture: Bool?
  /// Whether the list is a drawer when the probe applies, read live rather than from the last update: a turn straight
  /// from a compact width to a column's width reaches the probe at the size class change before SwiftUI drops it, and
  /// its hide then would land as the owner's at the column.
  var drawer: @MainActor () -> Bool = { false }

  func makeUIView(context: Context) -> SplitDisplayModeProbeView {
    SplitDisplayModeProbeView()
  }

  func updateUIView(_ view: SplitDisplayModeProbeView, context: Context) {
    view.trace = { [store] in store.trace($0) }
    view.scenePhase = context.environment.scenePhase
    view.presentsWithGesture = presentsWithGesture
    view.drawer = drawer
    view.apply()
  }
}

final class SplitDisplayModeProbeView: UIView {
  var trace: (@MainActor (String) -> Void)?
  var scenePhase: SwiftUI.ScenePhase = .active
  var presentsWithGesture: Bool?
  var drawer: @MainActor () -> Bool = { false }
  private var traced = false
  /// The watch on the split view's edge gesture (`holdGesture`); gone once the probe leaves the window.
  private var gestureWatch: GestureWatch?

  private struct GestureWatch {
    weak var split: UISplitViewController?
    let observation: NSKeyValueObservation
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
      (view: SplitDisplayModeProbeView, _: UITraitCollection) in
      view.apply()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    // A probe that left the window (its column gone, a fold) stops holding the gesture for the probe that replaces it.
    if window == nil { gestureWatch = nil }
    apply()
  }

  /// Systemowy przycisk wyłączony; przy pierwszym podziale ślad stanu sprzed wyłączenia.
  func apply() {
    guard window != nil, let split = splitController else { return }
    if !traced, let trace {
      traced = true
      trace(Self.summary(split: split, phase: scenePhase, app: UIApplication.shared.applicationState))
    }
    if split.displayModeButtonVisibility != .never { split.displayModeButtonVisibility = .never }
    if presentsWithGesture != nil { holdGesture(on: split) }
    // The drawer's empty column on screen: at a narrow regular width the split view lays its column over the screen and
    // does not take SwiftUI's later `.detailOnly`, so the probe hides it itself. Its write goes through the `columns`
    // binding, which ignores it there. Only where the list is a drawer (the list's own probe never reads one): beside a
    // list column with the gesture off this would hide the column the owner keeps shown. Not by a probe that holds the
    // gesture on; the empty column's own probe leaves the gesture (`nil`) and still hides its column.
    if presentsWithGesture != true, drawer(), !split.isCollapsed, split.displayMode != .secondaryOnly {
      split.hide(.primary)
    }
  }

  /// The edge gesture as this probe wants it, now and after every later write by someone else: SwiftUI sets
  /// `presentsWithGesture` back to `true` at some of its own updates of the split view, also when no probe updates
  /// after it (measured on iOS 27 with the list column beside a session just picked), so the probe watches the
  /// property and writes its value back at once. The watch writes only this property, never the column's visibility.
  private func holdGesture(on split: UISplitViewController) {
    restoreGesture(on: split)
    guard gestureWatch?.split !== split else { return }
    let observation = split.observe(\.presentsWithGesture) { [weak self] split, _ in
      MainActor.assumeIsolated { self?.restoreGesture(on: split) }
    }
    gestureWatch = GestureWatch(split: split, observation: observation)
  }

  private func restoreGesture(on split: UISplitViewController) {
    guard window != nil, let presentsWithGesture, split.presentsWithGesture != presentsWithGesture else { return }
    split.presentsWithGesture = presentsWithGesture
  }

  private var splitController: UISplitViewController? {
    var responder: UIResponder? = self
    while let current = responder {
      if let split = current as? UISplitViewController { return split }
      responder = current.next
    }
    return nil
  }

  /// Linia śladu (`DiagnosticsTrace.split`) z bieżącego stanu podziału, sceny i apki.
  static func summary(split: UISplitViewController, phase: SwiftUI.ScenePhase, app: UIApplication.State) -> String {
    let size = switch split.traitCollection.horizontalSizeClass {
    case .compact: "compact"
    case .regular: "regular"
    default: "?"
    }
    let scene = switch phase {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "?"
    }
    let state = switch app {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "?"
    }
    let visibility = switch split.displayModeButtonVisibility {
    case .automatic: "automatic"
    case .never: "never"
    case .always: "always"
    @unknown default: "?"
    }
    let item = split.displayModeButtonItem
    let inBar = split.viewControllers.contains { column in
      let items = (column as? UINavigationController)?.viewControllers.map(\.navigationItem) ?? [column.navigationItem]
      return items.contains { navigationItem in
        (navigationItem.leftBarButtonItems ?? []).contains(item)
          || navigationItem.leadingItemGroups.contains { $0.barButtonItems.contains(item) }
      }
    }
    return DiagnosticsTrace.split(size: size, phase: scene, app: state, button: visibility, inBar: inBar)
  }
}
#endif
