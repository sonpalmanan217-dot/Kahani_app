import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/widgets/widgets.dart';
import '../l10n/strings.dart';
import '../screens/home/home_screen.dart';
import '../screens/library/my_list_screen.dart';
import '../screens/profile/profile_screen.dart';
import '../screens/shorts/shorts_screen.dart';

enum AppTab { home, shorts, myList, profile }

/// Which bottom tab is showing. Provided in main.dart.
/// ShortsScreen should pause when `tab != AppTab.shorts`.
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

/// Bottom tab shell: Home, Shorts, My List, Profile. Tabs are built on first
/// visit and kept alive (IndexedStack). The bar turns black on Shorts.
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

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay.copyWith(statusBarColor: Colors.transparent),
      child: PopScope(
        canPop: tab == AppTab.home,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) shell.tab = AppTab.home;
        },
        child: Scaffold(
          backgroundColor: dark ? Colors.black : context.colors.bg,
          body: IndexedStack(
            index: tab.index,
            children: [
              for (final t in AppTab.values)
                _built.contains(t) ? TickerMode(enabled: t == tab, child: _pages[t]!) : const SizedBox.shrink(),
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
                label: s.tabShorts,
                iconBuilder: (color, selected) => ShortsTabIcon(color: color, selected: selected),
              ),
              KTabItem(icon: Icons.bookmark_border_rounded, activeIcon: Icons.bookmark_rounded, label: s.tabMyList),
              KTabItem(icon: Icons.person_outline_rounded, activeIcon: Icons.person_rounded, label: s.tabProfile),
            ],
          ),
        ),
      ),
    );
  }
}
