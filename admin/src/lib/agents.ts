export const PERMISSIONS = {
  'catalog.read': ['Read catalog', 'Browse drafts, published stories, jobs, and dashboard totals.'],
  'drafts.write': ['Prepare drafts', 'Create episodes and shorts. Edit pending submissions.'],
  'media.upload': ['Upload media', 'Send posters and videos for packaging.'],
  'media.preview': ['Preview video', 'Play private, Premium and unreleased videos.'],
  'catalog.edit': ['Manage genres and series', 'Change the library and its order. These changes can go live automatically.'],
  'review.write': ['Review and edit live content', 'Approve, reject, reschedule and reorder episodes. Also allows live replacements with upload access. Give it only to agents a person supervises: a human should approve Mythology and Devotional episodes before they go live.'],
  'catalog.publish': ['Publish catalog', 'Refresh the public catalog immediately.'],
  'content.delete': ['Delete content', 'Permanently delete items, including whole series and their episodes.'],
  'analytics.read': ['View analytics', 'Read aggregate reports.'],
  'users.read': ['Find viewers', 'Look up a viewer by phone or ID and read Premium status.'],
  'premium.write': ['Manage Premium gifts', 'Grant or end complimentary access.'],
  'team.manage': ['Manage editors', 'Add or remove editors (accounts with a confirmed e-mail only). An editor can change live content and viewer access.'],
} as const;

export type AgentScope = keyof typeof PERMISSIONS;
export const WRITER_SCOPES: AgentScope[] = ['catalog.read', 'drafts.write', 'media.upload'];

export interface Agent {
  id: string;
  name: string;
  scopes: AgentScope[];
  created_at: string;
  expires_at: string;
  revoked_at: string | null;
  last_used_at: string | null;
  last_action: string | null;
}

export function agentState(agent: Agent, now = Date.now()) {
  if (agent.revoked_at) return 'Revoked';
  return Date.parse(agent.expires_at) > now ? 'Active' : 'Expired';
}

// Keep the secret out of the config, clipboard and command history.
export function hermesConfig(url: string) {
  return [
    'mcp_servers:',
    '  kahani:',
    '    url: ' + JSON.stringify(url),
    '    headers:',
    '      Authorization: "Bearer ${KAHANI_AGENT_KEY}"',
  ].join('\n');
}
