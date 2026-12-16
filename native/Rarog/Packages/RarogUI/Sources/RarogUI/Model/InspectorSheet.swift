import Foundation
import RarogContract
import RarogCore

// The session's right panel on a phone: it never stands beside the transcript there, so the same panel opens over the
// session as a drawer from the trailing edge, on every phone, at any width and in both orientations. Only a person
// opens it: the panel button in the header (left of "×"), Cmd+I, a leftward swipe on the session, the left part of the
// status line (the context ring and git) or the background pill. A phone has no git popover with the last commit. The
// iPad, also in a narrow window, keeps its popovers and the standing panel. The open drawer's state keeps the name of
// the sheet it replaced (`inspector.sheet`, `openInspectorSheet`, `GitLineTap.panelSheet`). Rules as pure functions,
// tested on macOS (`InspectorSheetTests`, `InspectorDrawerTests`); view: `Views/Inspector/InspectorDrawer.swift`.
// Owner: panel.

/// Co robi tap w lewą część linii statusu (pierścień kontekstu i git).
public enum GitLineTap: Sendable, Equatable {
  /// Linia nie jest przyciskiem.
  case none
  /// Dymek gita: ostatni commit i zmienione pliki (iPad).
  case gitPopover
  /// Panel stoi obok transkryptu: tap przewija go do zmian w katalogu (iPad).
  case scrollPanel
  /// A phone: the session's panel as the drawer, scrolled to the anchor.
  case panelSheet(anchor: String)

  /// The tap opens the panel's drawer (the reader's hint says so instead of "last commit and changed files").
  public var opensSheet: Bool {
    if case .panelSheet = self { return true }
    return false
  }
}

/// Co robi tap w pigułkę „w tle”.
public enum BackgroundPillTap: Sendable, Equatable {
  /// Dymek z zadaniami w tle (iPad, Codex).
  case popover
  /// A phone: the session's panel as the drawer, scrolled to the anchor.
  case panelSheet(anchor: String)
}

/// How the right panel shows where it opens.
public enum InspectorPresentation: Sendable, Equatable {
  /// Beside the transcript (the iPad).
  case column
  /// A drawer over the session from the trailing edge (every phone).
  case drawer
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

  /// A tap on the background pill of session `sessionId`: on a phone beside a session with a panel, the panel's drawer
  /// at the top (IN THE BACKGROUND), otherwise the popover.
  public func backgroundPillTap(_ state: AppState, sessionId: String, phone: Bool) -> BackgroundPillTap {
    inspectorSheetMode(phone: phone) && inspectorSession(state) == sessionId ? .panelSheet(anchor: InspectorModel.backgroundAnchor) : .popover
  }

  /// The session whose panel drawer is open: only the session with a panel on screen (`inspectorSession`).
  public func inspectorSheetSession(_ state: AppState) -> String? {
    // The panel standing beside the transcript and its sheet never show together.
    guard let id = inspector.sheet, id == inspectorSession(state), !inspector.standing else { return nil }
    return id
  }

  /// A person's tap: the anchor of THIS session (others keep theirs) and the drawer open at it.
  public func openInspectorSheet(sessionId: String, anchor: String) {
    inspector.anchors[sessionId] = anchor
    inspector.sheet = sessionId
    // One drawer at a time: the panel's drawer takes the list's down.
    if drawerOpen { setDrawerOpen(false, cause: .panel) }
  }

  /// Przycisk panelu w nagłówku sesji. Telefon: przy każdej sesji z panelem, bo szuflada mieści się zawsze. iPad: tylko
  /// gdy panel obok transkryptu ma co zrobić (``inspectorAvailable(_:)``).
  public func inspectorButtonShown(_ state: AppState, phone: Bool) -> Bool {
    phone ? inspectorSession(state) != nil : inspectorAvailable(state)
  }

  /// The panel button is "selected": the drawer is open (a phone) or the panel stands beside the transcript (the iPad).
  public func inspectorButtonSelected(_ state: AppState, phone: Bool) -> Bool {
    phone && inspectorSheetSession(state) != nil || inspectorVisible(state)
  }

  /// The panel opens over the session (`inspector.sheet`), never beside the transcript: every phone.
  public func inspectorSheetMode(phone: Bool) -> Bool {
    phone
  }

  /// How the panel shows on this device: beside the transcript on the iPad; on every phone, at any width and in both
  /// orientations, a drawer over the session from the trailing edge, with the list left as it is.
  public func inspectorPresentation(phone: Bool) -> InspectorPresentation {
    inspectorSheetMode(phone: phone) ? .drawer : .column
  }

  /// A tap on the header's panel button: the drawer on a phone, otherwise the panel beside the transcript
  /// (``toggleInspector(_:)``).
  public func pressInspectorButton(_ state: AppState, phone: Bool) {
    if inspectorSheetMode(phone: phone) { toggleInspectorSheet(state) } else { toggleInspector(state) }
  }

  /// A tap on the panel button on a phone: the drawer at the top of the panel (IN THE BACKGROUND); an open one closes.
  public func toggleInspectorSheet(_ state: AppState) {
    if inspectorSheetSession(state) != nil { return closeInspectorSheet() }
    guard let id = inspectorSession(state) else { return }
    openInspectorSheet(sessionId: id, anchor: InspectorModel.backgroundAnchor)
  }

  /// A gesture, Esc or another screen closed the drawer. The anchor stays for the next opening.
  public func closeInspectorSheet() {
    if inspector.sheet != nil { inspector.sheet = nil }
  }
}
