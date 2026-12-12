import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../app/shell.dart';
import '../../design/widgets/widgets.dart';
import '../../design/widgets/poster_atmosphere.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/video_pool.dart';
import '../../state/access.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';
import '../../state/user_prefs.dart';

/// Screen 16 · Arrived from an Instagram reel / share link: THE JUMP.
///
/// Follows the theme (paper by default). The poster is full-bleed from the
/// first frame and melts into the page; the story thread draws Part 1 (on
/// Instagram) → Part 2 (now) → Part 3; the giant part numeral rolls 1 → 2;
/// Part 2 starts loading at once and the gradient Play button pops the
/// moment it is ready. Below: the next parts already here.
class FromInstaScreen extends StatelessWidget {
  const FromInstaScreen({super.key, required this.episodeId});

  final String episodeId;

  static void _close(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      AppNav.switchTab(context, AppTab.home);
    }
  }

  static void _home(BuildContext context) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    AppNav.switchTab(context, AppTab.home);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final catalog = context.watch<Catalog>();
    final ep = catalog.episodeById(episodeId) ?? catalog.byCode(episodeId);

    final Widget body;
    if (ep != null) {
      body = _Content(key: ValueKey(ep.id), episode: ep, onClose: () => _close(context));
    } else if (!catalog.isReady || catalog.loading) {
      // Still loading (or refreshing a stale cache that predates this link).
      body = _Skeleton(onClose: () => _close(context));
    } else {
      body = _NotFound(onClose: () => _close(context), onHome: () => _home(context));
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: c.bg,
        body: Stack(
          children: [
            // Tablets / foldables: a centred phone-width column.
            Positioned.fill(
              child: KContentWidth(
                child: AnimatedSwitcher(duration: KMotion.base, child: body),
              ),
            ),
            // Paper grain (skipped on dark).
            const Positioned.fill(child: KGrain()),
          ],
        ),
      ),
    );
  }
}

/// Poster block: 62 % of the screen (mockup 523 of 844).
double _posterHeight(BuildContext context) => (MediaQuery.sizeOf(context).height * 0.62).clamp(300.0, 600.0);

/// The body rises 96 dp into the poster's faded foot.
const double _overlap = 96;

class _Content extends StatefulWidget {
  const _Content({super.key, required this.episode, required this.onClose});

  final Episode episode;
  final VoidCallback onClose;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> with TickerProviderStateMixin {
  UserPrefs? _prefs;
  ModalRoute<dynamic>? _route;
  late final VideoPool _pool = context.read<VideoPool>();

  /// This screen started Part 2's controller (and releases it unless the
  /// player took it over).
  bool _ownsPreload = false;
  bool _handedOff = false;

  /// Part 2 is buffered and ready: the CTA's slot shows a solid play glyph.
  bool _ready = false;

  /// The loading arc gave up waiting (slow network): play glyph, no pop.
  bool _settled = false;

  /// One 6 s ticker instead of a Timer (tests never end with one pending).
  late final AnimationController _patience = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  @override
  void initState() {
    super.initState();
    final ep = widget.episode;
    final access = context.read<AccessController>();
    if (!access.canPlay(ep)) {
      // Locked: the player opens the unlock sheet. Nothing to load.
      _settled = true;
      return;
    }
    if (_pool.isInitialized(ep.id)) {
      _ready = true;
      return;
    }
    _ownsPreload = _pool.peek(ep.id) == null;
    _pool.preloadEpisode(ep, startAt: context.read<UserPrefs>().positionOf(ep.id));
    _pool.whenReady(ep.id).then((c) {
      if (!mounted) return;
      setState(() {
        if (c != null) {
          _ready = true;
        } else {
          _settled = true;
        }
      });
    });
    _patience.forward().whenCompleteOrCancel(() {
      if (mounted && !_ready) setState(() => _settled = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Same as the Series page: UserPrefs notifies every second while the
    // player (pushed on top for a next part) saves progress. Listen by hand
    // and only rebuild while this page is showing; ModalRoute.of makes us
    // rebuild anyway when the player pops, so the part cards show their
    // state.
    _route = ModalRoute.of(context);
    if (_prefs == null) {
      _prefs = context.read<UserPrefs>();
      _prefs!.addListener(_onPrefs);
    }
  }

  void _onPrefs() {
    if (!mounted) return;
    if (_route?.isCurrent ?? true) setState(() {});
  }

  @override
  void dispose() {
    _prefs?.removeListener(_onPrefs);
    _patience.dispose();
    // Closed without playing: free the decoder we started.
    if (_ownsPreload && !_handedOff) _pool.release(widget.episode.id);
    super.dispose();
  }

  void _play() {
    _handedOff = true;
    AppNav.openPlayer(context, widget.episode.id, replace: true);
  }

  @override
  Widget build(BuildContext context) {
    final episode = widget.episode;
    final s = S.of(context);
    final c = context.colors;
    final l = s.lang;
    final catalog = context.watch<Catalog>();
    final access = context.watch<AccessController>();
    final newViewer = context.select<UserPrefs, bool>((p) => !p.hasHistory);
    final series = catalog.seriesOf(episode);
    final genre = series == null ? null : catalog.genreOfSeries(series);
    final part = episode.partLabelFor(l);
    final n = partNumberOf(episode);
    final allParts = catalog.episodesOf(episode.seriesId);
    final nextParts = allParts.where((e) => e.episodeNumber > episode.episodeNumber).take(5).toList();
    final next = nextParts.isEmpty ? null : nextParts.first;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final playLabel = part.isEmpty ? s.play : s.playPart(part);
    final title = episode.titleFor(l);
    final duration = formatDuration(episode.duration);

    final stops = <ThreadStop>[
      if (n > 1) ThreadStop(label: '${s.partN(n - 1)} · ${s.threadOnInstagram}', state: SpineState.watched),
      ThreadStop(label: '${s.partN(n)} · ${s.threadNow}', state: SpineState.current),
      if (next != null) ThreadStop(label: s.partN(partNumberOf(next)), state: _stateOf(access, next)),
    ];

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      padding: EdgeInsets.only(bottom: 28 + bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Poster(episode: episode, onPlay: _play, onClose: widget.onClose),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StoryThread(
                  onDark: !c.isLight,
                  stops: stops,
                  semanticsLabel: [
                    if (n > 1) s.watchedPart1,
                    '${s.partN(n)} · ${s.threadNow}',
                    if (next != null) s.partN(partNumberOf(next)),
                  ].join('. '),
                ),
                const SizedBox(height: 14),
                Semantics(
                  container: true,
                  label: s.dotJoin([
                    s.titleWithPart(title, part),
                    genre?.titleFor(l) ?? '',
                    duration,
                    if (episode.hasCode) s.appCode(episode.appCode),
                  ]),
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          PartNumeral(
                            number: n,
                            size: PartNumeralSize.hero,
                            rollFrom: n > 1 ? n - 1 : null,
                            rollDelay: const Duration(milliseconds: 220),
                            color: c.ink,
                            kickerColor: c.inkMuted,
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: KDisplayText(title, style: KText.marquee.copyWith(color: c.ink)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Flexible(
                            child: KStarLine([
                              genre?.titleFor(l) ?? '',
                              duration,
                            ], style: KText.caption.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted)),
                          ),
                          if (episode.hasCode) ...[
                            const SizedBox(width: 12),
                            CodeTicket(episode.appCode, size: CodeTicketSize.medium),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                _PlayPartButton(label: playLabel, ready: _ready, settled: _settled, onTap: _play),
                if (newViewer) ...[
                  const SizedBox(height: 12),
                  Text(
                    s.skipSetupNote,
                    textAlign: TextAlign.center,
                    style: KText.captionSoft.copyWith(color: c.inkMuted),
                  ),
                ],
                if (series != null && nextParts.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  _MoreHeader(
                    title: s.partsAlreadyHere(partNumberOf(nextParts.first), partNumberOf(nextParts.last)),
                    action: s.fullSeries,
                    onAction: () => AppNav.openSeries(context, series.id),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: _PartCard.height,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      // Art shadows fall outside the cards.
                      clipBehavior: Clip.none,
                      padding: EdgeInsets.zero,
                      itemExtent: _PartCard.width + 12,
                      itemCount: nextParts.length,
                      itemBuilder: (context, i) => Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: StaggerIn(
                          index: i,
                          onceKey: 'insta-more-${episode.id}',
                          child: _PartCard(episode: nextParts[i]),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

SpineState _stateOf(AccessController access, Episode e) => switch (access.gate(e)) {
  Gate.open => SpineState.open,
  Gate.adOrPremium => SpineState.ad,
  Gate.premiumOnly => SpineState.premium,
  Gate.hidden => SpineState.upcoming,
};

/// The full-bleed poster (in the first frame: asset or cached), pushing in
/// 1.08 → 1.0 once the route has landed, fading into the page at its foot.
/// Close (black 40 % disc) and the white "From Instagram" pill sit on top.
class _Poster extends StatefulWidget {
  const _Poster({required this.episode, required this.onPlay, required this.onClose});

  final Episode episode;

  /// The poster is the biggest target on the page: tapping it plays.
  final VoidCallback onPlay;
  final VoidCallback onClose;

  @override
  State<_Poster> createState() => _PosterState();
}

class _PosterState extends State<_Poster> with SingleTickerProviderStateMixin {
  late final AnimationController _push = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  Animation<double>? _routeAnim;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!KPerf.ambient(context)) {
      _push.value = 1;
      return;
    }
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _push.forward();
    } else {
      _routeAnim = anim..addStatusListener(_onRoute);
    }
  }

  void _onRoute(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _routeAnim?.removeStatusListener(_onRoute);
    _routeAnim = null;
    if (mounted) _push.forward();
  }

  @override
  void dispose() {
    _routeAnim?.removeStatusListener(_onRoute);
    _push.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final top = MediaQuery.paddingOf(context).top;
    final h = _posterHeight(context);
    final width = math.min(MediaQuery.sizeOf(context).width, KContentWidth.maxWidth);
    final scale = CurvedAnimation(parent: _push, curve: KMotion.emphasized);
    return SizedBox(
      height: h - _overlap,
      child: Stack(
        // The faded foot runs on under the body (which paints on top).
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: h,
            child: ExcludeSemantics(
              child: Pressable(
                onTap: widget.onPlay,
                scale: 0.99,
                button: false,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 2 dp short of the fade's end: no anti-aliased seam at the foot.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      bottom: 2,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: c.surface),
                          Hero(
                            tag: HeroTags.episode(widget.episode.id),
                            child: ClipRect(
                              child: AnimatedBuilder(
                                animation: scale,
                                builder: (context, child) => _push.value >= 1
                                    ? child!
                                    : Transform.scale(scale: 1.08 - 0.08 * scale.value, child: child),
                                child: KImage(
                                  widget.episode.poster,
                                  seed: widget.episode.id,
                                  alignment: const Alignment(0, -0.4),
                                  placeholderColor: c.surface,
                                  cacheWidth: KImage.cacheWidthFor(context, width),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PosterAtmosphere(genre: context.read<Catalog>().seriesOf(widget.episode)?.genre ?? ""),
                    // Top scrim behind the close button and the Instagram pill.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: top + 110,
                      child: const DecoratedBox(decoration: BoxDecoration(gradient: KScrim.top)),
                    ),
                    // The poster melts into the page (no hard edge).
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: h * 0.52 + 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [c.bg.withAlpha(0), c.bg.withAlpha(0x8C), c.bg.withAlpha(0xE6), c.bg],
                            stops: const [0, 0.32, 0.55, 0.76],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: top + 4,
            left: 12,
            right: 16,
            child: Row(
              children: [
                _CloseButton(onTap: widget.onClose),
                const Spacer(),
                const _FromInstagramPill(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      semanticLabel: S.of(context).close,
      child: Container(
        width: KSize.tapTarget,
        height: KSize.tapTarget,
        decoration: const BoxDecoration(color: Color(0x66000000), shape: BoxShape.circle),
        alignment: Alignment.center,
        child: const Icon(Icons.close_rounded, size: 24, color: Colors.white),
      ),
    );
  }
}

/// White pill, monochrome Instagram glyph + "From Instagram" (no gradient).
class _FromInstagramPill extends StatelessWidget {
  const _FromInstagramPill();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    const ink = Color(0xFF17130F);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.only(left: 13, right: 16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(KRadius.full)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandLogo(ShareBrand.instagram, size: 16, color: ink),
            const SizedBox(width: 8),
            Text(
              s.fromInstagram,
              maxLines: 1,
              style: KText.caption.copyWith(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w600, color: ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// THE play CTA (56 dp gradient pill, "Play Part 2"). Its 28 dp leading
/// slot shows a turning ember arc while Part 2 loads, then a solid play
/// glyph; the button pops 1 → 1.08 → 1 the moment it is ready (light
/// haptic). One sheen after 4 s if the viewer has not tapped yet. The label
/// never changes width; screen readers hear "Getting it ready" → "Ready".
class _PlayPartButton extends StatefulWidget {
  const _PlayPartButton({required this.label, required this.ready, required this.settled, required this.onTap});

  final String label;
  final bool ready;

  /// Not ready, but no longer waiting (locked part, slow network).
  final bool settled;
  final VoidCallback onTap;

  @override
  State<_PlayPartButton> createState() => _PlayPartButtonState();
}

class _PlayPartButtonState extends State<_PlayPartButton> with TickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 240));
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  static final _popScale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween<double>(begin: 1, end: 1.08).chain(CurveTween(curve: Curves.easeOut)), weight: 45),
    TweenSequenceItem(
      tween: Tween<double>(begin: 1.08, end: 1).chain(CurveTween(curve: KMotion.overshoot)),
      weight: 55,
    ),
  ]);

  bool get _waiting => !widget.ready && !widget.settled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSpin();
  }

  @override
  void didUpdateWidget(_PlayPartButton old) {
    super.didUpdateWidget(old);
    _syncSpin();
    if (widget.ready && !old.ready) {
      KHaptics.light();
      if (!context.reduceMotion) _pop.forward(from: 0);
    }
  }

  void _syncSpin() {
    if (_waiting && !context.reduceMotion) {
      if (!_spin.isAnimating) _spin.repeat();
    } else if (_spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final slot = SizedBox.square(
      dimension: 28,
      child: AnimatedSwitcher(
        duration: KMotion.micro,
        child: _waiting
            ? RotationTransition(
                key: const ValueKey('arc'),
                turns: _spin,
                child: const CustomPaint(size: Size.square(24), painter: _ArcPainter()),
              )
            : const Icon(Icons.play_arrow_rounded, key: ValueKey('play'), size: 26, color: KAccent.onPlay),
      ),
    );
    Widget button = KButton(
      label: widget.label,
      variant: KButtonVariant.play,
      height: KSize.ctaHeight,
      leading: slot,
      onTap: widget.onTap,
    );
    button = Sheen(
      borderRadius: BorderRadius.circular(KRadius.full),
      firstDelay: const Duration(seconds: 4),
      maxRuns: 1,
      child: button,
    );
    return Semantics(
      value: widget.ready ? s.readyToPlay : (_waiting ? s.gettingReady : null),
      child: AnimatedBuilder(
        animation: _pop,
        builder: (context, child) =>
            _pop.isAnimating ? Transform.scale(scale: _popScale.transform(_pop.value), child: child) : child!,
        child: button,
      ),
    );
  }
}

/// The loading arc: a dark ring track with a short dark arc (on the
/// gradient), turned by a RotationTransition (no repaint).
class _ArcPainter extends CustomPainter {
  const _ArcPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 2.5);
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = const Color(0x331B1712)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 0.55,
      false,
      Paint()
        ..color = KAccent.onPlay
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) => false;
}

/// "Parts 3–5 are already here" + the "Full series" link (48 dp target).
class _MoreHeader extends StatelessWidget {
  const _MoreHeader({required this.title, required this.action, required this.onAction});

  final String title;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: KText.forText(KText.heading.copyWith(color: c.ink), title),
            ),
          ),
        ),
        Pressable(
          onTap: onAction,
          semanticLabel: action,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: KSize.tapTarget, minHeight: KSize.tapTarget),
            child: Padding(
              padding: const EdgeInsets.only(left: KSpace.s3),
              child: Align(
                alignment: Alignment.centerRight,
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  action,
                  maxLines: 1,
                  style: KText.caption.copyWith(
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w600,
                    color: c.primary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A next part already in the app: 112×196 poster, veiled with a lock when
/// locked, "PART 3" + its state at the foot. Tap → the player (which opens
/// the unlock sheet for a locked part).
class _PartCard extends StatelessWidget {
  const _PartCard({required this.episode});

  final Episode episode;

  static const width = 112.0;
  static const height = 196.0;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final access = context.read<AccessController>();
    final prefs = context.read<UserPrefs>();
    final gate = access.gate(episode);
    final locked = gate != Gate.open;
    final premium = gate == Gate.premiumOnly || gate == Gate.hidden;
    final n = partNumberOf(episode);
    final String state;
    if (prefs.isCompleted(episode.id)) {
      state = s.watched;
    } else {
      state = switch (gate) {
        Gate.open => episode.access == EpisodeAccess.free && !access.isExclusive(episode) ? s.free : s.readyToPlay,
        Gate.adOrPremium => s.oneAdUnlocks(
          access.adBatch(episode).where((e) => access.gate(e) == Gate.adOrPremium).length.clamp(1, 99),
        ),
        Gate.premiumOnly || Gate.hidden => s.premiumOnlyLabel,
      };
    }
    final progress = prefs.progressFraction(episode.id, episode.durationSec);
    const radius = BorderRadius.all(Radius.circular(KRadius.lg));
    final card = RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              VeilReveal(
                locked: locked,
                premium: premium,
                lockSize: 22,
                child: KImage(episode.poster, seed: episode.id, cacheWidth: KImage.cacheWidthFor(context, width)),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(gradient: KScrim.bottom),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(10, 36, 10, progress > 0 ? 14 : 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.partN(n).toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: KText.forText(KText.kicker.copyWith(color: Colors.white), s.partN(n)),
                        ),
                        Text(
                          state,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: KText.forText(
                            KText.caption.copyWith(
                              color: premium ? KAccent.goldOnBlack : Colors.white.withValues(alpha: 0.88),
                            ),
                            state,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (progress > 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: EmberProgress(value: progress, height: 3, radius: 0, onVideo: true),
                ),
            ],
          ),
        ),
      ),
    );
    return ArtShadow(
      source: episode.poster,
      borderRadius: radius,
      depth: 0.8,
      child: Pressable(
        onTap: () => AppNav.openPlayer(context, episode.id),
        scale: KMotion.cardPressScale,
        semanticLabel: [s.partTitle(s.partN(n), episode.titleFor(s.lang)), state, if (locked) s.lockedLabel].join(', '),
        child: card,
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Shimmer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Skeleton(height: _posterHeight(context) - _overlap, radius: 0),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Skeleton.line(width: 260, height: 14),
                    SizedBox(height: 22),
                    Row(
                      children: [
                        Skeleton(width: 44, height: 72, radius: 10),
                        SizedBox(width: 18),
                        Skeleton.line(width: 180, height: 26),
                      ],
                    ),
                    SizedBox(height: 22),
                    Skeleton(height: KSize.ctaHeight, radius: KRadius.full),
                  ],
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: top + 4,
          left: 12,
          child: _CloseButton(onTap: onClose),
        ),
      ],
    );
  }
}

class _NotFound extends StatelessWidget {
  const _NotFound({required this.onClose, required this.onHome});
  final VoidCallback onClose;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return Stack(
      children: [
        Center(
          child: KEmptyState(
            icon: Icons.movie_filter_outlined,
            illustration: const KahaniLogo(height: 56),
            message: s.episodeNotFound,
            actionLabel: s.tabHome,
            actionIcon: Icons.home_rounded,
            onAction: onHome,
          ),
        ),
        Positioned(
          top: top + 4,
          left: 12,
          child: _CloseButton(onTap: onClose),
        ),
      ],
    );
  }
}
