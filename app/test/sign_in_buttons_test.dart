/// Google / Apple brand buttons with the real bundled font: the full label
/// must show (brand rules) on a narrow phone at large text sizes.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/design/theme.dart';
import 'package:kahani/design/widgets/sign_in_buttons.dart';
import 'package:kahani/l10n/strings.dart';
import 'package:material_ui/material_ui.dart';

const s = S.en;

void main() {
  setUpAll(() async {
    final loader = FontLoader('Poppins');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('assets/fonts/Poppins-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  });

  testWidgets('labels wrap instead of truncating: 320 dp phone at 1.3x text, light and dark', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    for (final theme in [KahaniTheme.light(), KahaniTheme.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              body: Padding(
                // The login page's 20 dp gutters.
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SignInButton(brand: SignInBrand.apple, label: s.continueWithApple, onTap: () {}),
                    const SizedBox(height: 12),
                    SignInButton(brand: SignInBrand.google, label: s.continueWithGoogle, onTap: () {}),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      for (final label in [s.continueWithApple, s.continueWithGoogle]) {
        final p = tester.renderObject<RenderParagraph>(find.text(label));
        expect(p.didExceedMaxLines, isFalse, reason: '"$label" is shown in full');
      }
      expect(tester.getSize(find.byType(SignInButton).last).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    }
  });
}
