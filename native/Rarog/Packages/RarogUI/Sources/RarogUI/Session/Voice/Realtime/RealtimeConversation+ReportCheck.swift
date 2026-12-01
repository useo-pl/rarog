import Foundation

// The name check of a report the app orders about one session (`orderByApp(_:id:reportOn:)`): its response is held
// until its first words show which session it is about. Owner: voice agent. The app order:
// `RealtimeConversation+AppOrder.swift`; the speech the held text goes to: `RealtimeConversation+Speech.swift`.
//
// Rules:
// - Only an order with a session name is held. The dialog order, an order without a name and every other response
//   flow as before.
// - Held: the response's text goes neither to Soniox nor to the playback, so the phase stays thinking and no answer
//   event names it, until it has ``RealtimeReportCheck/holdWords`` complete words (and the rest of a name that starts
//   within them) or the response is done. Then the check (``RealtimeReportCheck/check(_:name:done:)``).
// - Pass: the held text goes to speech from its first word, in the order it came, and the rest streams as any answer.
// - Miss: nothing of it is spoken. A response still running is cancelled; at its `response.done` its text items are
//   deleted the way a response cut before its audio is fixed (`RealtimeConversation+SpeechBargeIn.swift`), and its
//   other items (a refused tool call, an empty message) with them. Then one more `response.create` with
//   `tool_choice: none`, with no new item and no update before it, so the report's system item is the conversation's
//   last; that response is held and checked the same way.
// - A second miss goes the same way, and there is no third order. The host hears `Handlers.reportDropped` once, with
//   the id of the order's system item, right after that response's `response.done` and its deletes and before the
//   next `Handlers.atBoundary`: the report's responses are gone and nothing of them was heard. The conversation is
//   usually at the thread boundary then, but need not be (a muted microphone, anything else that holds it): a
//   sentence or an order refused inside the call goes at that next `Handlers.atBoundary`. The system item stays:
//   removing it, the note and the app's sentence are the host's.
// - Speech of the user (the barge-in, which moves `turnToken`) during the hold or between the two orders ends the
//   report the way it cuts any app response before its audio: the held text never plays and leaves the conversation,
//   the cut names the kind app, unheard, nothing is ordered again and the host hears no drop.
// - A response that fails or ends incomplete orders nothing more and is no miss. Held to its end, it is checked
//   there: a pass speaks what came, anything else is deleted unheard, with no drop for the host.
// - From the order until the release or the drop the conversation is off the thread boundary, also between the
//   cancelled response and the second order: no other app order and no app sentence comes between.
// - A tool call in a held report is refused as in every app response.
// - `client.log` gets counts only, never the text, the name or the turn: `report missed its name at order 1, <n>
//   words held`, `report ordered again`, `report dropped at order 2, <n> words held`. The usage of a cancelled
//   response is accounted as any other.

extension RealtimeConversation {
  /// The report order in flight (`orderByApp(_:id:reportOn:)`).
  struct ReportOrder {
    /// The session name the report has to say.
    let name: String
    /// The id of the order's system item, for the host when the report is dropped.
    let itemId: String?
    /// `turnToken` at the order: speech of the user moves it on, and the report ends with it.
    let token: Int
    /// 1 for the first order, 2 for the second.
    var attempt = 1
    /// The response of the current order once created; `nil` while it is only ordered.
    var response: String?
    /// The text of that response so far, all its items joined, as the check reads it.
    var text = ""
    /// Its text events while held, in the order they came.
    var held: [HeldText] = []
    /// The check missed: the response is dropped, ended or not.
    var missed = false
    /// The items the current order's response added, text or not, which a drop deletes.
    var items: [String] = []
  }

  /// A text event of a held report.
  enum HeldText {
    case delta(item: String, text: String)
    case done(item: String)
  }

  /// What follows a held report's `response.done` once the conversation handled it.
  enum ReportStep {
    /// The first order missed: the second goes now.
    case again
    /// The second order missed: the report is dropped.
    case dropped
  }

  /// A report of the current exchange is not settled: the conversation stays off the thread boundary.
  var reportPending: Bool { report?.token == turnToken }

  /// The order just sent is a report about the session `name`: its responses are held and checked.
  func holdReport(on name: String, itemId: String?) {
    report = ReportOrder(name: name, itemId: itemId, token: turnToken)
  }

  /// `response.created`: the first response of kind app after the order is the report's (also a retry's).
  func reportResponseCreated(_ id: String) {
    guard reportPending, report?.response == nil, created[id]?.kind == .app, !interrupted.contains(id) else { return }
    report?.response = id
  }

  /// An assistant item or a tool call item joined the conversation. While the report's response runs it is the only
  /// response (the order went at the thread boundary, which stays closed), so the item is its own.
  func reportItemAdded(_ id: String) {
    guard reportPending, report?.response != nil, report?.items.contains(id) == false else { return }
    report?.items.append(id)
  }

  /// A text delta: true when the report holds it (it goes to speech at the release, or never).
  func holdReportText(_ text: String, response: String, item: String) -> Bool {
    guard reportPending, var held = report, held.response == response, !held.missed else { return false }
    // Kept for the fixes as `speak` keeps it, so a cut deletes the item at OpenAI unheard.
    if tts.written[response]?.contains(item) != true { tts.written[response, default: []].append(item) }
    held.held.append(.delta(item: item, text: text))
    held.text += text
    report = held
    switch RealtimeReportCheck.check(held.text, name: held.name, done: false) {
    case .hold: break
    case .pass: releaseReport()
    case .miss: missReport(response, running: true)
    }
    return true
  }

  /// The end of an item's text: true when the report holds it.
  func holdReportTextDone(response: String, item: String) -> Bool {
    guard reportPending, report?.response == response, report?.missed == false else { return false }
    report?.held.append(.done(item: item))
    return true
  }

  /// `response.done`, before the conversation handles it: the last check of a held report. What follows comes after
  /// the conversation handled the done (``reportAfterDone(_:)``), so the deletes of a miss go out first.
  func reportResponseDone(_ id: String, status: String) -> ReportStep? {
    guard let held = report else { return nil }
    guard held.token == turnToken else {
      // Speech ended the report; the cut already did what a cut does.
      report = nil
      return nil
    }
    guard held.response == id else { return nil }
    let ended = status == "failed" || status == "incomplete"
    if !held.missed {
      let verdict = RealtimeReportCheck.check(held.text, name: held.name, done: true)
      if verdict == .pass {
        releaseReport()
        return nil
      }
      if ended {
        dropUnheard(id, running: false)
      } else {
        missReport(id, running: false)
      }
    }
    // Items without text (a refused tool call, an empty message) leave too; the fix deletes the text items.
    for item in held.items where tts.written[id]?.contains(item) != true { send(RealtimeClientEvent.deleteItem(item)) }
    guard !ended else {
      settleReport(id)
      return nil
    }
    return held.attempt == 1 ? .again : .dropped
  }

  /// After the conversation handled the done of a missed report: the second order, or the drop for the host.
  func reportAfterDone(_ step: ReportStep?) {
    guard let step, var held = report, held.token == turnToken, let response = held.response else { return }
    if case .ended = phase { return }
    settleReport(response)
    switch step {
    case .again:
      held.attempt = 2
      held.response = nil
      held.text = ""
      held.held = []
      held.missed = false
      // The first response's items left at its done; the second deletes only its own.
      held.items = []
      report = held
      order(.app)
      handlers.diagnostic(.reportOrderedAgain)
    case .dropped:
      handlers.diagnostic(.reportDropped(words: RealtimeReportCheck.words(held.text).count))
      handlers.reportDropped(held.itemId)
    }
    updatePhase()
  }

  /// The held text goes to speech from its first word, in the order it came; the rest of the response streams.
  private func releaseReport() {
    guard let held = report, let response = held.response else { return }
    report = nil
    for event in held.held {
      switch event {
      case let .delta(item, text): speak(text, response: response, item: item)
      case let .done(item): speechTextDone(item: item)
      }
    }
  }

  /// The check missed: the response is dropped unheard.
  private func missReport(_ response: String, running: Bool) {
    report?.missed = true
    dropUnheard(response, running: running)
    guard let held = report, held.attempt == 1 else { return }
    handlers.diagnostic(.reportMissed(words: RealtimeReportCheck.words(held.text).count))
  }

  /// Nothing of the response plays, as with a response a cut dropped before its audio: cancelled while it runs, its
  /// text items deleted at its `response.done`. A cut until the report settles still names it.
  private func dropUnheard(_ response: String, running: Bool) {
    interrupted.insert(response)
    if running { send(RealtimeClientEvent.responseCancel(response)) }
    speechResponseCancelled(response)
  }

  /// The report's response is settled: a later cut does not name it again.
  private func settleReport(_ response: String) {
    cutReported.insert(response)
    report = nil
  }
}

/// The name check of a held report, the same as `reportCheck` of the voice loop measurement: the words of a text
/// are its runs of letters and digits after compatibility decomposition, without marks, lowercased, with "ł" as "l".
enum RealtimeReportCheck {
  /// Words a report's text is held for before its name check.
  static let holdWords = 8

  enum Verdict: Equatable {
    case hold
    case pass
    case miss
  }

  /// The normalized words of `text`. Scalars, not characters, as the script's regular expressions see them.
  static func words(_ text: String) -> [String] {
    let stripped = text.decomposedStringWithCompatibilityMapping.unicodeScalars.filter { !isMark($0) }
    let lowered = String(String.UnicodeScalarView(stripped)).lowercased()
    var words: [String] = []
    var word = String.UnicodeScalarView()
    for scalar in lowered.unicodeScalars {
      if isLetterOrNumber(scalar) {
        // "ł" has no decomposition, so the marks' removal leaves it.
        word.append(scalar == "\u{0142}" ? "l" : scalar)
      } else if !word.isEmpty {
        words.append(String(word))
        word = String.UnicodeScalarView()
      }
    }
    if !word.isEmpty { words.append(String(word)) }
    return words
  }

  /// The words of `name` start within the first `within` words of `text`.
  static func names(_ text: String, _ name: String, within: Int = holdWords) -> Bool {
    names(words(text), words(name), within: within)
  }

  /// `hold` while the response runs and its complete words (the text up to its last white space) are fewer than
  /// ``holdWords`` plus the name's further words, so a name that starts at the last of them can complete; then
  /// `pass` when the name starts within the first ``holdWords`` words, else `miss`. A done text is checked whole.
  static func check(_ text: String, name: String, done: Bool) -> Verdict {
    let complete = words(done ? text : upToLastWhiteSpace(text))
    let nameWords = words(name)
    if !done && complete.count < holdWords + max(0, nameWords.count - 1) { return .hold }
    return names(complete, nameWords, within: holdWords) ? .pass : .miss
  }

  private static func names(_ words: [String], _ name: [String], within: Int) -> Bool {
    guard !name.isEmpty else { return false }
    var start = 0
    while start < within, start + name.count <= words.count {
      if words[start..<start + name.count].elementsEqual(name) { return true }
      start += 1
    }
    return false
  }

  /// The text without its last run of non-white-space scalars: what a later delta can no longer extend.
  private static func upToLastWhiteSpace(_ text: String) -> String {
    var scalars = text.unicodeScalars
    while let last = scalars.last, !isWhiteSpace(last) { scalars.removeLast() }
    return String(scalars)
  }

  /// Unicode marks (`\p{M}`), which the decomposition splits off letters.
  private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .nonspacingMark, .spacingMark, .enclosingMark: true
    default: false
    }
  }

  /// Letters and digits (`\p{L}`, `\p{N}`): the characters of a word.
  private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber,
      .letterNumber, .otherNumber:
      true
    default: false
    }
  }

  /// White space as the script's `\s` reads it: the space separators, tab to carriage return, the line and
  /// paragraph separators and the byte order mark.
  private static func isWhiteSpace(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x09...0x0D, 0x2028, 0x2029, 0xFEFF: true
    default: scalar.properties.generalCategory == .spaceSeparator
    }
  }
}
