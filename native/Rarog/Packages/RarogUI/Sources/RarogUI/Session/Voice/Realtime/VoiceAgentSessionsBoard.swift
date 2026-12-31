import Foundation

// The board of the voice conversation across sessions and its event queue: pure logic, no I/O and no clock of its own
// (every moment comes in as a parameter). Owner: voice agent.
//
// - One line per session: the list state and `asksOwner` as the list gives them, the dialog, the session's
//   `conversation` token, the prompts this voice conversation sent to it, whether the conversation pointed at it as
//   the discussed session, and the list state the model last heard.
// - Every picture is the whole set of catalog sessions. A session missing from it left the catalog: its line and its
//   waiting event go. A session seen for the first time is a baseline and gives no event, so the first picture of a
//   conversation gives none.
// - A picture can name sessions it knows nothing of now (`held`: whether the conversation is from Google Vertex is not
//   known for a moment). Their lines and waiting events stay as they are, and nothing of them is delivered
//   (``VoiceAgentSessionsBoard/next(holding:)``) until a picture shows them again.
// - The board compares each picture with its own lines, not with the previous picture, so the same picture twice, or
//   a picture that skips the steps in between, gives no repeat and no lost event.
// - Events come from the condition of a session (works, stands on a dialog, failed, asks the owner, anything else),
//   not from the raw list state: finished then seen is one condition. A new condition counts only once it has held
//   for ``VoiceAgentSessionsBoard/debounce``; a change that flips back inside the window gives no event.
// - Events: an end of turn (from working, also in the background, into any state without work, also `seen` when
//   another device took the result); asks the owner (instead of the end of turn, or later, when the catalog says so);
//   stands on a dialog (its kind and first line); an error. The pick-up of a result (finished to seen-by-voice) is
//   no event.
// - The queue holds at most one event per session; a newer one replaces it. A waiting event loses validity at once,
//   without the window, when its dialog is gone, the session works again, left the catalog or started a new
//   conversation. A dropped event's session counts from its current condition, so a dialog or a stop that comes back
//   is queued again.
// - A board can take over another board's lines of given sessions (``VoiceAgentSessionsBoard/adopt(_:from:)``): the
//   line comes with its pending change and its waiting event, so the window counts from the change's real start and
//   the event stays one per session, valid under this board's rules. A line with nothing pending and nothing waiting
//   is not taken: this board's next picture is its baseline.
// - A resumed conversation gets from outside which sessions belonged to the asleep one
//   (``VoiceAgentSessionsBoard/join(_:)``) and the events of what changed while it slept
//   (``VoiceAgentSessionsBoard/seed(_:)``, ``VoiceAgentSessionsBoard/resumeEvent``), because its first picture is a
//   baseline and gives none.
// - Delivery: a session standing on a dialog goes first, then the oldest change. A dialog always gets its own
//   delivery; any other event of a session of this conversation (a prompt sent to it, or pointed at as discussed)
//   gets a report; events of sessions outside the conversation merge into one app sentence. Who gets what is decided
//   when the queue is read. Reading does not take: only ``VoiceAgentSessionsBoard/delivered(_:)`` removes.

/// One event of the board: what changed in a session and since when.
struct VoiceAgentSessionEvent: Sendable, Equatable {
  enum Kind: Sendable, Equatable {
    /// The turn ended: from working into a state without work.
    case turnEnded
    /// The session waits for input and its newest message asks the owner.
    case asksOwner
    /// A permission or a question stands, with its kind and first line.
    case dialog(VoiceAgentSessionRow.Dialog)
    case failed
  }

  let sessionId: String
  let kind: Kind
  /// The moment of the change, before the debounce window.
  let since: Date
}

/// The lines of the catalog sessions and the queue of their events in one voice conversation.
struct VoiceAgentSessionsBoard: Sendable, Equatable {
  /// What one picture says of one session.
  struct Observation: Sendable, Equatable {
    let sessionId: String
    let state: VoiceAgentListState
    /// From the catalog.
    let asksOwner: Bool
    /// The standing dialog; `nil` outside the `dialog` state.
    let dialog: VoiceAgentSessionRow.Dialog?
    /// The catalog's `conversation` token; `nil` = unknown.
    let conversation: String?

    init(
      sessionId: String, state: VoiceAgentListState, asksOwner: Bool = false,
      dialog: VoiceAgentSessionRow.Dialog? = nil, conversation: String? = nil
    ) {
      self.sessionId = sessionId
      self.state = state
      self.asksOwner = asksOwner
      self.dialog = dialog
      self.conversation = conversation
    }

    fileprivate var condition: Condition {
      switch state {
      case .working, .workingBackground: return .working
      case .dialog: return .dialog(dialog ?? .init(kind: "dialog", line: nil))
      case .failed: return .failed
      case .finished, .markedUnread, .seen, .seenByVoice, .other: return asksOwner ? .asks : .still
      }
    }
  }

  /// One session's line.
  struct Line: Sendable, Equatable {
    /// The newest picture's list state.
    var state: VoiceAgentListState
    var asksOwner: Bool
    var dialog: VoiceAgentSessionRow.Dialog?
    var conversation: String?
    /// Prompts this voice conversation sent to the session.
    var prompts = 0
    /// The conversation pointed at the session as the discussed one.
    var discussed = false
    /// The session belonged to the asleep conversation this one resumes (``VoiceAgentSessionsBoard/join(_:)``).
    var resumed = false
    /// The list state the model last heard; `nil` = nothing yet.
    var heard: VoiceAgentListState?
    /// The condition that last held for the window.
    fileprivate var settled: Condition
    /// A newer condition and the moment it began, until it holds for the window or flips back.
    fileprivate var pending: (condition: Condition, since: Date)?

    /// A prompt went to it, the conversation pointed at it, or it belonged to the asleep conversation this one
    /// resumes.
    var inConversation: Bool { prompts > 0 || discussed || resumed }

    static func == (lhs: Line, rhs: Line) -> Bool {
      lhs.state == rhs.state && lhs.asksOwner == rhs.asksOwner && lhs.dialog == rhs.dialog
        && lhs.conversation == rhs.conversation && lhs.prompts == rhs.prompts && lhs.discussed == rhs.discussed
        && lhs.resumed == rhs.resumed && lhs.heard == rhs.heard && lhs.settled == rhs.settled
        && lhs.pending?.condition == rhs.pending?.condition && lhs.pending?.since == rhs.pending?.since
    }
  }

  /// What the conversation does with the next waiting events.
  enum Delivery: Sendable, Equatable {
    /// A session of this conversation: the model reports its turn.
    case report(VoiceAgentSessionEvent)
    /// A standing dialog, of any session: the model says so.
    case dialog(VoiceAgentSessionEvent)
    /// Sessions outside the conversation: one fixed sentence of the app, no model.
    case appSentence([VoiceAgentSessionEvent])
  }

  /// How long a new condition must hold before it counts.
  static let debounce: TimeInterval = 3

  private(set) var lines: [String: Line] = [:]
  /// The waiting events, at most one per session, in the order they settled.
  private(set) var queue: [VoiceAgentSessionEvent] = []

  /// When the next pending change will have held for the window; `nil` = none pending.
  var nextDue: Date? {
    lines.values.compactMap { $0.pending.map { $0.since.addingTimeInterval(Self.debounce) } }.min()
  }

  /// A full picture of the catalog sessions at `now`; `held`: sessions of the catalog this picture knows nothing of.
  mutating func observe(_ picture: [Observation], held: Set<String> = [], at now: Date) {
    // Until this picture nothing was seen to change, so what held until `now` settles first.
    advance(to: now)
    let ids = Set(picture.map(\.sessionId)).union(held)
    for gone in lines.keys where !ids.contains(gone) { lines[gone] = nil }
    queue.removeAll { !ids.contains($0.sessionId) }
    for observation in picture {
      apply(observation, at: now)
    }
  }

  /// Settles every pending change that has held for the window by `now`.
  mutating func advance(to now: Date) {
    let ripe = lines.compactMap { id, line -> (String, Date)? in
      guard let pending = line.pending, now.timeIntervalSince(pending.since) >= Self.debounce else { return nil }
      return (id, pending.since)
    }
    // The oldest change first; at the same moment, by session id, so the order does not depend on the dictionary.
    for (id, _) in ripe.sorted(by: { ($0.1, $0.0) < ($1.1, $1.0) }) {
      guard var line = lines[id], let pending = line.pending else { continue }
      let previous = line.settled
      line.settled = pending.condition
      line.pending = nil
      lines[id] = line
      if let kind = Self.event(from: previous, to: pending.condition) {
        enqueue(VoiceAgentSessionEvent(sessionId: id, kind: kind, since: pending.since))
      }
    }
  }

  /// The next delivery, without taking it; events of the sessions in `held` wait.
  func next(holding held: Set<String> = []) -> Delivery? {
    let queue = queue.filter { !held.contains($0.sessionId) }
    if let dialog = queue.filter(\.isDialog).min(by: { $0.since < $1.since }) { return .dialog(dialog) }
    guard let first = queue.min(by: { $0.since < $1.since }) else { return nil }
    if lines[first.sessionId]?.inConversation == true { return .report(first) }
    return .appSentence(queue.filter { lines[$0.sessionId]?.inConversation != true })
  }

  /// Takes over the lines of `sessionIds` from `other` with their waiting events: the settled condition, the pending
  /// change with the moment it began, and the event in the queue. From then on this board's rules apply to them. A line
  /// with no pending change and no waiting event is not taken over: nothing of it is news, so this board's next
  /// picture is its baseline, as for any session seen for the first time. A session this board already has keeps its
  /// own line; `other` loses the named sessions either way.
  mutating func adopt(_ sessionIds: Set<String>, from other: inout VoiceAgentSessionsBoard) {
    var taken: Set<String> = []
    for id in sessionIds {
      guard let line = other.lines.removeValue(forKey: id), lines[id] == nil,
        line.pending != nil || other.queue.contains(where: { $0.sessionId == id })
      else { continue }
      lines[id] = line
      taken.insert(id)
    }
    // In the other board's order, the order in which they settled there.
    for event in other.queue where taken.contains(event.sessionId) { enqueue(event) }
    other.queue.removeAll { sessionIds.contains($0.sessionId) }
  }

  /// The conversation delivered `delivery`: its events leave the queue.
  mutating func delivered(_ delivery: Delivery) {
    let taken: [VoiceAgentSessionEvent] =
      switch delivery {
      case .report(let event), .dialog(let event): [event]
      case .appSentence(let events): events
      }
    queue.removeAll { taken.contains($0) }
  }

  /// This voice conversation sent a prompt to the session.
  mutating func promptSent(to sessionId: String) {
    lines[sessionId]?.prompts += 1
  }

  /// The conversation pointed at the session as the discussed one.
  mutating func pointedAt(_ sessionId: String) {
    lines[sessionId]?.discussed = true
  }

  /// The sessions of the asleep conversation this one resumes: each one with a line counts as a session of this
  /// conversation from now on, so its events get a report.
  mutating func join(_ sessionIds: Set<String>) {
    for id in sessionIds where lines[id] != nil { lines[id]?.resumed = true }
  }

  /// Events that come from outside the pictures (a resume gives what changed while the conversation slept), in their
  /// order: each one with a line waits in the queue under this board's rules, one per session, as if it had settled
  /// here. An event of a session without a line is dropped.
  mutating func seed(_ events: [VoiceAgentSessionEvent]) {
    for event in events where lines[event.sessionId] != nil { enqueue(event) }
  }

  /// The model heard the session's current list state.
  mutating func heard(_ sessionId: String) {
    guard let state = lines[sessionId]?.state else { return }
    lines[sessionId]?.heard = state
  }

  /// The event a session of an asleep conversation gives when the conversation resumes, as if a board had watched it
  /// while it slept: it worked at the sleep (`workedAtSleep`, from a fresh picture), stands now in a condition without
  /// work, and its conversation token is the one of the sleep. `nil` otherwise: it did not work then, works again, or
  /// started a new conversation (or either token is unknown). `since`: the moment of the change.
  static func resumeEvent(
    workedAtSleep: Bool, conversationAtSleep: String?, now observation: Observation, since: Date
  ) -> VoiceAgentSessionEvent? {
    guard workedAtSleep, let before = conversationAtSleep, observation.conversation == before,
      let kind = event(from: .working, to: observation.condition)
    else { return nil }
    return VoiceAgentSessionEvent(sessionId: observation.sessionId, kind: kind, since: since)
  }

  /// The event the condition of `observation` stands for on its own (a notification about the session asks for its
  /// report): a dialog, an error, an ask, or the end of a turn; `nil` while it works.
  static func standingEvent(_ observation: Observation, since: Date) -> VoiceAgentSessionEvent? {
    guard let kind = observation.condition.kind else { return nil }
    return VoiceAgentSessionEvent(sessionId: observation.sessionId, kind: kind, since: since)
  }

  // MARK: - Rules

  private mutating func apply(_ observation: Observation, at now: Date) {
    let id = observation.sessionId
    let condition = observation.condition
    guard var line = lines[id] else {
      lines[id] = Line(
        state: observation.state, asksOwner: observation.asksOwner, dialog: observation.dialog,
        conversation: observation.conversation, settled: condition)
      return
    }
    let newConversation =
      line.conversation != nil && observation.conversation != nil && observation.conversation != line.conversation
    line.state = observation.state
    line.asksOwner = observation.asksOwner
    line.dialog = observation.dialog
    line.conversation = observation.conversation ?? line.conversation
    if newConversation {
      // Nothing of the old conversation is news any more: its waiting event and its pending change go, and the line
      // counts from where the session stands now.
      queue.removeAll { $0.sessionId == id }
      line.settled = condition
      line.pending = nil
    } else if let waiting = queue.first(where: { $0.sessionId == id }),
      condition == .working || (waiting.isDialog && waiting.kind != condition.kind)
    {
      queue.removeAll { $0.sessionId == id }
      // A session that works again counts from its work, so a stop that comes back is an event again. A dialog that
      // is gone counts from the neutral condition, so what stands instead (an error, an ask, another dialog) and a
      // dialog that comes back are announced once they held for the window.
      line.settled = condition == .working ? .working : .still
      line.pending = nil
    }
    if condition == line.settled {
      line.pending = nil
    } else if line.pending?.condition != condition {
      line.pending = (condition, now)
    }
    lines[id] = line
  }

  private mutating func enqueue(_ event: VoiceAgentSessionEvent) {
    queue.removeAll { $0.sessionId == event.sessionId }
    queue.append(event)
  }

  private static func event(from previous: Condition, to next: Condition) -> VoiceAgentSessionEvent.Kind? {
    switch (previous, next) {
    case (_, .working): return nil
    case (.working, _): return next.kind
    case (_, .dialog) where previous != next: return next.kind
    case (_, .failed) where previous != .failed: return .failed
    // From any other condition, so an ask after a dialog or an error counts whether or not its event was delivered.
    case (_, .asks) where previous != .asks: return .asksOwner
    default: return nil
    }
  }
}

/// What the board tracks of a session: the part of the list state that makes an event.
private enum Condition: Sendable, Equatable {
  case working
  case dialog(VoiceAgentSessionRow.Dialog)
  case failed
  /// No work and the newest message asks the owner.
  case asks
  /// No work, nothing asked: finished, seen, done and the rest.
  case still

  /// The event of entering this condition after work; `nil` for work itself.
  var kind: VoiceAgentSessionEvent.Kind? {
    switch self {
    case .working: nil
    case .dialog(let dialog): .dialog(dialog)
    case .failed: .failed
    case .asks: .asksOwner
    case .still: .turnEnded
    }
  }
}

extension VoiceAgentSessionEvent {
  fileprivate var isDialog: Bool {
    if case .dialog = kind { return true }
    return false
  }
}
