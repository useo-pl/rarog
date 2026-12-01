import Foundation
import RarogContract
@testable import RarogCore
import Testing

// Reguły „co jest pracą w tle" (`BackgroundTaskRules.swift`) w jednej tabeli: każdy kształt listy zadań
// i odpowiedź każdej z trzech reguł pracy. Selektory, które o nie pytają, mają swoje testy (`SelectorTests`:
// ranga i ton, `LiveActivityInputTests`: liczniki i „zajęty"); tu widać RÓŻNICE między regułami, bo
// zmiana definicji pracy zaczyna się od tej tabeli. A subagent in standby (`waitingSince`) on a known own command
// (`ownCommandWait` from the server) is work for the list row and the tile counter, in a session after a turn; one
// without it and a monitor are work for neither. Lustro po stronie serwera: `server/test/herdr-background-work.test.ts`.
//
// Pod tabelą stoją reguły, o które pytają modele `RarogUI`: `hasTasks` i `onlyWaitingAgents` nad listą
// oraz `waitingAgent` i `workingAgent` nad jednym zadaniem. Co modele z odpowiedzi składają (kropka,
// zdanie linii etapu, wiersz zadania), sprawdzają testy `RarogUILogicTests`.

@Suite("zadania w tle: trzy reguły pracy nad jedną listą (BackgroundTaskRules.swift)")
struct BackgroundTaskRulesTests {
  /// Kształt listy i odpowiedzi reguł: wiersz listy, licznik „pracuje" kafla, zegar ciszy kafla.
  struct Case: Sendable, CustomTestStringConvertible {
    let name: String
    /// Zadania w JSON-ie z drutu; `nil` = sesja bez pola `backgroundTasks`.
    let tasks: [String]?
    let keepsRowWorking: Bool
    let backgroundWork: Bool
    let openWorkflow: Bool
    var testDescription: String { name }
  }

  static func plain(_ kind: String) -> String { workflowTask("t-\(kind)", run: false, kind: kind) }
  static let closed = workflowTask("w-closed", agents: [true, true])
  /// A subagent in standby without a stage from the server: kind `agent` with `waitingSince`. The app never reads
  /// `ownTasks` to decide, so a listed command without `ownCommandWait` leaves it not working.
  static let waiting = agentTask("a-wait", waitingSince: "2026-10-10T06:00:00.000Z", ownTask: "sleep 300")
  static let waitingToo = agentTask("a-wait-2", waitingSince: "2026-10-10T06:05:00.000Z")
  /// A subagent in standby on a known own command: the server sent its stage.
  static let waitingOnOwn = agentTask(
    "a-own", waitingSince: "2026-10-10T06:00:00.000Z", ownTask: "sleep 300", wait: "short")
  static let waitingStuck = agentTask(
    "a-stuck", waitingSince: "2026-10-10T05:00:00.000Z", ownTask: "until false; do sleep 30; done", wait: "stuck")

  static let cases: [Case] = [
    Case(name: "brak pola", tasks: nil, keepsRowWorking: false, backgroundWork: false, openWorkflow: false),
    Case(name: "komenda", tasks: [plain("command")], keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(name: "subagent", tasks: [plain("agent")], keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    // Monitor patrzy, nie pracuje. Na liście stoi (`hasTasks`), ale znaku pracy nie daje.
    Case(name: "monitor", tasks: [plain("monitor")], keepsRowWorking: false, backgroundWork: false, openWorkflow: false),
    Case(
      name: "monitor i komenda", tasks: [plain("monitor"), plain("command")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "monitor i otwarty workflow", tasks: [plain("monitor"), workflowTask("w", agents: [false])],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    // Rodzaj spoza tej wersji apki (wartownik `unsupported`) liczy się jak każde zadanie spoza workflow.
    Case(
      name: "rodzaj nieznany", tasks: [plain("cron")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "workflow bez rozkładu", tasks: [workflowTask("w", run: false)],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    Case(
      name: "workflow bez agentów", tasks: [workflowTask("w", agents: [])],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    Case(
      name: "workflow z agentem w locie", tasks: [workflowTask("w", agents: [true, false])],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    // Tu reguły się rozchodzą: wiersz listy dalej „pracuje w tle", kafel już nie.
    Case(
      name: "workflow, wszyscy agenci skończyli", tasks: [closed],
      keepsRowWorking: true, backgroundWork: false, openWorkflow: false),
    Case(
      name: "zamknięty workflow i komenda", tasks: [closed, plain("command")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "zamknięty i otwarty workflow", tasks: [closed, workflowTask("w", agents: [false])],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    // A subagent in standby on its own command is work for the row and the tile, at any stage; the stuck wait's own
    // tone and counter win over it in the selectors (`stuckWait`).
    Case(
      name: "subagent w postoju na własnej komendzie", tasks: [waitingOnOwn],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "subagent w postoju na własnej komendzie, `stuck`", tasks: [waitingStuck],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "subagent w postoju na własnej komendzie i monitor", tasks: [waitingOnOwn, plain("monitor")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "dwóch subagentów w postoju, jeden na własnej komendzie", tasks: [waiting, waitingOnOwn],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    // A subagent in standby without a stage is work neither for the list row nor for the tile.
    Case(
      name: "sam subagent w postoju", tasks: [waiting],
      keepsRowWorking: false, backgroundWork: false, openWorkflow: false),
    Case(
      name: "dwóch subagentów w postoju", tasks: [waiting, waitingToo],
      keepsRowWorking: false, backgroundWork: false, openWorkflow: false),
    Case(
      name: "subagent w postoju i subagent pracujący", tasks: [waiting, plain("agent")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "subagent w postoju i komenda", tasks: [waiting, plain("command")],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: false),
    Case(
      name: "subagent w postoju i monitor", tasks: [waiting, plain("monitor")],
      keepsRowWorking: false, backgroundWork: false, openWorkflow: false),
    Case(
      name: "subagent w postoju i otwarty workflow", tasks: [waiting, workflowTask("w", agents: [false])],
      keepsRowWorking: true, backgroundWork: true, openWorkflow: true),
    // Wiersz i kafel dalej rozchodzą się na zamkniętym przebiegu, także obok czekającego.
    Case(
      name: "subagent w postoju i zamknięty workflow", tasks: [waiting, closed],
      keepsRowWorking: true, backgroundWork: false, openWorkflow: false),
  ]

  /// Lista zadań tak, jak dochodzi z drutu: przez dekoder kontraktu, w podsumowaniu sesji.
  static func decode(_ tasks: [String]?) throws -> [BackgroundTask]? {
    let extra = tasks.map { #","backgroundTasks":[\#($0.joined(separator: ","))]"# } ?? ""
    return try #require(LiveActivityInputTests.sessions([Frames.summary("s", state: "done", extra: extra)]).first)
      .backgroundTasks
  }

  @Test("każdy kształt listy: wiersz listy, licznik „pracuje” kafla, zegar ciszy kafla", arguments: cases)
  func table(_ sample: Case) throws {
    let tasks = try Self.decode(sample.tasks)
    #expect((tasks == nil) == (sample.tasks == nil), "brak pola zostaje brakiem pola")
    #expect(BackgroundTaskRules.tasksKeepRowWorking(.waitingInput, tasks) == sample.keepsRowWorking, "wiersz listy")
    #expect(BackgroundTaskRules.hasBackgroundWork(.waitingInput, tasks) == sample.backgroundWork, "licznik „pracuje” kafla")
    #expect(BackgroundTaskRules.hasOpenWorkflow(tasks) == sample.openWorkflow, "zegar ciszy kafla")
    // Linia workflow wiersza listy: ta sama otwartość, przebiegi wypisane w kolejności listy.
    #expect(!BackgroundTaskRules.openWorkflows(tasks).isEmpty == sample.openWorkflow, "linia workflow wiersza")
  }

  @Test("otwarte przebiegi wypisane w kolejności listy, bez zamkniętych i bez innych rodzajów")
  func openWorkflowsList() throws {
    let tasks = try Self.decode([
      Self.closed, Self.plain("command"), workflowTask("w-flying", agents: [true, false]),
      workflowTask("w-start", run: false), Self.waiting,
    ])
    #expect(BackgroundTaskRules.openWorkflows(tasks).map(\.id) == ["w-flying", "w-start"])
    #expect(BackgroundTaskRules.openWorkflows(nil).isEmpty && BackgroundTaskRules.openWorkflows([]).isEmpty)
  }

  /// Jedyne kształty z tabeli, przy których lista to sami czekający. Wypisane, nie wyliczone z innej
  /// reguły: inaczej test powtarzałby definicję zamiast ją sprawdzać.
  static let onlyWaiting: Set<String> = [
    "sam subagent w postoju", "dwóch subagentów w postoju", "subagent w postoju na własnej komendzie",
    "subagent w postoju na własnej komendzie, `stuck`", "dwóch subagentów w postoju, jeden na własnej komendzie",
  ]
  /// The shapes of only waiting subagents where one waits on its own command: the row keeps working. Listed too.
  static let waitingOnOwnOnly: Set<String> = [
    "subagent w postoju na własnej komendzie", "subagent w postoju na własnej komendzie, `stuck`",
    "dwóch subagentów w postoju, jeden na własnej komendzie",
  ]
  /// Kształty z tabeli, przy których lista jest niepusta, a nic na niej nie pracuje, choć nie są to sami
  /// czekający subagenci: stoi na niej monitor. Też wypisane, nie wyliczone.
  static let watchingOnly: Set<String> = ["monitor", "subagent w postoju i monitor"]

  @Test("pigułka liczy każde zadanie (`hasTasks`); bez znaku pracy stoją sami czekający bez komendy i monitor", arguments: cases)
  func listed(_ sample: Case) throws {
    let tasks = try Self.decode(sample.tasks)
    let any = !(sample.tasks ?? []).isEmpty
    #expect(BackgroundTaskRules.hasTasks(tasks) == any, "pigułka i sekcja „w tle”")
    #expect(BackgroundTaskRules.onlyWaitingAgents(tasks) == Self.onlyWaiting.contains(sample.name), "zdanie linii etapu")
    // A non-empty list without the work sign is only subagents in standby without an own command, or a list with a
    // monitor next to which nothing works.
    let idle = Self.onlyWaiting.subtracting(Self.waitingOnOwnOnly).union(Self.watchingOnly)
    #expect(
      idle.contains(sample.name)
        == (BackgroundTaskRules.hasTasks(tasks) && !BackgroundTaskRules.tasksKeepRowWorking(.waitingInput, tasks)))
  }

  /// A phantom agent: a session that ended (`done`) or waits for a resume (`resumable`) keeps its waiting subagent on
  /// the list, but nobody will come back; its wait is work for neither rule. Other tasks keep counting.
  @Test("a wait on an own command: work after a turn and in a turn, no work for a phantom agent")
  func phantomWait() throws {
    let wait = try Self.decode([Self.waitingOnOwn])
    let withCommand = try Self.decode([Self.waitingOnOwn, Self.plain("command")])
    for state: SessionState in [.waitingInput, .running, .starting, .waitingPermission, .error] {
      #expect(BackgroundTaskRules.tasksKeepRowWorking(state, wait), "\(state)")
      #expect(BackgroundTaskRules.hasBackgroundWork(state, wait), "\(state)")
    }
    for state: SessionState in [.done, .resumable] {
      #expect(!BackgroundTaskRules.tasksKeepRowWorking(state, wait), "\(state): phantom agent")
      #expect(!BackgroundTaskRules.hasBackgroundWork(state, wait), "\(state): phantom agent")
      #expect(BackgroundTaskRules.tasksKeepRowWorking(state, withCommand), "\(state): the command still works")
      #expect(BackgroundTaskRules.hasBackgroundWork(state, withCommand), "\(state): the command still works")
    }
  }

  @Test("jedno zadanie: czeka tylko subagent z `waitingSince`, pracuje tylko subagent bez niego")
  func singleTask() throws {
    let odd = #"{"id":"c","kind":"command","waitingSince":"2026-10-10T06:00:00.000Z"}"#
    let list = try #require(
      try Self.decode([Self.waiting, Self.plain("agent"), Self.plain("command"), odd, Self.plain("cron")]))
    #expect(list.map(BackgroundTaskRules.waitingAgent) == [true, false, false, false, false])
    #expect(list.map(BackgroundTaskRules.workingAgent) == [false, true, false, false, false])
  }

  @Test("`waitingSince` przy zadaniu innego rodzaju niczego nie zmienia: czeka tylko subagent")
  func waitingSinceOnlyForAgents() throws {
    // Kontrakt nadaje pole wyłącznie agentom. Przy komendzie nic nie znaczy, więc komenda zostaje pracą:
    // pomyłka w tę stronę zostawia ton pracy, a w drugą zgasiłaby wiersz przy pracującej komendzie.
    let odd = #"{"id":"c","kind":"command","waitingSince":"2026-10-10T06:00:00.000Z"}"#
    let tasks = try Self.decode([odd])
    #expect(tasks?.first?.waitingSince != nil, "pole przeszło przez dekoder")
    #expect(BackgroundTaskRules.tasksKeepRowWorking(.waitingInput, tasks))
    #expect(BackgroundTaskRules.hasBackgroundWork(.waitingInput, tasks))
  }

  @Test("pusta lista znaczy to samo co brak pola")
  func emptyList() {
    #expect(!BackgroundTaskRules.tasksKeepRowWorking(.waitingInput, []))
    #expect(!BackgroundTaskRules.hasBackgroundWork(.waitingInput, []))
    #expect(!BackgroundTaskRules.hasOpenWorkflow([]))
    #expect(!BackgroundTaskRules.hasTasks([]))
    // Pusta lista to nie „sami czekający": nie ma kto czekać.
    #expect(!BackgroundTaskRules.onlyWaitingAgents([]) && !BackgroundTaskRules.onlyWaitingAgents(nil))
  }

  @Test("Live Activity counter of a stuck wait: only after a turn, only at `stuck`, read from the field")
  func stuckWait() throws {
    func agent(_ wait: String?) -> String {
      agentTask("a", waitingSince: "2026-11-20T10:00:00.000Z", ownTask: "until false; do sleep 30; done", wait: wait)
    }
    let stuck = try Self.decode([agent("stuck")])
    #expect(BackgroundTaskRules.stuckWait(.waitingInput, stuck))
    let mixed = try Self.decode([Self.plain("command"), Self.plain("monitor"), agent("stuck")])
    #expect(BackgroundTaskRules.stuckWait(.waitingInput, mixed))
    for other in [agent("long"), agent("short"), agent(nil)] {
      #expect(!BackgroundTaskRules.stuckWait(.waitingInput, try Self.decode([other])), "\(other)")
    }
    #expect(!BackgroundTaskRules.stuckWait(.waitingInput, nil))
    let states: [SessionState] = [
      .running, .starting, .waitingPermission, .waitingQuestion, .error, .limitReached, .interrupted, .done,
      .resumable, .unsupported,
    ]
    for state in states {
      #expect(!BackgroundTaskRules.stuckWait(state, stuck), "\(state)")
    }
  }

  // Catches a phantom agent (`done`, `resumable`) giving a wait stage, the strongest stage picked by the raw string
  // order, and a key that changes while the stage grows or stays the same after a new standby.
  @Test("one wait: its stage as the session rules see it, the strongest stage of a list, and its key")
  func ownCommandWaitStage() throws {
    func agent(_ id: String, since: String = "2026-11-20T10:00:00.000Z", _ wait: String?) -> String {
      agentTask(id, waitingSince: since, ownTask: "until false; do sleep 30; done", wait: wait)
    }
    let stuck = try #require(Self.decode([agent("a", "stuck")])?.first)
    let live: [SessionState] = [
      .waitingInput, .running, .starting, .waitingPermission, .waitingQuestion, .error, .limitReached, .interrupted,
    ]
    for state in live {
      #expect(BackgroundTaskRules.ownCommandWait(of: stuck, in: state) == .stuck, "\(state)")
    }
    for state in [SessionState.done, .resumable] {
      #expect(BackgroundTaskRules.ownCommandWait(of: stuck, in: state) == nil, "\(state): phantom agent")
      #expect(BackgroundTaskRules.strongestOwnCommandWait(state, [stuck]) == nil, "\(state): phantom agent")
    }
    let lists: [(tasks: [String], strongest: OwnCommandWait?)] = [
      ([agent("a", "short"), agent("b", "stuck"), agent("c", "long")], .stuck),
      ([agent("a", "long"), agent("b", "short")], .long),
      ([agent("a", "short"), Self.plain("command")], .short),
      ([agent("a", nil), Self.plain("monitor")], nil),
    ]
    for list in lists {
      #expect(BackgroundTaskRules.strongestOwnCommandWait(.waitingInput, try Self.decode(list.tasks)) == list.strongest)
    }
    #expect(BackgroundTaskRules.strongestOwnCommandWait(.waitingInput, nil) == nil)
    // The key: the same wait keeps it while the stage grows; a new standby of the same agent gets a new one.
    func key(_ task: String) throws -> String? { BackgroundTaskRules.waitKey(try #require(Self.decode([task])?.first)) }
    let short = try key(agent("a", "short"))
    let grown = try key(agent("a", "stuck"))
    #expect(short != nil && short == grown, "the same wait keeps its key")
    #expect(try key(agent("a", since: "2026-11-20T11:00:00.000Z", "short")) != short, "new standby, new key")
    #expect(try key(agent("b", "short")) != short, "another agent, another key")
    #expect(try key(agent("a", nil)) == nil, "no stage, no wait")
    #expect(try key(agentTask("a", wait: "short")) == nil, "not in standby, no wait")
  }

  @Test("reguły są uporządkowane: otwarty workflow ⇒ praca kafla ⇒ wiersz listy przy pracy; odwrotnie nie")
  func ordering() throws {
    var differs = (rowOnly: false, workOnly: false)
    for sample in Self.cases {
      let tasks = try Self.decode(sample.tasks)
      let row = BackgroundTaskRules.tasksKeepRowWorking(.waitingInput, tasks)
      let work = BackgroundTaskRules.hasBackgroundWork(.waitingInput, tasks)
      let open = BackgroundTaskRules.hasOpenWorkflow(tasks)
      #expect(!open || work, "\(sample.name): otwarty workflow bez pracy kafla")
      #expect(!work || row, "\(sample.name): praca kafla bez wiersza przy pracy")
      if row && !work { differs.rowOnly = true }
      if work && !open { differs.workOnly = true }
    }
    #expect(differs.rowOnly && differs.workOnly, "tabela ma pokazywać obie różnice między regułami")
  }
}
