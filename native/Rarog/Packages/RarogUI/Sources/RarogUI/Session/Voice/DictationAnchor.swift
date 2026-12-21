import Foundation

// Dictation at the cursor under the dictation-first rule (`DictationFirstPolicy`): where a recording writes in the
// message field, and what a caret move or an edit does to it. Pure, tested on macOS (`DictationAnchorTests`).
// Owner: dictation.

/// The stretch of the field one recording writes (`segment`): the separator before the dictated words, the words and
/// the space before the text after them. The insertion point is the caret: the stretch lives while the caret stands
/// right after its words (`caret`), and a caret put elsewhere ends it there and starts an empty one at the caret.
///
/// - A caret move to another place ends the stretch: its words become the person's text and the recording starts
///   from empty buffers (`VoiceRecorder.rebase`). Moving an empty stretch needs no rebase, so a caret dragged over
///   the field rebases once.
/// - A selection that is not empty waits: the stretch stays where it is and keeps taking the words; the selection
///   stays on the same text. A recording that ends meanwhile puts its last words in at that last place.
/// - An edit before the stretch moves it; an edit touching it or after it ends it and starts an empty one at the caret
///   (an unfocused field: where the edit ended), never at the end of the field.
/// - A caret move in a field without focus is not heard: the stretch stays in place.
/// - Lengths and places are UTF-16 units (`NSRange`); a place inside a composed character moves to its start. Text is
///   compared unit for unit (`same`), so a change to canonically equivalent text counts as a change.
struct DictationAnchor: Equatable {
  /// The field as the anchor last saw it.
  private(set) var field: String
  /// The stretch this recording writes, in `field`.
  private(set) var segment: NSRange
  /// The text the last write gave the stretch; the field may hold it with its own punctuation (`adopt`).
  private var given = ""
  /// The length of the separator at the start of the stretch.
  private var lead = 0
  /// The length of the dictated words after the separator.
  private var words = 0
  /// The buffers of the recording start from its first word: no rebase happened yet, so the first word carries no
  /// space of its own and the stretch puts one before it. After a rebase the words come with their own spaces.
  private var fresh = true

  /// - Parameter caret: the caret of a focused field; `nil` puts the stretch at the end of the field.
  init(field: String, caret: Int?) {
    self.field = field
    segment = NSRange(location: Self.place(caret, in: field), length: 0)
  }

  /// Where a caret that follows the dictation stands: right after the dictated words, before the space in front of
  /// the text after them.
  var caret: Int { segment.location + lead + words }

  /// One write of the dictation into the field.
  struct Write: Equatable {
    /// The range the write replaces, in the field before it.
    let range: NSRange
    let replacement: String
    /// The field's selection after the write.
    let selection: NSRange
  }

  /// The stretch now shows `dictated`. `selection` is the field's selection before the write: a caret at the end of
  /// the dictated words follows them, anything else stays on the same text. `nil`: the field already shows it.
  mutating func write(_ dictated: String, selection: NSRange) -> Write? {
    let text = field as NSString
    let head = text.substring(to: segment.location)
    let tail = text.substring(from: NSMaxRange(segment))
    let piece = Self.piece(dictated, head: head, tail: tail, fresh: fresh)
    let old = segment
    let oldCaret = caret
    guard !Self.same(given, piece.text) else { return nil }
    lead = piece.lead
    words = piece.words
    given = piece.text
    let length = (piece.text as NSString).length
    segment = NSRange(location: old.location, length: length)
    field = text.replacingCharacters(in: old, with: piece.text)
    let delta = length - old.length
    let next: NSRange
    if selection.length == 0, selection.location == oldCaret {
      next = NSRange(location: caret, length: 0)
    } else {
      let end = NSMaxRange(segment)
      let map = { (point: Int) -> Int in
        if old.length == 0 { return point < old.location ? point : point + delta }
        if point <= old.location { return point }
        if point >= NSMaxRange(old) { return point + delta }
        return min(point, end)
      }
      let start = map(selection.location)
      next = NSRange(location: start, length: max(0, map(NSMaxRange(selection)) - start))
    }
    return Write(range: old, replacement: piece.text, selection: next)
  }

  /// The field holds other text than the anchor wrote, with no edit reported: smart punctuation stores dictated text
  /// with its own characters (`'` as `’`, `--` as `—`). A change inside the stretch stays in it, so the next write
  /// replaces it; a change before the stretch moves it. A change across an end of the stretch ends it, like an edit of
  /// unknown range (`edited`). The recording keeps its buffers, so no word is lost.
  /// - Parameter selection: a selection in the text the anchor wrote.
  /// - Returns: that selection on the same text in `actual`; one inside the changed characters is approximate.
  mutating func adopt(field actual: String, selection: NSRange) -> NSRange {
    let old = Array(field.utf16)
    let new = Array(actual.utf16)
    let shared = min(old.count, new.count)
    var start = 0
    while start < shared, old[start] == new[start] { start += 1 }
    var tail = 0
    while tail < shared - start, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
    let end = old.count - tail
    let delta = new.count - old.count
    if end <= segment.location {
      segment.location += delta
      field = actual
    } else if start >= segment.location, end <= NSMaxRange(segment) {
      segment.length += delta
      words = max(0, words + delta)
      field = actual
    } else if start >= NSMaxRange(segment) {
      field = actual
    } else {
      _ = edited(field: actual, edit: nil, selection: selection)
    }
    let map = { (point: Int) -> Int in
      if point <= start { return point }
      if point >= end { return point + delta }
      return Self.place(min(point, end + delta), in: actual)
    }
    let first = map(selection.location)
    return NSRange(location: first, length: max(0, map(NSMaxRange(selection)) - first))
  }

  /// The caret or the selection of a focused field moved. `field` is the field's text now: one that differs from
  /// what the anchor saw belongs to an edit the field reports next (`edited`), which settles the caret.
  /// - Returns: `true` when the recording must start from empty buffers (`VoiceRecorder.rebase`).
  mutating func moved(selection: NSRange, field: String) -> Bool {
    guard Self.same(field, self.field), selection.length == 0 else { return false }
    let place = Self.place(selection.location, in: field)
    guard place != caret else { return false }
    return reanchor(at: place)
  }

  /// The field changed other than by the dictation's own write: typing, a paste, text from code.
  /// - Parameters:
  ///   - edit: the range the change replaced in the field before it; `nil` when the field does not know it, which
  ///     counts as the whole field.
  ///   - selection: the selection of a focused field after the change; `nil` without focus.
  /// - Returns: `true` when the recording must start from empty buffers (`VoiceRecorder.rebase`).
  mutating func edited(field new: String, edit: NSRange?, selection: NSRange?) -> Bool {
    guard !Self.same(new, field) else { return false }
    let oldLength = (field as NSString).length
    let delta = (new as NSString).length - oldLength
    field = new
    let edit = edit.map { range in
      let location = min(max(0, range.location), oldLength)
      return NSRange(location: location, length: min(max(0, range.length), oldLength - location))
    } ?? NSRange(location: 0, length: oldLength)
    let start = segment.location
    if NSMaxRange(edit) < start || (edit.length > 0 && NSMaxRange(edit) == start) {
      segment.location += delta
      guard let selection, selection.length == 0 else { return false }
      let place = Self.place(selection.location, in: new)
      return place == caret ? false : reanchor(at: place)
    }
    let place = selection.flatMap { $0.length == 0 ? $0.location : nil } ?? (NSMaxRange(edit) + delta)
    return reanchor(at: Self.place(place, in: new))
  }

  /// Ends the stretch where it stands and starts an empty one at `place`.
  private mutating func reanchor(at place: Int) -> Bool {
    let rebase = segment.length > 0
    segment = NSRange(location: place, length: 0)
    given = ""
    lead = 0
    words = 0
    if rebase { fresh = false }
    return rebase
  }

  /// The same text unit for unit. Swift's `==` takes canonically equivalent text as equal (a decomposed "é" and the
  /// composed one) although its UTF-16 places differ, and every range here is in UTF-16 units.
  static func same(_ one: String, _ other: String) -> Bool {
    one.utf16.elementsEqual(other.utf16)
  }

  /// A place in the field: `nil`, one past the end or before the start puts it at the end; a place inside a
  /// composed character moves to its start.
  static func place(_ caret: Int?, in field: String) -> Int {
    let text = field as NSString
    guard let caret, caret >= 0, caret < text.length else { return text.length }
    return text.rangeOfComposedCharacterSequence(at: caret).location
  }

  /// The stretch's text for `dictated` between `head` and `tail`. Nothing dictated: an empty stretch. After white space
  /// or at the start of the field the words' leading spaces go; the first words of a recording after a word get one
  /// space; one space goes before a tail that starts with a letter or a digit (`VoiceFieldText.gap`).
  static func piece(
    _ dictated: String, head: String, tail: String, fresh: Bool
  ) -> (text: String, lead: Int, words: Int) {
    var words = Substring(dictated)
    let afterSpace = head.last.map(\.isWhitespace) ?? true
    if afterSpace { words = words.drop { $0 == " " } }
    guard !words.isEmpty else { return ("", 0, 0) }
    let lead = fresh && !afterSpace && !(words.first?.isWhitespace ?? false) ? " " : ""
    let gap = VoiceFieldText.gap(after: words, before: tail)
    return (lead + words + gap, (lead as NSString).length, (String(words) as NSString).length)
  }
}
