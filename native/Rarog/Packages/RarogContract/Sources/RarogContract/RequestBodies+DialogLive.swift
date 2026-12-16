// Body of `POST /api/sessions/:id/dialog-key`, a mirror of `dialogKeyBodySchema` in
// `shared/src/protocol/dialog-live.ts`. Golden body: `shared/fixtures/requests/dialog-key.json`. Owner: dialog cards
// (contract).

/// `dialogKeyNameSchema`: every key the key route takes, the card's keys (`DialogLiveKey`) and its side keys
/// (`DialogLiveSideKey`). Request side only: the card's two lists decode into their own types.
public enum DialogKeyName: String, Sendable, Hashable, Encodable, CaseIterable {
  case escape, up, down, enter, left, right

  public init(_ key: DialogLiveKey) {
    switch key {
    case .escape: self = .escape
    case .up: self = .up
    case .down: self = .down
    case .enter: self = .enter
    }
  }

  public init(_ key: DialogLiveSideKey) {
    switch key {
    case .left: self = .left
    case .right: self = .right
    }
  }
}

/// One key from the live dialog card: the occurrence and the view revision the device shows, and the key. A key aimed
/// at another occurrence or view does not reach the pane.
public struct DialogKeyBody: Sendable, Equatable, Encodable {
  public var id: String
  public var rev: Int
  public var key: DialogKeyName

  public init(id: String, rev: Int, key: DialogKeyName) {
    self.id = id
    self.rev = rev
    self.key = key
  }
}
