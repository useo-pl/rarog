/**
 * The waiting episode of the live dialog card (`docs/dialogs.md`, "Live dialog card", "Log"): it opens when the live
 * card module sees the pane wait, under a random key `le:<12 hex>`, and ends when the waiting ends or another block,
 * registry episode or start dialog opens the next one. An episode in which no live card stood writes one `live-none`
 * audit line at its end: the last reason the module gave no card (`scope-changed` with the facts it opened with when it
 * ended before any), how long the episode lasted and the shape of the last screen read in it. No read, no timer, no
 * decision: the module (`live-dialog.ts`) tells it what it saw.
 */
import { randomBytes } from 'node:crypto';
import type { CliDialogClass } from '@rarog/shared';
import type { AuditCaseShape } from '../../herdr/audit.ts';
import { LIVE_EPISODE_PREFIX, liveScreenShape } from '../../herdr/dialogs/live/none.ts';
import type { LiveNoneWhy, LiveScreenShape, OwnKind, OwnProof } from '../../herdr/dialogs/live/none.ts';

/** Fields of a `live-none` audit line. */
export type LiveNoneFields = Required<Pick<AuditCaseShape, 'liveEpisode' | 'liveNoneWhy' | 'liveNoneMs'>>
  & Pick<AuditCaseShape, 'engineSessionId' | 'liveCursor' | 'liveFooter' | 'liveNumbered' | 'livePrompt' | 'ownKind'
    | 'ownProof'>
  & { readonly cliDialog?: CliDialogClass };

/** The card with buttons that stood in place of the live card, as the line carries it. */
export interface OwnNote {
  readonly kind: OwnKind;
  readonly proof: OwnProof;
}

/** What the line says about the pane: the class (`null` = none) and the engine session (`''` = none). */
export interface EpisodeFacts {
  readonly cliDialog: CliDialogClass | null;
  readonly engineSessionId: string;
}

/** One look without a live card: why, and the facts of the moment. */
export interface NoneNote extends EpisodeFacts {
  readonly why: LiveNoneWhy;
  readonly own?: OwnNote;
}

interface Open {
  readonly key: string;
  readonly id: string;
  readonly at: number;
  /** The facts when the episode opened. */
  readonly facts: EpisodeFacts;
  stood: boolean;
  note: NoneNote | null;
  shape: LiveScreenShape | null;
}

export class LiveEpisode {
  readonly #now: () => number;
  readonly #newId: () => string;
  readonly #write: (fields: LiveNoneFields) => void;
  #open: Open | null = null;

  constructor(now: () => number, write: (fields: LiveNoneFields) => void, newId?: () => string) {
    this.#now = now;
    this.#write = write;
    this.#newId = newId ?? (() => `${LIVE_EPISODE_PREFIX}${randomBytes(6).toString('hex')}`);
  }

  /**
   * The pane waits under `key` (the block, the registry episode and the start dialog): the open episode when it has
   * that key, else the open one ends and a new one opens with `facts`.
   */
  enter(key: string, facts: EpisodeFacts): void {
    if (this.#open?.key === key) return;
    this.end();
    this.#open = { key, id: this.#newId(), at: this.#now(), facts, stood: false, note: null, shape: null };
  }

  /** The key of the open episode; `null` = none. */
  id(): string | null {
    return this.#open?.id ?? null;
  }

  /** A screen the module read in the episode: its shape goes into the line. */
  read(screen: string): void {
    if (this.#open === null || this.#open.stood) return;
    this.#open.shape = liveScreenShape(screen);
  }

  /** One look gave no live card; the last one is the line's. */
  none(note: NoneNote): void {
    if (this.#open !== null) this.#open.note = note;
  }

  /** A live card stood in the episode: it writes no line. */
  stood(): void {
    if (this.#open !== null) this.#open.stood = true;
  }

  /** Episode `id` ends now with `note` when it is still the open one; another episode, or none, stays as it is. */
  close(id: string | null, note: NoneNote): void {
    if (id === null || this.#open?.id !== id) return;
    this.none(note);
    this.end();
  }

  /**
   * The waiting ended: the `live-none` line when no live card stood. An episode that ends before any reason (the
   * waiting ended or the driver was detached during its first read) gives `scope-changed` with the facts it opened
   * with.
   */
  end(): void {
    const open = this.#open;
    this.#open = null;
    if (open === null || open.stood) return;
    const { shape } = open;
    const note: NoneNote = open.note ?? { why: 'scope-changed', ...open.facts };
    this.#write({
      liveEpisode: open.id, liveNoneWhy: note.why, liveNoneMs: Math.max(0, this.#now() - open.at),
      ...(note.engineSessionId === '' ? {} : { engineSessionId: note.engineSessionId }),
      ...(note.cliDialog === null ? {} : { cliDialog: note.cliDialog }),
      ...(shape === null ? {} : {
        liveCursor: shape.cursor, liveFooter: shape.footer, liveNumbered: shape.numbered, livePrompt: shape.prompt,
      }),
      ...(note.own === undefined ? {} : { ownKind: note.own.kind, ownProof: note.own.proof }),
    });
  }
}
