import { useState, type FormEvent } from 'react';
import { Navigate } from 'react-router-dom';
import { api, explainError } from '../api';
import { useAuth } from '../auth/authState';
import { Alert, Field, Seg, Spinner } from '../components/ui';
import { checkEnv, env, missingRequired } from '../lib/env';

const TILES = ['#6e1d26', '#23305e', '#0f5e58', '#3b3b40', '#23305e', '#6e1d26', '#3b3b40', '#0f5e58', '#0f5e58', '#3b3b40', '#6e1d26', '#23305e', '#6e1d26', '#0f5e58', '#23305e', '#3b3b40'];

export default function Login() {
  const { status, error: authError, signIn } = useAuth();
  const [mode, setMode] = useState<'password' | 'link'>('password');
  const [email, setEmail] = useState(api.mode === 'demo' ? 'owner@demo.kahani' : '');
  const [password, setPassword] = useState(api.mode === 'demo' ? 'demo-password' : '');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const missing = api.mode === 'live' ? missingRequired(env).filter((k) => k !== 'VITE_MEDIA_BASE_URL') : [];

  if (status === 'in') return <Navigate to="/" replace />;

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setErr(null);
    setBusy(true);
    try {
      if (mode === 'password') await signIn(email.trim(), password);
      else {
        await api.sendMagicLink(email.trim());
        setSent(true);
      }
    } catch (ex) {
      setErr(explainError(ex));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="login-wrap">
      <div className="login-art">
        <div className="tiles" aria-hidden="true">
          {TILES.map((c, i) => (
            <div key={i} style={{ background: c }} />
          ))}
        </div>
        <div className="row" style={{ gap: 12 }}>
          <div className="brand-mark" style={{ background: '#fff' }}>
            <svg viewBox="0 0 24 24" style={{ width: 14, height: 14, fill: '#d2600f', marginLeft: 2 }}>
              <path d="M5 3l16 9-16 9z" />
            </svg>
          </div>
          <b style={{ fontSize: 18 }}>Kahani</b>
        </div>
        <div>
          <h1>
            कहानियाँ, एक जगह से।
            <br />
            Every story, one place.
          </h1>
          <p>Upload episodes, schedule drops in IST, approve Hermes uploads and publish the catalog to every phone in a minute.</p>
        </div>
      </div>
      <div className="login-panel">
        <form className="login-card" onSubmit={submit}>
          <div>
            <h1>Sign in to Kahani Admin</h1>
            <p className="muted" style={{ marginTop: 6 }}>
              Only accounts added as admins can enter.
            </p>
          </div>
          {api.mode === 'demo' && (
            <Alert kind="warn" title="Demo mode.">
              Fake in-memory data; nothing is saved. Any email and password works.
            </Alert>
          )}
          {missing.length > 0 && (
            <Alert kind="bad" title="Not configured.">
              Set {missing.join(', ')} in <code>admin/.env.local</code> (local) or in Cloudflare Pages › Settings › Environment
              variables, then rebuild. See admin/README.md.
            </Alert>
          )}
          {(err || authError) && <Alert kind="bad">{err || authError}</Alert>}
          {sent && (
            <Alert kind="ok" title="Check your email.">
              We sent a sign-in link to {email}.
            </Alert>
          )}
          <Seg
            value={mode}
            onChange={setMode}
            options={[
              { value: 'password', label: 'Password' },
              { value: 'link', label: 'Email link' },
            ]}
          />
          <Field label="Email" htmlFor="email">
            <input id="email" className="input" type="email" autoComplete="username" required value={email} onChange={(e) => setEmail(e.target.value)} />
          </Field>
          {mode === 'password' && (
            <Field label="Password" htmlFor="pw">
              <input id="pw" className="input" type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
            </Field>
          )}
          <button className="btn primary block" style={{ height: 44 }} disabled={busy || missing.length > 0 || status === 'loading'}>
            {busy && <Spinner />}
            {mode === 'password' ? 'Sign in' : 'Send sign-in link'}
          </button>
          <p className="muted small">
            {checkEnv(env).filter((c) => c.ok).length}/{checkEnv(env).length} settings configured
            {api.mode === 'demo' ? ' · demo build' : ''}
          </p>
        </form>
      </div>
    </div>
  );
}
