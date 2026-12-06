import { useState, type FormEvent } from 'react';
import { api, explainError, type Entitlement, type Profile } from '../api';
import { Icon } from '../components/Icon';
import { useToast } from '../components/toastContext';
import { Alert, Empty, Field, PageHead, Seg, Spinner } from '../components/ui';
import { formatIst, istLocalToIso } from '../lib/ist';
import { extendPremium, premiumActive } from '../lib/premium';

const PRESETS = [
  { value: '30', label: '1 month' },
  { value: '90', label: '3 months' },
  { value: '365', label: '1 year' },
  { value: 'custom', label: 'Until date' },
] as const;
type Preset = (typeof PRESETS)[number]['value'];

export default function Users() {
  const toast = useToast();
  const [q, setQ] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [results, setResults] = useState<Profile[] | null>(null);
  const [user, setUser] = useState<Profile | null>(null);
  const [ent, setEnt] = useState<Entitlement | null>(null);
  const [entLoading, setEntLoading] = useState(false);
  const [preset, setPreset] = useState<Preset>('30');
  const [until, setUntil] = useState('');
  const [saving, setSaving] = useState(false);

  const search = async (e: FormEvent) => {
    e.preventDefault();
    setErr(null);
    setBusy(true);
    setUser(null);
    try {
      const r = await api.findUsers(q);
      setResults(r);
      if (r.length === 1) void open(r[0]);
    } catch (ex) {
      setErr(explainError(ex));
      setResults(null);
    } finally {
      setBusy(false);
    }
  };

  const open = async (p: Profile) => {
    setUser(p);
    setEnt(null);
    setEntLoading(true);
    try {
      setEnt(await api.getEntitlement(p.id));
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    } finally {
      setEntLoading(false);
    }
  };

  const grant = async () => {
    if (!user) return;
    let iso: string | null;
    if (preset === 'custom') iso = istLocalToIso(`${until}T23:59`);
    else iso = extendPremium(ent, Number(preset));
    if (!iso || Date.parse(iso) <= Date.now()) return toast.push('Pick a date in the future', 'bad');
    setSaving(true);
    try {
      setEnt(await api.grantPremium(user.id, iso));
      toast.push(`Premium granted until ${formatIst(iso)}`);
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    } finally {
      setSaving(false);
    }
  };

  const revoke = async () => {
    if (!user) return;
    const paid = ent?.source && ent.source !== 'admin';
    if (
      !confirm(
        paid
          ? `This Premium comes from "${ent?.source}" (a paid subscription). Revoking here ends it in the app until the store sends its next renewal. Continue?`
          : 'Revoke complimentary Premium now?',
      )
    )
      return;
    setSaving(true);
    try {
      setEnt(await api.revokePremium(user.id));
      toast.push('Premium revoked');
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    } finally {
      setSaving(false);
    }
  };

  const active = premiumActive(ent);

  return (
    <>
      <PageHead title="Users & Premium" sub="Look up a viewer by phone number to check or gift Premium." />
      <div className="split">
        <div className="stack">
          <form className="card card-body" onSubmit={search}>
            <Field label="Phone number or user ID" hint="10-digit Indian mobile, +country code, or the Supabase user id.">
              <div className="input-group">
                <input className="input" inputMode="tel" value={q} onChange={(e) => setQ(e.target.value)} placeholder="98765 43210" />
                <button className="btn dark" disabled={busy || !q.trim()}>
                  {busy ? <Spinner /> : <Icon name="search" />} Find
                </button>
              </div>
            </Field>
            {err && (
              <div style={{ marginTop: 12 }}>
                <Alert kind="bad">{err}</Alert>
              </div>
            )}
          </form>

          {results && (
            <div className="card">
              <div className="card-head">
                <h2>Results</h2>
                <span className="small muted">{results.length}</span>
              </div>
              {results.length === 0 ? (
                <Empty icon="users">No user with that number. They may not have signed in with their phone yet.</Empty>
              ) : (
                <div className="list">
                  {results.map((p) => (
                    <button
                      key={p.id}
                      className="list-item"
                      style={{ background: user?.id === p.id ? 'var(--surface)' : 'transparent', border: 0, width: '100%', textAlign: 'left', cursor: 'pointer', font: 'inherit', color: 'inherit' }}
                      onClick={() => void open(p)}
                    >
                      <Icon name="users" className="muted" />
                      <div className="grow">
                        <div style={{ fontWeight: 600 }}>{p.display_name || 'Unnamed viewer'}</div>
                        <div className="small muted">
                          {p.phone} · joined {formatIst(p.created_at, false).split(',')[0]}
                        </div>
                      </div>
                      <Icon name="chevron" className="muted" />
                    </button>
                  ))}
                </div>
              )}
            </div>
          )}
        </div>

        <div className="stack">
          {user ? (
            <div className="card">
              <div className="card-head">
                <h2>{user.display_name || 'Viewer'}</h2>
                {entLoading ? <Spinner /> : active ? <span className="badge gold"><Icon name="crown" /> Premium</span> : <span className="badge">Free</span>}
              </div>
              <div className="card-body stack">
                <dl className="kv small" style={{ gridTemplateColumns: '110px 1fr' }}>
                  <dt>Phone</dt>
                  <dd>{user.phone ?? '—'}</dd>
                  <dt>User ID</dt>
                  <dd className="mono">{user.id}</dd>
                  <dt>Language</dt>
                  <dd>{user.language === 'hi' ? 'Hindi' : user.language === 'en' ? 'English' : user.language ?? '—'}</dd>
                  <dt>Interests</dt>
                  <dd>{user.interests?.join(', ') || '—'}</dd>
                  <dt>Premium until</dt>
                  <dd>{ent?.premium_until ? formatIst(ent.premium_until) : '—'}</dd>
                  <dt>Source</dt>
                  <dd>{ent?.source ?? '—'}</dd>
                  <dt>Updated</dt>
                  <dd>{ent?.updated_at ? formatIst(ent.updated_at) : '—'}</dd>
                </dl>
                <div className="divider" />
                <div className="section-title">Complimentary Premium</div>
                <Seg value={preset} onChange={setPreset} options={PRESETS.map((p) => ({ value: p.value, label: p.label }))} />
                {preset === 'custom' && (
                  <Field label="Premium until (IST, end of day)">
                    <input className="input" type="date" value={until} onChange={(e) => setUntil(e.target.value)} />
                  </Field>
                )}
                <p className="small muted">
                  {preset === 'custom'
                    ? 'Sets the end date exactly.'
                    : active
                      ? 'Adds to the current end date.'
                      : 'Starts now.'}{' '}
                  Saved with source “admin”.
                </p>
                <div className="row">
                  <button className="btn gold" onClick={() => void grant()} disabled={saving || entLoading}>
                    {saving ? <Spinner /> : <Icon name="crown" />} Grant Premium
                  </button>
                  {active && (
                    <button className="btn danger" onClick={() => void revoke()} disabled={saving}>
                      Revoke
                    </button>
                  )}
                </div>
              </div>
            </div>
          ) : (
            <div className="card">
              <Empty icon="crown">Find a user to see their Premium status.</Empty>
            </div>
          )}
        </div>
      </div>
    </>
  );
}
