/**
 * Golden REST responses, producer of the coordinator's branch diff: `rest-fixtures-producenci.test.ts` runs it next to
 * its other producers and checks the body against `shared/fixtures/rest/`. The body is the answer of the real
 * `GET /api/sessions/:id/branch-diff/files` route for a demo session (the demo branch diff, `demoBranchDiffFiles`).
 */
import http from 'node:http';
import type { AddressInfo } from 'node:net';
import type { ZodType } from 'zod';
import { branchDiffFileListSchema } from '@rarog/shared/rest';
import { type RouterDeps, createRouter } from '../src/router.ts';

interface Captured {
  status: number;
  body: unknown;
}

/** Schema name of the branch diff in the manifest (the same name as in `shared/test/rest-fixtures.test.ts`). */
export const COORDINATION_REST_SCHEMAS: Record<string, ZodType> = {
  branchDiffFileList: branchDiffFileListSchema,
};

/** `branch-diff.files.json`: the branch diff of the demo session. */
export async function produceCoordinationRest(
  produced: Map<string, Captured>, deps: RouterDeps, headers: Record<string, string>,
): Promise<void> {
  const server = http.createServer(createRouter({ ...deps }));
  await new Promise<void>((resolve) => { server.listen(0, '127.0.0.1', resolve); });
  try {
    const port = String((server.address() as AddressInfo).port);
    const res = await fetch(`http://127.0.0.1:${port}/api/sessions/demo-willow/branch-diff/files`, { headers });
    if (res.status !== 200) throw new Error(`branch-diff/files of the demo session answered ${String(res.status)}`);
    produced.set('branch-diff.files.json', { status: 200, body: await res.json() });
  } finally {
    await new Promise<void>((resolve) => { server.close(() => { resolve(); }); });
  }
}
