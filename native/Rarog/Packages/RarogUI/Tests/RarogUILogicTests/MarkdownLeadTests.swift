import Foundation
@testable import RarogUI
import Testing

// The lead of an agent reply's paragraph: the bold sentence that opens it, which the renderer sets larger and on its
// own line. Owner: transcript, markdown.

@Suite("markdown: the lead sentence of a paragraph")
struct MarkdownLeadTests {
  /// The reply's paragraphs as the agent reply style lays them out (question recognition on).
  private static func paragraphs(_ source: String) -> [MarkdownParagraph] {
    MarkdownLayout.paragraphs(source, questions: true)
  }

  private static func lead(_ source: String) -> MarkdownLead.Lead? {
    paragraphs(source).first.flatMap(MarkdownLead.lead)
  }

  @Test("a bold sentence ending in a full stop at the paragraph's start is a lead, broken off before the rest")
  func fullStop() {
    #expect(Self.lead("**The build is green.** Tests pass on both runtimes.") == .init(spans: 1, breaks: true))
  }

  @Test("a lead ends a sentence: an exclamation, a question and an ellipsis count, a colon is a label")
  func endings() {
    for source in ["**Ship it!** Now.", "**Ready to ship?** Say so.", "**Still running…** Wait."] {
      #expect(Self.lead(source)?.breaks == true, "\(source)")
    }
    #expect(Self.lead("**Tests:** all pass.") == nil)
    #expect(Self.lead("**Done**. Rest.") == nil, "the full stop outside the bold")
  }

  @Test("a lead has at most 120 characters, counted as characters and not as UTF-16 units")
  func length() {
    // 59 pairs of a letter and an emoji and one letter: 119 characters, 179 UTF-16 units.
    let body = String(repeating: "a\u{1F680}", count: 59) + "a"
    #expect(body.count == 119 && body.utf16.count > 120)
    #expect(Self.lead("**\(body).** Rest.") != nil, "120 characters")
    #expect(Self.lead("**\(body)a.** Rest.") == nil, "121 characters")
  }

  @Test("a lead with code and a link in it spans all of its bold fragments")
  func codeAndLink() throws {
    let paragraph = try #require(Self.paragraphs("**Run `pnpm test` before [the tag](https://example.com).** Then push.").first)
    let lead = try #require(MarkdownLead.lead(paragraph))
    #expect(paragraph.spans[..<lead.spans].map(\.text).joined() == "Run pnpm test before the tag.")
    #expect(lead.breaks)
  }

  @Test("a quote, the TLDR quote and a heading have no lead")
  func quoteAndHeading() {
    #expect(Self.lead("> **Done.** Rest.") == nil)
    #expect(Self.lead("> **TLDR: Done.** Rest.") == nil)
    #expect(Self.lead("## **Done.** Rest.") == nil)
  }

  @Test("from either question marker down nothing has a lead, the list under it neither")
  func question() {
    for marker in MarkdownQuestion.markers {
      let source = "**Intro.** Text.\n\n**\(marker)** ship?\n\n- **Yes.** Ship it.\n- **No.** Wait.\n\n**Later.** Text."
      let leads = Self.paragraphs(source).map { MarkdownLead.lead($0) != nil }
      #expect(leads == [true, false, false, false, false], "\(marker)")
    }
    #expect(Self.lead("**Do Ciebie: ship it now?**") == nil, "the whole bold question line")
  }

  @Test("a list item's first paragraph has a lead at any depth, its later paragraph has none")
  func nestedList() {
    let source = "- **Top.** First item.\n  - **Nested.** Inner item.\n\n    **Later.** A second paragraph."
    let paragraphs = Self.paragraphs(source)
    #expect(paragraphs.count == 3)
    #expect(paragraphs.map { MarkdownLead.lead($0)?.breaks } == [true, true, nil])
  }

  @Test("the line breaks only for exactly one space and content after the lead")
  func separator() {
    #expect(Self.lead("**Done.**") == .init(spans: 1, breaks: false), "the lead alone")
    #expect(Self.lead("**Done.** ") == .init(spans: 1, breaks: false), "a trailing space")
    #expect(Self.lead("**Done.**\nRest.") == .init(spans: 1, breaks: false), "a line break")
    #expect(Self.lead("**Done.**  \nRest.") == .init(spans: 1, breaks: false), "spaces, then a line break")
    #expect(Self.lead("**Done.**  Rest.") == .init(spans: 1, breaks: false), "two spaces")
    #expect(Self.lead("**Done.**Rest.")?.breaks != true, "no separator")
    #expect(Self.lead("**Done.** `code` rest.")?.breaks == true, "code right after the space")
    #expect(Self.lead("**Done.**` README.md` rest.")?.breaks == false, "a space inside the code is the code's")
  }

  @Test("an unclosed bold, as while the reply streams, is no lead")
  func unclosed() {
    #expect(Self.lead("**Done. Rest") == nil)
  }

  @Test("the lead is larger than the body in a paragraph, smaller than a level 2 heading, body-sized in a list")
  func scale() {
    let paragraph = MarkdownLead.scale(.text)
    #expect(paragraph > 1 && paragraph < MarkdownLayout.headingScale(2))
    #expect(MarkdownLead.scale(.listItem(marker: "•", depth: 0, ordered: false)) <= 1)
  }
}
