/**
 * Golden SSE frames, producers of the live dialog card (`SessionSummary.herdrDialogLive`):
 * `sse-fixtures-producenci.test.ts` runs them next to its other producers and checks each frame against
 * `shared/fixtures/sse/`. The cards are fixed models on fixed session summaries; the frames come from a real `SseHub`
 * over a fake manager, read back from the `data:` field as a client gets them. The summaries also carry the card
 * without buttons the server sends next to the live card. Fixed, not produced by the driver: its occurrence `id` is
 * random and no server code fills `operation`, while every field of the contract needs an `ok` frame.
 *
 * The models are exported: the golden answers of `POST /api/sessions/:id/dialog-key` carry the same cards
 * (`rest-fixtures-producenci-live.ts`).
 */
import { PROTOCOL_VERSION } from '@rarog/shared';
import type { HerdrDialogLive, SessionSummary } from '@rarog/shared';
import { SseHub, type SseResponse } from '../src/sse.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';

/** Produced frames: file name in `shared/fixtures/sse/` → frame as the client gets it. */
type Produced = Map<string, unknown>;

/**
 * A permission dialog whose top rule is off the screen (`hiddenAbove: null`), with the cursor on the option that
 * saves a rule (`lasting`) and the full command from the transcript (`operation`).
 */
export const LIVE_CONSENT: HerdrDialogLive = {
  id: 'lv:3f9a0c2e7b41',
  rev: 3,
  text: [
    '   --reporter=dot',
    ' Run the server tests',
    '',
    ' Do you want to proceed?',
    '   1. Yes',
    " ❯ 2. Yes, and don't ask again for pnpm test commands in ~/project",
    '   3. No',
    '',
    ' Esc to cancel · Tab to amend',
  ].join('\n'),
  cursorLabel: "Yes, and don't ask again for pnpm test commands in ~/project",
  keys: ['escape', 'up', 'down', 'enter'],
  lasting: true,
  hiddenAbove: null,
  operation: 'pnpm test --filter server \\\n  --reporter=dot',
};

/** A question with twelve lines hidden above its region and no cursor: Enter is not available (`cursorLabel: null`). */
export const LIVE_NO_CURSOR: HerdrDialogLive = {
  id: 'lv:8d2b5e0f1a63',
  rev: 0,
  text: [
    ' ↑ 12 more lines',
    '   1. Vanilla',
    '   2. Chocolate',
    '   3. Strawberry',
    '',
    ' Enter to select · ↑/↓ to navigate · Esc to cancel',
  ].join('\n'),
  cursorLabel: null,
  keys: ['escape', 'up', 'down'],
  refuse: 'unreadable',
  hiddenAbove: 12,
};

/** A tab of a several-question form whose footer switches tabs with ←/→: the side keys next to all four keys. */
export const LIVE_FORM_TAB: HerdrDialogLive = {
  id: 'lv:5c1e9a7d2b40',
  rev: 1,
  text: [
    '  Ask  Flavor   Cup   Submit',
    '',
    '  Which flavor?',
    '  ❯ 1. Vanilla',
    '       Classic',
    '    2. Chocolate',
    '       Rich',
    '    3. Type something else',
    '',
    '  ↑/↓ to navigate · ←/→ to switch · enter to select · esc to cancel',
  ].join('\n'),
  cursorLabel: 'Vanilla',
  keys: ['escape', 'up', 'down', 'enter'],
  extraKeys: ['left', 'right'],
};

const AT = '2026-10-03T11:00:00.000Z';

const consentSession: SessionSummary = makeSummary({
  id: 'herdr-w9-p21', cwd: '/Users/demo/project', title: 'project', label: 'server tests', paneId: 'w9:p21',
  state: 'waiting-permission', stateSince: AT, createdAt: AT, lastActivityAt: AT,
  herdrDialogReason: 'mismatch', herdrDialogScreen: LIVE_CONSENT.text, cliDialog: 'permission',
  herdrDialogLive: LIVE_CONSENT,
});

const questionSession: SessionSummary = makeSummary({
  id: 'herdr-w9-p22', cwd: '/Users/demo/atlas', title: 'atlas', label: 'ice cream poll', paneId: 'w9:p22',
  state: 'waiting-permission', stateSince: AT, createdAt: AT, lastActivityAt: AT,
  herdrDialogReason: 'unreadable', herdrDialogScreen: LIVE_NO_CURSOR.text, cliDialog: 'input',
  herdrDialogLive: LIVE_NO_CURSOR,
});

const formSession: SessionSummary = makeSummary({
  id: 'herdr-w9-p23', cwd: '/Users/demo/atlas', title: 'atlas', label: 'ice cream poll', paneId: 'w9:p23',
  state: 'waiting-permission', stateSince: AT, createdAt: AT, lastActivityAt: AT,
  herdrDialogReason: 'mismatch', herdrDialogScreen: LIVE_FORM_TAB.text, cliDialog: 'input',
  herdrDialogLive: LIVE_FORM_TAB,
});

/** Collects what the hub writes to one stream and reads the data frames back. */
class LiveSink implements SseResponse {
  readonly chunks: string[] = [];
  writeHead(): unknown { return this; }
  write(chunk: string): boolean { this.chunks.push(chunk); return true; }
  end(): unknown { return this; }
  on(): unknown { return this; }

  /** Frames of the type, in the order written. */
  frames(type: string): Record<string, unknown>[] {
    return this.chunks.join('').split('\n\n')
      .map((raw) => raw.split('\n').find((line) => line.startsWith('data: '))?.slice(6))
      .filter((data): data is string => data !== undefined)
      .map((data) => JSON.parse(data) as Record<string, unknown>)
      .filter((frame) => frame.type === type);
  }

  /** The only frame of the type, or a hard error (the scenario went astray). */
  only(type: string, index = 0): Record<string, unknown> {
    const found = this.frames(type)[index];
    if (found === undefined) throw new Error(`no ${type} frame #${String(index)} on the stream`);
    return found;
  }
}

/** The list with the three cards, then one `session-changed` per card. */
export function produceLiveDialog(out: Produced): Promise<void> {
  const manager = new FakeManager([consentSession, questionSession, formSession]);
  const hub = new SseHub({
    manager, serverStartId: '0c7e2a95-4d1b-4f38-8a6e-b2d91f05c347', protocolVersion: PROTOCOL_VERSION, heartbeatMs: 0,
  });
  try {
    hub.start();
    const global = new LiveSink();
    hub.openGlobal(global);
    out.set('sessions-snapshot.live-dialog.json', global.only('sessions-snapshot'));
    manager.emit('global', null, { type: 'session-changed', session: consentSession });
    manager.emit('global', null, { type: 'session-changed', session: questionSession });
    manager.emit('global', null, { type: 'session-changed', session: formSession });
    out.set('session-changed.live-dialog.json', global.only('session-changed', 0));
    out.set('session-changed.live-dialog-no-cursor.json', global.only('session-changed', 1));
    out.set('session-changed.live-dialog-side-keys.json', global.only('session-changed', 2));
  } finally {
    hub.closeAll();
  }
  return Promise.resolve();
}
