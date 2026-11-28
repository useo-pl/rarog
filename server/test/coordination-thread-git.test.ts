// ThreadGitFacts: a read in flight follows the newest target and dies with `forget`, so a pane that moved to another
// conversation never keeps the previous thread's facts.
import { describe, expect, it } from 'vitest';
import { ThreadGitFacts } from '../src/coordination/thread-git.ts';
import type { ThreadDisk } from '../src/coordination/thread-file.ts';
import type { GitArgsResult, GitArgsRunner } from '../src/git-status.ts';

const HEAD_A = 'a'.repeat(40);
const HEAD_B = 'b'.repeat(40);
const SESSION = '0f8c2d1e-3b4a-4c5d-8e6f-7a8b9c0d1e2f';
const MAIN = '/work/atlas';
const A = { branch: 'fix-checkout', worktree: '/work/atlas/.claude/worktrees/fix-checkout' };
const B = { branch: 'csv-export', worktree: '/work/atlas/.claude/worktrees/csv-export' };
const NO_DISK: ThreadDisk = { call: async () => { throw new Error('no worktree'); } } as unknown as ThreadDisk;

const ok = (stdout: string): GitArgsResult => ({ ok: true, stdout } as GitArgsResult);

/** Answers rev-parse with the branch's head; the first read of `fix-checkout` waits until `release` is called. */
function gatedRunner(): { run: GitArgsRunner; release: () => void; asked: string[] } {
  let release = (): void => {};
  const gate = new Promise<void>((resolve) => { release = resolve; });
  let gated = true;
  const asked: string[] = [];
  const run = (async (command: { sub: string; rest: readonly string[] }) => {
    if (command.sub === 'rev-parse') {
      const ref = command.rest.find((arg) => arg.startsWith('refs/heads/')) ?? '';
      asked.push(ref);
      if (ref.includes('fix-checkout') && gated) {
        gated = false;
        await gate;
      }
      return ok(`${ref.includes('fix-checkout') ? HEAD_A : HEAD_B}\n`);
    }
    return ok('');
  }) as unknown as GitArgsRunner;
  return { run, release: () => release(), asked };
}

describe('ThreadGitFacts with a read in flight', () => {
  it('forget, then a refresh of another thread -> the late read of the first writes nothing', async () => {
    const runner = gatedRunner();
    const facts = new ThreadGitFacts({ run: runner.run, disk: NO_DISK });
    const first = facts.refresh(SESSION, MAIN, A);
    facts.forget(SESSION);
    expect(await facts.refresh(SESSION, MAIN, B)).toBe(true);
    runner.release();
    expect(await first).toBe(false);
    expect(facts.get(SESSION)?.head).toBe(HEAD_B);
  });

  it('a refresh with a new target while one runs -> the repeat reads the new target', async () => {
    const runner = gatedRunner();
    const facts = new ThreadGitFacts({ run: runner.run, disk: NO_DISK });
    const first = facts.refresh(SESSION, MAIN, A);
    const second = facts.refresh(SESSION, MAIN, B);
    runner.release();
    await Promise.all([first, second]);
    expect(runner.asked.at(-1)).toContain('csv-export');
    expect(facts.get(SESSION)?.head).toBe(HEAD_B);
  });
});
