import { useRef, useState, type DragEvent } from 'react';
import { api, explainError, type UploadTicket } from '../api';
import { formatBytes } from '../lib/format';
import { preparePoster, uploadPosterVariants } from '../lib/posterImage';
import { checkUploadFile } from '../lib/validation';
import { Icon } from './Icon';
import { Alert, Progress } from './ui';

export interface UploadDone {
  ticket: UploadTicket;
  file: File;
}

/** Drop zone → r2-upload-url → PUT with progress.
 *  Posters are first shrunk to <= 1080 px wide; their _w240/_w720 WebP copies
 *  (what the app actually loads) are uploaded after the poster, best effort:
 *  the packager's poster_variants sweep makes any that are missing. */
export function UploadBox(props: {
  purpose: 'video' | 'poster';
  kind: 'episode' | 'short' | 'series' | 'genre';
  targetId: string;
  disabled?: boolean;
  disabledHint?: string;
  onUploaded: (r: UploadDone) => void | Promise<void>;
  compact?: boolean;
}) {
  const input = useRef<HTMLInputElement>(null);
  const abort = useRef<AbortController | null>(null);
  const [over, setOver] = useState(false);
  const [file, setFile] = useState<File | null>(null);
  const [progress, setProgress] = useState(0);
  const [phase, setPhase] = useState<'idle' | 'signing' | 'uploading' | 'finishing'>('idle');
  const [err, setErr] = useState<string | null>(null);
  const kind = props.purpose === 'video' ? 'video' : 'image';

  const start = async (picked: File) => {
    setErr(null);
    const bad = checkUploadFile(picked, kind);
    if (bad) return setErr(bad);
    setFile(picked);
    setProgress(0);
    const ctrl = new AbortController();
    abort.current = ctrl;
    let ticket: UploadTicket | null = null;
    let uploaded = false;
    try {
      setPhase('signing');
      // Prep never blocks an upload: on any error the file goes up as picked.
      const poster = props.purpose === 'poster' ? await preparePoster(picked).catch(() => null) : null;
      const f = poster?.original ?? picked;
      if (poster) setFile(f);
      ticket = await api.requestUpload({ purpose: props.purpose, kind: props.kind, id: props.targetId, file: f, hash: poster?.hash });
      setPhase('uploading');
      await api.uploadFile(ticket, f, setProgress, ctrl.signal);
      uploaded = true;
      setPhase('finishing');
      if (poster?.variants.length) {
        try {
          await uploadPosterVariants(api, { kind: props.kind, id: props.targetId, originalKey: ticket.key, hash: poster.hash }, poster.variants, ctrl.signal);
        } catch (e) {
          console.warn('Poster variants not uploaded (the packager makes them later):', e);
        }
      }
      await props.onUploaded({ ticket, file: f });
    } catch (e) {
      // r2-upload-url already created an 'uploading' media_jobs row: don't leave it hanging.
      if (!uploaded && ticket?.jobId) void api.setMediaJobStatus(ticket.jobId, 'cancelled').catch(() => undefined);
      setErr((e as Error).name === 'AbortError' ? 'Upload cancelled.' : explainError(e));
    } finally {
      setPhase('idle');
      abort.current = null;
    }
  };

  const onDrop = (e: DragEvent) => {
    e.preventDefault();
    setOver(false);
    const f = e.dataTransfer.files?.[0];
    if (f && !props.disabled) void start(f);
  };

  const busy = phase !== 'idle';
  return (
    <div className="stack" style={{ gap: 10 }}>
      {busy ? (
        <div className="card card-pad" style={{ display: 'grid', gap: 8, boxShadow: 'none' }}>
          <div className="row between">
            <b className="ellipsis" style={{ maxWidth: '70%' }}>
              {file?.name}
            </b>
            <span className="small muted">
              {phase === 'signing' ? 'Preparing…' : phase === 'finishing' ? 'Finishing…' : `${Math.round(progress * 100)}% of ${formatBytes(file?.size ?? 0)}`}
            </span>
          </div>
          <Progress value={phase === 'signing' ? 0.02 : progress} />
          {phase === 'uploading' && (
            <button className="btn sm" style={{ justifySelf: 'start' }} onClick={() => abort.current?.abort()}>
              Cancel
            </button>
          )}
        </div>
      ) : (
        <div
          className={`dropzone ${over ? 'over' : ''}`}
          role="button"
          tabIndex={0}
          aria-disabled={props.disabled}
          style={props.disabled ? { opacity: 0.55, cursor: 'not-allowed' } : props.compact ? { padding: 14 } : undefined}
          onClick={() => !props.disabled && input.current?.click()}
          onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && !props.disabled && input.current?.click()}
          onDragOver={(e) => {
            e.preventDefault();
            if (!props.disabled) setOver(true);
          }}
          onDragLeave={() => setOver(false)}
          onDrop={onDrop}
        >
          <Icon name={props.purpose === 'video' ? 'upload' : 'image'} />
          <div>
            <b>{props.purpose === 'video' ? 'Upload video' : 'Upload poster'}</b>{props.compact ? '' : ' — drop a file or click'}
          </div>
          <div className="small">
            {props.disabled
              ? props.disabledHint
              : props.purpose === 'video'
                ? 'mp4 / mov, vertical 9:16, up to 4 GB. It is packaged into encrypted HLS automatically.'
                : 'jpg / png / webp, 1080×1920 recommended.'}
          </div>
        </div>
      )}
      <input
        ref={input}
        type="file"
        hidden
        accept={props.purpose === 'video' ? 'video/mp4,video/quicktime,video/webm,.mp4,.mov,.m4v,.webm,.mkv' : 'image/jpeg,image/png,image/webp'}
        onChange={(e) => {
          const f = e.target.files?.[0];
          e.target.value = '';
          if (f) void start(f);
        }}
      />
      {err && <Alert kind="bad">{err}</Alert>}
    </div>
  );
}

/** Poster preview + upload + manual URL. */
export function PosterField(props: {
  value: string;
  onChange: (url: string) => void;
  kind: 'episode' | 'short' | 'series' | 'genre';
  targetId: string;
  seed: string;
  label?: string;
}) {
  return (
    <div className="poster-field">
      <div className={`thumb lg ${props.value ? '' : 'no-img'}`} style={{ background: 'var(--surface)' }}>
        {props.value ? <img src={props.value} alt="Poster preview" /> : <span className="ph" style={{ color: 'var(--ink-muted)', fontSize: 12 }}>No poster</span>}
      </div>
      <div className="stack" style={{ flex: 1, minWidth: 0, gap: 10 }}>
        <UploadBox
          purpose="poster"
          kind={props.kind}
          targetId={props.targetId}
          disabled={!props.targetId}
          disabledHint="Set the ID first."
          compact
          onUploaded={({ ticket }) => {
            if (ticket.publicUrl) props.onChange(ticket.publicUrl);
          }}
        />
        <input className="input small" value={props.value} onChange={(e) => props.onChange(e.target.value)} placeholder="or paste a URL" />
      </div>
    </div>
  );
}
