import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app/routes.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../state/catalog.dart';
import '../../state/rules.dart';

/// "Came from Instagram? Enter the code from the reel": the backup for
/// viewers whose link was lost on the way through the store. A slim row on
/// Interests (setup step 1) and on Home for new viewers; tapping opens
/// [showReelCodeSheet].
class ReelCodePrompt extends StatelessWidget {
  const ReelCodePrompt({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.colors;
    return Semantics(
      button: true,
      label: '${s.cameFromInstagram} ${s.enterReelCode}',
      excludeSemantics: true,
      child: Pressable(
        scale: 0.98,
        onTap: () => openReelCode(context),
        child: Container(
          constraints: const BoxConstraints(minHeight: KSize.tapTarget + 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: c.primarySoft, borderRadius: BorderRadius.circular(KRadius.md)),
          child: Row(
            children: [
              Icon(Icons.qr_code_2_rounded, size: 24, color: c.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.cameFromInstagram,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KText.bodyStrong.copyWith(color: c.ink),
                    ),
                    Text(
                      s.enterReelCode,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: KText.caption.copyWith(color: c.inkMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, size: 22, color: c.primary),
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
  final code = await showReelCodeSheet(context);
  if (code == null || !nav.mounted) return;
  await AppNav.openReelCode(nav.context, code);
}

/// Code sheet. Completes with a code the catalog knows ("K482"), or null.
Future<String?> showReelCodeSheet(BuildContext context) =>
    showKSheet<String>(context, builder: (_) => const _ReelCodeSheet());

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
    final code = normalizeAppCode(_text.text);
    if (code == null) {
      setState(() => _error = s.notACode);
      return;
    }
    final catalog = context.read<Catalog>();
    setState(() {
      _busy = true;
      _error = null;
    });
    // Part 2 may be newer than the cached catalog: refresh once before "not found".
    if (catalog.byCode(code) == null) {
      await catalog.refresh().timeout(const Duration(seconds: 6), onTimeout: () {});
    }
    if (!mounted) return;
    if (catalog.byCode(code) == null) {
      setState(() {
        _busy = false;
        _error = s.codeNotFound(code);
      });
      return;
    }
    HapticFeedback.selectionClick();
    Navigator.of(context).pop(code);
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
          Text(s.enterReelCode, style: KText.title.copyWith(color: c.ink)),
          const SizedBox(height: KSpace.s1),
          Text(s.reelCodeSub, style: KText.body.copyWith(color: c.inkMuted)),
          const SizedBox(height: KSpace.s4),
          AnimatedContainer(
            duration: KMotion.base,
            curve: KMotion.easeOut,
            height: KSize.searchHeight,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: focused ? c.bg : c.surface,
              borderRadius: BorderRadius.circular(KRadius.md),
              border: Border.all(color: error != null ? c.danger : (focused ? c.primary : c.surface), width: 1.5),
            ),
            alignment: Alignment.centerLeft,
            child: TextField(
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.go,
              maxLength: 12,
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
          KButton(label: s.openStory, busy: _busy, onTap: _submit),
        ],
      ),
    );
  }
}
