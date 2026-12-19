import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../l10n/strings.dart';
import '../../services/screen_security.dart';
import '../../state/rules.dart';
import '../tokens.dart';

/// Wraps an on-screen video surface:
///
/// * while [active], holds [ScreenSecurity] (Android FLAG_SECURE);
/// * when the iOS screen is being recorded/mirrored, blurs and darkens
///   [child] and shows a short message;
/// * shows the moving [MovingWatermark] when [watermarkVisible] says so.
///
/// Works without a [ScreenSecurity] provider (does nothing then).
class SecureVideoGuard extends StatefulWidget {
  const SecureVideoGuard({super.key, required this.active, required this.child, this.watermark = false, this.userId});

  /// The video is the visible, current one.
  final bool active;
  final Widget child;

  /// Server flag (video-token `watermark`).
  final bool watermark;

  /// Viewer id printed (shortened) in the watermark.
  final String? userId;

  @override
  State<SecureVideoGuard> createState() => _SecureVideoGuardState();
}

class _SecureVideoGuardState extends State<SecureVideoGuard> {
  ScreenSecurity? _security;
  bool _holding = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = Provider.of<ScreenSecurity?>(context, listen: false);
    if (!identical(s, _security)) {
      _drop();
      _security = s;
    }
    _sync();
  }

  @override
  void didUpdateWidget(SecureVideoGuard old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final s = _security;
    if (s == null) return;
    if (widget.active && !_holding) {
      _holding = true;
      s.acquire();
    } else if (!widget.active && _holding) {
      _drop();
    }
  }

  void _drop() {
    if (_holding) {
      _holding = false;
      _security?.release();
    }
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final security = _security;
    final showMark = widget.active && watermarkVisible(watermarkFlag: widget.watermark, userId: widget.userId);
    Widget content = widget.child;
    if (security != null) {
      content = ListenableBuilder(
        listenable: security,
        builder: (context, child) {
          if (!security.captured) return child!;
          return Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28), child: child),
              const ColoredBox(color: Color(0xCC000000)),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.videocam_off_rounded, color: Colors.white, size: 36),
                      const SizedBox(height: 12),
                      Text(
                        S.of(context).screenCaptureBlocked,
                        textAlign: TextAlign.center,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: KText.body.copyWith(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
        child: content,
      );
    }
    if (!showMark) return content;
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        MovingWatermark(label: watermarkLabel(widget.userId!)),
      ],
    );
  }
}

/// Faint viewer tag that drifts to a new spot every few seconds so it cannot
/// be cropped or blurred out of a screen recording.
class MovingWatermark extends StatefulWidget {
  const MovingWatermark({super.key, required this.label, this.interval = const Duration(seconds: 6)});

  final String label;
  final Duration interval;

  @override
  State<MovingWatermark> createState() => _MovingWatermarkState();
}

class _MovingWatermarkState extends State<MovingWatermark> {
  final _rnd = math.Random();
  Timer? _timer;
  // Vertical range: 30–75 % of the height, clear of the caption zone
  // (top 22 % of the frame) and of the paused controls at the bottom.
  Alignment _at = const Alignment(-0.6, -0.2);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(widget.interval, (_) {
      if (!mounted) return;
      // Stay clear of the edges and of the captions at the top.
      setState(() => _at = Alignment(_rnd.nextDouble() * 1.6 - 0.8, _rnd.nextDouble() * 0.9 - 0.4));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return IgnorePointer(
      child: AnimatedAlign(
        alignment: _at,
        duration: reduce ? Duration.zero : const Duration(milliseconds: 1600),
        curve: Curves.easeInOut,
        child: Text(
          widget.label,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.5,
            color: Color(0x2EFFFFFF),
            shadows: [Shadow(color: Color(0x22000000), blurRadius: 2)],
          ),
        ),
      ),
    );
  }
}
