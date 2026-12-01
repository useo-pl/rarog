/**
 * Close Project's close of one agent pane (`closeForProject` of the supervisor), for every engine; it is the only path
 * that closes the pane of a state-only engine (Codex, agy). Before any write a fresh `agent.get` at the entry's pane
 * must show the engine the close saw on the card, in a directory of the project: a successor of another engine, or an
 * agent in another project, refuses. A second read after the tab count must find the agent at the same address in the
 * same tab, and the entry must still hold that pane and tab: a pane that moved meanwhile refuses. A tab that holds this
 * pane alone is closed (`tab.close`); a tab with other panes keeps them and loses only this one (`pane.close`). A pane
 * without an agent is never closed here; a Claude agent whose session herdr does not report yet is an agent.
 */
import { say } from '@rarog/shared/sentences';
import type { HerdrAgent, HerdrAgentInfo, HerdrClient, HerdrLaunchClient, HerdrProjectScope } from './types.ts';
import { HerdrGoneError, HerdrNotOwnedError } from './types.ts';

/** What the close reads and writes in the supervisor. */
export interface ProjectClosePort {
  /** The live entry under `key`, or `undefined`. */
  agent(key: string): HerdrAgent | undefined;
  readonly client: Pick<HerdrClient, 'getAgent'>;
  /** The creating channel; `null` = the supervisor has none and refuses. */
  readonly launchClient: Pick<HerdrLaunchClient, 'getTab' | 'closeTab' | 'closePane'> | null;
  /** One audit line of the close. */
  audit(method: 'close_tab' | 'close_pane', key: string, agent: HerdrAgent, tabId: string): void;
  /** Forgets the entry right after the close, as `closeTab` does. */
  forget(key: string): void;
  /** The error for a key without an entry (`HerdrGoneError`). */
  gone(key: string): Error;
}

/**
 * Closes the agent pane of `key` for a project close. Throws the port's `gone` error when the entry is gone,
 * `HerdrGoneError` from the first fresh read when no agent stands at the pane, and `HerdrNotOwnedError` on a refusal,
 * also when the second read finds no agent there (the pane may have moved).
 */
export async function closeAgentForProject(port: ProjectClosePort, key: string, scope: HerdrProjectScope): Promise<void> {
  const entry = port.agent(key);
  if (entry === undefined) throw port.gone(key);
  const launch = port.launchClient;
  if (launch === null) throw new HerdrNotOwnedError(say('herdr.launch-off-panels'));
  // The supervisor updates the pane and the tab of this same entry when the pane moves: the close keeps their values.
  const paneId = entry.paneId;
  const entryTab = entry.tabId;
  const refused = (): HerdrNotOwnedError => new HerdrNotOwnedError(say('herdr.agent-gone', { key }));
  // Pane addresses are positional and a successor in the pane inherits the supervisor key, so only a fresh read of
  // the pane proves which agent the close would end. A Claude start on its trust dialog has no session yet and is an
  // agent all the same: taken for gone, its card would be forgotten while the pane runs on.
  const read = { anySession: true } as const;
  const fresh = await port.client.getAgent(paneId, read);
  if (fresh.engine !== scope.engine || !(await scope.belongs(fresh.cwd))) throw refused();
  const tabOf = (info: HerdrAgentInfo): string => (info.tabId === '' ? entryTab : info.tabId);
  const tabId = tabOf(fresh);
  if (tabId === '') throw new HerdrNotOwnedError(say('herdr.tab-unknown'));
  // The count comes from `tab.get`: `pane.list` leaves out a pane herdr did not restore, which still stands in the tab.
  let alone = false;
  try {
    alone = (await launch.getTab(tabId)).paneCount === 1;
  } catch {
    // Unknown composition: close the pane alone, never a tab that may hold someone else's pane.
  }
  // A pane that moved while the tab was counted leaves a count of a tab it has left and an address that may name
  // another pane now: a second read must show the same agent at this address in this tab.
  let again: HerdrAgentInfo;
  try {
    again = await port.client.getAgent(paneId, read);
  } catch (err) {
    if (err instanceof HerdrGoneError) throw refused();
    throw err;
  }
  if (again.engine !== scope.engine || tabOf(again) !== tabId || !(await scope.belongs(again.cwd))) throw refused();
  // The entry was replaced (another engine took the pane) or the supervisor saw the pane move: the reads are about
  // it no more.
  if (port.agent(key) !== entry || entry.paneId !== paneId || entry.tabId !== entryTab) throw refused();
  if (alone) await launch.closeTab(tabId);
  else await launch.closePane(paneId);
  port.audit(alone ? 'close_tab' : 'close_pane', key, entry, tabId);
  port.forget(key);
}
