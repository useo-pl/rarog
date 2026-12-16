import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// The phone's right panel as the drawer: when the status line and the background pill open it, at which anchor, and
// that nothing opens it by itself. The iPad keeps the git popover and the standing panel.

/// Sesja Claude `s1` (repo na gałęzi `main`), Claude bez repozytorium `nr`, wpis Codexa `cx`.
@MainActor
private func sheetState() -> AppState {
  var state = Sample.state(session: Sample.session(id: "s1", title: "rarog", extra: #""branch":"main""#))
  state.sessions["nr"] = Sample.session(id: "nr", title: "rarog")
  state.sessions["cx"] = Sample.session(id: "cx", title: "rarog", extra: #""engine":"codex","branch":"main""#)
  return state
}

/// Telefon na sesji `id`: panel obok nie wchodzi w grę (`eligible == false`).
@MainActor
private func phone(on id: String = "s1") -> RarogNavigation {
  let navigation = RarogNavigation(prefs: MemoryPreferences())
  navigation.detail = .session(id)
  navigation.inspector.noteLayout(columnWidth: 390, eligible: false)
  return navigation
}

/// A phone at a compact width on session `s1` (an ordinary phone, in portrait or landscape): `noteLayout` says phone.
@MainActor
private func compactPhone(columnWidth: Double) -> RarogNavigation {
  let navigation = RarogNavigation(prefs: MemoryPreferences())
  navigation.detail = .session("s1")
  navigation.inspector.noteLayout(columnWidth: columnWidth, eligible: false, phone: true)
  return navigation
}

/// iPad na sesji `s1` z miejscem na panel.
@MainActor
private func pad() -> RarogNavigation {
  let navigation = RarogNavigation(prefs: MemoryPreferences())
  navigation.detail = .session("s1")
  navigation.inspector.noteLayout(columnWidth: 1056, eligible: true)
  return navigation
}

@MainActor
@Suite("prawy panel na telefonie: wejścia i kotwice")
struct InspectorSheetEntryTests {
  @Test("phone: the git line without the background pill opens the drawer at the TOP of the panel")
  func phoneGitWithRepo() throws {
    let state = sheetState()
    let session = try #require(state.sessions["s1"])
    let tap = phone().gitLineTap(state, session: session, isRepo: true, phone: true)
    #expect(tap == .panelSheet(anchor: InspectorModel.backgroundAnchor), "linia to jedyne wejście: góra, nie dno")
    #expect(tap.opensSheet, "podpowiedź czytnika mówi o panelu, nie o commicie")
    #expect(!GitLineTap.gitPopover.opensSheet && !GitLineTap.scrollPanel.opensSheet && !GitLineTap.none.opensSheet)
  }

  @Test("phone: beside the background pill (which leads to the top) the git line opens the drawer at the CHANGES")
  func phoneGitBesidePill() throws {
    var state = sheetState()
    state.sessions["bg"] = Sample.session(
      id: "bg", title: "rarog", extra: #""branch":"main","backgroundTasks":[{"id":"t","kind":"command"}]"#)
    let session = try #require(state.sessions["bg"])
    let navigation = phone(on: "bg")
    #expect(navigation.gitLineTap(state, session: session, isRepo: true, phone: true)
      == .panelSheet(anchor: InspectorModel.changesAnchor))
    #expect(navigation.gitLineTap(state, session: session, isRepo: false, phone: true)
      == .panelSheet(anchor: InspectorModel.backgroundAnchor), "bez repo zmian nie ma: góra")
  }

  @Test("telefon: linia bez rozwinięcia gita (sam kontekst, brak repo) też jest przyciskiem — kotwica na górze panelu")
  func phoneLineWithoutGit() throws {
    let state = sheetState()
    let session = try #require(state.sessions["nr"])
    let tap = phone(on: "nr").gitLineTap(state, session: session, isRepo: false, phone: true)
    #expect(tap == .panelSheet(anchor: InspectorModel.backgroundAnchor))
  }

  @Test("telefon: dymka gita nie ma nigdy — Codex i agent w terminalu Raroga mają linię bez przycisku")
  func phoneNeverGitPopover() throws {
    let state = sheetState()
    let codex = try #require(state.sessions["cx"])
    #expect(phone(on: "cx").gitLineTap(state, session: codex, isRepo: true, phone: true) == .none)
    let terminal = phone()
    terminal.detail = .terminal("0123456789abcdef")
    let session = try #require(state.sessions["s1"])
    #expect(terminal.gitLineTap(state, session: session, isRepo: true, phone: true) == .none)
  }

  @Test("iPad bez zmian: dymek gita, przy stojącym panelu przewinięcie do zmian, bez repo linia nie jest przyciskiem")
  func padUnchanged() throws {
    let state = sheetState()
    let session = try #require(state.sessions["s1"])
    let navigation = pad()
    #expect(navigation.gitLineTap(state, session: session, isRepo: true, phone: false) == .gitPopover)
    #expect(navigation.gitLineTap(state, session: session, isRepo: false, phone: false) == .none)
    navigation.toggleInspector(state)
    #expect(navigation.inspectorVisible(state))
    #expect(navigation.gitLineTap(state, session: session, isRepo: true, phone: false) == .scrollPanel)
    // A narrow iPad window is not a phone: still the popover, not the panel's drawer.
    let narrow = phone()
    #expect(narrow.gitLineTap(state, session: session, isRepo: true, phone: false) == .gitPopover)
  }

  @Test("background pill: on a phone the panel's drawer at the top, on the iPad and for Codex the popover")
  func backgroundPill() {
    let state = sheetState()
    #expect(phone().backgroundPillTap(state, sessionId: "s1", phone: true) == .panelSheet(anchor: InspectorModel.backgroundAnchor))
    #expect(pad().backgroundPillTap(state, sessionId: "s1", phone: false) == .popover)
    #expect(phone(on: "cx").backgroundPillTap(state, sessionId: "cx", phone: true) == .popover)
  }
}

@MainActor
@Suite("prawy panel na telefonie: otwarcie, kotwica sesji i zamknięcie")
struct InspectorSheetStateTests {
  @Test("nothing opens the drawer by itself: a fresh navigation and a return to the session have none")
  func neverOpensByItself() {
    let state = sheetState()
    let navigation = phone()
    #expect(navigation.inspectorSheetSession(state) == nil)
    navigation.inspector.anchors["s1"] = InspectorModel.changesAnchor
    #expect(navigation.inspectorSheetSession(state) == nil, "an anchor alone opens no drawer")
  }

  @Test("opening sets THIS session's anchor and the drawer at it; another session keeps its anchor")
  func openSetsAnchor() {
    let state = sheetState()
    let navigation = phone()
    navigation.inspector.anchors["nr"] = InspectorModel.finishedAnchor
    navigation.openInspectorSheet(sessionId: "s1", anchor: InspectorModel.changesAnchor)
    #expect(navigation.inspectorSheetSession(state) == "s1")
    #expect(navigation.inspector.anchors["s1"] == InspectorModel.changesAnchor)
    #expect(navigation.inspector.anchors["nr"] == InspectorModel.finishedAnchor)
    navigation.closeInspectorSheet()
    #expect(navigation.inspectorSheetSession(state) == nil)
    #expect(navigation.inspector.anchors["s1"] == InspectorModel.changesAnchor, "kotwica zostaje na następne otwarcie")
  }

  @Test("a change of session closes the drawer like every app window, and a return to the session does not revive it")
  func sessionChangeCloses() {
    let state = sheetState()
    let navigation = phone()
    navigation.openInspectorSheet(sessionId: "s1", anchor: InspectorModel.backgroundAnchor)
    navigation.detail = .session("nr")
    #expect(navigation.inspectorSheetSession(state) == nil)
    navigation.detail = .session("s1")
    #expect(navigation.inspectorSheetSession(state) == nil)
    navigation.openInspectorSheet(sessionId: "s1", anchor: InspectorModel.backgroundAnchor)
    navigation.detail = nil
    navigation.detail = .session("s1")
    #expect(navigation.inspectorSheetSession(state) == nil, "powrót do listy w stosie też zamyka")
  }

  @Test("signing out drops the drawer: after signing in again on the same session it does not come back by itself")
  func logoutDrops() {
    let state = sheetState()
    let navigation = phone()
    navigation.openInspectorSheet(sessionId: "s1", anchor: InspectorModel.changesAnchor)
    navigation.dropSheet()
    #expect(navigation.detail == .session("s1"), "nawigacja przeżywa wylogowanie")
    #expect(navigation.inspectorSheetSession(state) == nil)
  }

  @Test("no drawer for another session: a request for a session not on the screen shows nothing")
  func onlyForScreenSession() {
    let state = sheetState()
    let navigation = phone()
    navigation.openInspectorSheet(sessionId: "nr", anchor: InspectorModel.backgroundAnchor)
    #expect(navigation.inspectorSheetSession(state) == nil)
  }
}

@MainActor
@Suite("the panel button in the header: a phone opens the drawer, the iPad as before")
struct InspectorHeaderButtonTests {
  @Test("telefon: przycisk stoi przy sesji z panelem; Codex i brak sesji — bez przycisku")
  func phoneShown() {
    let state = sheetState()
    #expect(phone().inspectorButtonShown(state, phone: true))
    #expect(!phone(on: "cx").inspectorButtonShown(state, phone: true), "Codex nie ma panelu")
    let none = phone()
    none.detail = nil
    #expect(!none.inspectorButtonShown(state, phone: true))
  }

  @Test("phone: a tap opens the drawer at the panel's top and is selected, a second tap closes it; the anchor stays")
  func phoneToggle() {
    let state = sheetState()
    let navigation = phone()
    navigation.inspector.anchors["s1"] = InspectorModel.changesAnchor
    #expect(!navigation.inspectorButtonSelected(state, phone: true))
    navigation.toggleInspectorSheet(state)
    #expect(navigation.inspectorSheetSession(state) == "s1")
    #expect(navigation.inspector.anchors["s1"] == InspectorModel.backgroundAnchor, "przycisk otwiera na górze")
    #expect(navigation.inspectorButtonSelected(state, phone: true))
    #expect(!navigation.inspector.open, "preferencja stojącego panelu iPada bez zmian")
    navigation.toggleInspectorSheet(state)
    #expect(navigation.inspectorSheetSession(state) == nil)
    #expect(!navigation.inspectorButtonSelected(state, phone: true))
  }

  @Test("telefon: tap przy Codexie nic nie otwiera")
  func phoneCodexNoop() {
    let state = sheetState()
    let navigation = phone(on: "cx")
    navigation.toggleInspectorSheet(state)
    #expect(navigation.inspector.sheet == nil)
  }

  // Catches: an ordinary phone whose panel opened as a sheet, and Cmd+I left out of the menu at a compact width.
  @Test("a phone at a compact width, in portrait or landscape: the button and Cmd+I open the drawer and close it")
  func compactPhoneOpensDrawer() {
    let state = sheetState()
    for width in [402.0, 874.0] {
      let navigation = compactPhone(columnWidth: width)
      #expect(navigation.inspectorPresentation(phone: true) == .drawer, "\(width) pt")
      navigation.pressInspectorButton(state, phone: true)
      #expect(navigation.inspectorSheetSession(state) == "s1", "\(width) pt: the button opens the drawer")
      navigation.pressInspectorButton(state, phone: true)
      #expect(navigation.inspectorSheetSession(state) == nil, "\(width) pt: the button closes it")
      #expect(navigation.shortcutMenu(state).canToggleInspector, "\(width) pt: Cmd+I in the menu")
      #expect(navigation.toggleInspector(state) == .opened, "\(width) pt")
      #expect(navigation.inspectorSheetSession(state) == "s1", "\(width) pt: Cmd+I opens the drawer")
      #expect(navigation.inspector.anchors["s1"] == InspectorModel.backgroundAnchor, "at the top, as the button")
      #expect(navigation.toggleInspector(state) == .closed, "\(width) pt")
      #expect(navigation.inspectorSheetSession(state) == nil, "\(width) pt: Cmd+I closes it")
      #expect(!navigation.inspector.open, "the iPad's open preference stays off")
    }
  }

  // Catches: the menu offering "Show panel" over the open drawer, which Cmd+I then closes.
  @Test("a phone: the menu's Cmd+I says it hides the panel while the drawer is open, as the button shows it selected")
  func phoneMenuTitleFollowsTheDrawer() {
    let state = sheetState()
    for navigation in [compactPhone(columnWidth: 402), regularPhone(columnWidth: 956)] {
      #expect(!navigation.shortcutMenu(state).inspectorVisible, "closed: Cmd+I shows the panel")
      navigation.pressInspectorButton(state, phone: true)
      #expect(navigation.shortcutMenu(state).inspectorVisible, "open: Cmd+I hides the panel")
      navigation.toggleInspector(state)
      #expect(!navigation.shortcutMenu(state).inspectorVisible, "closed again by Cmd+I")
    }
  }

  @Test("a narrow iPad window has no panel: Cmd+I stays out of the menu and does nothing")
  func narrowPadWithoutPanel() {
    let state = sheetState()
    let narrow = phone()
    #expect(!narrow.shortcutMenu(state).canToggleInspector)
    #expect(narrow.toggleInspector(state) == .unavailable)
    #expect(narrow.inspectorSheetSession(state) == nil)
  }

  @Test("iPad bez zmian: przycisk tam, gdzie panel się mieści, zaznaczony przy stojącym panelu; wąskie okno — bez")
  func padUnchanged() {
    let state = sheetState()
    let navigation = pad()
    #expect(navigation.inspectorButtonShown(state, phone: false))
    #expect(!navigation.inspectorButtonSelected(state, phone: false))
    navigation.toggleInspector(state)
    #expect(navigation.inspectorButtonSelected(state, phone: false))
    let narrow = phone()
    #expect(!narrow.inspectorButtonShown(state, phone: false), "wąskie okno iPada zostaje bez przycisku")
  }
}

/// A phone at a regular width (an unfolded foldable, a large phone in landscape) on session `s1`.
@MainActor
private func regularPhone(columnWidth: Double, prefs: MemoryPreferences = MemoryPreferences()) -> RarogNavigation {
  let navigation = RarogNavigation(prefs: prefs)
  navigation.detail = .session("s1")
  navigation.inspector.noteLayout(columnWidth: columnWidth, eligible: true, phone: true)
  return navigation
}

@MainActor
@Suite("right panel on a phone at a regular width")
struct InspectorRegularPhoneTests {
  @Test("git line and the background pill open the panel over the session at any width, never the iPad's popovers")
  func statusLineTaps() throws {
    let state = sheetState()
    let session = try #require(state.sessions["s1"])
    for width in [669.0, 951.0] {
      let navigation = regularPhone(columnWidth: width)
      #expect(navigation.gitLineTap(state, session: session, isRepo: true, phone: true).opensSheet)
      #expect(
        navigation.backgroundPillTap(state, sessionId: "s1", phone: true)
          == .panelSheet(anchor: InspectorModel.backgroundAnchor))
    }
  }

  @Test("the presentation: every phone opens the panel as the drawer, at any width and height; the iPad as the column")
  func presentationRule() {
    #expect(compactPhone(columnWidth: 402).inspectorPresentation(phone: true) == .drawer, "an ordinary phone, portrait")
    #expect(compactPhone(columnWidth: 874).inspectorPresentation(phone: true) == .drawer, "and in landscape")
    #expect(regularPhone(columnWidth: 669).inspectorPresentation(phone: true) == .drawer, "unfolded, portrait")
    #expect(regularPhone(columnWidth: 951).inspectorPresentation(phone: true) == .drawer, "unfolded, landscape")
    #expect(regularPhone(columnWidth: 2000).inspectorPresentation(phone: true) == .drawer, "never the column")
    #expect(
      regularPhone(columnWidth: 956).inspectorPresentation(phone: true) == .drawer,
      "a large phone in landscape")
    #expect(pad().inspectorPresentation(phone: false) == .column)
  }

  // Catches: a large phone in landscape whose panel opened as a sheet, and a panel stored open standing beside it.
  @Test("a large phone in landscape: the button opens the drawer, and a saved open panel never stands beside it")
  func largePhoneInLandscapeOpensDrawer() {
    let state = sheetState()
    let prefs = MemoryPreferences()
    prefs.set(true, forKey: NavigationPreferences.inspectorOpen)
    let navigation = regularPhone(columnWidth: 956, prefs: prefs)
    #expect(!navigation.inspectorVisible(state))
    #expect(navigation.inspectorPresentation(phone: true) == .drawer)
    navigation.pressInspectorButton(state, phone: true)
    #expect(navigation.inspectorSheetSession(state) == "s1")
    #expect(!navigation.inspectorVisible(state))
    #expect(navigation.toggleInspector(state) == .closed, "Cmd+I closes it")
    #expect(navigation.inspectorSheetSession(state) == nil)
  }
}
