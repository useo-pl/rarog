import Foundation
import RarogCore
@testable import RarogUI
import Testing

// What the prompt block of an Inbox card shows (`InboxPromptBlock.shownText`, `showsEdit`): the person's edit while
// it is edited and while it goes, else the agent's text. Owner: Inbox.

private func block(_ text: String = "Run the tests") throws -> InboxPromptBlock {
  var block: InboxPromptBlock?
  #expect(InboxPromptBlock.show(text, turnId: "t1", on: &block) == nil)
  return try #require(block)
}

@Suite("Inbox voice strip: the text the prompt block shows")
struct InboxVoiceStripTests {
  @Test("the block shows the text it holds: the person's edit while editing and while it goes, else the agent's")
  func shownText() throws {
    var shown = try block("Run the tests")
    #expect(shown.shownText == "Run the tests" && !shown.showsEdit)
    shown.edit()
    shown.editText("Run the tests twice")
    #expect(shown.shownText == "Run the tests twice" && shown.showsEdit)
    let sent = shown.send(id: UUID())
    #expect(sent?.text == "Run the tests twice")
    #expect(shown.phase == .sending)
    #expect(shown.shownText == "Run the tests twice" && shown.showsEdit, "the edited text goes, so it stays shown")
  }
}
