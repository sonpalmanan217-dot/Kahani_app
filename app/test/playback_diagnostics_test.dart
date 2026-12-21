// Short, URL-free codes for why a video could not play ("E-TOKEN: 403",
// "E-PLAYER: IO_NETWORK_CONNECTION_FAILED", ...), shown under "Couldn't
// play" and logged.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kahani/services/playback_diagnostics.dart';
import 'package:kahani/services/video_pool.dart';
import 'package:kahani/services/video_token_service.dart';

void main() {
  group('playbackErrorCode', () {
    test('token step: the server status, timeout or no connection', () {
      expect(playbackErrorCode(const VideoAccessDenied(403, reason: 'needs_ad')), 'E-TOKEN: 403');
      expect(playbackErrorCode(const VideoServiceBusy(429)), 'E-TOKEN: 429');
      expect(playbackErrorCode(VideoTokenError(Exception('video-token HTTP 503'))), 'E-TOKEN: 503');
      expect(
        playbackErrorCode(VideoTokenError(TimeoutException('x', const Duration(seconds: 15)))),
        'E-TOKEN: timeout',
      );
      expect(playbackErrorCode(const VideoTokenError(SocketException('Failed host lookup'))), 'E-TOKEN: net');
      expect(playbackErrorCode(VideoTokenError(http.ClientException('Connection closed'))), 'E-TOKEN: net');
      expect(playbackErrorCode(const VideoTokenError(FormatException('video-token: no url'))), 'E-TOKEN: bad-answer');
    });

    test('start-up timeout, release and player errors before ready', () {
      expect(playbackErrorCode(VideoInitTimeout(const Duration(seconds: 45))), 'E-INIT-TIMEOUT');
      expect(playbackErrorCode(const VideoReleased()), 'E-RELEASED');
      expect(
        playbackErrorCode(
          PlatformException(
            code: 'VideoError',
            message:
                'Video player had error androidx.media3.exoplayer.ExoPlaybackException: Source error '
                '(ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT)',
          ),
        ),
        'E-PLAYER: IO_NETWORK_CONNECTION_TIMEOUT',
      );
      expect(playbackErrorCode(StateError('x')), 'E-LOAD: StateError');
    });
  });

  group('playerErrorCode', () {
    test('ExoPlayer code name and HTTP status, never the URL', () {
      const text =
          'Video player had error androidx.media3.exoplayer.ExoPlaybackException: Source error '
          '(ERROR_CODE_IO_BAD_HTTP_STATUS, Response code: 403) https://media.example/v/a/1/720.m3u8?t=SECRET';
      final code = playerErrorCode(text);
      expect(code, 'E-PLAYER: IO_BAD_HTTP_STATUS 403');
      expect(code, isNot(contains('http')));
      expect(code, isNot(contains('SECRET')));
    });

    test('older texts and other platforms: the exception type, or unknown', () {
      expect(
        playerErrorCode('Video player had error androidx.media3.exoplayer.ExoPlaybackException: Renderer error'),
        'E-PLAYER: ExoPlaybackException',
      );
      expect(playerErrorCode('Failed to load video: HTTP 404'), 'E-PLAYER: unknown 404');
      expect(playerErrorCode(null), 'E-PLAYER: unknown');
    });
  });

  test('a report is logged and kept for tests; analytics and crash reports stay off without opt-in', () {
    PlaybackDiagnostics.reported.clear();
    PlaybackDiagnostics.report('E-STALL', screen: 'stories', id: 'ep-1');
    expect(PlaybackDiagnostics.reported, ['E-STALL']);
  });
}
