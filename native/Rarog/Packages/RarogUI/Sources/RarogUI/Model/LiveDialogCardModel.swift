import Foundation
import RarogContract
import RarogCore

// The live dialog card: the dialog region of the pane as text with the keys Esc ↑ ↓ Enter (and ← → when the server
// sends side keys), drawn in place of a card without buttons (the dialog in the terminal card, a permission card
// without an approve action, a question the phone cannot answer) when the server sends the session's
// `herdrDialogLive`. Pure functions of core state,
// tested on macOS; the view is `Session/Cards/LiveDialogCard.swift`. A card with buttons never gets it. Owner: cards.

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
  /// Keys the card may send now (``AppState/liveDialogKeys(for:)`` and ``AppState/liveDialogSideKeys(for:)``): none
  /// while a key waits for its answer.
  public let keys: [DialogKeyName]
  /// The key of this session on its way to the pane.
  public let waiting: DialogKeyName?
  /// The last key on this view ended without a definitive answer.
  public let uncertain: Bool
  /// The sentence after a key that did not go through (``TranscriptUIState/liveDialogNote``), when it belongs to this
  /// occurrence.
  public let note: String?
  /// Index of the region line that holds the cursor `❯`, when exactly one line starts with it.
  public let cursorLine: Int?

  /// Whether `key` may leave the card now.
  public func enabled(_ key: DialogKeyName) -> Bool { keys.contains(key) }

  /// The keys the row draws before Enter, in order: Esc ↑ ↓, then ← → when the server sends them as side keys. The
  /// row follows the server's lists, not the keys on now, so it keeps its keys while one waits, unless a new revision
  /// of the card drops the side keys. Never Enter: those keys
  /// are system buttons, which also fire on Space with keyboard focus, and Enter leaves only by gesture.
  public var keysBeforeEnter: [DialogKeyName] {
    let side = live.extraKeys ?? []
    let sideKeys = [DialogLiveSideKey.left, .right].filter(side.contains).map(DialogKeyName.init)
    return ([DialogKeyName.escape, .up, .down] + sideKeys).filter { $0 != .enter }
  }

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
      keys: state.liveDialogKeys(for: sessionId).map(DialogKeyName.init)
        + state.liveDialogSideKeys(for: sessionId).map(DialogKeyName.init),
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
  /// The pending permission that carries the session's live card: the first card without an approve action, from the
  /// screen, or from the consent channel while its hook waits for the decision (pending or sent, not unsupported). A
  /// channel card past its decision or unsupported has no buttons by its own rule and keeps its sentence; when only
  /// cards past their decision stand, the dialog in the terminal card carries the live card next to them
  /// (`AppState.herdrDialogShown`). A session has one dialog on screen, so at most one card shows it.
  static func liveCarrier(view: TranscriptState, session: SessionSummary?, ui: TranscriptUIState, locked: String?)
    -> String?
  {
    guard locked == nil else { return nil }
    return view.pendingPermissions.first { request in
      guard !request.isHookChannel || request.isHookAwaitingDecision else { return false }
      return permissionCard(request, view: view, session: session, ui: ui, locked: locked).primaryDecision == nil
    }?.permId
  }

  /// The pending question that carries the session's live card: the first one the phone cannot answer from its card
  /// (``QuestionCardModel/answerable(_:)``), such as the pause after an API refusal whose options are all
  /// terminal-only. A permission carrier (``liveCarrier(view:session:ui:locked:)``) keeps the live card, so the
  /// session still shows it on one card only.
  static func liveQuestionCarrier(
    view: TranscriptState, session: SessionSummary?, ui: TranscriptUIState, locked: String?
  ) -> String? {
    guard locked == nil, liveCarrier(view: view, session: session, ui: ui, locked: locked) == nil else { return nil }
    return view.pendingQuestions.first { !QuestionCardModel.answerable($0) }?.qId
  }
}
