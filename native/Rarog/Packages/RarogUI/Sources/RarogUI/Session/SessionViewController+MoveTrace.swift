#if os(iOS)
import RarogCore
import UIKit

// Diagnostic only: a `client.log` trace of transcript moves the reader did not make. A line when the list's offset
// changes with no finger, fling or pointer on it (`transcript: moved …`), and a line when the pin flips
// (`transcript: pin …`). It measures a move seen only on devices (the screen creeps down while an agent writes and the
// reader is scrolled up) and changes no behaviour: the marks only name which of the screen's paths was running.
// Numbers only: no text, file or session names. Owner: transcript.

/// Which of the screen's own code was running when the list moved. Paths: the innermost one names the move; `none`
/// = no path of ours, i.e. UIKit or the system. Phases (`layout`, `render`) only say inside which pass it happened.
enum TranscriptMoveMark: String {
  case bottom, settle, clamp, hold, keep, restore
  /// A move the reader asked for (Scroll to Bottom, the NEW line, a prompt, a card focus): never traced.
  case reader
  case layout, render

  var isPhase: Bool { self == .layout || self == .render }
}

/// What set `pinned`.
enum TranscriptPinCause: String {
  /// `drag`: a finger or pointer moving the list; `drag-end` and `fling-end`: the end of a gesture without and with
  /// deceleration.
  case drag, dragEnd = "drag-end", flingEnd = "fling-end", restore, send, jump, line, prompt, memory, other
}

/// The list's geometry at one moment.
struct TranscriptMoveSample {
  var y: CGFloat
  var contentHeight: CGFloat
  var insetBottom: CGFloat
  var adjustedTop: CGFloat
  var adjustedBottom: CGFloat
  var boundsHeight: CGFloat

  @MainActor init(_ list: UIScrollView) {
    y = list.contentOffset.y
    contentHeight = list.contentSize.height
    insetBottom = list.contentInset.bottom
    adjustedTop = list.adjustedContentInset.top
    adjustedBottom = list.adjustedContentInset.bottom
    boundsHeight = list.bounds.height
  }

  var distanceFromBottom: CGFloat { contentHeight + adjustedBottom - boundsHeight - y }
}

/// State of the trace for one session screen: the active marks, the last quiet geometry, and the coalescing windows.
@MainActor
final class TranscriptMoveTrace {
  /// Moves and flips closer than this go out as one line.
  static let window: Duration = .milliseconds(250)
  /// Lines per minute of one screen; the dropped ones are counted in the next line (`drop=`).
  static let perMinute = 30

  /// Where the lines go; the screen sets the store's trace on its own budget.
  var sink: ((String) -> Void)?
  weak var list: UIScrollView?
  private(set) var marks: [TranscriptMoveMark] = []
  /// The cause the writer of `pinned` names for the next flip (`setPinned`).
  var pinCause: TranscriptPinCause?
  /// The geometry at the last observed move or the end of the last pass: the "before" of the next move.
  private var baseline: TranscriptMoveSample?
  private var lastUnpin: TranscriptPinCause?
  /// The last gesture's end, whatever pin it left: kind (`drag`, `fling`), distance from the bottom, pin.
  private var lastEnd: (kind: String, distance: CGFloat, pinned: Bool)?

  private struct Moves {
    var start: TranscriptMoveSample
    var last: TranscriptMoveSample
    var count = 0
    var pinned = false
    var paths: [String] = []
    var phases: [String] = []
  }

  private var moves: Moves?
  private var flip: (from: Bool, to: Bool, cause: TranscriptPinCause, count: Int)?
  private var flush: Task<Void, Never>?
  private var minuteStart: ContinuousClock.Instant?
  private var minuteCount = 0
  private var dropped = 0

  func enter(_ mark: TranscriptMoveMark) { marks.append(mark) }

  func leave() {
    let mark = marks.popLast()
    // The end of a pass is a quiet point: what changes after it counts from here. The offset keeps its reference, so
    // steps under the threshold still add up across passes.
    if mark?.isPhase == true, moves == nil, let list {
      var quiet = TranscriptMoveSample(list)
      if let baseline { quiet.y = baseline.y }
      baseline = quiet
    }
  }

  /// `scrollViewDidScroll`: one offset change. A move under a gesture or asked by the reader closes the open window
  /// and only moves the baseline, so it never adds to the delta of the moves around it.
  func observe(_ list: UIScrollView, pinned: Bool, userMove: Bool) {
    let now = TranscriptMoveSample(list)
    guard let before = baseline, list.window != nil else {
      baseline = now
      return
    }
    if userMove || marks.contains(.reader) {
      if moves != nil { flushNow() }
      baseline = now
      return
    }
    // Under the threshold the reference stays, so a run of small steps is written once it adds up.
    guard abs(now.y - before.y) >= 0.5 else { return }
    baseline = now
    let path = marks.last(where: { !$0.isPhase })?.rawValue ?? "none"
    // A pinned list following the bottom, standing on it before and after the move, is the designed behaviour whoever
    // moved it (UIKit's batch update moves it too), and so is the first layout. A pinned list that was above the
    // bottom (a gesture that ended within the pin distance) or that leaves it is not.
    if pinned, before.boundsHeight == 0 || (before.distanceFromBottom <= 1 && now.distanceFromBottom <= 1) { return }
    let phase = marks.first(where: \.isPhase)?.rawValue ?? "-"
    var window = moves ?? Moves(start: before, last: now)
    window.last = now
    window.count += 1
    window.pinned = pinned
    if !window.paths.contains(path), !window.paths.contains("…") {
      // At most three paths, so the line stays within the trace's 200 characters.
      window.paths.append(window.paths.count < 3 ? path : "…")
    }
    if !window.phases.contains(phase) { window.phases.append(phase) }
    moves = window
    scheduleFlush()
  }

  /// `pinned` changed; a flip and its return within the window cancel out.
  func pinFlipped(from old: Bool, to new: Bool) {
    let cause = pinCause ?? .other
    if !new { lastUnpin = cause }
    flip = (flip?.from ?? old, new, cause, (flip?.count ?? 0) + 1)
    scheduleFlush()
  }

  func gestureEnded(_ kind: String, distance: CGFloat, pinned: Bool) {
    lastEnd = (kind, distance, pinned)
  }

  /// Sends what the windows hold now; the timer calls it, and tests to skip the wait.
  func flushNow() {
    flush?.cancel()
    flush = nil
    if let flip, flip.from != flip.to, let list {
      let sample = TranscriptMoveSample(list)
      emit(
        "pin",
        "\(Self.bit(flip.from))→\(Self.bit(flip.to)) by=\(flip.cause.rawValue) n=\(flip.count) "
          + "y=\(Self.int(sample.y)) dfb=\(Self.int(sample.distanceFromBottom))")
    }
    flip = nil
    if let moves {
      let start = moves.start
      let last = moves.last
      let end = lastEnd.map { "\($0.kind)/\(Self.int($0.distance))/\(Self.bit($0.pinned))" } ?? "-"
      emit(
        "moved",
        "y=\(Self.int(start.y))→\(Self.int(last.y)) d=\(Self.signed(last.y - start.y)) n=\(moves.count) "
          + "pin=\(Self.bit(moves.pinned)) path=\(moves.paths.joined(separator: "+")) "
          + "in=\(moves.phases.joined(separator: "+")) dh=\(Self.signed(last.contentHeight - start.contentHeight)) "
          + "ib=\(Self.signed(last.insetBottom - start.insetBottom)) "
          + "at=\(Self.signed(last.adjustedTop - start.adjustedTop)) "
          + "ab=\(Self.signed(last.adjustedBottom - start.adjustedBottom)) "
          + "bh=\(Self.signed(last.boundsHeight - start.boundsHeight)) dfb=\(Self.int(start.distanceFromBottom)) "
          + "unpin=\(lastUnpin?.rawValue ?? "-") end=\(end)")
    }
    moves = nil
  }

  private func scheduleFlush() {
    guard flush == nil else { return }
    flush = Task { @MainActor [weak self] in
      try? await Task.sleep(for: Self.window)
      guard !Task.isCancelled else { return }
      self?.flushNow()
    }
  }

  /// `transcript: <kind> [drop=<n>] <fields>`: the count of lines the minute cap dropped comes first, so a cut
  /// at 200 characters never loses it.
  private func emit(_ kind: String, _ fields: String) {
    let now = ContinuousClock.now
    if let start = minuteStart, now - start < .seconds(60) {
      guard minuteCount < Self.perMinute else {
        dropped += 1
        return
      }
    } else {
      minuteStart = now
      minuteCount = 0
    }
    minuteCount += 1
    let drop = dropped > 0 ? "drop=\(dropped) " : ""
    dropped = 0
    sink?("transcript: \(kind) \(drop)\(fields)")
  }

  private static func bit(_ value: Bool) -> String { value ? "1" : "0" }
  private static func int(_ value: CGFloat) -> String { String(Int(value.rounded())) }
  private static func signed(_ value: CGFloat) -> String {
    let rounded = Int(value.rounded())
    return rounded >= 0 ? "+\(rounded)" : "\(rounded)"
  }
}

extension SessionViewController {
  /// `viewDidLoad`: the lines go to the store's trace on their own budget.
  func installMoveTrace() {
    moveTrace.list = collectionView
    moveTrace.sink = { [weak store] line in store?.trace(line, budget: .transcriptMoves) }
  }

  /// Every writer of `pinned` names its cause; a direct write is traced as `other`.
  func setPinned(_ value: Bool, by cause: TranscriptPinCause) {
    moveTrace.pinCause = cause
    pinned = value
    moveTrace.pinCause = nil
  }

  /// `scrollViewDidScroll`, before the gesture recomputes the pin: the pin the move happened under.
  func traceMove() {
    let reader = readingChrome.jumpAnimating || readingChrome.lineJumping
    moveTrace.observe(collectionView, pinned: pinned, userMove: collectionView.isUserScrolling || reader)
  }

  func traceGestureEnd(_ kind: String) {
    moveTrace.gestureEnded(kind, distance: distanceFromBottom(), pinned: pinned)
  }
}
#endif
