import UIKit

/// Samples the window after each pass of the main run loop, past Core Animation's commit (the observer runs last), so
/// each sample shows what the frame committed in that pass drew. Tests that ask what the first frame showed, not what
/// stands after the run loop settles, read ``samples``.
@MainActor
final class CommitProbe<Sample> {
  private var observer: CFRunLoopObserver?
  private(set) var samples: [Sample] = []

  init(sample: @escaping @MainActor () -> Sample) {
    let observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max
    ) { [weak self] _, _ in
      MainActor.assumeIsolated { self?.samples.append(sample()) }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    self.observer = observer
  }

  func stop() {
    if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
    observer = nil
  }
}
