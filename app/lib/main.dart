import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'app/deep_links.dart';
import 'app/qa_screens.dart';
import 'app/routes.dart';
import 'app/shell.dart';
import 'config.dart';
import 'data/content_repository.dart';
import 'design/perf.dart';
import 'design/theme.dart';
import 'design/widgets/k_image.dart';
import 'l10n/strings.dart';
import 'models/models.dart';
import 'screens/home/story_reel.dart' show storyFrames;
import 'screens/shorts/shorts_screen.dart' show storyReels;
import 'services/analytics.dart';
import 'services/auth_service.dart';
import 'services/crash_reporting.dart';
import 'services/download_service.dart';
import 'services/install_handoff.dart';
import 'services/net_warmup.dart';
import 'services/platform_extras.dart';
import 'services/release_log.dart';
import 'services/screen_security.dart';
import 'services/share_service.dart';
import 'services/user_sync.dart';
import 'services/video_pool.dart';
import 'services/video_token_service.dart';
import 'state/access.dart';
import 'state/catalog.dart';
import 'state/user_prefs.dart';

Future<void> main() async {
  // Release builds: keep tokens, URLs and ids out of the system log.
  installReleaseLogging();
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
  final prefs = await UserPrefs.open();
  unawaited(KPerf.init());
  runApp(
    KahaniApp(
      prefs: prefs,
      repository: createRepository(prefs: prefs.raw),
    ),
  );
  // Crashlytics only when the Firebase files are in the build; never blocks
  // start-up. Nothing is collected before the viewer continues past the
  // first-run Terms notice, and the "Share usage data" choice applies
  // before anything is collected.
  unawaited(CrashReporting.init(collect: prefs.shareUsageData && prefs.legalAccepted));
  // Missing legal pages are hidden in the app; say so loudly in the logs.
  final missing = AppConfig.missingLegalConfig;
  if (kReleaseMode && missing.isNotEmpty) {
    debugPrint('Kahani: ${missing.join(', ')} not set (--dart-define); those links are hidden.');
  }
}

/// Root widget: creates every service, provides them, and runs the Navigator.
///
/// [platformServices] = false skips platform plugins in widget tests.
/// [installHandoff] replaces the first-launch referrer check (tests).
class KahaniApp extends StatefulWidget {
  const KahaniApp({
    super.key,
    required this.prefs,
    required this.repository,
    this.platformServices = true,
    this.installHandoff,
  });

  final UserPrefs prefs;
  final ContentRepository repository;
  final bool platformServices;
  final InstallHandoff? installHandoff;

  @override
  State<KahaniApp> createState() => _KahaniAppState();
}

class _KahaniAppState extends State<KahaniApp> with WidgetsBindingObserver {
  late final UserPrefs prefs = widget.prefs;
  late final AuthService auth = AuthService(prefs.raw, persistSession: widget.platformServices);
  late final Catalog catalog = Catalog(
    repository: widget.repository,
    cache: CatalogCache(prefs: prefs.raw),
    // Only the backend can make content free. Never offer inaccessible
    // episodes, even when opening a cached catalog or a shared code.
    freeOnly: true,
  );
  late final AccessController access = AccessController(
    prefs.raw,
    isPremium: () => false,
    premiumAvailable: () => false,
    freeOnly: true,
    exclusiveOf: (e) => catalog.seriesOf(e)?.exclusive ?? false,
  );
  late final VideoTokenService tokens = VideoTokenService(
    accessToken: ({bool forceRefresh = false}) => auth.validAccessToken(forceRefresh: forceRefresh),
    // Tokens survive a restart (app-private `secure/`, next to the session),
    // so the first tap after launch rarely waits for `video-token`.
    storageDir: widget.platformServices && !kIsWeb ? getApplicationSupportDirectory : null,
    viewerId: () => auth.userId,
  );
  late final DownloadService downloads = DownloadService(
    prefs.raw,
    isPremium: () => false,
    tokens: tokens,
    freeOnly: true,
    exclusiveOf: (e) => catalog.seriesOf(e)?.exclusive ?? false,
  );
  late final ShareService share = ShareService();
  late final VideoPool videos = VideoPool(downloads: downloads, tokens: tokens);
  late final ScreenSecurity security = ScreenSecurity(enabled: widget.platformServices && !AppConfig.storeCapture);
  late final UserSyncService sync = UserSyncService(
    prefs: prefs,
    auth: auth,
    enabled: widget.platformServices && AppConfig.hasBackend,
    onViewerCleared: _clearViewerServices,
    kindOf: (id) => catalog.episodeById(id) != null
        ? 'episode'
        : catalog.shortById(id) != null
        ? 'short'
        : null,
  );
  String? _lastUserId;
  bool _demoSignedIn = false;
  late final ShellController shell = ShellController();
  late final DeepLinkController links = DeepLinkController(enabled: widget.platformServices);
  late final InstallHandoff handoff =
      widget.installHandoff ?? InstallHandoff(prefs.raw, enabled: widget.platformServices && AppConfig.installHandoff);
  late final Analytics analytics = Analytics(
    prefs.raw,
    viewerId: () => auth.userId,
    accessToken: ({bool forceRefresh = false}) => auth.validAccessToken(forceRefresh: forceRefresh),
    enabled: widget.platformServices ? null : false,
    // Profile › "Share usage data", read before the first event.
    allowed: prefs.shareUsageData,
    // Nothing is saved or sent before the first-run notice is accepted.
    held: !prefs.legalAccepted,
  );
  bool _lastShareUsage = false;
  bool _lastLegal = false;
  bool _startedViewerServices = false;
  late final Future<void> _sessionLoaded;

  /// The session and the tokens saved by the last run are loaded.
  Future<void> _tokensRestored = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    catalog.addListener(_onCatalog);
    unawaited(catalog.load());
    links.addListener(_onLink);
    final newViewer = !prefs.onboardingDone;
    Analytics.install(analytics);
    analytics.start();
    // First open after installing from a share link: the splash waits for
    // the Play Install Referrer, then opens that part.
    links.waitFor(
      handoff.run(newViewer: newViewer).then((uri) {
        analytics.installChecked(link: uri, openedByLink: uri == null && links.pending != null);
        if (uri != null && links.pending == null) links.handle(uri);
      }),
    );
    auth.addListener(_onAuth);
    _lastShareUsage = prefs.shareUsageData;
    _lastLegal = prefs.legalAccepted;
    prefs.addListener(_onPrefs);
    if (widget.platformServices) {
      // Read locally first. Account sync starts after explicit acceptance.
      _sessionLoaded = auth.load();
      _tokensRestored = _sessionLoaded.then((_) => tokens.restore());
      links.waitFor(_sessionLoaded);
      links.start();
      security.start();
      // Low-RAM Android: 2 live videos instead of 3.
      unawaited(
        PlatformExtras.isLowRamDevice().then((low) {
          if (low) videos.maxAlive = 2;
        }),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && prefs.legalAccepted) unawaited(_startViewerServices());
      });
      // A warm socket to the media host for the first play (Android).
      unawaited(NetWarmup.warm());
    }
    // A catalog already cached on disk may be ready before the first frame.
    _onCatalog();
  }

  Future<void> _startViewerServices() async {
    if (_startedViewerServices || !widget.platformServices) return;
    _startedViewerServices = true;
    await _sessionLoaded;
    if (!mounted || !prefs.legalAccepted) return;
    sync.start();
    await auth.ensureSession();
    if (!mounted) return;
    analytics.appOpen();
    // The token a tap will need, renewed now rather than on the tap.
    await auth.preRefresh();
    if (mounted) unawaited(_prefetchTokens());
  }

  DateTime? _prunedFetch;

  int? _warmedVersion;

  /// Each new catalog (cache or network): warm the first screen's images
  /// and the playback tokens of what the viewer is likely to tap. After each
  /// successful network refresh, drop downloads the catalog no longer offers
  /// so they do not hold download slots nobody can see.
  void _onCatalog() {
    if (catalog.isReady && catalog.version != _warmedVersion) {
      _warmedVersion = catalog.version;
      _precacheImages();
      unawaited(_prefetchTokens());
    }
    final at = catalog.lastFetch;
    if (at == null || at == _prunedFetch || catalog.loading) return;
    _prunedFetch = at;
    // A network fetch worked: the connection is there (again), so images that
    // gave up while offline load now instead of staying blank. (Only images
    // waiting after a failure react; nothing else reloads.)
    KImage.retryFailed();
    unawaited(downloads.pruneMissing(catalog));
  }

  /// Small (240 px) posters for the story wheel, the first cards of each
  /// Home row and the genre art, queued behind images on screen.
  void _precacheImages() {
    if (!widget.platformServices) return;
    final ctx = AppNav.navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) {
      // MaterialApp not built yet: try again after the first frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && AppNav.navigatorKey.currentContext != null) _precacheImages();
      });
      return;
    }
    unawaited(KImage.precacheUrls(ctx, homeImageUrls(catalog, prefs), width: 240));
  }

  /// Tokens for Home's likely taps, in one call. Only for a viewer past the
  /// first-run notice with a session (a prefetch never signs anyone up).
  Future<void> _prefetchTokens() async {
    if (!widget.platformServices) return;
    await _tokensRestored;
    if (!mounted || !prefs.legalAccepted || !auth.hasSession || !catalog.isReady) return;
    await tokens.prefetchEpisodes(homeTokenTargets(catalog, prefs));
  }

  void _clearViewerServices() {
    analytics.clearViewer();
    videos.dispose();
    unawaited(access.clearViewer());
    unawaited(downloads.clearViewer());
  }

  void _onAuth() {
    if (auth.isDemo) {
      // Demo accounts have no backend ID or sync listener.
      if (_demoSignedIn && !auth.isSignedIn) {
        _clearViewerServices();
        prefs.clearViewer();
      }
      _demoSignedIn = auth.isSignedIn;
      return;
    }
    final uid = auth.userId;
    if (uid == _lastUserId) return;
    if (_lastUserId != null) tokens.clearViewer();
    _lastUserId = uid;
    analytics.viewerChanged();
    CrashReporting.setUser(uid);
  }

  /// Profile › "Share usage data" switched: analytics and crash reports follow.
  /// (UserPrefs notifies often during playback; this is one bool compare.)
  void _onPrefs() {
    final legal = prefs.legalAccepted;
    if (legal != _lastLegal) {
      _lastLegal = legal;
      if (legal) {
        // The notice was accepted. Usage reporting still needs a separate opt-in.
        analytics.held = false;
        if (prefs.shareUsageData) {
          unawaited(CrashReporting.setCollectionEnabled(true));
          CrashReporting.setUser(auth.userId);
        }
        unawaited(_startViewerServices());
      }
    }
    final share = prefs.shareUsageData;
    if (share == _lastShareUsage) return;
    _lastShareUsage = share;
    analytics.allowed = share;
    if (share && legal) analytics.appOpen();
    final collect = share && prefs.legalAccepted;
    unawaited(CrashReporting.setCollectionEnabled(collect));
    if (collect) CrashReporting.setUser(auth.userId);
  }

  /// A link that arrives while the app is already past the splash opens at once.
  void _onLink() {
    // Before the splash is done, AppNav.afterSplash takes the link.
    if (!links.splashDone || links.pending == null) return;
    Future<void> open() async {
      await catalog.whenReady();
      final t = links.pending;
      final ctx = AppNav.navigatorKey.currentContext;
      if (t == null || ctx == null || !ctx.mounted) return;
      if (await AppNav.openLink(ctx, t) && identical(links.pending, t)) links.take();
    }

    unawaited(open());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      unawaited(prefs.flush());
    }
    if (state == AppLifecycleState.paused) {
      unawaited(tokens.flush());
      unawaited(videos.pauseAll());
      unawaited(sync.flushNow());
      unawaited(analytics.onPause());
    }
    // Refresh on resume when offline or stale, so a link to an episode
    // published since the last session (Instagram Part 2) resolves.
    if (state == AppLifecycleState.resumed) {
      unawaited(catalog.refreshIfStale());
      analytics.onResume();
      // Images that ran out of retries (e.g. the phone was offline) try again.
      KImage.retryFailed();
      if (widget.platformServices) {
        unawaited(NetWarmup.warm());
        // After a long pause the JWT and the saved tokens may be near their
        // end: renew both now, not on the next tap.
        unawaited(auth.preRefresh().then((_) => _prefetchTokens()));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    links.removeListener(_onLink);
    access.dispose();
    auth.removeListener(_onAuth);
    prefs.removeListener(_onPrefs);
    catalog.removeListener(_onCatalog);
    sync.dispose();
    links.dispose();
    videos.dispose();
    analytics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<UserPrefs>.value(value: prefs),
        ChangeNotifierProvider<Catalog>.value(value: catalog),
        ChangeNotifierProvider<AccessController>.value(value: access),
        ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<ShellController>.value(value: shell),
        ChangeNotifierProvider<DeepLinkController>.value(value: links),
        ChangeNotifierProvider<ScreenSecurity>.value(value: security),
        Provider<UserSyncService>.value(value: sync),
        Provider<VideoTokenService>.value(value: tokens),
        Provider<ShareService>.value(value: share),
        Provider<VideoPool>.value(value: videos),
      ],
      child: Selector<UserPrefs, (String, ThemeMode)>(
        selector: (_, p) => (p.language, p.themeMode),
        builder: (context, sel, _) {
          final (lang, mode) = sel;
          return MaterialApp(
            title: AppConfig.appName,
            debugShowCheckedModeBanner: false,
            scrollBehavior: const KahaniScrollBehavior(),
            navigatorKey: AppNav.navigatorKey,
            theme: KahaniTheme.lightCached,
            darkTheme: KahaniTheme.darkCached,
            themeMode: mode,
            // Framework strings stay English; app copy comes from StringsScope (en/hi).
            locale: const Locale('en'),
            supportedLocales: const [Locale('en')],
            localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
            initialRoute: Routes.splash,
            // Design QA (`--dart-define=KAHANI_QA=true`, web): `?screen=<name>`.
            onGenerateRoute: QaScreens.enabled
                ? (s) => s.name == Routes.splash && QaScreens.claimLaunch() ? QaScreens.route(s) : onGenerateRoute(s)
                : onGenerateRoute,
            // Safety net: a stray route name (e.g. the engine's own deep-link
            // handling) never throws; it lands on Home (or splash on first open).
            onUnknownRoute: onUnknownRoute,
            navigatorObservers: [routeObserver],
            builder: (context, child) {
              final mq = QaScreens.enabled ? QaScreens.simulateDevice(MediaQuery.of(context)) : MediaQuery.of(context);
              // Allow large text but cap at 1.6x so layouts hold (checked by
              // test/responsive_matrix_test.dart at 2.0).
              return MediaQuery(
                data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.6)),
                child: StringsScope(strings: S.forLang(lang), child: child ?? const SizedBox.shrink()),
              );
            },
          );
        },
      ),
    );
  }
}

/// Episodes Home's first screen makes likely to be tapped (at most
/// [VideoTokenService.episodeBatchMax], most likely first): each Continue
/// Watching part and the part after it, Today's pick and its story frames,
/// Part 1 of the first series for the viewer, and the first 10 Stories reels.
@visibleForTesting
List<Episode> homeTokenTargets(Catalog catalog, UserPrefs prefs) {
  final interests = prefs.interests;
  final out = <Episode>[];
  final seen = <String>{};
  void add(Episode? e) {
    if (e != null && out.length < VideoTokenService.episodeBatchMax && seen.add(e.id)) out.add(e);
  }

  for (final e in catalog.continueWatching(prefs).take(5)) {
    add(e);
    add(catalog.nextAfter(e));
  }
  final ordered = catalog.forYou(interests);
  final pick = catalog.todaysPick(interests);
  if (pick != null) storyFrames(catalog, pick, ordered).forEach(add);
  for (final x in ordered.take(6)) {
    add(catalog.firstEpisode(x.id));
  }
  storyReels(catalog).take(10).forEach(add);
  return out;
}

/// Images Home shows first: story wheel posters, the first cards of each
/// row (Today's pick frames, Continue Watching, From Instagram, New
/// episodes, genre shelves) and the genre art.
@visibleForTesting
List<String> homeImageUrls(Catalog catalog, UserPrefs prefs) {
  const perRow = 6;
  final interests = prefs.interests;
  String poster(Episode e) => e.poster.isEmpty ? catalog.seriesOf(e)?.poster ?? '' : e.poster;
  final ordered = catalog.forYou(interests);
  final pick = catalog.todaysPick(interests);
  final urls = <String>[
    if (pick != null) ...storyFrames(catalog, pick, ordered).map(poster),
    ...catalog.continueWatching(prefs).take(perRow).map(poster),
    ...catalog.fromInstagram.take(perRow).map(poster),
    ...catalog.latest.take(perRow).map(poster),
    ...ordered.take(perRow).map((x) => x.poster),
    for (final g in catalog.genres.take(5)) ...catalog.byGenre(g.id).take(perRow).map((x) => x.poster),
    // Story wheel (same list as wheelStories).
    ...catalog.series.where((s) => !s.exclusive && catalog.firstEpisode(s.id) != null).take(8).map((x) => x.poster),
    ...catalog.genres.map((g) => g.artOrAsset),
  ];
  final seen = <String>{};
  return [
    for (final u in urls)
      if (u.isNotEmpty && seen.add(u)) u,
  ];
}

/// No scrollbars anywhere (Flutter adds them on desktop/web by default), and
/// mouse / trackpad drags scroll like a finger so the browser preview swipes.
class KahaniScrollBehavior extends MaterialScrollBehavior {
  const KahaniScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
  };
}
