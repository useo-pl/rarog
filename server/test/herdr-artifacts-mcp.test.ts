/**
 * Session artifacts published through the artifact MCP server (`herdr/background/artifacts.ts`).
 *
 * The CLI records the server's result metadata in `mcpMeta` on the result entry: a call that created or changed a
 * page carries the page `url` (and `title` when the server sends one), and a call to a tool not declared read-only
 * carries `mcpCallNotReadOnly`. The negative cases matter most: a read result that carries the page address in its
 * text, the page type address, an error and a subagent entry make no row. Shapes: `artifacts/mcp/`.
 */
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { artifactFact, createArtifactsTracker, sessionArtifacts } from '../src/herdr/background/artifacts.ts';

const FIXTURE = join(import.meta.dirname, 'fixtures/herdr/artifacts/mcp/results.jsonl');
const ID = 'AtlasPage0000000000001';
const PAGE = `https://claude.ai/artifact/${ID}`;
const TYPE_PAGE = 'https://claude.ai/artifact/AtlasType0000000000001';
const SERVER = { 'io.modelcontextprotocol/serverInfo': { name: 'artifacts', version: '0.0.0' } };
const at = (minute: number): string => new Date(Date.UTC(2026, 0, 1, 10, minute, 0)).toISOString();

/** A tool result entry in the measured MCP shape: text blocks in both `content` and `toolUseResult`. */
const mcpEntry = (
  json: Record<string, unknown>, extra: Record<string, unknown>, minute = 0, block: Record<string, unknown> = {},
): Record<string, unknown> => {
  const blocks = [{ type: 'text', text: JSON.stringify(json) }, { type: 'text', text: 'Next: preview the page.' }];
  return {
    type: 'user', isSidechain: false, timestamp: at(minute),
    message: { role: 'user', content: [{ tool_use_id: 'toolu_1', type: 'tool_result', content: blocks, ...block }] },
    toolUseResult: blocks, ...extra,
  };
};

/** Result of a page create from a type: the metadata carries the page address, its title and the type address. */
const created = (title: string, minute: number, url = PAGE): Record<string, unknown> => mcpEntry(
  { url, slug: 'atlas-slug', title, version: 'v1', type: { slug: 'type-slug' }, next: 'x', files: [], content: '' },
  { mcpCallNotReadOnly: 'declared', mcpMeta: { _meta: SERVER, url, title, type: { url: TYPE_PAGE } } },
  minute,
);

/** Result of a file publish or copy into the page: the metadata carries no title. */
const filesPublished = (minute: number, url = PAGE): Record<string, unknown> => mcpEntry(
  { url, slug: 'atlas-slug', version: 'v2', appliedOver: 'v1', history: [], seq: 2, read: {} },
  { mcpCallNotReadOnly: 'declared', mcpMeta: { _meta: SERVER, url, type: { url: TYPE_PAGE } } },
  minute,
);

describe('artifact MCP server: publish recognition', () => {
  it('a page create carries its title; a file publish has none, and the list keeps the known title', () => {
    expect(artifactFact(created('atlas', 1))).toEqual({ kind: 'published', url: PAGE, title: 'atlas', at: at(1) });
    expect(artifactFact(filesPublished(2))).toEqual({ kind: 'published', url: PAGE, title: null, at: at(2) });
    const tracker = createArtifactsTracker();
    tracker.note(created('atlas', 1));
    tracker.note(filesPublished(2));
    tracker.note(filesPublished(3));
    expect(tracker.artifacts).toEqual([{ url: PAGE, title: 'atlas', publishedAt: at(3) }]);
  });

  it('a page known only from titleless results shows its identifier until a result with a title arrives', () => {
    const tracker = createArtifactsTracker();
    tracker.note(filesPublished(1));
    expect(tracker.artifacts).toEqual([{ url: PAGE, title: ID, publishedAt: at(1) }]);
    tracker.note(created('atlas v2', 2));
    tracker.note(filesPublished(3));
    expect(tracker.artifacts).toEqual([{ url: PAGE, title: 'atlas v2', publishedAt: at(3) }]);
  });

  it('a titleless result keeps the title from the built-in tool publish of the same page', () => {
    const tracker = createArtifactsTracker();
    tracker.note(mcpEntry({}, { toolUseResult: { url: PAGE, title: 'atlas', updated: false } }, 1));
    tracker.note(filesPublished(2));
    expect(tracker.artifacts).toEqual([{ url: PAGE, title: 'atlas', publishedAt: at(2) }]);
  });

  it('the title is cleaned like a built-in one; an empty title counts as none', () => {
    const titled = (title: unknown): unknown => artifactFact(mcpEntry({ url: PAGE }, {
      mcpCallNotReadOnly: 'declared', mcpMeta: { _meta: SERVER, url: PAGE, title },
    }));
    expect(titled('  at\nlas\u0007 ')).toMatchObject({ title: 'atlas' });
    expect(titled(' \n')).toMatchObject({ title: null });
    expect(titled(7)).toMatchObject({ title: null });
  });

  it('no row: a read result, an address without the not-read-only mark, the type address, an error, a subagent', () => {
    const readShaped = mcpEntry({ url: PAGE, title: 'atlas', version: 'v1', files: [] }, { mcpMeta: { _meta: SERVER } });
    const cases: [string, Record<string, unknown>][] = [
      ['read result with the page address, title and version in its text', readShaped],
      ['page address in the metadata without the not-read-only mark', mcpEntry({ url: PAGE }, {
        mcpMeta: { _meta: SERVER, url: PAGE, title: 'atlas' },
      })],
      ['only the type address (another page in the same grammar)', mcpEntry({ url: PAGE }, {
        mcpCallNotReadOnly: 'declared', mcpMeta: { _meta: SERVER, type: { url: TYPE_PAGE } },
      })],
      ['measured error shape: text result, no mark, metadata without an address', {
        ...mcpEntry({}, { mcpMeta: { _meta: SERVER } }, 0, { is_error: true, content: 'Error: not found' }),
        toolUseResult: 'Error: not found',
      }],
      ['error block even with an address and the mark', mcpEntry({ url: PAGE }, {
        mcpCallNotReadOnly: 'declared', mcpMeta: { _meta: SERVER, url: PAGE },
      }, 0, { is_error: true })],
      ['subagent entry', { ...created('atlas', 1), isSidechain: true }],
      ['entry without a time', { ...created('atlas', 1), timestamp: undefined }],
      ['metadata as an array', { ...created('atlas', 1), mcpMeta: [{ url: PAGE }] }],
      ['an empty mark', { ...created('atlas', 1), mcpCallNotReadOnly: '' }],
    ];
    for (const [what, entry] of cases) expect(artifactFact(entry), what).toBeNull();
  });

  it('an address outside the exact grammar does not pass', () => {
    for (const url of [`${PAGE}/edit`, `${PAGE}?a=1`, `http://claude.ai/artifact/${ID}`, `https://claude.ai.evil.example/artifact/${ID}`]) {
      expect(artifactFact(created('atlas', 1, url)), url).toBeNull();
    }
  });
});

describe('artifact MCP server: fixture with the measured shapes', () => {
  const lines = readFileSync(FIXTURE, 'utf8').split('\n').filter((line) => line !== '');
  /** Tools that create or change a page; the independent column of the measurement counts these by name. */
  const PUBLISHING = new Set(['create_from_type', 'publish_files', 'copy_file']);

  it('recognized results = calls to a publishing tool by name, without an error', () => {
    const names = new Map<string, string>();
    let expected = 0;
    let recognized = 0;
    for (const line of lines) {
      const entry = JSON.parse(line) as Record<string, unknown>;
      const block = ((entry['message'] as { content: Record<string, unknown>[] }).content)[0] ?? {};
      if (block['type'] === 'tool_use') names.set(String(block['id']), String(block['name']));
      if (block['type'] !== 'tool_result') continue;
      const tool = (names.get(String(block['tool_use_id'])) ?? '').replace(/^mcp__claude-artifacts__/, '');
      const publication = PUBLISHING.has(tool) && block['is_error'] !== true;
      if (publication) expected += 1;
      const fact = artifactFact(entry);
      if (fact !== null) recognized += 1;
      expect(fact !== null, `${tool}: ${line.slice(0, 120)}`).toBe(publication);
    }
    expect(expected).toBe(3);
    expect(recognized).toBe(expected);
  });

  it('the whole file gives one artifact with the title from the create result', () => {
    expect(sessionArtifacts(lines)).toEqual([{ url: PAGE, title: 'atlas', publishedAt: expect.any(String) as string }]);
  });
});
