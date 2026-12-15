import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:kahani/models/models.dart';
import 'package:kahani/screens/home/story_reel.dart';
import 'package:kahani/state/catalog.dart';
import 'package:provider/provider.dart';

import 'test_app.dart';

class _Source implements ContentRepository {
  _Source({this.down = false});
  bool down;
  bool published = false;

  @override
  Future<CatalogData> fetch() async {
    if (down) throw StateError('fixture offline');
    if (published) return FileRepo().fetch();
    return CatalogData.empty;
  }
}

void main() {
  const s = S.en;

  for (final down in [false, true]) {
    testWidgets('Home shows the correct no-content message and Retry recovers (source failure $down)', (t) async {
      final primary = _Source(down: down);
      final repository = FallbackContentRepository([primary, _Source()]);
      await bootApp(t, storage: returningViewer, repository: repository);
      await passSplash(t);
      expect(find.text(s.offlineBanner), findsNothing, reason: 'There are no saved stories to show');
      expect(find.text(down ? s.checkConnection : s.emptyCatalog), findsOneWidget);
      final retry = find.text(s.retry);
      expect(retry.hitTestable(), findsOneWidget);
      final catalog = t.element(retry).read<Catalog>();
      expect(catalog.isReady, isTrue);
      expect(catalog.offline, down);

      primary
        ..down = false
        ..published = true;
      await t.tap(retry);
      await advance(t);
      expect(find.byType(StoryReel), findsOneWidget);
      expect(retry, findsNothing);
      expect(catalog.offline, isFalse);
      expectNoErrors(t);
      await shutDown(t);
    });
  }

  test('An outage on refresh keeps an existing catalog even when the other source is empty', () async {
    final fallback = _Source()..published = true;
    final catalog = Catalog(repository: FallbackContentRepository([_Source(), fallback]));
    addTearDown(catalog.dispose);
    await catalog.load();
    final before = catalog.series;
    expect(before, isNotEmpty);
    fallback.down = true;
    await catalog.refresh();
    expect(catalog.offline, isTrue);
    expect(catalog.series, before);
  });

  test('Download count is singular for one episode', () {
    expect(s.downloadsSummary(1, '12 MB'), startsWith('1 episode · 12 MB'));
    expect(s.downloadsSummary(2, '24 MB'), startsWith('2 episodes · 24 MB'));
  });
}
