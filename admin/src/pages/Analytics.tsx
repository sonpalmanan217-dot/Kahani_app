import { useMemo, useState } from 'react';
import { api } from '../api';
import { BarList, ColumnChart, type Bar } from '../components/Charts';
import { Alert, Empty, PageHead, Seg, SkeletonRows } from '../components/ui';
import {
  FUNNEL_LABELS,
  FUNNEL_STEPS,
  INSTALL_SOURCES,
  SHARE_LABELS,
  SOURCE_LABELS,
  metric,
  pct,
  premiumOf,
  retentionRate,
  shortDay,
  total,
} from '../lib/analytics';
import { compactIndian } from '../lib/format';
import { useAsync } from '../lib/useAsync';

type Range = '7' | '30' | '90';

/** Whole days between two YYYY-MM-DD dates. */
const ageDays = (today: string, day: string) => (Date.parse(`${today}T00:00:00Z`) - Date.parse(`${day}T00:00:00Z`)) / 86_400_000;

export default function Analytics() {
  const [range, setRange] = useState<Range>('30');
  const { data, error, loading } = useAsync(() => api.analytics(Number(range)), [range]);
  const [seriesId, setSeriesId] = useState<string>('');

  const days = useMemo(() => data?.days ?? [], [data]);
  const perDay = (key: string | ((d: (typeof days)[number]) => number)): Bar[] =>
    days.map((d) => ({ key: d.day, label: shortDay(d.day), value: typeof key === 'string' ? metric(d, key) : key(d) }));

  const today = days[days.length - 1];
  const n = days.length || 1;
  const hasData = days.some((d) => metric(d, 'dau') > 0);
  const series = data?.series ?? [];
  const picked = series.find((s) => s.id === seriesId) ?? series[0];
  const first = picked?.parts[0]?.starts ?? 0;
  const d1 = data ? retentionRate(data, 'd1') : { kept: 0, of: 0 };
  const d7 = data ? retentionRate(data, 'd7') : { kept: 0, of: 0 };
  const trial = data ? total(data, 'premium_purchase:trial') : 0;
  const paid = data ? total(data, 'premium_purchase:paid') : 0;
  const converted = data ? total(data, 'premium_conversion') : 0; // trial -> paid (store renewal)
  const premiumTotal = days.reduce((a, d) => a + premiumOf(d), 0);

  return (
    <>
      <PageHead
        title="Analytics"
        sub="Counts from the app, per day in IST. New events show up within a few minutes."
        actions={
          <Seg<Range>
            value={range}
            onChange={setRange}
            options={[
              { value: '7', label: '7 days' },
              { value: '30', label: '30 days' },
              { value: '90', label: '90 days' },
            ]}
          />
        }
      />
      {error && <Alert kind="bad">{error}</Alert>}
      {data && !hasData && (
        <Alert kind="info" title="No data yet">
          The app sends its numbers to the <code>track</code> function once the backend is live. Deploy it and run
          schema.sql (docs/LAUNCH_CHECKLIST.md); numbers appear here a few minutes after the first viewers open the app.
        </Alert>
      )}
      {loading && !data ? (
        <SkeletonRows rows={6} />
      ) : data ? (
        <div className="stack">
          <div className="grid grid-4">
            <div className="card stat">
              <span className="label">Daily active users</span>
              <span className="value">{compactIndian(metric(today, 'dau'))}</span>
              <span className="hint">today · avg {compactIndian(total(data, 'dau') / n)} a day</span>
            </div>
            <div className="card stat">
              <span className="label">New users</span>
              <span className="value">{compactIndian(total(data, 'new_users'))}</span>
              <span className="hint">
                last {range} days · {compactIndian(metric(today, 'new_users'))} today
              </span>
            </div>
            <div className="card stat">
              <span className="label">Ad unlocks</span>
              <span className="value">{compactIndian(total(data, 'ad_unlock'))}</span>
              <span className="hint">
                {compactIndian(metric(today, 'ad_unlock'))} today · {compactIndian(total(data, 'interstitial_shown'))} ad breaks
              </span>
            </div>
            <div className="card stat">
              <span className="label">Premium purchases</span>
              <span className="value">{compactIndian(premiumTotal)}</span>
              <span className="hint">
                {trial || paid || converted
                  ? `${compactIndian(trial)} trials · ${compactIndian(paid)} paid · ${compactIndian(converted)} trials converted`
                  : 'from the app (store webhook not seen yet)'}
              </span>
            </div>
          </div>

          <div className="card">
            <div className="card-head">
              <h2>Daily active users</h2>
              <span className="muted small">viewers who opened the app that day</span>
            </div>
            <div className="card-body">
              <ColumnChart title="Daily active users" bars={perDay('dau')} />
            </div>
          </div>

          <div className="grid grid-2">
            <div className="card">
              <div className="card-head">
                <h2>New users by install source</h2>
              </div>
              <div className="card-body">
                <BarList
                  rows={INSTALL_SOURCES.map((k) => ({ key: k, label: SOURCE_LABELS[k], value: data.sources[k] ?? 0 }))}
                  empty="No new installs counted yet."
                />
              </div>
            </div>
            <div className="card">
              <div className="card-head">
                <h2>Instagram funnel</h2>
                <span className="muted small">% of arrivals</span>
              </div>
              <div className="card-body">
                <BarList
                  rows={FUNNEL_STEPS.map((k) => ({ key: k, label: FUNNEL_LABELS[k], value: data.funnel[k] ?? 0 }))}
                  base={data.funnel.insta ?? 0}
                  empty="Nobody has arrived from an Instagram link yet."
                />
                <p className="muted small" style={{ marginTop: 12 }}>
                  Each viewer counts once per step. Premium counts viewers who started Part 2 and then bought.
                </p>
              </div>
            </div>
          </div>

          <div className="grid grid-3">
            <div className="card">
              <div className="card-head">
                <h2>Ad unlocks / day</h2>
              </div>
              <div className="card-body">
                <ColumnChart title="Ad unlocks per day" bars={perDay('ad_unlock')} height={120} />
              </div>
            </div>
            <div className="card">
              <div className="card-head">
                <h2>Ad breaks / day</h2>
              </div>
              <div className="card-body">
                <ColumnChart title="Interstitial ads shown per day" bars={perDay('interstitial_shown')} height={120} />
              </div>
            </div>
            <div className="card">
              <div className="card-head">
                <h2>Premium / day</h2>
              </div>
              <div className="card-body">
                <ColumnChart title="Premium purchases per day" bars={perDay(premiumOf)} height={120} />
              </div>
            </div>
          </div>

          <div className="card">
            <div className="card-head">
              <h2>Drop-off by part</h2>
              {series.length > 0 && (
                <select
                  className="select"
                  style={{ maxWidth: 260 }}
                  value={picked?.id ?? ''}
                  onChange={(e) => setSeriesId(e.target.value)}
                  aria-label="Series"
                >
                  {series.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.title}
                    </option>
                  ))}
                </select>
              )}
            </div>
            <div className="card-body">
              {picked ? (
                <>
                  <ColumnChart
                    title={`Viewers who started each part of ${picked.title}`}
                    bars={picked.parts.map((p) => ({
                      key: String(p.ep),
                      label: `Part ${p.ep}`,
                      value: p.starts,
                      note: `${pct(p.starts, first)} of Part 1 · ${pct(p.completes, p.starts)} finished`,
                    }))}
                  />
                  <p className="muted small" style={{ marginTop: 10 }}>
                    Starts per part (first time on each phone, 5+ seconds watched). A big step down shows where viewers stop.
                  </p>
                </>
              ) : (
                <Empty icon="film">No episodes watched yet.</Empty>
              )}
            </div>
          </div>

          <div className="grid grid-2">
            <div className="card">
              <div className="card-head">
                <h2>Retention</h2>
                <span className="muted small">came back after their first day</span>
              </div>
              <div className="card-body">
                <div className="grid grid-2" style={{ marginBottom: 12 }}>
                  <div className="stat" style={{ padding: 0 }}>
                    <span className="label">Day 1</span>
                    <span className="value">{pct(d1.kept, d1.of)}</span>
                    <span className="hint">{compactIndian(d1.kept)} of {compactIndian(d1.of)}</span>
                  </div>
                  <div className="stat" style={{ padding: 0 }}>
                    <span className="label">Day 7</span>
                    <span className="value">{pct(d7.kept, d7.of)}</span>
                    <span className="hint">{compactIndian(d7.kept)} of {compactIndian(d7.of)}</span>
                  </div>
                </div>
                {data.retention.length > 0 && (
                  <div className="table-wrap">
                    <table className="table">
                      <thead>
                        <tr>
                          <th>First day</th>
                          <th className="num">New</th>
                          <th className="num">Day 1</th>
                          <th className="num">Day 7</th>
                        </tr>
                      </thead>
                      <tbody>
                        {data.retention
                          .slice(-7)
                          .reverse()
                          .map((c) => (
                            <tr key={c.day}>
                              <td>{shortDay(c.day)}</td>
                              <td className="num">{compactIndian(c.new_users)}</td>
                              <td className="num">{ageDays(data.today, c.day) >= 1 ? pct(c.d1, c.new_users) : '—'}</td>
                              <td className="num">{ageDays(data.today, c.day) >= 7 ? pct(c.d7, c.new_users) : '—'}</td>
                            </tr>
                          ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            </div>
            <div className="card">
              <div className="card-head">
                <h2>Shares</h2>
                <span className="muted small">{compactIndian(total(data, 'share'))} in total</span>
              </div>
              <div className="card-body">
                <BarList
                  rows={Object.keys(SHARE_LABELS).map((k) => ({ key: k, label: SHARE_LABELS[k], value: data.shares[k] ?? 0 }))}
                  empty="No shares yet."
                />
                <p className="muted small" style={{ marginTop: 12 }}>
                  App codes typed: {compactIndian(total(data, 'search_code_used'))} · Paywall views:{' '}
                  {compactIndian(total(data, 'paywall_view'))}
                </p>
              </div>
            </div>
          </div>
        </div>
      ) : null}
    </>
  );
}
