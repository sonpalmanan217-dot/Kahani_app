import { useState } from 'react';
import { api, explainError, type Genre } from '../api';
import { Icon } from '../components/Icon';
import { Modal } from '../components/Modal';
import { useToast } from '../components/toastContext';
import { Alert, Empty, Field, PageHead, SkeletonRows, Spinner } from '../components/ui';
import { useAsync } from '../lib/useAsync';
import { useDragReorder } from '../lib/useDragReorder';
import { isValidId, slugify, validateGenre, type Errors } from '../lib/validation';

export default function Genres() {
  const toast = useToast();
  const { data, error, loading, reload, setData } = useAsync(() => api.listGenres(), []);
  const series = useAsync(() => api.listSeries(), []);
  const [edit, setEdit] = useState<{ g: Genre; isNew: boolean } | null>(null);
  const [dirtyOrder, setDirtyOrder] = useState(false);
  const [savingOrder, setSavingOrder] = useState(false);
  const rows = data ?? [];
  const drag = useDragReorder(rows, (next) => {
    setData(next);
    setDirtyOrder(true);
  });
  const usage = (id: string) => series.data?.filter((s) => s.genre === id).length ?? 0;

  const saveOrder = async () => {
    setSavingOrder(true);
    try {
      await api.reorderGenres(rows.map((g) => g.id));
      toast.push('Genre order saved');
      setDirtyOrder(false);
      await reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    } finally {
      setSavingOrder(false);
    }
  };

  const remove = async (g: Genre) => {
    if (usage(g.id)) return toast.push(`"${g.title_en}" is used by ${usage(g.id)} series — move them first.`, 'bad');
    if (!confirm(`Delete genre "${g.title_en || g.id}"?`)) return;
    try {
      await api.deleteGenre(g.id);
      toast.push('Genre deleted');
      await reload();
    } catch (e) {
      toast.push(explainError(e), 'bad');
    }
  };

  return (
    <>
      <PageHead
        title="Genres"
        sub="Shown as word labels in the app (never as colours). Drag rows to change the order."
        actions={
          <>
            {dirtyOrder && (
              <button className="btn primary" onClick={() => void saveOrder()} disabled={savingOrder}>
                {savingOrder && <Spinner />} Save order
              </button>
            )}
            <button
              className="btn dark"
              onClick={() => setEdit({ g: { id: '', title: '', title_en: '', art: '', sort_order: rows.length + 1 }, isNew: true })}
            >
              <Icon name="plus" /> Add genre
            </button>
          </>
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      <div className="card">
        {loading && !data ? (
          <SkeletonRows />
        ) : rows.length === 0 ? (
          <Empty icon="genres">No genres yet.</Empty>
        ) : (
          <div className="table-wrap">
            <table className="table">
              <thead>
                <tr>
                  <th style={{ width: 40 }} />
                  <th>Hindi</th>
                  <th>English</th>
                  <th>ID</th>
                  <th className="num">Series</th>
                  <th style={{ width: 176 }} />
                </tr>
              </thead>
              <tbody>
                {rows.map((g, i) => {
                  const p = drag.rowProps(i);
                  return (
                    <tr key={g.id} {...p}>
                      <td>
                        <span className="drag-handle" title="Drag to reorder">
                          <Icon name="drag" />
                        </span>
                      </td>
                      <td className="hi" style={{ fontWeight: 600 }}>
                        {g.title}
                      </td>
                      <td>{g.title_en}</td>
                      <td>
                        <code className="muted">{g.id}</code>
                      </td>
                      <td className="num">{usage(g.id)}</td>
                      <td>
                        <div className="row tight" style={{ justifyContent: 'flex-end', flexWrap: 'nowrap' }}>
                          <button className="btn sm icon ghost" aria-label="Move up" disabled={i === 0} onClick={() => drag.move(i, i - 1)}>
                            <Icon name="up" />
                          </button>
                          <button className="btn sm icon ghost" aria-label="Move down" disabled={i === rows.length - 1} onClick={() => drag.move(i, i + 1)}>
                            <Icon name="down" />
                          </button>
                          <button className="btn sm icon ghost" aria-label="Edit" onClick={() => setEdit({ g, isNew: false })}>
                            <Icon name="edit" />
                          </button>
                          <button className="btn sm icon ghost danger" aria-label="Delete" onClick={() => void remove(g)}>
                            <Icon name="trash" />
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
      {edit && (
        <GenreModal
          initial={edit.g}
          isNew={edit.isNew}
          onClose={() => setEdit(null)}
          onSaved={() => {
            setEdit(null);
            void reload();
          }}
        />
      )}
    </>
  );
}

function GenreModal(props: { initial: Genre; isNew: boolean; onClose: () => void; onSaved: () => void }) {
  const toast = useToast();
  const [g, setG] = useState(props.initial);
  const [errors, setErrors] = useState<Errors>({});
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const set = (patch: Partial<Genre>) => setG((x) => ({ ...x, ...patch }));

  const save = async () => {
    const e = validateGenre(g);
    setErrors(e);
    if (Object.keys(e).length) return;
    setBusy(true);
    setErr(null);
    try {
      await api.saveGenre(g, props.isNew);
      toast.push(props.isNew ? 'Genre added' : 'Genre saved');
      props.onSaved();
    } catch (ex) {
      setErr(explainError(ex));
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal
      title={props.isNew ? 'Add genre' : `Edit ${props.initial.title_en || props.initial.id}`}
      onClose={props.onClose}
      footer={
        <>
          <button className="btn" onClick={props.onClose}>
            Cancel
          </button>
          <button className="btn primary" onClick={() => void save()} disabled={busy}>
            {busy && <Spinner />} Save
          </button>
        </>
      }
    >
      {err && <Alert kind="bad">{err}</Alert>}
      <div className="grid grid-2">
        <Field label="Hindi title" error={errors.title}>
          <input className="input hi" value={g.title} onChange={(e) => set({ title: e.target.value })} placeholder="पौराणिक" />
        </Field>
        <Field label="English title" error={errors.title_en}>
          <input
            className="input"
            value={g.title_en}
            onChange={(e) =>
              set({ title_en: e.target.value, ...(props.isNew && (!g.id || g.id === slugify(g.title_en)) ? { id: slugify(e.target.value) } : {}) })
            }
            placeholder="Mythology"
          />
        </Field>
      </div>
      <Field label="ID" error={errors.id} hint={props.isNew ? 'Permanent. Used by series and viewers’ interests.' : 'IDs cannot be changed.'}>
        <input
          className={`input mono ${g.id && !isValidId(g.id) ? 'invalid' : ''}`}
          value={g.id}
          readOnly={!props.isNew}
          onChange={(e) => set({ id: e.target.value.toLowerCase() })}
        />
      </Field>
      <Field label="Tile art URL" hint="Optional 9:16 image for onboarding and Browse genres.">
        <input className="input" value={g.art} onChange={(e) => set({ art: e.target.value })} placeholder="https://media.…/p/genre/…" />
      </Field>
    </Modal>
  );
}
