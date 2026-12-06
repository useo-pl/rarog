import Foundation
import RarogCore
@testable import RarogUI
import Testing

// Ślad zmiany zaznaczenia listy: diagnoza odbicia po Cmd+L w `client.log`.
// Właściciel: lista.

@Suite("ślad zaznaczenia listy")
struct ListSelectionTraceTests {
  @Test("końcówki identyfikatorów i czas od zmiany ekranu; bez tytułów i treści")
  func line() {
    #expect(DiagnosticsTrace.listSelection(from: "herdr-w1-p1", to: "herdr-w1-p2", sinceScreenChange: 0.0414)
      == "lista: zaznaczenie …-w1-p1 → …-w1-p2, 41 ms po zmianie ekranu")
    #expect(DiagnosticsTrace.listSelection(from: nil, to: "s1", sinceScreenChange: nil)
      == "lista: zaznaczenie nic → s1, pierwszy ekran")
    #expect(DiagnosticsTrace.listSelection(from: "abc", to: nil, sinceScreenChange: 2.5)
      == "lista: zaznaczenie abc → nic, 2500 ms po zmianie ekranu")
  }

  @MainActor
  @Test("nawigacja notuje chwilę zmiany ekranu; ten sam ekran jej nie przesuwa")
  func screenChangedAt() {
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    #expect(navigation.screenChangedAt == nil)
    navigation.selectSession("s1")
    let first = navigation.screenChangedAt
    #expect(first != nil)
    navigation.selectSession("s1")
    #expect(navigation.screenChangedAt == first, "ta sama sesja to nie zmiana ekranu")
  }
}

@Suite("ślad Cmd+L")
struct ScreenTraceTests {
  @Test("Cmd+L z celem albo bez")
  func previousProjectLine() {
    #expect(DiagnosticsTrace.previousProject(target: "/Users/x/rarog") == "skrót Cmd+L: do …/rarog")
    #expect(DiagnosticsTrace.previousProject(target: nil) == "skrót Cmd+L: brak celu")
  }
}

@Suite("menu shortcuts: one press = one action")
@MainActor
struct ShortcutRepeatTests {
  @Test(
    "a second call of the same shortcut within 0.3 s is skipped, a separate press after 1 s is taken",
    arguments: [RarogShortcut.previousProject, .popup(.popup), .popup(.lazygit), .note, .toggleList, .listHidesIdle])
  func repeatWindow(shortcut: RarogShortcut) {
    let navigation = RarogNavigation()
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(navigation.acceptsPress(shortcut, at: start), "the first press")
    #expect(!navigation.acceptsPress(shortcut, at: start), "the same press in the same millisecond")
    #expect(!navigation.acceptsPress(shortcut, at: start.addingTimeInterval(0.29)), "within 0.3 s")
    #expect(navigation.acceptsPress(shortcut, at: start.addingTimeInterval(0.31)), "a skipped call does not extend it")
    #expect(navigation.acceptsPress(shortcut, at: start.addingTimeInterval(1.1)), "a separate press")
    #expect(navigation.acceptsPress(shortcut, at: start), "the clock went back: not blocked for good")
  }

  @Test("another shortcut right after is a press of its own: Cmd+G straight after Cmd+F switches the window")
  func otherShortcut() {
    let navigation = RarogNavigation()
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(navigation.acceptsPress(.popup(.popup), at: start))
    #expect(navigation.acceptsPress(.popup(.lazygit), at: start.addingTimeInterval(0.05)))
    #expect(navigation.acceptsPress(.popup(.popup), at: start.addingTimeInterval(0.1)), "the stamp follows the last press")
  }

  @Test("read ↔ unread is never held back and does not shield the next shortcut's repeat from the guard")
  func toggleReadPasses() {
    let navigation = RarogNavigation()
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(navigation.acceptsPress(.popup(.popup), at: start))
    #expect(navigation.acceptsPress(.toggleRead, at: start.addingTimeInterval(0.05)))
    #expect(navigation.acceptsPress(.toggleRead, at: start.addingTimeInterval(0.1)), "the next session after ↓")
    #expect(!navigation.acceptsPress(.popup(.popup), at: start.addingTimeInterval(0.1)), "Cmd+F's repeat still skipped")
  }

  @Test("the skip line names the shortcut and the gap")
  func skipLine() {
    #expect(DiagnosticsTrace.shortcutRepeat(.popup(.popup), afterMs: 0)
      == "shortcut ⌘F: second call of the same press after 0 ms, skipped")
    #expect(DiagnosticsTrace.shortcutRepeat(.tab(.session("s")), afterMs: 12)
      == "shortcut ⌘digit: second call of the same press after 12 ms, skipped")
  }
}
