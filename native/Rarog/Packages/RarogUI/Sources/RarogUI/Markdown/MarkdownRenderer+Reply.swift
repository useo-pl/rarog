#if os(iOS)
import UIKit

// The agent reply style of the renderer (``MarkdownRenderer/Style/reply``), so a reply can be skimmed: plain
// paragraphs and lists in `replyProse`, a step under the question and the summary quote in `prose`; the lead
// sentence of a paragraph (``MarkdownLead``) larger and on a line of its own. Owner: transcript, markdown.

extension MarkdownRenderer {
  /// The inks of one paragraph.
  struct Inks {
    /// Plain text.
    let text: UIColor
    /// Bold text, and the whole heading.
    let strong: UIColor
    /// The ink plain inline code goes back to under a standing decision, when it is not `text`: code keeps `prose`
    /// next to the darker `replyProse`, because the darker ink falls under 7:1 on the code's fill when dimmed.
    let code: UIColor?
  }

  /// A quote writes `muted` throughout, except the summary quote of an agent reply, which writes the text ink with
  /// bold in `strong`. In an agent reply the plain text of paragraphs and list items outside the question takes
  /// `replyProse`; the question, a table and code keep the style's text ink.
  static func inks(_ paragraph: MarkdownParagraph, style: Style) -> Inks {
    let strong = style.strongColor ?? style.textColor
    if paragraph.quoteDepth > 0 {
      if style.reply, paragraph.summary { return Inks(text: style.textColor, strong: strong, code: nil) }
      return Inks(text: Palette.muted, strong: Palette.muted, code: nil)
    }
    guard style.reply, !paragraph.question else { return Inks(text: style.textColor, strong: strong, code: nil) }
    switch paragraph.kind {
    case .text, .listItem, .listParagraph: return Inks(text: Palette.replyProse, strong: strong, code: style.textColor)
    default: return Inks(text: style.textColor, strong: strong, code: nil)
    }
  }

  /// The text of a paragraph, a list item or its later paragraph. In an agent reply a lead sets its fragments in the
  /// lead's font, and the single space after it becomes a line break (U+2028, so the lead stays in its paragraph with
  /// its indent); that break copies and reads as the space it replaced.
  static func prose(_ paragraph: MarkdownParagraph, fonts: MarkdownFonts, inks: Inks, reply: Bool) -> NSAttributedString {
    guard reply, let lead = MarkdownLead.lead(paragraph) else {
      return inline(
        paragraph.spans, font: fonts.body, fonts: fonts, color: inks.text, strong: inks.strong, codeInk: inks.code)
    }
    let font = fonts.lead(paragraph.kind)
    let text = inline(
      paragraph.spans, font: fonts.body, fonts: fonts, color: inks.text, strong: inks.strong, codeInk: inks.code,
      lead: (lead.spans, font))
    // The inline text keeps every fragment's UTF-16 length (a soft break turns into U+2028 one for one), so the space
    // after the lead sits right after its fragments.
    let at = paragraph.spans[..<lead.spans].reduce(0) { $0 + ($1.text as NSString).length }
    guard lead.breaks, at < text.length, (text.string as NSString).character(at: at) == 0x20 else { return text }
    let out = NSMutableAttributedString(attributedString: text)
    out.replaceCharacters(in: NSRange(location: at, length: 1), with: NSAttributedString(string: "\u{2028}", attributes: [
      .font: font, .foregroundColor: inks.text, .rarogReplacement: MarkdownReplacement(copy: " ", spoken: " "),
    ]))
    return out
  }
}

extension MarkdownFonts {
  /// The lead's font before its bold trait: the body text in a list item, a step larger in a paragraph
  /// (``MarkdownLead/scale(_:)``). The step is a ratio of the body text at its current size, not a size scaled like a
  /// heading: Dynamic Type grows small custom sizes less than the body text style, so at the accessibility sizes a
  /// lead scaled that way came out no larger than the body. A plain system font, not the body's text style font at a
  /// new size: that one keeps the text style's looser line height, and a wrapped lead's lines stood ~1.5 apart instead
  /// of ~1.35 (measured in `TranscriptLeadTests`).
  func lead(_ kind: MarkdownParagraphKind) -> UIFont {
    let scale = MarkdownLead.scale(kind)
    guard scale != 1 else { return body }
    return UIFont.systemFont(ofSize: body.pointSize * CGFloat(scale))
  }
}
#endif
