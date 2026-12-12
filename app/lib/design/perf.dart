import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter/widgets.dart' show BuildContext;

import '../services/platform_extras.dart';
import 'tokens.dart';

/// One device-class flag for the design system: is this a low-RAM phone
/// (Android's `isLowRamDevice`, 2-3 GB budget phones)? Set once at start-up
/// by [init] (called unawaited from main.dart). Ambient motion (Ken Burns,
/// collage drift, sheen) and particle counts read it.
class KPerf {
  KPerf._();

  /// True on low-RAM Android phones. False until [init] answers.
  static bool lowEnd = false;

  /// Reads the device class and sizes the decoded-image cache to it.
  static Future<void> init() async {
    try {
      lowEnd = await PlatformExtras.isLowRamDevice();
    } catch (_) {
      lowEnd = false;
    }
    PaintingBinding.instance.imageCache.maximumSizeBytes = lowEnd ? 48 << 20 : 96 << 20;
  }

  /// Ambient (purely decorative, finite) motion is allowed here.
  static bool ambient(BuildContext c) => !lowEnd && !c.reduceMotion;

  /// Particle count for [n] on this device (half on low-end phones).
  static int particles(int n) => lowEnd ? (n / 2).ceil() : n;

  @visibleForTesting
  static void debugSet({bool lowEnd = false}) => KPerf.lowEnd = lowEnd;
}
