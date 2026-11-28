import Foundation
import RarogContract
import RarogCore

// The live dialog card: the dialog region of the pane as text with the keys Esc ↑ ↓ Enter, drawn in place of a card
// without buttons (the dialog in the terminal card, a permission card without an approve action) when the server sends
// the session's `herdrDialogLive`. Pure functions of core state, tested on macOS; the view is
// `Session/Cards/LiveDialogCard.swift`. A card with buttons never gets it. Owner: cards.

/// The live dialog card of one session as the view draws it.
public struct LiveDialogCardModel: Sendable, Equatable {
  public let sessionId: String
  /// The card the gesture sees: a key names its occurrence and view (`id`, `rev`).
  public let live: HerdrDialogLive
  /// Session title, the name in the window with the full operation.
  public let title: String
  /// Since when the session waits (the card's clock).
  public let since: Date?
  /// The first sentence: what the block shows and what the keys do.
  public let lead: String
  /// "Enter sends: <option>" or, on a check box, "Enter toggles: <option>"; `nil` = the server named no option.
  public let enterLine: String?
  /// The option under the cursor has a lasting effect: the Enter line ends with "· saves permanently".
  public let lasting: Bool
  /// "N lines above not shown" when the dialog is cut at the top; `nil` = not cut.
  public let hiddenLine: String?
  /// The full operation from the session transcript; non-`nil` = the line has "Show".
  public let operation: String?
  /// Why Enter does not go from here; `nil` = Enter is among the keys the server takes.
  public let refusal: String?
  /// Keys the card may send now (``AppState/liveDialogKeys(for:)``): none while a key waits for its answer.
  public let keys: [DialogLiveKey]
  /// The key of this session on its way to the pane.
  public let waiting: DialogLiveKey?
  /// The last key on this view ended without a definitive answer.
  public let uncertain: Bool
  /// The sentence after a key that did not go through (``TranscriptUIState/liveDialogNote``), when it belongs to this
  /// occurrence.
  public let note: String?
  /// Index of the region line that holds the cursor `❯`, when exactly one line starts with it.
  public let cursorLine: Int?

  /// Whether `key` may leave the card now.
  public func enabled(_ key: DialogLiveKey) -> Bool { keys.contains(key) }

  /// The line in place of the Enter sentence while a key waits (all keys are off until the answer).
  public var waitingLine: String? {
    waiting.map { UICopy.liveDialogWaiting(UICopy.liveDialogKeyName($0)) }
  }

  /// The line next to the Enter sentence after a key with an unknown result: the keys stay on, so the card keeps
  /// saying what Enter sends.
  public var uncertainLine: String? { waiting == nil && uncertain ? UICopy.liveDialogUncertain : nil }

  /// The Enter sentence for VoiceOver, with the lasting effect.
  public var enterSpoken: String? {
    guard let enterLine else { return nil }
    return lasting ? "\(enterLine) \(UICopy.liveDialogLasting)" : enterLine
  }
}

/// The sentence after a key that did not go through, bound to the occurrence the key was aimed at: the card shows it on
/// every view of that occurrence (`rev`) and never on another occurrence, even within the same wait of the session.
public struct LiveDialogNote: Sendable, Equatable {
  /// The occurrence (`HerdrDialogLive.id`) the key was aimed at.
  public let id: String
  public let text: String

  public init(id: String, text: String) {
    self.id = id
    self.text = text
  }
}

public enum LiveDialogCards {
  /// The live card of `sessionId`, or `nil` when the server sent none, the session is stale, or the card is locked
  /// (an unsupported session, an incompatible app: the card stands as before). `note`: the sentence after the last key
  /// from this screen, shown only on the occurrence it belongs to.
  public static func make(state: AppState, sessionId: String, note: LiveDialogNote?, locked: String?)
    -> LiveDialogCardModel?
  {
    guard locked == nil, let live = state.liveDialog(for: sessionId) else { return nil }
    let session = state.sessions[sessionId]
    let toggle = live.cursorLabel.map(isCheckBox) ?? false
    let enterLine = live.cursorLabel.map {
      toggle ? UICopy.liveDialogEnterToggles($0) : UICopy.liveDialogEnterSends($0)
    }
    let refusal: String? = live.keys.contains(.enter)
      ? nil : live.refuse.map { UICopy.refuseMessage($0) } ?? UICopy.liveDialogEnterUnavailable
    return LiveDialogCardModel(
      sessionId: sessionId,
      live: live,
      title: session?.title ?? "",
      since: session.flatMap { ServerTime.parse($0.stateSince) },
      lead: toggle ? UICopy.liveDialogLeadToggle : UICopy.liveDialogLead,
      enterLine: enterLine,
      lasting: live.lasting == true && enterLine != nil,
      hiddenLine: live.hiddenAbove.map(UICopy.liveDialogHidden),
      operation: live.operation.flatMap { $0.isEmpty ? nil : $0 },
      refusal: refusal,
      keys: state.liveDialogKeys(for: sessionId),
      waiting: state.liveDialogWait(for: sessionId)?.key,
      uncertain: state.liveDialogUncertain(for: sessionId),
      note: note.flatMap { $0.id == live.id ? $0.text : nil },
      cursorLine: live.cursorLabel == nil ? nil : cursorLine(live.text)
    )
  }

  /// Whether the answer to a key aimed at the occurrence `id` comes late: the session shows another occurrence by now,
  /// so its sentence is neither kept nor said. With no card at all the answer is not late (the card that vanished
  /// says nothing, but VoiceOver still hears why the key did nothing).
  public static func isLate(_ id: String, state: AppState, sessionId: String) -> Bool {
    guard let current = state.liveDialog(for: sessionId) else { return false }
    return current.id != id
  }

  /// The sentence a screen keeps: `nil` once the session shows no card or another occurrence.
  public static func kept(_ note: LiveDialogNote?, state: AppState, sessionId: String) -> LiveDialogNote? {
    guard let note, state.liveDialog(for: sessionId)?.id == note.id else { return nil }
    return note
  }

  /// A check box option of a form, after an optional number: the boxes the server reads as one
  /// (`[ ]`, `[x]`, `[X]`, `[✓]`, `[✔]`, `☐`, `☑`, `☒`), with or without a space before the name. Enter toggles it.
  static func isCheckBox(_ label: String) -> Bool {
    label.contains(/^\s*(?:\d+\.\s+)?(?:\[[ xX✓✔]\]|[☐☑☒])/)
  }

  /// The one region line that starts with `❯`; none or two = no highlight.
  static func cursorLine(_ text: String) -> Int? {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let hits = lines.indices.filter { lines[$0].drop(while: { $0 == " " }).hasPrefix("❯") }
    return hits.count == 1 ? hits[0] : nil
  }

  /// The sentence after a key; `nil` = nothing to say (the key went, the result is uncertain and the card says so,
  /// logged out).
  public static func note(_ outcome: DialogKeyOutcome) -> String? {
    switch outcome {
    case .sent, .uncertain, .loggedOut: nil
    case .notShown: UICopy.liveDialogGone
    case .screenChanged: UICopy.liveDialogScreenChanged
    case .notAllowed: UICopy.liveDialogNotAllowed
    case .inFlight: UICopy.liveDialogInFlight
    case .offline: UICopy.liveDialogOffline
    case .expired: UICopy.liveDialogExpired
    case let .refused(reason, message):
      reason.map { UICopy.refuseMessage($0) } ?? message ?? UICopy.liveDialogRefused
    }
  }
}

extension TranscriptRows {
  /// The pending permission that carries the session's live card: the first card without an approve action that is not
  /// a channel card. A session has one dialog on screen, so at most one card shows it.
  static func liveCarrier(view: TranscriptState, session: SessionSummary?, ui: TranscriptUIState, locked: String?)
    -> String?
  {
    guard locked == nil else { return nil }
    return view.pendingPermissions.first { request in
      let card = permissionCard(request, view: view, session: session, ui: ui, locked: locked)
      return card.primaryDecision == nil && !card.hookChannel
    }?.permId
  }
}
