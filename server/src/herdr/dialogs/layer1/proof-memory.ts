/**
 * Proof memory of the consent cycle (layer 1): per key slot, the read the current verdict came from (a top, hidden or
 * channel proof) and its time, the proof log's misses, its last line and the unknown-top dump mark; per session, the
 * newest registry status without `waiting: permission`. Plain state without rules: `cycle.ts` and its proof log
 * (`proof-log.ts`) decide when to write, check and clear, and pass slots and session ids in as opaque strings.
 */
import type { ConsentProofRule } from './contract.ts';
import type { ConsentScreenRead, MatchTop, TopScreen } from './top.ts';

/**
 * Odczyt ekranu, z którego obserwacja wzięła sygnał (`observe.ts`): chwila, termin i wejście dowodu „dialog stoi”.
 * Jeden obiekt na obserwację: cykl pamięta przy nim zwycięzcę wierzchu dla wersji puli.
 */
export interface ConsentObserved {
  /** Chwila rozpoczęcia odczytu ekranu albo, bez odczytu, chwila obserwacji (ms epoki). */
  readonly at: number;
  /**
   * Termin dowodu: rozpoczęcie odczytu + `CONSENT_PROOF_TTL_MS`; `null` = obserwacja bez dowodu (bez ekranu albo
   * z niekompletnym odczytem zrzutów).
   */
  readonly until: number | null;
  /** Odczyt ekranu dowodu; `null` = obserwacja bez dowodu. */
  readonly screen: ConsentScreenRead | null;
  /** Dopasowanie zrzutu do wierzchu (`matchTop` z `top.ts` albo szew obserwacji). */
  readonly matchTop: MatchTop;
  /**
   * Odczyt faktów dowodu ukrytego tej obserwacji (5.6): wejście sygnału `hidden`. Brak albo `null` =
   * obserwacja bez dowodu ukrytego (kanał zamknięty dla subagentów, niekompletny odczyt zrzutów albo znaczników).
   */
  readonly hidden?: ConsentHiddenRead | null;
  /**
   * Odczyt rejestru CLI tej obserwacji przy regule `channel`: wejście sygnału `channel`, z terminem od chwili
   * odczytu rejestru. Brak albo `null` = obserwacja bez dowodu z kanału (reguła `screen`, rejestr nieznany).
   */
  readonly channel?: ConsentChannelRead | null;
  /**
   * Linia logu dowodu: dlaczego obserwacja jest bez ekranu dowodu (`no-screen` bez odczytu ekranu, `scan-incomplete`
   * przy niekompletnym odczycie zrzutów albo znaczników); brak pola = `no-screen`.
   */
  readonly unread?: 'no-screen' | 'scan-incomplete';
  /** Linia logu dowodu: wierzch ekranu (`topScreen` z `top.ts`); brak przy szwie dopasowania. */
  readonly screenTop?: (screenText: string) => TopScreen;
}

/** Odczyt faktów dowodu ukrytego jednej obserwacji (`observe.ts`): chwila i termin. */
export interface ConsentHiddenRead {
  /** Chwila rozpoczęcia najstarszego odczytu faktów, z których reguła wzięła sygnał (ms epoki). */
  readonly at: number;
  /** Termin dowodu: `at` + `CONSENT_PROOF_TTL_MS`. */
  readonly until: number;
  /**
   * The rule each request's proof was taken under, per dump key (`consentHiddenKeyRule` of the observation's
   * subagents' rule: an MCP tool takes `screen` also under `channel`). A proof taken under `channel` holds only while
   * the session's subagents' rule stays `channel` (`proofRules`); a key without an entry holds as observed.
   */
  readonly keyRules?: ReadonlyMap<string, ConsentProofRule>;
}

/**
 * Odczyt rejestru CLI, z którego obserwacja wzięła dowód z kanału (`observe.ts`, reguła `channel`): chwila i termin.
 */
export interface ConsentChannelRead {
  /** Chwila odczytu rejestru CLI (ms epoki). */
  readonly at: number;
  /** Termin dowodu: `at` + `REGISTRY_MAX_AGE_MS` (rejestr świeży). */
  readonly until: number;
}

/** The proof a read leaves for a `pending` card, by kind ({@link ConsentProofMemory.noteRead}). */
export type ConsentProofRead =
  | { readonly kind: 'top'; readonly read: ConsentObserved }
  | { readonly kind: 'hidden'; readonly read: ConsentHiddenRead }
  | { readonly kind: 'channel'; readonly read: ConsentChannelRead };

/** Slots with an entry in the proof memory ({@link ConsentProofMemory.diagnosticSlots}). */
export interface ConsentProofMemorySlots {
  /** Top proofs first, then hidden proofs, then channel proofs. */
  readonly proofs: readonly string[];
  readonly seenAt: readonly string[];
  readonly misses: readonly string[];
  readonly proofNotes: readonly string[];
}

export interface ConsentProofMemory {
  /** Read time of the key's current verdict; `undefined` = none. */
  seenAtOf(slot: string): number | undefined;
  /** The stored screen read itself, not a copy: the cycle keeps its top check per read object. */
  topProof(slot: string): ConsentObserved | undefined;
  hiddenProof(slot: string): ConsentHiddenRead | undefined;
  channelProof(slot: string): ConsentChannelRead | undefined;
  /**
   * An observation's read becomes the key's current one: its time is kept, all three proofs are cleared, then `proof`
   * is set when given (`null` = the card is not `pending`). Clearing first keeps one proof per slot at most; the read
   * is kept itself, not copied.
   */
  noteRead(slot: string, at: number, proof: ConsentProofRead | null): void;
  /** The card left `pending`: its proofs and proof misses go; the read time, log line and dump mark stay. */
  leavePending(slot: string): void;
  /** A final card after publishing: every entry of the slot goes. */
  dropContent(slot: string): void;
  proofMissesOf(slot: string): readonly string[] | undefined;
  noteProofMisses(slot: string, parts: readonly string[]): void;
  proofNoteOf(slot: string): string | undefined;
  noteProofLine(slot: string, line: string): void;
  dropProofNote(slot: string): void;
  topDumpedOf(slot: string): boolean;
  markTopDumped(slot: string): void;
  registryNotWaitingAtOf(sessionId: string): number | undefined;
  /** Writes the status time as given; the cycle compares first and calls this before its first `await`. */
  setRegistryNotWaitingAt(sessionId: string, at: number): void;
  forgetSession(sessionId: string): void;
  /** Diagnostics for tests (`ConsentCycle.diagnosticMemory`): every slot with an entry, per collection. */
  diagnosticSlots(): ConsentProofMemorySlots;
}

export function createConsentProofMemory(): ConsentProofMemory {
  /**
   * Chwila odczytu, z którego wziął się bieżący werdykt klucza: ekranu (`ConsentObserved.at`) albo, przy dowodzie
   * ukrytym, faktów ({@link ConsentHiddenRead.at}).
   */
  const seenAt = new Map<string, number>();
  /**
   * Odczyt ekranu, z którego wziął się bieżący werdykt karty `pending` (termin i wejście dowodu z wierzchu); brak wpisu
   * tu, w {@link hiddenProofs} i w {@link channelProofs} = dowód nie obowiązuje (W-d; obserwacja bez `observed`). Karta
   * po wyjściu z `pending` wpisu nie trzyma.
   */
  const proofs = new Map<string, ConsentObserved>();
  /**
   * Odczyt faktów dowodu ukrytego, z którego wziął się bieżący werdykt karty `pending` (sygnał `hidden`, 5.6).
   * Klucz ma wpis najwyżej w jednej z map dowodu. Karta po wyjściu z `pending` wpisu nie trzyma.
   */
  const hiddenProofs = new Map<string, ConsentHiddenRead>();
  /**
   * Odczyt rejestru CLI, z którego wziął się bieżący werdykt karty `pending` z dowodem z kanału (sygnał `channel`).
   * Klucz ma wpis najwyżej w jednej z map dowodu. Karta po wyjściu z `pending` wpisu nie trzyma.
   */
  const channelProofs = new Map<string, ConsentChannelRead>();
  /**
   * Chwila odczytu najnowszego statusu rejestru CLI sesji bez `waiting: permission` przyjętego przez driver
   * (`cycle.ts`: `noteRegistryNotWaiting`); dowód z kanału z odczytu nie późniejszego nie obowiązuje. The per-session
   * entry (a number, no content) stays until the process ends or the session is forgotten (`cycle.ts`:
   * `forgetSession`).
   */
  const registryNotWaitingAt = new Map<string, number>();
  /**
   * Człony dowodu, które odpadły w obserwacji bieżącego werdyktu karty `pending` bez dowodu (wierzch z kroku kolejki,
   * rejestr i dowód własny z obserwacji), jako części linii logu (`proof-log.ts`: `noteProof`).
   */
  const misses = new Map<string, readonly string[]>();
  /** Ostatnia linia logu dowodu karty `pending`: zestaw powodów braku albo `PROOF_OK` (`proof-log.ts`). */
  const proofNotes = new Map<string, string>();
  /** Karty, których ekran z nieznanym elementem wierzchu poszedł już do zrzutu (`proof-log.ts`: `dumpUnknownTop`). */
  const topDumped = new Set<string>();
  return {
    seenAtOf: (slot) => seenAt.get(slot),
    topProof: (slot) => proofs.get(slot),
    hiddenProof: (slot) => hiddenProofs.get(slot),
    channelProof: (slot) => channelProofs.get(slot),
    noteRead: (slot, at, proof) => {
      seenAt.set(slot, at);
      proofs.delete(slot);
      hiddenProofs.delete(slot);
      channelProofs.delete(slot);
      if (proof === null) return;
      if (proof.kind === 'hidden') hiddenProofs.set(slot, proof.read);
      else if (proof.kind === 'channel') channelProofs.set(slot, proof.read);
      else proofs.set(slot, proof.read);
    },
    leavePending: (slot) => {
      proofs.delete(slot);
      hiddenProofs.delete(slot);
      channelProofs.delete(slot);
      misses.delete(slot);
    },
    dropContent: (slot) => {
      proofs.delete(slot);
      hiddenProofs.delete(slot);
      channelProofs.delete(slot);
      misses.delete(slot);
      proofNotes.delete(slot);
      topDumped.delete(slot);
      seenAt.delete(slot);
    },
    proofMissesOf: (slot) => misses.get(slot),
    noteProofMisses: (slot, parts) => { misses.set(slot, parts); },
    proofNoteOf: (slot) => proofNotes.get(slot),
    noteProofLine: (slot, line) => { proofNotes.set(slot, line); },
    dropProofNote: (slot) => { proofNotes.delete(slot); },
    topDumpedOf: (slot) => topDumped.has(slot),
    markTopDumped: (slot) => { topDumped.add(slot); },
    registryNotWaitingAtOf: (sessionId) => registryNotWaitingAt.get(sessionId),
    setRegistryNotWaitingAt: (sessionId, at) => { registryNotWaitingAt.set(sessionId, at); },
    forgetSession: (sessionId) => { registryNotWaitingAt.delete(sessionId); },
    diagnosticSlots: () => ({
      proofs: [...proofs.keys(), ...hiddenProofs.keys(), ...channelProofs.keys()],
      seenAt: [...seenAt.keys()],
      misses: [...misses.keys()],
      proofNotes: [...proofNotes.keys()],
    }),
  };
}
