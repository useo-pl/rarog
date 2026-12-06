import Foundation
import RarogContract
import RarogCore

// The session's right panel on a phone: it never stands beside the transcript there, so the same panel opens over the
// session, as a drawer from the trailing edge on a phone at a regular width and height (an unfolded foldable, both
// orientations) and as a sheet on any other phone. Only a person opens it: the panel button in the header (left of
// "×"), Cmd+I, a swipe from the right edge (the drawer), the left part of the status line (the context ring and git)
// or the background pill. A phone has no git popover with the last commit. The iPad, also in a narrow window, keeps
// its popovers and the standing panel. Rules as pure functions, tested on macOS (`InspectorSheetTests`,
// `InspectorDrawerTests`); views: `Views/Inspector/InspectorDrawer.swift` and `InspectorPanel+Sheet.swift` there.
// Owner: panel.

/// Co robi tap w lewą część linii statusu (pierścień kontekstu i git).
public enum GitLineTap: Sendable, Equatable {
  /// Linia nie jest przyciskiem.
  case none
  /// Dymek gita: ostatni commit i zmienione pliki (iPad).
  case gitPopover
  /// Panel stoi obok transkryptu: tap przewija go do zmian w katalogu (iPad).
  case scrollPanel
  /// Telefon: panel sesji jako arkusz, przewinięty do kotwicy.
  case panelSheet(anchor: String)

  /// Tap otwiera arkusz panelu (podpowiedź czytnika mówi to zamiast „ostatni commit i zmienione pliki”).
  public var opensSheet: Bool {
    if case .panelSheet = self { return true }
    return false
  }
}

/// Co robi tap w pigułkę „w tle”.
public enum BackgroundPillTap: Sendable, Equatable {
  /// Dymek z zadaniami w tle (iPad, Codex).
  case popover
  /// Telefon: panel sesji jako arkusz, przewinięty do kotwicy.
  case panelSheet(anchor: String)
}

/// How the right panel shows where it opens.
public enum InspectorPresentation: Sendable, Equatable {
  /// Beside the transcript (the iPad).
  case column
  /// A drawer over the session from the trailing edge (a phone at a regular width and height).
  case drawer
  /// A sheet (any other phone).
  case sheet
}

extension RarogNavigation {
  /// Tap w linię statusu `session`. `phone` = idiom telefonu (`PopoverLayout.sheetBar`), nie klasa szerokości: wąskie
  /// okno iPada zostaje przy dymku. Na telefonie przy sesji z panelem linia jest przyciskiem ZAWSZE i otwiera panel
  /// na górze (W TLE, SKOŃCZONE OSTATNIO). Na zmianach w katalogu tylko wtedy, gdy obok stoi pigułka „w tle” (ona
  /// prowadzi na górę) i git ma rozwinięcie (`StatusLine.gitExpands`): bez pigułki linia jest jedynym wejściem, a skok
  /// na dno panelu jest zbędny. Bez panelu (Codex, agent w terminalu Raroga) nie jest przyciskiem.
  public func gitLineTap(_ state: AppState, session: SessionSummary, isRepo: Bool, phone: Bool) -> GitLineTap {
    let expands = StatusLine.gitExpands(session, isRepo: isRepo)
    if inspectorSheetMode(phone: phone) {
      guard inspectorSession(state) == session.id else { return .none }
      let pill = StatusPills.background(session, inPanel: false)
      return .panelSheet(anchor: expands && pill ? InspectorModel.changesAnchor : InspectorModel.backgroundAnchor)
    }
    guard expands else { return .none }
    return inspectorVisible(state) ? .scrollPanel : .gitPopover
  }

  /// Tap w pigułkę „w tle” sesji `sessionId`: na telefonie przy sesji z panelem — arkusz panelu na górze (sekcja
  /// W TLE), inaczej dymek.
  public func backgroundPillTap(_ state: AppState, sessionId: String, phone: Bool) -> BackgroundPillTap {
    inspectorSheetMode(phone: phone) && inspectorSession(state) == sessionId ? .panelSheet(anchor: InspectorModel.backgroundAnchor) : .popover
  }

  /// Sesja, przy której stoi arkusz panelu: tylko sesja z panelem na ekranie (`inspectorSession`).
  public func inspectorSheetSession(_ state: AppState) -> String? {
    // The panel standing beside the transcript and its sheet never show together.
    guard let id = inspector.sheet, id == inspectorSession(state), !inspector.standing else { return nil }
    return id
  }

  /// Tap człowieka: kotwica TEJ sesji (inne zachowują swoje) i arkusz przy niej.
  public func openInspectorSheet(sessionId: String, anchor: String) {
    inspector.anchors[sessionId] = anchor
    inspector.sheet = sessionId
    // One drawer at a time: the panel's drawer takes the list's down.
    if drawerOpen { setDrawerOpen(false, cause: .panel) }
  }

  /// Przycisk panelu w nagłówku sesji. Telefon: przy każdej sesji z panelem, bo arkusz mieści się zawsze. iPad: tylko
  /// gdy panel obok transkryptu ma co zrobić (``inspectorAvailable(_:)``).
  public func inspectorButtonShown(_ state: AppState, phone: Bool) -> Bool {
    phone ? inspectorSession(state) != nil : inspectorAvailable(state)
  }

  /// Przycisk panelu jest „zaznaczony”: arkusz stoi (telefon) albo panel stoi obok transkryptu (iPad).
  public func inspectorButtonSelected(_ state: AppState, phone: Bool) -> Bool {
    phone && inspectorSheetSession(state) != nil || inspectorVisible(state)
  }

  /// The panel opens over the session (`inspector.sheet`), never beside the transcript: every phone.
  public func inspectorSheetMode(phone: Bool) -> Bool {
    phone
  }

  /// How the panel shows on this device: beside the transcript on the iPad; on a phone at a regular width and height
  /// (an unfolded foldable, in both orientations) a drawer over the session from the trailing edge, with the list left
  /// as it is; on any other phone (an ordinary phone, also a large one in landscape at a compact height) the sheet.
  public func inspectorPresentation(phone: Bool) -> InspectorPresentation {
    guard inspectorSheetMode(phone: phone) else { return .column }
    return inspector.eligible && !inspector.compactHeight ? .drawer : .sheet
  }

  /// A tap on the header's panel button: the sheet where the panel opens as one, otherwise the panel beside the
  /// transcript (``toggleInspector(_:)``).
  public func pressInspectorButton(_ state: AppState, phone: Bool) {
    if inspectorSheetMode(phone: phone) { toggleInspectorSheet(state) } else { toggleInspector(state) }
  }

  /// Tap w przycisk panelu na telefonie: arkusz na górze panelu (W TLE), przy stojącym arkuszu zamknięcie.
  public func toggleInspectorSheet(_ state: AppState) {
    if inspectorSheetSession(state) != nil { return closeInspectorSheet() }
    guard let id = inspectorSession(state) else { return }
    openInspectorSheet(sessionId: id, anchor: InspectorModel.backgroundAnchor)
  }

  /// Gest, Esc albo system zdjął arkusz (np. okno diffa stanęło nad nim). Kotwica zostaje na następne otwarcie.
  public func closeInspectorSheet() {
    if inspector.sheet != nil { inspector.sheet = nil }
  }
}
