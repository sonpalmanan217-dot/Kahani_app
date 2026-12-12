import { Link } from 'react-router-dom';
import { api } from '../api';
import { useCatalog } from '../components/catalogContext';
import { Icon } from '../components/Icon';
import { AccessBadge, Alert, Empty, JobBadge, PageHead, SkeletonRows, Spinner, Thumb } from '../components/ui';
import { metric, premiumOf, total } from '../lib/analytics';
import { compactIndian, timeAgo } from '../lib/format';
import { formatIst, istDate } from '../lib/ist';
import { useAsync } from '../lib/useAsync';
import { useAuth } from '../auth/authState';

export default function Dashboard() {
  const { session } = useAuth();
  const cat = useCatalog();
  const { data, error, loading } = useAsync(() => api.dashboard(), [cat.last?.published_at]);
  const series = useAsync(() => api.listSeries(), []);
  // Key numbers from Analytics; hidden if analytics is not set up yet.
  const stats = useAsync(() => api.analytics(7), []);
  const week = stats.data;
  const today = week?.days[week.days.length - 1];
  const seriesTitle = (id: string) => series.data?.find((s) => s.id === id)?.title_en || id;
  const pending = (data?.pendingEpisodes ?? 0) + (data?.pendingShorts ?? 0);
  const hello = session?.email?.split('@')[0] ?? '';

  return (
    <>
      <PageHead
        title={`Namaste${hello ? `, ${hello}` : ''}`}
        sub={`Today is ${formatIst(new Date().toISOString(), false).split(',')[0]} (IST). Here is what's happening on Kahani.`}
        actions={
          <Link className="btn primary" to="/episodes/new">
            <Icon name="plus" /> New episode
          </Link>
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}

      <div className="grid grid-4" style={{ marginBottom: 16 }}>
        <Link className="card stat" to="/episodes?status=published">
          <span className="label">Published episodes</span>
          <span className="value">{loading && !data ? '–' : data?.publishedEpisodes}</span>
          <span className="hint">{data ? `${data.series} series · ${data.shorts} shorts` : ' '}</span>
        </Link>
        <Link className="card stat" to="/review">
          <span className="label">Waiting for review</span>
          <span className="value" style={{ color: pending ? 'var(--primary)' : undefined }}>
            {loading && !data ? '–' : pending}
          </span>
          <span className="hint">{data ? `${data.pendingEpisodes} episodes · ${data.pendingShorts} shorts` : ' '}</span>
        </Link>
        <Link className="card stat" to="/episodes?status=published">
          <span className="label">Scheduled</span>
          <span className="value">{loading && !data ? '–' : data?.scheduledEpisodes}</span>
          <span className="hint">Published, going live later</span>
        </Link>
        <div className="card stat">
          <span className="label">Catalog</span>
          <span className="value" style={{ fontSize: 18, paddingTop: 8 }}>
            {cat.last?.published_at ? timeAgo(cat.last.published_at) : 'Never'}
          </span>
          <button className="btn sm dark" style={{ justifySelf: 'start', marginTop: 6 }} onClick={() => void cat.publish()} disabled={cat.publishing}>
            {cat.publishing ? <Spinner /> : <Icon name="rocket" />} Publish now
          </button>
        </div>
      </div>

      {week && !stats.error && (
        <div className="grid grid-4" style={{ marginBottom: 16 }}>
          <Link className="card stat" to="/analytics">
            <span className="label">Daily active users</span>
            <span className="value">{compactIndian(metric(today, 'dau'))}</span>
            <span className="hint">today · Analytics ›</span>
          </Link>
          <Link className="card stat" to="/analytics">
            <span className="label">New users</span>
            <span className="value">{compactIndian(total(week, 'new_users'))}</span>
            <span className="hint">last 7 days</span>
          </Link>
          <Link className="card stat" to="/analytics">
            <span className="label">Ad unlocks</span>
            <span className="value">{compactIndian(metric(today, 'ad_unlock'))}</span>
            <span className="hint">today · {compactIndian(total(week, 'ad_unlock'))} this week</span>
          </Link>
          <Link className="card stat" to="/analytics">
            <span className="label">Premium purchases</span>
            <span className="value">{compactIndian(week.days.reduce((a, d) => a + premiumOf(d), 0))}</span>
            <span className="hint">last 7 days</span>
          </Link>
        </div>
      )}

      <div className="split">
        <div className="stack">
          <div className="card">
            <div className="card-head">
              <h2>Top episodes</h2>
              <span className="muted small">by likes</span>
            </div>
            {loading && !data ? (
              <SkeletonRows rows={4} />
            ) : data?.topEpisodes.length ? (
              <div className="table-wrap">
                <table className="table responsive">
                  <thead>
                    <tr>
                      <th>Episode</th>
                      <th>Access</th>
                      <th className="num">Likes</th>
                      <th className="num">Views</th>
                    </tr>
                  </thead>
                  <tbody>
                    {data.topEpisodes.map((e) => (
                      <tr key={e.id}>
                        <td className="full">
                          <Link to={`/episodes/${e.id}`} className="cell-title" style={{ color: 'inherit', textDecoration: 'none' }}>
                            <Thumb src={e.poster_url} seed={e.series_id} label={String(e.episode_number)} />
                            <div style={{ minWidth: 0 }}>
                              <div className="t hi">{e.title}</div>
                              <div className="s">
                                {seriesTitle(e.series_id)} · Ep {e.episode_number}
                              </div>
                            </div>
                          </Link>
                        </td>
                        <td>
                          <AccessBadge access={e.access} />
                        </td>
                        <td className="num">{compactIndian(e.likes)}</td>
                        <td className="num hide-sm">{e.views != null ? compactIndian(e.views) : '—'}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <Empty>No published episodes yet.</Empty>
            )}
          </div>

          <div className="card">
            <div className="card-head">
              <h2>Recent video jobs</h2>
              <span className="muted small">packaging to encrypted HLS</span>
            </div>
            {data?.recentJobs.length ? (
              <div className="list">
                {data.recentJobs.map((j) => (
                  <div className="list-item" key={j.id}>
                    <Icon name={j.kind === 'short' ? 'shorts' : 'film'} className="muted" />
                    <div className="grow">
                      <Link to={j.kind === 'short' ? `/shorts/${j.target_id}` : `/episodes/${j.target_id}`} className="ellipsis" style={{ display: 'block', fontWeight: 600 }}>
                        {j.target_id}
                      </Link>
                      <div className="small muted ellipsis">{j.error ? j.error : `${j.incoming_key} · ${timeAgo(j.created_at)}`}</div>
                    </div>
                    <JobBadge status={j.status} />
                  </div>
                ))}
              </div>
            ) : (
              <Empty icon="upload">{loading ? 'Loading…' : 'No uploads yet.'}</Empty>
            )}
          </div>
        </div>

        <div className="stack">
          <div className="card">
            <div className="card-head">
              <h2>Today's pick</h2>
              <span className="muted small">{istDate()}</span>
            </div>
            <div className="card-body">
              {data?.todaysPick ? (
                <Link to={`/episodes/${data.todaysPick.id}`} className="pick-card" style={{ color: 'inherit', textDecoration: 'none' }}>
                  <Thumb src={data.todaysPick.poster_url} seed={data.todaysPick.series_id} label={`E${data.todaysPick.episode_number}`} size="lg" />
                  <div style={{ minWidth: 0 }}>
                    <div className="hi" style={{ fontWeight: 700, fontSize: 16 }}>
                      {data.todaysPick.title}
                    </div>
                    <div className="muted small">{data.todaysPick.title_en}</div>
                    <div className="muted small" style={{ marginTop: 6 }}>
                      {seriesTitle(data.todaysPick.series_id)} · Ep {data.todaysPick.episode_number}
                    </div>
                    <div style={{ marginTop: 8 }}>
                      <AccessBadge access={data.todaysPick.access} />
                    </div>
                  </div>
                </Link>
              ) : (
                <Empty icon="clock">No pick for today. Set "Today's pick date" on an episode.</Empty>
              )}
            </div>
          </div>

          <div className="card">
            <div className="card-head">
              <h2>Quick actions</h2>
            </div>
            <div className="list">
              {[
                ['/review', 'review', `Review ${pending || ''} pending uploads`.replace('  ', ' ')],
                ['/series/new', 'series', 'Add a series'],
                ['/shorts/new', 'shorts', 'Add a short'],
                ['/users', 'crown', 'Give someone Premium'],
              ].map(([to, icon, label]) => (
                <Link key={to} to={to} className="list-item" style={{ color: 'inherit', textDecoration: 'none' }}>
                  <Icon name={icon} className="muted" />
                  <span className="grow" style={{ fontWeight: 500 }}>
                    {label}
                  </span>
                  <Icon name="chevron" className="muted" />
                </Link>
              ))}
            </div>
          </div>
        </div>
      </div>
    </>
  );
}
