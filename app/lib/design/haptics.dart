import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

/// The ONLY way to fire haptics (Pressable uses it too). The complete
/// grammar, nothing else buzzes:
///
/// * [selection]: tab change, chip / genre / plan / segmented select,
///   toggles, row taps.
/// * [light]: primary CTAs, like / double-tap, share success, code match,
///   FromInsta "Ready", Skip ad becoming available.
/// * [medium]: long-press peek, failed unlock, error shake, locked-page lock
///   shake, swipe-to-remove threshold, streak day on NextUp, sign-in success.
/// * [heavy]: rewarded ad earned (Seal Break), streak milestones, Premium
///   purchase success.
///
/// No haptics on countdown seconds, scrubbing, OTP digits, odometer digits
/// or page snaps. Two haptics less than 80 ms apart: the second is dropped.
class KHaptics {
  KHaptics._();

  /// Reserved for a future Settings toggle.
  static bool enabled = true;

  static const _gap = Duration(milliseconds: 80);
  static DateTime? _last;

  static bool _go() {
    if (!enabled) return false;
    final now = DateTime.now();
    final last = _last;
    if (last != null && now.difference(last) < _gap) return false;
    _last = now;
    return true;
  }

  /// Tests: forget the last haptic (no throttle on the next one).
  @visibleForTesting
  static void debugReset() => _last = null;

  static void selection() {
    if (_go()) HapticFeedback.selectionClick();
  }

  static void light() {
    if (_go()) HapticFeedback.lightImpact();
  }

  static void medium() {
    if (_go()) HapticFeedback.mediumImpact();
  }

  static void heavy() {
    if (_go()) HapticFeedback.heavyImpact();
  }
}
