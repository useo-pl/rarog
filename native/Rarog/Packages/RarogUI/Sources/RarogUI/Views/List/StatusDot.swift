import RarogCore
import SwiftUI

// The status dot of a session row, and the coordinator's hub that stands in its place. Owner: list.

/// The coordinator's hub: a filled head with three branches under it, drawn in a 14 pt square like the mockup's icon
/// (a 14 by 14 view box) and scaled to any other square. One shape to fill: the branches are stroked into outlines, so
/// the dot's colour layers and their moves draw it as they draw the dot.
struct CoordinatorHub: Shape {
  /// The side of the square the hub is drawn in, wider than the dot it replaces.
  static let side: CGFloat = 14

  func path(in rect: CGRect) -> Path {
    let unit = min(rect.width, rect.height) / Self.side
    let origin = CGPoint(x: rect.midX - Self.side * unit / 2, y: rect.midY - Self.side * unit / 2)
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * unit, y: origin.y + y * unit) }
    var branches = Path()
    branches.move(to: point(7, 6.4))
    branches.addLine(to: point(7, 9.4))
    for end in [point(3, 12.2), point(7, 12.2), point(11, 12.2)] {
      branches.move(to: point(7, 9.4))
      branches.addLine(to: end)
    }
    var hub = branches.strokedPath(StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round, lineJoin: .round))
    let head = 2.4 * unit
    hub.addEllipse(in: CGRect(x: origin.x + 7 * unit - head, y: origin.y + 4 * unit - head, width: head * 2,
                              height: head * 2))
    return hub
  }
}

/// What the status dot does when its tone changes, as plain values outside SwiftUI so the logic tests on macOS check
/// it (`StatusDotTests`). The old colour shrinks to a point and the new one grows back with a slight overshoot;
/// entering "waiting" adds one ring that spreads and fades, so the eye finds the row. Under Reduce Motion nothing
/// scales and no ring runs: the new colour cross-fades over the old one. The timings and the Reduce Motion rule are
/// `Motion`'s.
struct StatusDotChange: Equatable, Sendable {
  /// The move of one colour layer of the dot.
  enum Layer: Equatable, Sendable {
    /// From full size to a point.
    case shrink(Motion.Timing)
    /// From a point to full size.
    case grow(Motion.Timing)
    /// At full size, from clear to opaque.
    case fadeIn(Motion.Timing)
    /// At full size, no move.
    case stay
  }

  /// The old colour, under the new one.
  let outgoing: Layer
  /// The new colour.
  let incoming: Layer
  /// The ring in the waiting colour, once; `nil` = none.
  let ring: Motion.Timing?

  /// `nil` when nothing changes on screen: the same tone, or a change from or into a row without live data (a list
  /// back from the cache or a session regaining contact would otherwise move every row at once).
  init?(from old: StatusTone, to new: StatusTone, live: Bool, reduceMotion: Bool) {
    guard old != new, live else { return nil }
    if let fade = Motion.timing(for: .dotFadeOut, reduceMotion: reduceMotion),
       let grow = Motion.timing(for: .dotGrow, reduceMotion: reduceMotion) {
      outgoing = .shrink(fade)
      incoming = .grow(grow)
    } else {
      outgoing = .stay
      incoming = .fadeIn(Motion.timing(for: .dotFadeOut, reduceMotion: reduceMotion) ?? Motion.reducedFade)
    }
    ring = new == .waiting ? Motion.timing(for: .dotRing, reduceMotion: reduceMotion) : nil
  }
}

#if os(iOS)
/// The status dot. A tone change plays `StatusDotChange` once, from the dot's own state, so the row keeps its size
/// and the thread connector its anchor; the first appearance stands still. A coordinator's row draws its hub
/// (`CoordinatorHub`, 14 pt) in the same tone instead: centred on the dot's place and overflowing it, so the row, the
/// text after it and the centre the thread connectors hang on stay where the dot puts them. A fresh unread result glows: the dot keeps
/// its full color and a soft halo of the same color breathes under it, 1.8 s a cycle; Reduce Motion keeps the plain
/// dot. The halo is a background, so the row keeps its size, and it is stronger in light mode, where a pale glow on a
/// pale row would not show.
struct StatusDot: View {
  let tone: StatusTone
  let pulses: Bool
  /// The row has live data; a change from or into a frozen row stands still.
  let live: Bool
  /// Draw the coordinator's hub in place of the dot.
  var hub = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @State private var swap: Swap?

  static let size: CGFloat = 9

  /// One tone change on screen: the colour going away, the plan, and when it started. `id` restarts the layers.
  private struct Swap: Equatable {
    let id: Int
    let old: StatusTone
    let change: StatusDotChange
    let at: Date
  }

  private struct Key: Equatable {
    let tone: StatusTone
    let live: Bool
  }

  var body: some View {
    let color = Palette.tone(tone)
    let glyph = hub ? CoordinatorHub.side : Self.size
    ZStack {
      if let swap {
        StatusDotLayer(color: Palette.tone(swap.old), move: swap.change.outgoing, at: swap.at, hub: hub)
          .id(-swap.id)
      }
      StatusDotLayer(color: color, move: swap?.change.incoming, at: swap?.at, hub: hub).id(swap?.id ?? 0)
    }
    .frame(width: glyph, height: glyph)
    .frame(width: Self.size, height: Self.size)
    .background {
      if let swap, let ring = swap.change.ring {
        StatusDotRing(timing: ring, at: swap.at).id(swap.id)
      }
    }
    .background {
      if pulses && !reduceMotion { halo(Color(uiColor: color)) }
    }
    .onChange(of: Key(tone: tone, live: live)) { old, new in
      let change = StatusDotChange(from: old.tone, to: new.tone, live: old.live && new.live, reduceMotion: reduceMotion)
      swap = change.map { Swap(id: (swap?.id ?? 0) + 1, old: old.tone, change: $0, at: Date()) }
    }
  }

  private func halo(_ color: Color) -> some View {
    let peak = scheme == .dark ? 0.6 : 0.75
    return Circle()
      .fill(color)
      .frame(width: Self.size, height: Self.size)
      .phaseAnimator([false, true]) { halo, lit in
        halo.scaleEffect(lit ? 1.7 : 1).blur(radius: lit ? 3 : 1).opacity(lit ? peak : 0)
      } animation: { _ in
        .easeInOut(duration: 0.9)
      }
      .allowsHitTesting(false)
  }
}

/// How long after a change its moves may still start. A row that scrolls back into view later, with its state made
/// again, shows the end of the change instead of playing it once more.
private let statusDotMoveWindow: TimeInterval = 1.2

/// One colour layer of the dot, playing its move once when it appears.
private struct StatusDotLayer: View {
  let color: UIColor
  let move: StatusDotChange.Layer?
  let at: Date?
  let hub: Bool
  @State private var done = false

  var body: some View {
    (hub ? AnyShape(CoordinatorHub()) : AnyShape(Circle()))
      .fill(Color(uiColor: color))
      .scaleEffect(scale)
      .opacity(opacity)
      .onAppear {
        guard let timing, let at, Date().timeIntervalSince(at) < statusDotMoveWindow else {
          done = true
          return
        }
        withAnimation(timing.animation) { done = true }
      }
  }

  private var timing: Motion.Timing? {
    switch move {
    case let .shrink(timing), let .grow(timing), let .fadeIn(timing): timing
    case .stay, nil: nil
    }
  }

  private var scale: CGFloat {
    switch move {
    case .shrink: done ? 0 : 1
    case .grow: done ? 1 : 0
    case .fadeIn, .stay, nil: 1
    }
  }

  private var opacity: Double {
    if case .fadeIn = move { return done ? 1 : 0 }
    return 1
  }
}

/// The ring on entering "waiting": a disc of the waiting colour under the dot spreads 9 pt past it and fades, once.
private struct StatusDotRing: View {
  let timing: Motion.Timing
  let at: Date
  @State private var spread = false

  var body: some View {
    Circle()
      .fill(Color(uiColor: Palette.tone(.waiting)))
      .frame(width: StatusDot.size, height: StatusDot.size)
      .scaleEffect(spread ? 3 : 1)
      .opacity(spread ? 0 : 0.6)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onAppear {
        guard Date().timeIntervalSince(at) < statusDotMoveWindow else {
          spread = true
          return
        }
        withAnimation(timing.animation) { spread = true }
      }
  }
}
#endif
