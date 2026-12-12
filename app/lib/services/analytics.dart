import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/models.dart';

/// Our own product analytics (no third-party SDK, no ad identifiers).
///
/// Events are queued in SharedPreferences and sent in batches to the `track`
/// Edge Function (backend/supabase/functions/track) with the viewer's
/// Supabase token: every [flushEvery] (60 s), when the app goes to the
/// background, or when [maxBatch] events are waiting. The server only keeps
/// daily counts (admin panel › Analytics), never the raw events.
///
/// Off when there is no backend (demo) and in tests. Call sites use the
/// global [Analytics.I] one-liners; before [Analytics.install] they do nothing.
class Analytics {
  Analytics(
    this._prefs, {
    required Future<String?> Function({bool forceRefresh}) accessToken,
    bool? enabled,
    http.Client? client,
    String? endpoint,
    TargetPlatform? platform,
    this.flushEvery = const Duration(seconds: 60),
    this.maxBatch = 50,
    this.maxQueue = 500,
    DateTime Function()? clock,
  }) : _token = accessToken,
       enabled = enabled ?? (enabledByConfig && AppConfig.hasBackend && AppConfig.functionsUrl.isNotEmpty),
       _client = client ?? http.Client(),
       _endpoint = endpoint ?? '${AppConfig.functionsUrl}/track',
       _platform = platform ?? defaultTargetPlatform,
       _clock = clock ?? DateTime.now {
    _load();
  }

  /// `--dart-define=ANALYTICS=false` turns analytics off.
  static const enabledByConfig = bool.fromEnvironment('ANALYTICS', defaultValue: true);

  static const queueKey = 'analytics_queue_v1';
  static const seenKey = 'analytics_seen_v1';
  static const startedKey = 'analytics_started_v1';
  static const installPendingKey = 'analytics_install_pending_v1';
  static const saltKey = 'analytics_salt_v1';

  /// Install sources the server accepts.
  static const installSources = {'referrer', 'clipboard', 'code', 'link', 'organic'};

  static Analytics? _instance;

  /// The app's instance, or a silent no-op one.
  static Analytics get I => _instance ?? _noop;
  static final Analytics _noop = Analytics._off();

  /// Makes [a] the global instance (main.dart). Null removes it (tests).
  static void install(Analytics? a) => _instance = a;

  Analytics._off()
    : _prefs = null,
      _token = _noToken,
      enabled = false,
      _client = null,
      _endpoint = '',
      _platform = TargetPlatform.android,
      _clock = DateTime.now,
      flushEvery = Duration.zero,
      maxBatch = 0,
      maxQueue = 0;

  static Future<String?> _noToken({bool forceRefresh = false}) async => null;

  final SharedPreferences? _prefs;
  final Future<String?> Function({bool forceRefresh}) _token;
  final bool enabled;
  final http.Client? _client;
  final String _endpoint;
  final TargetPlatform _platform;
  final DateTime Function() _clock;
  final Duration flushEvery;
  final int maxBatch;
  final int maxQueue;

  final List<Map<String, Object?>> _queue = [];

  /// Episodes already reported as started / completed (first time only), so
  /// drop-off counts viewers, not replays. Capped, oldest dropped.
  final List<String> _started = [];
  static const _startedCap = 400;

  Timer? _timer;
  Timer? _saveTimer;
  Future<void>? _sending;
  DateTime? _backoffUntil;
  bool _forceRefresh = false;
  DateTime? _lastOpen;

  /// A batch that was sent but not confirmed keeps its id, so the server can
  /// drop it if it already counted it.
  String? _pendingId;
  int _pendingCount = 0;
  int _seq = 0;
  String _salt = '';

  bool _firstOpen = false;
  bool _installPending = false;

  @visibleForTesting
  List<Map<String, Object?>> get queued => List.unmodifiable(_queue);

  void _load() {
    final p = _prefs;
    if (p == null || !enabled) return;
    try {
      final raw = p.getString(queueKey);
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _seq = (m['seq'] as num?)?.toInt() ?? 0;
        for (final e in (m['q'] as List? ?? const [])) {
          if (e is Map) _queue.add(e.cast<String, Object?>());
        }
      }
      _started.addAll(p.getStringList(startedKey) ?? const []);
      _salt = p.getString(saltKey) ?? '';
      if (_salt.isEmpty) {
        final r = math.Random();
        _salt = List.generate(6, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[r.nextInt(32)]).join();
        unawaited(p.setString(saltKey, _salt));
      }
    } catch (e) {
      debugPrint('Analytics: bad queue, reset ($e)');
      _queue.clear();
    }
  }

  /// Starts the flush timer. Safe to call twice.
  void start() {
    if (!enabled || _timer != null) return;
    _timer = Timer.periodic(flushEvery, (_) => unawaited(flush()));
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _saveTimer?.cancel();
    _save();
  }

  // ------------------------------------------------------------ events

  /// Queues one event. [props] values: strings, ints, bools.
  void log(String name, [Map<String, Object?> props = const {}]) {
    if (!enabled) return;
    _queue.add({'n': name, 't': _clock().millisecondsSinceEpoch, if (props.isNotEmpty) 'p': props});
    if (_queue.length > maxQueue) {
      // A sent-but-unconfirmed batch at the front stays intact (it is removed
      // by position and its id is reused): drop the oldest events after it.
      final keep = _pendingId != null ? math.min(_pendingCount, maxQueue) : 0;
      _queue.removeRange(keep, keep + _queue.length - maxQueue);
    }
    _saveSoon();
    if (_queue.length >= maxBatch) unawaited(flush());
  }

  /// Cold start (and resume after 30+ minutes away). [newViewer]: setup not
  /// done yet, so a first open is a new install, not an app update.
  void appOpen({bool newViewer = false}) {
    if (!enabled) return;
    final p = _prefs!;
    final first = newViewer && !(p.getBool(seenKey) ?? false);
    if (!(p.getBool(seenKey) ?? false)) unawaited(p.setBool(seenKey, true));
    _firstOpen = first;
    _lastOpen = _clock();
    log('app_open', {if (first) 'first': true});
    // The last run ended before its install source was known.
    if (!first && (p.getBool(installPendingKey) ?? false)) _sendInstallSource('organic');
  }

  /// After the first-open install handoff (install_handoff.dart): [link] is
  /// what the Play referrer (Android) or the clipboard marker (iPhone)
  /// brought; [openedByLink] = the app was opened by a share link. Without
  /// either, the source stays open until the viewer types an app code
  /// ('code') or leaves the app ('organic').
  void installChecked({Uri? link, bool openedByLink = false}) {
    if (!enabled || !_firstOpen) return;
    _firstOpen = false;
    if (link != null) {
      _sendInstallSource(_platform == TargetPlatform.iOS ? 'clipboard' : 'referrer');
    } else if (openedByLink) {
      _sendInstallSource('link');
    } else {
      _installPending = true;
      unawaited(_prefs!.setBool(installPendingKey, true));
    }
  }

  void _sendInstallSource(String source) {
    _installPending = false;
    unawaited(_prefs!.setBool(installPendingKey, false));
    log('install_source', {'source': source});
  }

  /// FromInsta opened from a share link or a typed reel code ([via]: 'link' | 'code').
  void fromInstaOpen(String via) => log('from_insta_open', {'via': via});

  /// Played ≥5 s. Only the first time per episode on this phone.
  void episodeStart(Episode e) {
    if (!enabled || !_firstTime('s:${e.id}')) return;
    log('episode_start', {'series': e.seriesId, 'ep': e.episodeNumber});
    if (e.episodeNumber == 2 || e.instagramPart2) log('part2_start', {'series': e.seriesId});
  }

  /// Played to the end. Only the first time per episode on this phone.
  void episodeComplete(Episode e) {
    if (!enabled || !_firstTime('c:${e.id}')) return;
    log('episode_complete', {'series': e.seriesId, 'ep': e.episodeNumber});
  }

  void adUnlock() => log('ad_unlock');

  void interstitialShown() => log('interstitial_shown');

  void paywallView() => log('paywall_view');

  /// [plan]: 'monthly' | 'yearly'.
  void premiumPurchase(String plan) => log('premium_purchase', {'plan': plan});

  /// [target]: ShareTarget name (whatsappStatus, instagramStory, ...).
  void share(String target) => log('share', {'target': target});

  /// An app code (K482) from Search or "Came from Instagram?" found its episode.
  void searchCodeUsed() {
    log('search_code_used');
    if (_installPending) _sendInstallSource('code');
  }

  /// App went to the background: settle the install source, send the queue.
  Future<void> onPause() async {
    if (!enabled) return;
    if (_installPending) _sendInstallSource('organic');
    _save();
    await flush();
  }

  /// App came back: counts as an open after 30+ minutes away (daily users).
  void onResume() {
    final last = _lastOpen;
    if (!enabled || last == null) return;
    if (_clock().difference(last) >= const Duration(minutes: 30)) appOpen();
  }

  bool _firstTime(String key) {
    if (_started.contains(key)) return false;
    _started.add(key);
    if (_started.length > _startedCap) _started.removeRange(0, _started.length - _startedCap);
    unawaited(_prefs!.setStringList(startedKey, List.of(_started)));
    return true;
  }

  // ------------------------------------------------------------ storage

  void _saveSoon() {
    _saveTimer ??= Timer(const Duration(seconds: 3), () {
      _saveTimer = null;
      _save();
    });
  }

  void _save() {
    final p = _prefs;
    if (p == null || !enabled) return;
    _saveTimer?.cancel();
    _saveTimer = null;
    unawaited(p.setString(queueKey, jsonEncode({'seq': _seq, 'q': _queue})));
  }

  // ------------------------------------------------------------ sending

  /// Sends queued events (one batch at a time). Never throws.
  Future<void> flush() {
    if (!enabled || _queue.isEmpty) return Future.value();
    return _sending ??= _send().whenComplete(() => _sending = null);
  }

  Future<void> _send() async {
    final until = _backoffUntil;
    if (until != null && _clock().isBefore(until)) return;
    try {
      final token = await _token(forceRefresh: _forceRefresh);
      if (token == null || _queue.isEmpty) return;
      _forceRefresh = false;
      final count = _pendingId != null ? math.min(_pendingCount, _queue.length) : math.min(maxBatch, _queue.length);
      if (_pendingId == null || count != _pendingCount) {
        _pendingId = '$_salt-${_seq++}';
        _pendingCount = count;
      }
      final batch = _queue.sublist(0, count);
      final res = await _client!
          .post(
            Uri.parse(_endpoint),
            headers: {
              'content-type': 'application/json',
              'authorization': 'Bearer $token',
              'apikey': AppConfig.supabaseAnonKey,
            },
            body: jsonEncode({'batch': _pendingId, 'events': batch}),
          )
          .timeout(const Duration(seconds: 15));
      final code = res.statusCode;
      if (code == 200 || code == 400 || code == 413) {
        // Counted (or never countable): drop it.
        _queue.removeRange(0, math.min(count, _queue.length));
        _pendingId = null;
        _pendingCount = 0;
        _backoffUntil = null;
        _save();
        if (_queue.length >= maxBatch) unawaited(Future(flush));
        return;
      }
      if (code == 401) _forceRefresh = true;
      final retry = int.tryParse(res.headers['retry-after'] ?? '');
      _backoffUntil = _clock().add(
        code == 429 ? Duration(seconds: retry ?? 900) : Duration(seconds: retry ?? 60),
      );
    } catch (e) {
      // Offline / slow: the queue stays for the next try.
      _backoffUntil = _clock().add(const Duration(seconds: 30));
    }
  }
}
