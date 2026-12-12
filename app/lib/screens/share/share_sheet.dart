// Screen 17 — Share sheet (design `Share`).
//
// Status preview card (rendered to a PNG when "Poster" is picked), editable
// caption with the episode link, 15s clip / Poster choice, and targets:
// WhatsApp Status, Instagram Story, WhatsApp chat, Copy link, More.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/share_service.dart';
import '../../state/catalog.dart';

/// Shows the share sheet (screen 17) for an episode.
Future<void> showShareSheet(BuildContext context, {required String episodeId}) =>
    showKSheet<void>(context, builder: (_) => ShareSheet(episodeId: episodeId));

class ShareSheet extends StatefulWidget {
  const ShareSheet({super.key, required this.episodeId});

  final String episodeId;

  @override
  State<ShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<ShareSheet> {
  final _posterKey = GlobalKey();
  final _caption = TextEditingController();
  bool _captionReady = false;
  ShareMedia _media = ShareMedia.clip;
  ShareTarget? _busy;
  bool _copied = false;
  String? _error;
  Timer? _copiedTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
    super.dispose();
  }

  /// The caption as typed, with the link added back if the viewer removed it.
  String _captionText(Uri link) {
    final text = _caption.text.trim();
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
    final caption = _captionText(link);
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
    switch (outcome) {
      case ShareOutcome.shared:
        Navigator.of(context).maybePop();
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
    final dark = Theme.of(context).brightness == Brightness.dark;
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: KText.title.copyWith(fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
              const SizedBox(width: 12),
              KIconButton(
                icon: Icons.close_rounded,
                filled: true,
                size: 36,
                iconSize: 20,
                semanticLabel: s.close,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 210,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PreviewCard(
                  boundaryKey: _posterKey,
                  poster: poster,
                  seed: ep.seriesId,
                  title: ep.titleFor(s.lang),
                  cta: part.isNotEmpty ? s.watchPartOn(part) : s.watchFullOn,
                  app: s.kahaniApp,
                  link: ShareService.displayLink(ShareService.linkFor(ep)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.captionEditable,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: KText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w600, color: c.inkMuted),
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
                          style: KText.body.copyWith(fontSize: 13, height: 19 / 13, color: c.ink),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: c.bg,
                            contentPadding: const EdgeInsets.all(10),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: c.border, width: 1.5),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: c.ink, width: 1.5),
                            ),
                          ),
                        ),
                      ),
                      // Only a real choice is shown: with no clip the poster
                      // is used and the caption gets the space.
                      if (hasClip) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _MediaChip(
                              label: s.clip15s,
                              selected: _media == ShareMedia.clip,
                              onTap: () => setState(() => _media = ShareMedia.clip),
                            ),
                            _MediaChip(
                              label: s.poster,
                              selected: _media == ShareMedia.poster,
                              onTap: () => setState(() => _media = ShareMedia.poster),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Target(
                  label: s.whatsappStatus,
                  background: KAccent.shareGreen,
                  busy: _busy == ShareTarget.whatsappStatus,
                  onTap: () => _share(ep, ShareTarget.whatsappStatus),
                  icon: const CustomPaint(size: Size.square(24), painter: _DashedRingPainter(Colors.white)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _Target(
                  label: s.instagramStory,
                  background: const Color(0xFFC13584),
                  busy: _busy == ShareTarget.instagramStory,
                  onTap: () => _share(ep, ShareTarget.instagramStory),
                  icon: const CustomPaint(size: Size.square(22), painter: _InstagramPainter(Colors.white)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _Target(
                  label: s.whatsappChat,
                  background: dark ? const Color(0xFF15301F) : const Color(0xFFE3F5EA),
                  busy: _busy == ShareTarget.whatsappChat,
                  onTap: () => _share(ep, ShareTarget.whatsappChat),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 22, color: KAccent.shareGreen),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _Target(
                  label: _copied ? s.linkCopied : s.copyLink,
                  background: c.surface,
                  busy: _busy == ShareTarget.copyLink,
                  onTap: () => _share(ep, ShareTarget.copyLink),
                  icon: AnimatedSwitcher(
                    duration: KMotion.base,
                    transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                    child: Icon(
                      _copied ? Icons.check_rounded : Icons.link_rounded,
                      key: ValueKey(_copied),
                      size: 24,
                      color: _copied ? c.primary : c.ink,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              // Any other app (Telegram, SMS, Facebook…) via the system sheet.
              Expanded(
                child: _Target(
                  label: s.more,
                  background: c.surface,
                  busy: _busy == ShareTarget.system,
                  onTap: () => _share(ep, ShareTarget.system),
                  icon: Icon(Icons.more_horiz_rounded, size: 24, color: c.ink),
                ),
              ),
            ],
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
                      style: KText.caption.copyWith(color: c.danger),
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          Text(
            s.linkNote,
            textAlign: TextAlign.center,
            style: KText.caption.copyWith(
              fontSize: 12,
              height: 18 / 12,
              fontWeight: FontWeight.w400,
              color: c.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// The 118x210 status preview. Fixed colours: it is exported as the poster,
/// so it looks the same in light and dark themes.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.boundaryKey,
    required this.poster,
    required this.seed,
    required this.title,
    required this.cta,
    required this.app,
    required this.link,
  });

  final GlobalKey boundaryKey;
  final String poster;
  final String seed;
  final String title;
  final String cta;
  final String app;
  final String link;

  static const _saffron = KAccent.saffron;
  static const _ink = Color(0xFF111113);
  static const _muted = Color(0xFF6B6B70);

  @override
  Widget build(BuildContext context) {
    final base = KText.label.copyWith(letterSpacing: 0);
    return Container(
      width: 118,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(KRadius.md),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 4))],
      ),
      child: RepaintBoundary(
        key: boundaryKey,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.md),
          child: MediaQuery.withNoTextScaling(
            child: Stack(
              fit: StackFit.expand,
              children: [
                KImage(poster, seed: seed),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.center,
                      colors: [Color(0x73000000), Color(0x00000000)],
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.center,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0x8C000000)],
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  top: 10,
                  child: Text(
                    title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: base.copyWith(
                      fontSize: 10,
                      height: 13 / 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // One line, scaled down to fit (sharp at the 1080 px export).
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            cta,
                            maxLines: 1,
                            textAlign: TextAlign.center,
                            style: base.copyWith(
                              fontSize: 9,
                              height: 12 / 9,
                              fontWeight: FontWeight.w700,
                              color: _saffron,
                            ),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          app,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: base.copyWith(fontSize: 11, height: 14 / 11, fontWeight: FontWeight.w700, color: _ink),
                        ),
                        const SizedBox(height: 1),
                        // The full link, never cut: viewers of the Status image type it.
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            link,
                            maxLines: 1,
                            style: base.copyWith(
                              fontSize: 8,
                              height: 11 / 8,
                              fontWeight: FontWeight.w400,
                              color: _muted,
                            ),
                          ),
                        ),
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

/// "15s clip" / "Poster" pill. Selected = ink fill.
class _MediaChip extends StatelessWidget {
  const _MediaChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: AnimatedContainer(
          duration: KMotion.base,
          curve: KMotion.easeOut,
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? c.ink : c.surface,
            borderRadius: BorderRadius.circular(KRadius.full),
          ),
          child: Text(
            label,
            maxLines: 1,
            style: KText.caption.copyWith(
              fontSize: 12,
              height: 16 / 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? c.bg : c.ink,
            ),
          ),
        ),
      ),
    );
  }
}

/// Round 52 px target with a label under it.
class _Target extends StatefulWidget {
  const _Target({
    required this.label,
    required this.background,
    required this.icon,
    required this.busy,
    required this.onTap,
  });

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
    return Pressable(
      onTap: widget.busy ? null : widget.onTap,
      semanticLabel: widget.label,
      child: FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.5).animate(_pulse),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: widget.background, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: widget.icon,
            ),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (context, box) {
                final style = KText.label.copyWith(letterSpacing: 0, fontWeight: FontWeight.w600, color: c.ink);
                return Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  textScaler: _fitWords(widget.label, style, MediaQuery.textScalerOf(context), box.maxWidth),
                  style: style,
                );
              },
            ),
          ],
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

/// Instagram-style camera glyph: rounded square, lens, dot.
class _InstagramPainter extends CustomPainter {
  const _InstagramPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(1, 1, w - 2, w - 2), Radius.circular(w * 0.28)), stroke);
    canvas.drawCircle(Offset(w / 2, w / 2), w * 0.22, stroke);
    canvas.drawCircle(Offset(w * 0.76, w * 0.24), w * 0.06, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_InstagramPainter old) => old.color != color;
}
