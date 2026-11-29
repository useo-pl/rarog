// What closing a thread (rarog-coordinator close) checks in the thread's worktree and reports as removed. A close
// removes the worktree whatever files it holds: what matters is merged into main or committed on the thread branch,
// and the branch always stays. Only commits that would end up on no branch are protected: a worktree whose HEAD is
// not on the thread branch, or that is in the middle of a rebase or a merge, is not removed.
// Imported by lib/coordinator.mjs; depends on lib/threads.mjs only.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { cleanGitEnv, git, gitRaw } from './threads.mjs';

/** How many removed files the result line names; the rest is a count. */
export const REMOVED_SHOWN = 20;
// Installed packages come back with an install: never listed, never walked.
const SKIPPED_DIR = 'node_modules';

const gitPath = (wt, name) => git(wt, ['rev-parse', '--path-format=absolute', '--git-path', name]);

/**
 * Why removing the worktree could lose commits that are on no branch, or '' when it cannot: a rebase or a merge in
 * progress, or a HEAD that is detached or on another branch than the thread's.
 */
export function worktreeProblem(wt, branch) {
  const operations = [];
  if (['rebase-merge', 'rebase-apply'].some((name) => fs.existsSync(gitPath(wt, name)))) operations.push('a rebase');
  if (fs.existsSync(gitPath(wt, 'MERGE_HEAD'))) operations.push('a merge');
  if (operations.length) return `${operations.join(' and ')} is in progress in ${wt}`;
  const r = spawnSync('git', ['-C', wt, 'symbolic-ref', '-q', 'HEAD'], { encoding: 'utf8', env: cleanGitEnv() });
  if (r.status !== 0 && r.status !== 1) {
    return `git cannot read the HEAD of ${wt} (${(r.stderr || r.error?.message || '').replace(/\s+/g, ' ').trim()})`;
  }
  const head = r.status === 0 ? r.stdout.trim() : '';
  if (head === `refs/heads/${branch}`) return '';
  const where = head.startsWith('refs/heads/') ? `branch ${head.slice('refs/heads/'.length)}` : head || 'a detached HEAD';
  return `the worktree ${wt} is on ${where}, not on the thread branch ${branch}`;
}

/**
 * The files a close deletes for good: every file in the worktree that is not committed as it is, so untracked and
 * ignored files and tracked files with changes, staged or not. Nothing under a node_modules directory at any depth,
 * the worktree's own `.git` file, or the inside of a submodule. Paths relative to the worktree, sorted.
 */
export function worktreeLeftovers(wt) {
  const tracked = new Set(gitRaw(wt, ['ls-files', '-z']).split('\0').filter(Boolean));
  // the work tree against HEAD, and the index against HEAD: a change kept only in the index (staged, then the file
  // put back) is lost with the worktree too
  const diff = (args) => gitRaw(wt, ['diff', '--name-only', '--no-renames', '--no-ext-diff', '-z', ...args])
    .split('\0').filter(Boolean);
  const changed = new Set([...diff(['HEAD']), ...diff(['--cached', 'HEAD'])]);
  const files = [];
  const walk = (rel) => {
    let entries;
    try {
      entries = fs.readdirSync(path.join(wt, rel), { withFileTypes: true });
    } catch {
      files.push(`${rel}/`);
      return;
    }
    for (const entry of entries) {
      if (!rel && entry.name === '.git') continue;
      const p = rel ? `${rel}/${entry.name}` : entry.name;
      if (entry.isDirectory()) {
        // a directory git tracks as one entry is a submodule: its files belong to its own repository
        if (entry.name !== SKIPPED_DIR && !tracked.has(p)) walk(p);
      } else if (!tracked.has(p) || changed.has(p)) {
        files.push(p);
      }
    }
  };
  walk('');
  // a file added to the index and then deleted from the disk: its staged content goes with the worktree too
  const listed = new Set(files);
  for (const p of diff(['--cached', '--diff-filter=d', 'HEAD'])) {
    if (!listed.has(p) && !p.split('/').includes(SKIPPED_DIR) && !fs.existsSync(path.join(wt, p))) files.push(p);
  }
  return files.sort();
}

/** `removed: <at most 20 paths>[ and N more]`, or '' when nothing is listed. */
export function removedText(files) {
  if (!files.length) return '';
  const rest = files.length - REMOVED_SHOWN;
  return `removed: ${files.slice(0, REMOVED_SHOWN).join(', ')}${rest > 0 ? ` and ${rest} more` : ''}`;
}
