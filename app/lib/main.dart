import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'app/deep_links.dart';
import 'app/qa_screens.dart';
import 'app/routes.dart';
import 'app/shell.dart';
import 'config.dart';
import 'data/content_repository.dart';
import 'design/theme.dart';
import 'l10n/strings.dart';
import 'services/ad_service.dart';
import 'services/auth_service.dart';
import 'services/download_service.dart';
import 'services/premium_service.dart';
import 'services/screen_security.dart';
import 'services/share_service.dart';
import 'services/user_sync.dart';
import 'services/video_pool.dart';
import 'services/video_token_service.dart';
import 'state/access.dart';
import 'state/catalog.dart';
import 'state/user_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
  final prefs = await UserPrefs.open();
  runApp(
    KahaniApp(
      prefs: prefs,
      repository: createRepository(prefs: prefs.raw),
    ),
  );
}

/// Root widget: creates every service, provides them, and runs the Navigator.
///
/// [platformServices] = false skips ads, store, deep-link plugins (tests).
class KahaniApp extends StatefulWidget {
  const KahaniApp({super.key, required this.prefs, required this.repository, this.platformServices = true});

  final UserPrefs prefs;
  final ContentRepository repository;
  final bool platformServices;

  @override
  State<KahaniApp> createState() => _KahaniAppState();
}

class _KahaniAppState extends State<KahaniApp> with WidgetsBindingObserver {
  late final UserPrefs prefs = widget.prefs;
  late final PremiumService premium = PremiumService(prefs);
  late final AuthService auth = AuthService(prefs.raw);
  late final AdService ads = AdService(isPremium: () => premium.isPremium, userId: () => auth.userId);
  late final Catalog catalog = Catalog(
    repository: widget.repository,
    cache: CatalogCache(prefs: prefs.raw),
  );
  late final AccessController access = AccessController(
    prefs.raw,
    isPremium: () => premium.isPremium,
    premiumAvailable: () => premium.available,
    premiumChanges: premium,
  );
  late final VideoTokenService tokens = VideoTokenService(
    accessToken: ({bool forceRefresh = false}) => auth.validAccessToken(forceRefresh: forceRefresh),
    adUnlocked: (id) => access.unlockedByAd.contains(id),
  );
  late final DownloadService downloads = DownloadService(
    prefs.raw,
    isPremium: () => premium.isPremium,
    tokens: tokens,
    unlockedByAd: (id) => access.unlockedByAd.contains(id),
  );
  late final ShareService share = ShareService();
  late final VideoPool videos = VideoPool(downloads: downloads, tokens: tokens);
  late final ScreenSecurity security = ScreenSecurity(enabled: widget.platformServices);
  late final UserSyncService sync = UserSyncService(
    prefs: prefs,
    auth: auth,
    enabled: widget.platformServices && AppConfig.hasBackend,
    kindOf: (id) => catalog.episodeById(id) != null
        ? 'episode'
        : catalog.shortById(id) != null
        ? 'short'
        : null,
  );
  String? _lastUserId;
  late final ShellController shell = ShellController();
  late final DeepLinkController links = DeepLinkController(enabled: widget.platformServices);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(catalog.load());
    links.addListener(_onLink);
    // New rights (Premium bought, ad unlock, other account) → new tokens.
    access.addListener(tokens.invalidateAll);
    auth.addListener(_onAuth);
    if (widget.platformServices) {
      // Every install gets a Supabase user id (anonymous) for tokens, ad
      // unlocks and RevenueCat; phone sign-in later upgrades it.
      unawaited(auth.load().then((_) => auth.ensureSession()));
      links.start();
      security.start();
      sync.start();
      unawaited(premium.init());
      // Ads after the first frame so consent UI never blocks the splash.
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(ads.init()));
    }
  }

  void _onAuth() {
    final uid = auth.userId;
    if (uid == _lastUserId) return;
    // Signed in to an existing account (new id): bring store purchases made
    // under the old guest id along.
    final switched = _lastUserId != null && uid != null && auth.isSignedIn;
    _lastUserId = uid;
    tokens.invalidateAll();
    if (widget.platformServices) unawaited(premium.identify(uid, syncStore: switched));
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
      unawaited(videos.pauseAll());
      unawaited(sync.flushNow());
    }
    // Refresh on resume when offline or stale, so a link to an episode
    // published since the last session (Instagram Part 2) resolves.
    if (state == AppLifecycleState.resumed) unawaited(catalog.refreshIfStale());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    links.removeListener(_onLink);
    access.removeListener(tokens.invalidateAll);
    auth.removeListener(_onAuth);
    sync.dispose();
    links.dispose();
    videos.dispose();
    ads.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<UserPrefs>.value(value: prefs),
        ChangeNotifierProvider<Catalog>.value(value: catalog),
        ChangeNotifierProvider<PremiumService>.value(value: premium),
        ChangeNotifierProvider<AccessController>.value(value: access),
        ChangeNotifierProvider<AdService>.value(value: ads),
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
            theme: KahaniTheme.light(),
            darkTheme: KahaniTheme.dark(),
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
              // Allow large text but cap at 1.3x so layouts hold.
              return MediaQuery(
                data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.3)),
                child: StringsScope(strings: S.forLang(lang), child: child ?? const SizedBox.shrink()),
              );
            },
          );
        },
      ),
    );
  }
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
