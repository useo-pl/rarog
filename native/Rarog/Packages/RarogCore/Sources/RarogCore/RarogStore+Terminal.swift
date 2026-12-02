import Foundation
import RarogContract
import RarogTransport

// Terminale w magazynie. Właściciel: terminal.
// - Sesje terminala na ekranie: tło je usypia, powrót na wierzch budzi (nowe gniazdo `fresh=1`),
//   wylogowanie kończy, niezgodność trwała (`tooOld`, `protocolMismatch`) blokuje.
// - Lista terminali (`GET /api/term`): co ≤ 5 s, dopóki ekran projektu jest na wierzchu (`watchTerminals`),
//   i od razu po zamknięciu terminala.
// - Zamknięcie (`DELETE`) i historia — historia wraca do wołającego i NIGDZIE nie zostaje.
// - Rename (`PATCH`): the stored name goes into the list entry at once; of overlapping renames of one terminal only
//   the latest one applies its answer.
// Rdzeń woła `syncTerminals()` przy zmianie fazy sceny i wznowieniu, `stopTerminals()` przy wylogowaniu,
// `blockTerminalsIfIncompatible()` po zmianie zgodności, `stopTerminalSessions(in:)` when a project leaves the open
// list (`RarogStore+Projects`).

/// Rytm listy terminali — wstrzykiwany (testy).
public struct TerminalListTiming: Sendable, Equatable {
  /// Odświeżanie listy na ekranie projektu (≤ 5 s; PWA polluje co 5 s).
  public var refresh: Duration

  public init(refresh: Duration = .seconds(5)) {
    self.refresh = refresh
  }

  public static let production = TerminalListTiming()
}

/// Słaba referencja: sesję trzyma widok; magazyn ją tylko usypia, budzi i kończy.
struct WeakTerminalSession {
  weak var session: TerminalSession?
}

/// Księgowość terminali magazynu (pole `terminalArea`).
struct TerminalArea {
  var listTiming = TerminalListTiming.production
  var sessionTiming = TerminalTiming.production
  /// Sen pętli listy i budzika ponawiania sesji (testy: zegar wirtualny).
  var sleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
  var sessions: [WeakTerminalSession] = []
  /// Ekran projektu na wierzchu chce świeżej listy.
  var watching = false
  var loop: Task<Void, Never>?
  /// Odczyt listy w drodze — najwyżej jeden; wylogowanie go anuluje, a wynik sprzed niego odcina numer
  /// zalogowania.
  var read: Task<Bool, Never>?
  /// Numer odczytów listy: zamknięcie terminala go podbija, więc lista wysłana PRZED zamknięciem (jeszcze
  /// z tym wpisem) nie przywraca go po nim — a wybrany z niej wpis odtworzyłby powłokę `POST`-em.
  var listEpoch = 0
  /// Renames: a counter that never goes back and the number of the latest rename per terminal id. Only the latest
  /// rename's answer reaches the list entry, so an earlier one answering late does not overwrite it.
  var renameCount = 0
  var latestRename: [String: Int] = [:]
  /// The global connection has not brought the open-projects list since it (re)started or the app went to the
  /// background: an automatic `POST` of a session waits for it (``TerminalSession/holdsRecreation``). Only with a
  /// server that keeps open projects (`RarogStore+Projects`).
  var openProjectsUnconfirmed = false
  /// The sessions a project's `closing` stopped, by project key, until the project leaves the list or comes back
  /// without the mark (a partial close); `resumeAfterList` holds the keys that came back and wait for a fresh terminal
  /// list (`RarogStore+Projects`).
  var stoppedByClosing: [String: [WeakTerminalSession]] = [:]
  var resumeAfterList: Set<String> = []
  /// Terminal closes in flight, by terminal id, with a number a logout cannot reuse: while an id stands here a
  /// session of that terminal holds its start (``TerminalSession/holdsStart``) and a second close shares the first.
  var closing: [String: (number: Int, task: Task<TerminalCloseOutcome, Never>)] = [:]
  var closeCount = 0
}

/// Wynik zamknięcia terminala.
public enum TerminalCloseOutcome: Sendable, Equatable {
  case closed
  /// Serwer już go nie znał (404) — z listy znika tak samo.
  case gone
  /// Zdanie serwera albo bramki; `nil` = sieć.
  case failed(String?)
  /// The answer came for a login that has ended (a logout in between): it says nothing about the current one, so
  /// nothing acts on it.
  case loggedOut
}

/// Outcome of renaming a terminal.
public enum TerminalRenameOutcome: Sendable, Equatable {
  /// The name the server stored (trimmed); `nil` = cleared.
  case renamed(String?)
  /// The server no longer knows the terminal (404).
  case gone
  /// The server's or the gate's sentence; `nil` = network.
  case failed(String?)
}

/// Wynik odczytu historii terminala. Treść nie trafia do stanu magazynu — tylko do wołającego.
public enum TerminalHistoryOutcome: Sendable, Equatable {
  case loaded(TerminalHistory)
  /// Nie ma takiego terminala (404).
  case gone
  case failed(String?)
}

extension RarogStore {
  /// Transport terminala; produkcyjny `RarogClient` go ma, atrapy testowe — gdy implementują protokół.
  var terminalTransport: (any TerminalTransporting)? { areaTransport as? any TerminalTransporting }

  /// Rytm sesji i listy oraz ich sen — testy podmieniają je przed `start()`.
  var terminalTiming: (session: TerminalTiming, list: TerminalListTiming) {
    get { (terminalArea.sessionTiming, terminalArea.listTiming) }
    set {
      terminalArea.sessionTiming = newValue.session
      terminalArea.listTiming = newValue.list
    }
  }

  // MARK: Sesje

  /// Nowa sesja terminala dla celu, jeszcze NIE połączona: widok podpina `onBytes` i `gridProvider`,
  /// potem woła `start()`. `nil` bez zalogowania albo bez transportu terminala.
  ///
  /// Cel decyduje o slocie: terminal z listy (`TerminalTarget.existing`) i konkretny slot wracają do tej
  /// samej powłoki przy każdym połączeniu; `TerminalTarget.newShell` (`slot: next`) wyłącznie przy
  /// świadomym „Nowy terminal".
  public func terminalSession(_ target: TerminalTarget) -> TerminalSession? {
    guard state.auth == .loggedIn, let transport = terminalTransport else { return nil }
    let session = TerminalSession(
      target: target, transport: transport, timing: terminalArea.sessionTiming, sleep: terminalArea.sleep,
      renderer: renderer)
    let login = currentLogin
    session.storeHook = { [weak self] event in
      if case .unauthorized = event { self?.handleUnauthorized(since: login) }
    }
    session.holdsRecreation = { [weak self] in self?.holdsTerminalRecreation ?? false }
    session.holdsStart = { [weak self, weak session] in
      guard let self, let id = session?.terminalId else { return false }
      return isClosingTerminal(id)
    }
    terminalArea.sessions.removeAll { $0.session == nil }
    terminalArea.sessions.append(WeakTerminalSession(session: session))
    return session
  }

  /// Sesje, które jeszcze żyją (widok ich nie puścił); martwe referencje wypadają przy okazji.
  func liveTerminalSessions() -> [TerminalSession] {
    terminalArea.sessions.removeAll { $0.session == nil }
    return terminalArea.sessions.compactMap(\.session)
  }

  // MARK: Lista

  /// Ekran projektu na wierzchu (`true`) albo zszedł (`false`): lista terminali co ≤ 5 s tylko wtedy.
  public func watchTerminals(_ watching: Bool) {
    terminalArea.watching = watching
    syncTerminals()
  }

  /// Odczyt listy od razu (po założeniu terminala, po geście odświeżenia).
  public func refreshTerminalsNow() {
    Task { await fetchTerminals() }
  }

  /// Faza sceny, wznowienie, zalogowanie: sesje w tle śpią, na wierzchu się budzą; pętla listy chodzi
  /// wyłącznie zalogowana, na wierzchu i przy obserwowanym ekranie projektu.
  func syncTerminals() {
    let loggedIn = state.auth == .loggedIn
    // The return always opens a new global connection, so the list the app holds is not confirmed until its frame.
    if areaPhase == .background { terminalArea.openProjectsUnconfirmed = true }
    for session in liveTerminalSessions() {
      if areaPhase == .background {
        session.suspend()
      } else if loggedIn, areaPhase == .active {
        // A start held by a close the server refused in the background goes now.
        if session.heldStart, !isClosingTerminal(session.terminalId ?? "") { session.start() } else { session.resume() }
      }
    }
    guard loggedIn, areaPhase == .active, terminalArea.watching else {
      terminalArea.loop?.cancel()
      terminalArea.loop = nil
      return
    }
    guard terminalArea.loop == nil else { return }
    let refresh = terminalArea.listTiming.refresh
    let sleep = terminalArea.sleep
    // Słaba referencja przez cały sen: pętla nie trzyma magazynu przy życiu.
    terminalArea.loop = Task { [weak self] in
      while !Task.isCancelled {
        await self?.fetchTerminals()
        guard !Task.isCancelled else { return }
        await sleep(refresh)
      }
    }
  }

  /// Wylogowanie: sesje kończą się (spóźnione odpowiedzi odcina ich generacja), pętla i odczyt stają.
  func stopTerminals() {
    for session in liveTerminalSessions() { session.stop() }
    terminalArea.sessions.removeAll()
    terminalArea.stoppedByClosing.removeAll()
    terminalArea.resumeAfterList.removeAll()
    terminalArea.closing.removeAll()
    terminalArea.loop?.cancel()
    terminalArea.loop = nil
    terminalArea.read?.cancel()
    terminalArea.read = nil
  }

  /// Niezgodność trwała po `hello`: gniazda zamknięte, wejście zablokowane (zdanie z kierunkiem lekarstwa).
  func blockTerminalsIfIncompatible() {
    guard let message = state.compat.permanentRefusal else { return }
    for session in liveTerminalSessions() { session.block(message) }
  }

  /// `GET /api/term` → stan listy. Wołający w trakcie odczytu czeka na ten w drodze. Bez ficzeru po stronie
  /// serwera (`termEnabled: false` w sondzie wersji) nie pyta wcale.
  /// Returns whether the state now holds a list the server just gave: `true` after an accepted read and on a server
  /// without terminals (there are none to read); `false` after a failure, a read that lost its worth (a newer read
  /// or a logout cut it), or with nobody logged in.
  @discardableResult
  func fetchTerminals() async -> Bool {
    guard state.capabilities?.terminal == true else { return true }
    guard state.auth == .loggedIn, let transport = terminalTransport else { return false }
    if terminalArea.read == nil {
      let login = currentLogin
      let epoch = terminalArea.listEpoch
      terminalArea.read = Task { [weak self] in
        let result: Result<TerminalList, TransportError>
        do throws(TransportError) {
          result = .success(try await transport.terminals())
        } catch {
          result = .failure(error)
        }
        return self?.finishTerminals(result, login: login, epoch: epoch) ?? false
      }
    }
    return await terminalArea.read?.value ?? false
  }

  private func finishTerminals(_ result: Result<TerminalList, TransportError>, login: Int, epoch: Int) -> Bool {
    // Odpowiedź sprzed wylogowania nie wraca na ekran i nie wylogowuje nowego logowania, a lista
    // sprzed zamknięcia terminala nie przywraca zamkniętego wpisu (odczyt po zamknięciu jest już osobny).
    guard isCurrentLogin(login), epoch == terminalArea.listEpoch else { return false }
    terminalArea.read = nil
    guard state.auth == .loggedIn else { return false }
    switch result {
    case let .success(list):
      areaDispatch(.terminals(.loaded(list.terminals, at: areaNow)))
      resumeSurvivorsOfPartialClose()
      return true
    case .failure(.cancelled): return false
    case .failure(.unauthorized):
      handleUnauthorized(since: login)
      return false
    case .failure:
      areaDispatch(.terminals(.refreshFailed))
      return false
    }
  }

  // MARK: Zamknięcie i historia

  /// `DELETE /api/term/<id>` — koniec powłoki w herdr. Sesje tego terminala stają PRZED żądaniem: żywa
  /// sesja z katalogiem odtworzyłaby go `POST`-em przy ponowieniu (nowy panel zamiast zamkniętego).
  /// Until the answer the terminal is closing (``isClosingTerminal(_:)``): its entry is still listed, so a view may open
  /// it again, but a session of it holds its start, since a socket attached now would be dropped by the close and its
  /// retry would re-create the shell by `POST`. A second close of the same id sends nothing and returns the first
  /// one's outcome. At the answer the id stops closing first. Only a refusal the server or the gate gave (the shell
  /// lives) lets the held starts go; after a failure without an answer (the close may have ended the shell) they do not
  /// go by themselves and their views hear the close is unknown (``TerminalSession/dropHeldStart()``); after a close
  /// or a 404 they stop. An answer for an ended login touches nothing (`.loggedOut`).
  public func closeTerminal(id: String) async -> TerminalCloseOutcome {
    if let running = terminalArea.closing[id] { return await running.task.value }
    guard let transport = terminalTransport else { return .failed(nil) }
    for session in liveTerminalSessions() where session.terminalId == id { session.stop() }
    terminalArea.closeCount += 1
    let number = terminalArea.closeCount
    let login = currentLogin
    let task = Task { [weak self] () -> TerminalCloseOutcome in
      let result: Result<Void, TransportError>
      do throws(TransportError) {
        try await transport.closeTerminal(id: id)
        result = .success(())
      } catch {
        result = .failure(error)
      }
      return self?.finishClose(id, number: number, login: login, result) ?? .failed(nil)
    }
    terminalArea.closing[id] = (number, task)
    return await task.value
  }

  private func finishClose(
    _ id: String, number: Int, login: Int, _ result: Result<Void, TransportError>
  ) -> TerminalCloseOutcome {
    guard isCurrentLogin(login) else { return .loggedOut }
    if terminalArea.closing[id]?.number == number { terminalArea.closing[id] = nil }
    let (outcome, refused) = closeOutcome(id, login: login, result)
    for session in liveTerminalSessions() where session.terminalId == id && session.heldStart {
      switch outcome {
      case .failed where refused:
        // In the background the start waits for the scene's return (`syncTerminals`).
        if areaPhase == .active { session.start() }
      case .failed:
        session.dropHeldStart()
      case .closed, .gone, .loggedOut:
        session.stop()
      }
    }
    return outcome
  }

  /// The outcome of a current login's close, and whether the server or the gate answered with a refusal (the shell
  /// certainly lives).
  private func closeOutcome(
    _ id: String, login: Int, _ result: Result<Void, TransportError>
  ) -> (TerminalCloseOutcome, refused: Bool) {
    switch result {
    case .success:
      forgetTerminal(id)
      return (.closed, false)
    case let .failure(error):
      switch error {
      case let .http(failure) where failure.status == 404:
        forgetTerminal(id)
        return (.gone, false)
      case .unauthorized:
        handleUnauthorized(since: login)
        return (.failed(nil), false)
      case let .http(failure), let .forbidden(failure), let .rateLimited(failure):
        return (.failed(failure.message), true)
      case let .refused(refusal):
        return (.failed(refusal.message), true)
      case .offline, .timedOut, .invalidResponse, .cancelled:
        return (.failed(nil), false)
      }
    }
  }

  /// A `DELETE` of terminal `id` is in flight (``closeTerminal(id:)``): opening it again waits for the answer.
  public func isClosingTerminal(_ id: String) -> Bool { terminalArea.closing[id] != nil }

  /// Wpis znika od razu, a odczyty listy wysłane przed zamknięciem tracą ważność; świeża lista idzie od razu.
  private func forgetTerminal(_ id: String) {
    terminalArea.listEpoch += 1
    terminalArea.read?.cancel()
    terminalArea.read = nil
    areaDispatch(.terminals(.closed(id: id)))
    refreshTerminalsNow()
  }

  /// List reads sent before a change on the server (a project close) lose their worth, and a fresh list goes at once:
  /// a stale entry would let a view re-create a closed shell by `POST`.
  func invalidateTerminalList() {
    terminalArea.listEpoch += 1
    terminalArea.read?.cancel()
    terminalArea.read = nil
    refreshTerminalsNow()
  }

  /// Stops the live terminal sessions standing in one of `projects` (``ProjectDirectories``): their own directory, or
  /// for a session without one the directory its id has on the terminal list. A stopped session does not retry.
  /// Returns the sessions it stopped.
  @discardableResult
  func stopTerminalSessions(in projects: [ProjectDirectories]) -> [TerminalSession] {
    var stopped: [TerminalSession] = []
    for session in liveTerminalSessions() where session.phase != .idle && !session.phase.isHalted {
      let cwd = session.cwd ?? session.terminalId.flatMap { state.projectCwd(ofTerminal: $0) }
      if let cwd, projects.contains(where: { $0.contains(cwd) }) {
        session.stopForProject()
        stopped.append(session)
      }
    }
    return stopped
  }

  // MARK: Name

  /// `PATCH /api/term/<id> {name}`: the name the user gives the terminal; `nil` or empty clears it. On success the
  /// entry takes the stored name at once and list reads sent before the rename lose their worth (one of them would
  /// bring the old name back for a poll); a fresh list goes at once. A failure leaves the old name. Of renames of one
  /// terminal in flight together only the latest one applies its answer: an earlier one still returns its outcome to
  /// the caller but changes nothing in the store.
  public func renameTerminal(id: String, name: String?) async -> TerminalRenameOutcome {
    let login = currentLogin
    terminalArea.renameCount += 1
    let number = terminalArea.renameCount
    terminalArea.latestRename[id] = number
    defer { if terminalArea.latestRename[id] == number { terminalArea.latestRename[id] = nil } }
    let response: TerminalRenameResponse
    do throws(TransportError) {
      response = try await areaTransport.renameTerminal(id: id, name: name)
    } catch {
      guard isCurrentLogin(login) else { return .failed(nil) }
      switch error {
      case let .http(failure) where failure.status == 404:
        return .gone
      case .unauthorized:
        handleUnauthorized(since: login)
        return .failed(nil)
      case let .http(failure), let .forbidden(failure), let .rateLimited(failure):
        return .failed(failure.message)
      case let .refused(refusal):
        return .failed(refusal.message)
      case .offline, .timedOut, .invalidResponse, .cancelled:
        return .failed(nil)
      }
    }
    guard isCurrentLogin(login), state.auth == .loggedIn else { return .failed(nil) }
    guard terminalArea.latestRename[id] == number else { return .renamed(response.name) }
    terminalArea.listEpoch += 1
    terminalArea.read?.cancel()
    terminalArea.read = nil
    areaDispatch(.terminals(.renamed(id: id, name: response.name)))
    refreshTerminalsNow()
    return .renamed(response.name)
  }

  /// `GET /api/term/<id>/history?lines=N` (domyślnie 1000, serwer ścina do 5000). Treść wraca WYŁĄCZNIE
  /// do wołającego — nie wchodzi do stanu, pamięci podręcznej ani logu.
  public func terminalHistory(id: String, lines: Int = 1000) async -> TerminalHistoryOutcome {
    guard let transport = terminalTransport else { return .failed(nil) }
    let login = currentLogin
    do throws(TransportError) {
      let history = try await transport.terminalHistory(id: id, lines: lines)
      // Treść sprzed wylogowania (albo innego zalogowania) nie wraca na ekran.
      guard isCurrentLogin(login), state.auth == .loggedIn else { return .failed(nil) }
      return .loaded(history)
    } catch {
      guard isCurrentLogin(login) else { return .failed(nil) }
      switch error {
      case let .http(failure) where failure.status == 404:
        return .gone
      case .unauthorized:
        handleUnauthorized(since: login)
        return .failed(nil)
      case let .http(failure), let .forbidden(failure), let .rateLimited(failure):
        return .failed(failure.message)
      case .refused, .offline, .timedOut, .invalidResponse, .cancelled:
        return .failed(nil)
      }
    }
  }
}
