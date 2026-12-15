import { useCallback, useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { api, emptyShort, explainError, type Short, type Status } from '../api';
import { useCatalog } from '../components/catalogContext';
import { Icon } from '../components/Icon';
import { MediaPanel } from '../components/MediaPanel';
import { PosterField } from '../components/Upload';
import { useToast } from '../components/toastContext';
import { Alert, Empty, Field, PageHead, Seg, SkeletonRows, Spinner, StatusBadge } from '../components/ui';
import { formatIst, istLocalToIso, isoToIstLocal } from '../lib/ist';
import { mergePackaged } from '../lib/saveRows';
import { useAsync } from '../lib/useAsync';
import { launchIssue } from '../lib/access';
import { isValidId, slugify, validateShort, type Errors } from '../lib/validation';

export default function ShortEdit() {
  const { id = '' } = useParams();
  const isNew = id === 'new';
  const nav = useNavigate();
  const toast = useToast();
  const cat = useCatalog();
  const series = useAsync(() => api.listSeries(), []);
  const loaded = useAsync(() => (isNew ? Promise.resolve(emptyShort()) : api.getShort(id)), [id]);
  const [s, setS] = useState<Short | null>(null);
  const [publishLocal, setPublishLocal] = useState('');
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const episodes = useAsync(
    () => (s?.series_id ? api.listEpisodes({ seriesId: s.series_id }) : Promise.resolve([])),
    [s?.series_id],
  );

  useEffect(() => {
    if (loaded.data) {
      setS(loaded.data);
      setPublishLocal(isoToIstLocal(loaded.data.publish_at));
    }
  }, [loaded.data]);

  const onPackaged = useCallback(async () => {
    toast.push('Video packaged and ready', 'ok');
    // Merge only the fields the packager writes so unsaved edits are kept.
    const fresh = await api.getShort(id).catch(() => null);
    if (fresh) setS((x) => (x ? mergePackaged(x, fresh) : x));
  }, [toast, id]);

  if (loaded.error) return <Alert kind="bad">{loaded.error}</Alert>;
  if (!loaded.loading && loaded.data === null)
    return (
      <Empty icon="shorts" action={<Link to="/shorts">Back to shorts</Link>}>
        Short "{id}" not found.
      </Empty>
    );
  if (!s) return <SkeletonRows rows={6} />;
  const set = (patch: Partial<Short>) => setS((x) => (x ? { ...x, ...patch } : x));

  const save = async (statusOverride?: Status) => {
    const row = { ...s, status: statusOverride ?? s.status };
    if (row.status === 'published') {
      const issue = launchIssue(series.data?.find((x) => x.id === row.series_id));
      if (issue) return setErr(issue);
      if (row.episode_id) {
        const part = episodes.data?.find((x) => x.id === row.episode_id && x.series_id === row.series_id);
        if (!part || part.access !== 'free' || part.status !== 'published') {
          return setErr('Link this Short to a published free episode in the same series.');
        }
      }
    }
    const e = validateShort({ ...row, publish_at_local: publishLocal });
    setErrors(e);
    if (Object.keys(e).length) return setErr('Please fix the highlighted fields.');
    row.publish_at = istLocalToIso(publishLocal)!;
    setBusy(true);
    setErr(null);
    try {
      const saved = await api.saveShort(row, isNew);
      toast.push(isNew ? 'Short created — now upload the clip' : 'Short saved');
      if (isNew) nav(`/shorts/${saved.id}`, { replace: true });
      else {
        setS(saved);
        cat.refreshPending();
      }
    } catch (ex) {
      setErr(explainError(ex));
    } finally {
      setBusy(false);
    }
  };

  const remove = async () => {
    if (!confirm(`Delete short “${s.title_en || s.title}”?`)) return;
    try {
      await api.deleteShort(s.id);
      toast.push('Short deleted');
      nav('/shorts');
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    }
  };

  const iso = istLocalToIso(publishLocal);

  return (
    <>
      <PageHead
        crumbs={
          <>
            <Link to="/shorts">Shorts</Link> <Icon name="chevron" className="" /> {isNew ? 'New' : s.id}
          </>
        }
        title={isNew ? 'New short' : <span className="hi">{s.title || s.id}</span>}
        sub={isNew ? 'Save the details, then upload the clip.' : <StatusBadge status={s.status} publishAt={s.publish_at} />}
        actions={
          <>
            {!isNew && (
              <button className="btn danger icon" onClick={() => void remove()} aria-label="Delete short">
                <Icon name="trash" />
              </button>
            )}
            {!isNew && s.status === 'pending_review' && (
              <button className="btn ok" onClick={() => void save('published')} disabled={busy}>
                <Icon name="check" /> Save & approve
              </button>
            )}
            <button className="btn primary" onClick={() => void save()} disabled={busy}>
              {busy && <Spinner />} {isNew ? 'Create short' : 'Save changes'}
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
            <Field label="Series" error={errors.series_id} hint="“Watch full story” opens this series at episode 1.">
              <select className={`select ${errors.series_id ? 'invalid' : ''}`} value={s.series_id} onChange={(e) => set({ series_id: e.target.value, episode_id: null })}>
                <option value="">Choose…</option>
                {series.data?.map((x) => (
                  <option key={x.id} value={x.id}>
                    {x.title_en || x.title}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="From episode" hint="Optional: the episode this clip is cut from.">
              <select className="select" value={s.episode_id ?? ''} onChange={(e) => set({ episode_id: e.target.value || null })} disabled={!s.series_id}>
                <option value="">—</option>
                {episodes.data?.map((e) => (
                  <option key={e.id} value={e.id}>
                    Ep {e.episode_number} · {e.title_en || e.title}
                  </option>
                ))}
              </select>
            </Field>
          </div>
          <div className="grid grid-2">
            <Field label="Hindi title" error={errors.title}>
              <input className={`input hi ${errors.title ? 'invalid' : ''}`} value={s.title} onChange={(e) => set({ title: e.target.value })} />
            </Field>
            <Field label="English title">
              <input
                className="input"
                value={s.title_en}
                onChange={(e) =>
                  set({
                    title_en: e.target.value,
                    ...(isNew && (!s.id || s.id === `sh-${slugify(s.title_en)}`) ? { id: `sh-${slugify(e.target.value)}` } : {}),
                  })
                }
              />
            </Field>
          </div>
          <Field label="ID" error={errors.id} hint={isNew ? 'Permanent.' : 'IDs cannot be changed.'}>
            <input className={`input mono ${s.id && !isValidId(s.id) ? 'invalid' : ''}`} value={s.id} readOnly={!isNew} onChange={(e) => set({ id: e.target.value.toLowerCase() })} />
          </Field>
          <div className="grid grid-2">
            <Field label="Hindi caption">
              <textarea className="textarea hi" value={s.caption} onChange={(e) => set({ caption: e.target.value })} />
            </Field>
            <Field label="English caption">
              <textarea className="textarea" value={s.caption_en} onChange={(e) => set({ caption_en: e.target.value })} />
            </Field>
          </div>
          <div className="grid grid-2">
            <Field label="Publish at (IST)" error={errors.publish_at} hint={iso ? formatIst(iso) : 'India Standard Time'}>
              <input className="input" type="datetime-local" value={publishLocal} onChange={(e) => setPublishLocal(e.target.value)} />
            </Field>
            <Field label="Duration (seconds)">
              <input className="input" type="number" min={0} value={s.duration_sec} onChange={(e) => set({ duration_sec: Number(e.target.value) })} />
            </Field>
          </div>
          <Field label="Status">
            <Seg<Status>
              value={s.status}
              onChange={(v) => set({ status: v })}
              options={[
                { value: 'pending_review', label: 'Pending review' },
                { value: 'published', label: 'Published' },
                { value: 'rejected', label: 'Rejected' },
              ]}
            />
          </Field>
        </div>
        <div className="stack">
          <section className="card">
            <div className="card-head">
              <h2>Clip</h2>
            </div>
            <div className="card-body">
              <MediaPanel
                kind="short"
                id={s.id}
                saved={!isNew}
                mediaPath={s.media_path}
                mediaVer={s.media_ver}
                videoUrl={s.video_url}
                onPackaged={onPackaged}
              />
            </div>
          </section>
          <section className="card">
            <div className="card-head">
              <h2>Poster</h2>
            </div>
            <div className="card-body">
              <PosterField value={s.poster_url} onChange={(url) => set({ poster_url: url })} kind="short" targetId={s.id} seed={s.series_id} />
            </div>
          </section>
        </div>
      </div>
    </>
  );
}
