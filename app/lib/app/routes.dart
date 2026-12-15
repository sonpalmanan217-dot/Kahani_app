/// Navigation: route names, route table and [AppNav] helpers.
///
/// Screens never call `Navigator.push` with another screen directly; they
/// call an [AppNav] helper so locks, onboarding and deep links stay in one place.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/motion.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../screens/insta/from_insta_screen.dart';
import '../screens/onboarding/interests_screen.dart';
import '../screens/onboarding/legal_notice.dart';
import '../screens/onboarding/login_screen.dart';
import '../screens/onboarding/splash_screen.dart';
import '../screens/player/player_screen.dart';
import '../screens/search/search_screen.dart';
import '../screens/series/series_screen.dart';
import '../screens/share/share_sheet.dart' as share;
import '../services/analytics.dart';
import '../state/access.dart';
import '../state/catalog.dart';
import '../state/user_prefs.dart';
import 'deep_links.dart';
import 'shell.dart';

/// Route names.
class Routes {
  Routes._();
  static const splash = '/';
  static const interests = '/onboarding/interests';
  static const login = '/login';
  static const shell = '/home';
  static const series = '/series';
  static const player = '/player';
  static const search = '/search';
  static const fromInsta = '/from-insta';
}

/// Arguments for [Routes.search].
class SearchArgs {
  const SearchArgs({this.query, this.genreId});
  final String? query;
  final String? genreId;
}

/// Arguments for [Routes.login].
class LoginArgs {
  const LoginArgs({this.onboarding = false});
  final bool onboarding;
}

/// Lets screens know when they are covered/uncovered (pause videos):
/// `routeObserver.subscribe(this, ModalRoute.of(context)!)` with [RouteAware].
final RouteObserver<ModalRoute<dynamic>> routeObserver = RouteObserver<ModalRoute<dynamic>>();

/// Route table used by MaterialApp.onGenerateRoute.
Route<dynamic>? onGenerateRoute(RouteSettings s) {
  final a = s.arguments;
  switch (s.name) {
    case Routes.splash:
      return KFadeRoute(settings: s, builder: (_) => const SplashScreen());
    case Routes.interests:
      return MaterialPageRoute(settings: s, builder: (_) => const InterestsScreen());
    case Routes.login:
      final onboarding = a is LoginArgs && a.onboarding;
      return MaterialPageRoute(
        settings: s,
        fullscreenDialog: !onboarding,
        builder: (_) => LoginScreen(onboarding: onboarding),
      );
    case Routes.shell:
      return KFadeRoute(settings: s, builder: (_) => const AppShell());
    case Routes.series:
      return MaterialPageRoute(
        settings: s,
        builder: (_) => SeriesScreen(seriesId: a as String),
      );
    case Routes.player:
      return KFadeRoute(
        settings: s,
        builder: (_) => PlayerScreen(episodeId: a as String),
      );
    case Routes.search:
      final args = a is SearchArgs ? a : const SearchArgs();
      return MaterialPageRoute(
        settings: s,
        builder: (_) => SearchScreen(initialQuery: args.query, genreId: args.genreId),
      );
    case Routes.fromInsta:
      return KFadeRoute(
        settings: s,
        builder: (_) => FromInstaScreen(episodeId: a as String),
      );
  }
  return null;
}

/// Fallback for route names nobody generates (e.g. a path the engine pushed
/// from a deep link): Home once onboarding is done, otherwise the splash.
Route<dynamic> onUnknownRoute(RouteSettings s) => KFadeRoute(
  settings: RouteSettings(name: Routes.shell, arguments: s.arguments),
  builder: (context) => context.read<UserPrefs>().onboardingDone ? const AppShell() : const SplashScreen(),
);

/// Navigation helpers. All take a [BuildContext] under the app Navigator.
class AppNav {
  AppNav._();

  static final navigatorKey = GlobalKey<NavigatorState>();

  static NavigatorState _nav(BuildContext context) => Navigator.of(context, rootNavigator: true);

  // ------------------------------------------------------------ onboarding

  /// Called by SplashScreen when its 2 s animation is done.
  ///
  /// * A pending deep link on first open SKIPS setup: onboarding is marked
  ///   done (English, no interests) and FromInsta opens on top of Home.
  /// * Otherwise: first open → Interests; returning viewer → Home.
  static Future<void> afterSplash(BuildContext context) async {
    final prefs = context.read<UserPrefs>();
    final catalog = context.read<Catalog>();
    final links = context.read<DeepLinkController>();
    final nav = _nav(context);
    // A new install may bring its link via the Play Install Referrer.
    await Future.wait([catalog.whenReady(), links.startupChecks]);
    if (!context.mounted) return;
    // Hold subsequent links until the viewer decides. Dismissing returns to
    // setup without completing it or starting a linked video.
    if ((links.pending != null || prefs.onboardingDone) && !await confirmLegal(context)) {
      if (!nav.mounted) return;
      links.take();
      links.splashDone = true;
      unawaited(nav.pushReplacementNamed(Routes.interests));
      return;
    }
    if (!nav.mounted) return;
    links.splashDone = true;
    final target = links.pending;
    // The cached catalog may predate the linked episode/series (Part 2 is
    // usually published after the last session): resolve against fresh data.
    final episodeId = target == null ? null : _episodeForLink(catalog, target);
    final seriesId = target?.seriesId == null ? null : await _resolveSeries(catalog, target!.seriesId!);
    if (target != null && identical(links.pending, target)) links.take();
    if (episodeId != null || seriesId != null) {
      // A link on first open skips setup.
      if (!prefs.onboardingDone) await prefs.completeOnboarding();
      unawaited(nav.pushNamedAndRemoveUntil(Routes.shell, (_) => false));
      if (episodeId != null) {
        Analytics.I.fromInstaOpen('link');
        unawaited(nav.pushNamed(Routes.fromInsta, arguments: episodeId));
      } else {
        unawaited(nav.pushNamed(Routes.series, arguments: seriesId));
      }
      return;
    }
    if (!prefs.onboardingDone) {
      unawaited(nav.pushReplacementNamed(Routes.interests));
      return;
    }
    unawaited(nav.pushReplacementNamed(Routes.shell));
  }

  /// Interests → Login (step 1 → 2).
  static void afterInterests(BuildContext context) =>
      _nav(context).pushNamed(Routes.login, arguments: const LoginArgs(onboarding: true));

  /// Login done or "Later" during onboarding: marks onboarding done and
  /// lands on Home (clears the onboarding stack).
  static Future<void> finishOnboarding(BuildContext context) async {
    final nav = _nav(context);
    await context.read<UserPrefs>().completeOnboarding();
    unawaited(nav.pushNamedAndRemoveUntil(Routes.shell, (_) => false));
  }

  /// Login from Profile (not onboarding). Completes with true if signed in.
  static Future<bool> openLogin(BuildContext context) async {
    final r = await _nav(context).pushNamed<bool>(Routes.login);
    return r ?? false;
  }

  // ------------------------------------------------------------ browsing

  static void switchTab(BuildContext context, AppTab tab) {
    context.read<ShellController>().tab = tab;
    _nav(context).popUntil((r) => r.settings.name == Routes.shell || r.isFirst);
  }

  static Future<void> openSeries(BuildContext context, String seriesId) =>
      _nav(context).pushNamed(Routes.series, arguments: seriesId);

  /// Search; [query] pre-fills (e.g. a trending term or an app code),
  /// [genreId] opens with a genre filter (Home genre chips, Browse genres).
  static Future<void> openSearch(BuildContext context, {String? query, String? genreId}) => _nav(context).pushNamed(
    Routes.search,
    arguments: SearchArgs(query: query, genreId: genreId),
  );

  /// Opens a released, playable episode from the current catalog.
  /// [replace] swaps the current route (e.g. FromInsta → Player).
  static Future<void> openPlayer(BuildContext context, String episodeId, {bool replace = false}) async {
    final nav = _nav(context);
    final catalog = context.read<Catalog>();
    final access = context.read<AccessController>();
    final ep = catalog.episodeById(episodeId);
    if (ep == null || !access.canPlay(ep)) {
      toast(context, S.of(context).episodeNotFound);
      return;
    }
    if (replace) {
      await nav.pushReplacementNamed(Routes.player, arguments: episodeId);
    } else {
      await nav.pushNamed(Routes.player, arguments: episodeId);
    }
  }

  /// The part "Continue story" plays after [episodeId] (a Stories reel =
  /// a story's Part 1): the next visible part when it can play, else null
  /// (only Part 1 is out, or the next part is not playable here).
  static Episode? storyContinuation(Catalog catalog, AccessController access, String episodeId) {
    final ep = catalog.episodeById(episodeId);
    final next = ep == null ? null : catalog.nextAfter(ep);
    return next != null && access.canPlay(next) ? next : null;
  }

  /// Stories "Continue story": the next part (Part 2) in the player; when
  /// there is none yet, the series page (parts list, "more coming").
  static Future<void> continueStory(BuildContext context, String episodeId) async {
    final catalog = context.read<Catalog>();
    final next = storyContinuation(catalog, context.read<AccessController>(), episodeId);
    // Continuing means Part 1 is done: no half-watched Part 1 next to Part 2
    // in Continue Watching.
    if (next != null) {
      unawaited(context.read<UserPrefs>().markCompleted(episodeId));
      return openPlayer(context, next.id);
    }
    final seriesId = catalog.episodeById(episodeId)?.seriesId;
    if (seriesId != null) await openSeries(context, seriesId);
  }

  /// Opens the screen for an Instagram/share link (screen 16).
  static Future<void> openFromInsta(BuildContext context, String episodeId) =>
      _nav(context).pushNamed(Routes.fromInsta, arguments: episodeId);

  /// Jumps to the episode for an app code ("K482"). Returns false if unknown.
  static bool openByCode(BuildContext context, String code) {
    final ep = context.read<Catalog>().byCode(code);
    if (ep == null) return false;
    Analytics.I.searchCodeUsed();
    unawaited(openPlayer(context, ep.id));
    return true;
  }

  /// "Came from Instagram?" code entry: opens FromInsta for the episode with
  /// [code] (refreshing the catalog once if it is not known yet). During
  /// setup it finishes setup first, like a link does. False if unknown.
  static Future<bool> openReelCode(BuildContext context, String code) async {
    final catalog = context.read<Catalog>();
    final prefs = context.read<UserPrefs>();
    final nav = _nav(context);
    var ep = catalog.byCode(code);
    if (ep == null) {
      await catalog.refresh().timeout(const Duration(seconds: 6), onTimeout: () {});
      ep = catalog.byCode(code);
    }
    if (ep == null || !context.mounted || !await confirmLegal(context) || !nav.mounted) return false;
    Analytics.I
      ..searchCodeUsed()
      ..fromInstaOpen('code');
    if (!prefs.onboardingDone) {
      await prefs.completeOnboarding();
      unawaited(nav.pushNamedAndRemoveUntil(Routes.shell, (_) => false));
    }
    unawaited(nav.pushNamed(Routes.fromInsta, arguments: ep.id));
    return true;
  }

  /// Opens a deep link that arrived while the app is running.
  /// Completes with false when nothing matched (unknown series even after a
  /// refresh). Episode links always open FromInsta, which waits for the
  /// catalog refresh before it shows "not found".
  static Future<bool> openLink(BuildContext context, LinkTarget target) async {
    final catalog = context.read<Catalog>();
    final nav = _nav(context);
    final prefs = context.read<UserPrefs>();
    if (!await confirmLegal(context) || !nav.mounted) return false;
    if (!prefs.onboardingDone) {
      await prefs.completeOnboarding();
      if (!nav.mounted) return false;
      unawaited(nav.pushNamedAndRemoveUntil(Routes.shell, (_) => false));
    }
    if (target.seriesId != null) {
      final id = await _resolveSeries(catalog, target.seriesId!);
      if (id == null) return false;
      unawaited(nav.pushNamed(Routes.series, arguments: id));
      return true;
    }
    final id = _episodeForLink(catalog, target);
    if (id == null) return false;
    Analytics.I.fromInstaOpen('link');
    unawaited(nav.pushNamed(Routes.fromInsta, arguments: id));
    return true;
  }

  /// Episode id for an episode/code link. When the (possibly cached) catalog
  /// does not know it yet, starts a refresh and returns the raw id/code:
  /// FromInsta resolves it reactively (`episodeById ?? byCode`).
  static String? _episodeForLink(Catalog catalog, LinkTarget t) {
    final raw = t.code ?? t.episodeId;
    if (raw == null) return null;
    final resolved = _resolveEpisode(catalog, t);
    if (resolved != null) return resolved;
    unawaited(catalog.refresh()); // no-op when a refresh is already running
    return raw;
  }

  /// Series id if known, refreshing the catalog once (bounded) if not.
  static Future<String?> _resolveSeries(Catalog catalog, String id) async {
    if (catalog.seriesById(id) != null) return id;
    await catalog.refresh().timeout(const Duration(seconds: 6), onTimeout: () {});
    return catalog.seriesById(id) != null ? id : null;
  }

  static String? _resolveEpisode(Catalog catalog, LinkTarget t) {
    if (t.code != null) return catalog.byCode(t.code!)?.id;
    if (t.episodeId != null) {
      return catalog.episodeById(t.episodeId)?.id ?? catalog.byCode(t.episodeId!)?.id;
    }
    return null;
  }

  // ------------------------------------------------------------ share

  /// Share sheet (screen 17) for an episode.
  static Future<void> showShareSheet(BuildContext context, String episodeId) =>
      share.showShareSheet(context, episodeId: episodeId);

  // ------------------------------------------------------------ feedback

  /// Short floating message.
  static void toast(BuildContext context, String message) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
  }

  /// Convenience: the episode's series (null-safe) for headers.
  static Series? seriesOf(BuildContext context, Episode e) => context.read<Catalog>().seriesOf(e);
}
