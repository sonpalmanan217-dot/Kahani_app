import { useState } from 'react';
import { api, explainError } from '../api';
import { agentState, hermesConfig, PERMISSIONS, WRITER_SCOPES, type Agent, type AgentScope } from '../lib/agents';
import { env } from '../lib/env';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';
import { Modal } from './Modal';
import { useToast } from './toastContext';
import { Alert, Check, Field, SkeletonRows, Spinner } from './ui';

const endpoint = env.functionsUrl ? env.functionsUrl + '/hermes' : '';
const demo = api.mode === 'demo';

export function AgentKeys() {
  const toast = useToast();
  const agents = useAsync(() => api.listAgents(), []);
  const [creating, setCreating] = useState(false);
  const [revoking, setRevoking] = useState('');

  async function revoke(agent: Agent) {
    if (!confirm('Revoke access for “' + agent.name + '”? New requests will stop working immediately.')) return;
    setRevoking(agent.id);
    try {
      await api.revokeAgent(agent.id);
      await agents.reload();
      toast.push('Agent key revoked');
    } catch (e) {
      toast.push(explainError(e), 'bad');
    } finally {
      setRevoking('');
    }
  }

  return (
    <div className="card">
      <div className="card-head">
        <h2>Hermes agents</h2>
        <button className="btn dark sm" onClick={() => setCreating(true)} disabled={!!agents.error || agents.loading}>Create key</button>
      </div>
      <div className="card-body stack">
        <p className="muted">Give each agent its own key. Choose what it can do and revoke it here at any time.</p>
        {demo ? <Alert kind="warn">Demo keys only simulate access. They cannot connect to Kahani.</Alert> : (
          <details>
            <summary>Connect Hermes with MCP</summary>
            <p className="small muted">Put the key in KAHANI_AGENT_KEY in the agent’s private .env file. Add this entry to config.yaml.</p>
            <pre className="mono small" style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>{hermesConfig(endpoint)}</pre>
          </details>
        )}
        {agents.error && <Alert kind="bad" title="Could not load keys.">Apply the latest database schema and retry. {agents.error}</Alert>}
        {agents.loading && !agents.data && <SkeletonRows rows={2} />}
        {agents.data?.length === 0 && <span className="small muted">No agent keys issued yet.</span>}
        {agents.data?.map((agent) => {
          const status = agentState(agent);
          return (
            <div className="row" key={agent.id}>
              <div className="grow" style={{ minWidth: 0, overflowWrap: 'anywhere' }}>
                <div className="row tight">
                  <b>{agent.name}</b>
                  <span className={status === 'Active' ? 'badge ok' : 'badge'}>{status}</span>
                  <span className="small muted">{agent.revoked_at ? 'Revoked ' + formatIst(agent.revoked_at) : 'Expires ' + formatIst(agent.expires_at)}</span>
                </div>
                <div className="small">{agent.scopes.map((s) => PERMISSIONS[s]?.[0] ?? s).join(' · ')}</div>
                <div className="small muted">{agent.last_used_at ? 'Last request · ' + agent.last_action + ' · ' + formatIst(agent.last_used_at) : 'Never used'}</div>
              </div>
              {status === 'Active' && (
                <button className="btn sm danger" disabled={!!revoking} onClick={() => void revoke(agent)}>
                  {revoking === agent.id ? <Spinner /> : 'Revoke'}
                </button>
              )}
            </div>
          );
        })}
        <div><button className="btn sm" disabled={agents.loading} onClick={() => void agents.reload()}>Refresh</button></div>
      </div>
      {creating && <CreateKey onClose={() => setCreating(false)} onCreated={agents.reload} />}
    </div>
  );
}

function CreateKey({ onClose, onCreated }: { onClose: () => void; onCreated: () => Promise<void> }) {
  const [name, setName] = useState('');
  const [days, setDays] = useState(90);
  const [scopes, setScopes] = useState<AgentScope[]>(WRITER_SCOPES);
  const [issued, setIssued] = useState<{ key: string; id: string }>();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [verified, setVerified] = useState(false);
  const close = () => { if (!busy) onClose(); };

  async function create() {
    setBusy(true);
    setError('');
    try {
      setIssued(await api.createAgent(name.trim(), scopes, days));
      await onCreated();
    } catch (e) {
      setError(explainError(e));
    } finally {
      setBusy(false);
    }
  }

  async function test() {
    if (!issued || !endpoint || demo) return;
    setError('');
    setBusy(true);
    setVerified(false);
    try {
      const response = await fetch(endpoint, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
        headers: { Authorization: 'Bearer ' + issued.key, 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'whoami' }),
      });
      if (!response.ok || (await response.json()).data?.id !== issued.id) {
        throw new Error('Check the hermes Edge Function deployment and allowed origins.');
      }
      setVerified(true);
      await onCreated();
    } catch (e) {
      setError(explainError(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <Modal wide title={issued ? 'Save your key' : 'New Hermes agent'} onClose={close}
      footer={issued ? (
        <>
          {!demo && <button className="btn" disabled={busy || !endpoint} onClick={() => void test()}>{busy ? <Spinner /> : 'Test connection'}</button>}
          <button className="btn dark" disabled={busy} onClick={close}>Done</button>
        </>
      ) : (
        <>
          <button className="btn" disabled={busy} onClick={close}>Cancel</button>
          <button className="btn dark" disabled={busy || !name.trim() || !scopes.length} onClick={() => void create()}>
            {busy ? <Spinner /> : 'Create key'}
          </button>
        </>
      )}>
      {issued ? (
        <>
          <Alert kind="warn">{demo ? 'This demo key is inactive.' : 'Copy this key now. It will disappear when you close the window. Keep it out of chat and source control.'}</Alert>
          <Field label="KAHANI_AGENT_KEY">
            <input className="input mono" readOnly autoComplete="off" value={issued.key} onFocus={(e) => e.target.select()} />
          </Field>
          {verified && <Alert kind="ok">Connected. Kahani recognized this key.</Alert>}
        </>
      ) : (
        <>
          <div className="grid grid-2">
            <Field label="Agent name"><input className="input" value={name} maxLength={80} placeholder="Daily stories" onChange={(e) => setName(e.target.value)} /></Field>
            <Field label="Expires in">
              <select className="select" value={days} onChange={(e) => setDays(Number(e.target.value))}>
                {[1, 7, 30, 90, 180, 365].map((d) => <option key={d} value={d}>{d} {d === 1 ? 'day' : 'days'}</option>)}
              </select>
            </Field>
          </div>
          <p className="small muted">The default permissions let a writer submit videos for review. An editor still approves them.</p>
          <div className="grid grid-2">
            {(Object.keys(PERMISSIONS) as AgentScope[]).map((id) => (
              <Check key={id} title={PERMISSIONS[id][0]} desc={PERMISSIONS[id][1]} checked={scopes.includes(id)}
                onChange={(on) => setScopes(on ? [...scopes, id] : scopes.filter((s) => s !== id))} />
            ))}
          </div>
          {scopes.includes('team.manage') && <Alert kind="warn">Only enable editor management for a trusted administrator. New editors have broad access.</Alert>}
        </>
      )}
      {error && <Alert kind="bad">{error}</Alert>}
    </Modal>
  );
}
