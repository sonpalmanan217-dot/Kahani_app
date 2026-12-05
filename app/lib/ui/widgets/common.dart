import 'dart:ui' show ImageFilter;

import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/ad_service.dart';
import '../../state/catalog_controller.dart';
import '../../state/rules.dart';
import '../art.dart';
import '../strings.dart';
import '../theme.dart';

/// A story's poster: the uploaded thumbnail when there is one,
/// otherwise generated mythic artwork (never a blank box).
class Poster extends StatelessWidget {
  const Poster({super.key, required this.seed, this.url = ''});

  final String seed;
  final String url;

  @override
  Widget build(BuildContext context) {
    final art = MythicArt(seed: seed);
    if (url.isEmpty) return art;
    return Stack(
      fit: StackFit.expand,
      children: [
        art,
        Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
          frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
            opacity: sync || frame != null ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            child: child,
          ),
        ),
      ],
    );
  }
}

/// Shrinks slightly while pressed, so cards feel physical.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, required this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Gold text, used for the wordmark and highlights.
class GoldText extends StatelessWidget {
  const GoldText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (r) => K.goldGradient.createShader(r),
      blendMode: BlendMode.srcIn,
      child: Text(text, style: style),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.subtitle, this.accent = K.gold, this.onMore});

  final String title;
  final String? subtitle;
  final Color accent;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            width: 4,
            height: subtitle == null ? 22 : 40,
            margin: const EdgeInsets.only(right: 12, bottom: 2),
            decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(4)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: K.title(23)),
                if (subtitle != null) Text(subtitle!, style: K.label(13, color: K.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              child: Text(S.seeAll, style: K.label(14, color: K.gold)),
            ),
        ],
      ),
    );
  }
}

/// Small rounded tag, e.g. "जल्दी", "नया", "प्रीमियम".
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = K.gold, this.icon, this.solid = false});

  final String text;
  final Color color;
  final IconData? icon;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final fg = solid ? const Color(0xFF1E1206) : color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: solid ? color : Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(30),
        border: solid ? null : Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 13, color: fg), const SizedBox(width: 4)],
          Text(text, style: K.label(12, color: fg, weight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// "जल्दी" / "प्रीमियम" / "नया" for a story, depending on access.
Widget? accessPill(CatalogController catalog, Episode e) {
  switch (catalog.access(e)) {
    case EpisodeAccess.lockedEarly:
    case EpisodeAccess.openEarly:
      return const Pill(S.early, icon: Icons.bolt_rounded, color: K.saffron, solid: true);
    case EpisodeAccess.lockedPremium:
      return const Pill(S.premium, icon: Icons.workspace_premium_rounded, solid: true);
    case EpisodeAccess.open:
      final fresh = catalog.now.difference(e.publishAt) < const Duration(hours: 24);
      return fresh ? const Pill(S.isNew, color: K.goldLight) : null;
    case EpisodeAccess.hidden:
      return null;
  }
}

/// Thin gold line for "watched so far".
class WatchProgress extends StatelessWidget {
  const WatchProgress({super.key, required this.value, this.height = 3});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: Colors.white.withValues(alpha: 0.18)),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0, 1).toDouble(),
              child: const DecoratedBox(decoration: BoxDecoration(gradient: K.goldGradient)),
            ),
          ],
        ),
      ),
    );
  }
}

class GlassChip extends StatelessWidget {
  const GlassChip({super.key, required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(padding: padding, color: Colors.black.withValues(alpha: 0.35), child: child),
      ),
    );
  }
}

/// Tall 9:16 reel-style card: poster, gradient, title on the art.
class StoryCard extends StatelessWidget {
  const StoryCard({super.key, required this.episode, required this.onTap, this.width = 150, this.progress});

  final Episode episode;
  final VoidCallback onTap;
  final double width;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final pill = accessPill(catalog, episode);
    return Pressable(
      onTap: onTap,
      child: Container(
        width: width,
        height: width * 16 / 9,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(K.radius),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 10))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(K.radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Poster(seed: episode.id, url: episode.posterUrl),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.4, 1],
                    colors: [Colors.transparent, Color(0xF00A0706)],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(K.radius),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
              ),
              if (pill != null) Positioned(top: 10, left: 10, child: pill),
              Positioned(
                top: 10,
                right: 10,
                child: GlassChip(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.play_arrow_rounded, size: 14, color: K.cream),
                      Text(formatDuration(episode.duration), style: K.label(11)),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (episode.episodeNumber != null)
                      Text(
                        '${S.episode} ${episode.episodeNumber}',
                        style: K.label(12, color: K.goldLight, weight: FontWeight.w600),
                      ),
                    Text(episode.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: K.title(17, height: 1.3)),
                    if (progress != null) ...[const SizedBox(height: 8), WatchProgress(value: progress!)],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide row used in series, search and downloads lists.
class StoryRow extends StatelessWidget {
  const StoryRow({super.key, required this.episode, required this.onTap, this.number, this.trailing});

  final Episode episode;
  final VoidCallback onTap;
  final int? number;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogController>();
    final pill = accessPill(catalog, episode);
    final progress = catalog.progressOf(episode);
    final series = catalog.seriesById(episode.seriesId);
    return Pressable(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: K.surface,
          borderRadius: BorderRadius.circular(K.radius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: SizedBox(
                width: 68,
                height: 100,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Poster(seed: episode.id, url: episode.posterUrl),
                    if (number != null)
                      Align(
                        alignment: Alignment.bottomLeft,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(7, 0, 0, 8),
                          child: GoldText('$number', style: const TextStyle(fontFamily: K.display, fontSize: 30, height: 1)),
                        ),
                      ),
                    if (progress > 0)
                      Positioned(left: 6, right: 6, bottom: 5, child: WatchProgress(value: progress, height: 2.5)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pill != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: pill),
                  Text(episode.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: K.title(18)),
                  const SizedBox(height: 3),
                  Text(
                    [if (series != null) series.title, minutesLabel(episode.duration)].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: K.label(13, color: K.muted, weight: FontWeight.w400),
                  ),
                  if (episode.summary.isNotEmpty)
                    Text(
                      episode.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: K.label(13, color: K.faint, weight: FontWeight.w400),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ??
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: K.goldGradient,
                    boxShadow: K.glow(K.gold, blur: 16, opacity: 0.35),
                  ),
                  child: const Icon(Icons.play_arrow_rounded, color: Color(0xFF2A1A06)),
                ),
          ],
        ),
      ),
    );
  }
}

/// Gold pill button.
class GoldButton extends StatelessWidget {
  const GoldButton({super.key, required this.label, required this.onPressed, this.icon = Icons.play_arrow_rounded});

  final String label;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
        decoration: BoxDecoration(
          gradient: K.goldGradient,
          borderRadius: BorderRadius.circular(40),
          boxShadow: K.glow(K.saffron, blur: 24, opacity: 0.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: const Color(0xFF2A1A06), size: 22),
            const SizedBox(width: 6),
            Text(label, style: K.label(16, color: const Color(0xFF2A1A06), weight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}

/// AdMob banner in a deliberate frame labelled "विज्ञापन".
/// Takes no space when no ad loads (Premium, ads off, or no fill).
class AdBanner extends StatefulWidget {
  const AdBanner({super.key});

  /// Screenshots only: draws the frame with a placeholder.
  @visibleForTesting
  static bool previewPlaceholder = false;

  @override
  State<AdBanner> createState() => _AdBannerState();
}

class _AdBannerState extends State<AdBanner> {
  BannerAd? _ad;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ad == null && !_failed && !AdBanner.previewPlaceholder) {
      _ad = context.read<AdService>().createBanner(
        onFailed: () {
          if (mounted) setState(() => _failed = true);
        },
      );
    }
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    final preview = AdBanner.previewPlaceholder;
    if (!preview && (ad == null || _failed)) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 24, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      decoration: BoxDecoration(
        color: K.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        children: [
          Align(alignment: Alignment.centerLeft, child: Text(S.ad, style: K.label(11, color: K.faint))),
          const SizedBox(height: 4),
          SizedBox(
            height: 50,
            width: 320,
            child: preview
                ? DecoratedBox(
                    decoration: BoxDecoration(color: K.surface2, borderRadius: BorderRadius.circular(8)),
                    child: Center(child: Text('AdMob banner 320×50', style: K.label(12, color: K.faint))),
                  )
                : AdWidget(ad: ad!),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message});

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(colors: [K.gold.withValues(alpha: 0.28), Colors.transparent]),
              ),
              child: Icon(icon, size: 56, color: K.gold),
            ),
            const SizedBox(height: 16),
            Text(title, textAlign: TextAlign.center, style: K.title(22)),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: K.label(15, color: K.muted, weight: FontWeight.w400)),
          ],
        ),
      ),
    );
  }
}
