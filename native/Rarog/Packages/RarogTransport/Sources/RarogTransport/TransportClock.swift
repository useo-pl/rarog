import Foundation

// Owner: the transport. The clock shared by the tunnel runtime, the stream stall guard, the stream supervisor and the
// switching transport.

/// Czas runtime: chwila dla maszyny i sen terminów. Testy podają zegar sztuczny.
public struct TransportClock: Sendable {
  public var now: @Sendable () -> ContinuousClock.Instant
  public var sleep: @Sendable (Duration) async throws -> Void

  public init(now: @escaping @Sendable () -> ContinuousClock.Instant,
              sleep: @escaping @Sendable (Duration) async throws -> Void) {
    self.now = now
    self.sleep = sleep
  }

  public static let system = TransportClock(now: { ContinuousClock.now }, sleep: { try await Task.sleep(for: $0) })
}
