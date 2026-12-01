/**
 * Close Project (`POST /api/projects/close`): ends every session card and every Rarog terminal of one project, then
 * takes its key off the open projects. Every refusal but one stands before the first close: a key the store could not
 * take off its file answers 500 after the closes and stays open. A Claude card closes through the manager's close with
 * the project scope, a card of a state-only engine (Codex, agy) through the supervisor's checked close, and a card that
 * runs in a Rarog terminal with that terminal; a second sweep takes what started meanwhile. The key leaves the store
 * only when nothing of the project is left, and the module resolves only directories the server already holds
 * (sessions, terminals, panes), never the key the client sent.
 */
import type { SessionSummary } from '@rarog/shared';
import {
  PROJECT_CLOSE_HERDR_UNAVAILABLE_ERROR, PROJECT_CLOSE_LAUNCH_OFF_ERROR, PROJECT_CLOSE_SEND_OFF_ERROR,
  PROJECT_CLOSE_TERMS_NOT_READY_ERROR, PROJECT_CLOSING_ERROR, PROJECT_RESTARTING_ERROR,
} from '@rarog/shared/rest';
import type { ProjectCloseResponse } from '@rarog/shared/rest';
import { type OwnText, say } from '@rarog/shared/sentences';
import { isStateOnlyEngine } from '../herdr/engines.ts';
import type { HerdrProjectScope, HerdrSupervisor } from '../herdr/types.ts';
import type { ProjectResolver } from '../project-root.ts';
import { projectIdOf, trimTrailingSlash } from './key.ts';
import { type OpenProjectsObserver, opensProject } from './observer.ts';
import type { OpenProjectStore } from './store.ts';

/** How long a close waits for the terminals' start adoption before it refuses with `terms-not-ready`. */
export const PROJECT_CLOSE_TERMS_READY_MS = 5_000;

/** How long a close waits for closed cards to leave the session list (a pane's `gone` comes from herdr). */
export const PROJECT_CLOSE_GONE_WAIT_MS = 5_000;

/** What the close reads and calls of the session manager. */
export interface ClosableSessions {
  list(): SessionSummary[];
  close(id: string, opts: { closePanel: true; project: HerdrProjectScope }): Promise<void>;
  isRestarting(id: string): boolean;
  /** The herdr key of the live pane the card owns; `undefined` for a card without one. */
  herdrKeyOf(id: string): string | undefined;
}

/** What the close reads and calls of the Rarog terminals (`TermFeature`). */
export interface ClosableTerminals {
  list(): readonly { readonly id: string; readonly cwd: string }[];
  /** `true` = no pane carries the terminal any more. */
  closeAndWait(id: string): Promise<boolean>;
  adoptedWithin(ms: number): Promise<boolean>;
}

export interface ProjectCloserOptions {
  readonly store: Pick<OpenProjectStore, 'identityOf' | 'setClosing' | 'remove'>;
  readonly observer: Pick<OpenProjectsObserver, 'settled'>;
  readonly resolver: ProjectResolver;
  readonly sessions: ClosableSessions;
  /** The herdr supervisor; `null` = no herdr integration, and every close refuses. */
  readonly supervisor: Pick<HerdrSupervisor, 'status' | 'closeForProject'> | null;
  /** The Rarog terminals; `null` = no terminal feature, and terminals are skipped. */
  readonly terminals: ClosableTerminals | null;
  /** `RAROG_HERDR_SEND` and `RAROG_HERDR_LAUNCH`; `null` in the demo, whose panes are a mock. */
  readonly killswitches: { readonly send: boolean; readonly launch: boolean } | null;
  /** The work-area test the observer asks for a state-only engine's session (`opensProject`). */
  readonly inWorkArea?: (cwd: string) => boolean;
  /** One line per close and per failed item; no path, no content. */
  readonly log: (line: string) => void;
  readonly termsReadyMs?: number;
  readonly goneWaitMs?: number;
  readonly pollMs?: number;
}

/**
 * The answer of a close: the route's 200 body, or a refusal before anything closed; a 500 comes after the closes, when
 * the store could not write the key's removal and the project stays open.
 */
export type ProjectCloseOutcome =
  | { readonly ok: true; readonly answer: ProjectCloseResponse }
  | { readonly ok: false; readonly status: 400 | 409 | 500; readonly error: string; readonly sentence: OwnText };

export interface ProjectCloser {
  close(key: string): Promise<ProjectCloseOutcome>;
}

const refuse = (
  status: 400 | 409 | 500, error: string, sentence: OwnText,
): ProjectCloseOutcome => ({ ok: false, status, error, sentence });

/** An attempted card: `waiting` = it should leave the list soon, `failed` = its close did not go through. */
type CardAttempt = 'waiting' | 'failed';

/** One close run: what it attempted, so the second sweep and the count see each item once. */
interface Run {
  readonly cards: Map<string, CardAttempt>;
  /** Terminal id → whether its pane is gone. */
  readonly terminals: Map<string, boolean>;
  /** Terminal id → the card that ran in it (closed with the terminal, counted as that card). */
  readonly hosted: Map<string, string>;
}

/** An error's code for a log line; no message, which may carry a path. */
function codeOf(err: unknown): string {
  const code = (err as { code?: unknown } | null)?.code;
  return typeof code === 'string' ? code : 'error';
}

class Closer implements ProjectCloser {
  readonly #opts: ProjectCloserOptions;
  /** Keys whose close runs now; taken before the first `await`, so two requests cannot both pass. */
  readonly #running = new Set<string>();

  constructor(opts: ProjectCloserOptions) {
    this.#opts = opts;
  }

  async close(rawKey: string): Promise<ProjectCloseOutcome> {
    const { supervisor, killswitches, store, terminals } = this.#opts;
    const status = supervisor?.status();
    if (supervisor === null || status?.available !== true) {
      return refuse(409, PROJECT_CLOSE_HERDR_UNAVAILABLE_ERROR, say('project.herdr-unavailable'));
    }
    if (killswitches !== null) {
      if (!killswitches.send || status.readOnly) return refuse(400, PROJECT_CLOSE_SEND_OFF_ERROR, say('project.send-off'));
      if (!killswitches.launch) return refuse(400, PROJECT_CLOSE_LAUNCH_OFF_ERROR, say('project.launch-off'));
    }
    const key = trimTrailingSlash(rawKey);
    if (this.#running.has(key)) return refuse(409, PROJECT_CLOSING_ERROR, say('project.closing'));
    this.#running.add(key);
    let marked = false;
    try {
      const belongs = this.#membership(key, store.identityOf(key));
      const sessions = await this.#sessionsOf(belongs);
      if (sessions.some((summary) => this.#opts.sessions.isRestarting(summary.id))) {
        return refuse(409, PROJECT_RESTARTING_ERROR, say('project.restarting'));
      }
      if (terminals !== null && !(await terminals.adoptedWithin(this.#opts.termsReadyMs ?? PROJECT_CLOSE_TERMS_READY_MS))) {
        return refuse(409, PROJECT_CLOSE_TERMS_NOT_READY_ERROR, say('project.terms-not-ready'));
      }
      marked = store.setClosing(key, true);
      const run: Run = { cards: new Map(), terminals: new Map(), hosted: new Map() };
      const scope = (engine: HerdrProjectScope['engine']): HerdrProjectScope => ({ engine, belongs });
      // The second sweep takes the sessions and terminals that appeared while the first one ran.
      await this.#sweep(run, belongs, scope);
      await this.#sweep(run, belongs, scope);
      await this.#waitGone(run);
      let answer = await this.#answer(run, belongs);
      if (answer.left.length === 0) {
        // A summary of a closed card may still be resolving and would open the key again after its removal.
        await this.#opts.observer.settled();
        // A session or terminal of the project that came up meanwhile keeps the key: the answer is counted again.
        answer = await this.#answer(run, belongs);
      }
      this.#opts.log(`projects: close ended, ${String(answer.closed.sessions)} session(s) and `
        + `${String(answer.closed.terminals)} terminal(s) closed, ${String(answer.left.length)} left`);
      // A removal the file does not hold keeps the key; `finally` takes its closing mark off.
      if (answer.left.length === 0 && (await store.remove(key)) === 'not-written') {
        this.#opts.log('projects: the closed project stays open, its removal was not written');
        return refuse(500, 'internal', say('rest.internal'));
      }
      return { ok: true, answer };
    } finally {
      this.#running.delete(key);
      if (marked) store.setClosing(key, false);
    }
  }

  /**
   * Whether a directory belongs to the project of `key`: its project has the stored identity, or, for a key off the
   * list, the same key. One answer per directory for the whole run.
   */
  #membership(key: string, identity: string | undefined): (cwd: string) => Promise<boolean> {
    const known = new Map<string, Promise<boolean>>();
    return (cwd) => {
      let answer = known.get(cwd);
      if (answer === undefined) {
        answer = this.#opts.resolver.resolve(cwd).then((resolution) => {
          const project = projectIdOf(resolution, cwd);
          return project !== null && (identity === undefined ? project.key === key : project.identity === identity);
        }, () => false);
        known.set(cwd, answer);
      }
      return answer;
    };
  }

  /** The cards of the project now: every card that would open it (`opensProject`) in a directory of it. */
  async #sessionsOf(belongs: (cwd: string) => Promise<boolean>): Promise<SessionSummary[]> {
    const candidates = this.#opts.sessions.list().filter((summary) => opensProject(summary, this.#opts.inWorkArea));
    const verdicts = await Promise.all(candidates.map(async (summary) => await belongs(summary.cwd)));
    return candidates.filter((_summary, i) => verdicts[i] === true);
  }

  /** The Rarog terminals of the project now. */
  async #terminalsOf(belongs: (cwd: string) => Promise<boolean>): Promise<{ id: string; cwd: string }[]> {
    const all = this.#opts.terminals?.list() ?? [];
    const verdicts = await Promise.all(all.map(async (entry) => await belongs(entry.cwd)));
    return all.filter((_entry, i) => verdicts[i] === true).map(({ id, cwd }) => ({ id, cwd }));
  }

  /**
   * One sweep over what the project holds now and the run has not attempted: cards first, then terminals, one at a
   * time, because every close checks its pane with a fresh read right before its write.
   */
  async #sweep(
    run: Run, belongs: (cwd: string) => Promise<boolean>, scope: (engine: HerdrProjectScope['engine']) => HerdrProjectScope,
  ): Promise<void> {
    const terms = await this.#terminalsOf(belongs);
    const termIds = new Set(terms.map((entry) => entry.id));
    for (const summary of await this.#sessionsOf(belongs)) {
      if (run.cards.has(summary.id)) continue;
      const termId = summary.termId;
      if (termId !== undefined && run.terminals.has(termId)) {
        run.hosted.set(termId, summary.id);
        run.cards.set(summary.id, run.terminals.get(termId) === true ? 'waiting' : 'failed');
        continue;
      }
      if (termId !== undefined && termIds.has(termId)) {
        run.hosted.set(termId, summary.id);
        continue;
      }
      run.cards.set(summary.id, await this.#closeCard(summary, scope(summary.engine ?? 'claude')));
    }
    for (const entry of terms) {
      if (run.terminals.has(entry.id)) continue;
      const gone = await this.#closeTerminal(entry.id);
      run.terminals.set(entry.id, gone);
      const card = run.hosted.get(entry.id);
      if (card !== undefined) run.cards.set(card, gone ? 'waiting' : 'failed');
    }
  }

  async #closeCard(summary: SessionSummary, scope: HerdrProjectScope): Promise<CardAttempt> {
    const { sessions, supervisor } = this.#opts;
    try {
      if (isStateOnlyEngine(summary.engine)) {
        const key = sessions.herdrKeyOf(summary.id);
        // A card without a live pane leaves with the pane's `gone`; there is nothing to close.
        if (key === undefined) return 'waiting';
        if (supervisor?.closeForProject === undefined) return 'failed';
        await supervisor.closeForProject(key, scope);
      } else {
        await sessions.close(summary.id, { closePanel: true, project: scope });
      }
      return 'waiting';
    } catch (err) {
      // The pane is gone already (closed in herdr or from another device): the card leaves with its `gone`.
      if (codeOf(err) === 'herdr-gone') return 'waiting';
      this.#opts.log(`projects: close of session ${summary.id} failed (${codeOf(err)})`);
      return 'failed';
    }
  }

  async #closeTerminal(id: string): Promise<boolean> {
    try {
      const gone = (await this.#opts.terminals?.closeAndWait(id)) === true;
      if (!gone) this.#opts.log(`projects: terminal ${id} outlived its close`);
      return gone;
    } catch (err) {
      this.#opts.log(`projects: close of terminal ${id} failed (${codeOf(err)})`);
      return false;
    }
  }

  /** Waits, within a bound, until every card whose close went through has left the session list. */
  async #waitGone(run: Run): Promise<void> {
    const waiting = [...run.cards].filter(([, attempt]) => attempt === 'waiting').map(([id]) => id);
    const deadline = Date.now() + (this.#opts.goneWaitMs ?? PROJECT_CLOSE_GONE_WAIT_MS);
    for (;;) {
      const listed = new Set(this.#opts.sessions.list().map((summary) => summary.id));
      if (!waiting.some((id) => listed.has(id)) || Date.now() >= deadline) return;
      await new Promise<void>((resolve) => { setTimeout(resolve, this.#opts.pollMs ?? 100); });
    }
  }

  /**
   * The answer after the sweeps: an attempted card no longer listed is closed, a card still listed or a card of the
   * project nobody attempted is left; a terminal counts unless a card ran in it, which counts instead. A terminal
   * still alive is left by the card that ran in it while that card is left, and by its own id once the card is gone.
   */
  async #answer(run: Run, belongs: (cwd: string) => Promise<boolean>): Promise<ProjectCloseResponse> {
    const listed = new Set(this.#opts.sessions.list().map((summary) => summary.id));
    const leftCards = new Set([
      ...[...run.cards.keys()].filter((id) => listed.has(id)),
      ...(await this.#sessionsOf(belongs)).map((summary) => summary.id),
    ]);
    const hostedTerms = new Set(run.hosted.keys());
    const leftByCard = new Set([...run.hosted].filter(([, card]) => leftCards.has(card)).map(([id]) => id));
    const leftTerms = new Set([
      ...[...run.terminals].filter(([id, gone]) => !gone && !leftByCard.has(id)).map(([id]) => id),
      ...(await this.#terminalsOf(belongs)).map((entry) => entry.id).filter((id) => !leftByCard.has(id)),
    ]);
    return {
      closed: {
        sessions: [...run.cards.keys()].filter((id) => !listed.has(id)).length,
        terminals: [...run.terminals].filter(([id, gone]) => gone && !hostedTerms.has(id)).length,
      },
      left: [...leftCards, ...leftTerms].map((id) => ({ id, reason: 'failed' as const })),
    };
  }
}

/** The project closer over the store, the observer, the sessions, the supervisor and the terminals. */
export function createProjectCloser(opts: ProjectCloserOptions): ProjectCloser {
  return new Closer(opts);
}
