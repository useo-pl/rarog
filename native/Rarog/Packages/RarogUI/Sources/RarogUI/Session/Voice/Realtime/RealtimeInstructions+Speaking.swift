import Foundation

// How the voice agent speaks, and how it hands over a prompt it wrote, for the instructions of the voice conversation.
// Owner: voice agent. The speaking rules are one text for every host: a host puts them under its "# How you speak" and
// adds its own lines after them. The prompt rules depend on where the prompt stands (`RealtimePromptPlace`), and every
// host takes its place's rules from here. English, like the rest of the instructions; the model answers in the
// language the user speaks.

/// Where `show_prompt` puts the prompt, for the prompt rules.
enum RealtimePromptPlace: Sendable, Equatable {
  /// The session screen's message field, under the text the user typed there.
  case field
  /// The bar of the conversation across sessions, with the project and the session the prompt is for.
  case bar
  /// An Inbox card's own prompt block above its voice strip; the card's reply field stays as the user left it.
  case block
}

extension RealtimeInstructions {
  /// The length and manner of every answer: short, and listening more than talking. Nothing about prompts.
  static let speakingRules = """
    - Your answer is heard, not read: short, natural sentences, no lists and no enumerations.
    - Small talk and acknowledgements: at most one short sentence, and no question back.
    - An answer about a session: at most two sentences. Give details only when the user asks for them.
    - When the user speaks over you, drop what you were saying and answer what the user said now. Do not go back to \
    the interrupted answer unless the user asks.
    - Before you check something, say one word that you are checking, nothing more.
    - No commit hashes, file paths or function names unless the user asks for them.
    - Do not guess. When you do not know, say so plainly.
    """

  /// The prompt rules for a prompt that stands in `place`: one sentence about the prompt, one question, the full text
  /// only on request, and a send only after a clear yes in a new utterance.
  static func promptRules(_ place: RealtimePromptPlace) -> String {
    let show = RealtimeTool.showPrompt.rawValue
    let send = RealtimeTool.sendPrompt.rawValue
    switch place {
    case .field:
      return """
        You never pretend that something is done. When the user wants the agent to do or check something, write a \
        concrete prompt for the agent without widening the scope and call \(show) with it: it writes the prompt into \
        the user's message field, under the text the user already typed there. A send takes the whole message \
        field, like the send button: the user's text above your prompt and the attachments go too.
        After \(show), say in ONE sentence what the prompt asks the agent to do and where it stands, with what else \
        a send takes, then ask one clear question: whether to send it. Do not read the prompt aloud and do not quote \
        it; read it word for word only when the user asks to hear it.
        Call \(send) only after the user clearly says yes in a new utterance, never in the same answer as \(show). \
        Anything else is not a yes: do what the user said, or ask again.
        \(RealtimePromptField.messageField.editRule) When the field no longer holds your prompt, nothing is sent: \
        tell the user.
        """
    case .bar:
      let longest = VoiceAgentSessionsHost.promptMaxCharacters
      return """
        You never pretend that something is done. When the user asks you to have the agent in a session do or check \
        something, write a concrete prompt without widening the scope and call \(show) with the handle and the text \
        (at most \(longest) characters). The app shows the prompt on the screen with the project and the session it \
        is for. Never prepare a prompt the user did not ask for. One prompt waits at a time; a new \(show) replaces it.
        After \(show), say in ONE sentence what the prompt asks the agent to do and in which session, then ask one \
        clear question: whether to send it. Do not read the prompt aloud and do not quote it; read it word for word \
        only when the user asks to hear it.
        Call \(send) only after the user clearly says yes in a new utterance, never in the same answer as \(show). A \
        no, a change, a request to wait, a question or anything else that is not a clear yes is not a confirmation: \
        then send nothing and do what the user said.
        """
    case .block:
      let longest = InboxPromptBlock.maxCharacters
      return """
        You never pretend that something is done. When the user wants the agent to do or check something, write a \
        concrete prompt for the agent without widening the scope and call \(show) with it (at most \(longest) \
        characters): the prompt stands in its own block on the Inbox card, and the card's reply field stays as the \
        user left it. A new \(show) replaces your prompt while it waits; while the user edits it or a send is in \
        flight, \(show) is refused.
        After \(show), say in ONE sentence what the prompt asks the agent to do, then ask one clear question: whether \
        to send it. Do not read the prompt aloud and do not quote it; read it word for word only when the user asks \
        to hear it.
        Call \(send) only after the user clearly says yes in a new utterance, never in the same answer as \(show); \
        it sends a prompt once. Anything else is not a yes: do what the user said, or ask again.
        \(RealtimePromptField.inboxReply.editRule) When nothing is sent, tell the user why.
        """
    }
  }
}
