import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'data/content_repository.dart';
import 'services/ad_service.dart';
import 'services/download_service.dart';
import 'services/local_store.dart';
import 'services/premium_service.dart';
import 'state/catalog_controller.dart';
import 'ui/actions.dart';
import 'ui/screens/home_screen.dart';
import 'ui/theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final store = await LocalStore.open();
  final premium = PremiumService(store);
  await premium.init();

  final ads = AdService(isPremium: () => premium.isPremium);
  unawaited(ads.init());

  runApp(KahaniApp(store: store, premium: premium, ads: ads, repository: createRepository()));
}

class KahaniApp extends StatefulWidget {
  const KahaniApp({
    super.key,
    required this.store,
    required this.premium,
    required this.ads,
    required this.repository,
    this.enableDeepLinks = true,
  });

  final LocalStore store;
  final PremiumService premium;
  final AdService ads;
  final ContentRepository repository;
  final bool enableDeepLinks;

  @override
  State<KahaniApp> createState() => _KahaniAppState();
}

class _KahaniAppState extends State<KahaniApp> {
  late final DownloadService downloads;
  late final CatalogController catalog;

  @override
  void initState() {
    super.initState();
    final premium = widget.premium;
    downloads = DownloadService(widget.store, isPremium: () => premium.isPremium);
    catalog = CatalogController(repository: widget.repository, store: widget.store, isPremium: () => premium.isPremium);
    premium.addListener(catalog.premiumChanged);
    catalog.load();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<LocalStore>.value(value: widget.store),
        Provider<AdService>.value(value: widget.ads),
        ChangeNotifierProvider<PremiumService>.value(value: widget.premium),
        ChangeNotifierProvider<DownloadService>.value(value: downloads),
        ChangeNotifierProvider<CatalogController>.value(value: catalog),
      ],
      child: MaterialApp(
        title: AppConfig.appName,
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: widget.enableDeepLinks ? const DeepLinkListener(child: HomeShell()) : const HomeShell(),
      ),
    );
  }
}

/// Opens the right story when the app is launched from a shared link
/// (`kahani://episode/<id>` or `https://<your-link-domain>/e/<id>`).
class DeepLinkListener extends StatefulWidget {
  const DeepLinkListener({super.key, required this.child});
  final Widget child;

  @override
  State<DeepLinkListener> createState() => _DeepLinkListenerState();
}

class _DeepLinkListenerState extends State<DeepLinkListener> {
  StreamSubscription<Uri>? _sub;
  String? _pendingId;
  late final CatalogController _catalog;

  @override
  void initState() {
    super.initState();
    _catalog = context.read<CatalogController>()..addListener(_tryOpenPending);
    // uriLinkStream also delivers the link that launched the app.
    _sub = AppLinks().uriLinkStream.listen(_handle, onError: (_) {});
  }

  void _handle(Uri uri) {
    _pendingId = episodeIdFromLink(uri);
    _tryOpenPending();
  }

  void _tryOpenPending() {
    final id = _pendingId;
    if (id == null || !mounted) return;
    final ep = _catalog.episodeById(id);
    if (ep == null) return; // wait for the catalog to load
    _pendingId = null;
    final ctx = navigatorKey.currentContext;
    if (ctx != null) openStory(ctx, ep);
  }

  @override
  void dispose() {
    _catalog.removeListener(_tryOpenPending);
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
