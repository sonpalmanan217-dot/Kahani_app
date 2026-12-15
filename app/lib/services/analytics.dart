import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/models.dart';
import 'supabase_headers.dart';

/// Our own product analytics (no third-party SDK, no ad identifiers).
///
/// Events are queued in SharedPreferences and sent in batches to the `track`
/// Edge Function (backend/supabase/functions/track) with the viewer's
/// Supabase token: every [flushEvery] (5 min, and only when something is
/// waiting), when the app goes to the background ([onPause]), or when
/// [maxBatch] (200) events are waiting. A typical session therefore costs one
/// or two calls of the `track` function (Supabase counts every call). The
/// server takes at most 200 events per batch (`MAX_EVENTS` in
/// track/events.ts): keep [maxBatch] at or below it. The server only keeps
/// daily counts (admin panel › Analytics), never the raw events.
///
/// Nothing is lost between flushes: the queue is saved on the phone (a few
/// seconds after each event and when the app goes to the background), and a
/// batch that was sent but not confirmed keeps its id, even across a restart,
/// so the server drops it if it already counted it.
///
/// Off when there is no backend (demo) and in tests. Call sites use the
/// global [Analytics.I] one-liners; before [Analytics.install] they do nothing.
///
/// Collection requires an opt-in (Profile › "Share usage data", [allowed]): nothing
/// is queued or sent while that is off, and the waiting queue is deleted.
///
/// Until the viewer continues past the first-run Terms notice ([held]),
/// events only wait in memory: nothing is saved or sent, and they are gone
/// if the app closes first.
class Analytics {
  Analytics(
    this._prefs, {
    required Future<String?> Function({bool forceRefresh}) accessToken,
    this.viewerId,
    bool? enabled,
    bool allowed = true,
    bool held = false,
    http.Client? client,
    String? endpoint,
    String? forgetEndpoint,
    TargetPlatform? platform,
    this.flushEvery = defaultFlushEvery,
    this.maxBatch = defaultMaxBatch,
    this.maxQueue = 1000,
    DateTime Function()? clock,
  }) : _token = accessToken,
       enabled = enabled ?? (enabledByConfig && AppConfig.hasBackend && AppConfig.functionsUrl.isNotEmpty),
       _client = client ?? http.Client(),
       _endpoint = endpoint ?? '${AppConfig.functionsUrl}/track',
       _forgetEndpoint =
           forgetEndpoint ??
           (AppConfig.supabaseUrl.isEmpty ? '' : '${AppConfig.supabaseUrl}/rest/v1/rpc/analytics_forget'),
       _platform = platform ?? defaultTargetPlatform,
       _clock = clock ?? DateTime.now {
    _allowed = allowed;
    _held = held;
    _owner = viewerId?.call();
    if (!_allowed) {
      _discard();
    } else if (viewerId == null || _owner != null) {
      _load();
    }
  }

  bool _held = false;

  /// The first-run notice is not accepted yet: keep events in memory only.
  bool get held => _held;

  /// Accepted: what waited in memory is saved and sent from now on.
  set held(bool v) {
    if (v == _held) return;
    _held = v;
    if (v || !_on || _queue.isEmpty) return;
    _save();
    unawaited(flush());
  }

  static const defaultFlushEvery = Duration(minutes: 5);

  /// Same as the server's per-batch limit (MAX_EVENTS in track/events.ts).
  static const defaultMaxBatch = 200;

  /// `--dart-define=ANALYTICS=false` turns analytics off.
  static const enabledByConfig = bool.fromEnvironment('ANALYTICS', defaultValue: true);

  static const ownerKey = 'analytics_owner_v1';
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
    : viewerId = null,
      _prefs = null,
      _token = _noToken,
      enabled = false,
      _allowed = false,
      _client = null,
      _endpoint = '',
      _forgetEndpoint = '',
      _platform = TargetPlatform.android,
      _clock = DateTime.now,
      flushEvery = Duration.zero,
      maxBatch = 0,
      maxQueue = 0;

  static Future<String?> _noToken({bool forceRefresh = false}) async => null;

  // Production supplies the Supabase user ID separately from its rotating
  // token. A null ID while auth is restoring cannot own or send an event.
  final String? Function()? viewerId;
  String? _owner;
  int _generation = 0;

  final SharedPreferences? _prefs;
  final Future<String?> Function({bool forceRefresh}) _token;
  final bool enabled;
  late bool _allowed;
  final http.Client? _client;
  final String _endpoint;

  /// `rpc/analytics_forget` (schema.sql): deletes the viewer's own analytics record.
  final String _forgetEndpoint;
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

  /// The viewer allows usage data (UserPrefs.shareUsageData).
  bool get allowed => _allowed;

  /// Turning it off drops everything waiting (memory and storage), stops
  /// queueing and sending, and asks the server to delete the viewer's
  /// analytics record ([forget], best effort); turning it back on starts fresh.
  set allowed(bool v) {
    if (v == _allowed) return;
    final wasOwner = viewerId == null || (_owner != null && viewerId!() == _owner);
    _allowed = v;
    if (v) {
      _owner = viewerId?.call();
      if (viewerId == null || _owner != null) _load();
      return;
    }
    _discard();
    if (enabled && wasOwner) unawaited(forget());
  }

  /// Rebind after auth changes. No old batch can migrate to a new token,
  /// even if the previous account's sends finish after the switch.
  void viewerChanged() {
    if (viewerId == null) return;
    final next = viewerId!();
    if (_owner == next) return;
    if (_owner != null) _discard();
    _owner = next;
    if (next != null && _allowed) _load();
  }

  /// Session teardown is a local reset, not a request to erase any
  /// newly signed-in viewer's server analytics.
  void clearViewer() {
    _allowed = false;
    _discard();
  }

  void _discard() {
    _generation++;
    _queue.clear();
    _started.clear();
    _pendingId = null;
    _pendingCount = _seq = 0;
    _salt = '';
    _firstOpen = _installPending = _forceRefresh = false;
    _lastOpen = _backoffUntil = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    final p = _prefs;
    if (p == null || !enabled) return;
    for (final key in [queueKey, startedKey, installPendingKey, saltKey, seenKey, ownerKey]) {
      if (p.containsKey(key)) unawaited(p.remove(key));
    }
  }

  /// Deletes the viewer's analytics record on the server (POST
  /// `rpc/analytics_forget` with the viewer's token). Best effort: offline,
  /// signed out or an older server just leaves it to the account deletion /
  /// e-mail route in the privacy policy. Waits for a batch already on its way,
  /// so that batch cannot re-create the record afterwards. Never throws.
  Future<bool> forget() async {
    final generation = _generation;
    final owner = _owner;
    bool current() => generation == _generation && (viewerId == null || (owner != null && owner == viewerId!()));
    final client = _client;
    if (!enabled || client == null || _forgetEndpoint.isEmpty) return false;
    try {
      await _sending;
    } catch (_) {}
    try {
      if (!current()) return false;
      final token = await _token();
      if (!current() || token == null || token.isEmpty) return false;
      final res = await client
          .post(
            Uri.parse(_forgetEndpoint),
            headers: supabaseHeaders(accessToken: token, json: true),
            body: '{}',
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) debugPrint('analytics_forget: HTTP ${res.statusCode}');
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('analytics_forget failed (${e.runtimeType})');
      return false;
    }
  }

  /// Configured on AND allowed by the viewer.
  bool get _on {
    if (!enabled || !_allowed) return false;
    viewerChanged();
    return viewerId == null || _owner != null;
  }

  void _load() {
    final p = _prefs;
    if (p == null || !enabled) return;
    try {
      if (viewerId != null && p.getString(ownerKey) != _owner) {
        // Also reject pre-upgrade queues without an owner.
        _discard();
        unawaited(p.setString(ownerKey, _owner!));
      }
      final raw = p.getString(queueKey);
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        _seq = (m['seq'] as num?)?.toInt() ?? 0;
        for (final e in (m['q'] as List? ?? const [])) {
          if (e is Map) _queue.add(e.cast<String, Object?>());
        }
        // A batch sent just before the app was closed: resend it with the
        // same id, so the server drops it if it already counted it.
        final pid = m['pid'];
        final pc = (m['pc'] as num?)?.toInt() ?? 0;
        if (pid is String && pid.isNotEmpty && pc > 0 && pc <= _queue.length) {
          _pendingId = pid;
          _pendingCount = pc;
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
      debugPrint('Analytics: bad queue, reset (${e.runtimeType})');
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
    if (!_on) return;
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
    if (!_on) return;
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
  /// the Android Play referrer result. On iPhone there is no passive clipboard read; [openedByLink] = the app was opened by a share link. Without
  /// either, the source stays open until the viewer types an app code
  /// ('code') or leaves the app ('organic').
  void installChecked({Uri? link, bool openedByLink = false}) {
    if (!_on || !_firstOpen) return;
    _firstOpen = false;
    if (link != null) {
      _sendInstallSource(_platform == TargetPlatform.iOS ? 'link' : 'referrer');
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
    if (!_on || !_firstTime('s:${e.id}')) return;
    log('episode_start', {'series': e.seriesId, 'ep': e.episodeNumber});
    if (e.episodeNumber == 2 || e.instagramPart2) log('part2_start', {'series': e.seriesId});
  }

  /// Played to the end. Only the first time per episode on this phone.
  void episodeComplete(Episode e) {
    if (!_on || !_firstTime('c:${e.id}')) return;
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
    if (!_on) return;
    log('search_code_used');
    if (_installPending) _sendInstallSource('code');
  }

  /// App went to the background: settle the install source, send the queue.
  Future<void> onPause() async {
    if (!_on) return;
    if (_installPending) _sendInstallSource('organic');
    _save();
    await flush();
  }

  /// App came back: counts as an open after 30+ minutes away (daily users).
  void onResume() {
    final last = _lastOpen;
    if (!_on || last == null) return;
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
    if (_held) return;
    _saveTimer ??= Timer(const Duration(seconds: 3), () {
      _saveTimer = null;
      _save();
    });
  }

  void _save() {
    final p = _prefs;
    if (p == null || !_on || _held) return;
    _saveTimer?.cancel();
    _saveTimer = null;
    unawaited(
      p.setString(
        queueKey,
        jsonEncode({
          'seq': _seq,
          'q': _queue,
          if (_pendingId != null) ...{'pid': _pendingId, 'pc': _pendingCount},
        }),
      ),
    );
  }

  // ------------------------------------------------------------ sending

  /// Sends queued events (one batch at a time). Never throws.
  Future<void> flush() {
    if (!_on || _held || _queue.isEmpty) return Future.value();
    return _sending ??= _send().whenComplete(() => _sending = null);
  }

  Future<void> _send() async {
    final generation = _generation;
    final until = _backoffUntil;
    if (until != null && _clock().isBefore(until)) return;
    try {
      final token = await _token(forceRefresh: _forceRefresh);
      if (!_on || _held || generation != _generation || token == null || token.isEmpty || _queue.isEmpty) return;
      _forceRefresh = false;
      final count = _pendingId != null ? math.min(_pendingCount, _queue.length) : math.min(maxBatch, _queue.length);
      if (_pendingId == null || count != _pendingCount) {
        _pendingId = '$_salt-${_seq++}';
        _pendingCount = count;
        // Remember it before sending, in case the app is closed mid-request.
        _save();
      }
      final batch = _queue.sublist(0, count);
      final sentId = _pendingId;
      final res = await _client!
          .post(
            Uri.parse(_endpoint),
            headers: supabaseHeaders(accessToken: token, json: true),
            body: jsonEncode({'batch': _pendingId, 'events': batch}),
          )
          .timeout(const Duration(seconds: 15));
      // Opted out while this batch was on its way: the queue was already
      // deleted (and may hold new events if switched back on); leave it be.
      if (!_on || generation != _generation || _pendingId != sentId) return;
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
      _backoffUntil = _clock().add(code == 429 ? Duration(seconds: retry ?? 900) : Duration(seconds: retry ?? 60));
    } catch (e) {
      if (generation != _generation) return;
      // Offline / slow: the queue stays for the next try.
      _backoffUntil = _clock().add(const Duration(seconds: 30));
    }
  }
}
