import Foundation
import Observation
import RarogContract
import RarogCore

// Prawy panel sesji na iPadzie: co dzieje się w tle OTWARTEJ sesji, co ostatnio
// się skończyło i co zmieniło się w katalogu. Otwiera i zamyka go wyłącznie człowiek (Cmd+I, przycisk w nagłówku),
// a urządzenie pamięta, że ma być otwarty, dopóki go nie zamknie. Reguły — czyste funkcje, testy na macOS; stan
// widoku i zapis preferencji — `RarogInspector`. Widok: `Views/Inspector/`. Właściciel: panel.

public enum InspectorModel {
  /// Panel width without a saved preference (pt). Every width here is the panel's place beside the transcript: the
  /// box it draws (`boxWidth(of:)`) and the box's screen inset from the window's trailing edge.
  public static let defaultWidth: Double = 320
  /// Range of the width set by dragging the divider (pt).
  public static let minWidth: Double = 280
  public static let maxWidth: Double = 560
  /// The transcript next to the panel keeps at least this much (pt), as at the bottom of the hysteresis band with
  /// the default width; a narrower column narrows the panel, not the transcript.
  public static let transcriptMinWidth: Double = 560
  /// One VoiceOver adjustment of the width (pt).
  public static let adjustmentStep: Double = 40
  /// Detail column from which the panel appears (pt), whatever the panel's width: with the default 320 pt the
  /// transcript keeps at least 600 pt.
  public static let showWidth: Double = 920
  /// Stojący panel chowa się dopiero poniżej tej szerokości — histereza: obrót, Stage Manager czy poszerzenie listy
  /// o kilka punktów nie zdejmują panelu i nie stawiają go z powrotem w kolejnych klatkach.
  public static let hideWidth: Double = 880

  /// Nagłówki sekcji — cele kotwicy przewinięcia panelu obok wierszy „w tle" (jedna kotwica na cały panel).
  public static let backgroundAnchor = "inspector.section.background"
  public static let finishedAnchor = "inspector.section.finished"
  public static let scheduledAnchor = "inspector.section.scheduled"
  public static let artifactsAnchor = "inspector.section.artifacts"
  public static let pullRequestsAnchor = "inspector.section.pullRequests"
  /// The threads of a coordinator (`InspectorThreadsSection`).
  public static let threadsAnchor = "inspector.section.threads"
  /// Tap w linię gita przy widocznym panelu stawia kotwicę tutaj.
  public static let changesAnchor = "inspector.section.changes"

  /// Czy panel mieści się w kolumnie szczegółu. `eligible` = iPad w zwykłej szerokości (telefon i wąskie okno
  /// nigdy). `standing` = panel już stoi: wtedy trzyma się do 880 pt; panel, który nie stoi (zamknięty, schowany
  /// z braku miejsca, przed pierwszym pomiarem), staje dopiero od 920 pt — histereza dotyczy WYŁĄCZNIE stojącego
  /// panelu, więc zamknięcie przy 900 pt nie zostawia „miejsca” na ponowne otwarcie.
  public static func fits(columnWidth: Double, eligible: Bool, standing: Bool) -> Bool {
    guard eligible else { return false }
    return columnWidth >= (standing ? hideWidth : showWidth)
  }

  /// The width a column of `columnWidth` pt shows for the preferred width: never below 280 pt, and the transcript
  /// keeps 560 pt. The preference itself stays; the preferred width returns when the room does.
  public static func displayedWidth(preferred: Double, columnWidth: Double) -> Double {
    max(minWidth, min(preferred, columnWidth - transcriptMinWidth))
  }

  /// A width set by hand (drag, VoiceOver) in a column of `columnWidth` pt: within 280...560 pt and leaving the
  /// transcript 560 pt.
  public static func handWidth(_ proposed: Double, columnWidth: Double) -> Double {
    let upper = max(minWidth, min(maxWidth, columnWidth - transcriptMinWidth))
    return min(max(proposed, minWidth), upper)
  }

  /// The box drawn in a panel `width` pt wide: one screen inset (`ControlMetrics.Box.screenInset`) off the window's
  /// trailing edge and flush with the transcript, so the default 320 pt is a 312 pt box.
  public static func boxWidth(of width: Double) -> Double {
    width - Double(ControlMetrics.Box.screenInset)
  }

  /// The saved preference: no entry, a non-number or a non-finite number is the default; the rest is clamped to
  /// 280...560 pt.
  public static func preferredWidth(stored: Any?) -> Double {
    guard let value = (stored as? NSNumber)?.doubleValue ?? stored as? Double, value.isFinite else {
      return defaultWidth
    }
    return min(max(value, minWidth), maxWidth)
  }
}

/// Device preference keys of the Files section, beside the panel's own in `NavigationPreferences`.
public enum InspectorFilesPreferences {
  /// ``FileTreeMode`` raw value; anything else reads as Files.
  public static let mode = "rarog.inspectorFilesMode"
  /// The `.*` button of the file search is on.
  public static let regex = "rarog.inspectorFilesRegex"
}

/// Wynik Cmd+I albo przycisku nagłówka.
public enum InspectorToggle: Sendable, Equatable {
  case opened
  case closed
  /// Kolumna za wąska: preferencja bez zmian, człowiek dostaje zdanie, jak zrobić miejsce.
  case noRoom
  /// Na ekranie nie ma sesji Claude (terminal, Codex, projekt, telefon) — skrót milczy.
  case unavailable
}

/// Stan panelu: preferencje urządzenia `rarog.inspectorOpen`, `rarog.inspectorChangesCollapsed`,
/// `rarog.inspectorClosedThreadsExpanded` i `rarog.inspectorWidth` (przeżywają
/// zmianę sesji, obrót i restart apki),
/// pomiar kolumny szczegółu (`DetailView`) i to, czy otwarty panel stoi (histereza tylko dla stojącego), oraz —
/// w pamięci procesu — kotwica przewinięcia
/// i rozwinięcia faz workflow KAŻDEJ sesji osobno: powrót do sesji wraca do jej miejsca, a inna sesja nie
/// dostaje cudzego.
@MainActor
@Observable
public final class RarogInspector {
  public private(set) var open: Bool
  /// A regular width, on any device: the panel beside the transcript can stand at all.
  public private(set) var eligible = false
  /// The device is a phone: the panel never stands beside the transcript there; it opens over the session as a drawer
  /// at any width (`RarogNavigation.inspectorPresentation(phone:)`).
  public private(set) var phone = false
  /// Szerokość kolumny szczegółu z ostatniego pomiaru (pt).
  public private(set) var columnWidth: Double = 0
  /// Otwarty panel stoi w kolumnie: stanął od 920 pt i trzyma się do 880 pt. Zamknięty — nigdy (zamknięcie zeruje
  /// histerezę). Nie zależy od trasy: powrót z terminala do sesji przy 900 pt zostawia stojący panel.
  public private(set) var standing = false
  /// Kotwica przewinięcia panelu per sesja: id wiersza „w tle" albo nagłówka sekcji.
  public var anchors: [String: String] = [:]
  /// Rozwinięcia faz workflow per sesja (popover ma swoje, `BackgroundTasksPanel`).
  public var expansions: [String: WorkflowExpansion] = [:]
  /// The whole Files tree folded to its section header: the device preference `rarog.inspectorChangesCollapsed`, one
  /// for all sessions. Folded by hand stays folded, unfolded stays unfolded, also after a session switch, a new git
  /// frame and a relaunch. The directory toggles of the tree (`FileTreeStore`, per session) are apart from it.
  public private(set) var changesCollapsed: Bool
  /// The closed threads of THREADS unfolded under their row: the device preference
  /// `rarog.inspectorClosedThreadsExpanded`, one for all sessions, folded by default.
  public private(set) var closedThreadsExpanded: Bool
  /// Phone: the session whose panel stands as the drawer (`Model/InspectorSheet.swift`). Only a human tap opens it; a
  /// gesture, an app window and a change of screen close it (`RarogNavigation.detail`).
  public internal(set) var sheet: String?
  /// Width the human chose: the device preference `rarog.inspectorWidth`, written at the end of a drag.
  public private(set) var preferredWidth: Double
  /// Width during a drag of the divider, before it is saved.
  public private(set) var dragWidth: Double?
  /// The Files / Changed only toggle of the Files section: the device preference `rarog.inspectorFilesMode`, one for
  /// all sessions. A source without the toggle (the fallback tree) draws its tree and leaves the preference alone.
  public private(set) var filesMode: FileTreeMode
  /// The `.*` button of the file search: the device preference `rarog.inspectorFilesRegex`.
  public private(set) var searchRegex: Bool
  /// The text of the file search field per session, in process memory only.
  private var searchTexts: [String: String] = [:]
  /// Directories folded in the search result per session; they go with the query.
  private var folds: [String: Set<FilePathKey>] = [:]

  @ObservationIgnored private let prefs: PreferenceStore
  /// Width shown when the current drag started; the drag's translation counts from it.
  @ObservationIgnored private var dragStart: Double?

  public init(prefs: PreferenceStore) {
    self.prefs = prefs
    open = prefs.bool(forKey: NavigationPreferences.inspectorOpen)
    changesCollapsed = prefs.bool(forKey: NavigationPreferences.inspectorChangesCollapsed)
    closedThreadsExpanded = prefs.bool(forKey: NavigationPreferences.inspectorClosedThreadsExpanded)
    preferredWidth = InspectorModel.preferredWidth(stored: prefs.object(forKey: NavigationPreferences.inspectorWidth))
    filesMode = (prefs.object(forKey: InspectorFilesPreferences.mode) as? String).flatMap(FileTreeMode.init) ?? .all
    searchRegex = prefs.bool(forKey: InspectorFilesPreferences.regex)
  }

  /// A new mode drops the folds of Changed only and of a result: they belong to the tree they were made in.
  public func setFilesMode(_ value: FileTreeMode) {
    guard value != filesMode else { return }
    filesMode = value
    if !folds.isEmpty { folds = [:] }
    prefs.set(value.rawValue, forKey: InspectorFilesPreferences.mode)
  }

  public func setSearchRegex(_ value: Bool) {
    guard value != searchRegex else { return }
    searchRegex = value
    prefs.set(value, forKey: InspectorFilesPreferences.regex)
  }

  public func searchText(for session: String) -> String { searchTexts[session] ?? "" }

  /// The field's new text. A query that turns active or inactive drops the folds of the tree shown before: the folds
  /// of Changed only hide no hit, and a result's do not outlive its query.
  public func setSearchText(_ text: String, for session: String) {
    let before = searchTexts[session, default: ""]
    guard before != text else { return }
    searchTexts[session] = text
    let active = FileSearchQuery(text: text, regex: searchRegex).isActive
    if active != FileSearchQuery(text: before, regex: searchRegex).isActive, folds[session] != nil {
      folds[session] = nil
    }
  }

  public func resultFolds(for session: String) -> Set<FilePathKey> { folds[session] ?? [] }

  /// A tap on a directory of the search result (``FileSearch/toggledFolds(_:directory:)``).
  public func toggleResultFold(_ directory: FileTreeDirectoryRow, in session: String) {
    folds[session] = FileSearch.toggledFolds(folds[session] ?? [], directory: directory)
  }

  /// The panel's width in the measured column (pt): the live drag width, otherwise the preference, either narrowed
  /// to the room (a column narrowing mid-drag narrows the live width too).
  public var displayedWidth: Double {
    InspectorModel.displayedWidth(preferred: dragWidth ?? preferredWidth, columnWidth: columnWidth)
  }

  /// The box the panel draws in its displayed width (pt).
  public var boxWidth: Double { InspectorModel.boxWidth(of: displayedWidth) }

  /// The divider moved by `translation` pt since the gesture began (negative = to the left = wider). The width
  /// follows live; nothing is saved until ``endDrag()``, and the panel stays open and standing.
  public func drag(translation: Double) {
    let start = dragStart ?? displayedWidth
    dragStart = start
    let next = InspectorModel.handWidth(start - translation, columnWidth: columnWidth)
    if next != dragWidth { dragWidth = next }
  }

  /// End of the drag: the width reached becomes the preference, written once.
  public func endDrag() {
    defer { dragStart = nil }
    guard let width = dragWidth else { return }
    dragWidth = nil
    savePreferredWidth(width)
  }

  /// VoiceOver adjustment: the shown width plus `delta`, within the drag limits, saved at once.
  public func adjustWidth(by delta: Double) {
    savePreferredWidth(InspectorModel.handWidth(displayedWidth + delta, columnWidth: columnWidth))
  }

  private func savePreferredWidth(_ width: Double) {
    if width != preferredWidth { preferredWidth = width }
    prefs.set(width, forKey: NavigationPreferences.inspectorWidth)
  }

  /// Panel, który nie stoi, może stanąć: kolumna ma co najmniej 920 pt.
  public var canOpen: Bool {
    InspectorModel.fits(columnWidth: columnWidth, eligible: columnAllowed, standing: false)
  }

  /// The panel may stand beside the transcript at all: a regular width, never on a phone.
  private var columnAllowed: Bool { eligible && !phone }

  /// Pomiar kolumny szczegółu (`MainSplitView`: the split view's width less the list beside it, so the value does
  /// not change when the panel stands): szerokość i to, czy panel w ogóle wchodzi w grę.
  public func noteLayout(columnWidth: Double, eligible: Bool, phone: Bool = false) {
    if self.eligible != eligible { self.eligible = eligible }
    if self.phone != phone { self.phone = phone }
    if self.columnWidth != columnWidth { self.columnWidth = columnWidth }
    settle()
  }

  public func setOpen(_ value: Bool) {
    guard value != open else { return }
    open = value
    prefs.set(value, forKey: NavigationPreferences.inspectorOpen)
    settle()
  }

  public func setChangesCollapsed(_ value: Bool) {
    guard value != changesCollapsed else { return }
    changesCollapsed = value
    prefs.set(value, forKey: NavigationPreferences.inspectorChangesCollapsed)
  }

  public func setClosedThreadsExpanded(_ value: Bool) {
    guard value != closedThreadsExpanded else { return }
    closedThreadsExpanded = value
    prefs.set(value, forKey: NavigationPreferences.inspectorClosedThreadsExpanded)
  }

  /// Stojący panel trzyma się do 880 pt, niestojący (także zamknięty przed chwilą) staje od 920 pt.
  private func settle() {
    let next = open
      && InspectorModel.fits(columnWidth: columnWidth, eligible: columnAllowed, standing: standing)
    if next != standing { standing = next }
    // A standing panel takes the phone's sheet down for good, so the sheet does not come back when the panel goes.
    if standing, sheet != nil { sheet = nil }
  }
}

extension RarogNavigation {
  /// Sesja Claude na ekranie, przy której panel ma sens: transkrypt z polem wiadomości. Terminal (także wpis agenta
  /// z `termId` — Codex albo Claude uruchomiony w terminalu Raroga), stan Codexa, ekran projektu i sesja jeszcze
  /// nieznana liście — `nil`.
  public func inspectorSession(_ state: AppState) -> String? {
    guard case let .session(id) = detail, terminalRoute(state) == nil, let session = state.sessions[id],
      !session.isStateOnly
    else { return nil }
    return id
  }

  /// Przycisk w nagłówku ma co zrobić: zamknąć stojący panel albo otworzyć go przy kolumnie od 920 pt.
  public func inspectorAvailable(_ state: AppState) -> Bool {
    inspectorSession(state) != nil && (inspector.standing || inspector.canOpen)
  }

  /// Panel stoi obok transkryptu.
  public func inspectorVisible(_ state: AppState) -> Bool {
    inspector.standing && inspectorSession(state) != nil
  }

  /// Cmd+I has something to do: a Claude session on screen, on a phone at any width (its drawer) or at a regular
  /// width on the iPad (its column, or the sentence saying there is no room). A narrow iPad window has no panel.
  public func inspectorToggleAvailable(_ state: AppState) -> Bool {
    (inspector.eligible || inspector.phone) && inspectorSession(state) != nil
  }

  /// Cmd+I i przycisk nagłówka. Stojący panel zamyka zawsze; za wąska kolumna NIE zmienia preferencji (panel,
  /// który człowiek zostawił otwarty, wróci sam, gdy zrobi się miejsce) — zamiast tego ``InspectorToggle/noRoom``.
  @discardableResult
  public func toggleInspector(_ state: AppState) -> InspectorToggle {
    if inspectorVisible(state) {
      inspector.setOpen(false)
      return .closed
    }
    guard inspectorToggleAvailable(state) else { return .unavailable }
    // A phone: the drawer, as its header button opens it. An open one closes.
    if inspectorSheetMode(phone: inspector.phone) || inspectorSheetSession(state) != nil {
      toggleInspectorSheet(state)
      return inspectorSheetSession(state) == nil ? .closed : .opened
    }
    guard inspector.canOpen else { return .noRoom }
    closeInspectorSheet()
    inspector.setOpen(true)
    return .opened
  }
}
