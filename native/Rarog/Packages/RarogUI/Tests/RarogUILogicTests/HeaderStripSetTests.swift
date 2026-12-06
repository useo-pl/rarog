@testable import RarogUI
import Testing

// The items in the vertical bar of a folded phone. The strip itself is shot by `HeaderSessionSlotUITests`. Owner:
// header.

@Suite("header: the items in the strip of a folded phone")
struct HeaderStripSetTests {
  private static let session = HeaderTrailingIcons(
    voiceSessions: false, popup: true, inspector: true, terminal: false, closeInCorner: false)
  private static let terminal = HeaderTrailingIcons(
    voiceSessions: false, popup: true, inspector: false, terminal: true, closeInCorner: false)

  // Catches: the keyboard-up strip, which has room for "<" and one item beside the island, folding its items into
  // "⋯", or a keyboard button that the field does not offer.
  @Test(
    "keyboard down: Terminal, Panel, Keyboard; keyboard up: only Keyboard; no Keyboard where the field offers none",
    arguments: [
      (offered: true, shown: false, popup: true, inspector: true, keyboard: true),
      (offered: true, shown: true, popup: false, inspector: false, keyboard: true),
      (offered: false, shown: false, popup: true, inspector: true, keyboard: false),
      (offered: false, shown: true, popup: true, inspector: true, keyboard: false),
    ])
  func session(row: (offered: Bool, shown: Bool, popup: Bool, inspector: Bool, keyboard: Bool)) {
    let set = HeaderStripSet(icons: Self.session, keyboardOffered: row.offered, keyboardShown: row.shown)
    #expect(set.popup == row.popup)
    #expect(set.inspector == row.inspector)
    #expect(set.keyboard == row.keyboard)
    #expect(!set.terminalMenu)
  }

  @Test("a terminal route has no message field: its items stand as they are")
  func terminalRoute() {
    let set = HeaderStripSet(icons: Self.terminal, keyboardOffered: false, keyboardShown: true)
    #expect(set == HeaderStripSet(icons: Self.terminal, keyboardOffered: false, keyboardShown: false))
    #expect(set.popup && set.terminalMenu && !set.inspector && !set.keyboard)
  }
}
