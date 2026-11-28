import Foundation

/// Sklejenie dyktowania z polem wiadomości. Czyste, testowane na macOS.
/// Właściciel: dyktowanie.
///
/// The dictation goes in at the insertion point: the caret the field had when the recording started (`caret`), or
/// the end of the field without one. Text after the insertion point (`suffix`) stays after the dictated words.
/// `written` to ostatnia wartość, którą wpisało dyktowanie: wszystko inne w polu jest z klawiatury
/// człowieka albo z kodu ekranu i znaczy „przebazuj" (pisanie w trakcie ustawia nowy punkt startu).
struct VoiceFieldText: Equatable {
  /// Pole bez separatora — tyle stoi w polu, dopóki dyktowanie nic nie dało.
  private(set) var plain: String
  /// Tekst, do którego doklejają się bufory.
  private(set) var base: String
  /// The field's text after the insertion point; empty when the dictation goes at the end.
  private(set) var suffix: String
  private(set) var written: String
  /// Where the dictated text starts while nothing is dictated yet, in UTF-16 units of `plain`.
  private(set) var start: Int
  /// `written` holds the space ``gap(after:before:)`` put before `suffix`: it belongs to the dictation, not to the
  /// person's text, so a rebase leaves it out of `base`.
  private(set) var gapShown = false
  /// `plain` holds that space: a rebase kept it in the field, so it stays there while nothing new is dictated.
  private var plainGap = false
  /// Dopisek w nowej linii (notatka projektu, mikrofon w dymku), zamiast po spacji.
  let newLine: Bool

  /// - Parameter caret: the insertion point in UTF-16 units; `nil` or the field's length puts the dictation at the
  ///   end. A caret inside a character moves to its start.
  init(field: String, caret: Int? = nil, newLine: Bool = false) {
    let (head, tail) = Self.split(field, at: caret)
    plain = field
    base = newLine ? Self.lineBase(head) : Self.base(head)
    suffix = tail
    written = field
    start = head.utf16.count
    self.newLine = newLine
  }

  /// The field cut at the caret: the text before it and after it.
  static func split(_ field: String, at caret: Int?) -> (String, String) {
    let ns = field as NSString
    guard let caret, caret >= 0, caret < ns.length else { return (field, "") }
    let character = ns.rangeOfComposedCharacterSequence(at: caret)
    let cut = character.location
    return (ns.substring(to: cut), ns.substring(from: cut))
  }

  /// Separator dokładany TYLKO, gdy pole nie kończy się białym znakiem: tokeny niosą własne
  /// wiodące spacje, więc bezwarunkowa spacja dawałaby podwójną, a jej brak sklejałby słowa.
  static func base(_ field: String) -> String {
    guard let last = field.last, !last.isWhitespace else { return field }
    return field + " "
  }

  /// Dopisek od nowej linii: puste pole i pole kończące się końcem linii zostają, reszta dostaje `\n`.
  static func lineBase(_ field: String) -> String {
    guard let last = field.last, !last.isNewline else { return field }
    return field + "\n"
  }

  /// One space between the dictated text and the text after it, only when that text starts with a letter or a digit
  /// and the dictation does not end in white space: punctuation after the caret stays glued to the last word.
  static func gap(after text: Substring, before suffix: String) -> String {
    guard let first = suffix.first, first.isLetter || first.isNumber, let last = text.last, !last.isWhitespace else {
      return ""
    }
    return " "
  }

  /// Tekst pola w trakcie dyktowania: baza, to, co pewne, bieżąca hipoteza i tekst za punktem wstawienia. Bez
  /// podyktowanego tekstu pole zostaje nietknięte — odmowa mikrofonu ani cisza nie zostawiają spacji.
  /// Na początku linii (dopisek od nowej linii) wiodące spacje tokenów odpadają.
  func value(_ buffers: VoiceBuffers) -> String {
    let text = dictated(buffers)
    return text.isEmpty ? plain : base + text + Self.gap(after: text, before: suffix) + suffix
  }

  /// Where the dictated words end in `value(buffers)`, in UTF-16 units, before the space in front of `suffix`: the
  /// caret that stood there follows them, so a comma typed next lands right after the last word.
  func end(_ buffers: VoiceBuffers) -> Int {
    let text = dictated(buffers)
    return text.isEmpty ? start : (base + text).utf16.count
  }

  private func dictated(_ buffers: VoiceBuffers) -> Substring {
    var text = Substring(buffers.text)
    if newLine, base.last?.isNewline ?? true { text = text.drop { $0 == " " } }
    return text
  }

  /// The field now shows `value(buffers)`.
  mutating func wrote(_ buffers: VoiceBuffers) {
    let text = dictated(buffers)
    written = value(buffers)
    gapShown = text.isEmpty ? plainGap : !Self.gap(after: text, before: suffix).isEmpty
  }

  /// Pole po zdarzeniu edycji. `true` = człowiek pisał: bufory trzeba wyzerować (`rebase`).
  /// The text after the insertion point keeps its place when the edit stood before it and the field still ends with
  /// it (the person typed or corrected before it); otherwise the dictation goes on at the end of the field.
  ///
  /// - Parameter edit: the edited range in the text before the edit, when the field reports one; text from code
  ///   replaces the whole field.
  mutating func edited(field: String, edit: NSRange? = nil) -> Bool {
    guard field != written else { return false }
    let tail = (gapShown ? " " : "") + suffix
    let tailStart = written.utf16.count - tail.utf16.count
    let beforeTail = edit.map { $0.location + $0.length <= tailStart } ?? true
    let keep = !suffix.isEmpty && beforeTail && field.hasSuffix(tail)
    if !keep { suffix = "" }
    plainGap = keep && gapShown
    gapShown = plainGap
    plain = field
    base = keep ? String(field.dropLast(tail.count)) : field
    written = field
    start = base.utf16.count
    return true
  }
}

/// Where the dictated words ended before a write and where they end after it, in UTF-16 units (``voiceCaret``).
struct VoiceRegion: Equatable {
  let oldEnd: Int
  let newEnd: Int
}

/// Pole tekstowe widziane przez dyktowanie: `ComposerView` i notatka projektu (`NoteVoiceTarget`) w apce, atrapa
/// w testach.
@MainActor
protocol VoiceTextTarget: AnyObject {
  var text: String { get }
  /// Trwa składanie znaku (IME): zapis zerwałby kompozycję.
  var isComposing: Bool { get }
  /// The insertion point for a new recording in UTF-16 units; `nil` puts the dictation at the end of the field.
  var dictationCaret: Int? { get }
  /// The range the change being reported replaced, in the text before it; `nil` when the field does not know it.
  var dictationEdit: NSRange? { get }
  /// Wpisuje wartość dyktowania; `region` says where the dictated text ends, so a caret can follow it. Pole zgłasza
  /// to jak każdą zmianę z kodu — ``VoiceFieldBinding`` rozpoznaje własny zapis.
  func writeDictation(_ value: String, region: VoiceRegion)
}

extension VoiceTextTarget {
  /// A field without its own caret rule (a note, an Inbox reply) takes the dictation at its end.
  var dictationCaret: Int? { nil }
  var dictationEdit: NSRange? { nil }
}

/// Sklejenie jednego nagrania z polem. Pole zmienia się trzema drogami: zapisem dyktowania,
/// klawiaturą i kodem ekranu (tekst nieudanej wysyłki wraca na górę pola, szkic, prompt po Esc).
/// Dwie ostatnie znaczą „przebazuj" — bez tego następny token nadpisałby pole wartością sprzed
/// zmiany, a tekst oddany po odmowie wysyłki przepadłby razem z wpisem kolejki.
@MainActor
final class VoiceFieldBinding {
  /// Słabo: pole należy do ekranu, nagranie bez pola nic już nie pisze.
  private weak var target: (any VoiceTextTarget)?
  private var text: VoiceFieldText
  /// Trwa zapis dyktowania — zgłoszenie zmiany z tej chwili to nasz własny tekst.
  private var writing = false
  /// Where the dictated text ends in the field now, in UTF-16 units.
  private var end: Int

  init(target: any VoiceTextTarget, newLine: Bool = false) {
    self.target = target
    text = VoiceFieldText(field: target.text, caret: target.dictationCaret, newLine: newLine)
    end = text.start
  }

  /// Widok nagrywarki → pole, zapis tylko przy realnej zmianie. W trakcie składania znaku pole
  /// należy do edytora; koniec nagrania (`final`) pisze mimo to — `committed` nie ginie.
  func show(_ buffers: VoiceBuffers, final: Bool) {
    guard let target else { return }
    let next = text.value(buffers)
    guard target.text != next else {
      text.wrote(buffers)
      end = text.end(buffers)
      return
    }
    guard !target.isComposing || final else { return }
    write(buffers)
  }

  /// Zapis dyktowania (także hipoteza utrwalona przy przejęciu mikrofonu).
  func write(_ buffers: VoiceBuffers) {
    guard let target else { return }
    let value = text.value(buffers)
    let newEnd = text.end(buffers)
    if target.text != value {
      writing = true
      target.writeDictation(value, region: VoiceRegion(oldEnd: end, newEnd: newEnd))
      writing = false
    }
    text.wrote(buffers)
    end = newEnd
  }

  /// Pole się zmieniło — klawiatura albo kod ekranu. `true` = tekst w polu nie jest już nasz:
  /// bufory nagrywarki trzeba wyzerować (`VoiceRecorder.rebase`). Własny zapis to nie zmiana.
  func fieldChanged() -> Bool {
    guard !writing, let target else { return false }
    guard text.edited(field: target.text, edit: target.dictationEdit) else { return false }
    end = text.start
    return true
  }
}

/// Zaznaczenie po wpisaniu dyktowania w miejscu kursora: a caret at the end of the dictated words follows them, one
/// after them moves with the text after the insertion point (whose length does not change), one before them stays —
/// człowiek, który w trakcie poprawia zdanie wyżej, zostaje tam, gdzie poprawia. Długości w UTF-16 (`NSRange`).
func voiceCaret(old: NSRange, region: VoiceRegion, oldLength: Int, newLength: Int) -> NSRange {
  var location = old.location
  if location == region.oldEnd {
    location = region.newEnd
  } else if location > region.oldEnd {
    location += newLength - oldLength
  }
  location = max(0, min(location, newLength))
  return NSRange(location: location, length: min(old.length, newLength - location))
}

/// Zaznaczenie po wpisaniu dyktowania: kursor na końcu tylko wtedy, gdy tam był — człowiek, który
/// w trakcie poprawia zdanie wyżej, zostaje tam, gdzie poprawia. Długości w UTF-16 (`NSRange`).
func voiceSelection(old: NSRange, oldLength: Int, newLength: Int) -> NSRange {
  if old.location >= oldLength { return NSRange(location: newLength, length: 0) }
  let location = min(old.location, newLength)
  return NSRange(location: location, length: min(old.length, newLength - location))
}
