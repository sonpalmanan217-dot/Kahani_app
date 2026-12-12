import type { ReactNode } from 'react';
import { Icon } from './Icon';
import { scheduleState } from '../lib/ist';
import type { Access, Status } from '../api/types';

export function PageHead(props: { title: ReactNode; sub?: ReactNode; crumbs?: ReactNode; actions?: ReactNode }) {
  return (
    <div className="page-head">
      <div className="titles">
        {props.crumbs && <div className="crumbs">{props.crumbs}</div>}
        <h1>{props.title}</h1>
        {props.sub && <p>{props.sub}</p>}
      </div>
      {props.actions && <div className="actions">{props.actions}</div>}
    </div>
  );
}

export function Field(props: { label: ReactNode; hint?: ReactNode; error?: string; children: ReactNode; htmlFor?: string }) {
  return (
    <div className="field">
      <label htmlFor={props.htmlFor}>{props.label}</label>
      {props.children}
      {props.error ? <div className="err">{props.error}</div> : props.hint ? <div className="hint">{props.hint}</div> : null}
    </div>
  );
}

export function Check(props: { checked: boolean; onChange: (v: boolean) => void; title: string; desc?: string }) {
  return (
    <label className="check">
      <input type="checkbox" checked={props.checked} onChange={(e) => props.onChange(e.target.checked)} />
      <div>
        <b>{props.title}</b>
        {props.desc && <span>{props.desc}</span>}
      </div>
    </label>
  );
}

export function Seg<T extends string>(props: { value: T; options: { value: T; label: ReactNode }[]; onChange: (v: T) => void }) {
  return (
    <div className="seg" role="radiogroup">
      {props.options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="radio"
          aria-checked={props.value === o.value}
          className={props.value === o.value ? 'on' : ''}
          onClick={() => props.onChange(o.value)}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function Alert(props: { kind?: 'bad' | 'warn' | 'ok' | 'info'; children: ReactNode; title?: string }) {
  const kind = props.kind ?? 'info';
  const icon = kind === 'ok' ? 'check' : kind === 'info' ? 'info' : 'alert';
  return (
    <div className={`alert ${kind}`} role={kind === 'bad' ? 'alert' : undefined}>
      <Icon name={icon} />
      <div>
        {props.title && <b>{props.title} </b>}
        {props.children}
      </div>
    </div>
  );
}

export function Empty(props: { icon?: string; children: ReactNode; action?: ReactNode }) {
  return (
    <div className="empty">
      <Icon name={props.icon ?? 'film'} />
      <div>{props.children}</div>
      {props.action}
    </div>
  );
}

export function Spinner() {
  return <span className="spinner" aria-label="Loading" />;
}

export function SkeletonRows({ rows = 5 }: { rows?: number }) {
  return (
    <div style={{ padding: 16, display: 'grid', gap: 12 }}>
      {Array.from({ length: rows }, (_, i) => (
        <div key={i} className="skeleton" style={{ height: 40, opacity: 1 - i * 0.12 }} />
      ))}
    </div>
  );
}

const STATUS: Record<string, [string, string]> = {
  draft: ['warn', 'Pending review'],
  rejected: ['bad', 'Rejected'],
  live: ['ok', 'Live'],
  scheduled: ['info', 'Scheduled'],
};

export function StatusBadge({ status, publishAt }: { status: Status | string; publishAt?: string | null }) {
  const st = scheduleState(status, publishAt);
  const [cls, label] = STATUS[st];
  return (
    <span className={`badge ${cls}`}>
      <span className="dot" />
      {label}
    </span>
  );
}

/** `exclusive` = the episode's series is Premium-only, so it shows as Premium whatever its own access. */
export function AccessBadge({ access, exclusive }: { access: Access | string; exclusive?: boolean }) {
  if (access === 'premium' || exclusive)
    return (
      <span className="badge gold" title={exclusive ? 'Exclusive series: Premium only' : undefined}>
        <Icon name="crown" className="" />
        Premium
      </span>
    );
  if (access === 'ad') return <span className="badge">Ad unlock</span>;
  return <span className="badge">Free</span>;
}

export function JobBadge({ status }: { status: string }) {
  const s = String(status);
  const cls = s === 'done' || s === 'completed' ? 'ok' : s === 'failed' || s === 'error' ? 'bad' : s === 'processing' ? 'info' : 'warn';
  return (
    <span className={`badge ${cls}`}>
      {(s === 'processing' || s === 'queued') && <Spinner />}
      {s.charAt(0).toUpperCase() + s.slice(1)}
    </span>
  );
}

const ART = ['var(--art-indigo)', 'var(--art-maroon)', 'var(--art-teal)', '#3b3b40'];

function hash(s: string) {
  let h = 0;
  for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) | 0;
  return Math.abs(h);
}

/** 9:16 poster with scrim; colour placeholder + initials when there is no image. */
export function Thumb(props: { src?: string | null; seed: string; label?: string; size?: 'sm' | 'lg' | 'xl' }) {
  const bg = ART[hash(props.seed) % ART.length];
  return (
    <div className={`thumb ${props.size && props.size !== 'sm' ? props.size : ''}`} style={{ background: bg }}>
      {props.src ? <img src={props.src} alt="" loading="lazy" /> : <span className="ph">{props.label ?? ''}</span>}
    </div>
  );
}

export function Progress({ value }: { value: number }) {
  return (
    <div className="progress" role="progressbar" aria-valuenow={Math.round(value * 100)} aria-valuemin={0} aria-valuemax={100}>
      <div style={{ width: `${Math.max(0, Math.min(1, value)) * 100}%` }} />
    </div>
  );
}
