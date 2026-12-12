import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/auth_service.dart';
import 'onboarding_widgets.dart';

/// 04 Login (design `Login`): optional sign-in (step 2 of 2 during
/// onboarding); "Later" skips.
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

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _phoneFocus = FocusNode();
  final _codeFocus = FocusNode();
  late final AnimationController _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.termsUrl);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.privacyUrl);

  _Step _step = _Step.phone;
  bool _busy = false;
  String? _error;
  int _resendLeft = 0;
  Timer? _resendTimer;
  bool _done = false;

  /// Google/Apple sign-in in progress (that button shows busy, all disabled).
  SocialProvider? _socialBusy;
  String? _socialError;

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
    _shake.dispose();
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- actions

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } catch (_) {
      if (mounted) AppNav.toast(context, S.of(context).somethingWrong);
    }
  }

  void _leave(bool signedIn) {
    if (_done) return;
    _done = true;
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
        HapticFeedback.mediumImpact();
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
    if (_socialBusy != null || _busy) return;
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
      _socialError = switch (r) {
        SocialSignInResult.ok || SocialSignInResult.cancelled => null,
        SocialSignInResult.unavailable => s.signInUnavailable,
        SocialSignInResult.failed => s.signInFailed,
      };
    });
    if (r == SocialSignInResult.ok) {
      HapticFeedback.mediumImpact();
      _leave(true);
    } else if (_socialError != null) {
      HapticFeedback.heavyImpact();
    }
  }

  /// Error feedback: a short horizontal shake (haptic only with reduce motion).
  void _nudge() {
    HapticFeedback.heavyImpact();
    if (!context.reduceMotion) _shake.forward(from: 0);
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
            shake: _shake,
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
            shake: _shake,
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
            TextSpan(text: s.terms, style: linkStyle, recognizer: _termsTap),
            TextSpan(text: s.and),
            // Non-breaking space keeps the link on one line.
            TextSpan(text: s.privacyPolicy.replaceAll(' ', ' '), style: linkStyle, recognizer: _privacyTap),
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
          designTop: 52,
          designBottom: 32,
          gap: 22,
          footer: terms,
          children: [
            OnboardingTopBar(onBack: _back, actionLabel: s.later, onAction: () => _leave(false)),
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
    required this.shake,
    required this.onSend,
    required this.social,
  });

  final bool onboarding;
  final TextEditingController controller;
  final FocusNode focus;
  final int codeLength;
  final String? error;
  final bool busy;
  final Animation<double> shake;
  final VoidCallback onSend;
  final Widget social;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final borderColor = error != null ? c.danger : (focus.hasFocus ? c.primary : c.border);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RiseIn(
          child: StepHeader(step: onboarding ? 2 : null, total: 2, title: s.loginTitle, subtitle: s.loginSub),
        ),
        const SizedBox(height: 22),
        Text(
          s.mobileNumber,
          style: KText.bodyStrong.copyWith(fontSize: 14, height: 21 / 14, color: c.ink),
        ),
        const SizedBox(height: 8),
        _Shake(
          animation: shake,
          child: GestureDetector(
            onTap: focus.requestFocus,
            child: AnimatedContainer(
              duration: KMotion.base,
              constraints: const BoxConstraints(minHeight: KSize.buttonHeight + 3),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(KRadius.md),
                border: Border.all(color: borderColor, width: 1.5),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RiseIn(
          child: StepHeader(step: onboarding ? 2 : null, total: 2, title: s.loginTitle, subtitle: s.socialLoginSub),
        ),
        const SizedBox(height: 22),
        _Benefit(icon: Icons.bookmark_rounded, text: s.loginBenefitList),
        _Benefit(icon: Icons.workspace_premium_rounded, text: s.loginBenefitPremium),
        _Benefit(icon: Icons.lock_rounded, text: s.loginBenefitPrivate),
        const SizedBox(height: 26),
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
            decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
            child: Icon(icon, size: 19, color: c.ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.body.copyWith(color: c.ink),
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
    required this.locked,
    required this.error,
    required this.demoNote,
    required this.onTap,
  });

  final bool apple;
  final bool google;
  final SocialProvider? busy;

  /// Another action (phone code) is running.
  final bool locked;
  final String? error;
  final String? demoNote;
  final ValueChanged<SocialProvider> onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final idle = busy == null && !locked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apple) ...[
          SignInButton(
            key: const ValueKey('sign-in-apple'),
            brand: SignInBrand.apple,
            label: s.continueWithApple,
            busy: busy == SocialProvider.apple,
            onTap: idle ? () => onTap(SocialProvider.apple) : null,
          ),
          const SizedBox(height: 12),
        ],
        if (google)
          SignInButton(
            key: const ValueKey('sign-in-google'),
            brand: SignInBrand.google,
            label: s.continueWithGoogle,
            busy: busy == SocialProvider.google,
            onTap: idle ? () => onTap(SocialProvider.google) : null,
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
    required this.shake,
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
  final Animation<double> shake;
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
        _Shake(
          animation: shake,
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
                            color: i < text.length ? c.surface : c.bg,
                            borderRadius: BorderRadius.circular(KRadius.md),
                            border: Border.all(
                              width: 1.5,
                              color: error
                                  ? c.danger
                                  : (focus.hasFocus && i == math.min(text.length, length - 1) ? c.primary : c.border),
                            ),
                          ),
                          child: AnimatedSwitcher(
                            duration: KMotion.fast,
                            transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                            child: Text(
                              i < text.length ? text[i] : '',
                              key: ValueKey('$i-${i < text.length ? text[i] : ''}'),
                              textScaler: TextScaler.noScaling,
                              style: KText.title.copyWith(fontSize: 24, height: 1, color: c.ink),
                            ),
                          ),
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

/// Horizontal error shake: decaying sine, 8 px peak.
class _Shake extends StatelessWidget {
  const _Shake({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (_, child) {
      final t = animation.value;
      final dx = (t == 0 || t == 1) ? 0.0 : math.sin(t * math.pi * 6) * 8 * (1 - t);
      return Transform.translate(offset: Offset(dx, 0), child: child);
    },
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
