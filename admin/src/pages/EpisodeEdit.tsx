import { useCallback, useEffect, useRef, useState } from 'react';
import { Link, useNavigate, useParams, useSearchParams } from 'react-router-dom';
import { api, emptyEpisode, explainError, type Access, type Episode, type Status } from '../api';
import { useCatalog } from '../components/catalogContext';
import { Icon } from '../components/Icon';
import { MediaPanel } from '../components/MediaPanel';
import { PosterField } from '../components/Upload';
import { useToast } from '../components/toastContext';
import { Alert, Check, Empty, Field, PageHead, Seg, SkeletonRows, Spinner, StatusBadge } from '../components/ui';
import { defaultAccessFor } from '../lib/access';
import { parseTags } from '../lib/format';
import { formatIst, istDate, istLocalToIso, isoToIstLocal, nextIstSlot } from '../lib/ist';
import { isValidKCode, normalizeKCode, suggestNextKCode } from '../lib/kcode';
import { mergePackaged } from '../lib/saveRows';
import { useAsync } from '../lib/useAsync';
import { isValidId, premiumPlacement, PREMIUM_OUTSIDE_EXCLUSIVE, suggestEpisodeId, validateEpisode, type Errors } from '../lib/validation';

type CodeState = 'idle' | 'checking' | 'free' | 'taken' | 'invalid';

export default function EpisodeEdit() {
  const { id = '' } = useParams();
  const [params] = useSearchParams();
  const isNew = id === 'new';
  const nav = useNavigate();
  const toast = useToast();
  const cat = useCatalog();
  const series = useAsync(() => api.listSeries(), []);
  const loaded = useAsync(() => (isNew ? Promise.resolve(null) : api.getEpisode(id)), [id]);

  const [ep, setEp] = useState<Episode | null>(null);
  const [publishLocal, setPublishLocal] = useState('');
  const [tags, setTags] = useState('');
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [codeState, setCodeState] = useState<CodeState>('idle');
  const idTouched = useRef(false);
  // New episodes: access follows the number (1–2 free, 3+ ad) until the admin picks one.
  const accessTouched = useRef(false);

  // Initialise the form (new: next number in the chosen series, next 6 AM IST slot).
  useEffect(() => {
    if (!isNew) {
      if (loaded.data) {
        setEp(loaded.data);
        setPublishLocal(isoToIstLocal(loaded.data.publish_at));
        setTags(loaded.data.tags.join(', '));
      }
      return;
    }
    const sid = params.get('series') ?? '';
    const blank = emptyEpisode(sid);
    setEp({ ...blank, access: defaultAccessFor(blank.episode_number) });
    setPublishLocal(nextIstSlot(6));
    setTags('');
    idTouched.current = false;
    accessTouched.current = false;
  }, [isNew, loaded.data, params]);

  const applySeries = useCallback(async (sid: string) => {
    if (!sid) return setEp((x) => (x ? { ...x, series_id: '' } : x));
    try {
      const list = await api.listEpisodes({ seriesId: sid });
      const n = list.reduce((m, e) => Math.max(m, e.episode_number), 0) + 1;
      setEp((x) =>
        x
          ? {
              ...x,
              series_id: sid,
              episode_number: n,
              id: idTouched.current ? x.id : suggestEpisodeId(sid, n),
              access: accessTouched.current ? x.access : defaultAccessFor(n),
            }
          : x,
      );
    } catch {
      setEp((x) => (x ? { ...x, series_id: sid } : x));
    }
  }, []);

  useEffect(() => {
    const sid = params.get('series');
    if (isNew && sid) void applySeries(sid);
  }, [isNew, params, applySeries]);

  // Live K-code uniqueness check (debounced).
  const code = ep?.app_code ?? '';
  const epId = ep?.id;
  useEffect(() => {
    if (!code) return setCodeState('idle');
    if (!isValidKCode(code)) return setCodeState('invalid');
    setCodeState('checking');
    let alive = true;
    const t = setTimeout(() => {
      api
        .isAppCodeTaken(code, isNew ? undefined : epId)
        .then((taken) => alive && setCodeState(taken ? 'taken' : 'free'))
        .catch(() => alive && setCodeState('idle'));
    }, 350);
    return () => {
      alive = false;
      clearTimeout(t);
    };
  }, [code, epId, isNew]);

  const onPackaged = useCallback(async () => {
    toast.push('Video packaged and ready', 'ok');
    // Merge only the fields the packager writes so unsaved edits are kept.
    const fresh = await api.getEpisode(id).catch(() => null);
    if (fresh) setEp((x) => (x ? mergePackaged(x, fresh) : x));
  }, [toast, id]);

  if (loaded.error) return <Alert kind="bad">{loaded.error}</Alert>;
  if (!isNew && !loaded.loading && loaded.data === null)
    return (
      <Empty action={<Link to="/episodes">Back to episodes</Link>}>
        Episode "{id}" not found.
      </Empty>
    );
  if (!ep) return <SkeletonRows rows={8} />;

  const set = (patch: Partial<Episode>) => setEp((x) => (x ? { ...x, ...patch } : x));
  const seriesRow = series.data?.find((s) => s.id === ep.series_id);
  const placement = premiumPlacement({
    access: ep.access,
    series_id: ep.series_id,
    series_exclusive: seriesRow ? seriesRow.exclusive === true : undefined,
    stored_access: isNew ? undefined : loaded.data?.access,
    stored_series_id: isNew ? undefined : loaded.data?.series_id,
  });

  const suggest = async () => {
    try {
      const codes = await api.listAppCodes();
      set({ app_code: suggestNextKCode(codes.map((c) => c.app_code)) });
    } catch (e) {
      toast.push(explainError(e), 'bad');
    }
  };

  const save = async (statusOverride?: Status) => {
    const draft = {
      ...ep,
      status: statusOverride ?? ep.status,
      app_code: ep.app_code ? normalizeKCode(ep.app_code) : null,
      tags: parseTags(tags),
      todays_pick_date: ep.todays_pick_date || null,
    };
    const e = validateEpisode({
      ...draft,
      app_code: draft.app_code ?? '',
      publish_at_local: publishLocal,
      todays_pick_date: draft.todays_pick_date ?? '',
      series_exclusive: seriesRow ? seriesRow.exclusive === true : undefined,
      stored_access: isNew ? undefined : loaded.data?.access,
      stored_series_id: isNew ? undefined : loaded.data?.series_id,
    });
    if (codeState === 'taken') e.app_code = `${draft.app_code} is already used by another episode`;
    setErrors(e);
    if (Object.keys(e).length) {
      setErr('Please fix the highlighted fields.');
      return;
    }
    draft.publish_at = istLocalToIso(publishLocal)!;
    setBusy(true);
    setErr(null);
    try {
      if (draft.app_code && (await api.isAppCodeTaken(draft.app_code, isNew ? undefined : draft.id))) {
        setErrors({ app_code: `${draft.app_code} is already used by another episode` });
        throw new Error('That app code is taken.');
      }
      const saved = await api.saveEpisode(draft, isNew);
      toast.push(isNew ? 'Episode created — now upload the video' : 'Episode saved');
      if (isNew) nav(`/episodes/${saved.id}`, { replace: true });
      else {
        setEp(saved);
        cat.refreshPending();
      }
    } catch (ex) {
      setErr(explainError(ex));
    } finally {
      setBusy(false);
    }
  };

  const remove = async () => {
    if (!confirm(`Delete episode ${ep.episode_number} “${ep.title_en || ep.title}”? This cannot be undone.`)) return;
    try {
      await api.deleteEpisode(ep.id);
      toast.push('Episode deleted');
      nav(`/series/${ep.series_id}`);
    } catch (ex) {
      toast.push(explainError(ex), 'bad');
    }
  };

  const publishIso = istLocalToIso(publishLocal);

  return (
    <>
      <PageHead
        crumbs={
          <>
            <Link to="/episodes">Episodes</Link>
            {seriesRow && (
              <>
                <Icon name="chevron" className="" />
                <Link to={`/series/${seriesRow.id}`}>{seriesRow.title_en || seriesRow.id}</Link>
              </>
            )}
            <Icon name="chevron" className="" /> {isNew ? 'New' : `Ep ${ep.episode_number}`}
          </>
        }
        title={isNew ? 'New episode' : <span className="hi">{ep.title || ep.id}</span>}
        sub={
          isNew ? (
            'Save the details, then upload the video.'
          ) : (
            <span className="row tight">
              <StatusBadge status={ep.status} publishAt={ep.publish_at} />
              <span>{ep.title_en}</span>
              {ep.source === 'hermes' && <span className="badge">from Hermes</span>}
            </span>
          )
        }
        actions={
          <>
            {!isNew && (
              <button className="btn danger icon" onClick={() => void remove()} aria-label="Delete episode" title="Delete">
                <Icon name="trash" />
              </button>
            )}
            {!isNew && ep.status === 'pending_review' && (
              <button className="btn ok" onClick={() => void save('published')} disabled={busy}>
                <Icon name="check" /> Save & approve
              </button>
            )}
            <button className="btn primary" onClick={() => void save()} disabled={busy}>
              {busy && <Spinner />} {isNew ? 'Create episode' : 'Save changes'}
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
        <div className="stack">
          <section className="card">
            <div className="card-head">
              <h2>Basics</h2>
            </div>
            <div className="card-body form-section">
              <div className="grid grid-2">
                <Field label="Series" error={errors.series_id}>
                  <select
                    className={`select ${errors.series_id ? 'invalid' : ''}`}
                    value={ep.series_id}
                    disabled={!isNew}
                    onChange={(e) => void applySeries(e.target.value)}
                  >
                    <option value="">Choose…</option>
                    {series.data?.map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.title_en || s.title}
                      </option>
                    ))}
                  </select>
                </Field>
                <Field label="Episode number" error={errors.episode_number} hint={isNew ? undefined : 'Reorder on the series page.'}>
                  <input
                    className="input"
                    type="number"
                    min={1}
                    value={ep.episode_number}
                    onChange={(e) => {
                      const n = Number(e.target.value);
                      set({
                        episode_number: n,
                        ...(isNew && !idTouched.current && ep.series_id ? { id: suggestEpisodeId(ep.series_id, n) } : {}),
                        ...(isNew && !accessTouched.current ? { access: defaultAccessFor(n) } : {}),
                      });
                    }}
                  />
                </Field>
              </div>
              <Field label="Episode ID" error={errors.id} hint={isNew ? 'Permanent: used in share links.' : 'IDs cannot be changed.'}>
                <input
                  className={`input mono ${ep.id && !isValidId(ep.id) ? 'invalid' : ''}`}
                  value={ep.id}
                  readOnly={!isNew}
                  onChange={(e) => {
                    idTouched.current = true;
                    set({ id: e.target.value.toLowerCase() });
                  }}
                />
              </Field>
              <div className="grid grid-2">
                <Field label="Hindi title" error={errors.title}>
                  <input className={`input hi ${errors.title ? 'invalid' : ''}`} value={ep.title} onChange={(e) => set({ title: e.target.value })} placeholder="कर्ण का अंतिम दान" />
                </Field>
                <Field label="English title" hint="Also used by search.">
                  <input className="input" value={ep.title_en} onChange={(e) => set({ title_en: e.target.value })} placeholder="Karna's Last Gift" />
                </Field>
                <Field label="Hindi summary">
                  <textarea className="textarea hi" value={ep.summary} onChange={(e) => set({ summary: e.target.value })} />
                </Field>
                <Field label="English summary">
                  <textarea className="textarea" value={ep.summary_en} onChange={(e) => set({ summary_en: e.target.value })} />
                </Field>
                <Field label="Hindi cliffhanger" hint="End screen + share caption hook.">
                  <input className="input hi" value={ep.cliffhanger} onChange={(e) => set({ cliffhanger: e.target.value })} />
                </Field>
                <Field label="English cliffhanger">
                  <input className="input" value={ep.cliffhanger_en} onChange={(e) => set({ cliffhanger_en: e.target.value })} placeholder="Who was the beggar at Karna's side?" />
                </Field>
              </div>
              <div className="grid grid-2">
                <Field label="Duration (seconds)" error={errors.duration_sec} hint="Filled automatically after packaging.">
                  <input className="input" type="number" min={0} value={ep.duration_sec} onChange={(e) => set({ duration_sec: Number(e.target.value) })} />
                </Field>
                <Field label="Search tags" hint="Comma separated Hinglish words.">
                  <input className="input" value={tags} onChange={(e) => setTags(e.target.value)} placeholder="karna, daan" />
                </Field>
              </div>
            </div>
          </section>

          <section className="card">
            <div className="card-head">
              <h2>Instagram & app code</h2>
            </div>
            <div className="card-body form-section">
              <Field
                label="App code"
                error={errors.app_code}
                hint={
                  codeState === 'checking' ? (
                    'Checking…'
                  ) : codeState === 'free' ? (
                    <span className="code-state ok">
                      <Icon name="check" className="" /> {ep.app_code} is free
                    </span>
                  ) : codeState === 'taken' ? (
                    <span className="code-state bad">{ep.app_code} is already used</span>
                  ) : codeState === 'invalid' ? (
                    <span className="code-state bad">Format: K + 2–5 digits</span>
                  ) : (
                    'Shown on the reel. Typing it in the app’s search jumps here.'
                  )
                }
              >
                <div className="input-group">
                  <input
                    className={`input mono ${codeState === 'taken' || codeState === 'invalid' ? 'invalid' : ''}`}
                    style={{ maxWidth: 180 }}
                    value={ep.app_code ?? ''}
                    onChange={(e) => set({ app_code: normalizeKCode(e.target.value) || null })}
                    placeholder="K482"
                  />
                  <button type="button" className="btn" onClick={() => void suggest()}>
                    Suggest next
                  </button>
                  {ep.app_code && (
                    <button type="button" className="btn ghost" onClick={() => set({ app_code: null })}>
                      Clear
                    </button>
                  )}
                </div>
              </Field>
              <div className="grid grid-2">
                <Field label="Hindi part label" error={errors.part_label}>
                  <input className="input hi" value={ep.part_label} onChange={(e) => set({ part_label: e.target.value })} placeholder="भाग 2" />
                </Field>
                <Field label="English part label">
                  <input className="input" value={ep.part_label_en} onChange={(e) => set({ part_label_en: e.target.value })} placeholder="Part 2" />
                </Field>
              </div>
              <Check
                checked={!!ep.instagram_part2}
                onChange={(v) => set({ instagram_part2: v })}
                title="Show in “From Instagram · Part 2s”"
                desc="Home row for viewers arriving from a reel."
              />
            </div>
          </section>

          <section className="card">
            <div className="card-head">
              <h2>Access & schedule</h2>
            </div>
            <div className="card-body form-section">
              <Field label="Who can watch">
                <Seg<Access>
                  value={ep.access}
                  onChange={(v) => {
                    accessTouched.current = true;
                    set({ access: v });
                  }}
                  options={[
                    { value: 'free', label: 'Free' },
                    { value: 'ad', label: 'Ad unlock' },
                    { value: 'premium', label: 'Premium only' },
                  ]}
                />
              </Field>
              <p className="small muted" style={{ marginTop: -6 }}>
                {ep.access === 'free'
                  ? 'Everyone can watch.'
                  : ep.access === 'ad'
                    ? 'Free viewers watch a rewarded ad to unlock. One ad opens this and the next ad parts of the series (3 by default). Premium members watch directly.'
                    : 'Only Premium members. Free viewers see the unlock sheet.'}
                {isNew && !accessTouched.current ? ' Default for new episodes: parts 1–2 free, 3 onwards ad unlock.' : ''}
              </p>
              {seriesRow?.exclusive && (
                <Alert kind="info">This series is Premium exclusive: every episode is Premium only, whatever is picked here.</Alert>
              )}
              {seriesRow && !seriesRow.exclusive && ep.access === 'premium' && (
                // An older Premium row in a normal series can still be saved (as the database
                // allows); only making a part Premium here, or moving it, is blocked.
                <Alert kind={placement === 'warn' ? 'warn' : 'bad'}>
                  {PREMIUM_OUTSIDE_EXCLUSIVE}
                  {placement === 'warn' ? ' It was already Premium only, so you can still save other changes.' : ''}
                </Alert>
              )}
              <div className="grid grid-2">
                <Field
                  label="Publish at (IST)"
                  error={errors.publish_at}
                  hint={publishIso ? `${formatIst(publishIso)} · Hidden from everyone (Premium too) until then.` : 'India Standard Time'}
                >
                  <input
                    className={`input ${errors.publish_at ? 'invalid' : ''}`}
                    type="datetime-local"
                    value={publishLocal}
                    onChange={(e) => setPublishLocal(e.target.value)}
                  />
                </Field>
                <Field label="Quick set">
                  <div className="row tight">
                    <button type="button" className="btn sm" onClick={() => setPublishLocal(isoToIstLocal(new Date().toISOString()))}>
                      Now
                    </button>
                    <button type="button" className="btn sm" onClick={() => setPublishLocal(nextIstSlot(6))}>
                      Next 6 AM
                    </button>
                    <button type="button" className="btn sm" onClick={() => setPublishLocal(nextIstSlot(19))}>
                      Next 7 PM
                    </button>
                  </div>
                </Field>
              </div>
              <Field label="Status" error={errors.status}>
                <Seg<Status>
                  value={ep.status}
                  onChange={(v) => set({ status: v })}
                  options={[
                    { value: 'pending_review', label: 'Pending review' },
                    { value: 'published', label: 'Published' },
                    { value: 'rejected', label: 'Rejected' },
                  ]}
                />
              </Field>
            </div>
          </section>

          <section className="card">
            <div className="card-head">
              <h2>Home placement</h2>
            </div>
            <div className="card-body form-section">
              <Check checked={!!ep.featured} onChange={(v) => set({ featured: v })} title="Featured" desc="Eligible for the Home hero banner." />
              <Field label="Today's pick date (IST)" error={errors.todays_pick_date} hint="The app shows this episode as “Today's pick” on that date.">
                <div className="input-group">
                  <input
                    className="input"
                    type="date"
                    style={{ maxWidth: 200 }}
                    value={ep.todays_pick_date ?? ''}
                    onChange={(e) => set({ todays_pick_date: e.target.value || null })}
                  />
                  <button type="button" className="btn" onClick={() => set({ todays_pick_date: istDate() })}>
                    Today
                  </button>
                  {ep.todays_pick_date && (
                    <button type="button" className="btn ghost" onClick={() => set({ todays_pick_date: null })}>
                      Clear
                    </button>
                  )}
                </div>
              </Field>
            </div>
          </section>
        </div>

        <div className="stack">
          <section className="card">
            <div className="card-head">
              <h2>Video</h2>
            </div>
            <div className="card-body">
              <MediaPanel
                kind="episode"
                id={ep.id}
                saved={!isNew}
                mediaPath={ep.media_path}
                mediaVer={ep.media_ver}
                videoUrl={ep.video_url}
                onPackaged={onPackaged}
              />
            </div>
          </section>
          <section className="card">
            <div className="card-head">
              <h2>Poster</h2>
            </div>
            <div className="card-body">
              <PosterField value={ep.poster_url} onChange={(url) => set({ poster_url: url })} kind="episode" targetId={ep.id} seed={ep.series_id} />
            </div>
          </section>
        </div>
      </div>
    </>
  );
}
