@testable import RarogUI
import UIKit
import XCTest

/// The agent reply style, made to be skimmed: the bold sentence that opens a paragraph or a list item (the lead) on
/// its own line, a paragraph's lead larger; plain text a step under the question and the summary quote; bold, the
/// question and the summary as before. The human's bubble and tables do not change. The lead rule itself:
/// `MarkdownLeadTests` (RarogUI). Owner: transcript, markdown.
@MainActor
final class TranscriptLeadTests: XCTestCase {
  /// A reply with every part the style touches: a lead with code after it, a plain paragraph, a list with a lead,
  /// a plain quote, the summary quote with a quote nested in it, and the question with a bold sentence in it.
  static let source = """
    **The release is ready.** Tests pass on `main` and the old app reads the new replies.

    Plain paragraph with **bold inside** and more words.

    - **Notifications arrive once.** The server sent them twice before.
    - A plain item.

    > Plain quote with **quoted bold**.

    > **TLDR:** ship today, **one command** left.
    >
    > > Nested aside.

    **Do Ciebie:** run the release? **Yes.** Say so.
    """

  private func reply(_ source: String = TranscriptLeadTests.source) throws -> (SessionLayoutTests.Fixture, NSAttributedString) {
    addTeardownBlock { @MainActor in TranscriptMemory.positions = TranscriptPositionMemory() }
    let fixture = try SessionLayoutTests.makeSession(safeBottom: 0)
    let text = fixture.controller.textConfiguration(
      .text(id: "m1.0", role: .assistant, voice: .assistant, markdown: source)).text
    return (fixture, text)
  }

  private static func range(_ text: NSAttributedString, _ fragment: String) -> NSRange {
    let range = (text.string as NSString).range(of: fragment)
    XCTAssertNotEqual(range.location, NSNotFound, fragment)
    return range
  }

  private static func ink(_ text: NSAttributedString, _ fragment: String) -> UIColor? {
    text.attribute(.foregroundColor, at: range(text, fragment).location, effectiveRange: nil) as? UIColor
  }

  private static func font(_ text: NSAttributedString, _ fragment: String) -> UIFont? {
    text.attribute(.font, at: range(text, fragment).location, effectiveRange: nil) as? UIFont
  }

  /// The character right after `fragment`.
  private static func after(_ text: NSAttributedString, _ fragment: String) -> String {
    let end = NSMaxRange(range(text, fragment))
    return (text.string as NSString).substring(with: NSRange(location: end, length: 1))
  }

  func testInksOfAReply() throws {
    let (fixture, text) = try reply()
    defer { fixture.window.isHidden = true }
    XCTAssertEqual(Self.ink(text, "Tests pass"), Palette.replyProse, "plain text of a paragraph")
    XCTAssertEqual(Self.ink(text, "The release is ready."), Palette.strong, "the lead")
    XCTAssertEqual(Self.ink(text, "bold inside"), Palette.strong, "bold inside a paragraph")
    XCTAssertEqual(Self.ink(text, "The server sent"), Palette.replyProse, "plain text of a list item")
    XCTAssertEqual(Self.ink(text, "A plain item"), Palette.replyProse, "a list item without a lead")
    XCTAssertEqual(Self.ink(text, "Plain quote"), Palette.muted, "a plain quote")
    XCTAssertEqual(Self.ink(text, "quoted bold"), Palette.muted, "bold in a plain quote")
    XCTAssertEqual(Self.ink(text, "ship today"), Palette.prose, "the summary quote")
    XCTAssertEqual(Self.ink(text, "TLDR:"), Palette.strong, "the summary marker")
    XCTAssertEqual(Self.ink(text, "one command"), Palette.strong, "bold in the summary")
    XCTAssertEqual(Self.ink(text, "Nested aside"), Palette.muted, "a quote nested in the summary")
    XCTAssertEqual(Self.ink(text, "run the release"), Palette.prose, "the question")
    // Inline code keeps its ink, and under a standing decision goes back to `prose`, not to the darker plain text.
    XCTAssertEqual(Self.ink(text, "main"), Palette.inlineCodeInk, "inline code")
    XCTAssertEqual(Self.ink(MarkdownRenderer.withoutSyntax(text), "main"), Palette.prose, "inline code without colour")
    XCTAssertEqual(
      Self.ink(MarkdownRenderer.withoutSyntax(text), "Tests pass"), Palette.replyProse, "plain text keeps its ink")
  }

  func testLeadsStandOnTheirOwnLineAndAParagraphLeadIsLarger() throws {
    let (fixture, text) = try reply()
    defer { fixture.window.isHidden = true }
    let body = try XCTUnwrap(Self.font(text, "Tests pass"))
    let lead = try XCTUnwrap(Self.font(text, "The release is ready."))
    XCTAssertGreaterThan(lead.pointSize, body.pointSize, "a paragraph's lead is larger")
    XCTAssertTrue(lead.fontDescriptor.symbolicTraits.contains(.traitBold), "and bold")
    XCTAssertEqual(Self.after(text, "The release is ready."), "\u{2028}", "a line break after the lead")
    XCTAssertEqual(Self.font(text, "Notifications")?.pointSize, body.pointSize, "a list item's lead stays body-sized")
    XCTAssertEqual(Self.after(text, "Notifications arrive once."), "\u{2028}", "on its own line too")
    XCTAssertEqual(Self.font(text, "bold inside")?.pointSize, body.pointSize, "bold inside a paragraph is no lead")
    XCTAssertEqual(Self.after(text, "TLDR:"), " ", "the summary has no lead line")
    XCTAssertEqual(Self.after(text, "Yes."), " ", "the question has no lead line")
    XCTAssertEqual(Self.font(text, "Yes.")?.pointSize, body.pointSize, "nor a larger sentence")
  }

  /// The lead's line break is layout: the clipboard and VoiceOver get the space it replaced, the same text as
  /// without the reply style.
  func testCopyAndVoiceOverReadTheSpace() throws {
    let (fixture, text) = try reply()
    defer { fixture.window.isHidden = true }
    var plainStyle = fixture.controller.messageStyle(.assistant)
    plainStyle.reply = false
    let plain = MarkdownRenderer.render(Self.source, style: plainStyle)
    XCTAssertEqual(MarkdownPlainText.copy(text), MarkdownPlainText.copy(plain), "copy")
    XCTAssertEqual(MarkdownPlainText.spoken(text), MarkdownPlainText.spoken(plain), "VoiceOver")
    XCTAssertTrue(MarkdownPlainText.copy(text).contains("The release is ready. Tests pass"), MarkdownPlainText.copy(text))
    let lead = Self.range(text, "The release is ready.")
    let piece = text.attributedSubstring(from: NSRange(location: lead.location, length: lead.length + 6))
    XCTAssertEqual(MarkdownPlainText.copy(piece), "The release is ready. Tests", "a selection across the break")
  }

  /// The streaming reply and the closed one with the same text are one render: the lead does not jump at the close.
  func testClosingTakesTheStreamingRender() throws {
    addTeardownBlock { @MainActor in TranscriptMemory.positions = TranscriptPositionMemory() }
    let fixture = try SessionLayoutTests.makeSession(safeBottom: 0)
    defer { fixture.window.isHidden = true }
    // The streaming render first, as on screen: the closed message must take it over, not the other way round.
    let open = fixture.controller.textConfiguration(.open(voice: .assistant, markdown: Self.source)).text
    let closed = fixture.controller.textConfiguration(
      .text(id: "m1.0", role: .assistant, voice: .assistant, markdown: Self.source)).text
    XCTAssertTrue(open === closed, "the close takes the streaming render")
    XCTAssertEqual(fixture.controller.openMessageStyle(), fixture.controller.messageStyle(.assistant))
  }

  /// The human's bubble has no lead and no reply inks; a table in a reply keeps `prose`.
  func testHumanBubbleAndTableUnchanged() throws {
    let (fixture, _) = try reply()
    defer { fixture.window.isHidden = true }
    let human = fixture.controller.textConfiguration(
      .text(id: "m2.0", role: .user, voice: .user, markdown: "**Done.** Rest of the prompt.")).text
    XCTAssertEqual(Self.after(human, "Done."), " ", "no lead line in the bubble")
    XCTAssertEqual(Self.ink(human, "Rest"), Palette.text)
    XCTAssertEqual(Self.font(human, "Done.")?.pointSize, Self.font(human, "Rest")?.pointSize)
    let table = fixture.controller.textConfiguration(
      .text(id: "m3.0", role: .assistant, voice: .assistant, markdown: "| A | B |\n|---|---|\n| 1 | 2 |")).text
    let attachment = try XCTUnwrap(table.attribute(.attachment, at: 0, effectiveRange: nil) as? MarkdownTableAttachment)
    XCTAssertEqual(attachment.look.color, Palette.prose, "a table keeps `prose`")
  }

  /// A lead long enough to wrap at the largest accessibility size: its lines stand apart (no overlap) and the body
  /// text below it keeps the prose leading. The measured pitches go to the attachment for the eye.
  func testWrappedLeadAtLargeTextSizes() throws {
    let lead = "**The release is ready for a trial run, and every test of the server passes on both runtimes today.**"
    let source = "\(lead) The trial runs on your Mac, because the script refuses inside an agent session at all times."
    let fixture = try SessionLayoutTests.makeSession(safeBottom: 0)
    defer { fixture.window.isHidden = true }
    let controller = fixture.controller
    var report: [String] = []
    for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
      controller.traitOverrides.preferredContentSizeCategory = category
      controller.view.layoutIfNeeded()
      let config = controller.textConfiguration(.text(id: "m1.0", role: .assistant, voice: .assistant, markdown: source))
      let (window, _, textView) = try TranscriptLeadingTests.host(config, width: 360)
      defer { window.isHidden = true }
      let breakAt = (config.text.string as NSString).range(of: "\u{2028}").location
      XCTAssertNotEqual(breakAt, NSNotFound, "\(category.rawValue): the lead's line break")
      let lines = Self.lines(textView)
      let leadLines = lines.filter { $0.start < breakAt }
      let bodyLines = lines.filter { $0.start > breakAt }
      XCTAssertGreaterThanOrEqual(leadLines.count, 2, "\(category.rawValue): the lead wraps")
      XCTAssertGreaterThanOrEqual(bodyLines.count, 2, "\(category.rawValue): the body wraps")
      let leadFont = try XCTUnwrap(config.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
      let bodyFont = try XCTUnwrap(config.text.attribute(.font, at: breakAt + 1, effectiveRange: nil) as? UIFont)
      let pitches = zip(lines.dropFirst(), lines).map { $0.baseline - $1.baseline }
      for (index, pitch) in pitches.enumerated() {
        let font = lines[index + 1].start < breakAt ? leadFont : bodyFont
        XCTAssertGreaterThanOrEqual(pitch, font.lineHeight, "\(category.rawValue): line \(index + 1) clear of the one above")
      }
      for (lower, upper) in zip(bodyLines.dropFirst(), bodyLines) {
        XCTAssertEqual(lower.baseline - upper.baseline, bodyFont.pointSize * ProseLeading.ratio, accuracy: 0.5,
                       "\(category.rawValue): body leading")
      }
      // A step over the body at every text size, also where Dynamic Type grows the body text style the most.
      XCTAssertEqual(
        leadFont.pointSize / bodyFont.pointSize, MarkdownLead.scale(.text), accuracy: 0.01, "\(category.rawValue)")
      report.append("\(category.rawValue) lead \(leadFont.pointSize) pt, body \(bodyFont.pointSize) pt: "
        + pitches.map { String(format: "%.2f", $0) }.joined(separator: ", "))
    }
    let attachment = XCTAttachment(string: report.joined(separator: "\n"))
    attachment.name = "lead line pitches"
    attachment.lifetime = .keepAlways
    add(attachment)
    print(report.joined(separator: "\n"))
  }

  /// Draws one reply at the iPhone's text width (402 pt less the transcript's side margins) in the dark and the light
  /// theme, for the comparison with the mockup: attachments, and PNGs in `RAROG_CARD_SNAPSHOT_DIR` when it is set.
  func testReviewScreens() throws {
    let source = """
      **The release is ready for a trial run.** Server tests pass, and `release.sh` builds from `main`, so nothing \
      needs merging.

      **The release itself is untested.** The script refuses inside an agent session, so you run the trial yourself.

      Three things changed:

      - **Notifications arrive once.** The phone used to get two after a reconnect.
      - **The old app hides one session kind.** Other sessions work as before.
      - The session list loads faster, because the server reads only the end of the file.

      > A plain quote stays grey, with **its bold** grey too.

      > **TLDR:** the release is ready; **one trial run** on your Mac is left.

      **Do Ciebie:** run the trial today? It fixes the double notifications.
      """
    let (fixture, _) = try reply()
    defer { fixture.window.isHidden = true }
    let config = fixture.controller.textConfiguration(
      .text(id: "m2.0", role: .assistant, voice: .assistant, markdown: source))
    XCTAssertTrue(config.text.string.contains("\u{2028}"), "the reply has its lead lines")
    for theme in [UIUserInterfaceStyle.dark, .light] {
      let (window, view, _) = try TranscriptLeadingTests.host(config, width: 370)
      defer { window.isHidden = true }
      window.overrideUserInterfaceStyle = theme
      window.layoutIfNeeded()
      let bounds = CGRect(x: 0, y: 0, width: window.bounds.width, height: view.frame.maxY + 16)
      let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
        window.layer.render(in: context.cgContext)
      }
      let name = "lead-\(theme == .dark ? "dark" : "light")"
      let attachment = XCTAttachment(image: image)
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
      if let dir = ProcessInfo.processInfo.environment["RAROG_CARD_SNAPSHOT_DIR"], !dir.isEmpty {
        try XCTUnwrap(image.pngData()).write(to: URL(filePath: dir).appending(path: "\(name).png"))
      }
    }
  }

  /// The text lines of the text view: the first character of each line and its baseline, top to bottom.
  private static func lines(_ textView: UITextView) -> [(start: Int, baseline: CGFloat)] {
    guard let manager = textView.textLayoutManager, let content = manager.textContentManager else { return [] }
    var out: [(start: Int, baseline: CGFloat)] = []
    manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
      let frame = fragment.layoutFragmentFrame
      let base = content.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
      for line in fragment.textLineFragments where line.characterRange.length > 0 {
        out.append((base + line.characterRange.location, frame.minY + line.typographicBounds.minY + line.glyphOrigin.y))
      }
      return true
    }
    return out
  }
}
