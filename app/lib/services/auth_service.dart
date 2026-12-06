import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'platform_extras.dart';

enum OtpSendResult { sent, invalidPhone, failed }

enum OtpVerifyResult { ok, wrongCode, failed }

enum GoogleSignInResult { comingSoon }

/// Supabase Auth session + optional phone sign-in (OTP).
///
/// * With Supabase configured, every install gets a user id at first launch
///   through **anonymous sign-in** (`POST /auth/v1/signup` with no
///   credentials; enable "Anonymous sign-ins" in Supabase). Video tokens, rate
///   limits, ad unlocks and RevenueCat (`appUserId`) all use that id.
/// * Phone OTP **upgrades** the anonymous user (same id): `PUT /auth/v1/user
///   {phone}` + verify `type: phone_change`. If that number already belongs to
///   an account, it falls back to a normal SMS sign-in (`/otp` + `type: sms`)
///   and the app switches to that account's id.
/// * Without a backend: demo mode, the code is always [AppConfig.demoOtpCode]
///   (1234) and there is no user id.
///
/// Access tokens are refreshed before they expire ([validAccessToken]).
/// The session lives in `<app support dir>/secure/session.json`, excluded
/// from Android Auto Backup / device transfer and from iCloud backup; never in
/// SharedPreferences. Call [load] once at start-up, then [ensureSession].
class AuthService extends ChangeNotifier {
  AuthService(
    this._prefs, {
    http.Client? client,
    Future<Directory> Function()? baseDir,
    DateTime Function()? clock,
    bool? backend,
  }) : _client = client ?? http.Client(),
       _baseDir = baseDir ?? getApplicationSupportDirectory,
       _clock = clock ?? DateTime.now,
       _backend = backend ?? AppConfig.hasBackend {
    // Sessions saved by older builds (SharedPreferences): usable at once,
    // moved to the private file by [load].
    _phone = _prefs.getString(_kPhone);
    _name = _prefs.getString(_kName);
    _access = _prefs.getString(_kAccess);
    _refresh = _prefs.getString(_kRefresh);
    _userId = _access == null ? null : jwtSubject(_access!);
  }

  // Legacy SharedPreferences keys (migrated, then removed).
  static const _kPhone = 'auth_phone_v3';
  static const _kName = 'auth_name_v3';
  static const _kAccess = 'auth_access_v3';
  static const _kRefresh = 'auth_refresh_v3';

  final SharedPreferences _prefs;
  final http.Client _client;
  final Future<Directory> Function() _baseDir;
  final DateTime Function() _clock;
  final bool _backend;
  String? _phone;
  String? _name;
  String? _access;
  String? _refresh;
  String? _userId;
  bool _anonymous = false;

  /// Access token expiry (UTC). Null = unknown (treated as expired soon).
  DateTime? _expiresAt;

  /// phone (E.164) → 'phone_change' (upgrade the anonymous user) or 'sms'.
  final Map<String, String> _otpType = {};

  Future<String?>? _refreshing;
  Future<void>? _ensuring;

  /// Supabase access token (null in demo mode or when there is no session).
  /// May be close to expiry: prefer [validAccessToken] for requests.
  String? get accessToken => _access;

  /// Supabase user id (anonymous or phone). Null in demo mode.
  String? get userId => _userId;

  /// The session is an anonymous (device) user, not a phone account.
  bool get isAnonymous => _anonymous;

  /// There is a Supabase session (anonymous or phone).
  bool get hasSession => _access != null;

  Future<File> _sessionFile() async {
    final dir = Directory('${(await _baseDir()).path}/secure');
    if (!await dir.exists()) await dir.create(recursive: true);
    await PlatformExtras.excludeFromBackup(dir.path);
    return File('${dir.path}/session.json');
  }

  /// Reads the saved session (and migrates one from older builds).
  Future<void> load() async {
    // Web (design QA build): no app-private files; the session stays in memory.
    if (kIsWeb) return;
    try {
      final f = await _sessionFile();
      if (_prefs.containsKey(_kPhone)) {
        if (_phone != null) await _writeSession(f);
        for (final k in [_kPhone, _kName, _kAccess, _kRefresh]) {
          await _prefs.remove(k);
        }
        return;
      }
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      _phone = j['phone'] as String?;
      _name = j['name'] as String?;
      _access = j['access'] as String?;
      _refresh = j['refresh'] as String?;
      _userId = j['user_id'] as String? ?? (_access == null ? null : jwtSubject(_access!));
      _anonymous = j['anonymous'] == true;
      final exp = j['expires_at'];
      _expiresAt = exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true) : null;
      notifyListeners();
    } catch (e) {
      debugPrint('Auth session load failed: ${e.runtimeType}');
    }
  }

  Future<void> _writeSession(File f) => f.writeAsString(
    jsonEncode({
      'phone': _phone,
      'name': _name,
      'access': _access,
      'refresh': _refresh,
      'user_id': _userId,
      'anonymous': _anonymous,
      'expires_at': _expiresAt == null ? null : _expiresAt!.millisecondsSinceEpoch ~/ 1000,
    }),
    flush: true,
  );

  bool get isDemo => !_backend;

  /// Signed in with a phone number (anonymous device users are not).
  bool get isSignedIn => _phone != null;

  /// E.164, e.g. +919876543210.
  String? get phone => _phone;

  /// "+91 98••• ••210" for Profile.
  String? get maskedPhone {
    final p = _phone;
    if (p == null) return null;
    final digits = p.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) return p;
    final local = digits.substring(digits.length - 10);
    final cc = digits.substring(0, digits.length - 10);
    return '+${cc.isEmpty ? '91' : cc} ${local.substring(0, 2)}••• ••${local.substring(7)}';
  }

  /// Display name if known (not collected yet), else null.
  String? get displayName => _name;

  /// Number of digits the viewer must type.
  int get codeLength => isDemo ? AppConfig.demoOtpCode.length : AppConfig.otpLength;

  /// Accepts 10-digit Indian mobile numbers (spaces allowed), returns E.164 or null.
  static String? normalizeIndianPhone(String input) {
    var d = input.replaceAll(RegExp(r'\D'), '');
    if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    if (d.length != 10 || !RegExp(r'^[6-9]').hasMatch(d)) return null;
    return '+91$d';
  }

  /// `sub` claim of a JWT (the Supabase user id), or null.
  static String? jwtSubject(String jwt) => _jwtClaims(jwt)?['sub'] as String?;

  static Map<String, dynamic>? _jwtClaims(String jwt) {
    final parts = jwt.split('.');
    if (parts.length != 3) return null;
    try {
      final j = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, String> _headers({String? bearer}) => {
    'apikey': AppConfig.supabaseAnonKey,
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${bearer ?? AppConfig.supabaseAnonKey}',
  };

  Uri _auth(String path) => Uri.parse('${AppConfig.supabaseUrl}/auth/v1/$path');

  // ---------------------------------------------------------------- session

  /// Makes sure this install has a Supabase user (anonymous sign-in on first
  /// launch). No-op in demo mode or when a session exists. Never throws.
  Future<void> ensureSession() {
    if (isDemo || _access != null) return Future.value();
    return _ensuring ??= _signInAnonymously().whenComplete(() => _ensuring = null);
  }

  Future<void> _signInAnonymously() async {
    try {
      final res = await _client
          .post(_auth('signup'), headers: _headers(), body: jsonEncode({'data': <String, Object>{}}))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        debugPrint('Anonymous sign-in failed: HTTP ${res.statusCode}');
        return;
      }
      _applySession(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
      notifyListeners();
      unawaited(_persist());
    } catch (e) {
      debugPrint('Anonymous sign-in failed: ${e.runtimeType}');
    }
  }

  /// A non-expired access token (refreshed when it expires within a minute),
  /// creating an anonymous session first if needed. Null in demo mode or
  /// when offline without a session. [forceRefresh] after a 401.
  Future<String?> validAccessToken({bool forceRefresh = false}) async {
    if (isDemo) return null;
    if (_access == null) await ensureSession();
    final access = _access;
    if (access == null) return null;
    final exp = _expiresAt ?? _jwtExpiry(access);
    final fresh = exp != null && exp.isAfter(_clock().toUtc().add(const Duration(seconds: 60)));
    if (fresh && !forceRefresh) return access;
    return (await _refreshSession()) ?? (fresh ? access : null);
  }

  static DateTime? _jwtExpiry(String jwt) {
    final exp = _jwtClaims(jwt)?['exp'];
    return exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true) : null;
  }

  Future<String?> _refreshSession() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<String?> _doRefresh() async {
    final token = _refresh;
    if (token == null) return null;
    try {
      final res = await _client
          .post(
            _auth('token').replace(queryParameters: {'grant_type': 'refresh_token'}),
            headers: _headers(),
            body: jsonEncode({'refresh_token': token}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        _applySession(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
        notifyListeners();
        unawaited(_persist());
        return _access;
      }
      if (res.statusCode == 400 || res.statusCode == 401) {
        // Refresh token revoked/expired: start over with a new anonymous user
        // (a phone user signs in again from Profile).
        debugPrint('Session expired (HTTP ${res.statusCode})');
        await _clearSession();
        await ensureSession();
        return _access;
      }
      debugPrint('Token refresh failed: HTTP ${res.statusCode}');
    } catch (e) {
      debugPrint('Token refresh failed: ${e.runtimeType}');
    }
    return null;
  }

  /// Applies a GoTrue token response `{access_token, refresh_token,
  /// expires_in, expires_at, user{id, phone, is_anonymous}}`.
  void _applySession(Map<String, dynamic> j) {
    final access = j['access_token'] as String?;
    if (access == null) return;
    _access = access;
    _refresh = (j['refresh_token'] as String?) ?? _refresh;
    final now = _clock().toUtc();
    final expAt = j['expires_at'];
    final expIn = j['expires_in'];
    _expiresAt = expAt is num
        ? DateTime.fromMillisecondsSinceEpoch(expAt.toInt() * 1000, isUtc: true)
        : expIn is num
        ? now.add(Duration(seconds: expIn.toInt()))
        : _jwtExpiry(access);
    final user = j['user'];
    final claims = _jwtClaims(access);
    _userId = (user is Map ? user['id'] as String? : null) ?? claims?['sub'] as String? ?? _userId;
    final anon = (user is Map ? user['is_anonymous'] : null) ?? claims?['is_anonymous'];
    _anonymous = anon == true;
    final phone = user is Map ? user['phone'] as String? : null;
    if (phone != null && phone.isNotEmpty && !_anonymous) {
      _phone = phone.startsWith('+') ? phone : '+$phone';
    }
  }

  // ---------------------------------------------------------------- OTP

  Future<OtpSendResult> sendOtp(String rawPhone) async {
    final phone = normalizeIndianPhone(rawPhone);
    if (phone == null) return OtpSendResult.invalidPhone;
    if (isDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return OtpSendResult.sent;
    }
    try {
      // Upgrade the anonymous user in place (keeps its id, unlocks, purchases).
      if (_anonymous) {
        final bearer = await validAccessToken();
        if (bearer != null) {
          final res = await _client
              .put(
                _auth('user'),
                headers: _headers(bearer: bearer),
                body: jsonEncode({'phone': phone}),
              )
              .timeout(const Duration(seconds: 20));
          if (res.statusCode == 200) {
            _otpType[phone] = 'phone_change';
            return OtpSendResult.sent;
          }
          // 422: number already has an account → sign in to that one instead.
          debugPrint('Phone link not possible (HTTP ${res.statusCode}); using SMS sign-in');
        }
      }
      final res = await _client
          .post(_auth('otp'), headers: _headers(), body: jsonEncode({'phone': phone}))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return OtpSendResult.failed;
      _otpType[phone] = 'sms';
      return OtpSendResult.sent;
    } catch (e) {
      debugPrint('OTP send failed: ${e.runtimeType}');
      return OtpSendResult.failed;
    }
  }

  Future<OtpVerifyResult> verifyOtp(String rawPhone, String code) async {
    final phone = normalizeIndianPhone(rawPhone);
    if (phone == null) return OtpVerifyResult.failed;
    final token = code.trim();
    if (isDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (token != AppConfig.demoOtpCode) return OtpVerifyResult.wrongCode;
      _phone = phone;
      notifyListeners();
      unawaited(_persist());
      return OtpVerifyResult.ok;
    }
    final type = _otpType[phone] ?? 'sms';
    try {
      final bearer = type == 'phone_change' ? await validAccessToken() : null;
      final res = await _client
          .post(
            _auth('verify'),
            headers: _headers(bearer: bearer),
            body: jsonEncode({'type': type, 'phone': phone, 'token': token}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        if (j is Map<String, dynamic> && j['access_token'] != null) {
          _applySession(j);
        } else {
          // phone_change may answer with the user only: refresh for a JWT
          // that no longer says is_anonymous.
          await _refreshSession();
        }
        _anonymous = false;
        _phone = phone;
        _otpType.remove(phone);
        notifyListeners();
        unawaited(_persist());
        return OtpVerifyResult.ok;
      }
      return (res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403)
          ? OtpVerifyResult.wrongCode
          : OtpVerifyResult.failed;
    } catch (e) {
      debugPrint('OTP verify failed: ${e.runtimeType}');
      return OtpVerifyResult.failed;
    }
  }

  Future<GoogleSignInResult> signInWithGoogle() async => GoogleSignInResult.comingSoon;

  Future<void> _persist() async {
    if (kIsWeb) return;
    try {
      await _writeSession(await _sessionFile());
    } catch (e) {
      // Kept in memory for this run; the viewer signs in again next time.
      debugPrint('Auth session save failed: ${e.runtimeType}');
    }
  }

  Future<void> _clearSession() async {
    _phone = null;
    _name = null;
    _access = null;
    _refresh = null;
    _userId = null;
    _anonymous = false;
    _expiresAt = null;
    notifyListeners();
    for (final k in [_kPhone, _kName, _kAccess, _kRefresh]) {
      await _prefs.remove(k);
    }
    if (kIsWeb) return;
    try {
      final f = await _sessionFile();
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('Auth session delete failed: ${e.runtimeType}');
    }
  }

  /// Signs out of the phone account. With a backend the app continues as a
  /// fresh anonymous user.
  Future<void> signOut() async {
    final bearer = _access;
    if (!isDemo && bearer != null) {
      unawaited(
        _client
            .post(_auth('logout'), headers: _headers(bearer: bearer))
            .timeout(const Duration(seconds: 10))
            .then<void>((_) {}, onError: (_) {}),
      );
    }
    await _clearSession();
    if (!isDemo) unawaited(ensureSession());
  }
}
