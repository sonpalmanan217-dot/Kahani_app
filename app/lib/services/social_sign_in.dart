import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../config.dart';

/// Google or Apple.
enum SocialProvider {
  google('google'),
  apple('apple');

  const SocialProvider(this.id);

  /// Supabase provider name (`provider` in the id_token grant).
  final String id;
}

/// What the native Google / Apple sheet returned.
@immutable
class SocialCredential {
  const SocialCredential({
    required this.provider,
    required this.idToken,
    this.rawNonce,
    this.accessToken,
    this.name,
    this.email,
  });

  final SocialProvider provider;

  /// OpenID Connect ID token, exchanged with Supabase Auth.
  final String idToken;

  /// The un-hashed nonce. The provider got `sha256(rawNonce)` (hex) and
  /// embedded it in [idToken]; Supabase hashes this value and compares.
  final String? rawNonce;
  final String? accessToken;

  /// Shown in Profile until Supabase answers with its own copy. Apple sends
  /// the name and e-mail only the very first time a person signs in.
  final String? name;
  final String? email;
}

/// The native sign-in sheets. Injected into `AuthService` so tests can fake
/// them. Every method returns null when the viewer cancels and throws
/// [SocialSignInUnavailable] when the provider is not set up on this build.
abstract class SocialSignIn {
  /// The Google sheet can run on this build (client ids configured).
  bool get googleReady;

  /// Sign in with Apple can run here (iOS only).
  bool get appleReady;

  Future<SocialCredential?> google();
  Future<SocialCredential?> apple();

  /// Forgets the provider account (so the next sign-in shows the chooser).
  Future<void> signOut();
}

class SocialSignInUnavailable implements Exception {
  const SocialSignInUnavailable(this.reason);
  final String reason;
  @override
  String toString() => 'SocialSignInUnavailable($reason)';
}

/// Random URL-safe nonce (32 bytes of entropy).
String generateRawNonce([Random? random]) {
  final r = random ?? Random.secure();
  return base64Url.encode(List<int>.generate(32, (_) => r.nextInt(256))).replaceAll('=', '');
}

/// Hex SHA-256, the form Supabase (GoTrue) compares against the token's
/// `nonce` claim: `hex(sha256(raw)) == id_token.nonce`.
String sha256Hex(String raw) => sha256.convert(utf8.encode(raw)).toString();

/// Real sheets: package `google_sign_in` (Android Credential Manager / iOS
/// GoogleSignIn SDK) and `sign_in_with_apple` (AuthenticationServices).
class NativeSocialSignIn implements SocialSignIn {
  NativeSocialSignIn();

  // google_sign_in must be initialised exactly once per process and takes
  // the nonce at that point, so one nonce is used for this app run.
  Future<void>? _googleInit;
  String? _googleRawNonce;

  static bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get googleReady => AppConfig.googleConfigured;

  @override
  bool get appleReady => _isIos;

  Future<void> _initGoogle() => _googleInit ??= () {
    final raw = generateRawNonce();
    _googleRawNonce = raw;
    return GoogleSignIn.instance
        .initialize(
          // iOS needs its own client id; Android finds its OAuth client by
          // package name + SHA-1 (registered in Google Cloud), so null there.
          clientId: _isIos ? AppConfig.googleIosClientId : null,
          // The id token's audience: the Web client id configured in Supabase.
          serverClientId: AppConfig.googleWebClientId,
          nonce: sha256Hex(raw),
        )
        .catchError((Object e) {
          _googleInit = null; // let the next tap try again
          throw e;
        });
  }();

  @override
  Future<SocialCredential?> google() async {
    if (!googleReady) throw const SocialSignInUnavailable('google client ids missing');
    await _initGoogle();
    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled || e.code == GoogleSignInExceptionCode.interrupted) {
        return null;
      }
      if (e.code == GoogleSignInExceptionCode.clientConfigurationError ||
          e.code == GoogleSignInExceptionCode.providerConfigurationError) {
        throw SocialSignInUnavailable('google: ${e.code.name}');
      }
      rethrow;
    }
    final idToken = account.authentication.idToken;
    if (idToken == null) throw StateError('Google returned no id token');
    return SocialCredential(
      provider: SocialProvider.google,
      idToken: idToken,
      rawNonce: _googleRawNonce,
      name: account.displayName,
      email: account.email,
    );
  }

  @override
  Future<SocialCredential?> apple() async {
    if (!appleReady) throw const SocialSignInUnavailable('apple: iOS only');
    final raw = generateRawNonce();
    final AuthorizationCredentialAppleID cred;
    try {
      cred = await SignInWithApple.getAppleIDCredential(
        scopes: const [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName],
        nonce: sha256Hex(raw),
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) return null;
      rethrow;
    } on SignInWithAppleNotSupportedException {
      throw const SocialSignInUnavailable('apple: not supported on this device');
    }
    final idToken = cred.identityToken;
    if (idToken == null) throw StateError('Apple returned no identity token');
    final name = [cred.givenName, cred.familyName].whereType<String>().where((p) => p.trim().isNotEmpty).join(' ');
    return SocialCredential(
      provider: SocialProvider.apple,
      idToken: idToken,
      rawNonce: raw,
      name: name.isEmpty ? null : name,
      email: cred.email,
    );
  }

  @override
  Future<void> signOut() async {
    if (_googleInit == null) return;
    try {
      await _googleInit;
      await GoogleSignIn.instance.signOut();
    } catch (e) {
      debugPrint('Google sign-out failed: ${e.runtimeType}');
    }
  }
}
