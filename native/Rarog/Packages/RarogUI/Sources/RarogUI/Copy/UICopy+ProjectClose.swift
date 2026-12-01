import Foundation
import RarogContract
import RarogCore

// Texts of Close Project: the "⋯" menu item, the alert before the close, the messages after it, and the second line of
// an open project's card without agents. Owner: list and projects.
extension UICopy {
  /// "Close Project": the "⋯" menu item.
  public static func closeProject(language: CopyLanguage = .current) -> String {
    L("projects.closeProject", language: language)
  }

  /// "Close": the alert's destructive button.
  static func closeProjectConfirm(language: CopyLanguage = .current) -> String {
    L("projects.closeProjectConfirm", language: language)
  }

  /// "no agents": the second line of an open project's card without agents, and its reader value.
  public static var cardNoAgents: String { L("tree.header.noAgents") }

  /// The alert's title: "Close Project willow?".
  static func closeProjectTitle(_ name: String, language: CopyLanguage = .current) -> String {
    L("projects.closeProjectTitle", language: language, name)
  }

  /// The alert's message: one sentence of what the close ends, then "The project leaves the list.". The agents
  /// sentence names how many of them work only when someone does, and the project's terminals only when it has any;
  /// with no agent the sentence counts the terminals. With nothing known to end (the terminal read failed and the
  /// project has no agent) the last sentence stands alone.
  static func closeProjectMessage(_ impact: ProjectCloseImpact, language: CopyLanguage = .current) -> String {
    let leaves = L("projects.closeProjectLeaves", language: language)
    let (agents, working, terminals) = (impact.agents, impact.working, impact.terminals)
    let ends: String? =
      switch (agents > 0, working > 0, terminals > 0) {
      case (true, false, false): L("projects.closeProjectBody.agents", language: language, agents)
      case (true, false, true): L("projects.closeProjectBody.agentsTerminals", language: language, agents)
      case (true, true, false): L("projects.closeProjectBody.agentsWorking", language: language, agents, working)
      case (true, true, true):
        L("projects.closeProjectBody.agentsWorkingTerminals", language: language, agents, working)
      case (false, _, true): L("projects.closeProjectBody.terminals", language: language, terminals)
      case (false, _, false): nil
      }
    guard let ends else { return leaves }
    return list([ends, leaves], .sentence, language: language)
  }

  /// The message after a close; `nil` — nothing to say (closed, or the login ended).
  static func closeProjectMessage(_ outcome: ProjectCloseOutcome) -> String? {
    switch outcome {
    case .closed, .loggedOut: nil
    case let .partial(_, _, left): L("projects.closeProjectLeft", left.count)
    case let .refused(message): message ?? L("projects.closeProjectFailed")
    case .notAllowed, .failed: L("projects.closeProjectFailed")
    case .offline: serverSilent
    case .timedOut: L("projects.closeProjectTimedOut")
    }
  }
}
