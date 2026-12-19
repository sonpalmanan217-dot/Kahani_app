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
on the same builder. Nothing else was changed: no Cronet, no `SimpleCache`, no
bandwidth meter.

Check with:

```sh
diff -ru ~/.pub-cache/hosted/pub.dev/video_player_android-2.13.0/android app/packages/video_player_android/android
```

## Updating

This fork does not get upstream fixes. To move to a newer upstream version:
copy that version's `android/`, `lib/`, `pubspec.yaml`, `LICENSE`,
`AUTHORS` and `CHANGELOG.md` here, re-apply the diff above in both `create`
functions, update the version in this README, then run `flutter pub get` and
an Android build. Remove the override (and this folder) to go back to upstream.
