/**
 * The supervisor's index of entries by engine session ID. An entry without a session ID (a state-only engine whose
 * session herdr does not report, `agentSessionId: ''`) never enters it and is never found by it: such entries are
 * known by their pane alone, so two panes without a session ID stay two entries. No herdr calls, no other state.
 */
export class SessionIndex {
  readonly #keys = new Map<string, string>();

  /** The entry key of this engine session; `undefined` for `''`. */
  get(agentSessionId: string): string | undefined {
    return agentSessionId === '' ? undefined : this.#keys.get(agentSessionId);
  }

  set(agentSessionId: string, key: string): void {
    if (agentSessionId !== '') this.#keys.set(agentSessionId, key);
  }

  delete(agentSessionId: string): void {
    this.#keys.delete(agentSessionId);
  }
}
