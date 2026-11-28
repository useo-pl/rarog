/**
 * Golden REST responses, producers of the answer of `POST /api/sessions/:id/dialog-key`:
 * `rest-fixtures-producenci.test.ts` runs them next to its other producers and checks each body against
 * `shared/fixtures/rest/`. The bodies come over HTTP from the real router's route, over a manager fake whose session
 * carries the live card of `sse-fixtures-producenci-live.ts` and whose key outcomes are the cards a fresh read after
 * the key would give.
 */
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import type { ZodType } from 'zod';
import { type DialogKeyBody, type HerdrDialogLive, dialogKeyResponseSchema } from '@rarog/shared';
import { type RouterDeps, createRouter } from '../src/router.ts';
import { FakeManager, makeSummary } from './fake-manager.ts';
import { LIVE_CONSENT } from './sse-fixtures-producenci-live.ts';

interface Captured {
  status: number;
  body: unknown;
}

/** Schema names of the answers in the manifest (the same names as in `shared/test/rest-fixtures.test.ts`). */
export const DIALOG_KEY_REST_SCHEMAS: Record<string, ZodType> = {
  dialogKeyResponse: dialogKeyResponseSchema,
};

const SESSION = 'herdr-w9-p72';

/** `up` on the permission card: the cursor on the first option (no lasting effect), a new view revision. */
const { lasting: _lasting, ...consentWithoutLasting } = LIVE_CONSENT;
void _lasting;
const afterUp: HerdrDialogLive = {
  ...consentWithoutLasting,
  rev: LIVE_CONSENT.rev + 1,
  text: LIVE_CONSENT.text.replace(' ❯ 2. Yes, and', '   2. Yes, and').replace('   1. Yes\n', ' ❯ 1. Yes\n'),
  cursorLabel: 'Yes',
};

/** The key answers: `up` with the card after it, and Enter that closed the dialog (no dialog in the fresh read). */
export async function produceDialogKeyRest(
  produced: Map<string, Captured>, deps: RouterDeps, headers: Record<string, string>, origin: string,
): Promise<void> {
  const manager = new FakeManager([makeSummary({
    id: SESSION, paneId: 'w9:p72', state: 'waiting-permission', cliDialog: 'permission', herdrDialogLive: LIVE_CONSENT,
  })]);
  manager.dialogKeyOutcomes.push({ kind: 'sent', live: afterUp }, { kind: 'sent', live: null });
  const server = http.createServer(createRouter({ ...deps, manager }));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  const base = `http://127.0.0.1:${String((server.address() as AddressInfo).port)}`;
  const press = async (body: DialogKeyBody): Promise<Captured> => {
    const res = await fetch(`${base}/api/sessions/${SESSION}/dialog-key`, {
      method: 'POST', headers: { ...headers, Origin: origin, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    return { status: res.status, body: await res.json() as unknown };
  };
  try {
    produced.set('dialog-key.json', await press({ id: LIVE_CONSENT.id, rev: LIVE_CONSENT.rev, key: 'up' }));
    produced.set('dialog-key.closed.json', await press({ id: LIVE_CONSENT.id, rev: afterUp.rev, key: 'enter' }));
  } finally {
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  }
}
