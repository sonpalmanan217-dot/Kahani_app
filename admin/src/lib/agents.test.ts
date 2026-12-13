import { expect, it } from 'vitest';
import { DemoApi } from '../api/demoApi';
import { agentState, hermesConfig, WRITER_SCOPES } from './agents';

it('starts writers in review with no live or account permissions', () => {
  expect(WRITER_SCOPES).toEqual(['catalog.read', 'drafts.write', 'media.upload']);
});

it('shows a key only at creation and identifies expired and revoked keys', async () => {
  const admin = new DemoApi();
  const { key, id } = await admin.createAgent('Stories', WRITER_SCOPES, 7);
  const [agent] = await admin.listAgents();
  expect(agent.id).toBe(id);
  expect(JSON.stringify(agent)).not.toContain(key);
  expect(agentState(agent)).toBe('Active');
  expect(agentState(agent, Date.parse(agent.expires_at))).toBe('Expired');
  await admin.revokeAgent(id);
  expect(agentState((await admin.listAgents())[0])).toBe('Revoked');
});

it('generates config referencing an environment variable', () => {
  const config = hermesConfig('https://example.com/functions/v1/hermes');
  expect(config).toContain('url: "https://example.com/functions/v1/hermes"');
  expect(config).toContain('Authorization: "Bearer ${KAHANI_AGENT_KEY}"');
});
