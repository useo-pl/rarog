/**
 * Close Project's close of one agent pane (`herdr/project-close.ts`) on a fake port: the fresh read decides whether the
 * pane is the one the card showed, a second read after the tab count and the entry's pane and tab catch a pane that
 * moved, and the tab's pane count decides between closing the tab and closing the pane.
 */
import { describe, expect, it } from 'vitest';
import { foreign } from '@rarog/shared/sentences';
import { createHerdrClient } from '../src/herdr/client.ts';
import { closeAgentForProject } from '../src/herdr/project-close.ts';
import type { ProjectClosePort } from '../src/herdr/project-close.ts';
import { HerdrGoneError, HerdrNotOwnedError } from '../src/herdr/types.ts';
import type { HerdrAgent, HerdrAgentInfo, HerdrEngine, HerdrProjectScope } from '../src/herdr/types.ts';

const PROJECT = '/Users/demo/Projects/atlas';
const KEY = 'w1:p2';

function agentOf(engine: HerdrEngine, cwd = PROJECT): HerdrAgent {
  return { key: KEY, paneId: KEY, tabId: 'w1:t1', engine, cwd, mode: 'unknown' } as unknown as HerdrAgent;
}

interface Harness {
  port: ProjectClosePort;
  closedTabs: string[];
  closedPanes: string[];
  audits: string[];
  forgotten: string[];
}

function harness(opts: {
  entry?: HerdrAgent; fresh?: HerdrAgent | 'gone'; paneCount?: number | 'error'; replaceDuringRead?: boolean;
  /** The answer of every `agent.get` after the first one; by default the first answer again. */
  reread?: HerdrAgent | 'gone';
  /** Runs inside `tab.get`: what changes while the close counts the tab. */
  duringTabRead?: () => void;
}): Harness {
  let entry = opts.entry;
  let reads = 0;
  const h: Harness = { closedTabs: [], closedPanes: [], audits: [], forgotten: [], port: undefined as never };
  h.port = {
    agent: () => entry,
    client: {
      getAgent: (): Promise<HerdrAgentInfo> => {
        reads += 1;
        const answer = reads > 1 && opts.reread !== undefined ? opts.reread : opts.fresh;
        if (answer === 'gone') return Promise.reject(new HerdrGoneError(foreign('no agent')));
        if (opts.replaceDuringRead === true) entry = { ...agentOf('codex') };
        // A copy: herdr answers with values, which a later change of the supervisor's entry does not touch.
        return Promise.resolve({ ...(answer ?? (opts.entry as HerdrAgentInfo)) });
      },
    },
    launchClient: {
      getTab: (tabId) => {
        opts.duringTabRead?.();
        return opts.paneCount === 'error'
          ? Promise.reject(new Error('tab.get timed out'))
          : Promise.resolve({ tabId, label: '1', paneCount: opts.paneCount ?? 1, workspaceId: 'w1' });
      },
      closeTab: (tabId) => { h.closedTabs.push(tabId); return Promise.resolve(); },
      closePane: (paneId) => { h.closedPanes.push(paneId); return Promise.resolve(); },
    },
    audit: (method) => { h.audits.push(method); },
    forget: (key) => { h.forgotten.push(key); },
    gone: (key) => new HerdrGoneError(foreign(`gone ${key}`)),
  };
  return h;
}

const scope = (engine: HerdrEngine): HerdrProjectScope => ({
  engine, belongs: (cwd) => Promise.resolve(cwd === PROJECT || cwd.startsWith(`${PROJECT}/`)),
});

describe('Close Project: one agent pane', () => {
  it('a Codex alone in its tab: the tab closes, one audit line, the entry is forgotten', async () => {
    const h = harness({ entry: agentOf('codex') });
    await closeAgentForProject(h.port, KEY, scope('codex'));
    expect(h.closedTabs).toEqual(['w1:t1']);
    expect(h.closedPanes).toEqual([]);
    expect(h.audits).toEqual(['close_tab']);
    expect(h.forgotten).toEqual([KEY]);
  });

  it('a tab with a pane of someone else: only the project pane closes, the other pane lives', async () => {
    const h = harness({ entry: agentOf('claude'), paneCount: 2 });
    await closeAgentForProject(h.port, KEY, scope('claude'));
    expect(h.closedPanes).toEqual([KEY]);
    expect(h.closedTabs).toEqual([]);
    expect(h.audits).toEqual(['close_pane']);
  });

  it('the tab composition cannot be read: the pane closes alone, never the tab', async () => {
    const h = harness({ entry: agentOf('codex'), paneCount: 'error' });
    await closeAgentForProject(h.port, KEY, scope('codex'));
    expect(h.closedPanes).toEqual([KEY]);
    expect(h.closedTabs).toEqual([]);
  });

  it('another engine already sits in the Codex pane (a successor): refused, the pane untouched', async () => {
    const h = harness({ entry: agentOf('codex'), fresh: agentOf('claude') });
    await expect(closeAgentForProject(h.port, KEY, scope('codex'))).rejects.toBeInstanceOf(HerdrNotOwnedError);
    expect([...h.closedTabs, ...h.closedPanes, ...h.forgotten]).toEqual([]);
  });

  it('the agent at the pane works in another project: refused, the pane untouched', async () => {
    const h = harness({ entry: agentOf('codex'), fresh: agentOf('codex', '/Users/demo/Projects/other') });
    await expect(closeAgentForProject(h.port, KEY, scope('codex'))).rejects.toBeInstanceOf(HerdrNotOwnedError);
    expect([...h.closedTabs, ...h.closedPanes]).toEqual([]);
  });

  it('the entry was replaced while the reads ran: refused before any write', async () => {
    const h = harness({ entry: agentOf('codex'), replaceDuringRead: true });
    await expect(closeAgentForProject(h.port, KEY, scope('codex'))).rejects.toBeInstanceOf(HerdrNotOwnedError);
    expect([...h.closedTabs, ...h.closedPanes]).toEqual([]);
  });

  it('the supervisor saw the pane move to another tab during the tab count: refused, nothing closed', async () => {
    const entry = agentOf('claude');
    const h = harness({
      entry, paneCount: 1, reread: agentOf('claude'),
      duringTabRead: () => { entry.paneId = 'w1:p9'; entry.tabId = 'w1:t2'; },
    });
    await expect(closeAgentForProject(h.port, KEY, scope('claude'))).rejects.toBeInstanceOf(HerdrNotOwnedError);
    expect([...h.closedTabs, ...h.closedPanes, ...h.forgotten]).toEqual([]);
  });

  it.each([
    ['in another tab, the old tab left with one pane of someone else', 1, { ...agentOf('claude'), tabId: 'w1:t2' }],
    ['in another tab, the old tab left with two panes of someone else', 2, { ...agentOf('claude'), tabId: 'w1:t2' }],
    ['no agent at the address any more', 1, 'gone'],
  ] as const)('herdr shows the pane moved after the tab count, before the supervisor knows (%s): refused, nothing '
    + 'closed', async (_case, paneCount, reread) => {
    const h = harness({ entry: agentOf('claude'), paneCount, reread });
    await expect(closeAgentForProject(h.port, KEY, scope('claude'))).rejects.toBeInstanceOf(HerdrNotOwnedError);
    expect([...h.closedTabs, ...h.closedPanes, ...h.forgotten]).toEqual([]);
  });

  it('no agent at the pane any more, or no entry: gone, nothing closed', async () => {
    const left = harness({ entry: agentOf('codex'), fresh: 'gone' });
    await expect(closeAgentForProject(left.port, KEY, scope('codex'))).rejects.toBeInstanceOf(HerdrGoneError);
    const none = harness({});
    await expect(closeAgentForProject(none.port, KEY, scope('codex'))).rejects.toBeInstanceOf(HerdrGoneError);
    expect([...left.closedTabs, ...left.closedPanes, ...none.closedTabs, ...none.closedPanes]).toEqual([]);
  });
});

describe('Close Project: the fresh reads through the herdr client', () => {
  /** The real client over a socket that answers every `agent.get` with `agent`. */
  const answering = (agent: Record<string, unknown>): ProjectClosePort['client'] => createHerdrClient({
    request: () => Promise.resolve({ type: 'agent_info', agent }),
  });
  const pane = { agent_status: 'blocked', cwd: PROJECT, pane_id: KEY, tab_id: 'w1:t1' };

  it('a Claude start whose session herdr does not report yet (trust dialog) closes, not taken for gone', async () => {
    const h = harness({ entry: agentOf('claude') });
    const client = answering({ ...pane, agent: 'claude', agent_session: null });
    await closeAgentForProject({ ...h.port, client }, KEY, scope('claude'));
    expect(h.closedTabs).toEqual(['w1:t1']);
    expect(h.forgotten).toEqual([KEY]);
  });

  it('a pane with no agent at all is still gone, nothing closed', async () => {
    const h = harness({ entry: agentOf('claude') });
    const client = answering({ ...pane, agent: null, agent_session: null, agent_status: 'unknown' });
    const closing = closeAgentForProject({ ...h.port, client }, KEY, scope('claude'));
    await expect(closing).rejects.toBeInstanceOf(HerdrGoneError);
    expect([...h.closedTabs, ...h.closedPanes]).toEqual([]);
  });
});
