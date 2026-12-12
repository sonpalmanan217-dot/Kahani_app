import { useEffect, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { api, type Status } from '../api';
import { Icon } from '../components/Icon';
import { AccessBadge, Alert, Empty, PageHead, SkeletonRows, StatusBadge, Thumb } from '../components/ui';
import { compactIndian, formatDuration } from '../lib/format';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';

export default function EpisodesList() {
  const nav = useNavigate();
  const [params, setParams] = useSearchParams();
  const seriesId = params.get('series') ?? '';
  const status = (params.get('status') ?? 'all') as Status | 'all';
  const [q, setQ] = useState(params.get('q') ?? '');
  const [debounced, setDebounced] = useState(q);
  useEffect(() => {
    const t = setTimeout(() => setDebounced(q), 250);
    return () => clearTimeout(t);
  }, [q]);

  const series = useAsync(() => api.listSeries(), []);
  const { data, error, loading } = useAsync(
    () => api.listEpisodes({ seriesId: seriesId || undefined, status, search: debounced }),
    [seriesId, status, debounced],
  );
  const setParam = (k: string, v: string) => {
    const p = new URLSearchParams(params);
    if (v && v !== 'all') p.set(k, v);
    else p.delete(k);
    setParams(p, { replace: true });
  };
  const sTitle = (id: string) => series.data?.find((s) => s.id === id)?.title_en || id;
  const sExclusive = (id: string) => !!series.data?.find((s) => s.id === id)?.exclusive;

  return (
    <>
      <PageHead
        title="Episodes"
        sub="All times are India Standard Time (IST)."
        actions={
          <Link className="btn dark" to={`/episodes/new${seriesId ? `?series=${seriesId}` : ''}`}>
            <Icon name="plus" /> New episode
          </Link>
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      <div className="card">
        <div className="toolbar">
          <input className="input search" placeholder="Search title, ID or K-code…" value={q} onChange={(e) => setQ(e.target.value)} />
          <select className="select" style={{ width: 'auto', maxWidth: 240 }} value={seriesId} onChange={(e) => setParam('series', e.target.value)}>
            <option value="">All series</option>
            {series.data?.map((s) => (
              <option key={s.id} value={s.id}>
                {s.title_en || s.title}
              </option>
            ))}
          </select>
          <select className="select" style={{ width: 'auto' }} value={status} onChange={(e) => setParam('status', e.target.value)}>
            <option value="all">Any status</option>
            <option value="pending_review">Pending review</option>
            <option value="published">Published</option>
            <option value="rejected">Rejected</option>
          </select>
          <span className="muted small" style={{ marginLeft: 'auto' }}>
            {data?.length ?? 0} episodes
          </span>
        </div>
        {loading && !data ? (
          <SkeletonRows />
        ) : !data?.length ? (
          <Empty>No episodes match.</Empty>
        ) : (
          <div className="table-wrap">
            <table className="table responsive">
              <thead>
                <tr>
                  <th>Episode</th>
                  <th>Code</th>
                  <th>Access</th>
                  <th>Status</th>
                  <th>Publish (IST)</th>
                  <th className="num">Length</th>
                  <th className="num">Likes</th>
                </tr>
              </thead>
              <tbody>
                {data.map((e) => (
                  <tr key={e.id} style={{ cursor: 'pointer' }} onClick={() => nav(`/episodes/${e.id}`)}>
                    <td className="full">
                      <div className="cell-title">
                        <Thumb src={e.poster_url} seed={e.series_id} label={String(e.episode_number)} />
                        <div style={{ minWidth: 0 }}>
                          <div className="t hi">{e.title}</div>
                          <div className="s">
                            {sTitle(e.series_id)} · Ep {e.episode_number}
                            {e.featured ? ' · Featured' : ''}
                          </div>
                        </div>
                      </div>
                    </td>
                    <td>{e.app_code ? <span className="kcode">{e.app_code}</span> : <span className="muted hide-sm">—</span>}</td>
                    <td>
                      <AccessBadge access={e.access} exclusive={sExclusive(e.series_id)} />
                    </td>
                    <td>
                      <StatusBadge status={e.status} publishAt={e.publish_at} />
                    </td>
                    <td className="nowrap small">{formatIst(e.publish_at, false)}</td>
                    <td className="num hide-sm">{formatDuration(e.duration_sec)}</td>
                    <td className="num hide-sm">{compactIndian(e.likes)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </>
  );
}
