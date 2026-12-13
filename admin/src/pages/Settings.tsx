import { useState } from 'react';
import { api, explainError, type Role } from '../api';
import { useAuth } from '../auth/authState';
import { AgentKeys } from '../components/AgentKeys';
import { Icon } from '../components/Icon';
import { useToast } from '../components/toastContext';
import { Alert, Field, PageHead, SkeletonRows, Spinner } from '../components/ui';
import { checkEnv, env } from '../lib/env';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';
import { isUuid } from '../lib/validation';

type Probe = { state: 'idle' | 'busy' | 'ok' | 'bad'; msg?: string };

export default function Settings() {
  const { session } = useAuth();
  const toast = useToast();
  const checks = checkEnv(env);
  const [db, setDb] = useState<Probe>({ state: 'idle' });
  const [media, setMedia] = useState<Probe>({ state: 'idle' });
  const isOwner = session?.role === 'owner';
  const admins = useAsync(() => api.listAdmins(), []);
  const [newId, setNewId] = useState('');
  const [newRole, setNewRole] = useState<Role>('editor');
  const [adding, setAdding] = useState(false);

  const testDb = async () => {
    setDb({ state: 'busy' });
    try {
      const g = await api.listGenres();
      setDb({ state: 'ok', msg: `Connected · ${g.length} genres` });
    } catch (e) {
      setDb({ state: 'bad', msg: explainError(e) });
    }
  };

  const testMedia = async () => {
    if (api.mode === 'demo') return setMedia({ state: 'ok', msg: 'Demo mode — no Worker contacted' });
    if (!env.mediaBaseUrl) return setMedia({ state: 'bad', msg: 'VITE_MEDIA_BASE_URL is not set' });
    setMedia({ state: 'busy' });
    try {
      const r = await fetch(`${env.mediaBaseUrl}/catalog/v1.json`, { cache: 'no-store' });
      if (!r.ok) throw new Error(`HTTP ${r.status}${r.status === 404 ? ' — publish the catalog once' : ''}`);
      const j = (await r.json()) as { generated_at?: string };
      setMedia({ state: 'ok', msg: `Catalog reachable${j.generated_at ? ` · generated ${formatIst(j.generated_at)}` : ''}` });
    } catch (e) {
      setMedia({ state: 'bad', msg: explainError(e) });
    }
  };

  const add = async () => {
    if (!isUuid(newId)) return toast.push('Paste the user’s UUID from Supabase › Authentication › Users', 'bad');
    setAdding(true);
    try {
      await api.addAdmin(newId.trim(), newRole);
      toast.push('Admin added');
      setNewId('');
      await admins.reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    } finally {
      setAdding(false);
    }
  };

  const remove = async (userId: string) => {
    if (userId === session?.userId) return toast.push('You cannot remove yourself', 'bad');
    if (!confirm('Remove this admin?')) return;
    try {
      await api.removeAdmin(userId);
      toast.push('Admin removed');
      await admins.reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    }
  };

  const probe = (p: Probe) =>
    p.state === 'idle' ? null : p.state === 'busy' ? <Spinner /> : <span className={`badge ${p.state === 'ok' ? 'ok' : 'bad'}`}>{p.state === 'ok' ? 'OK' : 'Failed'}</span>;

  return (
    <>
      <PageHead title="Settings" sub="Configuration status and who can use this panel." />
      <div className="stack">
        {api.mode === 'demo' && (
          <Alert kind="warn" title="Demo build.">
            VITE_DEMO=1 — the panel uses fake in-memory data. Remove VITE_DEMO and set the values below for real use.
          </Alert>
        )}
        <div className="card">
          <div className="card-head">
            <h2>Environment</h2>
            <span className="small muted">build-time values (VITE_*)</span>
          </div>
          <div className="table-wrap">
            <table className="table responsive">
              <thead>
                <tr>
                  <th>Setting</th>
                  <th>Value</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {checks.map((c) => (
                  <tr key={c.key}>
                    <td className="full">
                      <div style={{ fontWeight: 600 }}>{c.label}</div>
                      <div className="small muted">
                        <code>{c.key}</code> · {c.help}
                      </div>
                      {c.problem && (
                        <div className="small" style={{ color: 'var(--danger)', fontWeight: 500 }}>
                          {c.problem}
                        </div>
                      )}
                    </td>
                    <td className="mono small" style={{ wordBreak: 'break-all' }}>
                      {c.value || <span className="muted">not set</span>}
                    </td>
                    <td>
                      {c.ok ? (
                        <span className="badge ok">
                          <Icon name="check" /> Set
                        </span>
                      ) : (
                        <span className={`badge ${c.required ? 'bad' : ''}`}>
                          {c.problem ? 'Wrong key' : c.required ? 'Missing' : 'Default'}
                        </span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="card-body" style={{ borderTop: '1px solid var(--border)' }}>
            <div className="grid grid-2">
              <div className="stack" style={{ gap: 8 }}>
                <div className="row">
                  <button className="btn" onClick={() => void testDb()}>
                    Test Supabase
                  </button>
                  {probe(db)}
                </div>
                {db.msg && <div className="small muted">{db.msg}</div>}
              </div>
              <div className="stack" style={{ gap: 8 }}>
                <div className="row">
                  <button className="btn" onClick={() => void testMedia()}>
                    Test media Worker
                  </button>
                  {probe(media)}
                </div>
                {media.msg && <div className="small muted">{media.msg}</div>}
              </div>
            </div>
          </div>
        </div>

        {isOwner && <AgentKeys />}
        <div className="card">
          <div className="card-head">
            <h2>Admins</h2>
            <span className="small muted">{isOwner ? 'Owner can add editors' : 'Only the owner can change this'}</span>
          </div>
          {admins.error && <Alert kind="bad">{admins.error}</Alert>}
          {admins.loading && !admins.data ? (
            <SkeletonRows rows={2} />
          ) : (
            <div className="list">
              {admins.data?.map((a) => (
                <div className="list-item" key={a.user_id}>
                  <Icon name={a.role === 'owner' ? 'crown' : 'users'} className="muted" />
                  <div className="grow">
                    <div style={{ fontWeight: 600 }} className="ellipsis">
                      {a.email || a.user_id}
                      {a.user_id === session?.userId ? ' (you)' : ''}
                    </div>
                    <div className="small muted mono ellipsis">{a.user_id}</div>
                  </div>
                  <span className={`badge ${a.role === 'owner' ? 'ink' : ''}`}>{a.role}</span>
                  {isOwner && a.user_id !== session?.userId && (
                    <button className="btn sm ghost danger icon" aria-label="Remove admin" onClick={() => void remove(a.user_id)}>
                      <Icon name="trash" />
                    </button>
                  )}
                </div>
              ))}
            </div>
          )}
          {isOwner && (
            <div className="card-body" style={{ borderTop: '1px solid var(--border)' }}>
              <div className="grid" style={{ gridTemplateColumns: 'minmax(0,1fr) auto auto', alignItems: 'start' }}>
                <Field label="User ID" hint="Invite them first: Supabase › Authentication › Users › Invite. Then paste their UUID here.">
                  <input className="input mono" value={newId} onChange={(e) => setNewId(e.target.value)} placeholder="00000000-0000-0000-0000-000000000000" />
                </Field>
                <Field label="Role">
                  <select className="select" value={newRole} onChange={(e) => setNewRole(e.target.value as Role)}>
                    <option value="editor">Editor</option>
                    <option value="owner">Owner</option>
                  </select>
                </Field>
                <div style={{ paddingTop: 25 }}>
                  <button className="btn dark" onClick={() => void add()} disabled={adding || !newId.trim()}>
                    {adding ? <Spinner /> : <Icon name="plus" />} Add
                  </button>
                </div>
              </div>
            </div>
          )}
        </div>

        <div className="card card-body small muted">
          Signed in as <b style={{ color: 'var(--ink)' }}>{session?.email}</b> ({session?.role}). Mode: {api.mode}. Times are shown in India
          Standard Time (UTC+05:30).
        </div>
      </div>
    </>
  );
}
