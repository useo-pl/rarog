// Body of `POST /api/sessions/:id/dialog-key`, a mirror of `dialogKeyBodySchema` in
// `shared/src/protocol/dialog-live.ts`. Golden body: `shared/fixtures/requests/dialog-key.json`. Owner: dialog cards
// (contract).

/// One key from the live dialog card: the occurrence and the view revision the device shows, and the key. A key aimed
/// at another occurrence or view does not reach the pane.
public struct DialogKeyBody: Sendable, Equatable, Encodable {
  public var id: String
  public var rev: Int
  public var key: DialogLiveKey

  public init(id: String, rev: Int, key: DialogLiveKey) {
    self.id = id
    self.rev = rev
    self.key = key
  }
}
