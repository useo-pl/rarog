/**
 * Proof log of the consent cycle (layer 1, diagnostics): the members of the "dialog stands" proof a main-thread
 * `pending` card without the approve button lost, one `server.log` line per set of members and one `ok` line when the
 * button comes back, and one dump per card of the screen read whose top element is unknown. It decides nothing:
 * the verdict, the proof checks and the button stay in `cycle.ts`, and its state lives in `proof-memory.ts`.
 * Description: `docs/dialogs.md`, "Channel cycle".
 */
import type { HookCallDump } from '../hook/contract.ts';
import type { RefusalDumper } from '../refusals.ts';
import type { ConsentCardVerdict } from './card.ts';
import type { ConsentCardView } from './cards.ts';
import { consentTopMissText, unknownTopOf } from './proof.ts';
import type { ConsentDialogSignal, ConsentProofFinding, ConsentTopCheck } from './proof.ts';
import type { ConsentChannelRead, ConsentObserved, ConsentProofMemory } from './proof-memory.ts';
import type { ConsentRecord } from './records.ts';
import type { TopScreen } from './top.ts';
import type { ConsentProofRules } from './version-gate.ts';

/** What the proof log needs from the cycle (`cycle.ts`): the proof memory, verdicts, dumps and the proof checks. */
export interface ConsentProofLogPort {
  /** The proof reads, the stored proof misses, the last log line and the dump mark per key slot. */
  readonly proofMemory: Pick<
    ConsentProofMemory,
    'topProof' | 'hiddenProof' | 'channelProof' | 'proofMissesOf' | 'proofNoteOf' | 'noteProofLine' | 'dropProofNote'
    | 'topDumpedOf' | 'markTopDumped'
  >;
  readonly verdicts: ReadonlyMap<string, ConsentCardVerdict>;
  readonly dumps: ReadonlyMap<string, HookCallDump>;
  slotOf(sessionId: string, key: string): string;
  /** The top check of a screen read for the session's pool now, with the same deadline and memory as the button. */
  topCheck(sessionId: string, observed: ConsentObserved): ConsentTopCheck;
  /** The proof-loss fact of a card as the approve button takes it; `unregistered` = no registration entry. */
  cardLostWhy(record: ConsentRecord): 'transcript-passed' | 'reattach' | 'before-reattach' | 'unregistered' | null;
  rulesNow(sessionId: string): ConsentProofRules;
  /** The registry read is not later than the session's newest status without `waiting: permission`. */
  superseded(sessionId: string, read: ConsentChannelRead): boolean;
  now(): number;
  log(line: string): void;
  /** The refusal dump writer for the screen of an unknown top element; absent = no dumps. */
  readonly dumpUnknownTop?: RefusalDumper;
}

export interface ConsentProofLog {
  /** The members one observation of a `pending` card's verdict lost; the cycle stores them with the read. */
  missesOf(
    sessionId: string, key: string, signal: ConsentDialogSignal, observed: ConsentObserved | undefined,
    finding: ConsentProofFinding | undefined,
  ): readonly string[];
  /** The proof log line of one published card view, and the dump that follows it. */
  noteProof(record: ConsentRecord, view: ConsentCardView): void;
}

/** Ostatnia linia logu dowodu klucza to „ok” (dowód odzyskany po linii „missing”). */
const PROOF_OK = 'ok';

export function createConsentProofLog(port: ConsentProofLogPort): ConsentProofLog {
  const { proofMemory, verdicts, dumps, slotOf, topCheck, cardLostWhy, rulesNow, superseded, now, log } = port;

  /** Człon wierzchu linii logu dowodu klucza dla odczytu ekranu `observed`; `null` = klucz jest zwycięzcą. */
  function topMiss(sessionId: string, key: string, observed: ConsentObserved): string | null {
    const check = topCheck(sessionId, observed);
    if (check.winner === key) return null;
    const screen: TopScreen | null = observed.screen === null || observed.screenTop === undefined
      ? null
      : observed.screenTop(observed.screen.text);
    return consentTopMissText(check, key, screen);
  }

  /**
   * Człony, które odpadły w obserwacji werdyktu karty `pending` (część linii logu dowodu): wierzch z kroku kolejki
   * klucza, potem rejestr i dowód własny z obserwacji (`finding`). Wierzch obserwacji inny niż klucz, a w kroku kolejki
   * klucz zwycięzcą = `top=changed` (pula zmieniła się między nimi). Bez `finding` i bez innego członu = sam sygnał.
   */
  function missesOf(
    sessionId: string, key: string, signal: ConsentDialogSignal, observed: ConsentObserved | undefined,
    finding: ConsentProofFinding | undefined,
  ): readonly string[] {
    if (signal === 'standing') return [];
    if (finding?.rule === 'channel') return channelMisses(sessionId, observed, finding);
    const parts: string[] = [];
    const top = observed === undefined ? null : topMiss(sessionId, key, observed);
    if (top !== null) parts.push(`top=${top}`);
    else if (finding !== undefined && !finding.top) parts.push('top=changed');
    if (finding === undefined) {
      if (parts.length === 0) parts.push(`signal=${signal}`);
      return parts;
    }
    if (finding.registry !== null) parts.push(`registry=${finding.registry}`);
    if (finding.own !== null) parts.push(`own=${finding.own}`);
    return parts;
  }

  /**
   * Człony linii logu dowodu karty z regułą `channel`: bez członu wierzchu. Rejestr z obserwacji, a gdy ten był
   * świeży: `registry=newer-not-waiting` przy odczycie nie późniejszym niż status sesji bez `waiting: permission`
   * (`cycle.ts`: `noteRegistryNotWaiting`), `registry=stale`, gdy termin odczytu minął przed krokiem kolejki klucza; potem
   * dowód własny. Bez członu (np. sam fakt utraty) linia ma tylko `lost=` albo `unexplained` ({@link proofMissOf}).
   */
  function channelMisses(
    sessionId: string, observed: ConsentObserved | undefined, finding: ConsentProofFinding,
  ): readonly string[] {
    const parts: string[] = [];
    const read = observed?.channel ?? null;
    if (finding.registry !== null) parts.push(`registry=${finding.registry}`);
    else if (read !== null && superseded(sessionId, read)) parts.push('registry=newer-not-waiting');
    else if (finding.own === null && (read === null || now() >= read.until)) parts.push('registry=stale');
    if (finding.own !== null) parts.push(`own=${finding.own}`);
    return parts;
  }

  /**
   * Linia logu dowodu karty wątku głównego w `pending` (diagnostyka): widok bez przycisku zgody z powodem
   * `no-proof` loguje `consent: proof of key <key> missing: <człony>` przy pierwszej publikacji bez dowodu i przy
   * każdej zmianie zestawu członów ({@link proofMissOf}), a widok z przyciskiem po takiej linii raz
   * `consent: proof of key <key> ok`. Ten sam zestaw drugi raz linii nie daje, więc takt obserwacji i przegląd plików
   * nie powtarzają jej. Karta poza `pending` zapomina ostatnią linię. Linia niesie klucz i nazwy członów z powodami
   * (wartości wyliczeniowe i liczby), nigdy treści ekranu, komendy ani ścieżki.
   */
  function noteProof(record: ConsentRecord, view: ConsentCardView): void {
    const slot = slotOf(record.sessionId, record.key);
    if (record.state !== 'pending' || record.agentId !== null) {
      proofMemory.dropProofNote(slot);
      return;
    }
    const noted = proofMemory.proofNoteOf(slot);
    if (view.unavailable !== 'no-proof') {
      if (view.canAllow && noted !== undefined && noted !== PROOF_OK) {
        proofMemory.noteProofLine(slot, PROOF_OK);
        log(`consent: proof of key ${record.key} ok`);
      }
      return;
    }
    const why = proofMissOf(record);
    if (why === noted) return;
    proofMemory.noteProofLine(slot, why);
    log(`consent: proof of key ${record.key} missing: ${why}`);
    dumpUnknownTop(record, why);
  }

  /**
   * Zrzut ekranu dowodu do `refusals/`, gdy człony linii logu dowodu mówią o nieznanym elemencie wierzchu
   * (`unknownTopOf`), raz na kartę. Człon wierzchu w obu drogach {@link proofMissOf} pochodzi z odczytu ekranu
   * w `proofs` (`proof-memory.ts`; obserwacja zapisuje go razem z członami), więc zrzut niesie ekran, z którego wziął
   * się człon. Błąd zapisywacza nie wychodzi poza diagnostykę.
   */
  function dumpUnknownTop(record: ConsentRecord, why: string): void {
    const write = port.dumpUnknownTop;
    const slot = slotOf(record.sessionId, record.key);
    const kind = unknownTopOf(why);
    if (write === undefined || kind === null || proofMemory.topDumpedOf(slot)) return;
    const proof = proofMemory.topProof(slot);
    if (proof?.screen === undefined || proof.screen === null) return;
    proofMemory.markTopDumped(slot);
    const dump = dumps.get(slot);
    try {
      write({
        reason: `top-${kind}`,
        toolName: record.toolName,
        key: record.key,
        proof: why,
        screen: proof.screen.text,
        hook: dump === undefined ? null : { toolName: dump.toolName, at: dump.at },
        jsonl: null,
        shape: { promptId: record.promptId },
        at: proof.at,
      });
    } catch {
      // Diagnostyka nie zmienia karty ani cyklu.
    }
  }

  /**
   * Człony dowodu, które odpadły dla karty `pending` bez dowodu, w kolejności `top=`, `registry=`, `own=`, `lost=`.
   * Werdykt bez dowodu: człony z jego obserwacji ({@link missesOf}). Werdykt z dowodem, który widok zabrał później:
   * reguła wątku głównego sesji zmieniona na `screen`, nowszy status rejestru bez `waiting: permission` albo termin
   * odczytu rejestru (dowód z kanału, `rule=screen`, `registry=newer-not-waiting`, `registry=stale`) albo wierzch
   * odczytu ekranu tego werdyktu teraz (termin, pula); werdykt bez wpisu dowodu = `proof=unread`. Fakt utraty
   * ({@link cardLostWhy}) zawsze teraz.
   */
  function proofMissOf(record: ConsentRecord): string {
    const slot = slotOf(record.sessionId, record.key);
    const parts: string[] = [];
    if (verdicts.get(slot)?.canAllow === true) {
      const channel = proofMemory.channelProof(slot);
      const proof = proofMemory.topProof(slot);
      if (channel !== undefined) {
        if (rulesNow(record.sessionId).main !== 'channel') parts.push('rule=screen');
        else if (superseded(record.sessionId, channel)) parts.push('registry=newer-not-waiting');
        else if (now() >= channel.until) parts.push('registry=stale');
      } else if (proof === undefined) {
        if (proofMemory.hiddenProof(slot) === undefined) parts.push('proof=unread');
      } else {
        const top = topMiss(record.sessionId, record.key, proof);
        if (top !== null) parts.push(`top=${top}`);
      }
    } else {
      parts.push(...(proofMemory.proofMissesOf(slot) ?? []));
    }
    const lost = cardLostWhy(record);
    if (lost !== null && lost !== 'unregistered') parts.push(`lost=${lost}`);
    if (dumps.get(slot)?.mcpEmptySuggestions === true) parts.push('mcp=empty-suggestions');
    return parts.length === 0 ? 'unexplained' : parts.join(' ');
  }

  return { missesOf, noteProof };
}
