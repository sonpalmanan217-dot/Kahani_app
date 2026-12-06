import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api, type Status } from '../api';
import { Icon } from '../components/Icon';
import { Alert, Empty, PageHead, SkeletonRows, StatusBadge, Thumb } from '../components/ui';
import { compactIndian, formatDuration } from '../lib/format';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';

export default function ShortsList() {
  const nav = useNavigate();
  const [status, setStatus] = useState<Status | 'all'>('all');
  const [q, setQ] = useState('');
  const { data, error, loading } = useAsync(() => Promise.all([api.listShorts({ status }), api.listSeries()]), [status]);
  const [shorts, series] = data ?? [[], []];
  const term = q.trim().toLowerCase();
  const rows = shorts.filter((s) => !term || [s.id, s.title, s.title_en].some((x) => x.toLowerCase().includes(term)));
  const sTitle = (id: string) => series.find((s) => s.id === id)?.title_en || id;

  return (
    <>
      <PageHead
        title="Shorts"
        sub="Endless vertical clips. Each one sends viewers to its series (“Watch full story”)."
        actions={
          <Link className="btn dark" to="/shorts/new">
            <Icon name="plus" /> New short
          </Link>
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      <div className="card">
        <div className="toolbar">
          <input className="input search" placeholder="Search shorts…" value={q} onChange={(e) => setQ(e.target.value)} />
          <select className="select" style={{ width: 'auto' }} value={status} onChange={(e) => setStatus(e.target.value as Status | 'all')}>
            <option value="all">Any status</option>
            <option value="pending_review">Pending review</option>
            <option value="published">Published</option>
            <option value="rejected">Rejected</option>
          </select>
          <span className="muted small" style={{ marginLeft: 'auto' }}>
            {rows.length} shorts
          </span>
        </div>
        {loading && !data ? (
          <SkeletonRows />
        ) : rows.length === 0 ? (
          <Empty icon="shorts">No shorts yet.</Empty>
        ) : (
          <div className="table-wrap">
            <table className="table responsive">
              <thead>
                <tr>
                  <th>Short</th>
                  <th>Series</th>
                  <th>Status</th>
                  <th>Publish (IST)</th>
                  <th className="num">Length</th>
                  <th className="num">Likes</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((s) => (
                  <tr key={s.id} style={{ cursor: 'pointer' }} onClick={() => nav(`/shorts/${s.id}`)}>
                    <td className="full">
                      <div className="cell-title">
                        <Thumb src={s.poster_url} seed={s.series_id} label="▶" />
                        <div style={{ minWidth: 0 }}>
                          <div className="t hi">{s.title}</div>
                          <div className="s">{s.title_en || s.id}</div>
                        </div>
                      </div>
                    </td>
                    <td className="small">{sTitle(s.series_id)}</td>
                    <td>
                      <StatusBadge status={s.status} publishAt={s.publish_at} />
                    </td>
                    <td className="nowrap small">{formatIst(s.publish_at, false)}</td>
                    <td className="num hide-sm">{formatDuration(s.duration_sec)}</td>
                    <td className="num hide-sm">{compactIndian(s.likes)}</td>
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
