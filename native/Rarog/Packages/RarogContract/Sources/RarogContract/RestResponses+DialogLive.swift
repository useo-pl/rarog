// The answer of `POST /api/sessions/:id/dialog-key`, a mirror of `dialogKeyResponseSchema` in
// `shared/src/protocol/dialog-live.ts`. Golden responses: `dialog-key*.json` in `shared/fixtures/rest/`. Owner: dialog
// cards (contract).

/// 200: the key went out. `live` is the card from a fresh read after the key (also when the screen did not change);
/// `nil` = the dialog closed. A card with a key or refusal reason the app does not know rejects the answer; a side key
/// the app does not know drops out of `extraKeys`.
public struct DialogKeyResponse: Sendable, Equatable, Decodable {
  public var live: HerdrDialogLive?

  enum CodingKeys: String, CodingKey { case live }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    live = try c.nullable(.live)
  }
}
