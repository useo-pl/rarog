/** A synthetic Vertex settings file that passes the check; tests change one setting at a time. */

const ENV: Readonly<Record<string, string>> = {
  CLAUDE_CODE_USE_VERTEX: '1',
  CLOUD_ML_REGION: 'eu',
  ANTHROPIC_VERTEX_PROJECT_ID: 'test-project',
  ANTHROPIC_MODEL: 'claude-opus-5-5',
  ANTHROPIC_DEFAULT_OPUS_MODEL: 'claude-opus-5-5',
  ANTHROPIC_DEFAULT_SONNET_MODEL: 'claude-sonnet-5',
  ANTHROPIC_DEFAULT_HAIKU_MODEL: 'claude-haiku-4-5@20251001',
  ANTHROPIC_DEFAULT_FABLE_MODEL: 'claude-opus-5-5',
};

export interface VertexSettingsChange {
  /** Variables on top of the valid ones; `undefined` removes one. */
  readonly env?: Readonly<Record<string, unknown>>;
  /** Keys on top of `permissions`, `deny` included. */
  readonly permissions?: Readonly<Record<string, unknown>>;
}

export function vertexSettings(change: VertexSettingsChange = {}): Record<string, unknown> {
  return {
    env: { ...ENV, ...change.env },
    permissions: { deny: ['WebSearch', 'WebFetch'], ...change.permissions },
  };
}
