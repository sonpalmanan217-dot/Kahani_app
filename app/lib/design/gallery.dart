/// Design-system gallery (QA only: `?screen=gallery`, `&theme=dark`): every
/// Jump Cut building block on one scrolling page, with long English and
/// long Devanagari titles, so screen teams and reviewers can see them
/// together. Not reachable in normal builds.
library;

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../l10n/strings.dart';
import 'widgets/widgets.dart';

class DesignGallery extends StatefulWidget {
  const DesignGallery({super.key});

  @override
  State<DesignGallery> createState() => _DesignGalleryState();
}

class _DesignGalleryState extends State<DesignGallery> with SingleTickerProviderStateMixin {
  late final AnimationController _ring = AnimationController(vsync: this, value: 0.62);
  int _seg = 0;
  bool _locked = true;
  int _n = 2;

  static const _art1 = 'asset:assets/art/ep_mahabharat_untold_b.webp';
  static const _art2 = 'asset:assets/art/ep_monsoon_letters_b.webp';
  static const _art3 = 'asset:assets/art/series_last_train.webp';
  static const _hiTitle = 'द्रौपदी का सवाल: पूरी सभा चुप क्यों रही?';
  static const _enTitle = 'Draupadi Challenges the Court of Hastinapur';

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  Widget _label(String t) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(KSpace.gutter, KSpace.s6, KSpace.gutter, KSpace.s2),
      child: Text(t.toUpperCase(), style: KText.kicker.copyWith(color: c.primary)),
    );
  }

  Widget _part2Card(String art, String title, String code) => ArtShadow(
    source: art,
    borderRadius: BorderRadius.circular(KRadius.lg),
    child: SizedBox(
      width: 132,
      height: 232,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KRadius.lg),
        child: Stack(
          fit: StackFit.expand,
          children: [
            KImage(art, cacheWidth: KImage.cacheWidthFor(context, 132)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x73000000), Color(0x00000000), Color(0x00000000), Color(0xBF000000)],
                  stops: [0, 0.42, 0.5, 1],
                ),
              ),
            ),
            const Positioned(left: 10, top: 10, child: PartNumeral(number: 2, shadow: true)),
            Positioned(
              top: 10,
              right: 10,
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Color(0x8C000000), shape: BoxShape.circle),
                child: const BrandLogo(ShareBrand.instagram, size: 14),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: KText.forText(KText.bodyStrong.copyWith(height: 20 / 15, color: Colors.white), title),
                  ),
                  const SizedBox(height: 8),
                  CodeTicket(code, onDark: true),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = S.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 8, bottom: 48),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                child: Row(
                  children: [
                    const KahaniLogo(height: 28),
                    const SizedBox(width: 8),
                    Text(s.appName, style: KText.title.copyWith(fontSize: 22, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    StreakBadge(label: s.streakDays(3), count: 3, onTap: () {}),
                    const SizedBox(width: 8),
                    PremiumPill(label: s.premium, onTap: () {}),
                  ],
                ),
              ),
              _label('Section headers'),
              SectionHeader(title: s.continueWatching, caption: s.wherePaused),
              const SizedBox(height: 8),
              SectionHeader(title: s.fromInstagramRow, actionLabel: s.seeAll, onAction: () {}),
              SectionHeader(title: 'पौराणिक कहानियाँ आपके लिए', actionLabel: s.seeAll, onAction: () {}),
              _label('Resume card'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                child: Column(
                  children: [
                    ResumeCard(
                      image: 'asset:assets/art/series_mahabharat_untold.webp',
                      eyebrow: 'MAHABHARAT UNTOLD',
                      title: 'Part 3 · The Final Wager',
                      meta: s.dotJoin([s.epShort(3), s.timeLeft(const Duration(seconds: 72))]),
                      progress: 0.33,
                      playLabel: s.play,
                      onTap: () {},
                    ),
                    const SizedBox(height: 12),
                    ResumeCard(
                      image: _art2,
                      eyebrow: 'बारिश की चिट्ठियाँ',
                      title: _hiTitle,
                      meta: s.dotJoin([s.epShort(12), s.timeLeft(const Duration(seconds: 40))]),
                      progress: 0.8,
                      playLabel: s.play,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
              _label('Part 2 cards (art shadow, numeral, ticket)'),
              SizedBox(
                height: 276,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  // Art shadows fall below the cards: give them room, no clip.
                  clipBehavior: Clip.none,
                  padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                  children: [
                    Align(alignment: Alignment.topCenter, child: _part2Card(_art1, "Shakuni's Dice", 'K482')),
                    const SizedBox(width: 12),
                    Align(alignment: Alignment.topCenter, child: _part2Card(_art2, _hiTitle, 'K475')),
                    const SizedBox(width: 12),
                    Align(alignment: Alignment.topCenter, child: _part2Card(_art3, _enTitle, 'K479')),
                  ],
                ),
              ),
              _label('Display text (Rozha, clamped, Devanagari-aware)'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KDisplayText(_enTitle, style: KText.marquee.copyWith(color: c.ink)),
                    const SizedBox(height: 8),
                    KDisplayText(_hiTitle, style: KText.marquee.copyWith(color: c.ink)),
                    const SizedBox(height: 8),
                    KStarLine(['THE LAST LOCAL', 'EP 3'], style: KText.kicker.copyWith(color: c.inkMuted)),
                    KStarLine([
                      'Mythology',
                      '1:52',
                      'Watched on Instagram',
                    ], style: KText.caption.copyWith(color: c.inkMuted)),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        PartNumeral(number: _n, size: PartNumeralSize.hero, color: c.ink, kickerColor: c.inkMuted),
                        const SizedBox(width: 18),
                        Expanded(
                          child: KDisplayText("Shakuni's Dice", style: KText.marquee.copyWith(color: c.ink)),
                        ),
                        KButton(label: '+1', expand: false, minWidth: 48, onTap: () => setState(() => _n++)),
                      ],
                    ),
                  ],
                ),
              ),
              _label('Story thread + spine'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: StoryThread(
                  onDark: false,
                  stops: [
                    ThreadStop(label: '${s.partN(1)} · ${s.threadOnInstagram}', state: SpineState.watched),
                    ThreadStop(label: '${s.partN(2)} · ${s.threadNow}', state: SpineState.current),
                    ThreadStop(label: s.partN(3), state: SpineState.ad),
                    ThreadStop(label: s.partN(4), state: SpineState.ad),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (final (i, st) in [
                SpineState.watched,
                SpineState.current,
                SpineState.ad,
                SpineState.premium,
                SpineState.upcoming,
              ].indexed)
                SizedBox(
                  height: 64,
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      SpineGutter(
                        node: st,
                        above: i == 0 ? SpineLine.none : (i <= 1 ? SpineLine.done : SpineLine.todo),
                        below: i == 4 ? SpineLine.none : (i == 0 ? SpineLine.done : SpineLine.todo),
                      ),
                      const SizedBox(width: 12),
                      Text(st.name, style: KText.bodyStrong.copyWith(color: c.ink)),
                    ],
                  ),
                ),
              _label('Buttons'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                child: Column(
                  children: [
                    KButton(
                      label: s.playPart('Part 2'),
                      variant: KButtonVariant.play,
                      height: KSize.ctaHeight,
                      onTap: () {},
                    ),
                    const SizedBox(height: 10),
                    KButton(label: s.continueEpisode(9), height: KSize.ctaHeight, onTap: () {}),
                    const SizedBox(height: 10),
                    KButton(
                      label: s.startTrial(7),
                      variant: KButtonVariant.gold,
                      height: KSize.ctaHeight,
                      onTap: () {},
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: KButton(label: s.cancel, variant: KButtonVariant.outline, onTap: () {}),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: KButton(label: s.gettingReady, busy: true, onTap: () {}),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        KPlayButton(onTap: () {}, semanticLabel: s.play, glow: true),
                        const SizedBox(width: 24),
                        KPlayButton(onTap: () {}, semanticLabel: s.play, size: 48),
                        const SizedBox(width: 24),
                        const EmberDot(),
                        const SizedBox(width: 24),
                        StreakFlame(size: 32, flickerTrigger: _n),
                        const SizedBox(width: 24),
                        CountdownRing(
                          progress: _ring,
                          child: Text('2', style: KText.countdown.copyWith(color: c.ink)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _label('Controls'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KSegmented(
                      labels: [s.tabSaved, s.tabDownloads, s.tabHistory],
                      index: _seg,
                      onChanged: (i) => setState(() => _seg = i),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        KChip(label: s.forYou, selected: true, onTap: () {}),
                        KChip(label: 'Mythology', onTap: () {}),
                        KBadge(s.todaysPick, tone: KBadgeTone.primary),
                        KBadge(s.appOnlyBadge, tone: KBadgeTone.accent),
                        ExclusiveBadge(s.premiumBadge),
                        const CodeTicket('K482', size: CodeTicketSize.medium),
                        const CodeTicket('K482', matched: true, size: CodeTicketSize.medium),
                      ],
                    ),
                    const SizedBox(height: 16),
                    EmberProgress(value: 0.42, height: 4, trackColor: c.isLight ? const Color(0xFFEFE5D8) : null),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        GestureDetector(
                          onTap: () => setState(() => _locked = !_locked),
                          child: SizedBox(
                            width: 96,
                            height: 140,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: VeilReveal(locked: _locked, child: const KImage(_art1, cacheWidth: 200)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const SizedBox(
                          width: 96,
                          height: 140,
                          child: Thumb(image: _art3, radius: 14, locked: true, lockPremium: true, progress: 0.4),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Shimmer(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Skeleton.card(height: 90),
                                SizedBox(height: 10),
                                Skeleton.line(width: 110),
                                SizedBox(height: 8),
                                Skeleton.line(width: 70, height: 10),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _label('Dark stage (KStage)'),
              KStage(
                child: Builder(
                  builder: (context) {
                    final d = context.colors;
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: KSpace.gutter),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(color: d.bg, borderRadius: BorderRadius.circular(KRadius.lg)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          StoryThread(
                            stops: [
                              ThreadStop(label: s.partN(4), state: SpineState.ad),
                              ThreadStop(label: s.partN(5), state: SpineState.ad),
                              ThreadStop(label: s.partN(6), state: SpineState.ad),
                            ],
                          ),
                          const SizedBox(height: 12),
                          KDisplayText(s.unlockTitle, style: KText.cliff.copyWith(color: d.ink)),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: KButton(label: s.cancel, variant: KButtonVariant.outline, onTap: () {}),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: CountdownBorder(
                                  progress: _ring,
                                  radius: 26,
                                  child: KButton(label: s.playNow, variant: KButtonVariant.video, onTap: () {}),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const EmberProgress(value: 0.6, onVideo: true),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          const Positioned.fill(child: KGrain()),
        ],
      ),
    );
  }
}
