import Foundation

// The OpenAI Realtime (GA) session of the voice conversation: the body of `session.update` with the host's
// instructions and tools, and the server VAD. Owner: voice agent. The instructions and tools of the conversation at a
// session: `RealtimeInstructions+SessionHost.swift`.
//
// Event, field and value names measured on the live API (`gpt-realtime-2.1`): GA events
// (`session.update` with `type: realtime`), input `audio/pcm` 24 kHz, `server_vad`; its end of speech comes after
// 800 ms of silence (`silenceMs`). The session answers with text only; Soniox reads the answers aloud. A host may set a
// history limit (`historyLimit`): OpenAI then drops the oldest items past it (`truncation` with `retention_ratio` and
// `token_limits.post_instructions`, accepted by the live API for this model).

enum RealtimeInstructions {
  /// Wykrywanie końca mowy po stronie serwera. `create_response: false`: odpowiedź zamawia apka po
  /// `input_audio_buffer.committed`, bo przed nią wstawia nowe tury sesji (`conversation.item.create`).
  /// `interrupt_response: false`: speech during an answer does not cancel it at OpenAI; the app decides the cut and
  /// sends `response.cancel` itself (`RealtimeConversation+Noise.swift`).
  /// 800 ms: a short pause mid-sentence does not end the utterance, so no answer is ordered and then cancelled while
  /// the user goes on; every answer starts that much later.
  static let silenceMs = 800
  /// Audio the VAD keeps before the detected start of speech; `speech_started` reports its time with it
  /// (`RealtimeBargeIn.speechLength`).
  static let prefixPaddingMs = 300
  /// Tokens of the conversation after the instructions (tools included) that OpenAI keeps before it drops the oldest
  /// items: the voice loop's limit. One read of sessions holds at most 15,000 characters, so a few reads and a report
  /// fit under it, while a conversation that kept every read grew past 45,000 tokens in under three minutes.
  static let historyLimit = 20_000
  /// The share of ``historyLimit`` OpenAI keeps when it drops items, so it does not drop again at the next response
  /// (every drop costs the cache of the conversation after it). A decimal number, not a `Double`: the JSON writer
  /// prints the double 0.8 with 17 decimal places, and OpenAI refuses a ratio with more than 16.
  static let historyRetention = Decimal(sign: .plus, exponent: -1, significand: 8)

  /// Ciało `session` zdarzenia `session.update`. Modelu tu nie ma: wiąże go klucz krótki od serwera.
  /// Text output only and no output audio, because Soniox speaks the answers (`RealtimeConversation+Speech.swift`).
  /// `tools`: the host's function schemas (`RealtimeToolSpec.schema`). `historyLimit`: the tokens after the
  /// instructions OpenAI keeps (`truncation`); `nil`: OpenAI's own limit, no `truncation` field.
  static func session(instructions: String, tools: [[String: Any]], historyLimit: Int? = nil) -> [String: Any] {
    let pcm: [String: Any] = ["type": "audio/pcm", "rate": RealtimeAudioFormat.sampleRate]
    let audio: [String: Any] = [
      "input": [
        "format": pcm,
        // OpenAI filters the microphone before the VAD. `far_field`: the user mostly talks to the phone or iPad
        // speaker, without headphones.
        "noise_reduction": ["type": "far_field"],
        // No `transcription`: the app shows no captions, so it pays for no transcription model.
        "turn_detection": [
          "type": "server_vad", "threshold": 0.5, "prefix_padding_ms": prefixPaddingMs,
          "silence_duration_ms": silenceMs, "create_response": false, "interrupt_response": false,
        ] as [String: Any],
      ] as [String: Any]
    ]
    var session: [String: Any] = [
      "type": "realtime",
      "output_modalities": ["text"],
      "instructions": instructions,
      "tools": tools,
      "tool_choice": "auto",
      "audio": audio,
    ]
    if let historyLimit {
      session["truncation"] = [
        "type": "retention_ratio", "retention_ratio": historyRetention as NSDecimalNumber,
        "token_limits": ["post_instructions": historyLimit],
      ] as [String: Any]
    }
    return session
  }
}
