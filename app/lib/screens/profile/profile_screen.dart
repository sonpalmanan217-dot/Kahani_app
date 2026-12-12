import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/ad_service.dart';
import '../../services/auth_service.dart';
import '../../services/premium_service.dart';
import '../../state/user_prefs.dart';
import '../onboarding/login_screen.dart';

/// Screen 15 — Profile & settings.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _scroll = ScrollController();
  int _lastReselect = 0;
  bool _privacyRequired = false;
  late final AdService _ads = context.read<AdService>();
  int _consentChecks = -1;

  @override
  void initState() {
    super.initState();
    _lastReselect = context.read<ShellController>().reselectCount;
    _ads.addListener(_onAds);
    _onAds();
  }

  /// Ads init can finish (or retry) after Profile was built: re-check then.
  void _onAds() {
    if (_ads.consentChecks == _consentChecks) return;
    _consentChecks = _ads.consentChecks;
    _checkPrivacy();
  }

  Future<void> _checkPrivacy() async {
    try {
      final required = await context.read<AdService>().privacyOptionsRequired();
      if (mounted && required != _privacyRequired) setState(() => _privacyRequired = required);
    } catch (_) {
      // Ads SDK not available (tests, unsupported platform): hide the row.
    }
  }

  @override
  void dispose() {
    _ads.removeListener(_onAds);
    _scroll.dispose();
    super.dispose();
  }

  bool _isDark(BuildContext context, ThemeMode mode) => switch (mode) {
    ThemeMode.dark => true,
    ThemeMode.light => false,
    ThemeMode.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
  };

  Future<void> _launch(Uri uri) async {
    final s = S.of(context);
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) AppNav.toast(context, s.couldNotOpen);
  }

  Future<void> _invite() async {
    final s = S.of(context);
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: s.inviteMessage(AppConfig.shareBaseUrl),
          subject: s.appName,
          sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) AppNav.toast(context, s.shareFailed);
    }
  }

  void _help() {
    final s = S.of(context);
    _launch(
      Uri(scheme: 'mailto', path: AppConfig.supportEmail, query: 'subject=${Uri.encodeComponent(s.feedbackSubject)}'),
    );
  }

  Future<void> _pickTheme() async {
    final prefs = context.read<UserPrefs>();
    await showKSheet<void>(
      context,
      builder: (ctx) {
        final s = S.of(ctx);
        return _ChoiceSheet<ThemeMode>(
          title: s.appearance,
          value: prefs.themeMode,
          options: [
            (ThemeMode.system, s.themeSystem, ''),
            (ThemeMode.light, s.themeLight, ''),
            (ThemeMode.dark, s.themeDark, ''),
          ],
          onSelected: (v) => prefs.setThemeMode(v),
        );
      },
    );
  }

  Future<void> _signOut() async {
    final s = S.of(context);
    await context.read<AuthService>().signOut();
    if (mounted) AppNav.toast(context, s.signedOut);
  }

  bool _deleting = false;

  /// Delete account (App Store 5.1.1(v), Google Play account deletion):
  /// confirm, then the server deletes the account and its data; the app
  /// continues as a fresh guest.
  Future<void> _deleteAccount() async {
    if (_deleting) return;
    final s = S.of(context);
    final auth = context.read<AuthService>();
    final ok = await showKSheet<bool>(
      context,
      builder: (ctx) {
        final c = ctx.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(KSpace.s5, KSpace.s2, KSpace.s5, KSpace.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.deleteAccountTitle, style: KText.title.copyWith(color: c.ink)),
              const SizedBox(height: KSpace.s1),
              Text(s.deleteAccountBody, style: KText.body.copyWith(color: c.inkMuted)),
              const SizedBox(height: KSpace.s5),
              KButton(
                key: const ValueKey('confirm-delete-account'),
                label: s.deleteAccount,
                onTap: () => Navigator.of(ctx).pop(true),
              ),
              const SizedBox(height: KSpace.s2),
              KButton(label: s.cancel, variant: KButtonVariant.secondary, onTap: () => Navigator.of(ctx).pop(false)),
            ],
          ),
        );
      },
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting = true);
    final r = await auth.deleteAccount();
    if (!mounted) return;
    setState(() => _deleting = false);
    switch (r) {
      case DeleteAccountResult.deleted:
        AppNav.toast(context, s.accountDeleted);
      case DeleteAccountResult.failed:
        AppNav.toast(context, s.deleteAccountFailed);
      case DeleteAccountResult.cancelled:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final pageBg = dark ? c.bg : c.surface;

    final reselect = context.select<ShellController, (AppTab, int)>((sh) => (sh.tab, sh.reselectCount));
    if (reselect.$1 == AppTab.profile && reselect.$2 != _lastReselect && _scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        context.reduceMotion ? _scroll.jumpTo(0) : _scroll.animateTo(0, duration: KMotion.slow, curve: KMotion.easeOut);
      });
    }
    _lastReselect = reselect.$2;

    // Narrow rebuilds: UserPrefs ticks during playback.
    final (reminder, autoplay, themeMode) = context.select<UserPrefs, (bool, bool, ThemeMode)>(
      (p) => (p.reminder, p.autoplay, p.themeMode),
    );
    final auth = context.watch<AuthService>();
    final premium = context.watch<PremiumService>();
    final prefs = context.read<UserPrefs>();

    return ColoredBox(
      color: pageBg,
      // Tablets / foldables: a centred phone-width column.
      child: KContentWidth(
        child: ListView(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(KSpace.gutter, math.max(52, top + 8), KSpace.gutter, KSpace.s6),
          children: [
            _Header(auth: auth),
            if (premium.isPremium || premium.available) ...[
              const SizedBox(height: 14),
              _PremiumCard(isPremium: premium.isPremium),
            ],
            const SizedBox(height: 14),
            const _StreakCard(),
            const SizedBox(height: 14),
            _Card(
              children: [
                // Hidden until reminders are really sent (no push yet).
                if (UserPrefs.remindersAvailable)
                  _Row(
                    icon: Icons.notifications_none_rounded,
                    label: s.dailyReminder,
                    note: s.reminderNote,
                    trailing: KToggle(value: reminder, onChanged: prefs.setReminder, semanticLabel: s.dailyReminder),
                    onTap: () => prefs.setReminder(!reminder),
                  ),
                _Row(
                  icon: Icons.play_arrow_outlined,
                  label: s.autoplayNext,
                  note: s.autoplayNote,
                  trailing: KToggle(value: autoplay, onChanged: prefs.setAutoplay, semanticLabel: s.autoplayNext),
                  onTap: () => prefs.setAutoplay(!autoplay),
                ),
                Builder(
                  builder: (context) {
                    final on = _isDark(context, themeMode);
                    void set(bool v) => prefs.setThemeMode(v ? ThemeMode.dark : ThemeMode.light);
                    final system = themeMode == ThemeMode.system;
                    return _Row(
                      icon: Icons.dark_mode_outlined,
                      label: s.darkMode,
                      note: system ? s.matchingDevice : s.darkModeNote,
                      // A visible way back to the device schedule (long-press stays as a bonus).
                      noteAction: system
                          ? null
                          : _InlineLink(label: s.useDeviceSetting, onTap: () => prefs.setThemeMode(ThemeMode.system)),
                      trailing: KToggle(value: on, onChanged: set, semanticLabel: s.darkMode),
                      onTap: () => set(!on),
                      onLongPress: _pickTheme,
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            _Card(
              children: [
                _Row(
                  icon: Icons.ios_share_rounded,
                  iconColor: dark ? const Color(0xFF4ADE80) : KAccent.shareGreen,
                  iconBg: dark ? const Color(0xFF12301F) : const Color(0xFFE3F5EA),
                  label: s.inviteFriends,
                  note: s.inviteNote,
                  onTap: _invite,
                ),
                _Row(icon: Icons.help_outline_rounded, label: s.helpFeedback, onTap: _help),
              ],
            ),
            const SizedBox(height: 14),
            _Card(
              children: [
                if (_privacyRequired)
                  _Row(
                    icon: Icons.shield_outlined,
                    label: s.privacySettings,
                    onTap: () => context.read<AdService>().showPrivacyOptions().then((_) => _checkPrivacy()),
                  ),
                _Row(
                  icon: Icons.description_outlined,
                  label: s.termsOfUse,
                  onTap: () => _launch(Uri.parse(AppConfig.termsUrl)),
                ),
                _Row(
                  icon: Icons.privacy_tip_outlined,
                  label: s.privacyPolicy,
                  onTap: () => _launch(Uri.parse(AppConfig.privacyUrl)),
                ),
                if (auth.isSignedIn) _Row(icon: Icons.logout_rounded, label: s.signOut, onTap: _signOut),
                if (auth.isSignedIn)
                  _Row(
                    icon: Icons.person_remove_outlined,
                    iconColor: c.danger,
                    label: s.deleteAccount,
                    trailing: _deleting
                        ? SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: c.inkMuted),
                          )
                        : null,
                    onTap: _deleting ? null : _deleteAccount,
                  ),
              ],
            ),
            const SizedBox(height: KSpace.s5),
            Text(
              s.version(AppConfig.appVersion),
              textAlign: TextAlign.center,
              style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ header

class _Header extends StatelessWidget {
  const _Header({required this.auth});

  final AuthService auth;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final signedIn = auth.isSignedIn;
    final email = auth.email;
    // Signed in but nothing to show (Apple "Hide My Email", name not shared):
    // a neutral label, never "Guest", which would look like sign-in failed.
    final name = (auth.displayName?.trim().isNotEmpty ?? false)
        ? auth.displayName!.trim()
        : !signedIn
        ? s.guest
        : (email != null ? email.split('@').first : s.yourAccount);
    // Google / Apple: the account e-mail ("Signed in with Apple" for Apple's
    // hidden relay address); phone accounts: the masked number.
    final provider = switch (auth.provider) {
      SocialProvider.google => 'Google',
      SocialProvider.apple => 'Apple',
      null => null,
    };
    final account = email ?? auth.maskedPhone ?? (provider == null ? '' : s.signedInWith(provider));
    final initial = signedIn && name.isNotEmpty ? name.characters.first.toUpperCase() : null;

    return Row(
      children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          // (Light page is c.surface, so the guest disc is c.bg to stay visible.)
          // Guests get a quiet neutral disc so "Sign in" is the one saffron accent.
          decoration: BoxDecoration(
            color: initial != null ? c.primary : (Theme.of(context).brightness == Brightness.dark ? c.border : c.bg),
            shape: BoxShape.circle,
          ),
          child: initial != null
              ? Text(
                  initial,
                  style: KText.title.copyWith(fontSize: 22, fontWeight: FontWeight.w700, color: c.onPrimary),
                )
              : Icon(Icons.person_rounded, size: 30, color: c.inkMuted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.title.copyWith(fontSize: 18, height: 26 / 18, fontWeight: FontWeight.w700, color: c.ink),
              ),
              Text(
                signedIn ? account : s.signInToSave,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
              ),
            ],
          ),
        ),
        if (!signedIn && LoginScreen.offersSignIn(auth)) ...[
          const SizedBox(width: 12),
          // Compact 40 visual, 48 hit height.
          SizedBox(
            height: 48,
            child: Center(
              child: KButton(
                label: s.signIn,
                expand: false,
                height: 40,
                minWidth: 0,
                onTap: () => AppNav.openLogin(context),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------ premium

class _PremiumCard extends StatelessWidget {
  const _PremiumCard({required this.isPremium});

  final bool isPremium;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const onCard = Colors.white;
    return Pressable(
      onTap: isPremium ? null : () => AppNav.openPremium(context),
      scale: 0.97,
      semanticLabel: isPremium ? s.premiumActive : s.goPremium,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF111113),
          borderRadius: BorderRadius.circular(16),
          border: dark ? Border.all(color: c.gold.withValues(alpha: 0.35)) : null,
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(12)),
              child: CrownIcon(size: 20, color: c.onGold),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isPremium ? s.premiumActive : s.goPremium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.bodyStrong.copyWith(color: onCard),
                  ),
                  Text(
                    isPremium ? s.youArePremium : s.goPremiumSub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.caption.copyWith(
                      fontSize: 12,
                      height: 17 / 12,
                      fontWeight: FontWeight.w400,
                      color: onCard.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            if (!isPremium) ...[
              const SizedBox(width: 12),
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(KRadius.full)),
                child: Text(
                  s.tryFree,
                  maxLines: 1,
                  style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: c.onGold),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ streak

class _StreakCard extends StatelessWidget {
  const _StreakCard();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (current, best, week, today) = context.select<UserPrefs, (int, int, String, int)>((p) {
      final st = p.streak;
      return (st.current, st.best, st.week.map((b) => b ? '1' : '0').join(), st.todayIndex);
    });
    final initials = s.weekdayInitials;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: dark ? c.surface : c.bg, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  current > 0 ? s.streakTitle(current) : s.streakStart,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.bodyStrong.copyWith(color: c.ink),
                ),
              ),
              if (best > 0) ...[
                const SizedBox(width: 8),
                Text(
                  s.bestStreak(best),
                  style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w400, color: c.inkMuted),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < 7; i++)
                _Day(
                  label: i < initials.length ? initials[i] : '',
                  state: week[i] == '1'
                      ? _DayState.watched
                      : i == today
                      ? _DayState.today
                      : i < today
                      ? _DayState.missed
                      : _DayState.future,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _DayState { watched, today, missed, future }

class _Day extends StatelessWidget {
  const _Day({required this.label, required this.state});

  final String label;
  final _DayState state;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final Widget dot = switch (state) {
      _DayState.watched => DecoratedBox(
        decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
      ),
      _DayState.today => CustomPaint(painter: _DashedCircle(color: c.primary)),
      _DayState.missed => DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.border, width: 2),
        ),
      ),
      _DayState.future => DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark ? c.border : c.surface,
          shape: BoxShape.circle,
        ),
      ),
    };
    return Semantics(
      label: label,
      selected: state == _DayState.watched,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 32, height: 32, child: dot),
          const SizedBox(height: 4),
          Text(
            label,
            style: KText.label.copyWith(fontWeight: FontWeight.w400, letterSpacing: 0, color: c.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _DashedCircle extends CustomPainter {
  const _DashedCircle({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.0;
    final r = size.shortestSide / 2 - stroke / 2;
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt;
    const dashes = 10;
    const sweep = 2 * math.pi / dashes;
    final rect = Rect.fromCircle(center: center, radius: r);
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, -math.pi / 2 + i * sweep, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedCircle old) => old.color != color;
}

// ------------------------------------------------------------------ settings rows

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: dark ? c.surface : c.bg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              // Inset to the label column: 14 padding + 32 icon + 12 gap.
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 58),
                  child: Divider(height: 1, thickness: 1, color: c.border),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    this.note,
    this.noteAction,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.iconColor,
    this.iconBg,
  });

  final IconData icon;
  final String label;
  final String? note;

  /// Optional inline link under the note.
  final Widget? noteAction;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? iconColor;
  final Color? iconBg;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // A row with an inline link is taller: pin the icon and trailing control
    // to the title line (like every other row) instead of the block centre.
    final top = noteAction != null;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.98,
      semanticLabel: label,
      child: ColoredBox(
        color: dark ? c.surface : c.bg,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, top ? 10 : 6, 14, top ? 0 : 6),
            child: Row(
              crossAxisAlignment: top ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: iconBg ?? (dark ? c.border : c.surface),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: iconColor ?? c.ink),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    // Centres the 20-high title line on the 32 icon.
                    padding: EdgeInsets.only(top: top ? 6 : 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.ink),
                        ),
                        if (note != null && note!.isNotEmpty)
                          Text(
                            note!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: KText.caption.copyWith(
                              fontSize: 12,
                              height: 17 / 12,
                              fontWeight: FontWeight.w400,
                              color: c.inkMuted,
                            ),
                          ),
                        ?noteAction,
                      ],
                    ),
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  Padding(
                    padding: EdgeInsets.only(top: top ? 2 : 0),
                    child: trailing,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small saffron text link with a 48dp hit height.
class _InlineLink extends StatelessWidget {
  const _InlineLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Pressable(
      onTap: onTap,
      scale: 0.96,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: KText.caption.copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: dark ? c.primary : KAccent.saffronText,
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ choice sheet

class _ChoiceSheet<T> extends StatelessWidget {
  const _ChoiceSheet({required this.title, required this.value, required this.options, required this.onSelected});

  final String title;
  final T value;

  /// (value, label, note)
  final List<(T, String, String)> options;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(KSpace.s5, KSpace.s2, KSpace.s5, KSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: KText.title.copyWith(color: c.ink)),
          const SizedBox(height: KSpace.s3),
          for (final (v, label, note) in options) ...[
            Pressable(
              onTap: () {
                onSelected(v);
                Navigator.of(context).pop();
              },
              scale: 0.97,
              semanticLabel: label,
              child: AnimatedContainer(
                duration: KMotion.base,
                curve: KMotion.easeOut,
                padding: const EdgeInsets.symmetric(horizontal: KSpace.s4, vertical: 14),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(KRadius.md),
                  border: Border.all(color: v == value ? c.primary : Colors.transparent, width: 2),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(label, style: KText.bodyStrong.copyWith(color: c.ink)),
                          if (note.isNotEmpty)
                            Text(
                              note,
                              style: KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                            ),
                        ],
                      ),
                    ),
                    AnimatedOpacity(
                      opacity: v == value ? 1 : 0,
                      duration: KMotion.base,
                      child: Icon(Icons.check_circle_rounded, size: 22, color: c.primary),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: KSpace.s2),
          ],
        ],
      ),
    );
  }
}
