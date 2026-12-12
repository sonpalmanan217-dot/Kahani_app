// Jump Cut design system: tokens, theme default, and every shared widget
// builds in light and dark, on a narrow phone at large text, with long
// English and long Devanagari titles; one-shot animations settle (nothing
// loops in a settled screen) and no timers are left pending.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/config.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/state/user_prefs.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:shared_preferences/shared_preferences.dart';

const _hi = 'द्रौपदी का सवाल: पूरी सभा चुप क्यों रही? और फिर क्या हुआ';
const _en = 'Draupadi Challenges the Court of Hastinapur and Everyone Watching';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  bool dark = false,
  double scale = 1.6,
  double width = 320,
}) async {
  tester.view.physicalSize = Size(width * 2, 700 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: KahaniTheme.lightCached,
      darkTheme: KahaniTheme.darkCached,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

Episode _ep({String partEn = '', int n = 5}) => Episode(
  id: 'e',
  seriesId: 's',
  episodeNumber: n,
  title: 'x',
  partLabelEn: partEn,
  videoUrl: '',
  durationSec: 90,
  publishAt: DateTime(2026),
);

void main() {
  setUp(() => StaggerIn.debugReset());

  test('light is the default theme for new installs; a saved choice is kept', () async {
    SharedPreferences.setMockInitialValues({});
    expect((await UserPrefs.open()).themeMode, ThemeMode.light);
    SharedPreferences.setMockInitialValues({'theme_mode_v3': 'dark'});
    expect((await UserPrefs.open()).themeMode, ThemeMode.dark);
  });

  test('palette: light paper, dark warm black, new tokens present', () {
    expect(KahaniColors.light.bg, const Color(0xFFFFFBF6));
    expect(KahaniColors.light.primary, const Color(0xFFA84A0A));
    expect(KahaniColors.light.goldText, const Color(0xFF8A6100));
    expect(KahaniColors.dark.bg, const Color(0xFF0B0A09));
    expect(KahaniColors.dark.cardShadow, isEmpty);
    final mid = KahaniColors.light.lerp(KahaniColors.dark, 0.5);
    expect(mid.ember, isNot(KahaniColors.light.ember));
    expect(KahaniTheme.lightCached, same(KahaniTheme.lightCached));
  });

  test('AA contrast for text tokens', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return (_max(la, lb) + 0.05) / (_min(la, lb) + 0.05);
    }

    for (final c in [KahaniColors.light, KahaniColors.dark]) {
      expect(contrast(c.ink, c.bg), greaterThan(7));
      expect(contrast(c.inkMuted, c.bg), greaterThan(4.5));
      expect(contrast(c.inkMuted, c.surface), greaterThan(4.5));
      expect(contrast(c.primary, c.bg), greaterThan(4.5));
      expect(contrast(c.primary, c.surface), greaterThan(4.5));
      expect(contrast(c.onPrimary, c.primary), greaterThan(4.5));
      expect(contrast(c.goldText, c.bg), greaterThan(4.5));
    }
    // Dark label on the play gradient's darkest stop.
    expect(contrast(KAccent.onPlay, const Color(0xFFEC7F30)), greaterThan(4.5));
  });

  test('demo prices: ₹199/month, ₹999/year', () {
    expect(AppConfig.demoPrices.monthly, '₹199');
    expect(AppConfig.demoPrices.yearly, '₹999');
    expect(AppConfig.demoPrices.savePercent, 58);
    expect(S.en.perMonth(AppConfig.demoPrices.monthly), '₹199/mo');
  });

  test('Devanagari gets taller lines; Latin keeps the scale', () {
    expect(KText.forText(KText.marquee, _hi).height, greaterThanOrEqualTo(1.5));
    expect(KText.forText(KText.marquee, _en).height, KText.marquee.height);
    expect(KText.marquee.fontFamily, KFonts.display);
    expect(KText.marquee.fontWeight, FontWeight.w400);
  });

  test('partNumberOf reads the part label, else the episode number', () {
    expect(partNumberOf(_ep(partEn: 'Part 2')), 2);
    expect(partNumberOf(_ep(n: 7)), 7);
  });

  for (final dark in [false, true]) {
    for (final title in [_en, _hi]) {
      testWidgets('widgets build and settle (${dark ? 'dark' : 'light'}, ${title == _hi ? 'Hindi' : 'English'})', (
        tester,
      ) async {
        final ring = AnimationController(vsync: tester, value: 0.5);
        addTearDown(ring.dispose);
        await _pump(
          tester,
          dark: dark,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeader(title: title, caption: 'where you paused', actionLabel: 'See all', onAction: () {}),
              const SectionHeader(title: 'Continue watching', caption: 'where you paused'),
              ResumeCard(
                image: '',
                eyebrow: title.toUpperCase(),
                title: title,
                meta: 'Ep 3 · 1:12 left',
                progress: 0.4,
                playLabel: 'Play',
                onTap: () {},
              ),
              KDisplayText(title, style: KText.marquee),
              KMetaLine([title, 'EP 3', '1:52'], style: KText.kicker),
              const PartNumeral(number: 2, rollFrom: 1, rollDelay: Duration(milliseconds: 220)),
              const PartNumeral(number: 12, size: PartNumeralSize.hero),
              StoryThread(
                stops: [
                  ThreadStop(label: 'Part 1 · $title', state: SpineState.watched),
                  const ThreadStop(label: 'Part 2 · Now', state: SpineState.current),
                  const ThreadStop(label: 'Part 3', state: SpineState.ad),
                  const ThreadStop(label: 'Part 4', state: SpineState.premium),
                ],
              ),
              const SizedBox(
                height: 104,
                child: Row(
                  children: [SpineGutter(node: SpineState.current, above: SpineLine.done, below: SpineLine.batch)],
                ),
              ),
              Wrap(
                children: [
                  const CodeTicket('K482'),
                  const CodeTicket('K482', matched: true, size: CodeTicketSize.medium),
                  KBadge(title),
                  KChip(label: 'Mythology', selected: true, onTap: () {}),
                  StreakBadge(label: '3 days', count: 3, onTap: () {}),
                  PremiumPill(label: 'Premium', onTap: () {}),
                  KPlayButton(onTap: () {}, semanticLabel: 'Play', glow: true),
                  const EmberDot(),
                  const StreakFlame(flickerTrigger: 1),
                  CountdownRing(progress: ring),
                ],
              ),
              KButton(label: title, variant: KButtonVariant.play, height: KSize.ctaHeight, onTap: () {}),
              KButton(label: 'Gold', variant: KButtonVariant.gold, onTap: () {}),
              KButton(label: 'Out', variant: KButtonVariant.outline, onTap: () {}),
              CountdownBorder(
                progress: ring,
                radius: 26,
                child: KButton(label: 'Play now', variant: KButtonVariant.video, onTap: () {}),
              ),
              KSegmented(labels: const ['Saved', 'Downloads', 'History'], index: 1, onChanged: (_) {}),
              const EmberProgress(value: 0.3),
              const SizedBox(height: 120, child: Thumb(image: '', locked: true, lockPremium: true, progress: 0.5)),
              const SizedBox(height: 80, child: VeilReveal(locked: true, child: SizedBox.expand())),
              const SizedBox(height: 80, child: PosterBlur(source: '')),
              const SizedBox(
                height: 80,
                child: PosterVideoStack(poster: '', video: SizedBox.expand(), showVideo: true),
              ),
              const StaggerIn(index: 3, onceKey: 't', child: Text('row')),
              const PopIn(child: Text('pop')),
              const KenBurns(child: SizedBox(height: 40)),
              const Sheen(borderRadius: BorderRadius.zero, maxRuns: 2, child: SizedBox(height: 40)),
              const SizedBox(height: 60, child: KGrain()),
              KStage(
                child: Builder(
                  builder: (c) => Text('stage', style: TextStyle(color: c.colors.ink)),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('KStage gives its subtree the dark palette', (tester) async {
    late KahaniColors inside;
    await _pump(
      tester,
      KStage(
        child: Builder(
          builder: (c) {
            inside = c.colors;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(inside.bg, KahaniColors.dark.bg);
  });

  testWidgets('veil wipes away on unlock; odometer rolls; settles', (tester) async {
    Widget build(bool locked, int n) => Column(
      children: [
        SizedBox(
          height: 80,
          child: VeilReveal(locked: locked, child: const SizedBox.expand()),
        ),
        OdometerText('Episode $n of 32', style: KText.bodyStrong),
      ],
    );
    await _pump(tester, build(true, 2));
    await _pump(tester, build(false, 3));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('3'), findsWidgets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('tab bar: sliding pill, dot, large text, re-tap bounce', (tester) async {
    var tapped = -1;
    Widget bar(int i) => Align(
      alignment: Alignment.bottomCenter,
      child: KTabBar(
        index: i,
        onTap: (v) => tapped = v,
        items: const [
          KTabItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: 'Home'),
          KTabItem(icon: Icons.smart_display_outlined, activeIcon: Icons.smart_display, label: 'Shorts'),
          KTabItem(icon: Icons.bookmark_border, activeIcon: Icons.bookmark, label: 'My List', dot: true),
          KTabItem(icon: Icons.person_outline, activeIcon: Icons.person, label: 'Profile'),
        ],
      ),
    );
    await _pump(tester, bar(0), scale: 2);
    expect(find.byType(EmberDot), findsOneWidget);
    await tester.tap(find.text('Profile'));
    expect(tapped, 3);
    await _pump(tester, bar(3), scale: 2);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('burst removes itself', (tester) async {
    await _pump(tester, const SizedBox(height: 100));
    final ctx = tester.element(find.byType(SizedBox).first);
    for (final k in BurstKind.values) {
      KBurst.show(ctx, globalPosition: const Offset(100, 100), kind: k);
    }
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark sheet content gets the dark stage', (tester) async {
    late KahaniColors inside;
    await _pump(
      tester,
      KBottomSheet(
        dark: true,
        child: Builder(
          builder: (c) {
            inside = c.colors;
            return const SizedBox(height: 40);
          },
        ),
      ),
    );
    expect(inside.bg, KahaniColors.dark.bg);
  });

  test('haptics are throttled and can be switched off', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments as String);
        return null;
      },
    );
    KHaptics.debugReset();
    KHaptics.light();
    KHaptics.medium(); // < 80 ms later: dropped
    expect(calls.length, 1);
    KHaptics.enabled = false;
    await Future<void>.delayed(const Duration(milliseconds: 90));
    KHaptics.heavy();
    expect(calls.length, 1);
    KHaptics.enabled = true;
  });
}

double _max(double a, double b) => a > b ? a : b;
double _min(double a, double b) => a < b ? a : b;
