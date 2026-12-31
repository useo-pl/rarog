/**
 * What Rarog recognizes Vertex by (`server/src/herdr/vertex-cli.ts`): the settings file in the arguments of a Claude
 * Code process and the message id of an answer.
 */
import { describe, expect, it } from 'vitest';
import { answeredBy, forkedConversation, vertexSettingsArgument } from '../src/herdr/vertex-cli.ts';

const FILE = '/etc/rarog/vertex.json';

describe('vertexSettingsArgument: the settings file a Claude Code process was started with', () => {
  it.each<[string, string[], string | null]>([
    ['after the flag that shuts out other MCP servers', ['claude', '--strict-mcp-config', '--settings', FILE], FILE],
    ['before the other arguments', ['claude', '--settings', FILE, '--resume', 'X'], FILE],
    ['after the value of another flag', ['claude', '--resume', 'X', '--settings', FILE], FILE],
    ['joined with `=`', ['claude', '--resume', 'X', `--settings=${FILE}`], FILE],
    ['after a flag with its value joined', ['claude', '--effort=high', '--settings', FILE], FILE],
    ['before a prompt', ['claude', '--settings', FILE, 'hello'], FILE],
    ['settings given as JSON', ['claude', '--settings', '{"env":{}}'], null],
    ['a relative path, which means nothing without the process directory', ['claude', '--settings', 'v.json'], null],
    ['the flag twice, of which the process takes one', ['claude', '--settings', '/a.json', '--settings', FILE], null],
    ['the flag without a value', ['claude', '--settings'], null],
    ['the flag inside a prompt', ['claude', `--settings ${FILE}`], null],
    ['the flag after `--`, which is a prompt', ['claude', '--', '--settings', FILE], null],
    ['the flag as the value of another flag', ['claude', '--append-system-prompt', '--settings', FILE], null],
    ['no arguments', ['claude'], null],
    ['an empty argv', [], null],
  ])('%s', (_name, argv, expected) => {
    expect(vertexSettingsArgument(argv)).toBe(expected);
  });
});

describe('forkedConversation: the conversation a process was started to fork', () => {
  it.each<[string, string[], string | null]>([
    ['a fork', ['claude', '--resume', 'abc-1', '--fork-session'], 'abc-1'],
    ['a fork with the short flag', ['claude', '--fork-session', '-r', 'abc-1'], 'abc-1'],
    ['a resume', ['claude', '--resume', 'abc-1'], null],
    ['a fork picked from the list', ['claude', '--resume', '--fork-session'], null],
    ['a fork flag inside the prompt part', ['claude', '--resume', 'abc-1', '--', '--fork-session'], null],
    ['a new conversation', ['claude', '--session-id', 'abc-1'], null],
  ])('%s', (_name, argv, expected) => {
    expect(forkedConversation(argv)).toBe(expected);
  });
});

describe('answeredBy: who answered in one transcript entry', () => {
  const entry = (message: unknown, type = 'assistant'): unknown => ({ type, message });
  it.each<[string, unknown, 'vertex' | 'other' | null]>([
    ['an answer from Vertex', entry({ id: 'msg_vrtx_01Ab', model: 'claude-opus-5-5' }), 'vertex'],
    ['an answer from the subscription', entry({ id: 'msg_01Ab', model: 'claude-opus-5-5' }), 'other'],
    ['an answer without an id', entry({ model: 'claude-opus-5-5' }), 'other'],
    ['a line Claude Code wrote itself', entry({ id: '7f3c0a52-0000-4000-8000-000000000001', model: '<synthetic>' }),
      null],
    ['a prompt that quotes a Vertex id', entry({ id: 'msg_vrtx_01Ab', content: 'msg_vrtx_01Ab' }, 'user'), null],
    ['an assistant entry without a message', { type: 'assistant' }, null],
    ['no entry', null, null],
  ])('%s', (_name, value, expected) => {
    expect(answeredBy(value)).toBe(expected);
  });
});
