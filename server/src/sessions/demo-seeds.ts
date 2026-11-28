/**
 * Demo sessions from the seeds: history, git row and a waiting consent that a `HerdrAgent` cannot carry. The driver
 * comes from the supervisor mock through `attach(key)`, so demo runs the production path. Runs once, at manager
 * start in demo mode; does not import `manager.ts`.
 */
import type { PermissionRequest, PermissionSubject } from '@rarog/shared';
import { classifyRisk } from '../risk.ts';
import { STALE, type SessionDriver } from '../drivers/types.ts';
import { permissionSemantics } from '../drivers/tool-text.ts';
import type { PendingInteractions } from '../permissions.ts';
import type { HerdrSupervisor } from '../herdr/types.ts';
import type { DemoSeed } from '../demo/seeds.ts';
import type { DemoModules } from './demo-modules.ts';
import { Session } from './session.ts';
import { seedDetailField } from './state-sentences.ts';

/** What the seeds need from the manager. */
export interface DemoSeedsPort {
  readonly supervisor: HerdrSupervisor | undefined;
  readonly now: number;
  readonly demo: DemoModules;
  readonly iso: (ms: number) => string;
  readonly labelFor: (cwd: string, prompt: string | null) => string;
  readonly sessions: Map<string, Session>;
  readonly herdrByKey: Map<string, string>;
  readonly indexEngineSession: (session: Session) => void;
  readonly attachDriver: (session: Session, driver: SessionDriver) => void;
  readonly pending: PendingInteractions;
  readonly permissionSubject: (toolName: string) => PermissionSubject;
}

/**
 * Sesje demo — jedyne miejsce, w którym karta powstaje bez udziału herdr.
 *
 * Ziarna niosą historię, wiersz gita i czekającą zgodę, czyli rzeczy, których `HerdrAgent`
 * nie ma i mieć nie może. Driver dla nich daje MOCK NADZORCY (`demo/mock-herdr.ts`) przez
 * `attach(key)` — dzięki temu demo chodzi tą samą ścieżką co produkcja i żaden scenariusz
 * (zgoda, pytanie, limit, błąd, git) nie ginie.
 */
export function applyDemoSeeds(port: DemoSeedsPort): void {
  const supervisor = port.supervisor;
  const now = port.now;

  const demo = port.demo;
  for (const seed of demo.demoSeeds(now)) {
    const session = new Session({
      id: seed.id,
      cwd: seed.cwd,
      title: seed.title,
      // Panel „Raroga" także w demo: dzięki temu da się przeklikać ścieżkę „Zamknij panel"
      // (i jej potwierdzenie), a nie tylko „Ukryj".
      herdrKey: seed.id,
      paneId: `w0:${seed.id}`,
      launchedByRarog: true,
      // Seed niesie gotową etykietę; gdyby jej nie miał, liczymy ją z pierwszego promptu
      // dokładnie tak, jak przy prawdziwym `create()`.
      label: seed.label ?? port.labelFor(seed.cwd, seedPrompt(seed)),
      state: seed.state,
      ...seedDetailField(seed),
      stateSince: port.iso(now - seed.stateSinceAgoMs),
      createdAt: port.iso(now - seed.createdAtAgoMs),
      lastActivityAt: port.iso(now - seed.lastActivityAgoMs),
      branch: seed.branch,
      dirtyCount: seed.dirtyCount,
      ahead: seed.ahead,
      behind: seed.behind,
      lastSummary: seed.lastSummary,
      model: seed.model,
      effort: seed.effort,
      ultracode: seed.ultracode,
      engineSessionId: seed.engineSessionId,
      ...(seed.projectRoot === undefined ? {} : { projectRoot: seed.projectRoot }),
      ...(seed.coordination === undefined ? {} : { coordination: seed.coordination }),
    });

    for (const message of seed.messages) {
      session.appendMessage(
        message.role, demo.demoBlocks(message.blocks), port.iso(now - message.agoMs), message.attachments,
        message.notice === undefined ? {} : { notice: message.notice },
      );
    }
    // `appendMessage` przesuwa `lastActivityAt` — seed decyduje o nim sam.
    session.lastActivityAt = port.iso(now - seed.lastActivityAgoMs);
    port.sessions.set(session.id, session);
    port.herdrByKey.set(seed.id, session.id);
    port.indexEngineSession(session);

    if (seed.live !== undefined && supervisor !== undefined) {
      // Mock nadzorcy zna scenariusz każdego ziarna po jego kluczu — model i effort też
      // stamtąd, żeby pigułka w composerze pokazywała w demo realne warianty.
      port.attachDriver(session, supervisor.attach(seed.id));
    }

    const permission = seed.permission;
    if (permission !== undefined) {
      const request: PermissionRequest = {
        permId: permission.permId,
        sessionId: session.id,
        toolName: permission.toolName,
        displayText: permission.displayText,
        risk: classifyRisk(permission.displayText, permission.toolName),
        cwd: session.cwd,
        createdAt: port.iso(now - permission.agoMs),
        subject: port.permissionSubject(permission.toolName),
        // Ta sama reguła co na żywo — seed z komendą powłoki niesie jej input.
        ...permissionSemantics(permission.input, permission.displayText),
      };
      port.pending.addPermission(request, async (decision, message) => {
        // Sesja seeda bez drivera nie ma czym wysłać decyzji — `stale` jest tu prawdą
        // (karta nie reprezentuje niczego żywego), a nie odmową do pokazania na ekranie.
        const driver = session.driver;
        if (driver === null) return STALE;
        return driver.respondPermission(permission.permId, decision, message);
      });
      // Do bufora (żeby replay transkryptu był spójny), bez broadcastu — nikt jeszcze nie słucha.
      session.pushEvent({ type: 'permission-pending', request });
    }
  }
}

/** Pierwszy prompt użytkownika z seeda demo (do etykiety) albo `null`, gdy seed go nie ma. */
function seedPrompt(seed: DemoSeed): string | null {
  for (const message of seed.messages) {
    // Notka harnessu nie jest promptem człowieka — rola efektywna, nie `role`.
    if (message.role !== 'user' || message.notice !== undefined) continue;
    for (const block of message.blocks) {
      if (block.type === 'text' && block.text.trim() !== '') return block.text;
    }
  }
  return null;
}
