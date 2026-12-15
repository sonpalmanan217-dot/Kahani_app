import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/widgets/widgets.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../screens/home/home_screen.dart';
import '../screens/library/my_list_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/shorts/shorts_screen.dart';
import '../state/catalog.dart';
import '../state/user_prefs.dart';

/// `shorts` is the Stories tab (each story's Part 1 as a reel feed); the
/// value keeps its old name so QA links and saved state stay valid.
enum AppTab { home, shorts, myList, profile }

/// Which bottom tab is showing. Provided in main.dart.
/// The Stories feed (ShortsScreen) pauses when `tab != AppTab.shorts`.
class ShellController extends ChangeNotifier {
  AppTab _tab = AppTab.home;
  AppTab get tab => _tab;

  set tab(AppTab t) {
    if (t == _tab) return;
    _tab = t;
    notifyListeners();
  }

  /// Bumps when the active tab is tapped again (scroll to top / refresh).
  int _reselect = 0;
  int get reselectCount => _reselect;
  void reselect() {
    _reselect++;
    notifyListeners();
  }
}

/// Bottom tab shell: Home, Stories, My List, Profile. Tabs are built on first
/// visit and kept alive (IndexedStack). The bar turns black on Stories. Paper
/// tabs get the static film grain ([KGrain]); My List gets the ember "new
/// part" dot when a saved series has a part out today.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _built = <AppTab>{AppTab.home};

  static const _pages = <AppTab, Widget>{
    AppTab.home: HomeScreen(),
    AppTab.shorts: ShortsScreen(),
    AppTab.myList: MyListScreen(),
    AppTab.profile: ProfileScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final shell = context.watch<ShellController>();
    final tab = shell.tab;
    _built.add(tab);
    final dark = tab == AppTab.shorts;
    final overlay = dark || Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    final hasNewToday = _hasNewToday(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay.copyWith(statusBarColor: Colors.transparent),
      child: PopScope(
        canPop: tab == AppTab.home,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) shell.tab = AppTab.home;
        },
        child: Scaffold(
          backgroundColor: dark ? Colors.black : context.colors.bg,
          body: Stack(
            children: [
              Positioned.fill(
                child: IndexedStack(
                  index: tab.index,
                  children: [
                    for (final t in AppTab.values)
                      _built.contains(t) ? TickerMode(enabled: t == tab, child: _pages[t]!) : const SizedBox.shrink(),
                  ],
                ),
              ),
              // Static paper grain (painted once; nothing on dark or Stories).
              if (!dark) const Positioned.fill(child: KGrain()),
            ],
          ),
          bottomNavigationBar: KTabBar(
            dark: dark,
            index: tab.index,
            onTap: (i) {
              final t = AppTab.values[i];
              if (t == shell.tab) {
                shell.reselect();
              } else {
                shell.tab = t;
              }
            },
            items: [
              KTabItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: s.tabHome),
              KTabItem(
                icon: Icons.smart_display_outlined,
                activeIcon: Icons.smart_display_rounded,
                label: s.tabStories,
                iconBuilder: (color, selected) => ShortsTabIcon(color: color, selected: selected),
              ),
              KTabItem(
                icon: Icons.bookmark_border_rounded,
                activeIcon: Icons.bookmark_rounded,
                label: s.tabMyList,
                dot: hasNewToday,
              ),
              KTabItem(icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: s.tabProfile),
            ],
          ),
        ),
      ),
    );
  }
}

/// A saved series has a part out today (the My List tab's ember dot).
bool _hasNewToday(BuildContext context) {
  // Rebuild only when the answer changes (UserPrefs notifies every few
  // seconds while a video plays; the bool stays the same).
  context.select<Catalog, int>((c) => c.version);
  final catalog = context.read<Catalog>();
  return context.select<UserPrefs, bool>((p) {
    for (final id in p.myList) {
      final series = catalog.seriesById(id);
      if (series != null && _newEpToday(catalog, series)) return true;
    }
    return false;
  });
}

// Same rule as My List's "New episode today" (my_list_screen.dart).
bool _newEpToday(Catalog catalog, Series series) {
  if (!series.newEpDaily) return false;
  final now = catalog.now.toLocal();
  for (final e in catalog.episodesOf(series.id)) {
    final at = e.publishAt.toLocal();
    if (!e.publishAt.isAfter(catalog.now) && at.year == now.year && at.month == now.month && at.day == now.day) {
      return true;
    }
  }
  return false;
}
