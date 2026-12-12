// Small dependency-free charts for the Analytics page: a column chart (one
// series over days or parts) and horizontal bars (funnel, sources, shares).
// Hover / focus shows the exact value; a hidden table carries the same data.
import { useState } from 'react';
import { compactIndian } from '../lib/format';

export interface Bar {
  key: string;
  /** Axis / tooltip label, e.g. "12 Dec" or "Part 3". */
  label: string;
  value: number;
  /** Extra tooltip line, e.g. "78% finished". */
  note?: string;
}

function niceMax(v: number): number {
  if (v <= 0) return 1;
  const p = 10 ** Math.floor(Math.log10(v));
  const m = v / p;
  return (m <= 1 ? 1 : m <= 2 ? 2 : m <= 5 ? 5 : 10) * p;
}

/** Vertical bars, one per item. Labels on the first, middle and last bar. */
export function ColumnChart(props: { bars: Bar[]; title: string; height?: number; format?: (n: number) => string }) {
  const { bars, title, height = 160 } = props;
  const fmt = props.format ?? ((n: number) => n.toLocaleString('en-IN'));
  const [hover, setHover] = useState<number | null>(null);
  const max = niceMax(Math.max(0, ...bars.map((b) => b.value)));
  const labelAt = [...new Set([0, Math.floor((bars.length - 1) / 2), bars.length - 1])].filter((i) => i >= 0);
  const h = hover !== null ? bars[hover] : null;
  return (
    <figure className="chart" aria-label={title}>
      <div className="chart-plot" style={{ height }} onMouseLeave={() => setHover(null)}>
        <div className="chart-grid" aria-hidden>
          <span>{compactIndian(max)}</span>
          <span>{compactIndian(max / 2)}</span>
          <span>0</span>
        </div>
        <div className="chart-cols" role="presentation">
          {bars.map((b, i) => (
            <div
              key={b.key}
              className={`chart-col ${hover === i ? 'on' : ''}`}
              tabIndex={0}
              aria-label={`${b.label}: ${fmt(b.value)}${b.note ? `, ${b.note}` : ''}`}
              onMouseEnter={() => setHover(i)}
              onFocus={() => setHover(i)}
              onBlur={() => setHover(null)}
            >
              <div className="chart-bar" style={{ height: `${Math.max(b.value > 0 ? 1 : 0, (b.value / max) * 100)}%` }} />
            </div>
          ))}
        </div>
        {h && hover !== null && (
          <div
            className="chart-tip"
            style={{ left: `${((hover + 0.5) / bars.length) * 100}%` }}
            role="status"
          >
            <b>{fmt(h.value)}</b>
            <span>{h.label}</span>
            {h.note && <span>{h.note}</span>}
          </div>
        )}
      </div>
      <div className="chart-x" aria-hidden>
        {bars.length > 0 && labelAt.map((i) => <span key={i}>{bars[i].label}</span>)}
      </div>
      <table className="sr-only">
        <caption>{title}</caption>
        <tbody>
          {bars.map((b) => (
            <tr key={b.key}>
              <th scope="row">{b.label}</th>
              <td>{b.value}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </figure>
  );
}

/** Horizontal bars with the value and a share (of `base`, default the largest row). */
export function BarList(props: { rows: { key: string; label: string; value: number }[]; base?: number; empty?: string }) {
  const { rows } = props;
  const max = Math.max(0, ...rows.map((r) => r.value));
  const base = props.base ?? rows.reduce((a, r) => a + r.value, 0);
  if (!rows.some((r) => r.value > 0)) return <p className="muted small">{props.empty ?? 'No data yet.'}</p>;
  return (
    <div className="barlist">
      {rows.map((r) => (
        <div className="barlist-row" key={r.key}>
          <div className="barlist-head">
            <span className="grow ellipsis">{r.label}</span>
            <b>{r.value.toLocaleString('en-IN')}</b>
            <span className="muted small barlist-pct">{base ? `${Math.round((r.value / base) * 100)}%` : ''}</span>
          </div>
          <div className="barlist-track">
            <div className="barlist-fill" style={{ width: `${max ? (r.value / max) * 100 : 0}%` }} />
          </div>
        </div>
      ))}
    </div>
  );
}
