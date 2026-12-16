// The live dialog card of the session summary (`SessionSummary.herdrDialogLive`), a mirror of `herdrDialogLiveSchema`
// in `shared/src/protocol/dialog-live.ts`. Golden frames: `*.live-dialog*.json` in `shared/fixtures/sse/`. Owner:
// dialog cards (contract).

/// How much of the dialog the region does not show above its first line (`hiddenAbove`).
public enum HiddenAbove: Sendable, Equatable {
  /// The number of hidden lines the dialog itself names.
  case lines(Int)
  /// Cut at the top, the number unknown (`null` on the wire).
  case unknown
}

/// The dialog region of the pane as text, with the keys the server takes now. The server sends it next to the card
/// without buttons; `id` names one occurrence of the card and `rev` the view inside it, and a key names both.
public struct HerdrDialogLive: Sendable, Equatable, Codable, TolerantDecodable {
  public var id: String
  public var rev: Int
  public var text: String
  /// The full label of the option under the cursor; `nil` = Enter is not available.
  public var cursorLabel: String?
  public var keys: [DialogLiveKey]
  /// The side keys the server takes now as well; `nil` = none.
  public var extraKeys: [DialogLiveSideKey]?
  /// Why Enter is not available.
  public var refuse: RefuseReason?
  /// The option under the cursor has a lasting effect (settings, a mode).
  public var lasting: Bool?
  /// `nil` = the dialog is not cut at the top.
  public var hiddenAbove: HiddenAbove?
  /// The full operation from the transcript, when the server knows it.
  public var operation: String?

  enum CodingKeys: String, CodingKey {
    case id, rev, text, cursorLabel, keys, extraKeys, refuse, lasting, hiddenAbove, operation
  }

  /// In the session summary: an unknown key or refusal reason drops the whole card (each unknown value is recorded),
  /// so the app shows the card without buttons; any other broken field still rejects the frame. An unknown side key
  /// drops out of `extraKeys` alone (recorded too), in both decoders.
  static func decodeTolerant(from decoder: any Decoder) throws -> HerdrDialogLive? {
    var unknown: [(path: [any CodingKey], raw: String)] = []
    let live = try HerdrDialogLive(decoder, unknown: &unknown)
    guard unknown.isEmpty else {
      let sink = decoder.userInfo[.rarogDegradations] as? DegradationSink
      for value in unknown { sink?.record(path: jsonPointer(value.path), value: value.raw) }
      return nil
    }
    return live
  }

  /// Strict: an unknown key or refusal reason rejects (the answer of `POST /api/sessions/:id/dialog-key`); an unknown
  /// side key drops out of `extraKeys` and the card stays.
  public init(from decoder: any Decoder) throws {
    var unknown: [(path: [any CodingKey], raw: String)] = []
    try self.init(decoder, unknown: &unknown)
    if let first = unknown.first {
      throw contractViolation(first.path, "unknown value \u{201C}\(first.raw)\u{201D} in the live dialog card")
    }
  }

  private init(_ decoder: any Decoder, unknown: inout [(path: [any CodingKey], raw: String)]) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    id = try c.nonEmpty(.id)
    rev = try c.required(.rev)
    guard rev >= 0 else { throw contractViolation(c.codingPath + [CodingKeys.rev], "negative rev") }
    text = try c.required(.text)
    cursorLabel = try c.nullable(.cursorLabel)
    let rawKeys: [String] = try c.required(.keys)
    var known: [DialogLiveKey] = []
    for (index, raw) in rawKeys.enumerated() {
      if let key = DialogLiveKey.wire(raw) {
        known.append(key)
      } else {
        unknown.append((c.codingPath + [CodingKeys.keys, ContractIndexKey(index)], raw))
      }
    }
    keys = known
    if let rawSide: [String] = try c.optional(.extraKeys) {
      var side: [DialogLiveSideKey] = []
      for (index, raw) in rawSide.enumerated() {
        if let key = DialogLiveSideKey.wire(raw) {
          side.append(key)
        } else {
          c.sink?.record(path: jsonPointer(c.codingPath + [CodingKeys.extraKeys, ContractIndexKey(index)]), value: raw)
        }
      }
      extraKeys = side
    } else {
      extraKeys = nil
    }
    refuse = nil
    if let raw: String = try c.optional(.refuse) {
      if let reason = RefuseReason.wire(raw) {
        refuse = reason
      } else {
        unknown.append((c.codingPath + [CodingKeys.refuse], raw))
      }
    }
    lasting = try c.optional(.lasting)
    if !c.contains(.hiddenAbove) {
      hiddenAbove = nil
    } else if let lines: Int = try c.nullable(.hiddenAbove) {
      guard lines >= 1 else {
        throw contractViolation(c.codingPath + [CodingKeys.hiddenAbove], "hiddenAbove below 1")
      }
      hiddenAbove = .lines(lines)
    } else {
      hiddenAbove = .unknown
    }
    operation = try c.optional(.operation)
  }

  /// `cursorLabel` travels as `null` when absent; `hiddenAbove` as `null` when the count is unknown.
  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(rev, forKey: .rev)
    try c.encode(text, forKey: .text)
    try c.encode(cursorLabel, forKey: .cursorLabel)
    try c.encode(keys, forKey: .keys)
    try c.encodeIfPresent(extraKeys, forKey: .extraKeys)
    try c.encodeIfPresent(refuse, forKey: .refuse)
    try c.encodeIfPresent(lasting, forKey: .lasting)
    switch hiddenAbove {
    case .lines(let lines)?: try c.encode(lines, forKey: .hiddenAbove)
    case .unknown?: try c.encodeNil(forKey: .hiddenAbove)
    case nil: break
    }
    try c.encodeIfPresent(operation, forKey: .operation)
  }
}
