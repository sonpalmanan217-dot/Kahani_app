import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kahani/data/content_repository.dart';
import 'package:kahani/main.dart';
import 'package:kahani/services/ad_service.dart';
import 'package:kahani/services/local_store.dart';
import 'package:kahani/services/premium_service.dart';
import 'package:kahani/ui/screens/story_feed_screen.dart';
import 'package:kahani/ui/strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('home shows today\'s story and both page shelves from the demo feed', (tester) async {
    StoryFeed.disableVideo = true;
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final premium = PremiumService(store);
    await premium.init();
    await tester.pumpWidget(
      KahaniApp(
        store: store,
        premium: premium,
        ads: AdService(isPremium: () => false), // not initialised: no ads in tests
        repository: DemoContentRepository(),
        enableDeepLinks: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(S.todaysStory), findsOneWidget);
    expect(find.text('उर्मिला का त्याग'), findsWidgets);
    expect(find.text(S.comingTomorrow), findsOneWidget);
    final home = find.byType(CustomScrollView).first;
    await tester.dragUntilVisible(find.text('कथा अनटोल्ड'), home, const Offset(0, -300));
    await tester.dragUntilVisible(find.text('अनसुनी कथाएँ'), home, const Offset(0, -300));
    await tester.pumpAndSettle();

    // Tapping today's story opens the full-screen story.
    await tester.dragUntilVisible(find.text(S.todaysStory), home, const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.watch).first);
    await tester.pumpAndSettle();
    expect(find.byType(StoryFeed), findsWidgets);
    expect(find.text(S.share), findsWidgets);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded).first);
    await tester.pumpAndSettle();

    // Search tab finds a story typed in Hinglish.
    await tester.tap(find.text(S.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'barbarik');
    await tester.pumpAndSettle();
    expect(find.text('बर्बरीक: तीन बाण'), findsOneWidget);

    // Stories tab shows the swipeable feed.
    await tester.tap(find.text(S.reels));
    await tester.pumpAndSettle();
    expect(find.text(S.swipeUp), findsWidgets);
  });
}
