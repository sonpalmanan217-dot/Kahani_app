import { useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api } from '../api';
import { Icon } from '../components/Icon';
import { Alert, Empty, PageHead, SkeletonRows, Thumb } from '../components/ui';
import { compactIndian } from '../lib/format';
import { useAsync } from '../lib/useAsync';

export default function SeriesList() {
  const nav = useNavigate();
  const [q, setQ] = useState('');
  const [genre, setGenre] = useState('');
  const { data, error, loading } = useAsync(
    () => Promise.all([api.listSeries(), api.listGenres(), api.listEpisodes()]),
    [],
  );
  const [series, genres, episodes] = data ?? [[], [], []];
  const counts = useMemo(() => {
    const m = new Map<string, { pub: number; all: number; pending: number }>();
    for (const e of episodes) {
      const c = m.get(e.series_id) ?? { pub: 0, all: 0, pending: 0 };
      c.all++;
      if (e.status === 'published') c.pub++;
      if (e.status === 'pending_review') c.pending++;
      m.set(e.series_id, c);
    }
    return m;
  }, [episodes]);
  const genreName = (id: string) => genres.find((g) => g.id === id)?.title_en || id;
  const term = q.trim().toLowerCase();
  const rows = series.filter(
    (s) => (!genre || s.genre === genre) && (!term || [s.id, s.title, s.title_en].some((x) => x.toLowerCase().includes(term))),
  );

  return (
    <>
      <PageHead
        title="Series"
        sub="Each series holds numbered 1–2 minute vertical episodes."
        actions={
          <Link className="btn dark" to="/series/new">
            <Icon name="plus" /> New series
          </Link>
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      <div className="card">
        <div className="toolbar">
          <input className="input search" placeholder="Search series…" value={q} onChange={(e) => setQ(e.target.value)} />
          <select className="select" style={{ width: 'auto' }} value={genre} onChange={(e) => setGenre(e.target.value)}>
            <option value="">All genres</option>
            {genres.map((g) => (
              <option key={g.id} value={g.id}>
                {g.title_en || g.title}
              </option>
            ))}
          </select>
          <span className="muted small" style={{ marginLeft: 'auto' }}>
            {rows.length} series
          </span>
        </div>
        {loading && !data ? (
          <SkeletonRows />
        ) : rows.length === 0 ? (
          <Empty icon="series" action={<Link to="/series/new">Create the first series</Link>}>
            No series found.
          </Empty>
        ) : (
          <div className="table-wrap">
            <table className="table responsive">
              <thead>
                <tr>
                  <th>Series</th>
                  <th>Genre</th>
                  <th>Badges</th>
                  <th className="num">Episodes</th>
                  <th className="num">Views</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {rows.map((s) => {
                  const c = counts.get(s.id) ?? { pub: 0, all: 0, pending: 0 };
                  return (
                    <tr key={s.id} style={{ cursor: 'pointer' }} onClick={() => nav(`/series/${s.id}`)}>
                      <td className="full">
                        <div className="cell-title">
                          <Thumb src={s.poster_url} seed={s.id} label={s.id.split('-').slice(0, 2).map((w) => w[0]).join('').toUpperCase()} />
                          <div style={{ minWidth: 0 }}>
                            <div className="t hi">{s.title}</div>
                            <div className="s">{s.title_en || s.id}</div>
                          </div>
                        </div>
                      </td>
                      <td>
                        <span className="badge">{genreName(s.genre)}</span>
                      </td>
                      <td>
                        <div className="row tight">
                          {s.hidden && <span className="badge warn">HIDDEN</span>}
                          {s.exclusive && <span className="badge gold">PREMIUM</span>}
                          {s.app_only && <span className="badge ink">APP ONLY</span>}
                          {s.new_ep_daily && <span className="badge">NEW EP DAILY</span>}
                          {c.pending > 0 && <span className="badge warn">{c.pending} pending</span>}
                        </div>
                      </td>
                      <td className="num nowrap">
                        {c.pub}
                        <span className="muted"> / {s.total_episodes || c.all}</span>
                      </td>
                      <td className="num hide-sm">{compactIndian(s.views)}</td>
                      <td className="hide-sm" style={{ width: 30 }}>
                        <Icon name="chevron" className="muted" />
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </>
  );
}
