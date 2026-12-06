import { useCallback, useEffect, useRef, useState } from 'react';
import { api, explainError, isJobActive, isJobBlocking, type MediaJob } from '../api';
import { timeAgo } from '../lib/format';
import { HlsPlayer } from './HlsPlayer';
import { Icon } from './Icon';
import { useToast } from './toastContext';
import { Alert, JobBadge } from './ui';
import { UploadBox } from './Upload';

/** Video upload (→ media_jobs), packaging status with polling, and preview. */
export function MediaPanel(props: {
  kind: 'episode' | 'short';
  id: string;
  saved: boolean;
  mediaPath?: string | null;
  mediaVer?: string | null;
  videoUrl?: string;
  onPackaged?: () => void | Promise<void>;
}) {
  const toast = useToast();
  const [jobs, setJobs] = useState<MediaJob[]>([]);
  const [err, setErr] = useState<string | null>(null);
  const { id, saved, onPackaged } = props;
  const wasActive = useRef(false);

  const load = useCallback(async () => {
    if (!saved || !id) return;
    try {
      const js = await api.listMediaJobs({ targetId: id, limit: 5 });
      const nowActive = js.some((j) => isJobActive(j));
      if (wasActive.current && !nowActive && js[0]?.status === 'done') void onPackaged?.();
      wasActive.current = nowActive;
      setJobs(js);
      setErr(null);
    } catch (e) {
      setErr(explainError(e));
    }
  }, [id, saved, onPackaged]);

  useEffect(() => {
    void load();
  }, [load]);

  const active = jobs.some((j) => isJobActive(j));
  const blocking = jobs.some((j) => isJobBlocking(j));
  const pendingUpload = jobs.find((j) => j.status === 'uploading' && isJobActive(j));
  const [cancelling, setCancelling] = useState<string | null>(null);

  const cancelUpload = async (jobId: string) => {
    setCancelling(jobId);
    try {
      await api.setMediaJobStatus(jobId, 'cancelled');
      toast.push('Upload cancelled. You can upload the video again.', 'info');
      await load();
    } catch (e) {
      setErr(explainError(e));
    } finally {
      setCancelling(null);
    }
  };
  useEffect(() => {
    if (!active) return;
    const t = setInterval(() => void load(), 4000);
    return () => clearInterval(t);
  }, [active, load]);

  const hasVideo = !!(props.mediaPath || props.videoUrl);

  return (
    <div className="stack" style={{ gap: 14 }}>
      <HlsPlayer
        kind={props.kind}
        id={props.id}
        disabled={!saved || !hasVideo}
        hint={!saved ? 'Save first, then upload a video.' : 'No video yet — upload one below.'}
      />
      <dl className="kv small" style={{ gridTemplateColumns: '90px 1fr' }}>
        <dt>Media</dt>
        <dd>{props.mediaPath ? <code>{props.mediaPath}</code> : <span className="muted">not packaged</span>}</dd>
        {props.mediaVer && (
          <>
            <dt>Version</dt>
            <dd>
              <code>{props.mediaVer}</code>
            </dd>
          </>
        )}
        {props.videoUrl && (
          <>
            <dt>Legacy URL</dt>
            <dd className="ellipsis" title={props.videoUrl}>
              {props.videoUrl}
            </dd>
          </>
        )}
      </dl>
      <UploadBox
        purpose="video"
        kind={props.kind}
        targetId={props.id}
        disabled={!saved || blocking}
        disabledHint={!saved ? 'Save the details first.' : 'A video is being packaged…'}
        onUploaded={async ({ ticket }) => {
          if (ticket.jobId) await api.setMediaJobStatus(ticket.jobId, 'queued');
          else await api.createMediaJob({ kind: props.kind, target_id: props.id, incoming_key: ticket.key });
          toast.push('Uploaded. Packaging into encrypted HLS…', 'info');
          await load();
        }}
      />
      {pendingUpload && !blocking && (
        <Alert kind="info">
          An upload was started {timeAgo(pendingUpload.created_at)} and never finished (tab closed?). Cancel it below,
          or just upload the video again.
        </Alert>
      )}
      {err && <Alert kind="bad">{err}</Alert>}
      {jobs.length > 0 && (
        <div className="card" style={{ boxShadow: 'none' }}>
          <div className="card-head" style={{ padding: '10px 14px' }}>
            <h3 style={{ flex: 1 }}>Packaging jobs</h3>
            <button className="btn sm ghost icon" onClick={() => void load()} aria-label="Refresh">
              <Icon name="refresh" />
            </button>
          </div>
          <div className="list">
            {jobs.map((j) => (
              <div className="list-item" key={j.id} style={{ padding: '9px 14px' }}>
                <div className="grow">
                  <div className="small ellipsis mono">{j.incoming_key}</div>
                  <div className="small muted">{j.error ?? timeAgo(j.created_at)}</div>
                </div>
                {j.status === 'uploading' && isJobActive(j) && (
                  <button
                    className="btn sm ghost"
                    disabled={cancelling === j.id}
                    onClick={() => void cancelUpload(j.id)}
                  >
                    Cancel
                  </button>
                )}
                <JobBadge status={j.status} />
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
