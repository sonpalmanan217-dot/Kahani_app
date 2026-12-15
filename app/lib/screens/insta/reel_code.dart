import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../services/install_handoff.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';

/// "Came from Instagram? Enter the code from the reel": the backup for
/// viewers whose link was lost on the way through the store. A slim row on
/// Interests (setup step 1) and on Home for new viewers; tapping opens
/// [showReelCodeSheet].
class ReelCodePrompt extends StatelessWidget {
  const ReelCodePrompt({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final light = c.isLight;
    if (compact) {
      return Pressable(
        onTap: () => openReelCode(context),
        semanticLabel: '${s.cameFromInstagram} ${s.enterReelCode}',
        child: Container(
          height: KSize.tapTarget,
          padding: const EdgeInsets.only(right: 8),
          child: Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(color: c.primarySoft, shape: const TicketBorder(radius: 9, notch: 3)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Kahani's own code ticket: never the Instagram logo as our UI icon.
                    if (!KContentWidth.tight(context, below: 225)) ...[
                      Icon(Icons.confirmation_number_outlined, size: 16, color: c.primary),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      s.reelCode,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                      style: KText.badge.copyWith(color: c.primary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: '${s.cameFromInstagram} ${s.enterReelCode}',
      excludeSemantics: true,
      child: Pressable(
        scale: 0.98,
        strongHaptic: true,
        onTap: () => openReelCode(context),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          decoration: BoxDecoration(
            color: light ? c.surfaceRaised : c.surface,
            borderRadius: BorderRadius.circular(KRadius.lg),
            border: light ? null : Border.all(color: c.border),
            boxShadow: light ? KShadows.soft : null,
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.primarySoft, borderRadius: BorderRadius.circular(10)),
                child: Icon(Icons.confirmation_number_outlined, size: 18, color: c.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.cameFromInstagram,
                      style: KText.forText(
                        KText.bodyStrong.copyWith(height: 20 / 15, color: c.ink),
                        s.cameFromInstagram,
                      ),
                    ),
                    Text(
                      s.enterReelCode,
                      style: KText.forText(KText.caption.copyWith(color: c.inkMuted), s.enterReelCode),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, size: 22, color: c.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks for the code, then opens that part (FromInsta). During setup this
/// finishes setup, like a link would.
Future<void> openReelCode(BuildContext context) async {
  // The prompt may be rebuilt away while the sheet is up (keyboard): carry on
  // from the root navigator.
  final nav = Navigator.of(context, rootNavigator: true);
  final target = await showReelCodeSheet(context);
  if (target == null || !nav.mounted) return;
  if (target.code != null) {
    await AppNav.openReelCode(nav.context, target.code!);
  } else {
    await AppNav.openLink(nav.context, target);
  }
}

/// Returns a verified catalog target or null. A normal editable field lets
/// the viewer choose Paste without giving the app ambient clipboard access.
Future<LinkTarget?> showReelCodeSheet(BuildContext context) =>
    showKSheet<LinkTarget>(context, builder: (_) => const _ReelCodeSheet());

class _ReelCodeSheet extends StatefulWidget {
  const _ReelCodeSheet();

  @override
  State<_ReelCodeSheet> createState() => _ReelCodeSheetState();
}

class _ReelCodeSheetState extends State<_ReelCodeSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final s = S.of(context);
    final text = _text.text.trim();
    final pasted = linkFromClipboard(text, shareBaseUrl: AppConfig.shareBaseUri?.toString() ?? '');
    final target = pasted == null ? LinkTarget(code: normalizeAppCode(text)) : parseLink(pasted);
    final code = target?.code;
    final episode = target?.episodeId;
    if (target == null || (code == null && episode == null)) {
      setState(() => _error = s.notACode);
      return;
    }
    final catalog = context.read<Catalog>();
    bool available() => code != null ? catalog.byCode(code) != null : catalog.episodeById(episode!) != null;
    setState(() {
      _busy = true;
      _error = null;
    });
    // A new part may be newer than the cached catalog.
    if (!available()) {
      await catalog.refresh().timeout(const Duration(seconds: 6), onTimeout: () {});
    }
    if (!mounted) return;
    if (!available()) {
      setState(() {
        _busy = false;
        _error = code != null ? s.codeNotFound(code) : s.notACode;
      });
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(target);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    final focused = _focus.hasFocus;
    final error = _error;
    // Scrolls when the keyboard leaves little room (small phones, landscape,
    // large text); anchored at the bottom so the field and button stay visible.
    return SingleChildScrollView(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(KSpace.s5, KSpace.s2, KSpace.s5, KSpace.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.enterReelCode, style: KText.forText(KText.title.copyWith(color: c.ink), s.enterReelCode)),
          const SizedBox(height: KSpace.s1),
          Text(s.reelCodeSub, style: KText.body.copyWith(color: c.inkMuted)),
          const SizedBox(height: KSpace.s4),
          AnimatedContainer(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            height: KSize.searchHeight,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: focused ? (c.isLight ? c.surfaceRaised : c.bg) : c.surface,
              borderRadius: BorderRadius.circular(KRadius.lg),
              border: Border.all(color: error != null ? c.danger : (focused ? c.primary : c.surface), width: 1.5),
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              textInputAction: TextInputAction.go,
              maxLength: 300,
              cursorColor: c.primary,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              style: KText.body.copyWith(fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: 1, color: c.ink),
              decoration: InputDecoration(
                isCollapsed: true,
                filled: false,
                counterText: '',
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: s.reelCodeHint,
                hintStyle: KText.body.copyWith(fontSize: 16, color: c.inkMuted),
              ),
            ),
          ),
          AnimatedSize(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            child: error == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: KSpace.s2),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: KText.caption.copyWith(color: c.danger)),
                    ),
                  ),
          ),
          const SizedBox(height: KSpace.s5),
          KButton(label: s.openStory, height: KSize.ctaHeight, busy: _busy, onTap: _submit),
        ],
      ),
    );
  }
}
