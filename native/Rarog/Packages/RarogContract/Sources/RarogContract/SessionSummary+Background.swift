// Background work blocks of a session summary: live background tasks with a subagent's own commands, the artifacts
// and the pull requests of the current conversation. A mirror of `backgroundTaskSchema`, `sessionArtifactSchema` and
// `sessionPullRequestSchema` in `shared/src/protocol/background.ts`, decoded like the other blocks of the summary
// (`SessionSummary.swift`). Owner: background tasks panel (native app).

/// Żywe zadanie w tle widziane w transkrypcie.
public struct BackgroundTask: Sendable, Equatable, Codable {
  public var id: String
  public var kind: BackgroundTaskKind
  public var description: String?
  public var command: String?
  public var agentType: String?
  public var model: String?
  public var summary: String?
  public var startedAt: String?
  public var runId: String?
  public var run: WorkflowRun?
  /// Od kiedy subagent stoi i czeka na własne zadanie w tle (ISO). Obecne = skończył turę, ale jego własna
  /// komenda jeszcze leci: nie pracuje i nie skończył. Brak = pracuje. Tylko rodzaj `agent`.
  public var waitingSince: String?
  /// Otwarte własne komendy subagenta w tle (puścił je on, nie główny agent). Tylko rodzaj `agent`.
  public var ownTasks: [AgentOwnTask]?
  /// How long the subagent has waited on its own command, by the server clock. Present only with `waitingSince` and
  /// a non-empty `ownTasks`; the app reads the stage from here and never derives it.
  public var ownCommandWait: OwnCommandWait?

  enum CodingKeys: String, CodingKey {
    case id, kind, description, command, agentType, model, summary, startedAt, runId, run
    case waitingSince, ownTasks, ownCommandWait
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    id = try c.nonEmpty(.id)
    kind = try c.lenient(.kind, degrade: .backgroundTasksKind)
    description = try c.optional(.description)
    command = try c.optional(.command)
    agentType = try c.optional(.agentType)
    model = try c.optional(.model)
    summary = try c.optional(.summary)
    startedAt = try c.optional(.startedAt)
    runId = try c.optional(.runId)
    run = try c.optional(.run)
    waitingSince = try c.optional(.waitingSince)
    ownTasks = try c.optional(.ownTasks)
    ownCommandWait = try c.lenientOptional(.ownCommandWait, degrade: .backgroundTasksOwnCommandWait)
  }
}

/// Jedna otwarta komenda, którą subagent sam puścił w tle (`BackgroundTask.ownTasks`): na nią czeka agent
/// z `waitingSince`. Brak `command` albo `startedAt` = serwer ich nie zna; apka niczego nie dopowiada.
public struct AgentOwnTask: Sendable, Equatable, Codable {
  public var id: String
  public var command: String?
  public var startedAt: String?

  enum CodingKeys: String, CodingKey { case id, command, startedAt }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    id = try c.nonEmpty(.id)
    command = try c.optional(.command)
    startedAt = try c.optional(.startedAt)
  }
}

/// Artefakt (strona na claude.ai) opublikowany w bieżącej rozmowie sesji. Adres to na drucie zawsze
/// `https://claude.ai/artifact/<id>`, ale apka i tak sprawdza go przed otwarciem (gramatyka w RarogUI);
/// dekoder sprawdza tylko typy, żeby jeden zły adres nie zabrał całej listy sesji.
public struct SessionArtifact: Sendable, Equatable, Codable {
  public var url: String
  /// Tytuł z ostatniej publikacji (czysty, przycięty na serwerze).
  public var title: String
  /// Chwila ostatniej publikacji (ISO).
  public var publishedAt: String
  /// Artefakt usunięty na claude.ai. Na drucie literał `true` albo brak pola — `false` odrzuca ramkę.
  public var gone: Bool

  enum CodingKeys: String, CodingKey { case url, title, publishedAt, gone }

  public init(url: String, title: String, publishedAt: String, gone: Bool = false) {
    self.url = url
    self.title = title
    self.publishedAt = publishedAt
    self.gone = gone
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    url = try c.required(.url)
    title = try c.required(.title)
    publishedAt = try c.required(.publishedAt)
    let flag: Bool? = try c.optional(.gone)
    if flag == false {
      throw contractViolation(c.codingPath + [CodingKeys.gone], "gone jest literałem true")
    }
    gone = flag == true
  }

  /// Lustro drutu: `gone` tylko jako `true`, żywy artefakt bez pola.
  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(url, forKey: .url)
    try c.encode(title, forKey: .title)
    try c.encode(publishedAt, forKey: .publishedAt)
    if gone { try c.encode(true, forKey: .gone) }
  }
}

/// Pull request bieżącej rozmowy sesji: Claude Code powiązał go wpisem `pr-link`, autorem jest login `gh`,
/// a powstał po pierwszym wpisie rozmowy. Adres to na drucie zawsze `https://github.com/<owner>/<repo>/pull/<numer>`;
/// apka sprawdza go przed otwarciem sama, a dekoder sprawdza tylko typy, żeby jeden zły adres nie zabrał całej
/// listy sesji.
public struct SessionPullRequest: Sendable, Equatable, Codable {
  public var url: String
  /// `<owner>/<repo>` z adresu.
  public var repo: String
  public var number: Int
  /// Chwila pierwszego wpisu `pr-link` tego PR-a (ISO).
  public var createdAt: String
  /// Tytuł z GitHuba (czysty, przycięty na serwerze); brak = GitHub go (jeszcze) nie podał.
  public var title: String?
  /// PR state on GitHub; `nil` = unknown (not read, switched off, or a state this app does not know).
  public var state: PullRequestState?
  /// PR review on GitHub; `nil` = none, not known, or a review this app does not know. Sent for every state.
  public var review: PullRequestReview?

  enum CodingKeys: String, CodingKey { case url, repo, number, createdAt, title, state, review }

  public init(
    url: String, repo: String, number: Int, createdAt: String, title: String? = nil, state: PullRequestState? = nil,
    review: PullRequestReview? = nil
  ) {
    self.url = url
    self.repo = repo
    self.number = number
    self.createdAt = createdAt
    self.title = title
    self.state = state
    self.review = review
  }

  public init(from decoder: any Decoder) throws {
    let c = try ContractContainer(decoder, keyedBy: CodingKeys.self)
    url = try c.required(.url)
    repo = try c.required(.repo)
    number = try c.required(.number)
    createdAt = try c.required(.createdAt)
    title = try c.optional(.title)
    state = try c.lenientOptional(.state, degrade: .pullRequestsState)
    review = try c.lenientOptional(.review, degrade: .pullRequestsReview)
  }
}
