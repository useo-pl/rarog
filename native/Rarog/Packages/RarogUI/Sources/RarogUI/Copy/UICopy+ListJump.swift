import Foundation
import RarogContract

// Texts of the jump pill of the session list (`Model/ListJumpPill.swift`). Owner: list.
extension UICopy {
  /// The pill's text in parts the view colors by role: the state phrases in the state's color, the rest in ink. The
  /// number counts every agent the rule counts (all but the idle ones); only waiting and failed agents get a part
  /// (``ListJumpPill/named``), in that order. Several: "3 below ↓ · 1 failed", or "12 below ↓" when none waits or
  /// failed. One agent in a row adds its name: "1 waiting below ↓ · rotate keys", "1 below ↓ · tidy config"; one
  /// agent in a collapsed card reads like several.
  static func listJumpSegments(
    _ side: ListJumpPill.Side, _ direction: ListJumpPill.Direction, language: CopyLanguage = .current
  ) -> [ListJumpPill.Segment] {
    let dot = ListJumpPill.Segment(L("app.list.dot", language: language), .plain)
    let parts = listJumpStateParts(side, named: ListJumpPill.named, language: language)
    let named = side.count == 1 ? side.name.map { ListJumpPill.Segment($0, .name) } : nil
    if let named, let part = parts.first {
      return listJumpOneHead(part, direction, language: language) + [dot, named]
    }
    let head =
      switch direction {
      case .below: L("list.jump.many.below", language: language, side.count)
      case .above: L("list.jump.many.above", language: language, side.count)
      }
    var segments = [ListJumpPill.Segment(head, .plain)]
    if let named { return segments + [dot, named] }
    let comma = ListJumpPill.Segment(L("app.list.comma", language: language), .plain)
    for (index, part) in parts.enumerated() {
      segments.append(index == 0 ? dot : comma)
      segments.append(part)
    }
    return segments
  }

  /// The pill's VoiceOver label: "3 sessions below: 1 waiting, 1 failed"; one agent in a row adds its name ("1 session
  /// below: 1 waiting, rotate keys"); with nothing to name, the count alone ("12 sessions below").
  static func listJumpSpoken(
    _ side: ListJumpPill.Side, _ direction: ListJumpPill.Direction, language: CopyLanguage = .current
  ) -> String {
    var items = listJumpStateParts(side, named: ListJumpPill.named, language: language).map(\.text)
    if side.count == 1, let name = side.name { items.append(name) }
    guard !items.isEmpty else {
      return switch direction {
      case .below: L("list.jump.spoken.count.below", language: language, side.count)
      case .above: L("list.jump.spoken.count.above", language: language, side.count)
      }
    }
    let detail = items.joined(separator: L("app.list.comma", language: language))
    return switch direction {
    case .below: L("list.jump.spoken.below", language: language, side.count, detail)
    case .above: L("list.jump.spoken.above", language: language, side.count, detail)
    }
  }

  /// The pill's VoiceOver hint: what a tap does.
  static func listJumpHint(language: CopyLanguage = .current) -> String { L("list.jump.hint", language: language) }

  /// "1 waiting", "2 failed", "5 unread" for every non-zero state of `named`, in the order waiting, failed, unread.
  static func listJumpStateParts(
    _ side: ListJumpPill.Side, named: [ListJumpPill.Attention] = ListJumpPill.Attention.allCases,
    language: CopyLanguage
  ) -> [ListJumpPill.Segment] {
    ListJumpPill.Attention.allCases.filter(named.contains).compactMap { attention in
      let count = side.count(attention)
      guard count > 0 else { return nil }
      let text =
        switch attention {
        case .waiting: L("list.jump.state.waiting", language: language, count)
        case .failed: L("list.jump.state.failed", language: language, count)
        case .unread: L("list.jump.state.unread", language: language, count)
        }
      return ListJumpPill.Segment(text, .state(attention))
    }
  }

  /// "1 waiting below ↓" with the state phrase as its own part. The word order belongs to the language, so the
  /// sentence is formatted with a marker in place of the phrase and cut around it; a translation without the
  /// parameter comes out whole, in ink.
  private static func listJumpOneHead(
    _ part: ListJumpPill.Segment, _ direction: ListJumpPill.Direction, language: CopyLanguage
  ) -> [ListJumpPill.Segment] {
    let format: (String) -> String = { phrase in
      switch direction {
      case .below: L("list.jump.one.below", language: language, phrase)
      case .above: L("list.jump.one.above", language: language, phrase)
      }
    }
    let marker = "\u{FFFC}"
    let pieces = format(marker).components(separatedBy: marker)
    guard pieces.count == 2 else { return [ListJumpPill.Segment(format(part.text), .plain)] }
    return [
      ListJumpPill.Segment(pieces[0], .plain), part, ListJumpPill.Segment(pieces[1], .plain),
    ].filter { !$0.text.isEmpty }
  }
}
