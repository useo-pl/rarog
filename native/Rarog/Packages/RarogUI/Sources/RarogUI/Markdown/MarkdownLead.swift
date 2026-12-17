import Foundation

// The lead of an agent reply's paragraph: the bold sentence that opens a top-level paragraph or the first paragraph
// of a list item (`**The build is green.** Tests pass…`). The renderer sets it larger and on a line of its own, so a
// reply can be skimmed down its left edge. One definition of the rule, a pure function of a laid-out paragraph
// (after the question is marked). Owner: transcript, markdown.
public enum MarkdownLead {
  /// The longest lead, in characters as a reader counts them (`Character`, not UTF-16): a longer bold opening is
  /// emphasis inside the prose, not a sentence to skim.
  public static let maxLength = 120
  /// A lead ends a sentence inside the bold: a colon ends a label ("**Tests:**"), not a sentence.
  public static let endings: Set<Character> = [".", "!", "?", "…"]

  public struct Lead: Sendable, Equatable {
    /// How many of the paragraph's opening spans make the lead.
    public let spans: Int
    /// The lead stands on a line of its own: the single space after it becomes a line break. Only when exactly one
    /// space and real content follow; a lead alone, one already followed by a line break, by more spaces or by no
    /// space at all keeps its text as it is.
    public let breaks: Bool

    public init(spans: Int, breaks: Bool) {
      self.spans = spans
      self.breaks = breaks
    }
  }

  /// The lead of `paragraph`, `nil` = none. Only prose outside a quote and outside the question: a paragraph of the
  /// reply or the first paragraph of a list item. A heading, a table, code, a quote, a list item's later paragraph
  /// and everything from the question marker down have none.
  public static func lead(_ paragraph: MarkdownParagraph) -> Lead? {
    switch paragraph.kind {
    case .text, .listItem: break
    default: return nil
    }
    guard paragraph.quoteDepth == 0, !paragraph.question else { return nil }
    let count = paragraph.spans.prefix { $0.style.contains(.bold) }.count
    guard count > 0 else { return nil }
    let text = paragraph.spans[..<count].map(\.text).joined()
    guard let last = text.last, endings.contains(last), text.count <= maxLength else { return nil }
    let rest = paragraph.spans[count...].map(\.text).joined()
    // The space must be plain text: one that opens inline code or a link belongs to it.
    let plain = paragraph.spans.dropFirst(count).first.map { !$0.style.contains(.code) && $0.link == nil } == true
    let breaks = plain && rest.first == " " && rest.dropFirst().first.map { !$0.isWhitespace } == true
    return Lead(spans: count, breaks: breaks)
  }

  /// The lead's size against the body text: a step up in a paragraph, the body size in a list item, where the
  /// marker already sets the item apart. Below a `##` heading in both.
  public static func scale(_ kind: MarkdownParagraphKind) -> Double {
    if case .text = kind { return 1.125 }
    return 1
  }
}
