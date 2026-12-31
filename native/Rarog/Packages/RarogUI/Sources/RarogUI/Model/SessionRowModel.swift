import Foundation
import RarogContract
import RarogCore

/// Słowo i ton stanu karty listy: ton daje rdzeń, słowo — copy.
public struct RowStatus: Sendable, Equatable {
  public let text: String
  public let tone: StatusTone
  /// The word stays on the list row's screen: a failure, a stop, a stuck command, a decision, a thread's merge state.
  /// `false` for the words of work and of a result (working, starting, working in the background, done, idle,
  /// discussed by voice), which the dot already says; they come back only under Differentiate Without Color. The tabs,
  /// the search, the Inbox and the reader's sentence keep every word (`text`).
  public let staysOnRow: Bool

  public init(_ session: SessionSummary) {
    let tone = session.statusTone
    // A received result the voice agent picked up says so; the tone stays that of a received result.
    let base = session.state == .waitingInput && session.resultSeen
      ? (session.seenBy == .voiceAgent ? UICopy.discussedByVoice : UICopy.idleSeen)
      : UICopy.stateLabel(session.state)
    // Whether the background is work, the core rule says, the same one the core computes the tone from: a subagent in
    // standby without a known own command is no work, and the words "working in the background" do not come with it.
    let backgroundWork = BackgroundTaskRules.tasksKeepRowWorking(session.state, session.backgroundTasks)
    let running = session.state == .running || session.state == .starting
    let stuck = BackgroundTaskRules.stuckWait(session.state, session.backgroundTasks)
    let backgroundWord = !stuck && tone == .working && !running && backgroundWork
    // Tura skończona, a coś dalej mieli w tle: barwa pracy i dwa słowa więcej. A subagent stuck on its own command
    // after the turn has its own word, with the tone `.waiting` from the same rule.
    let word = stuck ? UICopy.stuckOnCommand : backgroundWord ? UICopy.backgroundWork : base
    // A thread's merge state reaches the summary only where it wins over the session state, so its word wins too.
    text = session.threadMerge.map(Self.mergeWord) ?? word
    self.tone = tone
    staysOnRow = session.threadMerge != nil || stuck || (!backgroundWord && Self.stateStays(session.state))
  }

  /// A status with its words given: a view test renders the row with another language's state word (the copy language
  /// of a test process is fixed).
  init(text: String, tone: StatusTone, staysOnRow: Bool) {
    self.text = text
    self.tone = tone
    self.staysOnRow = staysOnRow
  }

  /// The session states whose word the row keeps on screen: what the dot alone does not say.
  static func stateStays(_ state: SessionState) -> Bool {
    switch state {
    case .starting, .running, .waitingInput, .done: false
    case .waitingPermission, .waitingQuestion, .limitReached, .error, .interrupted, .resumable, .unsupported: true
    }
  }

  static func mergeWord(_ state: ThreadMergeState) -> String {
    switch state {
    case .ready: UICopy.coordinationStateReadyToMerge
    case .merging: UICopy.coordinationStateMerging
    case .merged: UICopy.coordinationStateMerged
    }
  }
}

/// Piętro rangi karty: wyznacza wyciszenie bezczynnych. Gasnącej
/// plamy przy zmianie piętra apka nie ma.
public enum RowSection: Sendable, Equatable {
  /// Decyzja, nieodebrany wynik, awaria.
  case attention
  case working
  /// Odebrany wynik, done, nieobsługiwana.
  case idle

  init(rank: Int) {
    self = rank < 2 ? .attention : rank > 2 ? .idle : .working
  }
}

/// Wiersz płaskiej listy sesji. Czysty model — widok tylko rysuje.
public struct SessionRowModel: Sendable, Equatable, Identifiable {
  public let id: String
  /// Nazwa projektu — nigdy nie przycinana jako pierwsza (odróżnia sesje kątem oka).
  public let project: String
  /// Człon sesji (pierwsze słowa promptu); `""` = brak.
  public private(set) var label: String
  /// Sufiks `#n` przy powtórzonej parze „projekt · nazwa"; liczony od najstarszej.
  public let ordinal: Int?
  /// Set inside the module only by a view test that renders the row with another language's state word.
  public internal(set) var status: RowStatus
  /// A state-only row (Codex, Antigravity CLI): only the herdr state, a quiet engine tag and the product name for
  /// VoiceOver (``UICopy/engineLabel(_:)``); `nil` for every other row.
  public let engineLabel: EngineLabel?
  /// The tag of a Google Vertex conversation after the title, on screen and for VoiceOver; `nil` = not one, or not
  /// known.
  let vertexTag: String?
  /// What a decision waits for, shown as the row's second line (`secondLine`): `nil` = no decision or no live data;
  /// `""` = a decision whose detail is not known yet, so the second line says the state word.
  public let waiting: String?
  /// Wyciszony wiersz bezczynny: lżejszy tytuł i przygaszony atrament. Tylko piętro
  /// `.idle` (odebrany wynik, done, nieobsługiwana) i tylko przy świeżych danych.
  public let quiet: Bool
  /// Dane nieświeże (brak kontaktu z herdr): wiersz wygaszony; wygrywa z wyciszeniem.
  public let stale: Bool
  /// Wiersz bez kontaktu ze źródłem: wygaszony, zegar STOI, bez linii etapu i bez
  /// linii „na co czeka" — stan zostaje ostatni znany. Tykanie obiecywałoby, że liczba jest żywa.
  public let frozen: Bool
  /// Wiersz z listy z pamięci podręcznej, przed świeżym stanem.
  public let cached: Bool
  /// Cicha linia etapu: delegacja (subagent, workflow) albo to, co stoi w tle —
  /// nigdy zwykłe narzędzie. `nil` = bez linii, także pod pracującą kartą bez delegacji i tła: pusta
  /// linia byłaby przerwą pod agentem.
  /// Rezerwę wysokości ma tylko linia „na co czeka" (`waiting`).
  public let stage: String?
  /// Segmenty paska workflow pod pracującą kartą, także po turze przy workflow w toku; `nil` = bez paska.
  public let progress: [ProgressSegment]?
  /// Zielona kropka „w tle" przy linii etapu, gdy pod kartą nie ma paska. To ZNAK PRACY:
  /// tylko przy czymś, co pracuje. Linia z pamięci tury kropki nie ma. A line of subagents in standby has the
  /// hourglass (`hourglass`) and the dot only while one of them waits on its own command, which is work.
  public let backgroundDot: Bool
  /// The hourglass before the stage line when only subagents on standby stand in the background; `nil` = none.
  public let hourglass: Hourglass?
  public let section: RowSection
  /// The dot pulses: a fresh unread result nobody has taken yet (`AppState.freshResult`), with live data. A
  /// result marked unread by hand keeps a still dot; so does a frozen row (no live source).
  public let freshResult: Bool
  /// Wiersz pod nagłówkiem projektu w drzewie: bez członu projektu — projekt niesie nagłówek.
  public let showsProject: Bool
  /// The crons the session has armed (`SessionSummary.scheduledTasks`); the row mark filters expired ones at render.
  public let scheduledTasks: [SessionScheduledTask]
  /// An agent's question waits for the owner (`SessionSummary.ownerTurn`): the list row draws an amber bar right
  /// before its clock (`lineTail`). Only with live data: a frozen row's question may have been answered at the desk.
  public let ownerTurn: Bool
  /// The row's place under a project coordinator in the tree (`[ProjectTreeRow].coordinated`); `nil` = an ordinary
  /// row, also in the flat list.
  public internal(set) var coordination: CoordinationRow?
  /// Nazwa sesji bez projektu: człon promptu, a bez niego cztery znaki identyfikatora (jak zakładka).
  private(set) var sessionName: String
  let clockKind: ListClock.Kind
  let clockSince: Date?

  /// - Parameter listStale: cała lista pochodzi z pamięci podręcznej sprzed świeżego stanu
  ///   — każdy wiersz jest wtedy w tej samej sytuacji co sesja bez kontaktu z herdr.
  /// - Parameter turnStage: ostatni etap tury z rdzenia (`AppState.turnStage`).
  /// - Parameter showsProject: `false` = wiersz drzewa projektów, tytuł bez projektu.
  /// - Parameter freshResult: `AppState.freshResult` of the session; `false` where the dot stays still.
  public init(
    _ session: SessionSummary, ordinal: Int?, listStale: Bool = false, turnStage: TurnStage? = nil,
    showsProject: Bool = true, freshResult: Bool = false
  ) {
    id = session.id
    project = session.title
    label = (session.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    self.showsProject = showsProject
    sessionName = UICopy.tabLabel(session)
    self.ordinal = ordinal
    status = RowStatus(session)
    engineLabel = UICopy.engineLabel(session.stateOnlyEngine)
    vertexTag = session.vertexMark == nil ? nil : UICopy.vertexTag
    let clock = session.listClock
    clockKind = clock.kind
    clockSince = ServerTime.parse(clock.since)
    stale = session.stale == true
    cached = listStale
    frozen = stale || listStale
    // Przy danych nieświeżych linia gaśnie: dialog mógł zostać odklikany przy biurku.
    let showsWaiting = session.isWaitingForDecision && !frozen && session.outOfScope != true
    waiting = showsWaiting ? UICopy.waitingLine(session) : nil
    section = RowSection(rank: session.listRank)
    // Wyciszenie liczy PIĘTRO rangi, nie ton kropki: „do wznowienia" ma szarą
    // kropkę, ale stoi wśród awarii i zostaje w pełnym kolorze; kolejność i wyciszenie się nie rozjadą.
    quiet = section == .idle && !frozen
    self.freshResult = freshResult && !frozen
    let stageLine = Self.stageLine(session, frozen: frozen, remembered: turnStage)
    stage = stageLine.text
    progress = stageLine.progress
    backgroundDot = stageLine.dot
    hourglass = stageLine.waiting ? Hourglass(session) : nil
    scheduledTasks = session.scheduledTasks ?? []
    ownerTurn = session.ownerTurn == true && !frozen
  }

  /// The hourglass of subagents on standby, in place of the word "waiting:" before the stage line: the same symbol and
  /// smoked green as a waiting subagent's hourglass in the Background section, and from the stage `long` (the strongest
  /// wait on the list, 30 minutes) the warning colour of that section. The dot keeps its tone: the warning lives here.
  public struct Hourglass: Sendable, Equatable {
    /// `.backgroundWait` (smoked green) or, from `long`, `BackgroundWaitWarning.tone`.
    public let tone: StatusTone
    /// What the reader hears for an orange hourglass after the status word ("waiting a long time on a background
    /// task"). `nil` for the green one, whose meaning the stage sentence says ("waiting: subagent · …"), and when the
    /// status word already says the session is stuck on a command.
    public let spoken: String?

    init(_ session: SessionSummary) {
      let stage = BackgroundTaskRules.strongestOwnCommandWait(session.state, session.backgroundTasks)
      let warns = BackgroundWaitWarning.warning(stage) != nil
      tone = warns ? BackgroundWaitWarning.tone : .backgroundWait
      let stuck = BackgroundTaskRules.stuckWait(session.state, session.backgroundTasks)
      spoken = warns && !stuck ? UICopy.hourglassLongSpoken : nil
    }
  }

  /// Linia etapu. Decyzję opisuje linia „na co czeka", a przy danych nieświeżych linii nie ma:
  /// byłaby zmyślona. Potem, w trakcie tury i po niej, WORKFLOW W TOKU z listy zadań w tle (otwarty
  /// przebieg, `BackgroundTaskRules.openWorkflows`): faza, nazwa i pasek z rozkładu, kropka tylko bez paska
  /// (inaczej linia przeskakiwałaby na „subagent pracuje" przy każdym subagencie głównego agenta i na „2 w tle"
  /// po turze). Pracująca karta bez niego, w tej kolejności:
  /// ŻYWA delegacja (zdanie z licznikami agentów, pasek workflow, kropka bez paska), zadania w tle, ostatni
  /// etap tury z pamięci rdzenia (bez liczników, bez paska i bez kropki — kropka znaczy „pracuje"), inaczej
  /// bez linii. Zwykłe narzędzie, myślenie i czekanie linii NIE dają: wiersz skakałby wysokością przy każdym
  /// kroku agenta, a z pamięcią linia raz pokazana stoi do końca tury. Karta po turze
  /// z zadaniem w tle mówi, co tam stoi.
  ///
  /// Kropka przy linii zadań w tle to znak pracy i daje go reguła rdzenia
  /// (`BackgroundTaskRules.tasksKeepRowWorking`), nie sama obecność listy: with only subagents on standby the line is
  /// "subagent · …" with an hourglass before it (`waiting`), and the dot only while one waits on its own command.
  static func stageLine(
    _ session: SessionSummary, frozen: Bool, remembered: TurnStage? = nil
  ) -> (text: String?, progress: [ProgressSegment]?, dot: Bool, waiting: Bool) {
    if frozen || session.isWaitingForDecision { return (nil, nil, false, false) }
    let working = BackgroundTaskRules.tasksKeepRowWorking(session.state, session.backgroundTasks)
    if let workflow = ActivityText.liveWorkflow(BackgroundTaskRules.openWorkflows(session.backgroundTasks)) {
      let line = ActivityText.workflowStage(workflow)
      // Kropka pilnuje PASKA jak przy żywej delegacji; otwarty przebieg jest pracą, więc `working` stoi.
      return (line.text, line.segments, line.segments == nil && working, false)
    }
    let tasks = session.backgroundTasks ?? []
    // Zdanie o liście; puste = na liście nic nie stoi.
    let background = ActivityText.backgroundLine(tasks)
    if session.state == .running || session.state == .starting {
      if let wire = session.activity, wire.kind == .tool, wire.delegation != nil {
        let activity = ViewActivity(wire)
        let segments = ActivityText.workflowSegments(activity)
        // Kropka pilnuje PASKA: delegacja bez paska dostaje znak życia w tle, z paskiem — nie.
        return (ActivityText.cardText(activity, tasks: tasks), segments, segments == nil, false)
      }
      if !background.text.isEmpty { return (background.text, nil, working, background.waiting) }
      let text = remembered.map(ActivityText.rememberedText) ?? ""
      return (text.isEmpty ? nil : text, nil, false, false)
    }
    return background.text.isEmpty ? (nil, nil, false, false) : (background.text, nil, working, background.waiting)
  }

  /// The same row under a name the server has not confirmed yet (`SessionRenamer.pendingName`).
  public func renamed(_ name: String) -> SessionRowModel {
    var row = self
    row.label = name
    row.sessionName = name
    return row
  }

  /// Tytuł karty: „projekt · nazwa #n".
  public var title: String { project + titleTail }

  /// Tytuł bez projektu: „ · nazwa #n" (`""` przy samym projekcie). Widok rysuje go lżej niż projekt,
  /// żeby projekt dało się wyłowić kątem oka.
  public var titleTail: String {
    var out = label.isEmpty ? "" : " · \(label)"
    if let ordinal { out += " #\(ordinal)" }
    return out
  }

  /// Tytuł wiersza drzewa: sama nazwa sesji z `#n`; bez członu promptu — `#abcd` jak zakładka.
  public var treeTitle: String {
    ordinal.map { "\(sessionName) #\($0)" } ?? sessionName
  }

  /// Chwila, od której liczy zegar karty: żywa karta — teraz; zamrożona — chwila zamrożenia
  /// (`frozenAt` trzyma widok od pierwszego pokazania w tym stanie). Odczyt zostaje uczciwy,
  /// przestaje tylko udawać, że jest mierzony teraz.
  public func clockNow(_ now: Date, frozenAt: Date?) -> Date {
    frozen ? (frozenAt ?? now) : now
  }

  /// The row's clock on screen: the time alone ("4m") for every kind of clock (a decision: since when it waits; work:
  /// the turn; the rest: the quiet). The dot and the line's colour say what it counts. The reader hears "waiting for
  /// 4 minutes" (`spoken`), because it hears the time apart from the state.
  public func clock(now: Date) -> String {
    guard let since = clockSince else { return "" }
    return RelativeTime.short(since: since, now: now)
  }

  /// Wiersz jednym zdaniem dla VoiceOver: tytuł, silnik, stan, czas, na co czeka.
  /// `scheduleNow` is the wall clock for the scheduled-task part: a frozen row's status clock stops, but a cron's
  /// expiry and next run keep their real time. `nil` = `now`. `opening`: the parts the sentence opens with instead of
  /// the project, the name and its ordinal (the session search names the session first, then its project).
  /// `marksOwnerTurn`: the sentence of the session list row, which says the owner-turn marker before the status word;
  /// the search and the Inbox leave it out, as they leave out the marker on screen. The Google Vertex tag, which only
  /// the list draws, goes with it.
  public func spoken(
    now: Date, scheduleNow: Date? = nil, opening: [String]? = nil, marksOwnerTurn: Bool = false
  ) -> String {
    var parts: [String]
    if let opening {
      parts = opening
    } else {
      parts = label.isEmpty ? [project] : [project, label]
      if let ordinal { parts.append(UICopy.ordinalSpoken(ordinal)) }
    }
    if let engineLabel { parts.append(engineLabel.name) }
    if marksOwnerTurn, let vertexTag { parts.append(vertexTag) }
    if marksOwnerTurn && ownerTurn { parts.append(UICopy.ownerTurn) }
    parts.append(status.text)
    // A thread row is its name and state word on screen, and so for the reader.
    if isThread { return UICopy.list(parts + frozenSpoken, .comma) }
    // The orange hourglass of a long wait is colour only; the reader gets it in words after the status word.
    if let words = hourglass?.spoken { parts.append(words) }
    if let clock = clockSpoken(now: now) { parts.append(clock) }
    if let waiting, !waiting.isEmpty { parts.append(waiting) }
    // The hourglass stands for the word "waiting:", which the reader hears before the line.
    if let stage, !stage.isEmpty { parts.append(hourglass == nil ? stage : UICopy.waitingLead(stage)) }
    if let coordinator, coordinator.threads > 0 {
      parts.append(UICopy.coordinationThreadCount(coordinator.threads))
      if let dots = coordinator.dotsSpoken { parts.append(dots) }
    }
    parts += frozenSpoken
    if let scheduled = scheduledText(now: scheduleNow ?? now, separator: .comma) { parts.append(scheduled) }
    return UICopy.list(parts, .comma)
  }

  /// The row's clock for the reader, in full words: a decision's wait (`list.cardWaitClock`) or "for 4 minutes" for
  /// any other clock; `nil` without one. A frozen row passes the moment it froze (`clockNow(_:frozenAt:)`).
  func clockSpoken(now: Date) -> String? {
    guard let since = clockSince else { return nil }
    let value = RelativeTime.spokenSince(since: since, now: now)
    return clockKind == .waiting ? UICopy.cardWaitClock(value) : UICopy.sinceSpoken(value)
  }

  /// What the reader hears of a row without contact with its source.
  var frozenSpoken: [String] {
    stale ? [UICopy.staleSpoken] : cached ? [UICopy.cachedRowSpoken] : []
  }
}

extension ActivityText {
  /// Linia z pamięci tury: ostatnia delegacja albo zadania w tle tej tury, BEZ liczników agentów,
  /// fazy i paska — liczby z pamięci kłamałyby, gdy przebieg już się skończył. Ta sama forma co na żywo:
  /// „subagent: opis", „workflow: nazwa", „w tle: komenda · pnpm test"; kilka zadań — same rodzaje.
  static func rememberedText(_ stage: TurnStage) -> String {
    switch stage {
    case let .delegation(wire, tasks):
      let activity = ViewActivity(wire)
      let lead = copy(activity).lead
      guard delegationForm(activity) == .subagent else { return lead }
      // Pojedynczy subagent: „subagent pracuje" kłamałoby po jego końcu — zostaje rodzaj i opis.
      // Opis z zadania bierze ta sama reguła co na żywo: agent, który wtedy pracował, nie stojący.
      let description = wire.summary.flatMap { $0.isEmpty ? nil : $0 }
        ?? tasks.lazy.filter(BackgroundTaskRules.workingAgent).map(taskText).first { !$0.isEmpty }
        ?? ""
      return description.isEmpty ? UICopy.activitySubagentShort : UICopy.subagentLead(description)
    case let .background(tasks):
      guard let first = tasks.first else { return "" }
      if tasks.count == 1 {
        let lead = UICopy.backgroundLead(UICopy.backgroundKind(first.kind))
        return UICopy.list([lead, taskText(first)].filter { !$0.isEmpty }, .dot)
      }
      // Rodzaje bez powtórzeń, w kolejności zadań — po rodzaju, nie po jego słowie.
      var kinds: [BackgroundTaskKind] = []
      for task in tasks where !kinds.contains(task.kind) { kinds.append(task.kind) }
      return UICopy.backgroundLead(UICopy.list(kinds.map(UICopy.backgroundKind), .comma))
    }
  }
}

/// The list row's selection plate and full ink. Beside the detail (iPad, wide window) it marks the session open
/// beside the list, also from the drawer over it. Alone (no screen open) it marks where the human just was: the last
/// opened session the app still knows (`RarogNavigation.lastVisitedSession`). While a session opens, the selected one
/// wins over the history: the visit reaches the history one view update after the tap, and the plate must not jump to
/// the previous row for that pass. A cleared route leaves the history holding the same session, so the plate stays
/// put.
public enum ListRowHighlight {
  public static func isHighlighted(rowId: String, selectedId: String?, lastVisitedId: String?, besideDetail: Bool) -> Bool {
    if besideDetail { return rowId == selectedId }
    return rowId == (selectedId ?? lastVisitedId)
  }

  /// Własny pierścień fokusu klawiatury: systemowe halo komórki rysowałoby się na
  /// niebiesko wokół klikniętego agenta i zostawało tam. Fokus na zaznaczonym wierszu wskazuje
  /// tło `surface2`; pierścień dostaje tylko wiersz z fokusem BEZ zaznaczenia — zaznaczenie nie idzie za
  /// fokusem, więc strzałki ruszają sam pierścień, a wybór z zakładek albo
  /// skrótem przesuwa zaznaczenie, nie fokus.
  public static func showsFocusRing(focused: Bool, highlighted: Bool) -> Bool {
    focused && !highlighted
  }
}

extension DiagnosticsTrace {
  /// Ślad zmiany zaznaczenia z listy: „lista: zaznaczenie …-w1-p1 → …-w1-p2, 40 ms po zmianie
  /// ekranu". Odbicie po Cmd+L to zmiana z listy tuż po zmianie ekranu, z powrotem na sesję sprzed skrótu.
  /// Same końcówki identyfikatorów sesji — bez tytułów i treści.
  public static func listSelection(from: String?, to: String?, sinceScreenChange: TimeInterval?) -> String {
    let when = sinceScreenChange.map { "\(max(0, Int(($0 * 1000).rounded()))) ms po zmianie ekranu" } ?? "pierwszy ekran"
    return "lista: zaznaczenie \(shortSessionId(from)) → \(shortSessionId(to)), \(when)"
  }

  /// Ostatnie 6 znaków identyfikatora sesji (`nic` = brak zaznaczenia).
  static func shortSessionId(_ id: String?) -> String {
    guard let id else { return "nic" }
    return id.count <= 6 ? id : "…\(id.suffix(6))"
  }
}

extension AppState {
  /// Wiersze agentów w kolejności rdzenia, płasko, z prefiksem projektu: odczyt wyniku nie przesuwa wiersza
  /// (`listOrder`), linia etapu z pamięci tury. Lista w apce to drzewo projektów (`projectTreeRows`);
  /// ten widok płaski służy testom modelu wiersza.
  public var sessionRows: [SessionRowModel] {
    let ordinals = duplicateOrdinals
    return listOrder.map {
      SessionRowModel(
        $0, ordinal: ordinals[$0.id], listStale: listStale, turnStage: turnStage[$0.id], freshResult: freshResult($0))
    }
  }
}
