import 'package:flutter_test/flutter_test.dart';
import 'package:kahani/screens/player/video_chrome.dart';
import 'package:material_ui/material_ui.dart';

/// When a 9:16 story fills the screen (cover) and when it shows whole
/// (contain over the soft poster).
void main() {
  group('coverCropFraction', () {
    test('9:16 video on a 16:9 screen: nothing cut', () {
      expect(coverCropFraction(const Size(1080, 1920)), closeTo(0, 1e-9));
      expect(coverCropFraction(const Size(375, 667)), lessThan(0.01));
    });

    test('20:9 phone cuts 20 % of the width', () {
      expect(coverCropFraction(const Size(1080, 2400)), closeTo(0.2, 1e-9));
    });

    test('wide box (tablet, landscape) cuts the height', () {
      // 4:3 tablet portrait: 1 - (9/16) / 0.75 = 25 %.
      expect(coverCropFraction(const Size(768, 1024)), closeTo(0.25, 1e-9));
      // 16:9 landscape: 1 - (9/16) / (16/9) ≈ 68 %.
      expect(coverCropFraction(const Size(1920, 1080)), closeTo(1 - (9 / 16) / (16 / 9), 1e-9));
    });

    test('empty boxes and bad ratios crop nothing', () {
      expect(coverCropFraction(Size.zero), 0);
      expect(coverCropFraction(const Size(0, 800)), 0);
      expect(coverCropFraction(const Size(400, 800), aspectRatio: 0), 0);
    });
  });

  group('showWholeVideo', () {
    test('16:9-ish phones fill the screen (crop within the tolerance)', () {
      expect(showWholeVideo(const Size(1080, 1920)), isFalse);
      expect(showWholeVideo(const Size(375, 667)), isFalse); // iPhone SE
      expect(showWholeVideo(const Size(360, 640)), isFalse);
    });

    test('modern tall phones, tablets and foldables show the whole frame', () {
      expect(showWholeVideo(const Size(390, 844)), isTrue); // iPhone 13/14
      expect(showWholeVideo(const Size(393, 852)), isTrue); // iPhone 15
      expect(showWholeVideo(const Size(412, 915)), isTrue); // Pixel 20:9
      expect(showWholeVideo(const Size(360, 720)), isTrue); // 18:9 (11 % cut)
      expect(showWholeVideo(const Size(820, 1180)), isTrue); // iPad Air
      expect(showWholeVideo(const Size(673, 841)), isTrue); // unfolded foldable
    });

    test('the tolerance is the threshold, on either side', () {
      Size tall(double crop) => Size(storyAspectRatio * (1 - crop) * 1000, 1000);
      Size wide(double crop) => Size(storyAspectRatio / (1 - crop) * 1000, 1000);
      for (final box in [tall, wide]) {
        expect(showWholeVideo(box(wholeVideoCropTolerance - 0.01)), isFalse);
        expect(showWholeVideo(box(wholeVideoCropTolerance + 0.01)), isTrue);
      }
    });

    test('an empty box never asks for the whole video', () {
      expect(showWholeVideo(Size.zero), isFalse);
    });
  });

  test('wholeVideoRect: centred 9:16 rect touching two sides', () {
    final r = wholeVideoRect(const Size(390, 844));
    expect(r.width, 390);
    expect(r.height, closeTo(390 * 16 / 9, 1e-9));
    expect(r.center.dx, closeTo(195, 1e-9));
    expect(r.center.dy, closeTo(422, 1e-9));

    final t = wholeVideoRect(const Size(820, 1180));
    expect(t.height, 1180);
    expect(t.width, closeTo(1180 * 9 / 16, 1e-9));
    expect(t.center.dx, closeTo(410, 1e-9));
  });
}
