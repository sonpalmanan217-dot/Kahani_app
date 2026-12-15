import { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { api, emptySeries, explainError, type Episode, type Series } from '../api';
import { Icon } from '../components/Icon';
import { PosterField } from '../components/Upload';
import { useToast } from '../components/toastContext';
import { AccessBadge, Alert, Check, Empty, Field, PageHead, SkeletonRows, Spinner, StatusBadge, Thumb } from '../components/ui';
import { formatDuration, parseTags } from '../lib/format';
import { formatIst } from '../lib/ist';
import { useAsync } from '../lib/useAsync';
import { useDragReorder } from '../lib/useDragReorder';
import { isValidId, slugify, validateSeries, type Errors } from '../lib/validation';

export default function SeriesEdit() {
  const { id = '' } = useParams();
  const isNew = id === 'new';
  const nav = useNavigate();
  const toast = useToast();
  const genres = useAsync(() => api.listGenres(), []);
  const loaded = useAsync(() => (isNew ? Promise.resolve(emptySeries()) : api.getSeries(id)), [id]);
  const [s, setS] = useState<Series | null>(null);
  const [tags, setTags] = useState('');
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    if (loaded.data) {
      setS(loaded.data);
      setTags(loaded.data.tags.join(', '));
    }
  }, [loaded.data]);

  if (loaded.error) return <Alert kind="bad">{loaded.error}</Alert>;
  if (!loaded.loading && loaded.data === null)
    return (
      <Empty icon="series" action={<Link to="/series">Back to series</Link>}>
        Series "{id}" not found.
      </Empty>
    );
  if (!s) return <SkeletonRows rows={6} />;

  const set = (patch: Partial<Series>) => setS((x) => (x ? { ...x, ...patch } : x));

  const save = async () => {
    const row = { ...s, tags: parseTags(tags) };
    const e = validateSeries(row);
    setErrors(e);
    if (Object.keys(e).length) return;
    setBusy(true);
    setErr(null);
    try {
      await api.saveSeries(row, isNew, loaded.data);
      toast.push(isNew ? 'Series created' : 'Series saved');
      if (isNew) nav(`/series/${row.id}`, { replace: true });
      else void loaded.reload();
    } catch (ex) {
      setErr(explainError(ex));
    } finally {
      setBusy(false);
    }
  };

  const remove = async () => {
    if (!confirm(`Delete "${s.title_en || s.id}" and ALL its episodes and shorts? This cannot be undone.`)) return;
    try {
      await api.deleteSeries(s.id);
      toast.push('Series deleted');
      nav('/series');
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    }
  };

  return (
    <>
      <PageHead
        crumbs={
          <>
            <Link to="/series">Series</Link> <Icon name="chevron" className="" /> {isNew ? 'New' : s.id}
          </>
        }
        title={isNew ? 'New series' : <span className="hi">{s.title || s.id}</span>}
        sub={isNew ? 'Hindi and English fields: the app shows the viewer’s language and falls back to the other.' : s.title_en}
        actions={
          <>
            {!isNew && (
              <button className="btn danger" onClick={() => void remove()}>
                <Icon name="trash" /> Delete
              </button>
            )}
            <button className="btn primary" onClick={() => void save()} disabled={busy}>
              {busy && <Spinner />} {isNew ? 'Create series' : 'Save changes'}
            </button>
          </>
        }
      />
      {err && (
        <div style={{ marginBottom: 16 }}>
          <Alert kind="bad">{err}</Alert>
        </div>
      )}
      <div className="split">
        <div className="card card-body form-section">
          <div className="grid grid-2">
            <Field label="Hindi title" error={errors.title}>
              <input className="input hi" value={s.title} onChange={(e) => set({ title: e.target.value })} placeholder="महाभारत की अनकही कथाएँ" />
            </Field>
            <Field label="English title">
              <input
                className="input"
                value={s.title_en}
                onChange={(e) =>
                  set({ title_en: e.target.value, ...(isNew && (!s.id || s.id === slugify(s.title_en)) ? { id: slugify(e.target.value) } : {}) })
                }
                placeholder="Untold Tales of the Mahabharat"
              />
            </Field>
          </div>
          <div className="grid grid-2">
            <Field label="ID" error={errors.id} hint={isNew ? 'Permanent — used in links and episode IDs.' : 'IDs cannot be changed.'}>
              <input
                className={`input mono ${s.id && !isValidId(s.id) ? 'invalid' : ''}`}
                value={s.id}
                readOnly={!isNew}
                onChange={(e) => set({ id: e.target.value.toLowerCase() })}
              />
            </Field>
            <Field label="Genre" error={errors.genre}>
              <select className={`select ${errors.genre ? 'invalid' : ''}`} value={s.genre} onChange={(e) => set({ genre: e.target.value })}>
                <option value="">Choose…</option>
                {genres.data?.map((g) => (
                  <option key={g.id} value={g.id}>
                    {g.title_en} · {g.title}
                  </option>
                ))}
              </select>
            </Field>
          </div>
          <div className="grid grid-2">
            <Field label="Hindi description">
              <textarea className="textarea hi" value={s.description} onChange={(e) => set({ description: e.target.value })} />
            </Field>
            <Field label="English description">
              <textarea className="textarea" value={s.description_en} onChange={(e) => set({ description_en: e.target.value })} />
            </Field>
          </div>
          <div className="grid grid-3">
            <Field label="Planned episodes" error={errors.total_episodes} hint="0 = count published">
              <input className="input" type="number" min={0} value={s.total_episodes} onChange={(e) => set({ total_episodes: Number(e.target.value) })} />
            </Field>
            <Field label="Sort order" error={errors.sort_order} hint="Lower shows first">
              <input className="input" type="number" value={s.sort_order} onChange={(e) => set({ sort_order: Number(e.target.value) })} />
            </Field>
            <Field label="Views (display)">
              <input className="input" type="number" min={0} value={s.views} onChange={(e) => set({ views: Number(e.target.value) })} />
            </Field>
          </div>
          <div className="grid grid-2">
            <Check checked={s.app_only} onChange={(v) => set({ app_only: v })} title="App only" desc="“APP ONLY” badge — not posted in full on Instagram." />
            <Check checked={s.new_ep_daily} onChange={(v) => set({ new_ep_daily: v })} title="New episode daily" desc="“NEW EP DAILY” badge." />
            <Check
              checked={!!s.hidden}
              onChange={(v) => set({ hidden: v })}
              title="Hide series"
              desc="Keep this series and its episodes out of the public catalog."
            />
            {loaded.data?.exclusive && (
              <Check
                checked={!!s.exclusive}
                onChange={(v) => set({ exclusive: v })}
                title="Keep series exclusive"
                desc="Hidden in the free app. Uncheck only if you can release the whole series for free."
              />
            )}
          </div>
          <Field label="Search tags" hint="Comma separated Hinglish words, e.g. karna, krishna">
            <input className="input" value={tags} onChange={(e) => setTags(e.target.value)} />
          </Field>
          <Field label="Trailer URL" hint="Optional ~45 s mp4/HLS.">
            <input className="input" value={s.trailer_url} onChange={(e) => set({ trailer_url: e.target.value })} />
          </Field>
        </div>
        <div className="stack">
          <div className="card card-body">
            <div className="section-title" style={{ marginBottom: 12 }}>
              Poster (9:16)
            </div>
            <PosterField value={s.poster_url} onChange={(url) => set({ poster_url: url })} kind="series" targetId={s.id} seed={s.id} />
            <p className="small muted" style={{ marginTop: 10 }}>
              Uploading sets the URL; press Save to keep it.
            </p>
          </div>
        </div>
      </div>
      {!isNew && <SeriesEpisodes seriesId={s.id} exclusive={!!loaded.data?.exclusive} />}
    </>
  );
}

function SeriesEpisodes({ seriesId, exclusive }: { seriesId: string; exclusive: boolean }) {
  const toast = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => api.listEpisodes({ seriesId }), [seriesId]);
  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const rows = data ?? [];
  const drag = useDragReorder<Episode>(rows, (next) => {
    setData(next);
    setDirty(true);
  });

  const saveOrder = async () => {
    setSaving(true);
    try {
      await api.renumberEpisodes(seriesId, rows.map((e) => e.id));
      toast.push('Episodes renumbered');
      setDirty(false);
      await reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="card" style={{ marginTop: 16 }}>
      <div className="card-head">
        <h2>Episodes</h2>
        {dirty && (
          <>
            <span className="small muted">New order not saved</span>
            <button className="btn sm" onClick={() => void reload().then(() => setDirty(false))}>
              Undo
            </button>
            <button className="btn sm primary" onClick={() => void saveOrder()} disabled={saving}>
              {saving && <Spinner />} Save numbering
            </button>
          </>
        )}
        <Link className="btn sm dark" to={`/episodes/new?series=${seriesId}`}>
          <Icon name="plus" /> Add episode
        </Link>
      </div>
      {error && <Alert kind="bad">{error}</Alert>}
      {loading && !data ? (
        <SkeletonRows rows={4} />
      ) : rows.length === 0 ? (
        <Empty>No episodes yet.</Empty>
      ) : (
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr>
                <th style={{ width: 36 }} />
                <th className="num" style={{ width: 50 }}>
                  #
                </th>
                <th>Title</th>
                <th>Code</th>
                <th>Access</th>
                <th>Status</th>
                <th>Publish (IST)</th>
                <th className="num">Length</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((e, i) => {
                const p = drag.rowProps(i);
                return (
                  <tr key={e.id} {...p}>
                    <td>
                      <span className="drag-handle" title="Drag to renumber">
                        <Icon name="drag" />
                      </span>
                    </td>
                    <td className="num" style={{ fontWeight: 600 }}>
                      {dirty ? <span style={{ color: 'var(--primary)' }}>{i + 1}</span> : e.episode_number}
                    </td>
                    <td>
                      <Link to={`/episodes/${e.id}`} className="cell-title" style={{ color: 'inherit', textDecoration: 'none', minWidth: 200 }}>
                        <Thumb src={e.poster_url} seed={e.series_id} label={String(e.episode_number)} />
                        <div>
                          <div className="t hi">{e.title}</div>
                          <div className="s">{e.title_en}</div>
                        </div>
                      </Link>
                    </td>
                    <td>{e.app_code ? <span className="kcode">{e.app_code}</span> : <span className="muted">—</span>}</td>
                    <td>
                      <AccessBadge access={e.access} exclusive={exclusive} />
                    </td>
                    <td>
                      <StatusBadge status={e.status} publishAt={e.publish_at} />
                    </td>
                    <td className="nowrap small">{formatIst(e.publish_at, false)}</td>
                    <td className="num">{formatDuration(e.duration_sec)}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
