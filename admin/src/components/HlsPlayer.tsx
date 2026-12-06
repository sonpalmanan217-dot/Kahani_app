import { useEffect, useRef, useState } from 'react';
import { api, explainError } from '../api';
import { Icon } from './Icon';
import { Spinner } from './ui';

/** Preview player: fetches a short-lived token from video-token, plays HLS via hls.js (or native/mp4). */
export function HlsPlayer(props: { kind: 'episode' | 'short'; id: string; disabled?: boolean; hint?: string }) {
  const video = useRef<HTMLVideoElement>(null);
  const [state, setState] = useState<'idle' | 'loading' | 'playing' | 'error'>('idle');
  const [err, setErr] = useState<string | null>(null);
  const [wm, setWm] = useState(false);
  const [src, setSrc] = useState<string | null>(null);

  useEffect(() => {
    const el = video.current;
    if (!src || !el) return;
    let destroyed = false;
    let hls: { destroy: () => void } | null = null;
    const isHls = /\.m3u8(\?|$)/i.test(src);
    (async () => {
      if (isHls && !el.canPlayType('application/vnd.apple.mpegurl')) {
        const { default: Hls } = await import('hls.js');
        if (destroyed) return;
        if (!Hls.isSupported()) {
          setErr('This browser cannot play HLS.');
          setState('error');
          return;
        }
        const h = new Hls({ maxBufferLength: 20 });
        hls = h;
        h.on(Hls.Events.ERROR, (_e, data) => {
          if (data.fatal) {
            setErr(`Playback error: ${data.details}${data.response?.code ? ` (HTTP ${data.response.code})` : ''}`);
            setState('error');
          }
        });
        h.loadSource(src);
        h.attachMedia(el);
      } else {
        el.src = src;
      }
      el.play().catch(() => undefined);
    })();
    return () => {
      destroyed = true;
      hls?.destroy();
      el.removeAttribute('src');
      el.load();
    };
  }, [src]);

  const start = async () => {
    setState('loading');
    setErr(null);
    try {
      const t = await api.videoToken(props.kind, props.id);
      setWm(t.watermark);
      setSrc(t.url);
      setState('playing');
    } catch (e) {
      setErr(explainError(e));
      setState('error');
    }
  };

  return (
    <div className="player">
      {state === 'playing' ? (
        <>
          <video ref={video} controls playsInline />
          {wm && <span className="wm">ADMIN PREVIEW</span>}
        </>
      ) : (
        <div className="cover">
          {state === 'loading' ? (
            <Spinner />
          ) : (
            <button className="play-btn" onClick={() => void start()} disabled={props.disabled} aria-label="Preview" style={props.disabled ? { opacity: 0.4 } : undefined}>
              <Icon name="play" />
            </button>
          )}
          <div>{err ?? (props.disabled ? props.hint : 'Preview with a 4-hour token')}</div>
          {state === 'error' && (
            <button className="btn sm" onClick={() => void start()}>
              Try again
            </button>
          )}
        </div>
      )}
    </div>
  );
}
