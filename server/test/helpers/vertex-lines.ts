/**
 * Lines of a synthetic Claude Code conversation file for the Vertex tests; every line ends with `\n`. As in a real
 * file, the message stands before the type of the entry, so a line cut inside the message names no type.
 */

export interface LineExtra {
  /** ISO time of the entry; missing = the entry has none. */
  readonly at?: string;
  /** The conversation the entry was copied from, as a fork writes it. */
  readonly forkedFrom?: string;
}

const line = (entry: Record<string, unknown>, extra: LineExtra): string => `${JSON.stringify({
  ...entry,
  ...(extra.at === undefined ? {} : { timestamp: extra.at }),
  ...(extra.forkedFrom === undefined ? {} : {
    forkedFrom: { sessionId: extra.forkedFrom, messageUuid: 'b0000000-0000-4000-8000-000000000001' },
  }),
})}\n`;

const answer = (id: string, model: string, extra: LineExtra): string => line({
  message: { model, id, type: 'message', role: 'assistant', content: [{ type: 'text', text: 'ok' }] }, type: 'assistant',
}, extra);

export const promptLine = (text = 'hello', extra: LineExtra = {}): string =>
  line({ message: { role: 'user', content: text }, type: 'user' }, extra);

/** An answer Google Vertex gave. */
export const vertexAnswer = (extra: LineExtra = {}): string => answer('msg_vrtx_01AbCdEf', 'claude-opus-5-5', extra);

/** An answer the subscription gave. */
export const subscriptionAnswer = (extra: LineExtra = {}): string => answer('msg_01AbCdEf', 'claude-opus-5-6', extra);

/** A line Claude Code wrote itself, such as an API error. */
export const syntheticAnswer = (extra: LineExtra = {}): string =>
  answer('7f3c0a52-0000-4000-8000-000000000001', '<synthetic>', extra);

/** The line of a file that began from the conversation `id`: `compact` and most other ways took its content over. */
export const derivedFrom = (id: string, via: string): string => `${JSON.stringify({
  type: 'derived-from', v: 1, sessions: [{ type: 'claude_code_session', id, via }],
})}\n`;
