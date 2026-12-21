# video_player_android (Kahani fork)

Vendored copy of [`video_player_android` 2.13.0](https://pub.dev/packages/video_player_android/versions/2.13.0)
(the version pinned in `app/pubspec.lock` when this was forked), used through
`dependency_overrides` in `app/pubspec.yaml`. Upstream's README is kept as
`README.upstream.md`. `example/`, `test/` and `pigeons/` (the codegen input for the
already generated `Messages.kt` / `messages.g.dart`, which needs the `pigeon`
dev dependency) were not copied.

## Why

ExoPlayer's default `DefaultLoadControl` waits for 2.5 s of media before it
reports READY. With 2 s HLS segments on a slow Indian 4G link that means
waiting for the second segment, about 1 to 1.5 s more before the first frame.
Starting on 1 s of buffer makes READY arrive partway through segment 1.

## The single diff

Only `DefaultLoadControl` buffer durations change, applied where the
`ExoPlayer` is built in both player types:

- `android/src/main/kotlin/io/flutter/plugins/videoplayer/texture/TextureVideoPlayer.kt` (`create`)
- `android/src/main/kotlin/io/flutter/plugins/videoplayer/platformview/PlatformViewVideoPlayer.kt` (`create`)

| Setting | Upstream (ExoPlayer default) | Fork |
|---|---|---|
| `minBufferMs` | 50000 | 15000 |
| `maxBufferMs` | 50000 | 30000 |
| `bufferForPlaybackMs` | 2500 | 1000 |
| `bufferForPlaybackAfterRebufferMs` | 5000 | 2000 |

A `LoadControl` is now always set (upstream only set one when
`backBufferDurationMs > 0`). `backBufferDurationMs` still applies the same way,
on the same builder. Apart from the three playback fixes below, nothing else was changed: no Cronet, no `SimpleCache`, no
bandwidth meter.

Check with:

```sh
diff -ru ~/.pub-cache/hosted/pub.dev/video_player_android-2.13.0/android app/packages/video_player_android/android
```

## Three more changes (playback fixes)

- **Non-adaptive video decoders** (`texture/NonAdaptiveVideoCodecSelector.kt`,
  used in `TextureVideoPlayer.create` through a `DefaultRenderersFactory`).
  Flutter's ImageReader texture (Impeller, Android 10+) draws the whole decoder
  buffer and ignores its crop rectangle. An adaptive decoder keeps one buffer size
  across HLS quality switches, so after a switch a lower quality showed small in the
  top-left corner (over leftovers of earlier frames) and a higher one showed cropped
  ("zoomed": border gone, captions cut at the right). Non-adaptive decoders are set
  up for the exact frame size and ExoPlayer re-creates them when the size changes;
  the quality ladder still adapts.
- **Error text** (`ExoPlayerEventListener.onPlayerError`): adds the
  `PlaybackException` error code name and, for HTTP errors, `Response code: NNN`
  (never the URL). The app turns it into a short code (`E-PLAYER: ...`) and the
  video pool uses the status to drop a refused token.

- **Downloaded position before "initialized"** (`lib/src/android_video_player.dart`,
  `_PlayerInstance`): the buffered-position polling (1 s) starts when the player is
  created instead of when it is ready. The app's video pool gives a slow start more
  time when its download grows (`VideoPool.initTimeout`); upstream reported nothing
  before "initialized", so on Android a slow first segment was always cut off after
  45 s and started again from nothing.

## Updating

This fork does not get upstream fixes. To move to a newer upstream version:
copy that version's `android/`, `lib/`, `pubspec.yaml`, `LICENSE`,
`AUTHORS` and `CHANGELOG.md` here, re-apply the diff above in both `create`
functions and the three changes above, update the version in this README, then run `flutter pub get` and
an Android build. Remove the override (and this folder) to go back to upstream.
