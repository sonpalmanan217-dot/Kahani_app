import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { NavLink, Outlet, useLocation } from 'react-router-dom';
import { api, contentEvents, explainError, type PublishInfo } from '../api';
import { useAuth } from '../auth/authState';
import { timeAgo } from '../lib/format';
import { formatIst } from '../lib/ist';
import { CatalogCtx } from './catalogContext';
import { Icon } from './Icon';
import { Spinner } from './ui';
import { useToast } from './toastContext';

const NAV = [
  { to: '/', label: 'Dashboard', icon: 'dashboard', end: true },
  { to: '/review', label: 'Review queue', icon: 'review', badge: true },
  { to: '/analytics', label: 'Analytics', icon: 'chart' },
  { section: 'Content' },
  { to: '/series', label: 'Series', icon: 'series' },
  { to: '/episodes', label: 'Episodes', icon: 'episodes' },
  { to: '/shorts', label: 'Shorts', icon: 'shorts' },
  { to: '/genres', label: 'Genres', icon: 'genres' },
  { section: 'People' },
  { to: '/users', label: 'Users & Premium', icon: 'users' },
  { to: '/settings', label: 'Settings', icon: 'settings' },
] as const;

export function Layout() {
  const { session, signOut } = useAuth();
  const toast = useToast();
  const loc = useLocation();
  const [open, setOpen] = useState(false);
  const [last, setLast] = useState<PublishInfo | null>(null);
  const [publishing, setPublishing] = useState(false);
  const [pending, setPending] = useState(0);

  useEffect(() => setOpen(false), [loc.pathname]);

  const refreshPending = useCallback(() => {
    Promise.all([api.listEpisodes({ status: 'pending_review' }), api.listShorts({ status: 'pending_review' })])
      .then(([e, s]) => setPending(e.length + s.length))
      .catch(() => undefined);
  }, []);

  useEffect(() => {
    api.lastPublish().then(setLast).catch(() => undefined);
    refreshPending();
  }, [refreshPending, loc.pathname]);

  const publish = useCallback(
    async (opts: { auto?: boolean } = {}) => {
      setPublishing(true);
      try {
        const info = await api.publishCatalog();
        setLast(info);
        const c = info.counts;
        const what = c ? ` · ${c.episodes ?? 0} episodes, ${c.shorts ?? 0} shorts` : '';
        toast.push(opts.auto ? `Changes are live in the app${what}` : `Catalog published${what}`, 'ok');
      } catch (e) {
        toast.push(`Publish failed: ${explainError(e)} — press "Publish catalog" to retry.`, 'bad');
      } finally {
        setPublishing(false);
      }
    },
    [toast],
  );

  // Every save / approve / delete re-publishes the catalog automatically, 15 s after the last change
  // (so a burst of edits costs one publish). The database cron (catalog_publish_due) covers scheduled
  // episodes and edits that were not published.
  const autoTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => {
    const onChange = () => {
      if (autoTimer.current) clearTimeout(autoTimer.current);
      autoTimer.current = setTimeout(() => {
        autoTimer.current = null;
        void publish({ auto: true });
      }, 15_000);
    };
    contentEvents.addEventListener('changed', onChange);
    return () => {
      contentEvents.removeEventListener('changed', onChange);
      if (autoTimer.current) clearTimeout(autoTimer.current);
    };
  }, [publish]);

  const ctx = useMemo(() => ({ last, publishing, publish, pending, refreshPending }), [last, publishing, publish, pending, refreshPending]);

  return (
    <CatalogCtx.Provider value={ctx}>
      <div className={`shell ${open ? 'nav-open' : ''}`}>
        <aside className="sidebar">
          <div className="brand">
            <div className="brand-mark">
              <svg viewBox="0 0 24 24">
                <path d="M5 3l16 9-16 9z" />
              </svg>
            </div>
            <div>
              <b>Kahani</b>
              <span>Admin</span>
            </div>
          </div>
          {NAV.map((n, i) =>
            'section' in n ? (
              <div className="nav-section" key={i}>
                {n.section}
              </div>
            ) : (
              <NavLink key={n.to} to={n.to} end={'end' in n} className={({ isActive }) => `nav-link ${isActive ? 'active' : ''}`}>
                <Icon name={n.icon} />
                {n.label}
                {'badge' in n && pending > 0 && <span className="nav-count">{pending}</span>}
              </NavLink>
            ),
          )}
          <div className="sidebar-foot">
            <div className="who">
              <div className="ellipsis" style={{ fontWeight: 600 }}>
                {session?.email}
              </div>
              <div className="muted small">{session?.role === 'owner' ? 'Owner' : 'Editor'}</div>
            </div>
            <button className="btn sm" onClick={() => void signOut()}>
              <Icon name="logout" /> Sign out
            </button>
          </div>
        </aside>
        <div className="backdrop" onClick={() => setOpen(false)} />
        <div className="main">
          <header className="topbar">
            <button className="btn icon ghost menu-btn" onClick={() => setOpen(true)} aria-label="Open menu">
              <Icon name="menu" />
            </button>
            {api.mode === 'demo' && <span className="demo-pill">Demo data</span>}
            <div className="spacer" />
            <div className="publish-meta small muted" title={last ? formatIst(last.published_at) : 'Never published'}>
              {last?.published_at ? `Catalog published ${timeAgo(last.published_at)}` : 'Catalog not published yet'}
            </div>
            <button className="btn dark" onClick={() => void publish()} disabled={publishing}>
              {publishing ? <Spinner /> : <Icon name="rocket" />}
              {publishing ? 'Publishing…' : 'Publish catalog'}
            </button>
          </header>
          <main className="content">
            <Outlet />
          </main>
        </div>
      </div>
    </CatalogCtx.Provider>
  );
}
