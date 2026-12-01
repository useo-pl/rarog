/**
 * The contract between the PR status tracker and a GitHub source: a PR reference parsed from its address, the result
 * of one read (state, title, review and facts per address, the `gh` login), and the fixed-map source used where no
 * process may start (demo, review mode, frame producer).
 *
 * Nothing here starts a process or touches the disk; `gh.ts` is the only source that does.
 */
import type { PullRequestReview, PullRequestState } from '@rarog/shared';
import { PR_URL } from '../herdr/background/pull-requests.ts';

/** One PR as the source asks about it; `url` is the key of the state map and of the facts memory. */
export interface PrRef {
  readonly url: string;
  readonly owner: string;
  readonly repo: string;
  readonly number: number;
}

/**
 * Why a whole read gave no answers. `missing-gh` turns the status off until restart, `rate-limited` pauses until
 * `resetAt`, every other failure pauses for the fixed failure pause.
 */
export type PrReadFailure = 'missing-gh' | 'not-logged-in' | 'timeout' | 'output-cap' | 'error' | 'rate-limited';

/**
 * What one answer says about the author and the creation time of one PR:
 * - `found`: both present, and the answer carries the `gh` login;
 * - `missing`: GitHub says the PR or its repository does not exist for this login (it does not tell the two apart);
 * - `error`: anything else (another error on the alias, incomplete facts, an answer without the `gh` login).
 */
export type PrFactsRead =
  | { readonly kind: 'found'; readonly author: string; readonly createdAtMs: number }
  | { readonly kind: 'missing' }
  | { readonly kind: 'error' };

export type PrReadResult =
  | {
    readonly ok: true;
    /** Every asked URL: its state, or `null` for no state (PR not found, unknown value). */
    readonly states: ReadonlyMap<string, PullRequestState | null>;
    /** The asked URLs whose answer had a title, sanitised (`prTitle` in `gh.ts`). */
    readonly titles: ReadonlyMap<string, string>;
    /**
     * The asked URLs whose answer had a review (`reviewOf` in `gh.ts`); an asked URL missing here has none. Reviewer
     * logins never get here.
     */
    readonly reviews: ReadonlyMap<string, PullRequestReview>;
    /** Every asked URL: author and creation time, or why not. */
    readonly facts: ReadonlyMap<string, PrFactsRead>;
    /** The login of the `gh` account (`viewer.login`), `null` when the answer has none. Never logged or sent. */
    readonly viewer: string | null;
    /** Present when GitHub said no points are left: pause until `resetAt` (epoch ms, `null` = unknown). */
    readonly limitReached?: { readonly resetAt: number | null };
  }
  | { readonly ok: false; readonly failure: Exclude<PrReadFailure, 'rate-limited'> }
  | { readonly ok: false; readonly failure: 'rate-limited'; readonly resetAt: number | null };

/** Where answers come from. `read` never rejects; a call that cannot finish answers with a failure. */
export interface PrStateSource {
  read(prs: readonly PrRef[], signal?: AbortSignal): Promise<PrReadResult>;
}

/**
 * The PR behind an address, or `null` for any other shape (never asked about). The grammar is the one of the reader
 * of conversation files (`PR_URL` in `herdr/background/pull-requests.ts`), the addresses the server sends: the number
 * has at most 9 digits, so it always fits GraphQL `Int` and one bad address cannot fail the whole batched query.
 */
export function parsePrUrl(url: string): PrRef | null {
  const match = PR_URL.exec(url);
  if (match === null) return null;
  const [, owner = '', repo = '', number = ''] = match;
  return { url, owner, repo, number: Number(number) };
}

/** One PR of a fixed source: what GitHub would answer about it. */
export interface FixedPullRequest {
  readonly author: string;
  readonly createdAtMs: number;
  /** Missing = no state. */
  readonly state?: PullRequestState;
  readonly title?: string;
  /** Missing = no review. */
  readonly review?: PullRequestReview;
}

/** Everything a fixed source answers: the `gh` login and the PRs it knows. */
export interface FixedGitHub {
  /** `null` answers like GitHub without `viewer.login`: states and titles, but no facts. */
  readonly viewer: string | null;
  readonly prs: ReadonlyMap<string, FixedPullRequest>;
}

/** A source that answers from a fixed map and never starts a process. URLs outside the map are `missing`. */
export function createFixedPrStateSource(github: FixedGitHub): PrStateSource {
  return {
    read: (prs) => {
      const states = new Map<string, PullRequestState | null>();
      const titles = new Map<string, string>();
      const reviews = new Map<string, PullRequestReview>();
      const facts = new Map<string, PrFactsRead>();
      for (const { url } of prs) {
        const pr = github.prs.get(url);
        states.set(url, pr?.state ?? null);
        if (pr?.title !== undefined) titles.set(url, pr.title);
        if (pr?.review !== undefined) reviews.set(url, pr.review);
        if (pr === undefined) facts.set(url, { kind: 'missing' });
        else if (github.viewer === null) facts.set(url, { kind: 'error' });
        else facts.set(url, { kind: 'found', author: pr.author, createdAtMs: pr.createdAtMs });
      }
      return Promise.resolve({ ok: true, states, titles, reviews, facts, viewer: github.viewer });
    },
  };
}
