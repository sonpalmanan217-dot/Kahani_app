// Screen 17 — Share sheet (design `Share`).
//
// Status preview card (rendered to a PNG when "Poster" is picked), editable
// caption with the episode link, 15s clip / Poster choice, and targets:
// WhatsApp Status, Instagram Story, WhatsApp chat, Copy link, More. Opened
// from the Player or Shorts it is a dark stage; elsewhere it follows the
// theme.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/analytics.dart';
import '../../services/share_service.dart';
import '../../state/catalog.dart';

/// Shows the share sheet (screen 17) for an episode. Over a dark stage
/// (Player, Shorts, NextUp) the sheet is dark too; otherwise it follows the
/// theme.
Future<void> showShareSheet(BuildContext context, {required String episodeId}) => showKSheet<void>(
  context,
  dark: !context.colors.isLight,
  builder: (_) => ShareSheet(episodeId: episodeId),
);

class ShareSheet extends StatefulWidget {
  const ShareSheet({super.key, required this.episodeId});

  final String episodeId;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> with TickerProviderStateMixin {
  final _posterKey = GlobalKey();
  final _caption = TextEditingController();
  bool _captionReady = false;
  ShareMedia _media = ShareMedia.clip;
  ShareTarget? _busy;
  bool _copied = false;
  String? _error;
  Timer? _copiedTimer;

  /// The preview lands tilted (340 ms), and flies away once shared (320 ms).
  late final AnimationController _entry = AnimationController(vsync: this, duration: const Duration(milliseconds: 340));
  late final AnimationController _fly = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  bool _entered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_entered) {
      _entered = true;
      if (context.reduceMotion) {
        _entry.value = 1;
      } else {
        unawaited(_entry.forward());
      }
    }
    if (_captionReady) return;
    final ep = context.read<Catalog>().episodeById(widget.episodeId);
    if (ep == null) return;
    _caption.text = ShareService.captionFor(S.of(context), ep);
    _media = ep.clipUrl.isNotEmpty ? ShareMedia.clip : ShareMedia.poster;
    _captionReady = true;
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _caption.dispose();
    _entry.dispose();
    _fly.dispose();
    super.dispose();
  }

  /// The caption as typed, with the link added back if the viewer removed it.
  /// No link in this build (no share-link base, no store page yet): the
  /// caption as typed, or the generated one if the viewer cleared it.
  String _captionText(Episode ep, Uri? link) {
    final text = _caption.text.trim();
    if (link == null) return text.isEmpty ? ShareService.captionFor(S.of(context), ep) : text;
    final shown = ShareService.displayLink(link);
    if (text.contains(shown) || text.contains(link.toString())) return text;
    return text.isEmpty ? link.toString() : '$text\n$link';
  }

  /// Renders the preview card to a 1080-wide PNG.
  Future<XFile?> _posterFile(Episode ep) async {
    try {
      final boundary = _posterKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return null;
      final image = await boundary.toImage(pixelRatio: 1080 / boundary.size.width);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (bytes == null) return null;
      return XFile.fromData(bytes.buffer.asUint8List(), mimeType: 'image/png', name: 'kahani-${ep.id}.png');
    } catch (_) {
      return null;
    }
  }

  Rect? _origin() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _share(Episode ep, ShareTarget target) async {
    if (_busy != null) return;
    final service = context.read<ShareService>();
    final s = S.of(context);
    final link = ShareService.linkFor(ep);
    final caption = _captionText(ep, link);
    final origin = _origin();
    setState(() {
      _busy = target;
      _error = null;
    });
    ShareOutcome outcome;
    try {
      switch (target) {
        case ShareTarget.copyLink:
        case ShareTarget.whatsappChat:
        case ShareTarget.system:
          outcome = await service.share(
            target: target,
            caption: caption,
            link: link,
            episode: ep,
            origin: origin,
            media: ShareMedia.none,
          );
        case ShareTarget.whatsappStatus:
        case ShareTarget.instagramStory:
          if (_media == ShareMedia.poster) {
            final file = await _posterFile(ep);
            if (file != null) {
              final r = await SharePlus.instance.share(
                ShareParams(text: caption, files: [file], sharePositionOrigin: origin),
              );
              outcome = r.status == ShareResultStatus.dismissed ? ShareOutcome.dismissed : ShareOutcome.shared;
            } else {
              outcome = await service.share(
                target: target,
                caption: caption,
                link: link,
                episode: ep,
                origin: origin,
                media: ShareMedia.poster,
              );
            }
          } else {
            outcome = await service.share(
              target: target,
              caption: caption,
              link: link,
              episode: ep,
              origin: origin,
              media: ShareMedia.clip,
            );
            // Clip file unavailable (offline, too slow): share the text + link instead.
            if (outcome == ShareOutcome.failed) {
              outcome = await service.share(
                target: target,
                caption: caption,
                link: link,
                episode: ep,
                origin: origin,
                media: ShareMedia.none,
              );
            }
          }
      }
    } catch (_) {
      outcome = ShareOutcome.failed;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (outcome == ShareOutcome.shared || outcome == ShareOutcome.copied) Analytics.I.share(target.name);
    switch (outcome) {
      case ShareOutcome.shared:
        // The preview flies off, then the sheet closes with a warm note.
        KHaptics.light();
        if (!context.reduceMotion) await _fly.forward();
        if (!mounted) return;
        AppNav.toast(context, s.sharedToast);
        unawaited(Navigator.of(context).maybePop());
      case ShareOutcome.copied:
        _copiedTimer?.cancel();
        setState(() => _copied = true);
        _copiedTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _copied = false);
        });
      case ShareOutcome.dismissed:
        break;
      case ShareOutcome.failed:
        setState(() => _error = s.shareFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final ep = catalog.episodeById(widget.episodeId);
    if (ep == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 36),
        child: Text(
          s.episodeNotFound,
          textAlign: TextAlign.center,
          style: KText.body.copyWith(color: c.inkMuted),
        ),
      );
    }
    final series = catalog.seriesOf(ep);
    final poster = ep.poster.isNotEmpty ? ep.poster : (series?.poster ?? '');
    final part = ep.partLabelFor(s.lang);
    final hasClip = ep.clipUrl.isNotEmpty;
    final title = ep.titleFor(s.lang);

    final preview = _FlyAway(
      animation: _fly,
      child: _Entry(
        animation: _entry,
        child: _PreviewCard(
          boundaryKey: _posterKey,
          poster: poster,
          title: title,
          cta: part.isNotEmpty ? s.watchPartOn(part) : s.watchFullOn,
          app: s.kahaniApp,
          code: ep.appCode,
          link: ShareService.displayLink(ShareService.linkFor(ep)),
        ),
      ),
    );
    final toggle = !hasClip
        ? null
        : KSegmented(
            labels: [s.clip15s, s.poster],
            index: _media == ShareMedia.poster ? 1 : 0,
            onChanged: (i) => setState(() => _media = i == 1 ? ShareMedia.poster : ShareMedia.clip),
          );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.shareThisStory,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: KText.forText(KText.title.copyWith(color: c.ink), s.shareThisStory),
                ),
              ),
              const SizedBox(width: 12),
              KIconButton(
                icon: Icons.close_rounded,
                filled: true,
                size: 40,
                iconSize: 20,
                semanticLabel: s.close,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, box) {
              // The caption sits beside the preview, or under it on narrow
              // phones and at large text.
              final stacked = MediaQuery.textScalerOf(context).scale(100) >= 115 || box.maxWidth < 324;
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(child: preview),
                    if (toggle != null) ...[const SizedBox(height: 12), toggle],
                    const SizedBox(height: 14),
                    SizedBox(height: 132, child: _captionField(s, c)),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _PreviewCard.width,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        preview,
                        if (toggle != null) ...[const SizedBox(height: 10), toggle],
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: SizedBox(height: _PreviewCard.height, child: _captionField(s, c)),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, box) {
              const gap = 6.0;
              final d = math.min(64.0, (box.maxWidth - gap * 4) / 5);
              final targets = <Widget>[
                _Target(
                  size: d,
                  label: s.whatsappStatus,
                  background: KAccent.shareGreen,
                  busy: _busy == ShareTarget.whatsappStatus,
                  onTap: () => _share(ep, ShareTarget.whatsappStatus),
                  // WhatsApp logo inside a dashed "status" ring.
                  icon: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(size: Size.square(d * 0.66), painter: const _DashedRingPainter(Colors.white)),
                      BrandLogo(ShareBrand.whatsapp, size: d * 0.32),
                    ],
                  ),
                ),
                _Target(
                  size: d,
                  label: s.instagramStory,
                  background: c.surfaceRaised,
                  busy: _busy == ShareTarget.instagramStory,
                  onTap: () => _share(ep, ShareTarget.instagramStory),
                  icon: BrandLogo(ShareBrand.instagram, size: d * 0.4, color: c.ink),
                ),
                _Target(
                  size: d,
                  label: s.whatsappChat,
                  background: c.surfaceRaised,
                  busy: _busy == ShareTarget.whatsappChat,
                  onTap: () => _share(ep, ShareTarget.whatsappChat),
                  icon: BrandLogo(ShareBrand.whatsapp, size: d * 0.4, color: c.ink),
                ),
                _Target(
                  size: d,
                  label: _copied ? s.copied : s.copyLink,
                  background: c.surfaceRaised,
                  busy: _busy == ShareTarget.copyLink,
                  onTap: () => _share(ep, ShareTarget.copyLink),
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      _copied ? Icons.check_rounded : Icons.link_rounded,
                      key: ValueKey(_copied),
                      size: d * 0.4,
                      color: _copied ? c.primary : c.ink,
                    ),
                  ),
                ),
                // Any other app (Telegram, SMS, Facebook…) via the system sheet.
                _Target(
                  size: d,
                  label: s.more,
                  background: c.surfaceRaised,
                  busy: _busy == ShareTarget.system,
                  onTap: () => _share(ep, ShareTarget.system),
                  icon: Icon(Icons.more_horiz_rounded, size: d * 0.4, color: c.ink),
                ),
              ];
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < targets.length; i++) ...[
                    if (i > 0) const SizedBox(width: gap),
                    Expanded(
                      child: StaggerIn(index: i, step: KMotion.staggerStep, child: targets[i]),
                    ),
                  ],
                ],
              );
            },
          ),
          AnimatedSize(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: KText.forText(KText.caption.copyWith(color: c.danger), _error!),
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          Text(
            s.linkNote,
            textAlign: TextAlign.center,
            style: KText.forText(
              KText.captionSoft.copyWith(fontSize: 13, height: 18 / 13, color: c.inkMuted),
              s.linkNote,
            ),
          ),
        ],
      ),
    );
  }

  /// "Caption (you can edit)" + the editable caption with the link.
  Widget _captionField(S s, KahaniColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.captionEditable,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: KText.forText(
            KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.inkMuted),
            s.captionEditable,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: TextField(
            controller: _caption,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            keyboardType: TextInputType.multiline,
            cursorColor: c.primary,
            style: KText.forText(KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.ink), _caption.text),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: c.surfaceRaised,
              contentPadding: const EdgeInsets.all(12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(KRadius.md),
                borderSide: BorderSide(color: c.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(KRadius.md),
                borderSide: BorderSide(color: c.primary, width: 1.5),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The preview lands tilted: rotate -5° → 0 and scale .9 → 1 (340 ms
/// overshoot).
class _Entry extends StatelessWidget {
  const _Entry({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: KMotion.overshoot);
    return AnimatedBuilder(
      animation: curved,
      builder: (context, child) => Transform.rotate(
        angle: -5 * math.pi / 180 * (1 - curved.value),
        child: Transform.scale(scale: 0.9 + 0.1 * curved.value, child: child),
      ),
      child: child,
    );
  }
}

/// Shared: the preview flies up and away (translateY -140, rotate 6°, fade).
class _FlyAway extends StatelessWidget {
  const _FlyAway({required this.animation, required this.child});
  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeInCubic);
    return AnimatedBuilder(
      animation: curved,
      builder: (context, child) {
        final t = curved.value;
        if (t == 0) return child!;
        return Transform.translate(
          offset: Offset(0, -140 * t),
          child: Transform.rotate(
            angle: 6 * math.pi / 180 * t,
            child: FadeTransition(opacity: AlwaysStoppedAnimation(1 - t), child: child),
          ),
        );
      },
      child: child,
    );
  }
}

/// The 148x264 Status preview: poster, the title over a top scrim, and an
/// end-card plate ("WATCH PART 2 ON", "Kahani app", the reel-code ticket and
/// the link). Fixed colours: it is exported as the poster, so it looks the
/// same in light and dark themes.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.boundaryKey,
    required this.poster,
    required this.title,
    required this.cta,
    required this.app,
    required this.code,
    required this.link,
  });

  static const width = 148.0;
  static const height = 264.0;

  final GlobalKey boundaryKey;
  final String poster;
  final String title;
  final String cta;
  final String app;
  final String code;
  final String link;

  @override
  Widget build(BuildContext context) {
    final saffron = KahaniColors.dark.primary;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: KShadows.art()),
      child: RepaintBoundary(
        key: boundaryKey,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: MediaQuery.withNoTextScaling(
            child: Stack(
              fit: StackFit.expand,
              children: [
                KImage(poster, cacheWidth: 720),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.center,
                      colors: [Color(0x99000000), Color(0x00000000)],
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  right: 10,
                  top: 12,
                  child: Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(
                      KText.caption.copyWith(
                        fontSize: 12,
                        height: 16 / 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                      title,
                      minHeight: 1.45,
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    decoration: BoxDecoration(color: const Color(0xE60B0A09), borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // One line, scaled down to fit (sharp at the 1080 px export).
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            cta,
                            maxLines: 1,
                            style: KText.forText(
                              KText.kickerSmall.copyWith(fontSize: 9, height: 12 / 9, letterSpacing: 1, color: saffron),
                              cta,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          app,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KText.forText(
                            KText.bodyStrong.copyWith(
                              fontSize: 15,
                              height: 20 / 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                            app,
                          ),
                        ),
                        if (code.isNotEmpty) ...[const SizedBox(height: 6), CodeTicket(code, onDark: true)],
                        // The full link, never cut: viewers of the Status image type it.
                        // No link in this build (no SHARE_BASE_URL / store page): the code alone.
                        if (link.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              link,
                              maxLines: 1,
                              style: KText.label.copyWith(
                                fontSize: 9,
                                height: 12 / 9,
                                letterSpacing: 0,
                                fontWeight: FontWeight.w500,
                                color: const Color(0xB3FFFFFF),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A round share target ([size], 64 dp at most) with a label under it.
class _Target extends StatefulWidget {
  const _Target({
    required this.size,
    required this.label,
    required this.background,
    required this.icon,
    required this.busy,
    required this.onTap,
  });

  final double size;
  final String label;
  final Color background;
  final Widget icon;
  final bool busy;
  final VoidCallback onTap;

  @override
  State<_Target> createState() => _TargetState();
}

/// The text scaler for a share label: the viewer's own, shrunk only as far
/// as needed so no single word (e.g. "WhatsApp" at 1.3x) breaks mid-word in a
/// narrow column. Five short labels, so the measuring is cheap.
TextScaler _fitWords(String label, TextStyle style, TextScaler scaler, double maxWidth) {
  if (!maxWidth.isFinite) return scaler;
  var widest = 0.0;
  for (final word in label.split(' ')) {
    final tp = TextPainter(
      text: TextSpan(text: word, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    if (tp.width > widest) widest = tp.width;
    tp.dispose();
  }
  if (widest <= maxWidth) return scaler;
  final size = style.fontSize ?? 12;
  return TextScaler.linear(scaler.scale(size) / size * (maxWidth / widest) * 0.98);
}

class _TargetState extends State<_Target> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Target old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.busy && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.busy && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final raised = widget.background == c.surfaceRaised;
    return Pressable(
      onTap: widget.busy ? null : widget.onTap,
      semanticLabel: widget.label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: KSize.tapTarget),
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0.5).animate(_pulse),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  color: widget.background,
                  shape: BoxShape.circle,
                  border: raised ? Border.all(color: c.border) : null,
                ),
                alignment: Alignment.center,
                child: widget.icon,
              ),
              const SizedBox(height: 6),
              LayoutBuilder(
                builder: (context, box) {
                  final style = KText.forText(
                    KText.caption.copyWith(fontWeight: FontWeight.w600, color: c.ink),
                    widget.label,
                    minHeight: 1.4,
                  );
                  // The label rolls up when it changes ("Copy link" → "Copied").
                  return AnimatedSwitcher(
                    duration: KMotion.micro,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                        position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(a),
                        child: child,
                      ),
                    ),
                    child: Text(
                      widget.label,
                      key: ValueKey(widget.label),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      textScaler: _fitWords(widget.label, style, MediaQuery.textScalerOf(context), box.maxWidth),
                      style: style,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// WhatsApp Status glyph: a dashed ring.
class _DashedRingPainter extends CustomPainter {
  const _DashedRingPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 2);
    const dashes = 8;
    const sweep = 2 * math.pi / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep - math.pi / 2 + sweep * 0.2, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedRingPainter old) => old.color != color;
}
