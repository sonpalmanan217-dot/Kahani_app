import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/design/widgets/widgets.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/player/next_up_overlay.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;

import 'test_app.dart';

/// NextUp's "turn the page" ends exactly on the next page: in whole mode the
/// poster lands on the centred 9:16 rect and the soft backdrop on the full
/// screen, so nothing of NextUp (bars, buttons) is left to hard-cut.
void main() {
  late Episode finished, next;
  setUpAll(() async {
    final feed = await FileRepo().fetch();
    final parts = feed.episodes.where((e) => e.seriesId == 'mahabharat-untold').toList()
      ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
    finished = parts[0];
    next = parts[1];
  });

  Finder bigPoster() =>
      find.byWidgetPredicate((w) => w is KImage && w.source == next.poster && w.cacheWidth == nextPosterCacheWidth);

  Matcher near(Rect r) => predicate<Rect>(
    (a) =>
        (a.left - r.left).abs() < 0.5 &&
        (a.top - r.top).abs() < 0.5 &&
        (a.right - r.right).abs() < 0.5 &&
        (a.bottom - r.bottom).abs() < 0.5,
    'within 0.5 of $r',
  );

  for (final (name, screen, whole) in [
    ('20:9 phone: poster to the whole-video rect, backdrop to full screen', const Size(390, 844), true),
    ('16:9 phone: poster to full screen, no backdrop', const Size(375, 667), false),
  ]) {
    testWidgets('turn the page, $name', (tester) async {
      tester.view.physicalSize = screen * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      var played = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: KahaniTheme.lightCached,
          home: Material(
            color: Colors.black,
            child: NextUpOverlay(
              finished: finished,
              next: next,
              autoplay: false,
              onPlayNext: () => played++,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(showWholeVideo(screen), whole);
      expect(find.byType(VideoBackdrop), findsNothing, reason: 'no backdrop before the page turns');

      await tester.tap(find.text(S.en.playNow));
      await tester.pump();
      expect(bigPoster(), findsOneWidget);
      final from = tester.getRect(bigPoster());
      final full = Offset.zero & screen;
      final to = whole ? wholeVideoRect(screen) : full;
      if (whole) {
        expect(find.byType(VideoBackdrop), findsOneWidget);
        expect(tester.getRect(find.byType(VideoBackdrop)), near(from), reason: 'both grow from the card');
      } else {
        expect(find.byType(VideoBackdrop), findsNothing);
      }

      // Half way: the backdrop is ahead of the poster and wraps it.
      await tester.pump(KMotion.expand ~/ 2);
      final mid = tester.getRect(bigPoster());
      expect(mid.width, greaterThan(from.width));
      if (whole) {
        final bg = tester.getRect(find.byType(VideoBackdrop));
        expect(bg.contains(mid.topLeft) && bg.contains(mid.bottomRight - const Offset(0.01, 0.01)), isTrue);
        expect(bg.height, greaterThan(mid.height));
      }
      expect(played, 0);

      // Done: exactly the next page's layout, then the page switches.
      await tester.pump(KMotion.expand);
      expect(tester.getRect(bigPoster()), near(to));
      if (whole) expect(tester.getRect(find.byType(VideoBackdrop)), near(full));
      expect(played, 1);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('VideoBackdrop decodes at videoBackdropCacheWidth (precache keys match)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(width: 200, height: 400, child: VideoBackdrop(source: next.poster)),
      ),
    );
    final drawn = tester
        .widgetList<Image>(find.descendant(of: find.byType(VideoBackdrop), matching: find.byType(Image)))
        .map((i) => i.image)
        .whereType<ResizeImage>()
        .toList();
    final pre = KImage.provider(next.poster, cacheWidth: videoBackdropCacheWidth)! as ResizeImage;
    expect(drawn, isNotEmpty);
    expect(drawn.any((d) => d.imageProvider == pre.imageProvider && d.width == pre.width), isTrue);
    expect(nextUpBlurWidth, videoBackdropCacheWidth, reason: "NextUp's soft background shares the decode");
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
