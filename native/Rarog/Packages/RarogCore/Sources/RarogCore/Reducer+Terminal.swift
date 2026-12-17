import Foundation
import RarogContract

// Lista terminali: stan z `GET /api/term` i jego gałęzie reduktora. Odświeża ją `RarogStore+Terminal`
// (co ≤ 5 s na ekranie projektu, od razu po założeniu i zamknięciu terminala). Treści terminala tu nie ma:
// id, katalog, slot, rola, nazwa procesu, the name the user gave and whether the stream is live.

/// Terminale serwera — ostatnia znana lista.
public struct TerminalListState: Sendable, Equatable {
  /// Kolejność serwera.
  public internal(set) var entries: [TerminalListEntry] = []
  /// Kiedy przyszła ostatnia lista; `nil` = jeszcze żadna.
  public internal(set) var loadedAt: Date?
  /// Ostatnie odświeżenie padło (sieć, 5xx) — lista zostaje ostatnia znana.
  public internal(set) var refreshFailed = false

  public init() {}

  /// Taby powłoki projektu po slotach (lustro `termsForProject` w PWA: równość ścieżek, bez popupów).
  public func shells(in cwd: String) -> [TerminalListEntry] {
    entries.filter { $0.cwd == cwd && !$0.role.isPopup }.sorted { $0.slot < $1.slot }
  }

  /// Panel popupu tej roli w tym katalogu, gdy już stoi (`popupTermFor` w PWA).
  public func popup(in cwd: String, role: TerminalRole) -> TerminalListEntry? {
    entries.first { $0.cwd == cwd && $0.role == role }
  }

  public func entry(id: String) -> TerminalListEntry? {
    entries.first { $0.id == id }
  }
}

/// Zdarzenie listy terminali — jedna pozycja `CoreEvent.terminals`.
public enum TerminalListEvent: Sendable, Equatable {
  case loaded([TerminalListEntry], at: Date)
  case refreshFailed
  /// Terminal zamknięty z tej apki (`DELETE` przeszedł albo serwer już go nie znał) — znika od razu,
  /// zanim przyjdzie następna lista.
  case closed(id: String)
  /// The server stored a terminal's new name (`PATCH /api/term/<id>`); `nil` = cleared. The entry shows it at once,
  /// before the next list.
  case renamed(id: String, name: String?)
  /// The server stamped this device's visit of a terminal (`POST /api/term/<id>/visit`); the entry takes the time at
  /// once, before the next list, unless it already has a newer one (the answers of two visits may come swapped).
  case visited(id: String, at: String)
}

extension AppState {
  mutating func applyTerminals(_ event: TerminalListEvent) {
    switch event {
    case let .loaded(entries, at):
      terminals.entries = entries
      terminals.loadedAt = at
      terminals.refreshFailed = false
    case .refreshFailed:
      terminals.refreshFailed = true
    case let .closed(id):
      terminals.entries.removeAll { $0.id == id }
    case let .renamed(id, name):
      guard let index = terminals.entries.firstIndex(where: { $0.id == id }) else { return }
      terminals.entries[index].name = name
    case let .visited(id, at):
      guard let index = terminals.entries.firstIndex(where: { $0.id == id }) else { return }
      let known = terminals.entries[index].visitedAt.flatMap(ISOTime.parse)
      if let known, let new = ISOTime.parse(at), new < known { return }
      terminals.entries[index].visitedAt = at
    }
  }
}
