import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'platform_extras.dart';
import 'social_sign_in.dart';
import 'supabase_headers.dart';

export 'social_sign_in.dart' show SocialProvider;

enum OtpSendResult { sent, invalidPhone, failed }

enum OtpVerifyResult { ok, wrongCode, failed }

/// Outcome of "Continue with Google" / "Sign in with Apple".
enum SocialSignInResult {
  ok,

  /// The viewer closed the sheet: no message.
  cancelled,

  /// Not set up on this build (client ids missing, Apple on Android).
  unavailable,
  failed,
}

/// Outcome of Profile › Delete account.
enum DeleteAccountResult {
  deleted,

  /// The viewer closed Apple's confirmation sheet: nothing was deleted.
  cancelled,
  failed,
}

/// Supabase Auth session + optional Google / Apple (and, behind
/// [AppConfig.phoneLogin], phone OTP) sign-in.
///
/// * With Supabase configured, every install gets a user id at first launch
///   through **anonymous sign-in** (`POST /auth/v1/signup` with no
///   credentials; enable "Anonymous sign-ins" in Supabase). Video tokens, rate
///   limits, ad unlocks and RevenueCat (`appUserId`) all use that id.
/// * Phone OTP **upgrades** the anonymous user (same id): `PUT /auth/v1/user
///   {phone}` + verify `type: phone_change`. If that number already belongs to
///   an account, it falls back to a normal SMS sign-in (`/otp` + `type: sms`)
///   and the app switches to that account's id.
/// * Google / Apple: the native sheet returns an OpenID **ID token**, which is
///   exchanged at `POST /auth/v1/token?grant_type=id_token` `{provider,
///   id_token, nonce}`. An anonymous viewer is **linked** in place (same
///   request with the anonymous access token as Bearer and `link_identity:
///   true`; GoTrue adds the identity to that user and clears is_anonymous, so
///   the id, unlocks and purchases stay). If that Google/Apple account
///   already belongs to a Kahani user (error_code `identity_already_exists`
///   or `email_exists`; any other refusal is a failure), it signs in to that
///   account instead. Then only My List, likes and watch progress follow
///   (`UserSyncService` merges this phone's copies); ad unlocks and Premium
///   granted to the abandoned guest id are moved by the `merge-guest` Edge
///   Function (best effort, [_mergeGuest]), and the app asks RevenueCat to
///   sync store purchases to the new id (main.dart).
/// * [deleteAccount]: Profile › Delete account (stores require it once
///   accounts exist): the `delete-account` function deletes the user and
///   every row (FK cascade) and revokes Sign in with Apple.
/// * Without a backend: demo mode, the code is always [AppConfig.demoOtpCode]
///   (1234), Google/Apple sign-in is simulated (see [signInWith]; debug and
///   profile builds only, never in a release build) and there is no user id.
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
    bool persistSession = true,
    SocialSignIn? social,
    bool? release,
    String? functionsUrl,
  }) : _client = client ?? http.Client(),
       _social = social ?? NativeSocialSignIn(),
       _baseDir = baseDir ?? getApplicationSupportDirectory,
       _persistSession = persistSession && !kIsWeb,
       _clock = clock ?? DateTime.now,
       _backend = backend ?? AppConfig.hasBackend,
       _release = release ?? kReleaseMode,
       _functionsUrl = functionsUrl ?? AppConfig.functionsUrl {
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
  final bool _persistSession;
  final bool _release;
  final String _functionsUrl;
  final SocialSignIn _social;
  String? _phone;
  String? _name;
  String? _email;

  /// Set after a Google/Apple sign-in (null for phone and anonymous users).
  SocialProvider? _provider;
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
  int _sessionVersion = 0;
  int _loginAttempt = 0;
  Future<void> _storage = Future<void>.value();

  // A different session must neither wait for nor take the result of an
  // earlier refresh. This also covers signing back into the same account.
  void _endSessionRequests() {
    _sessionVersion++;
    _refreshing = null;
    _ensuring = null;
  }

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
    unawaited(_prepareSocial());
    // Web previews and widget tests have no app-private files.
    if (!_persistSession) return;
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
      _email = j['email'] as String?;
      _provider = SocialProvider.values.where((p) => p.id == j['provider']).firstOrNull;
      _access = j['access'] as String?;
      _refresh = j['refresh'] as String?;
      _userId = j['user_id'] as String? ?? (_access == null ? null : jwtSubject(_access!));
      _anonymous = j['anonymous'] == true;
      final exp = j['expires_at'];
      _expiresAt = exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true) : null;
      // A demo (simulated) sign-in saved by a build without a backend, or an
      // account whose session is gone: not signed in on a backend build.
      if (_backend && (_access == null || _anonymous)) _forgetAccount();
      notifyListeners();
    } catch (e) {
      debugPrint('Auth session load failed: ${e.runtimeType}');
    }
  }

  Future<void> _writeSession(File f) => f.writeAsString(
    jsonEncode({
      'phone': _phone,
      'name': _name,
      'email': _email,
      'provider': _provider?.id,
      'access': _access,
      'refresh': _refresh,
      'user_id': _userId,
      'anonymous': _anonymous,
      'expires_at': _expiresAt == null ? null : _expiresAt!.millisecondsSinceEpoch ~/ 1000,
    }),
    flush: true,
  );

  bool get isDemo => !_backend;

  /// Signed in with Google, Apple or a phone number (anonymous device users
  /// are not). On a backend build this needs a real, non-anonymous session.
  bool get isSignedIn => (_phone != null || _provider != null) && (isDemo || (_access != null && !_anonymous));

  void _forgetAccount() {
    _provider = null;
    _phone = null;
    _name = null;
    _email = null;
  }

  Future<void> _prepareSocial() async {
    try {
      await _social.prepare();
      notifyListeners();
    } catch (e) {
      debugPrint('Sign-in setup check failed: ${e.runtimeType}');
    }
  }

  /// Google or Apple, when signed in with one of them.
  SocialProvider? get provider => _provider;

  /// Account e-mail from Google/Apple. Null when unknown or when it is
  /// Apple's private relay address (nobody recognises those).
  String? get email {
    final e = _email;
    if (e == null || e.isEmpty || e.toLowerCase().endsWith('@privaterelay.appleid.com')) return null;
    return e;
  }

  /// The Google sheet can be shown (always true in a debug demo, simulated
  /// there; never in a release build without a backend).
  bool get googleAvailable => isDemo ? !_release : _social.googleReady;

  /// Sign in with Apple can be shown (iPhone; always true in a debug demo).
  bool get appleAvailable => isDemo ? !_release : _social.appleReady;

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

  /// Publishable key in `apikey`; the user's access token (when given) as
  /// the Bearer. Without one (anonymous sign-up, refresh, OTP, id-token
  /// sign-in) there is no Authorization header at all.
  Map<String, String> _headers({String? bearer}) => supabaseHeaders(accessToken: bearer, json: true);

  Uri _auth(String path) => Uri.parse('${AppConfig.supabaseUrl}/auth/v1/$path');

  // ---------------------------------------------------------------- session

  /// Makes sure this install has a Supabase user (anonymous sign-in on first
  /// launch). No-op in demo mode or when a session exists. Never throws.
  Future<void> ensureSession() {
    if (isDemo || _access != null) return Future.value();
    final version = _sessionVersion;
    return _ensuring ??= _signInAnonymously(version).whenComplete(() {
      if (version == _sessionVersion) _ensuring = null;
    });
  }

  Future<void> _signInAnonymously(int version) async {
    try {
      final res = await _client
          .post(_auth('signup'), headers: _headers(), body: jsonEncode({'data': <String, Object>{}}))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        debugPrint('Anonymous sign-in failed: HTTP ${res.statusCode}');
        return;
      }
      if (version != _sessionVersion || _access != null) return;
      _applySession(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
      notifyListeners();
      await _persist();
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
    final owner = _userId;
    final version = _sessionVersion;
    final renewed = await _refreshSession();
    if (version != _sessionVersion || owner != _userId) return null;
    return renewed ?? (fresh && access == _access ? access : null);
  }

  /// Refreshes the access token ahead of time when it expires within
  /// [within] (call at launch and on resume), so the first request after a
  /// long pause, often a tap on a video, does not wait for a token refresh.
  /// Does nothing without a session (no anonymous sign-up before the
  /// first-run notice). If the server rejects the refresh token (revoked or
  /// expired), the shared refresh path starts over with a new anonymous
  /// session, exactly as a refresh on a request would. Never throws.
  Future<void> preRefresh({Duration within = const Duration(minutes: 15)}) async {
    if (isDemo) return;
    final access = _access;
    if (access == null || _refresh == null) return;
    final exp = _expiresAt ?? _jwtExpiry(access);
    if (exp != null && exp.isAfter(_clock().toUtc().add(within))) return;
    try {
      await _refreshSession();
    } catch (e) {
      debugPrint('Early token refresh failed: ${e.runtimeType}');
    }
  }

  static DateTime? _jwtExpiry(String jwt) {
    final exp = _jwtClaims(jwt)?['exp'];
    return exp is num ? DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true) : null;
  }

  Future<String?> _refreshSession() {
    final version = _sessionVersion;
    return _refreshing ??= _doRefresh(version).whenComplete(() {
      if (version == _sessionVersion) _refreshing = null;
    });
  }

  Future<String?> _doRefresh(int version) async {
    final owner = _userId;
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
      // A refresh started by the previous viewer cannot restore that
      // session or evict a new one if it finishes after an account change.
      if (version != _sessionVersion || owner != _userId || token != _refresh) return null;
      if (res.statusCode == 200) {
        _applySession(jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
        notifyListeners();
        await _persist();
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
    // An anonymous session never carries an account (e.g. a fresh guest
    // after the old session expired).
    if (_anonymous) _forgetAccount();
    final phone = user is Map ? user['phone'] as String? : null;
    if (phone != null && phone.isNotEmpty && !_anonymous) {
      _phone = phone.startsWith('+') ? phone : '+$phone';
    }
    if (user is Map && !_anonymous) {
      final email = user['email'];
      if (email is String && email.isNotEmpty) _email = email;
      final meta = user['user_metadata'];
      final name = meta is Map ? (meta['full_name'] ?? meta['name']) : null;
      if (name is String && name.trim().isNotEmpty) _name = name.trim();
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
    final attempt = ++_loginAttempt;
    final token = code.trim();
    if (isDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (attempt != _loginAttempt) return OtpVerifyResult.failed;
      if (token != AppConfig.demoOtpCode) return OtpVerifyResult.wrongCode;
      _phone = phone;
      notifyListeners();
      await _persist();
      return attempt == _loginAttempt ? OtpVerifyResult.ok : OtpVerifyResult.failed;
    }
    final type = _otpType[phone] ?? 'sms';
    // SMS sign-in to an existing account leaves this guest behind.
    final guest = type == 'sms' && _anonymous ? _access : null;
    try {
      final bearer = type == 'phone_change' ? await validAccessToken() : null;
      if (attempt != _loginAttempt) return OtpVerifyResult.failed;
      final res = await _client
          .post(
            _auth('verify'),
            headers: _headers(bearer: bearer),
            body: jsonEncode({'type': type, 'phone': phone, 'token': token}),
          )
          .timeout(const Duration(seconds: 20));
      if (attempt != _loginAttempt) return OtpVerifyResult.failed;
      if (res.statusCode == 200) {
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        if (j is Map<String, dynamic> && j['access_token'] != null) {
          _endSessionRequests();
          _applySession(j);
        } else {
          // phone_change may answer with the user only: refresh for a JWT
          // that no longer says is_anonymous.
          if (type != 'phone_change' || await _refreshSession() == null) return OtpVerifyResult.failed;
        }
        if (attempt != _loginAttempt || _anonymous || _access == null) return OtpVerifyResult.failed;
        _phone = phone;
        _otpType.remove(phone);
        notifyListeners();
        await _persist();
        if (attempt != _loginAttempt) return OtpVerifyResult.failed;
        if (guest != null) unawaited(_mergeGuest(guest));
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

  // ---------------------------------------------------------------- Google / Apple

  Future<SocialSignInResult> signInWithGoogle() => signInWith(SocialProvider.google);

  Future<SocialSignInResult> signInWithApple() => signInWith(SocialProvider.apple);

  /// Native Google / Apple sheet, then the Supabase id_token exchange.
  ///
  /// DEMO MODE (no backend, debug/profile builds only): nothing can be
  /// exchanged, so the sign-in is simulated: a signed-in "Demo viewer" with
  /// an e-mail-like label, so the whole flow (login screen, Profile header,
  /// sign out) can be tried on a simulator. Only Google with its client ids
  /// configured (GOOGLE_WEB_CLIENT_ID, plus Google.xcconfig on iPhone) still
  /// opens the real sheet there and shows the chosen account's name/e-mail.
  /// Apple is always simulated in the demo (its sheet needs a paid team's
  /// provisioning). A release build without a backend refuses (unavailable).
  Future<SocialSignInResult> signInWith(SocialProvider provider) async {
    final attempt = ++_loginAttempt;
    try {
      if (isDemo && _release) return SocialSignInResult.unavailable;
      if (isDemo && provider == SocialProvider.google) await _social.prepare();
      if (isDemo && !(provider == SocialProvider.google && _social.googleReady)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
        await _signedInLocally(provider, name: demoName, email: demoEmail);
        return attempt == _loginAttempt ? SocialSignInResult.ok : SocialSignInResult.cancelled;
      }
      final cred = provider == SocialProvider.google ? await _social.google() : await _social.apple();
      if (cred == null || attempt != _loginAttempt) return SocialSignInResult.cancelled;
      if (isDemo) {
        await _signedInLocally(provider, name: cred.name ?? demoName, email: cred.email ?? demoEmail);
        return attempt == _loginAttempt ? SocialSignInResult.ok : SocialSignInResult.cancelled;
      }
      return await _exchangeIdToken(cred, attempt);
    } on SocialSignInUnavailable catch (e) {
      debugPrint('Sign-in unavailable: ${e.reason}');
      return SocialSignInResult.unavailable;
    } catch (e) {
      debugPrint('${provider.id} sign-in failed: ${e.runtimeType}');
      return SocialSignInResult.failed;
    }
  }

  /// Demo account shown after a simulated sign-in.
  static const demoName = 'Demo viewer';
  static const demoEmail = 'demo.viewer@example.com';

  Future<void> _signedInLocally(SocialProvider provider, {required String name, required String email}) async {
    _provider = provider;
    _name = name;
    _email = email;
    notifyListeners();
    await _persist();
  }

  Future<http.Response> _idTokenGrant(Map<String, Object> body, {String? bearer}) => _client
      .post(
        _auth('token').replace(queryParameters: {'grant_type': 'id_token'}),
        headers: _headers(bearer: bearer),
        body: jsonEncode(body),
      )
      .timeout(const Duration(seconds: 20));

  Future<SocialSignInResult> _exchangeIdToken(SocialCredential cred, int attempt) async {
    final body = <String, Object>{
      'provider': cred.provider.id,
      'id_token': cred.idToken,
      'nonce': ?cred.rawNonce,
      'access_token': ?cred.accessToken,
    };
    await ensureSession();
    if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
    http.Response? res;
    String? guest;
    // 1. Link to the anonymous user (keeps the id and everything on it).
    if (_anonymous) {
      final bearer = await validAccessToken();
      if (bearer != null) {
        if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
        final linked = await _idTokenGrant({...body, 'link_identity': true}, bearer: bearer);
        if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
        if (linked.statusCode == 200) {
          res = linked;
        } else {
          final code = _errorCode(linked);
          // Only "this Google/Apple account already has a Kahani user" means
          // sign in to that one. Anything else (5xx, bad token or nonce,
          // email_not_confirmed: GoTrue may even have committed the link) is
          // a failure; retrying as a plain sign-in would not help.
          if (code != 'identity_already_exists' && code != 'email_exists') {
            debugPrint('Identity link failed: HTTP ${linked.statusCode} ${code ?? ''}');
            return SocialSignInResult.failed;
          }
          debugPrint('Identity already has an account ($code); signing in to it');
          guest = bearer;
        }
      }
    }
    // 2. Plain sign-in (creates the account or opens the existing one).
    if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
    res ??= await _idTokenGrant(body);
    if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
    if (res.statusCode != 200) {
      debugPrint('id_token sign-in failed: HTTP ${res.statusCode}');
      return SocialSignInResult.failed;
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is! Map<String, dynamic> || j['access_token'] == null) return SocialSignInResult.failed;
    _name = null;
    _email = null;
    _phone = null;
    _endSessionRequests();
    _applySession(j);
    if (_anonymous) {
      // The server did not turn this into an account (e.g. an unverified
      // e-mail waiting for confirmation): still a guest.
      debugPrint('Sign-in answered with an anonymous session');
      notifyListeners();
      await _persist();
      return SocialSignInResult.failed;
    }
    _provider = cred.provider;
    _email ??= cred.email;
    if (_name == null && cred.name != null) {
      // Apple shares the name only on the very first sign-in and never puts
      // it in the id token: keep it on the account for other phones.
      _name = cred.name;
      unawaited(_saveName(cred.name!));
    }
    notifyListeners();
    // Do not tell the sign-in screen it can finish while a cold start
    // would still read the anonymous session.
    await _persist();
    if (attempt != _loginAttempt) return SocialSignInResult.cancelled;
    if (guest != null && jwtSubject(guest) != _userId) unawaited(_mergeGuest(guest));
    return SocialSignInResult.ok;
  }

  /// GoTrue's machine-readable error (`error_code`, or a string `code` on
  /// some versions), or null.
  static String? _errorCode(http.Response res) {
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      if (j is! Map) return null;
      final code = j['error_code'] ?? j['code'];
      return code is String ? code : null;
    } catch (_) {
      return null;
    }
  }

  Uri _function(String name) => Uri.parse('$_functionsUrl/$name');

  /// Moves ad unlocks and Premium of the guest left behind by a sign-in to
  /// an existing account (proof: both sessions). Best effort: on failure the
  /// viewer keeps what the account already had (Premium bought in the store
  /// comes back through RevenueCat / Restore purchases).
  Future<void> _mergeGuest(String guestToken) async {
    final bearer = _access;
    if (bearer == null || _functionsUrl.isEmpty) return;
    try {
      final res = await _client
          .post(
            _function('merge-guest'),
            headers: _headers(bearer: bearer),
            body: jsonEncode({'guest_token': guestToken}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) debugPrint('merge-guest: HTTP ${res.statusCode}');
    } catch (e) {
      debugPrint('merge-guest failed: ${e.runtimeType}');
    }
  }

  /// A guest (anonymous user, no sign-in) that has data on our server: its
  /// guest ID, ad unlocks, analytics record and, on iPhone, a Premium bought
  /// as a guest. Profile then offers "Delete my data".
  bool get isServerGuest => !isDemo && !isSignedIn && _access != null && _userId != null;

  /// Profile › Delete account (signed in) or Delete my data (guest): deletes
  /// the account and everything stored with it on the server (the
  /// `delete-account` function deletes anonymous users the same way), then
  /// continues as a fresh guest. Apple accounts confirm once more in Apple's
  /// sheet (its one-time code lets the server revoke the app's Sign in with
  /// Apple access). In the demo the simulated account is just forgotten.
  Future<DeleteAccountResult> deleteAccount() async {
    final guest = isServerGuest;
    if (!isSignedIn && !guest) return DeleteAccountResult.failed;
    final targetId = _userId;
    if (isDemo) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await signOut();
      return DeleteAccountResult.deleted;
    }
    try {
      String? appleCode;
      if (_provider == SocialProvider.apple && _social.appleReady) {
        try {
          appleCode = await _social.appleAuthorizationCode();
          if (appleCode == null) return DeleteAccountResult.cancelled;
        } on SocialSignInUnavailable catch (e) {
          // Deleting still works; the server logs that Apple was not revoked.
          debugPrint('Apple re-check unavailable: ${e.reason}');
        }
      }
      if (_functionsUrl.isEmpty) return DeleteAccountResult.failed;
      final bearer = await validAccessToken();
      if (bearer == null) return DeleteAccountResult.failed;
      // The session changed under us (an account's session expired and a new
      // guest started, or another guest ID): never delete the wrong user.
      if (targetId == null || _userId != targetId || guest != isServerGuest) return DeleteAccountResult.failed;
      final res = await _client
          .post(
            _function('delete-account'),
            headers: _headers(bearer: bearer),
            body: jsonEncode({'apple_authorization_code': ?appleCode}),
          )
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        debugPrint('delete-account: HTTP ${res.statusCode}');
        return DeleteAccountResult.failed;
      }
    } catch (e) {
      debugPrint('Account deletion failed: ${e.runtimeType}');
      return DeleteAccountResult.failed;
    }
    if (_userId != targetId) return DeleteAccountResult.deleted;
    if (_provider == SocialProvider.google) unawaited(_social.signOut());
    await _clearSession();
    unawaited(ensureSession());
    return DeleteAccountResult.deleted;
  }

  Future<void> _saveName(String name) async {
    try {
      final bearer = _access;
      if (bearer == null) return;
      await _client
          .put(
            _auth('user'),
            headers: _headers(bearer: bearer),
            body: jsonEncode({
              'data': {'full_name': name},
            }),
          )
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      debugPrint('Saving the name failed: ${e.runtimeType}');
    }
  }

  // Keep file operations in session order. A delayed save must never recreate
  // a signed-out account, or race the file deletion following a new login.
  Future<void> _persist() {
    if (!_persistSession) return Future.value();
    final version = _sessionVersion;
    return _storage = _storage.then((_) async {
      try {
        final file = await _sessionFile();
        if (version == _sessionVersion) await _writeSession(file);
      } catch (e) {
        // Kept in memory for this run; the viewer signs in again next time.
        debugPrint('Auth session save failed: ${e.runtimeType}');
      }
    });
  }

  Future<void> _clearSession() async {
    _endSessionRequests();
    _loginAttempt++;
    _otpType.clear();
    _phone = null;
    _name = null;
    _email = null;
    _provider = null;
    _access = null;
    _refresh = null;
    _userId = null;
    _anonymous = false;
    _expiresAt = null;
    final removal = _storage = _storage.then((_) => _deleteSavedSession());
    notifyListeners();
    await removal;
  }

  Future<void> _deleteSavedSession() async {
    for (final k in [_kPhone, _kName, _kAccess, _kRefresh]) {
      await _prefs.remove(k);
    }
    if (!_persistSession) return;
    try {
      final f = await _sessionFile();
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('Auth session delete failed: ${e.runtimeType}');
    }
  }

  /// Signs out of the Google / Apple / phone account. With a backend the app
  /// continues as a fresh anonymous user.
  Future<void> signOut() async {
    if (_provider == SocialProvider.google) unawaited(_social.signOut());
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
