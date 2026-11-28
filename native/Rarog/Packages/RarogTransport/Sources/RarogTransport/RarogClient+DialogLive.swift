import Foundation
import RarogContract

// The live dialog card: one key to the dialog the card shows. A mutation through `perform`, so through `MutationGate`
// (compatibility and the `unsupported` session gate). No retry anywhere on this route: a key may reach the pane even
// when the answer does not come back. Owner: dialog cards.
extension RarogClient {
  /// `POST /api/sessions/<id>/dialog-key` → 200 `{live}`: the key went out, `live` is the card from a fresh read after
  /// it (`nil` = the dialog closed). The answer decodes strictly: a card with a key or refusal reason this app does not
  /// know is `.invalidResponse`, although the key already went out. 409 (no live card), 410 `stale-card`, 422 with
  /// `reason`, 400 and 503 come as `.http` with the status. The request has the default limit: the server has no
  /// limit of its own for the key yet.
  public func pressDialogKey(sessionId: String, _ body: DialogKeyBody) async throws(TransportError) -> DialogKeyResponse {
    let path = "/api/sessions/\(Self.segment(sessionId))/dialog-key"
    let response = try await perform(.post(path, json: body))
    return try decode(DialogKeyResponse.self, from: response.body, path: path)
  }
}
