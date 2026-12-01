import Foundation
import Testing

// Strażnik źródeł nagłówka i paska listy: chipy linii statusu bez obrysu, „Nowa sesja"
// w stylu ikon nagłówka z tym samym celem dotyku. Właściciel: nagłówek i lista.

@Suite("nagłówek i pasek listy: strażnik źródeł")
struct HeaderChromeSourceTests {
  /// Kod bez komentarzy (jak `SessionListSourceTests.code`).
  private static func code(_ relative: String) throws -> String {
    try SessionListSourceTests.code(relative)
  }

  @Test("the “background” and “↑ CLI” chips stand on the column's control fill, no line; field pills keep the line by default")
  func chipsWithoutBorder() throws {
    let code = try Self.code("Views/Header/SessionPills.swift")
    #expect(code.contains("var bordered = true"), "obrys domyślnie — pigułki pola bez niego znikają na karcie")
    #expect(code.contains("if bordered { Capsule().strokeBorder("), "obrys tylko na żądanie")
    #expect(code.components(separatedBy: "variant: .ctl(.column)").count - 1 == 2, "exactly the two status chips")
    // Kropka „w tle" to znak pracy: przy samych subagentach w postoju pigułka stoi bez niej.
    // The background pill's call spans lines (the long-wait mark sits between the dot and the variant), so the check
    // reads the call from its dot to the first variant argument after it.
    let dot = try #require(code.range(of: "tone: .run, leadingDot: badge.working ? Palette.run : nil,"), "„w tle”")
    let variant = try #require(code[dot.upperBound...].range(of: "variant:"), "„w tle”")
    #expect(code[variant.upperBound...].hasPrefix(" .ctl(.column), open: open)"), "the background pill shows it is open")
    #expect(code.contains("UICopy.cliUpdatePill(update.installed), tone: .run,\n        variant: .ctl(.column))"), "„↑ CLI”")
  }

  /// Catches one list bar button drawn in another style (a bare glyph beside the circles, or a circle with its own
  /// target that leaves a dead gap between the targets).
  @Test("every list bar button is a circle of one style, without the bar's glass capsule")
  func listBarCircles() throws {
    let host = try Self.code("Views/NewSession/NewSessionListButton.swift")
    let buttons = try [host, Self.code("Views/Settings/SettingsSheet.swift"),
                       Self.code("Views/VoiceAgent/VoiceAgentSessionsListButton.swift")].joined(separator: "\n")
    // The magnifier, New Session, Settings and the voice conversation's glyph.
    #expect(buttons.components(separatedBy: ".buttonStyle(ListBarCircleStyle(").count - 1 == 4, "four circles")
    #expect(!host.contains("HeaderIconButtonStyle"), "no bare glyph in the list bar")
    #expect(host.contains(".sharedBackgroundVisibility(.hidden)"))
    #expect(host.contains(".shortcutTip(UICopy.newSessionTitle, .newSession)"), "podpowiedź „Nowa sesja (⌘N)”")
    let style = try Self.code("Views/Header/HeaderIconButton.swift")
    #expect(style.contains("minWidth: HeaderMetrics.iconTarget, minHeight: HeaderMetrics.iconTarget"), "cel bez zmian")
    let tabs = try Self.code("Views/Projects/ProjectTabBar.swift")
    // Odczyt wskaźnika w etykiecie `Menu` nie zapalał płytki na iPadzie: stoi nad menu.
    #expect(tabs.contains("RarogHoverReader(enabled: !addBusy) { hovered in\n      Menu {"), "wskaźnik „+” nad menu")
  }

  @Test("no shortcut digits on the bar; the chip and the current tab open the project's window through one call")
  func barWithoutDigits() throws {
    let tabs = try ["ProjectTabBar", "ProjectTabButton"]
      .map { try Self.code("Views/Projects/\($0).swift") }.joined(separator: "\n")
    // The digits of Cmd+1…9 live in the rows of the project's window, not on the tabs.
    #expect(!tabs.contains("TabShortcutKey") && !tabs.contains("digit"), "no digit tile on a tab")
    let slot = try Self.code("Views/Header/HeaderTabsSlot.swift")
    #expect(!slot.contains("tabDigits"), "the bar draws no digits")
    // One entry point: the chip and the current tab open the same window, so its placement changes in one line.
    #expect(slot.components(separatedBy: "SessionSearchHost.openScoped(").count - 1 == 1, "one call opens the window")
  }

  @Test("bez kreski stanu pod etykietą; znak przed etykietą z jednej reguły, kolory z `TabTokens`")
  func tabsWithoutUnderline() throws {
    let tabs = try ["ProjectTabBar", "ProjectTabButton", "TabCloseRoom"]
      .map { try Self.code("Views/Projects/\($0).swift") }.joined(separator: "\n")
    #expect(!tabs.contains("Capsule()"), "kreska stanu pod etykietą zniknęła")
    #expect(tabs.contains("switch tab.mark"), "kwadracik albo nic: `ProjectTabModel.mark`")
    #expect(tabs.contains("TabTokens.square(tone)"), "kolory z jednego miejsca")
    #expect(tabs.contains("Palette.tabPlate"), "płytka bieżącej z tokenu")
  }
}
