import { useState } from 'react';
import { Link } from 'react-router-dom';
import { api, explainError, type Access, type Status } from '../api';
import { useCatalog } from '../components/catalogContext';
import { HlsPlayer } from '../components/HlsPlayer';
import { Icon } from '../components/Icon';
import { Modal } from '../components/Modal';
import { useToast } from '../components/toastContext';
import { AccessBadge, Alert, Empty, PageHead, Seg, SkeletonRows, Spinner, Thumb } from '../components/ui';
import { launchIssue } from '../lib/access';
import { formatDuration, timeAgo } from '../lib/format';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';

interface Item {
  kind: 'episode' | 'short';
  id: string;
  title: string;
  title_en: string;
  series_id: string;
  sub: string;
  poster_url: string;
  publish_at: string;
  created_at?: string;
  source: string;
  access?: Access;
  episode_id?: string | null;
  duration_sec: number;
  hasVideo: boolean;
}

export default function Review() {
  const toast = useToast();
  const cat = useCatalog();
  const [tab, setTab] = useState<'episode' | 'short'>('episode');
  const [sel, setSel] = useState<Set<string>>(new Set());
  const [busy, setBusy] = useState<string | null>(null);
  const [approvedCount, setApprovedCount] = useState(0);
  const [preview, setPreview] = useState<Item | null>(null);
  const { data, error, loading, reload } = useAsync(
    () => Promise.all([api.listEpisodes({ status: 'pending_review' }), api.listShorts({ status: 'pending_review' }), api.listSeries()]),
    [],
  );
  const [eps, shorts, series] = data ?? [[], [], []];
  const sTitle = (id: string) => series.find((s) => s.id === id)?.title_en || id;
  const items: Item[] =
    tab === 'episode'
      ? eps.map((e) => ({
          kind: 'episode',
          id: e.id,
          title: e.title,
          title_en: e.title_en,
          series_id: e.series_id,
          sub: `${sTitle(e.series_id)} · Ep ${e.episode_number}${e.app_code ? ` · ${e.app_code}` : ''}`,
          poster_url: e.poster_url,
          publish_at: e.publish_at,
          created_at: e.created_at,
          source: e.source,
          access: e.access,
          duration_sec: e.duration_sec,
          hasVideo: !!(e.media_path || e.video_url),
        }))
      : shorts.map((s) => ({
          kind: 'short',
          episode_id: s.episode_id,
          id: s.id,
          title: s.title,
          title_en: s.title_en,
          series_id: s.series_id,
          sub: sTitle(s.series_id),
          poster_url: s.poster_url,
          publish_at: s.publish_at,
          created_at: s.created_at,
          source: s.source,
          duration_sec: s.duration_sec,
          hasVideo: !!(s.media_path || s.video_url),
        }));

  const allOn = items.length > 0 && items.every((i) => sel.has(i.id));
  const toggle = (id: string) =>
    setSel((s) => {
      const n = new Set(s);
      if (n.has(id)) n.delete(id);
      else n.add(id);
      return n;
    });

  const act = async (ids: string[], status: Status) => {
    if (!ids.length) return;
    if (status === 'rejected' && ids.length > 1 && !confirm(`Reject ${ids.length} items?`)) return;
    setBusy(ids.length > 1 ? `bulk-${status}` : `${ids[0]}-${status}`);
    try {
      // Check the entire selection before sending a bulk approval.
      if (status === 'published') {
        for (const id of ids) {
          const item = items.find((i) => i.id === id);
          if (!item) throw new Error('Refresh the queue before approving this selection.');
          const issue = launchIssue(series.find((s) => s.id === item.series_id), item.access);
          if (issue) throw new Error(item.id + ' — ' + issue);
          if (item.episode_id) {
            const part = await api.getEpisode(item.episode_id);
            if (!part || part.series_id !== item.series_id || part.access !== 'free' || part.status !== 'published') {
              throw new Error('Check the linked episode for ' + item.id + '. Approve that free episode first.');
            }
          }
        }
      }
      if (tab === 'episode') await api.setEpisodeStatus(ids, status);
      else await api.setShortStatus(ids, status);
      toast.push(`${status === 'published' ? 'Approved' : 'Rejected'} ${ids.length} ${tab === 'episode' ? 'episode' : 'short'}${ids.length > 1 ? 's' : ''}`);
      if (status === 'published') setApprovedCount((c) => c + ids.length);
      setSel(new Set());
      cat.refreshPending();
      await reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    } finally {
      setBusy(null);
    }
  };

  return (
    <>
      <PageHead
        title="Review queue"
        sub="Uploads from Hermes land here as “pending review”. Approve to publish at their scheduled time."
        actions={
          <Seg
            value={tab}
            onChange={(v) => {
              setTab(v);
              setSel(new Set());
            }}
            options={[
              { value: 'episode', label: `Episodes${eps.length ? ` · ${eps.length}` : ''}` },
              { value: 'short', label: `Shorts${shorts.length ? ` · ${shorts.length}` : ''}` },
            ]}
          />
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      {approvedCount > 0 && (
        <div style={{ marginBottom: 16 }}>
          <Alert kind="ok" title={`${approvedCount} approved.`}>
            Phones load the published catalog snapshot, so publish it now to make them appear.{' '}
            <button className="btn sm dark" style={{ marginLeft: 8 }} onClick={() => void cat.publish().then(() => setApprovedCount(0))} disabled={cat.publishing}>
              {cat.publishing ? <Spinner /> : <Icon name="rocket" />} Publish catalog
            </button>
          </Alert>
        </div>
      )}
      <div className="card">
        {loading && !data ? (
          <SkeletonRows />
        ) : items.length === 0 ? (
          <Empty icon="check">All caught up — nothing waiting for review.</Empty>
        ) : (
          <div className="table-wrap">
            <table className="table responsive">
              <thead>
                <tr>
                  <th className="check-col">
                    <input
                      type="checkbox"
                      aria-label="Select all"
                      checked={allOn}
                      onChange={() => setSel(allOn ? new Set() : new Set(items.map((i) => i.id)))}
                    />
                  </th>
                  <th>{tab === 'episode' ? 'Episode' : 'Short'}</th>
                  <th>Will go live (IST)</th>
                  <th>Video</th>
                  <th>Uploaded</th>
                  <th style={{ textAlign: 'right' }}>Decision</th>
                </tr>
              </thead>
              <tbody>
                {items.map((i) => (
                  <tr key={i.id}>
                    <td className="check-col">
                      <input type="checkbox" aria-label={`Select ${i.id}`} checked={sel.has(i.id)} onChange={() => toggle(i.id)} />
                    </td>
                    <td className="full">
                      <div className="cell-title">
                        <button
                          className="btn ghost"
                          style={{ padding: 0, height: 'auto', border: 0 }}
                          onClick={() => setPreview(i)}
                          aria-label="Preview"
                          title="Preview"
                        >
                          <Thumb src={i.poster_url} seed={i.series_id} label="▶" />
                        </button>
                        <div style={{ minWidth: 0 }}>
                          <Link to={`/${i.kind === 'episode' ? 'episodes' : 'shorts'}/${i.id}`} className="t hi" style={{ color: 'inherit', display: 'block' }}>
                            {i.title}
                          </Link>
                          <div className="s">
                            {i.title_en ? `${i.title_en} · ` : ''}
                            {i.sub}
                          </div>
                          <div className="row tight" style={{ marginTop: 4 }}>
                            {i.access && <AccessBadge access={i.access} />}
                            <span className="badge">{i.source}</span>
                          </div>
                        </div>
                      </div>
                    </td>
                    <td className="small nowrap">{formatIst(i.publish_at, false)}</td>
                    <td className="small">
                      {i.hasVideo ? (
                        <span className="badge ok">{formatDuration(i.duration_sec)}</span>
                      ) : (
                        <span className="badge warn">No video</span>
                      )}
                    </td>
                    <td className="small muted nowrap hide-sm">{timeAgo(i.created_at)}</td>
                    <td className="full">
                      <div className="row tight" style={{ justifyContent: 'flex-end' }}>
                        <button className="btn sm danger" disabled={!!busy} onClick={() => void act([i.id], 'rejected')}>
                          {busy === `${i.id}-rejected` ? <Spinner /> : <Icon name="x" />} Reject
                        </button>
                        <button className="btn sm primary" disabled={!!busy} onClick={() => void act([i.id], 'published')}>
                          {busy === `${i.id}-published` ? <Spinner /> : <Icon name="check" />} Approve
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
      {sel.size > 0 && (
        <div className="bulkbar">
          <b style={{ flex: 1 }}>{sel.size} selected</b>
          <button className="btn sm" onClick={() => setSel(new Set())}>
            Clear
          </button>
          <button className="btn sm" disabled={!!busy} onClick={() => void act([...sel], 'rejected')}>
            {busy === 'bulk-rejected' ? <Spinner /> : <Icon name="x" />} Reject all
          </button>
          <button className="btn sm primary" disabled={!!busy} onClick={() => void act([...sel], 'published')}>
            {busy === 'bulk-published' ? <Spinner /> : <Icon name="check" />} Approve all
          </button>
        </div>
      )}
      {preview && (
        <Modal title={<span className="hi">{preview.title}</span>} onClose={() => setPreview(null)}>
          <HlsPlayer kind={preview.kind} id={preview.id} disabled={!preview.hasVideo} hint="No video uploaded yet." />
          <p className="small muted" style={{ textAlign: 'center' }}>
            {preview.sub}
          </p>
        </Modal>
      )}
    </>
  );
}
