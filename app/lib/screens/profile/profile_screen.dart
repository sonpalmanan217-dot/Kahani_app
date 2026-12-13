import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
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
          text: s.inviteMessage(AppConfig.inviteUrl),
          subject: s.appName,
          sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) AppNav.toast(context, s.shareFailed);
    }
  }

  /// Last lines of every support e-mail: the full support ID, so a guest
  /// (no e-mail on file) can be found too.
  String _mailFooter() {
    final s = S.of(context);
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'iOS',
      TargetPlatform.android => 'Android',
      _ => defaultTargetPlatform.name,
    };
    return s.supportMailBody(
      userId: context.read<AuthService>().userId,
      version: AppConfig.appVersion,
      platform: platform,
    );
  }

  void _mail(String subject, {String body = ''}) {
    final mail = AppConfig.supportMailto(subject: subject, body: '$body${_mailFooter()}');
    if (mail != null) _launch(mail);
  }

  void _help() => _mail(S.of(context).feedbackSubject);

  /// Inappropriate ads (interstitial, rewarded, native, banner): one place.
  void _reportAd() {
    final s = S.of(context);
    _mail(s.reportAdSubject, body: s.reportAdBody);
  }

  /// IT Rules grievance route (same address, "Grievance" subject).
  void _complaint() => _mail(S.of(context).grievanceSubject);

  Future<void> _copySupportId(String id) async {
    final s = S.of(context);
    await Clipboard.setData(ClipboardData(text: id));
    if (mounted) AppNav.toast(context, s.supportIdCopied);
  }

  /// The store page where a subscription is managed or cancelled.
  Future<void> _manageSubscription() async {
    final uri = await context.read<PremiumService>().manageSubscriptionUri();
    if (uri != null && mounted) await _launch(uri);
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
  /// continues as a fresh guest. Guests get the same path as "Delete my
  /// data" (their guest ID holds unlocks, a usage record and maybe Premium).
  Future<void> _deleteAccount() async {
    if (_deleting) return;
    final s = S.of(context);
    final auth = context.read<AuthService>();
    final guest = !auth.isSignedIn;
    // No Premium on this platform (Android v1): no subscription to mention.
    final premium = context.read<PremiumService>();
    final mentionPremium = premium.available || premium.isPremium;
    final body = guest
        ? s.deleteMyDataBody(premium: mentionPremium)
        : (mentionPremium ? s.deleteAccountBody : s.deleteAccountBodyBasic);
    // Deleting never cancels a store subscription: offer the store page.
    final manage = premium.isPremium && !premium.isDemo;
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
              Text(guest ? s.deleteMyDataTitle : s.deleteAccountTitle, style: KText.title.copyWith(color: c.ink)),
              const SizedBox(height: KSpace.s1),
              Text(body, style: KText.body.copyWith(color: c.inkMuted)),
              const SizedBox(height: KSpace.s5),
              if (manage) ...[
                KButton(
                  key: const ValueKey('delete-manage-subscription'),
                  label: s.manageSubscription,
                  variant: KButtonVariant.secondary,
                  onTap: _manageSubscription,
                ),
                const SizedBox(height: KSpace.s2),
              ],
              KButton(
                key: const ValueKey('confirm-delete-account'),
                label: guest ? s.deleteMyData : s.deleteAccount,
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
        AppNav.toast(context, guest ? s.guestDataDeleted : s.accountDeleted);
      case DeleteAccountResult.failed:
        AppNav.toast(context, guest ? s.deleteMyDataFailed : s.deleteAccountFailed);
      case DeleteAccountResult.cancelled:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final dark = !c.isLight;

    final reselect = context.select<ShellController, (AppTab, int)>((sh) => (sh.tab, sh.reselectCount));
    if (reselect.$1 == AppTab.profile && reselect.$2 != _lastReselect && _scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        context.reduceMotion ? _scroll.jumpTo(0) : _scroll.animateTo(0, duration: KMotion.slow, curve: KMotion.easeOut);
      });
    }
    _lastReselect = reselect.$2;

    // Narrow rebuilds: UserPrefs ticks during playback.
    final (reminder, autoplay, themeMode, shareUsage) = context.select<UserPrefs, (bool, bool, ThemeMode, bool)>(
      (p) => (p.reminder, p.autoplay, p.themeMode, p.shareUsageData),
    );
    // Legal links only when configured (never a dead page).
    final termsUri = AppConfig.termsUri;
    final privacyUri = AppConfig.privacyUri;
    final hasSupport = AppConfig.supportAddress != null;
    final auth = context.watch<AuthService>();
    final premium = context.watch<PremiumService>();
    final prefs = context.read<UserPrefs>();

    return ColoredBox(
      color: c.bg,
      // Tablets / foldables: a centred phone-width column.
      child: KContentWidth(
        child: ListView(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(KSpace.gutter, math.max(52, top + 8), KSpace.gutter, KSpace.s6),
          children: [
            _Header(auth: auth),
            const SizedBox(height: 20),
            const _StreakCard(),
            if (premium.isPremium || premium.available) ...[
              const SizedBox(height: 16),
              // "Try free" only when the store really offers this viewer a
              // trial (App Review 3.1.2: never promise a trial they won't get).
              _PremiumCard(
                isPremium: premium.isPremium,
                onManage: premium.isPremium && !premium.isDemo ? _manageSubscription : null,
                trial: premium.plans.any((p) => p.trialDays > 0 && (premium.isDemo || p.package != null)),
              ),
            ],
            const SizedBox(height: 16),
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
            const SizedBox(height: 16),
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
                if (hasSupport) _Row(icon: Icons.help_outline_rounded, label: s.helpFeedback, onTap: _help),
                if (hasSupport && AppConfig.adsEnabled)
                  _Row(icon: Icons.flag_outlined, label: s.reportAd, note: s.reportAdNote, onTap: _reportAd),
                if (hasSupport)
                  _Row(
                    icon: Icons.gavel_rounded,
                    label: s.complaints,
                    note: s.complaintsNote,
                    onTap: _complaint,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _Card(
              children: [
                if (_privacyRequired)
                  _Row(
                    icon: Icons.shield_outlined,
                    label: s.privacySettings,
                    onTap: () => context.read<AdService>().showPrivacyOptions().then((_) => _checkPrivacy()),
                  ),
                // Our analytics + Crashlytics (ad consent stays with Google's
                // form above). Off: nothing is queued, sent or collected.
                _Row(
                  icon: Icons.insights_outlined,
                  label: s.shareUsageData,
                  note: s.shareUsageNote,
                  trailing: KToggle(
                    value: shareUsage,
                    onChanged: prefs.setShareUsageData,
                    semanticLabel: s.shareUsageData,
                  ),
                  onTap: () => prefs.setShareUsageData(!shareUsage),
                ),
                if (termsUri != null)
                  _Row(icon: Icons.description_outlined, label: s.termsOfUse, onTap: () => _launch(termsUri)),
                if (privacyUri != null)
                  _Row(icon: Icons.privacy_tip_outlined, label: s.privacyPolicy, onTap: () => _launch(privacyUri)),
                if (auth.isSignedIn) _Row(icon: Icons.logout_rounded, label: s.signOut, onTap: _signOut),
                // Guests too: their guest ID holds server data (unlocks,
                // usage record, maybe Premium bought as a guest).
                if (auth.isSignedIn || auth.isServerGuest)
                  _Row(
                    key: const ValueKey('delete-account-row'),
                    icon: Icons.person_remove_outlined,
                    iconColor: c.danger,
                    label: auth.isSignedIn ? s.deleteAccount : s.deleteMyData,
                    note: auth.isSignedIn ? null : s.deleteMyDataNote,
                    trailing: _deleting
                        ? const SizedBox(
                            width: 40,
                            child: ClipRRect(
                              borderRadius: BorderRadius.all(Radius.circular(2)),
                              child: EmberSweep(height: 3),
                            ),
                          )
                        : null,
                    onTap: _deleting ? null : _deleteAccount,
                  ),
              ],
            ),
            const SizedBox(height: KSpace.s6),
            Text(
              s.version(AppConfig.appVersion),
              textAlign: TextAlign.center,
              style: KText.captionSoft.copyWith(fontSize: 13, height: 18 / 13, color: c.inkMuted),
            ),
            // A short ID to quote in e-mails (guests have no e-mail on file);
            // tap copies the full one. Support e-mails carry it too.
            if (auth.userId case final id? when id.isNotEmpty)
              Center(
                child: Pressable(
                  key: const ValueKey('support-id'),
                  onTap: () => _copySupportId(id),
                  semanticLabel: s.supportId(shortSupportId(id)),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              s.supportId(shortSupportId(id)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: KText.captionSoft.copyWith(fontSize: 13, height: 18 / 13, color: c.inkMuted),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.copy_rounded, size: 14, color: c.inkMuted),
                        ],
                      ),
                    ),
                  ),
                ),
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
    final sub = signedIn ? account : s.signInToSave;

    return Row(
      children: [
        Container(
          width: 56,
          height: 56,
          alignment: Alignment.center,
          // Guests get a quiet neutral disc so "Sign in" is the one saffron accent.
          decoration: BoxDecoration(
            color: initial != null ? c.primary : c.surface,
            shape: BoxShape.circle,
            border: initial != null ? null : Border.all(color: c.border),
          ),
          child: initial != null
              ? Text(initial, style: KText.forText(KText.title.copyWith(color: c.onPrimary), initial))
              : Icon(Icons.person_rounded, size: 30, color: c.inkMuted),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: KText.forText(KText.title.copyWith(fontWeight: FontWeight.w700, color: c.ink), name),
              ),
              if (sub.isNotEmpty)
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted), sub),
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

/// Stage-black card with a gold border in both themes: crown tile, "Go
/// Premium" and a gold "Try free" pill with a few sheens.
/// First 8 characters of a user id (a uuid), upper case: enough to find a
/// guest's record from an e-mail, short enough to read out.
String shortSupportId(String id) {
  final t = id.replaceAll('-', '');
  return (t.length <= 8 ? t : t.substring(0, 8)).toUpperCase();
}

class _PremiumCard extends StatelessWidget {
  const _PremiumCard({required this.isPremium, this.trial = false, this.onManage});

  final bool isPremium;

  /// Premium active: opens the store page to manage or cancel it.
  final VoidCallback? onManage;

  /// The store offers this viewer a free trial (shows the "Try free" pill).
  final bool trial;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    const onCard = Colors.white;
    final title = isPremium ? s.premiumActive : s.goPremium;
    final sub = isPremium ? s.youArePremium : s.goPremiumSub;
    return Pressable(
      onTap: isPremium ? onManage : () => AppNav.openPremium(context),
      scale: KMotion.cardPressScale,
      semanticLabel: isPremium ? (onManage != null ? '${s.premiumActive}. ${s.manageSubscription}' : s.premiumActive) : s.goPremium,
      child: Container(
        constraints: const BoxConstraints(minHeight: 80),
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        decoration: BoxDecoration(
          color: KAccent.stageBlack,
          borderRadius: BorderRadius.circular(KRadius.lg),
          border: Border.all(color: c.gold, width: 1.5),
          boxShadow: c.isLight ? KShadows.gold : null,
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.gold, borderRadius: BorderRadius.circular(14)),
              child: CrownIcon(size: 26, color: c.onGold),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.bodyStrong.copyWith(color: onCard), title),
                  ),
                  Text(
                    sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(
                      KText.caption.copyWith(fontWeight: FontWeight.w400, color: onCard.withValues(alpha: 0.72)),
                      sub,
                    ),
                  ),
                ],
              ),
            ),
            if (!isPremium && trial) ...[
              const SizedBox(width: 12),
              Sheen(
                borderRadius: const BorderRadius.all(Radius.circular(KRadius.full)),
                maxRuns: 3,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 34),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: KAccent.goldOnBlack,
                    borderRadius: BorderRadius.circular(KRadius.full),
                  ),
                  child: Text(
                    s.tryFree,
                    maxLines: 1,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                    style: KText.forText(
                      KText.caption.copyWith(fontWeight: FontWeight.w700, color: c.onGold),
                      s.tryFree,
                    ),
                  ),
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

/// The streak hero: a flame beside the big Rozha count, the streak line,
/// the best streak and the next flame goal, then the week as seven lamps.
class _StreakCard extends StatefulWidget {
  const _StreakCard();

  @override
  State<_StreakCard> createState() => _StreakCardState();
}

class _StreakCardState extends State<_StreakCard> {
  int _taps = 0;

  static const _goals = [3, 7, 14, 30];

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final (current, best, week, today) = context.select<UserPrefs, (int, int, String, int)>((p) {
      final st = p.streak;
      return (st.current, st.best, st.week.map((b) => b ? '1' : '0').join(), st.todayIndex);
    });
    final initials = s.weekdayInitials;
    final lit = current > 0;
    final goal = _goals.where((g) => g > current).firstOrNull;
    final title = lit ? s.streakTitle(current) : s.streakStart;
    final litToday = today >= 0 && today < week.length && week[today] == '1';
    final aside = lit && goal != null ? s.daysToFlame(goal - current, goal) : (litToday ? s.streakLitToday : null);

    final flame = Pressable(
      onTap: () => setState(() => _taps++),
      semanticLabel: title,
      child: SizedBox(
        width: 56,
        height: 64,
        child: Center(
          child: StreakFlame(size: 48, lit: lit, flickerTrigger: _taps),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardColor(c),
        borderRadius: BorderRadius.circular(KRadius.xl),
        border: c.isLight ? null : Border.all(color: c.border),
        boxShadow: c.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              flame,
              Semantics(
                label: s.streakTitle(current),
                excludeSemantics: true,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 36),
                  child: OdometerText('$current', style: KText.numeral.copyWith(color: lit ? c.ink : c.inkMuted)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: KText.forText(KText.heading.copyWith(color: c.ink), title),
                    ),
                    if (best > 0)
                      Text(
                        s.bestStreak(best),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(KText.caption.copyWith(color: c.inkMuted), s.bestStreak(best)),
                      ),
                    if (aside != null)
                      Text(
                        aside,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: KText.forText(
                          KText.captionSoft.copyWith(fontSize: 13, height: 18 / 13, color: c.inkMuted),
                          aside,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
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
                      : _DayState.other,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _DayState { watched, today, other }

/// A lit lamp marks a watch day. Today has a stronger outline.
class _Day extends StatelessWidget {
  const _Day({required this.label, required this.state});

  final String label;
  final _DayState state;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final lamp = CustomPaint(
      size: const Size.square(32),
      painter: _Lamp(
        outline: state == _DayState.today ? c.primary : c.inkMuted.withValues(alpha: 0.56),
        lit: state == _DayState.watched,
      ),
    );
    return Semantics(
      label: label,
      selected: state == _DayState.watched,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 32, height: 32, child: lamp),
          const SizedBox(height: 4),
          Text(
            label,
            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
            style: KText.forText(
              KText.caption.copyWith(
                fontWeight: state == _DayState.today ? FontWeight.w700 : FontWeight.w500,
                color: state == _DayState.today ? c.ink : c.inkMuted,
              ),
              label,
              minHeight: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

/// Seven clay lamps. Watching lights a wick, while an unplayed day
/// keeps the same silhouette. The flame also conveys state without colour.
class _Lamp extends CustomPainter {
  const _Lamp({required this.outline, required this.lit});
  final Color outline;
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final bowl = Path()
      ..moveTo(3, 18)
      ..quadraticBezierTo(16, 22, 29, 18)
      ..cubicTo(26, 32, 6, 32, 3, 18)
      ..close();
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..color = outline;
    if (lit) {
      final glow = Rect.fromCircle(center: const Offset(16, 12), radius: 19);
      canvas.drawCircle(glow.center, 19, Paint()..shader = KEmber.glow(KAccent.emberOnVideo).createShader(glow));
      final flame = Path()
        ..moveTo(17, 1)
        ..cubicTo(18, 7, 25, 11, 16, 17)
        ..cubicTo(7, 13, 14, 7, 17, 1);
      canvas.drawPath(flame, Paint()..shader = KGradients.play.createShader(flame.getBounds()));
      canvas.drawOval(const Rect.fromLTWH(14, 10, 4, 6), Paint()..color = const Color(0xFFFFF5C9));
      paint
        ..style = PaintingStyle.fill
        ..color = KAccent.saffronText;
    } else {
      canvas.drawLine(const Offset(15, 17), const Offset(16, 14), paint);
    }
    canvas.drawPath(bowl, paint);
    if (lit) {
      paint
        ..color = KAccent.emberOnVideo
        ..style = PaintingStyle.stroke;
    }
    canvas.drawLine(const Offset(11, 31), const Offset(21, 31), paint);
  }

  @override
  bool shouldRepaint(_Lamp old) => lit != old.lit || outline != old.outline;
}

// ------------------------------------------------------------------ settings rows

/// Still cards: white on paper (with the soft paper shadow), surface on dark.
Color _cardColor(KahaniColors c) => c.isLight ? c.surfaceRaised : c.surface;

/// A grouped settings card: radius 20; white with a soft shadow on paper,
/// surface with a hairline on dark.
class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final radius = BorderRadius.circular(KRadius.lg);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: c.cardShadow,
        border: c.isLight ? null : Border.all(color: c.border),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: _cardColor(c),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                // Inset to the label column: 16 padding + 40 tile + 14 gap.
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 70),
                    child: Divider(height: 1, thickness: 1, color: c.border),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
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
    // A row with an inline link is taller: pin the icon and trailing control
    // to the title line (like every other row) instead of the block centre.
    final top = noteAction != null;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.98,
      semanticLabel: label,
      child: ColoredBox(
        color: _cardColor(c),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, top ? 12 : 10, 16, top ? 0 : 10),
            child: Row(
              crossAxisAlignment: top ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: iconBg ?? (c.isLight ? c.surface : c.surfaceRaised),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: iconColor ?? c.ink),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    // Centres the 22-high title line on the 40 tile.
                    padding: EdgeInsets.only(top: top ? 9 : 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: KText.forText(KText.body.copyWith(fontWeight: FontWeight.w500, color: c.ink), label),
                        ),
                        if (note != null && note!.isNotEmpty)
                          Text(
                            note!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: KText.forText(
                              KText.caption.copyWith(fontWeight: FontWeight.w400, color: c.inkMuted),
                              note!,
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
                    padding: EdgeInsets.only(top: top ? 8 : 0),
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
            style: KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.primary),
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
