import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/auth_service.dart';
import '../../services/premium_service.dart';
import '../../state/catalog.dart';
import '../../state/user_prefs.dart';
import 'legal_notice.dart';
import 'onboarding_widgets.dart';

/// 04 Login (Jump Cut, follows the theme: paper by default): optional
/// sign-in (step 2 of 2 during onboarding); "Later" skips. A fan of three
/// story posters (the viewer's picks first) melts into the page above the
/// title; on success a check pops over the tapped button before we move on.
///
/// * Default ([AppConfig.phoneLogin] false): "Continue with Apple" (iPhone
///   only, placed first: App Store guideline 4.8) and "Continue with Google".
/// * PHONE_LOGIN=true: the phone → code steps, with the same buttons under
///   "or".
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.onboarding = false});

  /// True during first-open setup (step 2 of 2): "Later"/success call AppNav.finishOnboarding.
  /// False when opened from Profile: pop with true on success.
  final bool onboarding;

  /// Tests only: overrides [AppConfig.phoneLogin].
  @visibleForTesting
  static bool? debugPhoneLogin;

  static bool get phoneLoginEnabled => debugPhoneLogin ?? AppConfig.phoneLogin;

  /// Debug builds show the Google button even when it is not set up (a tap
  /// explains), so a missing client id is noticed. Release builds hide it:
  /// a store reviewer must never meet a button that cannot work.
  @visibleForTesting
  static bool debugShowUnconfigured = kDebugMode;

  /// Google button on this build (Android and iPhone).
  static bool showGoogle(AuthService auth) => auth.googleAvailable || debugShowUnconfigured;

  /// Sign in with Apple: iPhone only, placed first (App Store guideline 4.8).
  static bool showApple(AuthService auth) => defaultTargetPlatform == TargetPlatform.iOS && auth.appleAvailable;

  /// At least one way to sign in exists (Profile hides "Sign in" otherwise).
  static bool offersSignIn(AuthService auth) => phoneLoginEnabled || showGoogle(auth) || showApple(auth);

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

enum _Step { phone, code }

const _resendSeconds = 30;

/// The check that pops over the tapped sign-in button shows this long
/// before the screen moves on.
const _successHold = Duration(milliseconds: 300);

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();

  /// Bumped on every error: [ShakeX] shakes the field / code row.
  int _shakeTick = 0;
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.termsUri);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.privacyUri);

  _Step _step = _Step.phone;
  bool _busy = false;
  String? _error;
  int _resendLeft = 0;
  Timer? _resendTimer;
  bool _done = false;

  /// Google/Apple sign-in in progress (that button shows busy, all disabled).
  SocialProvider? _socialBusy;
  String? _socialError;

  /// Google/Apple sign-in succeeded: its button wears the check until we leave.
  SocialProvider? _socialDone;

  @override
  void initState() {
    super.initState();
    _phoneFocus.addListener(_onFocus);
    _codeFocus.addListener(_onFocus);
    _phone.addListener(_clearError);
  }

  void _onFocus() => setState(() {});

  void _clearError() {
    if (_error != null && _step == _Step.phone) setState(() => _error = null);
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phone.dispose();
    _code.dispose();
    _phoneFocus.dispose();
    _codeFocus.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- actions

  /// Terms / Privacy; not configured (null) = the words are plain text.
  void _open(Uri? uri) {
    if (uri != null) unawaited(openLegalPage(context, uri));
  }

  void _leave(bool signedIn) {
    if (_done) return;
    _done = true;
    // Signed in or carried on past "By continuing you agree…".
    unawaited(context.read<UserPrefs>().acceptLegal());
    FocusManager.instance.primaryFocus?.unfocus();
    if (widget.onboarding) {
      AppNav.finishOnboarding(context);
    } else {
      Navigator.of(context).pop(signedIn);
    }
  }

  void _back() {
    if (_step == _Step.code) {
      _toPhoneStep();
      return;
    }
    if (widget.onboarding) {
      Navigator.of(context).maybePop();
    } else {
      Navigator.of(context).pop(false);
    }
  }

  void _toPhoneStep() {
    _resendTimer?.cancel();
    _code.clear();
    setState(() {
      _step = _Step.phone;
      _error = null;
      _busy = false;
    });
    _phoneFocus.requestFocus();
  }

  Future<void> _sendCode() async {
    if (_busy) return;
    final s = S.of(context);
    final auth = context.read<AuthService>();
    if (AuthService.normalizeIndianPhone(_phone.text) == null) {
      setState(() => _error = s.invalidPhone);
      _nudge();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await auth.sendOtp(_phone.text);
    if (!mounted) return;
    switch (r) {
      case OtpSendResult.sent:
        _code.clear();
        setState(() {
          _busy = false;
          _step = _Step.code;
        });
        _startResendTimer();
        // Wait for the step cross-fade before raising the keyboard.
        Future<void>.delayed(KMotion.base, () {
          if (mounted && _step == _Step.code) _codeFocus.requestFocus();
        });
      case OtpSendResult.invalidPhone:
        setState(() {
          _busy = false;
          _error = s.invalidPhone;
        });
        _nudge();
      case OtpSendResult.failed:
        setState(() {
          _busy = false;
          _error = s.somethingWrong;
        });
    }
  }

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendLeft = _resendSeconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendLeft = math.max(0, _resendLeft - 1));
      if (_resendLeft == 0) t.cancel();
    });
  }

  Future<void> _verify() async {
    if (_busy) return;
    final s = S.of(context);
    final auth = context.read<AuthService>();
    if (_code.text.length < auth.codeLength) {
      _codeFocus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await auth.verifyOtp(_phone.text, _code.text);
    if (!mounted) return;
    switch (r) {
      case OtpVerifyResult.ok:
        KHaptics.medium();
        setState(() => _busy = false);
        _leave(true);
      case OtpVerifyResult.wrongCode:
        _code.clear();
        setState(() {
          _busy = false;
          _error = s.wrongCode;
        });
        _nudge();
        _codeFocus.requestFocus();
      case OtpVerifyResult.failed:
        setState(() {
          _busy = false;
          _error = s.somethingWrong;
        });
    }
  }

  Future<void> _social(SocialProvider provider) async {
    if (_socialBusy != null || _busy || _socialDone != null) return;
    final s = S.of(context);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _socialBusy = provider;
      _socialError = null;
    });
    final r = await context.read<AuthService>().signInWith(provider);
    if (!mounted) return;
    setState(() {
      _socialBusy = null;
      if (r == SocialSignInResult.ok) _socialDone = provider;
      _socialError = switch (r) {
        SocialSignInResult.ok || SocialSignInResult.cancelled => null,
        SocialSignInResult.unavailable => s.signInUnavailable,
        SocialSignInResult.failed => s.signInFailed,
      };
    });
    if (r == SocialSignInResult.ok) {
      // The check pops over the button, then we move on.
      KHaptics.medium();
      Future<void>.delayed(_successHold, () {
        if (mounted) _leave(true);
      });
    } else if (_socialError != null) {
      KHaptics.medium();
    }
  }

  /// Error feedback: a short horizontal shake (haptic only with reduce motion).
  void _nudge() {
    KHaptics.medium();
    setState(() => _shakeTick++);
  }

  // ---------------------------------------------------------------- UI

  String _displayPhone() {
    final e164 = AuthService.normalizeIndianPhone(_phone.text);
    if (e164 == null) return _phone.text;
    final d = e164.substring(3);
    return '+91 ${d.substring(0, 5)} ${d.substring(5)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final codeLength = context.select<AuthService, int>((a) => a.codeLength);
    final (isDemo, apple, google) = context.select<AuthService, (bool, bool, bool)>(
      (a) => (a.isDemo, LoginScreen.showApple(a), LoginScreen.showGoogle(a)),
    );
    final reduce = context.reduceMotion;
    final phoneLogin = LoginScreen.phoneLoginEnabled;

    // Apple first and only on iPhone; Android shows Google alone.
    final social = _SocialButtons(
      apple: apple,
      google: google,
      busy: _socialBusy,
      done: _socialDone,
      locked: _busy,
      error: _socialError,
      demoNote: isDemo && (apple || google)
          ? s.demoSignInNote
          // Release build with nothing set up: say so instead of an empty page.
          : (!apple && !google && !phoneLogin ? s.signInUnavailable : null),
      onTap: _social,
    );

    final body = !phoneLogin
        ? _SocialStep(key: const ValueKey('social'), onboarding: widget.onboarding, buttons: social)
        : _step == _Step.phone
        ? _PhoneStep(
            key: const ValueKey(_Step.phone),
            onboarding: widget.onboarding,
            controller: _phone,
            focus: _phoneFocus,
            codeLength: codeLength,
            error: _error,
            busy: _busy,
            shakeTick: _shakeTick,
            onSend: _sendCode,
            social: social,
          )
        : _CodeStep(
            key: const ValueKey(_Step.code),
            onboarding: widget.onboarding,
            phone: _displayPhone(),
            controller: _code,
            focus: _codeFocus,
            codeLength: codeLength,
            demoHint: isDemo ? s.demoCodeHint(AppConfig.demoOtpCode) : null,
            error: _error,
            busy: _busy,
            resendLeft: _resendLeft,
            shakeTick: _shakeTick,
            onChanged: (v) {
              if (_error != null) setState(() => _error = null);
              if (v.length == codeLength) _verify();
            },
            onVerify: _verify,
            onResend: _sendCode,
            onChangeNumber: _toPhoneStep,
          );

    final linkStyle = TextStyle(
      color: c.ink,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
      decorationColor: c.inkMuted,
    );
    // Vertical padding keeps a ~48 dp band around the inline links.
    final terms = Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: s.termsPrefix),
            TextSpan(
              text: s.terms,
              style: AppConfig.termsUri == null ? null : linkStyle,
              recognizer: AppConfig.termsUri == null ? null : _termsTap,
            ),
            TextSpan(text: s.and),
            // Non-breaking space keeps the link on one line.
            TextSpan(
              text: s.privacyPolicy.replaceAll(' ', '\u00A0'),
              style: AppConfig.privacyUri == null ? null : linkStyle,
              recognizer: AppConfig.privacyUri == null ? null : _privacyTap,
            ),
            TextSpan(text: s.termsSuffix),
          ],
        ),
        textAlign: TextAlign.center,
        style: KText.caption.copyWith(fontSize: 12, height: 18 / 12, fontWeight: FontWeight.w400, color: c.inkMuted),
      ),
    );

    return PopScope(
      canPop: !phoneLogin || _step == _Step.phone,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && phoneLogin && _step == _Step.code) _toPhoneStep();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        child: OnboardingPage(
          designBottom: 32,
          gap: 22,
          footer: terms,
          wash: false,
          hero: _LoginHero(
            topBar: OnboardingTopBar(
              onBack: _back,
              actionLabel: s.later,
              // A sign-in that just succeeded counts, even mid-check.
              onAction: () => _leave(_socialDone != null),
            ),
          ),
          children: [
            AnimatedSwitcher(
              duration: KMotion.base,
              switchInCurve: KMotion.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              transitionBuilder: (child, anim) {
                if (reduce) return FadeTransition(opacity: anim, child: child);
                final forward = child.key == const ValueKey(_Step.code);
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween(begin: Offset(forward ? 0.06 : -0.06, 0), end: Offset.zero).animate(anim),
                    child: child,
                  ),
                );
              },
              child: body,
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- poster fan

/// Top of the Login page: the back / "Later" bar over a fan of three story
/// posters (the viewer's picks first) whose lower part melts into the page.
/// With no posters (catalog still empty) or the keyboard up it is just the
/// bar.
class _LoginHero extends StatelessWidget {
  const _LoginHero({required this.topBar});

  final Widget topBar;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final interests = context.select<UserPrefs, List<String>>((p) => p.interests);
    // Rebuild when the catalog's series change.
    context.select<Catalog, Object>((cat) => cat.series);
    final ordered = context.read<Catalog>().forYou(interests);
    final posters = [
      for (final x in ordered)
        if (x.poster.isNotEmpty) x.poster,
    ].take(3).toList();
    final barTop = math.max(8.0, pad.top + 4);
    final bar = Padding(padding: EdgeInsets.fromLTRB(20, barTop, 20, 0), child: topBar);
    // No posters yet, or the keyboard is up (phone / code entry): just the
    // bar, so the field and its button stay in view.
    if (posters.isEmpty || MediaQuery.viewInsetsOf(context).bottom > 0) return bar;

    final posterH = (size.height * 0.25).clamp(150.0, 212.0);
    final posterW = posterH * 120 / 212;
    final fanTop = barTop + KSize.tapTarget + 4;
    // Room under the posters for their soft shadows, inside the fade.
    final heroH = fanTop + posterH + 28;
    // Clip: poster shadows are paint-only and would leak under the title.
    return ClipRect(
      child: SizedBox(
        height: heroH,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // A warm light behind the fan (static, faded out by the scrim).
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: heroH,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(0, (fanTop + posterH * 0.45) / heroH * 2 - 1),
                      radius: 0.75,
                      colors: [
                        c.ember.withValues(alpha: c.isLight ? 0.16 : 0.12),
                        c.ember.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: fanTop,
              height: posterH,
              child: _PosterFan(posters: posters, width: posterW, height: posterH),
            ),
            // Posters (and their shadows) melt into the paper.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: heroH * 0.5,
              child: IgnorePointer(
                child: DecoratedBox(decoration: BoxDecoration(gradient: KScrim.fadeTo(c.bg))),
              ),
            ),
            Positioned(left: 0, right: 0, top: 0, child: bar),
          ],
        ),
      ),
    );
  }
}

/// Three posters fanned -7° / 0 / +7° around their bottom centres, offset
/// -64 / 0 / +64 (at 120 dp wide), the first (best match) on top. On first
/// build they spread out from one stacked card (420 ms, small overshoot).
/// Reduce motion: already fanned.
class _PosterFan extends StatefulWidget {
  const _PosterFan({required this.posters, required this.width, required this.height});

  final List<String> posters;
  final double width;
  final double height;

  @override
  State<_PosterFan> createState() => _PosterFanState();
}

class _PosterFanState extends State<_PosterFan> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: KMotion.overshoot);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (context.reduceMotion) {
      _c.value = 1;
    } else {
      // Let the page transition land first.
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _poster(String src, int cacheW) => ArtShadow(
    source: src,
    borderRadius: const BorderRadius.all(Radius.circular(KRadius.lg)),
    depth: 0.8,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(KRadius.lg),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: KImage(src, cacheWidth: cacheW),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final p = widget.posters;
    final cacheW = KImage.cacheWidthFor(context, widget.width);
    final k = widget.width / 120;
    // Paint order: sides first, the best match on top.
    final centre = _poster(p[0], cacheW);
    final left = p.length > 1 ? _poster(p[1], cacheW) : null;
    final right = p.length > 2 ? _poster(p[2], cacheW) : null;
    Widget side(Widget child, double dir) => AnimatedBuilder(
      animation: _t,
      child: child,
      builder: (_, child) {
        final t = _t.value;
        return Transform.translate(
          offset: Offset(dir * 64 * k * t, 6 * t),
          child: Transform.rotate(
            angle: dir * 7 * math.pi / 180 * t,
            alignment: Alignment.bottomCenter,
            child: Transform.scale(scale: 1 - 0.06 * t, alignment: Alignment.bottomCenter, child: child),
          ),
        );
      },
    );
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: Center(
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [?(left == null ? null : side(left, -1)), ?(right == null ? null : side(right, 1)), centre],
            ),
          ),
        ),
      ),
    );
  }
}

/// 52 dp saffron disc with a check, popped over the button that signed in.
class _SuccessCheck extends StatelessWidget {
  const _SuccessCheck();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopIn(
      duration: const Duration(milliseconds: 240),
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: c.primary,
          shape: BoxShape.circle,
          border: Border.all(color: c.bg, width: 2),
          boxShadow: c.isLight
              ? [
                  BoxShadow(
                    color: c.primary.withValues(alpha: 0.5),
                    blurRadius: 18,
                    spreadRadius: -8,
                    offset: const Offset(0, 8),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Icon(Icons.check_rounded, size: 30, color: c.onPrimary),
      ),
    );
  }
}

// ---------------------------------------------------------------- phone step

class _PhoneStep extends StatelessWidget {
  const _PhoneStep({
    super.key,
    required this.onboarding,
    required this.controller,
    required this.focus,
    required this.codeLength,
    required this.error,
    required this.busy,
    required this.shakeTick,
    required this.onSend,
    required this.social,
  });

  final bool onboarding;
  final TextEditingController controller;
  final FocusNode focus;
  final int codeLength;
  final String? error;
  final bool busy;
  final int shakeTick;
  final VoidCallback onSend;
  final Widget social;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final borderColor = error != null
        ? c.danger
        : (focus.hasFocus ? c.primary : (c.isLight ? c.border.withValues(alpha: 0) : c.border));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggerIn(
          index: 0,
          onceKey: 'login-head',
          child: StepHeader(
            step: onboarding ? 2 : null,
            total: 2,
            title: s.loginTitle,
            // loginSub promises Premium on any phone; not without Premium.
            subtitle: context.select<PremiumService, bool>((p) => p.available || p.isPremium)
                ? s.loginSub
                : s.socialLoginSub,
          ),
        ),
        const SizedBox(height: 22),
        Text(
          s.mobileNumber,
          style: KText.bodyStrong.copyWith(fontSize: 14, height: 21 / 14, color: c.ink),
        ),
        const SizedBox(height: 8),
        ShakeX(
          trigger: shakeTick,
          child: GestureDetector(
            onTap: focus.requestFocus,
            child: AnimatedContainer(
              duration: KMotion.micro,
              constraints: const BoxConstraints(minHeight: KSize.ctaHeight),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: c.isLight ? c.surfaceRaised : c.surface,
                borderRadius: BorderRadius.circular(KRadius.xl),
                border: Border.all(color: borderColor, width: 1.5),
                boxShadow: c.cardShadow,
              ),
              child: Row(
                children: [
                  Text(s.countryCode, style: KText.bodyStrong.copyWith(fontSize: 16, color: c.ink)),
                  const SizedBox(width: 10),
                  SizedBox(width: 1, height: 24, child: ColoredBox(color: c.border)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.telephoneNumberNational],
                      inputFormatters: [_IndianPhoneFormatter()],
                      onSubmitted: (_) => onSend(),
                      cursorColor: c.primary,
                      style: KText.body.copyWith(fontSize: 16, color: c.ink),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: const EdgeInsets.symmetric(vertical: 15),
                        hintText: s.phoneHint,
                        hintStyle: KText.body.copyWith(fontSize: 16, color: c.inkMuted.withValues(alpha: 0.8)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        _Note(text: error ?? s.otpNote(codeLength), isError: error != null),
        const SizedBox(height: 22),
        // Enabled only once a full 10-digit number is typed (no punitive shake).
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, v, _) => OnboardingCta(
            label: s.sendCode,
            busy: busy,
            onTap: v.text.replaceAll(' ', '').length == 10 ? onSend : null,
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: SizedBox(height: 1, child: ColoredBox(color: c.border)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                s.or,
                style: KText.caption.copyWith(fontWeight: FontWeight.w400, height: 19.5 / 13, color: c.inkMuted),
              ),
            ),
            Expanded(
              child: SizedBox(height: 1, child: ColoredBox(color: c.border)),
            ),
          ],
        ),
        const SizedBox(height: 22),
        social,
      ],
    );
  }
}

// ---------------------------------------------------------------- Google / Apple

/// The default sign-in page: why sign in, then the provider buttons.
class _SocialStep extends StatelessWidget {
  const _SocialStep({super.key, required this.onboarding, required this.buttons});

  final bool onboarding;
  final Widget buttons;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    const step = Duration(milliseconds: 50);
    // No Premium on this platform (Android v1): no Premium benefit.
    final premiumOn = context.select<PremiumService, bool>((p) => p.available || p.isPremium);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StaggerIn(
          index: 0,
          onceKey: 'login-head',
          child: StepHeader(step: onboarding ? 2 : null, total: 2, title: s.loginTitle, subtitle: s.socialLoginSub),
        ),
        const SizedBox(height: 18),
        StaggerIn(
          index: 1,
          step: step,
          onceKey: 'login-benefits',
          child: _Benefit(icon: Icons.bookmark_rounded, text: s.loginBenefitList),
        ),
        if (premiumOn)
          StaggerIn(
            index: 2,
            step: step,
            onceKey: 'login-benefits',
            child: _Benefit(icon: Icons.workspace_premium_rounded, text: s.loginBenefitPremium),
          ),
        StaggerIn(
          index: 3,
          step: step,
          onceKey: 'login-benefits',
          child: _Benefit(icon: Icons.lock_rounded, text: s.loginBenefitPrivate),
        ),
        const SizedBox(height: 24),
        buttons,
      ],
    );
  }
}

class _Benefit extends StatelessWidget {
  const _Benefit({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: c.isLight ? c.primarySoft : c.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 19, color: c.primary),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.bodyStrong.copyWith(color: c.ink), text),
            ),
          ),
        ],
      ),
    );
  }
}

/// Apple (first, iPhone only) and Google buttons + error / demo note.
class _SocialButtons extends StatelessWidget {
  const _SocialButtons({
    required this.apple,
    required this.google,
    required this.busy,
    required this.done,
    required this.locked,
    required this.error,
    required this.demoNote,
    required this.onTap,
  });

  final bool apple;
  final bool google;
  final SocialProvider? busy;

  /// Signed in with this one: a check pops over it.
  final SocialProvider? done;

  /// Another action (phone code) is running.
  final bool locked;
  final String? error;
  final String? demoNote;
  final ValueChanged<SocialProvider> onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final idle = busy == null && done == null && !locked;
    // While one provider works (or just succeeded), the others step back.
    Widget wrap(SocialProvider p, Widget button) {
      final active = busy ?? done;
      return Stack(
        alignment: Alignment.center,
        children: [
          AnimatedOpacity(duration: KMotion.base, opacity: active != null && active != p ? 0.4 : 1, child: button),
          if (done == p) const IgnorePointer(child: _SuccessCheck()),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apple) ...[
          wrap(
            SocialProvider.apple,
            SignInButton(
              key: const ValueKey('sign-in-apple'),
              brand: SignInBrand.apple,
              label: s.continueWithApple,
              busy: busy == SocialProvider.apple,
              onTap: idle ? () => onTap(SocialProvider.apple) : null,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (google)
          wrap(
            SocialProvider.google,
            SignInButton(
              key: const ValueKey('sign-in-google'),
              brand: SignInBrand.google,
              label: s.continueWithGoogle,
              busy: busy == SocialProvider.google,
              onTap: idle ? () => onTap(SocialProvider.google) : null,
            ),
          ),
        if (error != null || demoNote != null) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: error != null,
            child: _Note(text: error ?? demoNote!, isError: error != null),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- code step

class _CodeStep extends StatelessWidget {
  const _CodeStep({
    super.key,
    required this.onboarding,
    required this.phone,
    required this.controller,
    required this.focus,
    required this.codeLength,
    required this.demoHint,
    required this.error,
    required this.busy,
    required this.resendLeft,
    required this.shakeTick,
    required this.onChanged,
    required this.onVerify,
    required this.onResend,
    required this.onChangeNumber,
  });

  final bool onboarding;
  final String phone;
  final TextEditingController controller;
  final FocusNode focus;
  final int codeLength;
  final String? demoHint;
  final String? error;
  final bool busy;
  final int resendLeft;
  final int shakeTick;
  final ValueChanged<String> onChanged;
  final VoidCallback onVerify;
  final VoidCallback onResend;
  final VoidCallback onChangeNumber;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StepHeader(step: onboarding ? 2 : null, total: 2, title: s.enterCode, subtitle: s.codeSentTo(phone)),
        const SizedBox(height: 22),
        ShakeX(
          trigger: shakeTick,
          child: _CodeBoxes(
            controller: controller,
            focus: focus,
            length: codeLength,
            error: error != null,
            onChanged: onChanged,
            onSubmitted: onVerify,
          ),
        ),
        const SizedBox(height: 8),
        _Note(text: error ?? demoHint ?? '', isError: error != null),
        const SizedBox(height: 22),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (_, v, _) =>
              OnboardingCta(label: s.verify, busy: busy, onTap: v.text.length == codeLength ? onVerify : null),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Flexible(
              child: resendLeft > 0
                  ? Container(
                      constraints: const BoxConstraints(minHeight: KSize.tapTarget),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        s.resendIn(resendLeft),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.caption.copyWith(color: c.inkMuted),
                      ),
                    )
                  : _TextLink(label: s.resendCode, color: c.primary, onTap: busy ? null : onResend),
            ),
            const SizedBox(width: 12),
            const Spacer(),
            Flexible(
              child: _TextLink(label: s.changeNumber, color: c.ink, onTap: onChangeNumber),
            ),
          ],
        ),
      ],
    );
  }
}

/// Boxes showing the typed digits over one invisible text field (so paste
/// and SMS autofill work). The active box gets the saffron border.
class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({
    required this.controller,
    required this.focus,
    required this.length,
    required this.error,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final int length;
  final bool error;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    final reduce = context.reduceMotion;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final w = math.min(64.0, (box.maxWidth - gap * (length - 1)) / length);
        return SizedBox(
          height: 60,
          child: Stack(
            children: [
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (_, v, _) {
                  final text = v.text;
                  return Row(
                    children: [
                      for (var i = 0; i < length; i++) ...[
                        if (i > 0) const SizedBox(width: gap),
                        AnimatedContainer(
                          duration: KMotion.fast,
                          width: w,
                          height: 60,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: i < text.length
                                ? (c.isLight ? c.surfaceRaised : c.surface)
                                : (c.isLight ? c.surface : c.bg),
                            borderRadius: BorderRadius.circular(KRadius.poster),
                            border: Border.all(
                              width: 1.5,
                              color: error
                                  ? c.danger
                                  : (focus.hasFocus && i == math.min(text.length, length - 1)
                                        ? c.primary
                                        : (c.isLight ? c.border.withValues(alpha: 0) : c.border)),
                            ),
                            boxShadow: i < text.length ? c.cardShadow : null,
                          ),
                          // Each digit lands with a small pop (1.12 → 1, 120 ms).
                          child: i < text.length
                              ? TweenAnimationBuilder<double>(
                                  key: ValueKey('$i-${text[i]}'),
                                  tween: Tween(begin: reduce ? 1 : 1.12, end: 1),
                                  duration: const Duration(milliseconds: 120),
                                  curve: Curves.easeOut,
                                  builder: (_, v, child) => Transform.scale(scale: v, child: child),
                                  child: Text(
                                    text[i],
                                    textScaler: TextScaler.noScaling,
                                    style: KText.title.copyWith(fontSize: 24, height: 1, color: c.ink),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  );
                },
              ),
              // The real input: transparent, on top, so taps focus it.
              Positioned.fill(
                child: Semantics(
                  label: s.enterCode,
                  textField: true,
                  child: Opacity(
                    opacity: 0,
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      maxLength: length,
                      showCursor: false,
                      enableInteractiveSelection: false,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(length),
                      ],
                      onChanged: onChanged,
                      onSubmitted: (_) => onSubmitted(),
                      decoration: const InputDecoration(
                        counterText: '',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- bits

class _Note extends StatelessWidget {
  const _Note({required this.text, required this.isError});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AnimatedSwitcher(
      duration: KMotion.base,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
      child: Text(
        text,
        key: ValueKey(text),
        style: KText.caption.copyWith(
          fontWeight: isError ? FontWeight.w500 : FontWeight.w400,
          height: 19.5 / 13,
          color: isError ? c.danger : c.inkMuted,
        ),
      ),
    );
  }
}

class _TextLink extends StatelessWidget {
  const _TextLink({required this.label, required this.color, this.onTap});
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: label,
    // At least a 48 dp target; the label stays centred in it.
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KSize.tapTarget, minWidth: KSize.tapTarget),
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: color),
        ),
      ),
    ),
  );
}

/// Digits only, max 10, shown as "98765 43210".
class _IndianPhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    // Pasted "+91 98765 43210" / "098765 43210".
    if (digits.length > 10 && digits.startsWith('91')) digits = digits.substring(2);
    if (digits.length > 10 && digits.startsWith('0')) digits = digits.substring(1);
    if (digits.length > 10) digits = digits.substring(0, 10);
    final text = digits.length > 5 ? '${digits.substring(0, 5)} ${digits.substring(5)}' : digits;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
