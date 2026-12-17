import Foundation
import RarogContract

// REST i gniazdo terminala. Mutacje (`POST /api/term`, `PATCH /api/term/:id`,
// `DELETE /api/term/:id`) idą przez `perform`, czyli przez `MutationGate` (bramka zgodności); odczyty
// (lista, historia) — bez bramki, jak każdy `GET`. Gniazdo nie idzie przez `perform`: to upgrade WS,
// a nagłówki (klucz urządzenia, `Origin`, UA) składa ``TerminalRequestBuilder``.
//
// Treść terminala (historia, bajty PTY) nie trafia do logów ani do opisów błędów: błąd
// dekodowania historii nie niesie opisu dekodera, który mógłby zacytować fragment odpowiedzi.
extension RarogClient {
  /// `POST /api/term {cwd, slot?, role?}` → `{id, slot, role}`. Idempotentne: ta sama trójka daje ten
  /// sam terminal, więc reconnect wysyła TO SAMO ciało (nie `next` — to byłaby nowa powłoka).
  /// 409 (`term-limit`, `herdr-launch-off`, `herdr-send-off`) i 400 (`cwd-not-allowed`) przychodzą jako
  /// `.http` ze zdaniem serwera.
  public func openTerminal(_ body: TerminalOpenBody) async throws(TransportError) -> TerminalOpenResponse {
    let path = "/api/term"
    let response = try await perform(.post(path, json: body))
    return try decodeCatalog(TerminalOpenResponse.self, from: response.body, path: path)
  }

  /// `GET /api/term` → lista terminali (zakładki projektu). Wpis o nieznanej roli znika.
  public func terminals() async throws(TransportError) -> TerminalList {
    let path = "/api/term"
    let response = try await perform(.get(path))
    return try decodeCatalog(TerminalList.self, from: response.body, path: path)
  }

  /// `GET /api/term/<id>/history?lines=N` → scrollback panelu jako tekst. Serwer ścina `lines` do 5000.
  public func terminalHistory(id: String, lines: Int) async throws(TransportError) -> TerminalHistory {
    let path = try Self.terminalPath(id) + "/history?lines=\(max(lines, 1))"
    let response = try await perform(.get(path))
    do {
      return try JSONDecoder().decode(TerminalHistory.self, from: response.body)
    } catch {
      throw .invalidResponse("/api/term/:id/history: odpowiedź spoza kontraktu")
    }
  }

  /// `DELETE /api/term/<id>` → 200 `{}`: zamyka panel w herdr (koniec powłoki). 404 = już go nie ma.
  public func closeTerminal(id: String) async throws(TransportError) {
    _ = try await perform(APIRequest(method: "DELETE", path: Self.terminalPath(id)))
  }

  /// `PATCH /api/term/<id> {name}` → `{id, name?}`: sets the name the user gives the terminal. The name goes out in
  /// its wire form (``TerminalName/wire(_:)``), so an empty or blank one, like `nil`, sends `{"name":null}` and clears
  /// it. 404 = the server no longer knows the terminal; 400 comes with the server's sentence.
  public func renameTerminal(id: String, name: String?) async throws(TransportError) -> TerminalRenameResponse {
    let path = try Self.terminalPath(id)
    let response = try await perform(.patch(path, json: TerminalRenameBody(name: TerminalName.wire(name))))
    return try decodeCatalog(TerminalRenameResponse.self, from: response.body, path: "/api/term/:id")
  }

  /// `POST /api/term/<id>/visit` → `{id, visitedAt}`: a person opened the terminal on this device; no body. 404 = the
  /// server no longer knows the terminal, or it is older than the route.
  public func visitTerminal(id: String) async throws(TransportError) -> TerminalVisitResponse {
    let path = try Self.terminalPath(id) + "/visit"
    let response = try await perform(APIRequest(method: "POST", path: path))
    return try decodeCatalog(TerminalVisitResponse.self, from: response.body, path: "/api/term/:id/visit")
  }

  /// Bramka zgodności dla wejścia gniazda (`in`/`rs`/`sc`) — ``MutationGate/checkTerminalInput()``.
  public func checkTerminalInput() async throws(MutationRefusal) {
    try await gate.checkTerminalInput()
  }

  /// Żądanie upgrade'u z tym samym poświadczeniem co REST: klucz urządzenia.
  public func terminalSocketRequest(
    id: String, fresh: Bool, direct: Bool = false, grid: TerminalGrid?
  ) throws(TransportError) -> URLRequest {
    try TerminalRequestBuilder.request(
      config: config, authorization: device?.authorization, id: id, fresh: fresh, direct: direct, grid: grid)
  }

  /// Otwiera gniazdo terminala. Odmowę upgrade'u (zły id, brak klucza, `Origin`, wyłączony ficzer, a przy
  /// `direct` także wpis, który naprawia tylko `POST` — serwer robi `socket.destroy()`) gniazdo zgłasza
  /// zdarzeniem `closed` bez `opened`. Klient po ``invalidate()`` gniazda nie otwiera: `.cancelled`.
  public func terminalSocket(
    id: String, fresh: Bool, direct: Bool, grid: TerminalGrid?
  ) throws(TransportError) -> any TerminalSocketing {
    let request = try terminalSocketRequest(id: id, fresh: fresh, direct: direct, grid: grid)
    return try session.socket { TerminalSocket(request: request) }
  }

  /// `/api/term/<id>` — id sprawdzony przed wejściem do ścieżki.
  static func terminalPath(_ id: String) throws(TransportError) -> String {
    guard TerminalWire.isTerminalId(id) else { throw .invalidResponse("id terminala spoza kształtu TERM_ID_RE") }
    return "/api/term/\(id)"
  }
}

/// The rules of a terminal name the user gives, mirrored from `shared/src/protocol/terminal.ts`
/// (`TERM_NAME_MAX_CHARS`, `isAcceptableTermName`, `normalizeTermName`).
public enum TerminalName {
  /// `TERM_NAME_MAX_CHARS`: the longest name the server stores, in Unicode scalars, counted after trimming.
  public static let maxChars = 40

  /// What a field keeps of typed or pasted text: no control character or line or paragraph separator (the server
  /// refuses a name with one rather than trimming it) and nothing past ``maxChars`` scalars (a character never splits
  /// in half). `room`: the scalars left for it, for a piece inserted into a longer name.
  public static func fitted(_ text: String, room: Int = maxChars) -> String {
    var kept = ""
    var scalars = 0
    for character in text {
      var clean = String.UnicodeScalarView()
      clean.append(contentsOf: character.unicodeScalars.filter { !isForbidden($0) })
      guard !clean.isEmpty else { continue }
      guard scalars + clean.count <= room else { break }
      scalars += clean.count
      kept += String(clean)
    }
    return kept
  }

  /// The name as it goes in the body: fitted and trimmed; `nil` (clears the name) when nothing is left.
  public static func wire(_ name: String?) -> String? {
    let trimmed = fitted(name ?? "").trimmingCharacters(in: .whitespaces)
    return trimmed.isEmpty ? nil : trimmed
  }

  /// Unicode category Cc and the line and paragraph separators (U+2028, U+2029).
  static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control || scalar.value == 0x2028 || scalar.value == 0x2029
  }
}

/// Body of `PATCH /api/term/:id`, a mirror of `termRenameBodySchema`: `name` is always present, `null` clears it.
private struct TerminalRenameBody: Encodable {
  var name: String?

  enum CodingKeys: String, CodingKey { case name }

  func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    if let name { try c.encode(name, forKey: .name) } else { try c.encodeNil(forKey: .name) }
  }
}
